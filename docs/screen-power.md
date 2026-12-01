# Screen & power

Open **Settings → System → Screen & power**. Machine power profiles, computer suspend, and display idle are separate controls.

## Machine power profile

Settings and the bar’s **Power profile** widget change the same system-wide profile. They offer only the profiles reported by the daemon: **Performance**, **Balanced**, and **Power saver** where available. The selected profile reflects what the daemon confirms, not just what you clicked. This requires the optional `power-profiles-daemon` and its `powerprofilesctl` client; without them, there is no confirmed profile to show or change.

## System sleep

Choose an idle policy for **On AC power** and, if UPower detects a present laptop battery, **On battery power**. The battery row appears along with the battery percentage and state. The current power source selects which policy applies. Revenant does not schedule computer suspend.

| Choice | What Revenant does |
|---|---|
| **System default** | Leaves logind’s automatic idle action alone for this power source. |
| **Never** | Requests logind’s `idle` inhibitor for this power source. It blocks only logind’s automatic idle action, not lid-triggered sleep. |

If a lid switch is detected, **When the lid closes** offers **System default** (leave lid handling alone) and **Do nothing** (request logind’s `handle-lid-switch` inhibitor). Neither override blocks manual suspend or changes critical-battery handling.

Both overrides require an active local X11 session, logind on the system bus, and PyGObject (Gio and GLib) for `/usr/bin/python3`. **Never** also requires the power source to be verified against UPower; the lid override does not depend on that verification. Check the page status to see whether an inhibitor was granted. Revenant does not rewrite host policy or install a service for these overrides. The inhibitors are released when the [sleep worker](../scripts/system/sleep-policy.py) exits.

The choices are saved in `settings.json` in the Revenant config directory (`~/.config/revenant/` by default). For `power.idleAcMinutes` and `power.idleBatteryMinutes`, only numeric `0` means **Never**; `-1` is **System default**, and old positive delays are treated as **System default**. For `power.lidAction`, `"ignore"` means **Do nothing** and `"default"` means **System default**. Select **System default** for each changed control to undo its override.

## Display idle and brightness

**Turn screen black after** blanks the picture without turning the monitor off. **Turn monitors off after** uses X11 DPMS to save monitor power. Even the advanced DPMS “sleep” stages affect only the display, not computer suspend. These choices are saved in `session.env`. The bar’s **Keep awake** widget temporarily disables blanking and DPMS. Turning it off restores the saved display settings. It does not change computer sleep policy. Use the existing **Brightness** bar widget to change brightness.
