#!/usr/bin/env python3
"""Theme hooks: the one place that knows which hooks exist, their order, and
which are switched off.

A hook is an executable that gets the active palette and recolours one thing.

  yours     <config>/hooks/theme.d/[NN-]<id>[.ext]      (<config> = ~/.config/<shell>)

The id is the file name without the NN- prefix and the extension. Hooks run
in NN order (no prefix = 90, except former built-in slots), then by id. Switched-off ids are settings.json
theme.hooksDisabled (Settings -> Shell -> Plugins -> Personal), or the JSON list
in $REVENANT_HOOKS_DISABLED, which the shell passes so a change counts at once.

Each hook is called as
    hook NAME BG FG COMMENT SELECTION RED GREEN YELLOW BLUE MAUVE CYAN
(hex, no '#') with THEME_NAME, THEME_SLUG, THEME_<KEY> for all 14 palette keys
(BG FG COMMENT SELECTION RED GREEN YELLOW BLUE MAUVE CYAN ORANGE TEAL MAROON
LAVENDER) and REVENANT_CONFIG in its environment.

A header in the first lines names it on the Settings page:
    # theme-hook: Herdr
    # Recolours Herdr's panels and terminals.

Usage:
    theme-hooks.py apply SLUG                -> load the current palette and run hooks
    theme-hooks.py list                      -> {"hooks": [...]} (JsonScript contract)
    theme-hooks.py run [--slug S] NAME BG FG COMMENT SELECTION RED GREEN YELLOW BLUE MAUVE CYAN
"""

from contextlib import ExitStack
import fcntl
import json
import os
from pathlib import Path
import re
import signal
import subprocess
import sys

ARG_KEYS = ["bg", "fg", "comment", "selection", "red", "green", "yellow", "blue", "mauve", "cyan"]
EXTRA_KEYS = ["orange", "teal", "maroon", "lavender"]
HEX = re.compile(r"^[0-9a-fA-F]{3,8}$")
PREFIX = re.compile(r"^(\d+)-")
HOOK_TIMEOUT = 30  # seconds; a stuck hook must not hold up the theme queue
NO_PREFIX_ORDER = 90
RETIRED_ORDER = {"i3": 10, "rofi": 20, "kitty": 30, "gtk": 40, "qt": 50, "kde": 60}


def shell_root():
    here = Path(__file__).resolve().parent
    for d in [here, *here.parents]:
        if (d / "shell.qml").exists():
            return d
    return here


ROOT = shell_root()
CONFIG = Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config") / ROOT.name
USER_DIR = CONFIG / "hooks/theme.d"


def skipped_name(name):
    """Hidden files, editor leftovers and docs are not hooks."""
    return name.startswith(".") or name.endswith(("~", ".swp", ".md", ".txt", ".off", ".disabled"))


def parse_name(path):
    """(order, id) from NN-<id>.<ext>."""
    stem = path.name
    m = PREFIX.match(stem)
    order = int(m.group(1)) if m else NO_PREFIX_ORDER
    if m:
        stem = stem[m.end():]
    if "." in stem:
        stem = stem.rsplit(".", 1)[0]
    return order, stem


def parse_header(path):
    """Label and description lines from '# theme-hook: Label' and the comment lines after it."""
    label, desc = "", []
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            lines = [next(f, "") for _ in range(30)]
    except OSError:
        return label, []
    in_header = False
    for line in lines:
        line = line.rstrip("\n")
        if not in_header:
            m = re.match(r"^\s*(?:#|//|--)\s*theme-hook:\s*(.*)$", line)
            if m:
                label, in_header = m.group(1).strip(), True
            continue
        m = re.match(r"^\s*(?:#|//|--)\s?(.*)$", line)
        if not m or not m.group(1).strip():
            break
        desc.append(m.group(1).strip())
    return label, desc


