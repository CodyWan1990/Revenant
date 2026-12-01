import importlib.util
import json
import os
from pathlib import Path
import select
import subprocess
import sys
import tempfile
from threading import Event, Thread
import unittest
from unittest.mock import patch

SCRIPT = Path(__file__).resolve().parents[2] / "scripts/system/sleep-policy.py"
SPEC = importlib.util.spec_from_file_location("sleep_policy", SCRIPT)
assert SPEC and SPEC.loader
sleep = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(sleep)


class Host:
    def __init__(self):
        self.calls = []
        self.snapshot = {}

    def sample(self):
        return self.snapshot.copy()

    def inhibit(self, owner, scope):
        fd = os.open(os.devnull, os.O_WRONLY)
        self.calls.append((owner, scope, fd))
        return fd


class SleepPolicyTest(unittest.TestCase):
    def setUp(self):
        self.host = Host()
        self.policy = sleep.Policy(self.host)
        self.addCleanup(self.policy.close)
        self.request = dict(revision=1, source="ac", inhibitIdle=False, lid="default")
        self.sample = dict(owner=":1.2", session="/session/3", source="ac", power_owner=":1.3",
                           lid=True)

    def update(self, **changes):
        self.host.snapshot = dict(self.sample, **changes)
        return self.policy.update(self.request, self.host.sample())

    def test_default_and_never_take_only_the_requested_scope(self):
        result = self.update()
        self.assertFalse(result["idleHeld"] or result["lidHeld"])
        self.assertEqual(self.host.calls, [])
        self.request.update(revision=2, inhibitIdle=True, lid="ignore")
        result = self.update()
        self.assertTrue(result["idleHeld"] and result["lidHeld"])
        self.assertEqual([call[1] for call in self.host.calls], ["idle", "handle-lid-switch"])
        self.assertFalse(self.update(session=None)["idleHeld"])
        for _, _, fd in self.host.calls:
            with self.assertRaises(OSError):
                os.fstat(fd)

    def test_lid_requires_positive_hardware_evidence_and_never_requires_matching_source(self):
        self.request.update(inhibitIdle=True, lid="ignore")
        self.assertFalse(self.update(lid=None, source=None)["lidHeld"])
        result = self.update(source="battery")
        self.assertTrue(result["lidHeld"])
        self.assertFalse(result["idleHeld"])
        self.assertEqual([call[1] for call in self.host.calls], ["handle-lid-switch"])

    def test_replacement_during_inhibit_releases_stale_fds_without_another_call(self):
        request = dict(self.request, inhibitIdle=True, lid="ignore")
        replacement = dict(self.request, revision=2, inhibitIdle=False)
        for slow_scope, expected in (("idle", ["idle"]), ("handle-lid-switch", ["idle", "handle-lid-switch"])):
            with self.subTest(slow_scope=slow_scope):
                host = Host()
                host.snapshot = self.sample
                policy = sleep.Policy(host)
                read_fd, write_fd = os.pipe()
                started, queued = Event(), Event()

                def send_replacement():
                    if started.wait(2):
                        os.write(write_fd, (json.dumps(replacement) + "\n").encode())
                        queued.set()

                def delayed_inhibit(owner, scope):
                    result = Host.inhibit(host, owner, scope)
                    if scope == slow_scope:
                        started.set()
                        self.assertTrue(queued.wait(2), "replacement must arrive before the inhibitor reply")
                    return result

                sender = Thread(target=send_replacement)
                sender.start()
                try:
                    with patch.object(host, "inhibit", side_effect=delayed_inhibit):
                        report = policy.update(request, self.sample,
                                               lambda: not select.select([read_fd], [], [], 0)[0])
                    self.assertEqual([call[1] for call in host.calls], expected)
                    self.assertFalse(report["idleHeld"] or report["lidHeld"] or report["active"])
                    for _, _, fd in host.calls:
                        with self.assertRaises(OSError):
                            os.fstat(fd)
                    latest = sleep.parse_request(os.read(read_fd, 8192))
                    self.assertEqual(policy.update(latest, self.sample)["revision"], 2)
                    self.assertEqual([call[1] for call in host.calls], expected)
                finally:
                    sender.join()
                    os.close(read_fd)
                    os.close(write_fd)
                    policy.close()

    def test_power_source_change_releases_idle_fd_but_not_lid_fd(self):
        self.request.update(inhibitIdle=True, lid="ignore")
        self.assertTrue(self.update()["idleHeld"])
        (_, _, idle_fd), (_, _, lid_fd) = self.host.calls
        result = self.update(source="battery")
        self.assertFalse(result["sourceVerified"] or result["idleHeld"])
        self.assertTrue(result["lidHeld"])
        with self.assertRaises(OSError):
            os.fstat(idle_fd)
        os.fstat(lid_fd)
        self.request.update(revision=2, source="battery", inhibitIdle=False)
        self.assertFalse(self.update(source="battery")["idleHeld"])
        self.assertEqual([call[1] for call in self.host.calls], ["idle", "handle-lid-switch"])
        self.request.update(revision=3, inhibitIdle=True)
        result = self.update(source="battery")
        self.assertTrue(result["sourceVerified"] and result["idleHeld"])
        self.assertEqual([call[1] for call in self.host.calls], ["idle", "handle-lid-switch", "idle"])

    def test_pending_ac_default_releases_new_idle_fd_without_dropping_established_lid(self):
        for host_change in ({}, {"power_owner": None, "source": None}, {"session": None}, {"owner": None}):
            with self.subTest(host_change=host_change):
                host = Host()
                host.snapshot = self.sample.copy()
                policy = sleep.Policy(host)
                request = dict(self.request, lid="ignore")
                lid_valid = not ({"owner", "session"} & host_change.keys())
                read_fd, write_fd = os.pipe()
                try:
                    self.assertTrue(policy.update(request, host.sample())["lidHeld"])
                    lid_fd = host.calls[0][2]

                    def delayed_inhibit(owner, scope):
                        new_fd = Host.inhibit(host, owner, scope)
                        replacement = dict(request, revision=3)
                        os.write(write_fd, (json.dumps(replacement) + "\n").encode())
                        host.snapshot.update(host_change)
                        return new_fd

                    with patch.object(host, "inhibit", side_effect=delayed_inhibit):
                        policy.update(dict(request, revision=2, inhibitIdle=True), host.sample(),
                                      lambda: not select.select([read_fd], [], [], 0)[0])
                    with self.assertRaises(OSError):
                        os.fstat(host.calls[1][2])
                    if lid_valid:
                        os.fstat(lid_fd)
                    else:
                        with self.assertRaises(OSError):
                            os.fstat(lid_fd)
                    latest = sleep.parse_request(os.read(read_fd, 8192))
                    result = policy.update(latest, host.sample())
                    self.assertEqual((result["revision"], result["idleHeld"], result["lidHeld"]),
                                     (3, False, lid_valid))
                    self.assertEqual([call[1] for call in host.calls], ["handle-lid-switch", "idle"])
                finally:
                    os.close(read_fd)
                    os.close(write_fd)
                    policy.close()

    def test_invalid_payloads_do_not_arm(self):
        for flag in (False, True):
            request = dict(self.request, inhibitIdle=flag)
            self.assertEqual(sleep.parse_request(json.dumps(request)), request)
        for invalid in (-1, 0, 1, 3.5, 15, 30, 60, "0", None):
            with self.subTest(invalid=invalid), self.assertRaises(ValueError):
                sleep.parse_request(json.dumps(dict(self.request, inhibitIdle=invalid)))

    def test_sandbox_worker_disables_host_backend_even_with_explicit_opt_in(self):
        result = subprocess.run(
            [sys.executable, "-B", str(SCRIPT)],
            env=dict(os.environ, I3SHELL_TEST="1", DBUS_SYSTEM_BUS_ADDRESS="unix:path=/nonexistent"),
            input=json.dumps(dict(self.request, inhibitIdle=True, lid="ignore")) + "\n",
            text=True, capture_output=True, timeout=5, check=True,
        )
        reply = json.loads(result.stdout)
        self.assertEqual(reply["revision"], 1)
        self.assertFalse(reply["idleHeld"] or reply["lidHeld"] or reply["active"])


