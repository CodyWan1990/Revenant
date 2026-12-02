"""Drive monitor rollback using a scratch transaction and a stateful fake RandR."""
from concurrent.futures import ThreadPoolExecutor
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import unittest
from unittest.mock import patch

SCRIPT = Path(__file__).resolve().parents[2] / "scripts/system/monitor-layout.py"
SPEC = importlib.util.spec_from_file_location("monitor_layout", SCRIPT)
assert SPEC is not None and SPEC.loader is not None
MONITOR = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(MONITOR)
POPEN = subprocess.Popen
OFF = "HDMI-1 connected (normal left inverted right x axis y axis)\n   1920x1080    60.00 +\n"
ON = "HDMI-1 connected primary 1920x1080+0+0 (normal left inverted right x axis y axis)\n   1920x1080    60.00*+\n"
DEADLINE = 4_102_444_800_000


class MonitorRollbackTest(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.home = Path(scratch.name)
        self.profile = self.home / "revenant/monitors.json"
        self.pending = self.home / "revenant-monitors-fixture.json"
        self.report = self.home / "report"
        self.log = self.home / "calls"
        fake = self.home / "xrandr"
        fake.write_text('''#!/bin/sh
case "$1" in
    --query)
        if [ -f "$HOME/fail-query" ]; then
            rm "$HOME/fail-query"
            echo 'RandR readback failed' >&2
            exit 1
        fi
        cat "$HOME/report" ;;
    *)
        printf '%s\\n' "$*" >> "$HOME/calls"
        if [ -f "$HOME/fail" ]; then echo 'RandR rejected rollback' >&2; exit 1; fi
        if [ "$1" != --dryrun ]; then
            cp "$HOME/after" "$HOME/report"
            if [ -f "$HOME/fail-next-readback" ]; then
                while [ -f "$HOME/hold-readback" ]; do sleep 0.01; done
                mv "$HOME/fail-next-readback" "$HOME/fail-query"
            fi
        fi ;;
esac
''')
        fake.chmod(0o755)
        self.env = dict(HOME=str(self.home), XDG_RUNTIME_DIR=str(self.home), DISPLAY="fixture",
                        PATH=str(self.home) + os.pathsep + os.defpath)
        (self.home / "after").write_text(ON)
        self.report.write_text(ON)

    def seed(self, previous, deadline=DEADLINE):
        self.report.write_text(previous)
        _, result = self.command("read")
        self.pending.write_text(json.dumps(dict(deadline=deadline, previous=result["outputs"])))

    def command(self, operation, request=None):
        command = [sys.executable, "-B", SCRIPT, operation, self.profile]
        if request is not None:
            command.append(str(request))
        result = subprocess.run(command, env=self.env, capture_output=True, text=True, timeout=10)
        return result.returncode, json.loads(result.stdout)

    def apply(self, saved, draft):
        def spawn(argv, *args, **kwargs):
            if argv[:3] == [sys.executable, str(SCRIPT), "watchdog"]:
                return None  # tests explicitly drive recovery, without a lingering watcher
            return POPEN(argv, *args, **kwargs)

        request = json.dumps(dict(saved=MONITOR.read_outputs(saved), draft=MONITOR.read_outputs(draft)))
        with (patch.dict(os.environ, self.env, clear=True),
              patch.object(MONITOR.subprocess, "Popen", side_effect=spawn)):
            return MONITOR.main("apply", self.profile, request)

    def test_failed_apply_remains_rollback_only_on_revisit(self):
        previous = ON + OFF.replace("HDMI-1", "DP-1")
        changed = OFF + ON.replace("HDMI-1", "DP-1")
        self.report.write_text(previous)
        (self.home / "after").write_text(changed)
        (self.home / "fail-next-readback").touch()
        result = self.apply(previous, changed)
        self.assertIn("RandR readback failed", result["error"])
        pending = json.loads(self.pending.read_text())
        self.assertEqual(result["deadline"], pending["deadline"])
        self.assertEqual(pending["previous"], MONITOR.read_outputs(previous))
        self.assertEqual(self.report.read_text(), changed)
        self.assertEqual(self.command("read"), (0, {
            "outputs": MONITOR.read_outputs(changed), "deadline": result["deadline"], "rollbackOnly": True,
        }))
        self.assertTrue(result["rollbackOnly"])
        before = self.pending.read_bytes()
        code, rejected = self.command("keep", result["deadline"])
        self.assertEqual(code, 1)
        self.assertTrue(rejected["rollbackOnly"])
        self.assertEqual(self.pending.read_bytes(), before)
        (self.home / "after").write_text(previous)
        self.assertEqual(self.command("revert", result["deadline"])[1]["status"], "reverted")
        self.assertFalse(self.pending.exists())

    def test_verified_apply_can_be_kept(self):
        changed = ON.replace("+0+0 (", "+0+0 left (")
        (self.home / "after").write_text(changed)
        applied = self.apply(ON, changed.replace(" primary", ""))
        self.assertFalse(applied["rollbackOnly"])
        deadline = applied["deadline"]
        self.assertFalse(self.command("read")[1]["rollbackOnly"])
        self.assertEqual(self.command("keep", deadline), (0, {
            "outputs": MONITOR.read_outputs(changed), "status": "kept",
        }))
        self.assertFalse(self.pending.exists())

    def test_failed_early_rollback_revokes_keep(self):
        changed = ON.replace("+0+0 (", "+0+0 left (")
        (self.home / "after").write_text(changed)
        deadline = self.apply(ON, changed)["deadline"]
        (self.home / "fail").touch()
        code, result = self.command("revert", deadline)
        self.assertEqual(code, 1)
        self.assertTrue(result["rollbackFailed"])
        self.assertTrue(self.command("read")[1]["rollbackOnly"])
        self.assertEqual(self.command("keep", deadline)[0], 1)
        self.assertTrue(self.pending.exists())

    def test_keep_waits_for_in_progress_apply_then_refuses_failed_readback(self):
        changed = ON.replace("+0+0 (", "+0+0 left (")
        (self.home / "after").write_text(changed)
        (self.home / "fail-next-readback").touch()
        hold = self.home / "hold-readback"
        hold.touch()
        with ThreadPoolExecutor() as workers:
            apply = workers.submit(self.apply, ON, changed)
            try:
                limit = time.monotonic() + 3
                while self.report.read_text() != changed and time.monotonic() < limit:
                    time.sleep(0.01)
                self.assertEqual(self.report.read_text(), changed)
                expiry = json.loads(self.pending.read_text())["deadline"]
                argv = [sys.executable, "-B", SCRIPT, "keep", self.profile, str(expiry)]
                with POPEN(argv, env=self.env, stdout=subprocess.PIPE, text=True) as keep:
                    try:
                        with self.assertRaises(subprocess.TimeoutExpired):
                            keep.communicate(timeout=0.2)
                    finally:
                        hold.unlink()
                    answer, _ = keep.communicate(timeout=5)
                    self.assertEqual(keep.returncode, 1, answer)
                    self.assertTrue(json.loads(answer)["rollbackOnly"])
            finally:
                hold.unlink(missing_ok=True)
            self.assertIn("RandR readback failed", apply.result()["error"])
        self.assertTrue(self.pending.exists())
        self.assertEqual(self.report.read_text(), changed)

    def test_apply_with_unmatched_readback_cannot_be_kept(self):
        applied = self.apply(ON, ON.replace("+0+0 (", "+0+0 left ("))
        self.assertIn("expected layout", applied["error"])
        self.assertEqual(self.command("keep", applied["deadline"])[0], 1)
        self.assertTrue(self.pending.exists())

    def test_apply_without_reported_primary_cannot_be_kept(self):
        changed = ON.replace("+0+0 (", "+0+0 left (")
        reported = changed.replace(" primary", "")
        (self.home / "after").write_text(reported)
        applied = self.apply(ON, changed)
        self.assertEqual(self.report.read_text(), reported)
        self.assertIn("--output HDMI-1 --mode 1920x1080 --rate 60.00 --pos 0x0 --rotate left --primary",
                      self.log.read_text().splitlines())

        deadline = applied["deadline"]
        before = self.pending.read_bytes()
        revisited = self.command("read")
        kept = self.command("keep", deadline)
        self.assertEqual((applied.get("rollbackOnly"), json.loads(before)["verified"],
                          revisited[1].get("rollbackOnly"), kept[0]),
                         (True, False, True, 1), (applied, before, revisited, kept))
        self.assertIn("expected layout after applying", applied["error"])
        self.assertEqual(revisited, (0, {
            "outputs": MONITOR.read_outputs(reported), "deadline": deadline, "rollbackOnly": True,
        }))
        self.assertIn("can only be reverted", kept[1]["error"])
        self.assertEqual(self.pending.read_bytes(), before)

        (self.home / "after").write_text(ON)
        self.assertEqual(self.command("revert", deadline), (0, {
            "outputs": MONITOR.read_outputs(ON), "status": "reverted",
        }))
        self.assertEqual(self.report.read_text(), ON)
        self.assertFalse(self.pending.exists())

    def test_rollback_without_reported_primary_keeps_retry_record(self):
        self.seed(ON)
        self.report.write_text(ON.replace("+0+0 (", "+0+0 left ("))
        reported = ON.replace(" primary", "")
        (self.home / "after").write_text(reported)
        before = self.pending.read_bytes()
        code, result = self.command("revert", DEADLINE)
        self.assertEqual(self.report.read_text(), reported)
        self.assertEqual(code, 1, result)
        self.assertTrue(result["rollbackFailed"])
        self.assertIn("expected layout after rollback", result["error"])
        self.assertEqual(self.pending.read_bytes(), before)

        (self.home / "after").write_text(ON)
        self.assertEqual(self.command("revert", DEADLINE), (0, {
            "outputs": MONITOR.read_outputs(ON), "status": "reverted",
        }))
        self.assertFalse(self.pending.exists())

    def test_atomic_promotion_failure_or_abort_leaves_rollback_only(self):
        changed = ON.replace("+0+0 (", "+0+0 left (")
        (self.home / "after").write_text(changed)
        replace = os.replace

        for failure in (OSError("fixture rename failed"), KeyboardInterrupt()):
            with self.subTest(failure=type(failure).__name__):
                self.report.write_text(ON)
                self.pending.unlink(missing_ok=True)

                def interrupt_promotion(source, target):
                    if json.loads(Path(source).read_text())["verified"]:
                        raise failure
                    replace(source, target)

                with patch.object(MONITOR.os, "replace", side_effect=interrupt_promotion):
                    if isinstance(failure, OSError):
                        self.assertIn(str(failure), self.apply(ON, changed)["error"])
                    else:
                        with self.assertRaises(KeyboardInterrupt):
                            self.apply(ON, changed)
                self.assertEqual(self.report.read_text(), changed)
                code, revisited = self.command("read")
                self.assertEqual(code, 0, revisited)
                self.assertTrue(revisited["rollbackOnly"])
                self.assertEqual(self.command("keep", revisited["deadline"])[0], 1)
                self.assertTrue(self.pending.exists())

    def test_unverified_legacy_transaction_is_not_keepable_even_after_expiry(self):
        self.seed(ON, deadline=1)
        before = self.pending.read_bytes()
        code, result = self.command("keep", 1)
        self.assertEqual(code, 1)
        self.assertTrue(result["rollbackOnly"])
        self.assertEqual(self.pending.read_bytes(), before)
        self.assertFalse(self.log.exists())

    def test_failed_rollback_keeps_transaction_for_retry(self):
        self.seed(ON, deadline=1)
        before = self.pending.read_bytes()
        failure = self.home / "fail"
        failure.touch()
        code, result = self.command("read")
        self.assertEqual(code, 1)
        self.assertTrue(self.pending.exists(), "failed rollback discarded the retry record")
        self.assertEqual(self.pending.read_bytes(), before)
        self.assertEqual(result["deadline"], 1)
        self.assertIn("RandR rejected rollback", result["error"])
        failure.unlink()
        self.assertEqual(self.command("revert", 1)[1]["status"], "reverted")
        self.assertFalse(self.pending.exists())

    def test_fallback_enables_supported_connected_output(self):
        self.seed(ON.replace("HDMI-1", "DP-1") + OFF)
        self.report.write_text(OFF)
        code, result = self.command("revert", DEADLINE)
        self.assertEqual(code, 0, result)
        self.assertEqual(result["status"], "fallback")
        self.assertEqual([item["name"] for item in result["outputs"] if item["enabled"]], ["HDMI-1"])
        self.assertIn("--output HDMI-1 --mode 1920x1080 --rate 60.00 --pos 0x0 --rotate normal --primary",
                      self.log.read_text())
        self.assertFalse(self.pending.exists())

    def test_fallback_keeps_a_usable_live_layout_as_is(self):
        self.seed(ON.replace("HDMI-1", "DP-1") + OFF)
        self.report.write_text(ON)
        code, result = self.command("revert", DEADLINE)
        self.assertEqual(code, 0, result)
        self.assertEqual(result["status"], "fallback")
        self.assertFalse(self.log.exists())
        self.assertFalse(self.pending.exists())

    def test_fallback_when_connected_output_no_longer_has_saved_mode_or_rate(self):
        for old, new in (("1920x1080", "1280x720"), ("60.00", "59.94")):
            with self.subTest(old=old, new=new):
                self.seed(ON)
                self.report.write_text(OFF.replace(old, new))
                (self.home / "after").write_text(ON.replace(old, new))
                code, result = self.command("revert", DEADLINE)
                self.assertEqual(code, 0, result)
                self.assertEqual(result["status"], "fallback")
                output, = result["outputs"]
                self.assertTrue(output["enabled"])
                self.assertIn(f'--mode {output["mode"]} --rate {output["rate"]}', self.log.read_text())
                self.assertFalse(self.pending.exists())
                self.log.unlink()

    def test_rollback_restores_supported_saved_outputs_despite_an_unsupported_rate(self):
        other = ON.replace("HDMI-1", "DP-1").replace(" primary", "").replace("+0+0", "+1920+0")
        self.seed(ON + other)
        off_other = OFF.replace("HDMI-1", "DP-1").replace("60.00", "59.94")
        self.report.write_text(OFF + off_other)
        (self.home / "after").write_text(ON + off_other)
        code, result = self.command("revert", DEADLINE)
        self.assertEqual(code, 0, result)
        self.assertEqual(result["status"], "reverted")
        self.assertEqual([item["name"] for item in result["outputs"] if item["enabled"]], ["HDMI-1"])
        self.assertIn("--output DP-1 --off", self.log.read_text())
        self.assertFalse(self.pending.exists())

    def test_no_usable_display_reports_error_and_keeps_transaction(self):
        self.seed(ON)
        self.report.write_text("HDMI-1 disconnected\nDP-1 connected (normal left inverted right x axis y axis)\n")
        code, result = self.command("revert", DEADLINE)
        self.assertNotEqual(code, 0)
        self.assertTrue(self.pending.exists())
        self.assertIn("No usable connected monitor", result["error"])
        self.assertFalse(self.log.exists())

    def test_normal_rollback_still_uses_previous_layout_and_expiry_is_distinct(self):
        previous = ON + OFF.replace("HDMI-1", "DP-1")
        self.seed(previous)
        self.report.write_text(OFF + ON.replace("HDMI-1", "DP-1"))
        (self.home / "after").write_text(previous)
        code, result = self.command("revert", DEADLINE)
        self.assertEqual(code, 0, result)
        self.assertEqual(result["status"], "reverted")
        self.assertIn("--output DP-1 --off", self.log.read_text())
        self.assertFalse(self.pending.exists())
        self.assertEqual(self.command("revert", DEADLINE)[1]["status"], "expired")

    def test_successful_command_without_restored_layout_keeps_transaction(self):
        self.seed(ON + OFF.replace("HDMI-1", "DP-1"))
        unchanged = OFF + ON.replace("HDMI-1", "DP-1")
        self.report.write_text(unchanged)
        (self.home / "after").write_text(unchanged)
        code, result = self.command("revert", DEADLINE)
        self.assertEqual(code, 1, result)
        self.assertIn("RandR did not report", result["error"])
        self.assertTrue(self.pending.exists())