def disabled_ids():
    # The shell passes its live list (settings.json is saved 500 ms after a
    # change, so a switch flipped just before a theme change may not be there yet).
    live = os.environ.get("REVENANT_HOOKS_DISABLED")
    if live is not None:
        try:
            value = json.loads(live)
            if isinstance(value, list):
                return {str(v) for v in value}
        except ValueError:
            pass
    return saved_disabled_ids()


def saved_disabled_ids():
    try:
        data = json.loads((CONFIG / "settings.json").read_text())
        value = data.get("theme", {}).get("hooksDisabled", [])
        return {str(v) for v in value} if isinstance(value, list) else set()
    except (OSError, ValueError, AttributeError):
        return set()


def scan(directory):
    hooks = {}
    try:
        entries = sorted(directory.iterdir())
    except OSError:
        return hooks
    for path in entries:
        if not path.is_file() or skipped_name(path.name):
            continue
        order, hook_id = parse_name(path)
        if not PREFIX.match(path.name):
            order = RETIRED_ORDER.get(hook_id, order)
        label, lines = parse_header(path)
        hooks[hook_id] = {
            "id": hook_id,
            "label": label or hook_id,
            "description": " ".join(lines),
            # The first comment line is the plain one-liner the Settings page
            # shows; the lines after it are the details behind its disclosure.
            "summary": lines[0] if lines else "",
            "details": " ".join(lines[1:]),
            "order": order,
            "builtin": False,
            "overrides": False,
            "executable": os.access(path, os.X_OK),
            "path": str(path),
        }
    return hooks


def custom_hooks(config, hook_id):
    """Same identity rules as the runner, but do not hide ambiguous entries."""
    directory = config / "hooks/theme.d"
    try:
        entries = sorted(directory.iterdir())
    except FileNotFoundError:
        # An absent directory is fine, but a broken redirect is not.
        for path in (directory.parent, directory):
            if path.is_symlink() and not path.is_dir():
                raise ValueError(f"Cannot inspect {hook_id} hook policy: {path}")
        return []
    matching = []
    for path in entries:
        if skipped_name(path.name) or parse_name(path)[1] != hook_id:
            continue
        info = path.stat()
        if not path.is_file() or not os.access(path, os.R_OK):
            raise ValueError(f"Cannot inspect {hook_id} hook: {path}")
        matching.append((str(path), str(path.resolve(strict=True)), info.st_dev, info.st_ino,
                         info.st_mode, info.st_mtime_ns, info.st_ctime_ns, os.access(path, os.X_OK)))
    return matching


def custom_hook_enabled(config, hook_id):
    return any(entry[-1] for entry in custom_hooks(config, hook_id))


def all_hooks():
    hooks = scan(USER_DIR)
    off = disabled_ids()
    result = sorted(hooks.values(), key=lambda h: (h["order"], h["id"]))
    for hook in result:
        hook["enabled"] = hook["id"] not in off
    return result


def cmd_list():
    print(json.dumps({"hooks": all_hooks(), "userDir": str(USER_DIR)}))
    return 0


def cmd_apply(slug):
    if not slug or Path(slug).name != slug or slug in (".", ".."):
        print("theme-hooks: expected a theme slug", file=sys.stderr)
        return 2
    for directory in (CONFIG / "themes", ROOT / "themes"):
        try:
            raw = (directory / (slug + ".json")).read_text(encoding="utf-8")
        except FileNotFoundError:
            continue
        except (OSError, UnicodeError) as error:
            print(f"theme-hooks: {slug}: {error}", file=sys.stderr)
            return 1
        break
    else:
        print(f"theme-hooks: no theme {slug}", file=sys.stderr)
        return 0

    try:
        theme = json.loads(raw)
        palette = theme["palette"]
        def value_or(value, fallback):
            return fallback if value is None or value is False or value == "" else value

        fallback = value_or(palette.get("fg"), "ffffff")
        colours = {key: value_or(palette.get(key), fallback) for key in ARG_KEYS + EXTRA_KEYS}
        for key, value in colours.items():
            if not isinstance(value, str) or not HEX.fullmatch(value):
                raise ValueError(f"{key} is not a hex colour")
        name = (theme.get("meta") or {}).get("name")
    except (ValueError, KeyError, TypeError, AttributeError) as error:
        print(f"theme-hooks: {slug}: {error}", file=sys.stderr)
        return 1
    return cmd_run(["--slug", slug, str(name or slug), *(colours[key] for key in ARG_KEYS)], colours)


