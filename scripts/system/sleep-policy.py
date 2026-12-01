"""Scoped logind idle and lid inhibitors for an active local X11 session.

One JSON object per line over stdin/stdout. The first valid request enables
policy; stdin EOF or process exit drops every held inhibitor FD.

Request: {revision: int, source: 'ac'|'battery'|'unknown', inhibitIdle: bool,
          lid: 'default'|'ignore'}.
Reply: {revision: int, active: bool, sourceVerified: bool, lidPresent: bool|null,
        idleHeld: bool, lidHeld: bool, idleError: str, lidError: str}.
"""

import json
import os
from pathlib import Path
import re
import select
import sys

INTERVAL = 2
LOGIND = "org.freedesktop.login1"
MANAGER = f"{LOGIND}.Manager"
LOGIN_PATH = "/org/freedesktop/login1"
UPOWER = "org.freedesktop.UPower"
INPUT_PATH = Path("/sys/class/input")


def parse_request(line):
    request = json.loads(line)
    if (not isinstance(request, dict)
            or type(request.get("revision")) is not int or request["revision"] < 0
            or request.get("source") not in ("ac", "battery", "unknown")
            or type(request.get("inhibitIdle")) is not bool
            or request.get("lid") not in ("default", "ignore")):
        raise ValueError("invalid sleep policy request")
    return request


class Policy:
    def __init__(self, host):
        self.host = host
        self.locks = {}

    @staticmethod
    def drop(locks, scope):
        _, fd, _ = locks.pop(scope)
        if fd is not None:
            os.close(fd)

    def close(self):
        for scope in tuple(self.locks):
            self.drop(self.locks, scope)

    @staticmethod
    def key(scope, sample):
        owner, session = sample.get("owner"), sample.get("session")
        if not owner or not session:
            return None
        key = owner, session, sample.get("sleep_generation")
        if scope == "idle":
            if sample.get("power_owner") and sample.get("source"):
                return (*key, sample["power_owner"], sample["source"])
        elif sample.get("lid") is True:
            return key
        return None

    def update(self, request, sample, current=lambda: True):
        generation = sample.get("sleep_generation")

        def source_known():
            return request["source"] != "unknown" and request["source"] == sample.get("source")

        def prune(locks):
            for scope, (key, _, _) in tuple(locks.items()):
                if key != self.key(scope, sample):
                    self.drop(locks, scope)

        def wanted(scope):
            return (request["inhibitIdle"] and source_known() if scope == "idle"
                    else request["lid"] == "ignore")

        # Stage new FDs so pending input cannot discard established, still-valid scopes.
        staged = {}
        prune(self.locks)
        try:
            for scope in ("idle", "handle-lid-switch"):
                if not current() or sample.get("sleep_generation") != generation:
                    break
                key = self.key(scope, sample)
                if not key or not wanted(scope) or scope in self.locks:
                    continue
                fd, error = None, ""
                try:
                    fd = self.host.inhibit(key[0], scope)
                except OSError as exc:
                    print(f"sleep policy: {scope}: {exc}", file=sys.stderr)
                    error = "logind did not grant the inhibitor."
                staged[scope] = key, fd, error
                sample = self.host.sample()
                prune(staged)
                prune(self.locks)

            latest = current()
            if latest:
                for scope in tuple(self.locks):
                    if not wanted(scope):
                        self.drop(self.locks, scope)
                self.locks.update(staged)
                staged.clear()
        finally:
            for scope in tuple(staged):
                self.drop(staged, scope)

        _, idle_fd, idle_error = self.locks.get("idle", (None, None, ""))
        _, lid_fd, lid_error = self.locks.get("handle-lid-switch", (None, None, ""))
        return dict(revision=request["revision"], active=bool(latest and sample.get("session")), sourceVerified=source_known(),
                    lidPresent=sample.get("lid"), idleHeld=idle_fd is not None, lidHeld=lid_fd is not None,
                    idleError=idle_error, lidError=lid_error)


def lid_switch():
    # Older logind only has LidClosed, which is false on desktops too.
    for switch in INPUT_PATH.glob("event*/device/capabilities/sw"):
        try:
            if "/devices/virtual/" not in str(switch.resolve()) and int(switch.read_text().split()[-1], 16) & 1:
                return True  # Linux input-event-codes.h: SW_LID is bit 0.
        except (OSError, ValueError, IndexError):
            continue
    return None


