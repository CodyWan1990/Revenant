#!/usr/bin/env python3
"""Pick the output and restore X11 focus when an unmanaged overlay closes."""

import json
import signal
import sys
import time

from Xlib import X, display, error


def output_at(connection, root, x, y):
    if not connection.has_extension("RANDR"):
        return ""
    resources = root.xrandr_get_screen_resources_current()
    for output in resources.outputs:
        info = connection.xrandr_get_output_info(output, resources.config_timestamp)
        if not info.crtc:
            continue
        box = connection.xrandr_get_crtc_info(info.crtc, resources.config_timestamp)
        if box.x <= x < box.x + box.width and box.y <= y < box.y + box.height:
            return info.name
    return ""


def panel_window(root, pid_atom, title_atom, pid, title):
    for window in root.query_tree().children:
        try:
            attrs = window.get_attributes()
            if not attrs.override_redirect or attrs.map_state != X.IsViewable:
                continue
            owner = window.get_full_property(pid_atom, X.AnyPropertyType)
            if owner is not None and len(owner.value) and owner.value[0] == pid:
                name = window.get_full_text_property(title_atom) or window.get_wm_name()
                if name == title:
                    return window
        except error.XError:
            continue  # A window can disappear between the query and inspection.
    return None


def main(pid, title):
    connection = display.Display()
    root = connection.screen().root
    previous = connection.get_input_focus().focus
    point = root.query_pointer()
    x, y = point.root_x, point.root_y
    try:
        if not isinstance(previous, int) and previous.id != root.id:
            geometry = previous.get_geometry()
            center = root.translate_coords(previous, geometry.width // 2, geometry.height // 2)
            x, y = center.x, center.y
    except error.XError:
        pass
    try:
        output = output_at(connection, root, x, y)
    except error.XError:
        output = ""
    print(json.dumps({"output": output}), flush=True)
    if sys.stdin.readline().strip() != "map":
        return

    pid_atom = connection.intern_atom("_NET_WM_PID")
    title_atom = connection.intern_atom("_NET_WM_NAME")
    for _ in range(20):
        window = panel_window(root, pid_atom, title_atom, pid, title)
        if window is not None:
            break
        time.sleep(0.01)
    else:
        return
    # Focus may have changed while the shell was opening the window.
    if connection.get_input_focus().focus != previous:
        return
    try:
        window.set_input_focus(X.RevertToPointerRoot, X.CurrentTime)
        connection.sync()
        if connection.get_input_focus().focus != window:
            return
        print("focused", flush=True)
        for command in sys.stdin:
            if command.strip() != "focus":
                break
            current = connection.get_input_focus().focus
            if current != window:
                previous = current
                window.set_input_focus(X.RevertToPointerRoot, X.CurrentTime)
                connection.sync()
    finally:
        # Also runs on EOF, e.g. when the shell reloads.
        if connection.get_input_focus().focus == window and not isinstance(previous, int):
            try:
                if previous.get_attributes().map_state == X.IsViewable:
                    previous.set_input_focus(X.RevertToPointerRoot, X.CurrentTime)
                    connection.sync()
            except error.XError:
                pass


def terminate(_signal, _frame):
    raise SystemExit


if __name__ == "__main__":
    signal.signal(signal.SIGTERM, terminate)
    main(int(sys.argv[1]), sys.argv[2])
