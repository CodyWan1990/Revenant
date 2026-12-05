#!/usr/bin/env python3
"""Window rects for the screenshot picker from EWMH, for a WM without i3's
tree (screenshot-capture.sh uses this when `i3-msg -t get_version` fails).

Prints two lines, like the i3 path: the focused window as "x,y,w,h", then
every shown window, topmost first, joined by ";". Rects include the WM's
frame (_NET_FRAME_EXTENTS). Both lines are empty when the WM keeps no EWMH
client list or python-xlib is missing: the selector then just has no
windows to snap to (region and screen picks still work).
"""
import sys

try:
    from Xlib import X, display, error
except ImportError:
    print("ewmh-windows: python-xlib is not installed (python3-xlib / python-xlib)", file=sys.stderr)
    print("\n")
    sys.exit(0)

SKIPPED_TYPES = ("_NET_WM_WINDOW_TYPE_DOCK", "_NET_WM_WINDOW_TYPE_DESKTOP",
                 "_NET_WM_WINDOW_TYPE_NOTIFICATION", "_NET_WM_WINDOW_TYPE_TOOLTIP")


def cardinals(window, name, dpy):
    prop = window.get_full_property(dpy.intern_atom(name), X.AnyPropertyType)
    return list(prop.value) if prop else []


def shown(window, dpy):
    """A visible application window, excluding popups and desktop chrome."""
    attrs = window.get_attributes()
    if attrs.map_state != X.IsViewable or attrs.override_redirect:
        return False
    hidden = dpy.intern_atom("_NET_WM_STATE_HIDDEN")
    if hidden in cardinals(window, "_NET_WM_STATE", dpy):
        return False
    skipped = {dpy.intern_atom(t) for t in SKIPPED_TYPES}
    return not skipped & set(cardinals(window, "_NET_WM_WINDOW_TYPE", dpy))


def rect(window, root, dpy):
    geometry = window.get_geometry()
    origin = root.translate_coords(window, 0, 0)
    left, right, top, bottom = (cardinals(window, "_NET_FRAME_EXTENTS", dpy) + [0, 0, 0, 0])[:4]
    return "%d,%d,%d,%d" % (origin.x - left, origin.y - top,
                            geometry.width + left + right, geometry.height + top + bottom)


def main():
    dpy = display.Display()
    root = dpy.screen().root
    # Bottom to top; the unordered list only if the WM keeps no stacking one.
    ids = (cardinals(root, "_NET_CLIENT_LIST_STACKING", dpy)
           or cardinals(root, "_NET_CLIENT_LIST", dpy))
    active = (cardinals(root, "_NET_ACTIVE_WINDOW", dpy) or [0])[0]
    found, focused = [], ""
    for wid in reversed(ids):
        window = dpy.create_resource_object("window", wid)
        try:
            if not shown(window, dpy):
                continue
            r = rect(window, root, dpy)
        except error.XError:
            continue   # closed while we looked
        found.append(r)
        if wid == active:
            focused = r
    print(focused)
    print(";".join(found))


if __name__ == "__main__":
    main()
