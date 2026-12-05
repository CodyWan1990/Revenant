import importlib.util
from pathlib import Path
from types import SimpleNamespace
import unittest


@unittest.skipUnless(importlib.util.find_spec("Xlib"), "python-xlib not installed")
class ScreenshotWindowsTest(unittest.TestCase):
    def test_shown_only_accepts_visible_application_windows(self):
        path = Path(__file__).resolve().parents[2] / "scripts/screenshot/ewmh-windows.py"
        spec = importlib.util.spec_from_file_location("ewmh_windows", path)
        helper = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(helper)

        attrs = SimpleNamespace(map_state=helper.X.IsViewable, override_redirect=False)
        props = {"_NET_WM_WINDOW_TYPE": SimpleNamespace(value=["_NET_WM_WINDOW_TYPE_NORMAL"])}
        window = SimpleNamespace(get_attributes=lambda: attrs,
                                 get_full_property=lambda name, _: props.get(name))
        dpy = SimpleNamespace(intern_atom=lambda name: name)
        self.assertTrue(helper.shown(window, dpy))

        attrs.override_redirect = True
        self.assertFalse(helper.shown(window, dpy))
        attrs.override_redirect = False
        for kind in ("NOTIFICATION", "TOOLTIP"):
            with self.subTest(kind=kind):
                props["_NET_WM_WINDOW_TYPE"].value = [f"_NET_WM_WINDOW_TYPE_{kind}", "_NET_WM_WINDOW_TYPE_NORMAL"]
                self.assertFalse(helper.shown(window, dpy))
