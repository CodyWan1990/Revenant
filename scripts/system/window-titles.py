#!/usr/bin/env python3
"""Stream X11 client titles and window-manager start events as JSON."""
import json
import sys

try:
    from Xlib import X, Xatom, display, error
except ImportError:
    sys.exit("Window titles require python-xlib.")


def watch():
    dpy = display.Display()
    root = dpy.screen().root
    clients = dpy.intern_atom("_NET_CLIENT_LIST")
    wm_check = dpy.intern_atom("_NET_SUPPORTING_WM_CHECK")
    name = dpy.intern_atom("_NET_WM_NAME")
    utf8 = dpy.intern_atom("UTF8_STRING")
    titles = {}

    def title(window):
        # Length is in 32-bit units. Limit individual replies from clients.
        try:
            prop = window.get_property(name, utf8, 0, 1024)
            if prop is not None and prop.format == 8 and prop.value:
                return prop.value.decode("utf-8", errors="replace")
            prop = window.get_property(Xatom.WM_NAME, X.AnyPropertyType, 0, 1024)
            if prop is not None and prop.format == 8:
                encoding = "latin-1" if prop.property_type == Xatom.STRING else "utf-8"
                return prop.value.decode(encoding, errors="replace")
        except error.BadWindow:
            pass  # Closed between the client-list change and the title query.
        return ""

    def refresh_clients():
        prop = root.get_full_property(clients, Xatom.WINDOW)
        ids = set(prop.value) if prop is not None else set()
        for wid in titles.keys() - ids:
            window = dpy.create_resource_object("window", wid)
            window.change_attributes(event_mask=X.NoEventMask, onerror=error.CatchError(error.BadWindow))
            del titles[wid]
        for wid in ids - titles.keys():
            window = dpy.create_resource_object("window", wid)
            window.change_attributes(event_mask=X.PropertyChangeMask, onerror=error.CatchError(error.BadWindow))
            titles[wid] = title(window)

    root.change_attributes(event_mask=X.PropertyChangeMask)
    refresh_clients()
    print(json.dumps(titles), flush=True)
    while True:
        event = dpy.next_event()
        if event.type != X.PropertyNotify:
            continue
        if event.window.id == root.id and event.atom == wm_check and event.state == X.PropertyNewValue:
            print('{"wmRestarted":true}', flush=True)
            continue
        if event.window.id == root.id and event.atom == clients:
            previous = titles.copy()
            refresh_clients()
            if titles == previous:
                continue
        elif event.window.id in titles and event.atom in (name, Xatom.WM_NAME):
            current = title(event.window)
            if titles[event.window.id] == current:
                continue
            titles[event.window.id] = current
        else:
            continue
        print(json.dumps(titles), flush=True)


if __name__ == "__main__":
    try:
        watch()
    except (BrokenPipeError, error.ConnectionClosedError):
        pass
    except error.DisplayError as exc:
        sys.exit(f"Could not watch X11 window titles: {exc}")
