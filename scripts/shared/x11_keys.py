"""Capture one shortcut in the focused X11 window."""
import ctypes
import select
import time

MODIFIERS = ('Shift', 'Lock', 'Ctrl', 'Mod1', 'Mod2', 'Mod3', 'Mod4', 'Mod5')


def capture(window_title=None, ignored_symbols=('Num_Lock',)):
    try:
        from Xlib import X, XK, display, error
    except ImportError as exc:
        raise ValueError('Recording shortcuts needs python-xlib.') from exc

    try:
        connection = display.Display()
    except error.DisplayError as exc:
        raise ValueError('Could not connect to X11 to record a shortcut.') from exc
    grabbed = False
    try:
        x11 = ctypes.CDLL('libX11.so.6')
        x11.XKeysymToString.argtypes = [ctypes.c_ulong]
        x11.XKeysymToString.restype = ctypes.c_char_p
        modifier_keys = set()
        symbols = {}
        for name, keycodes in zip(MODIFIERS, connection.get_modifier_mapping()):
            modifier_keys.update(keycode for keycode in keycodes if keycode)
            symbols[name] = {connection.keycode_to_keysym(keycode, 0) for keycode in keycodes if keycode}
        lock_keysyms = {XK.string_to_keysym(name) for name in ignored_symbols}
        ignored = {name for name, keysyms in symbols.items() if keysyms & lock_keysyms} | {'Lock'}

        # Grabbing on the Settings window keeps X11 from moving its focus to the root.
        focused = connection.get_input_focus().focus
        if not hasattr(focused, 'grab_keyboard'):
            raise ValueError('Focus the Settings window before recording a shortcut.')
        if window_title is not None:
            prop = focused.get_full_property(connection.intern_atom('_NET_WM_NAME'), connection.intern_atom('UTF8_STRING'))
            title = prop.value.decode('utf-8', errors='replace') if prop else focused.get_wm_name()
            if title != window_title:
                raise ValueError('Focus the Settings window before recording a shortcut.')
            focused.change_attributes(event_mask=X.FocusChangeMask)
        status = focused.grab_keyboard(False, X.GrabModeAsync, X.GrabModeAsync, X.CurrentTime)
        if status != X.GrabSuccess:
            raise ValueError('Could not grab the keyboard. Close any open menu and try again.')
        grabbed = True
        deadline = time.monotonic() + 10
        while time.monotonic() < deadline:
            if not connection.pending_events():
                select.select([connection.fileno()], [], [], max(0, deadline - time.monotonic()))
                continue
            event = connection.next_event()
            if (window_title is not None and event.type == X.FocusOut and event.detail != X.NotifyInferior
                    and event.mode in (X.NotifyNormal, X.NotifyWhileGrabbed)):
                return None
            if event.type != X.KeyPress or event.detail in modifier_keys:
                continue
            if window_title is not None and connection.get_input_focus().focus != focused:
                return None
            symbol = x11.XKeysymToString(connection.keycode_to_keysym(event.detail, 0))
            if not symbol:
                continue
            key = symbol.decode('ascii')
            held = [name for name in ('Ctrl', 'Shift', *MODIFIERS[3:])
                    if name not in ignored and event.state & (1 << MODIFIERS.index(name))]
            if key == 'Escape' and not held:
                return None
            return key, held, symbols
        return None
    except error.XError as exc:
        raise ValueError('The Settings window became unavailable while recording.') from exc
    finally:
        if grabbed:
            connection.ungrab_keyboard(X.CurrentTime)
        connection.close()
