#!/usr/bin/env python3
"""Your own bar widgets: list what is in <config>/widgets/ (~/.config/revenant/widgets/).

    <config>/widgets/<id>/
      widget.json   {"name": "…", "icon": "<Icons.qml key>", "about": "…", "options": [rows],
                     optional "preview": "drawn" | "live" | "sample", "previewSample": "…",
                     "clickHint": "…", "look": {"surface"|"decoration"|"color"|"icon": bool}}
      Widget.qml    the widget (import qs.services / qs.components.bar like the shell's own)

The type is "user:<id>". Option rows use services/WidgetCatalog.qml's schema.
A row (or a part of a parts row) may say "default" instead of "fallback"; the
listing gives it as "fallback". New row types (format, parts, threshold,
action) need a shell at least this new: an older one rejects the folder.

Usage:
    user-widgets.py list           -> {"widgets": [...], "errors": [...], "dir": "..."}
    user-widgets.py check <folder> -> the same for one folder (any path), exit 1 on errors
"""

import json
import os
from pathlib import Path
import re
import sys

ROW_TYPES = {"bool", "text", "note", "csv", "int", "float", "preset", "choice", "enum", "palette", "multi",
             "format", "parts", "threshold", "action"}
GROUPS = {"main", "appearance", "actions", "advanced"}
ENGINES = {"template", "qtdate", "strftime"}
GESTURES = {"left", "middle", "right", "scroll", "doubleLeft"}
LEVELS = ("warn", "high", "crit")
PREVIEWS = {"live", "sample", "drawn"}
LOOK_ROWS = {"surface", "decoration", "color", "icon"}
# lib/ClickAction.js: "none", a builtin id, or one of these prefixes.
ACTION_PREFIXES = ("cmd:", "panel:", "page:", "settings:", "builtin:")
BUILTIN_ID = re.compile(r"^[A-Za-z][A-Za-z0-9_-]*$")
# Instance keys every widget already has (Settings.normalizeWidget); options can't reuse them.
RESERVED = {"id", "type", "style", "color", "iconSet", "surface"}
ID = re.compile(r"^[A-Za-z0-9][A-Za-z0-9_-]*$")


def shell_root():
    here = Path(__file__).resolve().parent
    for d in [here, *here.parents]:
        if (d / "shell.qml").exists():
            return d
    return here


CONFIG = Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config") / shell_root().name
WIDGETS = CONFIG / "widgets"


def with_fallback(obj, where):
    """Copy of a row (or part) with "default" read as "fallback"; (copy, None) or (None, message)."""
    out = dict(obj)
    if "default" in out:
        if "fallback" in out and out["fallback"] != out["default"]:
            return None, f"{where}: give \"default\" or \"fallback\", not both"
        out["fallback"] = out.pop("default")
    return out, None


def check_key(key, where, seen):
    if not isinstance(key, str) or not key:
        return f"{where}: needs a \"key\""
    if key in RESERVED:
        return f"{where}: key {key!r} is reserved ({', '.join(sorted(RESERVED))})"
    if key in seen:
        return f"{where}: key {key!r} is used twice"
    seen.add(key)
    return None


def check_show_if(cond, where):
    if cond is None or isinstance(cond, str):
        return None
    if isinstance(cond, dict) and isinstance(cond.get("key"), str) \
            and ("is" in cond or isinstance(cond.get("in"), list) or "not" in cond or "has" in cond):
        return None
    return f"{where}: showIf must be \"key\", \"!key\" or {{\"key\", \"is\" | \"in\" | \"not\" | \"has\"}}"


def check_action_value(value):
    if not isinstance(value, str):
        return False
    return value in ("", "none") or value.startswith(ACTION_PREFIXES) or bool(BUILTIN_ID.match(value))


def check_row(row, kind, where, seen):
    """Type-specific checks; may rewrite nested parts (default → fallback). None or a message."""
    if kind in ("preset", "choice", "enum") and not isinstance(row.get("choices"), list):
        return f"{where}: a {kind} row needs \"choices\""
    if kind == "format":
        engine = row.get("engine", "template")
        if not isinstance(engine, str) or engine not in ENGINES:
            return f"{where}: engine must be one of {', '.join(sorted(ENGINES))}"
        tokens = row.get("tokens", [])
        if not isinstance(tokens, list) or not all(isinstance(t, dict) and isinstance(t.get("token"), str) for t in tokens):
            return f"{where}: tokens must be a list of {{\"token\": \"…\"}}"
    if kind == "parts":
        store = row.get("store", "keys")
        parts = row.get("parts")
        if store not in ("keys", "array"):
            return f"{where}: store must be \"keys\" or \"array\""
        if not isinstance(parts, list) or not parts:
            return f"{where}: a parts row needs a non-empty \"parts\" list"
        fixed = []
        for j, part in enumerate(parts):
            pwhere = f"{where}.parts[{j}]"
            if not isinstance(part, dict):
                return f"{pwhere} must be an object"
            part, problem = with_fallback(part, pwhere)
            if problem:
                return problem
            if store == "keys":
                problem = check_key(part.get("key"), pwhere, seen)
                if problem:
                    return problem
            elif "value" not in part:
                return f"{pwhere}: needs a \"value\""
            fixed.append(part)
        row["parts"] = fixed
    if kind == "threshold":
        keys = row.get("keys")
        if not isinstance(keys, dict) or set(keys) - set(LEVELS) or len(keys) < 2:
            return f"{where}: keys must give 2 or 3 of {', '.join(LEVELS)}"
        for level in LEVELS:
            if level in keys:
                problem = check_key(keys[level], f"{where}.keys.{level}", seen)
                if problem:
                    return problem
        if row.get("direction", "up") not in ("up", "down"):
            return f"{where}: direction must be \"up\" or \"down\""
    if kind == "action":
        gesture = row.get("gesture")
        if not isinstance(gesture, str) or gesture not in GESTURES:
            return f"{where}: gesture must be one of {', '.join(sorted(GESTURES))}"
        if "fallback" in row and not check_action_value(row["fallback"]):
            return f"{where}: fallback must be \"none\", a builtin id or start with cmd:, panel: or page:"
    return None