def cmd_run(argv, palette=None):
    slug = ""
    if len(argv) >= 2 and argv[0] == "--slug":
        slug, argv = argv[1], argv[2:]
    if len(argv) != 11:
        print("usage: theme-hooks.py run [--slug S] NAME BG FG COMMENT SELECTION RED GREEN YELLOW BLUE MAUVE CYAN",
              file=sys.stderr)
        return 2
    name, colours = argv[0], [c.lstrip("#") for c in argv[1:]]
    for key, value in zip(ARG_KEYS, colours):
        if not HEX.fullmatch(value):
            print(f"theme-hooks: {key} {value!r} is not a hex colour; aborting", file=sys.stderr)
            return 1

    env = dict(os.environ)
    if palette is None:
        palette = dict(zip(ARG_KEYS, colours))
        for key in EXTRA_KEYS:
            value = env.get("THEME_" + key.upper(), "").lstrip("#")
            palette[key] = value if HEX.fullmatch(value) else palette["fg"]
    env.update({"THEME_" + k.upper(): v for k, v in palette.items()})
    env.update({"THEME_NAME": name, "THEME_SLUG": slug or env.get("THEME_SLUG", ""),
                "REVENANT_CONFIG": str(CONFIG)})

    for hook in all_hooks():
        if not hook["enabled"]:
            continue
        if not hook["executable"]:
            print(f"theme-hooks: {hook['id']} is not executable (chmod +x {hook['path']})", file=sys.stderr)
            continue
        try:
            with ExitStack() as stack:
                if hook["id"] in ("i3", "kitty", "gtk", "qt", "kde"):
                    # Serialize competing writers even when invoked by an external switcher.
                    fd = os.open(CONFIG, os.O_RDONLY | os.O_DIRECTORY)
                    stack.callback(os.close, fd)
                    fcntl.flock(fd, fcntl.LOCK_EX)
                    if not os.path.samestat(CONFIG.stat(), os.fstat(fd)):
                        raise ValueError("Settings root changed while waiting for the hook lock")
                    if hook["id"] in saved_disabled_ids():
                        continue
                    current = next((h for h in all_hooks() if h["id"] == hook["id"]), None)
                    if current != hook:
                        continue
                process = stack.enter_context(subprocess.Popen([hook["path"], name, *colours], env=env,
                                              stdin=subprocess.DEVNULL, start_new_session=True))
                try:
                    code = process.wait(timeout=HOOK_TIMEOUT)
                except subprocess.TimeoutExpired:
                    print(f"theme-hooks: hook {hook['id']} timed out after {HOOK_TIMEOUT}s", file=sys.stderr)
                    try:
                        os.killpg(process.pid, signal.SIGKILL)
                    except ProcessLookupError:
                        pass  # the entire group already exited
                    continue
        except (OSError, ValueError) as error:
            print(f"theme-hooks: hook {hook['id']} could not start: {error}", file=sys.stderr)
            continue
        if code != 0:
            print(f"theme-hooks: hook {hook['id']} failed ({code})", file=sys.stderr)
    return 0


def main():
    if len(sys.argv) == 3 and sys.argv[1] == "apply":
        return cmd_apply(sys.argv[2])
    if len(sys.argv) >= 2 and sys.argv[1] == "list":
        return cmd_list()
    if len(sys.argv) >= 2 and sys.argv[1] == "run":
        return cmd_run(sys.argv[2:])
    print(__doc__, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main())