class Logind:
    def __init__(self):
        from gi.repository import Gio, GLib

        self.gio, self.glib = Gio, GLib
        self.bus = None
        self.sleep_generation = 0

    def connect(self):
        if self.bus is None or self.bus.is_closed():
            self.bus = None
            self.bus = self.gio.bus_get_sync(self.gio.BusType.SYSTEM)
            self.bus.set_exit_on_close(False)
            self.bus.signal_subscribe(LOGIND, MANAGER, "PrepareForSleep", LOGIN_PATH, None,
                                      self.gio.DBusSignalFlags.NONE, self.on_sleep)
            self.sleep_generation += 1

    def on_sleep(self, *_args):
        self.sleep_generation += 1

    def drain(self):
        context = self.glib.MainContext.default()
        while context.pending():
            context.iteration(False)

    def call(self, owner, path, interface, method, signature=None, values=(), *, fds=False):
        assert self.bus is not None
        args = (owner, path, interface, method, self.glib.Variant(signature, values) if signature else None,
                None, self.gio.DBusCallFlags.NO_AUTO_START, 750)
        if fds:
            reply, fd_list = self.bus.call_with_unix_fd_list_sync(*args)
            index = reply.unpack()[0]
            if fd_list is None or not 0 <= index < fd_list.get_length():
                raise OSError("logind did not pass an inhibitor FD")
            return fd_list.get(index)
        return self.bus.call_sync(*args).unpack()

    def owner(self, service):
        return self.call("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",
                         "GetNameOwner", "(s)", (service,))[0]

    def props(self, owner, path, interface):
        return self.call(owner, path, "org.freedesktop.DBus.Properties", "GetAll", "(s)", (interface,))[0]

    def active_session(self, owner):
        path, = self.call(owner, LOGIN_PATH, MANAGER, "GetSessionByPID", "(u)", (os.getpid(),))
        session = self.props(owner, path, f"{LOGIND}.Session")
        display = re.fullmatch(r"(:\d+)(?:\.\d+)?", os.environ.get("DISPLAY", ""))
        if (display and session.get("Display") == display[1] and session.get("Active") is True
                and session.get("Type") == "x11" and session.get("Remote") is False
                and session.get("Class") == "user" and session.get("Seat", ("",))[0]
                and session.get("User", (-1,))[0] == os.getuid()):
            return path
        return None

    def power_source(self):
        owner = self.owner(UPOWER)
        battery = self.call(owner, "/org/freedesktop/UPower", "org.freedesktop.DBus.Properties",
                            "Get", "(ss)", (UPOWER, "OnBattery"))[0]
        if type(battery) is bool and self.owner(UPOWER) == owner:
            return owner, "battery" if battery else "ac"
        return None, None

    def sample(self):
        result = {}
        try:
            self.connect()
            generation = self.sleep_generation
            owner = self.owner(LOGIND)
            mgr = self.props(owner, LOGIN_PATH, MANAGER)
            lid = mgr.get("LidIsPresent")
            result["lid"] = lid if type(lid) is bool else lid_switch()
            if mgr.get("PreparingForSleep") is not False:
                return result
            session = self.active_session(owner)
        except (self.glib.Error, OSError):
            return result
        if not session:
            return result
        try:
            power_owner, source = self.power_source()
        except self.glib.Error:
            power_owner = source = None
        try:
            current_owner = self.owner(LOGIND)
            self.drain()
            if current_owner == owner and self.sleep_generation == generation:
                result.update(owner=owner, session=session, sleep_generation=generation,
                              power_owner=power_owner, source=source)
        except self.glib.Error:
            pass
        return result

    def inhibit(self, owner, scope):
        reason = "Disable logind's idle action" if scope == "idle" else "Leave the laptop lid switch alone"
        try:
            return self.call(owner, LOGIN_PATH, MANAGER, "Inhibit", "(ssss)",
                             (scope, "Revenant", reason, "block"), fds=True)
        except self.glib.Error as exc:
            raise OSError(str(exc)) from exc


class Sandbox:
    def sample(self):
        return {}

    def inhibit(self, *_args):
        raise AssertionError("test worker must not inhibit")


def run():
    # Check this before importing gi or contacting even a read-only host service.
    host = Sandbox() if os.environ.get("I3SHELL_TEST") else Logind()
    policy = Policy(host)
    fd = sys.stdin.fileno()
    request = None
    buffer = b""
    try:
        while True:
            if select.select([fd], [], [], INTERVAL if request else None)[0]:
                pending = os.read(fd, 8192)
                if not pending:
                    break
                buffer += pending
                while b"\n" in buffer:
                    line, buffer = buffer.split(b"\n", 1)
                    request = parse_request(line)
                if len(buffer) > 8192:
                    raise ValueError("oversized sleep policy request")
            if request is None:
                continue
            sample = host.sample()

            def current():
                return not buffer and not select.select([fd], [], [], 0)[0]

            # A closed pipe or a newer partial/queued request must not arm an action.
            status = policy.update(request, sample, current)
            print(json.dumps(status), flush=True)
    finally:
        policy.close()
    return 0


if __name__ == "__main__":
    sys.exit(run())