def check_options(options):
    """(rows, None) with "default" read as "fallback", or (None, message)."""
    if not isinstance(options, list):
        return None, "options must be a list"
    seen = set()
    rows = []
    for i, row in enumerate(options):
        where = f"options[{i}]"
        if not isinstance(row, dict):
            return None, f"{where} must be an object"
        if "group" in row and (not isinstance(row["group"], str) or row["group"] not in GROUPS):
            return None, f"{where}: group must be one of {', '.join(sorted(GROUPS))}"
        if "advanced" in row and not isinstance(row["advanced"], bool):
            return None, f"{where}: advanced must be true or false"
        if "section" in row:
            rows.append(row)
            continue
        row, problem = with_fallback(row, where)
        if problem:
            return None, problem
        kind = row.get("type")
        if not isinstance(kind, str) or kind not in ROW_TYPES:
            return None, f"{where}: type {kind!r} is not one of {', '.join(sorted(ROW_TYPES))}"
        problem = check_show_if(row.get("showIf"), where)
        if problem:
            return None, problem
        if kind == "note":
            rows.append(row)
            continue
        if not isinstance(row.get("label", ""), str):
            return None, f"{where}: label must be text"
        for field in ("unit", "suffix"):
            if not isinstance(row.get(field, ""), str):
                return None, f"{where}: {field} must be text"
        if "resettable" in row and not isinstance(row["resettable"], bool):
            return None, f"{where}: resettable must be true or false"
        if "presets" in row and not (isinstance(row["presets"], list)
                                     and all(isinstance(p, dict) and "value" in p for p in row["presets"])):
            return None, f"{where}: presets must be a list of {{\"value\", \"label\"}}"
        # A parts row in "keys" mode and a threshold row store their own keys;
        # the row's `key` is then only a name.
        multi_key = (kind == "parts" and row.get("store", "keys") == "keys") or kind == "threshold"
        if not multi_key:
            problem = check_key(row.get("key"), where, seen)
            if problem:
                return None, problem
        problem = check_row(row, kind, where, seen)
        if problem:
            return None, problem
        rows.append(row)
    return rows, None


def check_entry(spec):
    """Entry-level optional fields. None or a message."""
    preview = spec.get("preview", "drawn")
    if not isinstance(preview, str) or preview not in PREVIEWS:
        return f"preview must be one of {', '.join(sorted(PREVIEWS))}"
    for key in ("previewSample", "clickHint"):
        if not isinstance(spec.get(key, ""), str):
            return f"{key} must be text"
    look = spec.get("look", {})
    if not isinstance(look, dict) or set(look) - LOOK_ROWS or not all(isinstance(v, bool) for v in look.values()):
        return f"look must map {', '.join(sorted(LOOK_ROWS))} to true or false"
    return None


def read_widget(folder):
    """(entry, None) or (None, message)."""
    wid = folder.name
    if not ID.match(wid):
        return None, "folder name must be letters, digits, - or _"
    spec_path, qml = folder / "widget.json", folder / "Widget.qml"
    if not spec_path.is_file():
        return None, "no widget.json"
    if not qml.is_file():
        return None, "no Widget.qml"
    try:
        spec = json.loads(spec_path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as error:
        return None, f"widget.json: {error}"
    if not isinstance(spec, dict):
        return None, "widget.json must be an object"
    for key in ("name", "icon", "about"):
        if not isinstance(spec.get(key, ""), str):
            return None, f"widget.json: {key} must be text"
    options, problem = check_options(spec.get("options", []))
    if problem:
        return None, f"widget.json: {problem}"
    problem = check_entry(spec)
    if problem:
        return None, f"widget.json: {problem}"
    mtime = f"{spec_path.stat().st_mtime_ns}-{qml.stat().st_mtime_ns}"
    return {
        "type": "user:" + wid,
        "id": wid,
        "name": spec.get("name") or wid,
        "icon": spec.get("icon", ""),
        "about": spec.get("about", ""),
        "options": options,
        # Your QML may run anything, so the options editor draws it unless
        # you say it is safe to load live.
        "preview": spec.get("preview", "drawn"),
        **{key: spec[key] for key in ("previewSample", "clickHint", "look") if key in spec},
        "path": str(qml.resolve()),
        "mtime": mtime,
    }, None


def scan(folders):
    widgets, errors = [], []
    for folder in folders:
        entry, error = read_widget(folder)
        if entry:
            widgets.append(entry)
        else:
            errors.append({"id": folder.name, "message": error})
    return widgets, errors


def main():
    if len(sys.argv) >= 2 and sys.argv[1] == "list":
        try:
            folders = sorted(p for p in WIDGETS.iterdir() if p.is_dir() and not p.name.startswith("."))
        except OSError:
            folders = []
        widgets, errors = scan(folders)
        print(json.dumps({"widgets": widgets, "errors": errors, "dir": str(WIDGETS)}))
        return 0
    if len(sys.argv) == 3 and sys.argv[1] == "check":
        widgets, errors = scan([Path(sys.argv[2]).resolve()])
        print(json.dumps({"widgets": widgets, "errors": errors, "dir": str(WIDGETS)}))
        return 1 if errors else 0
    print(__doc__, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main())