class HostBoundaryTest(unittest.TestCase):
    def test_inhibit_reply_requires_current_service_owners_session_and_source(self):
        class NoOwner(Exception):
            pass

        for change, scope, active, verified in (
            ("upower", "idle", True, False),
            ("source", "idle", True, False),
            ("logind", "idle", True, True),
            ("logind", "handle-lid-switch", True, True),
            ("session", "handle-lid-switch", False, False),
            ("wake", "handle-lid-switch", True, True),
        ):
            with self.subTest(change=change, scope=scope):
                host = sleep.Logind.__new__(sleep.Logind)
                host.sleep_generation = 1
                host.glib = type("GLib", (), {"Error": NoOwner})
                owners = {sleep.LOGIND: ":1.2", sleep.UPOWER: ":1.3"}
                session, battery = "/session/3", False
                fds = Host()
                policy = sleep.Policy(host)

                def owner(service):
                    if service not in owners:
                        raise NoOwner(service)
                    return owners[service]

                def inhibit(bus_owner, current_scope):
                    nonlocal session, battery
                    if change == "upower":
                        del owners[sleep.UPOWER]
                    elif change == "source":
                        battery = True
                    elif change == "logind":
                        owners[sleep.LOGIND] = ":1.4"
                    elif change == "wake":
                        host.on_sleep()
                    else:
                        session = None
                    return fds.inhibit(bus_owner, current_scope)

                request = dict(revision=1, source="ac", inhibitIdle=scope == "idle",
                               lid="ignore" if scope == "handle-lid-switch" else "default")
                try:
                    with (patch.object(host, "connect"), patch.object(host, "drain"),
                          patch.object(host, "owner", side_effect=owner),
                          patch.object(host, "call", side_effect=lambda *_: (battery,)),
                          patch.object(host, "props", return_value=dict(PreparingForSleep=False, LidIsPresent=True)),
                          patch.object(host, "active_session", side_effect=lambda _: session),
                          patch.object(host, "inhibit", side_effect=inhibit)):
                        result = policy.update(request, host.sample())
                    self.assertEqual([entry[:2] for entry in fds.calls], [(":1.2", scope)])
                    with self.assertRaises(OSError):
                        os.fstat(fds.calls[0][2])
                    self.assertFalse(result["idleHeld"] or result["lidHeld"], result)
                    self.assertEqual((result["active"], result["sourceVerified"]), (active, verified))
                finally:
                    policy.close()

    def test_logind_inhibit_passes_each_scope_as_a_separate_block_fd(self):
        host = sleep.Logind.__new__(sleep.Logind)
        with patch.object(host, "call", return_value=123) as call:
            for scope in ("idle", "handle-lid-switch"):
                self.assertEqual(host.inhibit(":1.2", scope), 123)
                args, kwargs = call.call_args
                self.assertEqual(args[:5], (":1.2", sleep.LOGIN_PATH, sleep.MANAGER, "Inhibit", "(ssss)"))
                self.assertEqual((args[5][0], args[5][-1]), (scope, "block"))
                self.assertEqual(kwargs, {"fds": True})

    def test_session_proof_rejects_other_displays_users_and_remote_sessions(self):
        host = sleep.Logind.__new__(sleep.Logind)
        props = dict(Display=":8", Active=True, Type="x11", Remote=False, Class="user",
                     Seat=("seat0", "/seat"), User=(os.getuid(), "/user"))
        with patch.dict(os.environ, DISPLAY=":8.1"), patch.object(host, "call", return_value=("/session",)):
            with patch.object(host, "props", return_value=props):
                self.assertEqual(host.active_session(":1.2"), "/session")
            for change in (dict(Remote=True), dict(Display=":9"), dict(Type="wayland"),
                           dict(Active=False), dict(User=(os.getuid() + 1, "/other"))):
                with self.subTest(change=change), patch.object(host, "props", return_value=dict(props, **change)):
                    self.assertIsNone(host.active_session(":1.2"))

    def test_only_system_hardware_switch_bit_proves_a_lid(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            device = root / "devices/platform/input2"
            bits = device / "capabilities/sw"
            bits.parent.mkdir(parents=True)
            event = root / "input/event3"
            event.mkdir(parents=True)
            with patch.object(sleep, "INPUT_PATH", event.parent, create=True):
                (event / "device").symlink_to(device)
                bits.write_text("2\n")
                self.assertIsNone(sleep.lid_switch())
                bits.write_text("1\n")
                self.assertIs(sleep.lid_switch(), True)
                alias = root / "input/event7"
                alias.symlink_to(event, target_is_directory=True)
                self.assertIs(sleep.lid_switch(), True)
                (event / "device").unlink()
                (event / "device").symlink_to(root / "absent")
                self.assertIsNone(sleep.lid_switch())


if __name__ == "__main__":
    unittest.main()