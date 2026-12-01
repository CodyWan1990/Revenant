"""X11/libinput touchpad helper contract for TouchpadPage and session startup.

    touchpad.py get
    touchpad.py set CONFIG_FILE DEVICE KEY 0|1

The CLI prints one JSON object: {"device": name, "values": {key: bool, ...}}
from live properties, or {"error": message} for unavailable devices, tools,
sessions or failed edits. Missing keys are unsupported, not false.

Allowed keys and exact writable properties:
    tapToClick           libinput Tapping Enabled
    naturalScrolling     libinput Natural Scrolling Enabled
    disableWhileTyping   libinput Disable While Typing Enabled

Require a unique, confirmed libinput touchpad (e.g. touchpad-specific tapping,
click-method or disable-while-typing properties on an XInput slave pointer).
Natural scrolling alone is not evidence. If the target is missing or ambiguous,
fail closed. Recheck identity and capability before each mutation; numeric XInput
IDs are transient, and names alone do not prove that a device is a touchpad.

CONFIG_FILE is Paths.configDir/touchpad.json, a sparse map from exact device
names to explicitly chosen booleans. Use exact, unambiguous names across X
sessions; never persist an XInput ID or populate keys from a probe/defaults.
Use bounded xinput argv calls, never interpolate device names into a shell.
"""

from dataclasses import dataclass
import fcntl
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

PROPERTIES = {
    "tapToClick": "libinput Tapping Enabled",
    "naturalScrolling": "libinput Natural Scrolling Enabled",
    "disableWhileTyping": "libinput Disable While Typing Enabled",
}
DEVICE_ROW = re.compile(r"(.*?)\s+id=([0-9]+)\s+\[([^]]+)\]")
PROPERTY_ROW = re.compile(r"\s+(.+) \([0-9]+\):\s*(.*?)\s*")


@dataclass
class Device:
    id: str
    name: str
    values: dict[str, bool]
    click_methods: str | None
    node: str | None

    @property
    def is_touchpad(self) -> bool:
        return ("tapToClick" in self.values or "disableWhileTyping" in self.values
                or self.click_methods in ("1, 0", "0, 1", "1, 1"))

    @property
    def evidence(self) -> tuple:
        return self.id, self.name, self.values.keys(), self.click_methods, self.node


def xinput(*args: str) -> str:
    if not os.environ.get("DISPLAY"):
        raise ValueError("Touchpad settings need an X11 display.")
    try:
        return subprocess.run(["xinput", *args], check=True, capture_output=True,
                              text=True, encoding="utf-8", timeout=3,
                              env=dict(os.environ, LC_ALL="C")).stdout
    except FileNotFoundError:
        raise ValueError("xinput is not installed.") from None
    except subprocess.TimeoutExpired:
        raise ValueError(f"xinput {args[0]} timed out.") from None
    except subprocess.CalledProcessError as error:
        detail = error.stderr.strip() or f"exit {error.returncode}"
        raise ValueError(f"xinput {args[0]} failed: {detail}") from None


def probe(device_id: str) -> Device:
    lines = xinput("list-props", device_id).splitlines()
    heading = re.fullmatch(r"Device '(.*)'(?::| does not report any properties\.)",
                           lines[0] if lines else "")
    if not heading:
        raise ValueError(f"Could not verify XInput device ID {device_id}.")
    props = {match[1]: match[2] for line in lines[1:]
             if (match := PROPERTY_ROW.fullmatch(line))}
    values = {key: props[prop] == "1" for key, prop in PROPERTIES.items()
              if props.get(prop) in ("0", "1")}
    return Device(device_id, heading[1], values, props.get("libinput Click Methods Available"),
                  props.get("Device Node"))


def discover() -> Device:
    rows = [match.groups() for line in xinput("list", "--short").splitlines()
            if (match := DEVICE_ROW.fullmatch(line))]
    candidates = []
    for label, device_id, kind in rows:
        if not re.fullmatch(r"slave\s+pointer\s+\([0-9]+\)", kind):
            continue
        device = probe(device_id)
        # xinput list pads names and prefixes them with a tree; list-props
        # supplies the exact name and lets us detect a replaced ID.
        if label != "⎜   ↳ " + device.name.rstrip(" "):
            raise ValueError("An XInput device changed during discovery; try again.")
        if device.is_touchpad:
            candidates.append(device)
    if not candidates:
        raise ValueError("No libinput touchpad detected.")
    if len(candidates) != 1:
        raise ValueError("Multiple libinput touchpads detected; no device selected.")
    device = candidates[0]
    # Keep rejecting ambiguous saved names, including literal selector aliases.
    labels = [re.sub(r"^(?:⎡ |⎣ |⎜   ↳ |    ↳ |∼ )", "", label)
              for label, _, _ in rows]
    name = device.name.rstrip(" ")
    if labels.count(name) != 1 or "pointer:" + name in labels:
        raise ValueError("The touchpad's XInput name is ambiguous; no device selected.")
    return device


