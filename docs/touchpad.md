# Touchpad settings

Open **Settings → Devices → Touchpad** to change **Tap to click**, **Natural scrolling**, or **Disable while typing**. The page reads the current settings from your touchpad when you open it. Just viewing the page does not change or save anything.

## Requirements and device status

These controls work in an X11 session with `xinput` and a touchpad using the X11 libinput driver. `xinput` is already included in [Revenant’s installer](installer.md). The page does not require i3 and does not configure Wayland touchpads.

The page shows the detected device’s name. A feature the device doesn’t expose is disabled and marked **Not supported on this touchpad.** A supported feature can be off without being disabled. All switches are temporarily disabled while checking the device or applying a change.

Revenant needs exactly one identifiable libinput touchpad. If it can’t read the X11 device state, finds no compatible touchpad, finds multiple touchpads, or can’t identify one by an unambiguous name, the page shows an error and leaves the switches disabled. Reopen the page to check again after the device state changes.

## What gets saved

A switch changes the live X11 setting immediately. Revenant confirms the live value before saving that choice to `~/.config/revenant/touchpad.json` (or `$XDG_CONFIG_HOME/revenant/touchpad.json` if set). It saves only options you explicitly change, including options you turn off, under the exact device name. It does not copy other live values or driver defaults into the file.

At startup, Revenant tries to reapply the saved choices for the matching device, leaving unsaved options alone. If a change fails, the page shows an error and checks the live state again. If the live value changed but saving failed, the change can still be active in X11 without being saved for the next startup.