def load(path: Path) -> dict:
    try:
        saved = json.loads(path.read_text(encoding="utf-8"))
    except FileNotFoundError:
        return {}
    except ValueError as error:
        raise ValueError(f"Could not read {path.name}: {error}") from None
    if not isinstance(saved, dict) or not all(isinstance(options, dict) for options in saved.values()):
        raise ValueError(f"{path.name} must map device names to settings.")
    return saved


def save(path: Path, saved: dict) -> None:
    with tempfile.NamedTemporaryFile("w", encoding="utf-8", dir=path.parent,
                                     prefix=".touchpad-", delete=False) as handle:
        temporary = Path(handle.name)
        try:
            json.dump(saved, handle, indent=2)
            handle.write("\n")
            handle.close()
            temporary.replace(path)
        finally:
            temporary.unlink(missing_ok=True)


def write_lock(path: Path):
    # Hold from discovery through read-back and save; atomic rename alone
    # cannot protect two callers (or startup) editing the same live device.
    return path.with_suffix(".json.lock").open("a", encoding="utf-8")


def apply_option(device: str, key: str, checked: bool) -> dict[str, bool]:
    target = discover()
    if target.name != device:
        raise ValueError("The selected touchpad is no longer available; reopen the page to check again.")
    if key not in target.values:
        raise ValueError(f"{PROPERTIES[key]} is not supported on this touchpad.")

    fresh = probe(target.id)
    if fresh.evidence != target.evidence:
        raise ValueError("The touchpad changed before the write; reopen the page to check again.")
    if fresh.values[key] == checked:
        return fresh.values

    # Numeric lookup can't follow a name to a new ID. Xorg can still recycle
    # this ID between the probe and the write; read-back cannot undo a write.
    xinput("set-prop", target.id, PROPERTIES[key], "1" if checked else "0")
    try:
        current = probe(target.id)
    except ValueError as error:
        raise ValueError(f"Could not read back {PROPERTIES[key]}: {error}") from None
    if current.evidence != target.evidence or current.values.get(key) != checked:
        raise ValueError(f"Could not read back the requested value for {PROPERTIES[key]}.")
    return current.values


def edit(config_file: Path, device: str, key: str, checked: bool) -> dict[str, bool]:
    config_file.parent.mkdir(parents=True, exist_ok=True)
    with write_lock(config_file) as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        saved = load(config_file)
        values = apply_option(device, key, checked)
        saved.setdefault(device, {})[key] = checked
        try:
            save(config_file, saved)
        except OSError as error:
            raise ValueError(f"The live value is set, but could not save it: {error}") from None
        return values


def main(action: str = "get", *args: str) -> dict:
    try:
        if action == "get" and not args:
            target = discover()
            name, values = target.name, target.values
        elif action == "set" and len(args) == 4 and args[2] in PROPERTIES and args[3] in ("0", "1"):
            path, name, key, value = args
            values = edit(Path(path), name, key, value == "1")
        else:
            raise ValueError("Expected touchpad.py get or set CONFIG_FILE DEVICE KEY 0|1 with a supported key.")
        return {"device": name, "values": values}
    except (OSError, ValueError) as error:
        return {"error": str(error)}


def restore(config_file: Path) -> None:
    try:
        if not config_file.exists():
            return
        with write_lock(config_file) as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            saved = load(config_file)
            if not saved:
                return
            name = discover().name
            for key, checked in saved.get(name, {}).items():
                if key not in PROPERTIES or type(checked) is not bool:
                    continue
                try:
                    apply_option(name, key, checked)
                except (OSError, ValueError) as error:
                    print(f"Touchpad restore: {error}", file=sys.stderr)
    except (OSError, ValueError) as error:
        print(f"Touchpad restore: {error}", file=sys.stderr)


if __name__ == "__main__":
    print(json.dumps(main(*sys.argv[1:])))
