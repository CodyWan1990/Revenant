# Bar widget options

Open **Settings → Bar → Widgets → Options** on the widget you want to change. Edits apply to that instance as you make them; there is no Apply button. When bars are configured separately, select the output first: its layout lives under `bar.monitorProfiles` in `settings.json`.

The Widgets page shows Left, Centre, and Right together. Drag a widget by
its handle to reorder it or move it into another section. The insertion line
shows where it will land. On narrow windows, the sections stack vertically.
Each section has its own Add widget picker, and the Move buttons offer the
same operations from the keyboard.

## Editing and resetting

The header and preview stay in place while the cards scroll. **Main** controls what's shown; **Appearance** contains widget-specific styling and any applicable Background, Decoration, Colour and Icon overrides; **Click & scroll** configures supported gestures or describes fixed behaviour; **Advanced** starts collapsed and remembers its state per widget type. An empty spacer has no Appearance controls.

Widget popup frames follow **Appearance → Shell style**. The widget's **Colour** and **Icon** choices also apply to its popup highlights and icons.

The shared **Icon** row is hidden for Workspaces, System tray, Audio visualiser, Running apps, Spacer / Separator and Custom because those renderers do not use that selector. Hiding it preserves any saved `iconSet`, including during appearance and widget resets. Custom still has its own **Icon** text field in Appearance for a symbol or emoji.

Changed rows show a default caption and a keyboard-reachable **↺**. Use it, Delete, or `x` in Vim NORMAL mode to reset the row. A reset removes the stored override, including the row's legacy key if it has one. **Match the bar again** resets only shared appearance. Confirming **Reset all…** resets the current widget, including hidden declared options and shared appearance, but skips options marked `resettable: false`. The confirmation appears when a visible resettable row or shared look differs. **Undo** restores the pre-reset values while the editor stays open. For dividers, **Change every divider at once** can apply individual edits to the bar's dividers; Reset all and Undo only affect the selected one.

The preview follows the current settings. A Classic sample uses the bar's spacing and draws the Bubble decoration as a rounded fill with no border when it applies. The separate format example uses sample data or a date/time formatter, not live widget readings. Click or scroll over the preview to see a description instead of running the gesture. A widget with nothing to display can fall back to a dimmed picture and a reason. The strip is not a keyboard stop. Use Back or Esc to leave; Esc first exits a field or dismisses a pending reset confirmation. See [Settings UI](settings-ui.md) and [Vim mode](vim-mode.md).

## Built-in options

| Widgets | What to look for |
|---|---|
| Clock | Reorder or hide weekday, date and time in **Show**, then format each visible part using Qt date/time codes. Keep at least one part on in the editor. Old empty format strings still hide their parts; the first edit converts them to the Show selection. Clearing a current format restores its default instead of hiding the part. |
| Media player, Network speed | Template presets and token chips for the track or transfer rates. Media's controls beside the track keep their own jobs. |
| Workspaces | **Labels** has the label format, default marker, empty workspace setting and fold-out **State markers**. **Buttons** has size, spacing, the focus underline and the widget style. **Colours** has the six workspace state colours. **Mouse** has scrolling and the middle- and right-click actions. |
| Running apps | **Focus decoration** marks the focused window's icon with Underline, Highlight, Box or Bubble in any bar style. The shared Decoration row styles the whole widget in Classic. |
| Uptime, Weather | Uptime offers display presets; Weather groups what to show into part toggles. |
| System monitor | Choose devices and readings independently. Usage and temperature warning colours are per instance. Custom text under Advanced replaces that device's part switches; clear it to use the switches again. The editor carries a migrated CPU/Memory widget's legacy `format` into `cpuCustom` or `memCustom` on first edit when it recognizes the old layout. |
| Disks, Temperature, Battery | Select drives and per-drive readings; pick a CPU/GPU or other detected sensor; or toggle battery readings and hide a full plugged-in battery. Warning colours are per widget, with Battery reaching them as charge falls. Temperature and System monitor heat use Weather's °C/°F display preference; thresholds remain stored in °C. Disks still reads legacy `format`; see below for old drive selections. |
| Audio, Brightness, Media player, Clock, System monitor, Control Center, Notifications, Keyboard, Custom and other widgets with gesture rows | Each offered gesture has its own choice. Default restores the widget's normal behaviour; Nothing overrides it. For example, Audio starts with left-click mute, right-click device controls and scroll volume; Control Center and Notifications default to right-click Do Not Disturb. Keyboard's layout actions need two or more configured layouts. Custom still reads its old plain `onClick` command when `onLeftClick` is unset. |
| Control Center, Quick theme, Privacy indicator, System tray, Spacer / Separator | Grouped controls for indicators or dropdown sections, tray icon visibility/spacing, or divider width and symbol. Control Center only offers the Wi-Fi name while its network indicator is on. |

**Old Disks selections:** Opening Options shows the saved drive selection without rewriting it. An existing `mounts` list wins, even if empty; otherwise the widget uses the legacy `path` (or `/` if unset or empty). The first edit carries a nonempty legacy `path` forward into `mounts` if there is no newer selection, then drops `path`. Resetting Drives clears both overrides.

**Polling presets** are in **Advanced** except for the Custom widget’s **Run again every** interval, which is in **Main**. **Custom…** in the interval picker exposes the numeric control, not a second interval setting.

| Widget | Presets | Stored key and default |
|---|---|---|
| Uptime | 30 s, 1 min, 5 min | `intervalSec`: `60` |
| Clipboard | 1 s, 2 s, 5 s, 10 s | `intervalSec`: `2` |
| Brightness | 2 s, 5 s, 10 s, 30 s | `intervalSec`: `5` |
| Headset | 30 s, 1 min, 5 min | `intervalSec`: `60` |
| Custom | 1 s, 5 s, 30 s, 1 min | `intervalMs`: `5000`; the picker shows seconds and saves integer milliseconds |

These are examples of the options, not a separate settings schema. See the [catalog](../services/WidgetCatalog.qml) for each widget's rows and fallbacks, and [legacy handling](../lib/LegacyOptions.js) for the Clock, System monitor and Disks conversions.

## Declaring options for your own widget

Put `widget.json` next to `Widget.qml` in `~/.config/revenant/widgets/<id>/` (or under `$XDG_CONFIG_HOME/revenant/widgets/`). The widget appears as `user:<id>`. The JSON describes controls and stored values; your QML decides what they do. Read a value with `Services.WidgetCatalog.valueOf(instance, key)` or bind the map from `Services.WidgetCatalog.values(type, instance)`. Direct `instance.<key>` reads still work if you supply your own fallback. See the [example widget](../examples/widgets/hello/) and the [manifest parser](../scripts/system/user-widgets.py).

An invalid manifest is reported for its own folder and does not prevent valid widgets in other folders from appearing.

- Use unique stored keys, including keys nested in parts or thresholds. Don't reuse `id`, `type`, `style`, `color`, `iconSet` or `surface`.
- A keyed row can include `description`, `fallback` (alias `default`), `hidden`, `legacyKey` and `resettable`. With `resettable: false`, both row reset and Reset all skip it. A hidden row can still keep a key in storage. A `legacyKey` reference alone does **not** keep that old key through normalization; declare a hidden row for it if it must survive.
- `group` is `main`, `appearance`, `actions` or `advanced`; `advanced: true` is shorthand. An explicit group wins, then `advanced`, then the inherited group set by an earlier section, then `actions` for action rows or `main` otherwise. With no grouping metadata at all, all option rows stay in Main in declaration order. Use `{"section":"Title"}` for a subheading and `{"type":"note","text":"…"}` for prose, not stored values.
- `showIf` reads effective values including fallbacks: `"key"` for truthy, `"!key"` for falsy, `{"key":"mode","is":"full"}`, `{"key":"mode","in":["full","compact"]}`, `{"key":"mode","not":"off"}`, or `{"key":"show","has":"time"}` to test membership in a list. Hiding a row does not clear its value.
- Usual types are `bool`, `text`, `csv` (stored as an array), `int`, `float`, `preset`, `choice`, `enum`, `palette` and `multi`. Choice/enum accepts strings or `{value, label}` entries; use `{value, label}` for preset and multi choices. Numeric rows accept `from`, `to`, `step`, `decimals`, `unit` (legacy `suffix`), `scale` and `presets: [{value, label}]`. For numeric sliders, the range is in display units before any °C-to-°F conversion; presets and fallbacks are in storage units. `scale` multiplies the numeric value before storing; °C rows first convert the displayed °F value back to °C when Weather uses imperial units.
- `choicesFrom` is built into the editor, not a way to register a provider. `"mounts"` uses `Services.Disks.choices`; `"sensors"` appends `Services.Temps.choices` after the row's static choices. The manifest parser passes the field through, so user rows can use these same sources in this editor. A `preset` still needs an explicit `choices` array, even if empty. Unknown sources fall back to static choices.

### Rich row types

These row types require a current shell; older manifest parsers reject them.

| Type | Schema and behaviour |
|---|---|
| `format` | Stores a string. `engine` is `template` (default, `{name}` placeholders), `qtdate` or `strftime`. Add `tokens: [{token, label, sample}]` (without braces for template names), `choices` for presets and `sampleValues` to override template samples. Qt date rows get built-in token help if none is supplied. The field shows an example from sample values or the date/time formatter; use a token chip or **All codes** to find the available codes. With a token list, the editor warns about unknown template tokens; the example and `Fmt.fill` omit placeholders without a value. `allowEmpty: true` preserves `""` and offers it under `emptyLabel`; a new format row without it removes the current override, exposing a legacy value or the fallback. Older custom `preset` rows with `{name}` tokens in `hint` are shown as format rows without changing their storage or empty-string behaviour. |
| `parts` | With `store: "keys"` (default), each `{key, label, fallback, sample}` part stores a separate boolean; the row's key is not stored. With `store: "array"`, each part has `{value, label}` and the row's key holds the selected values; `reorderable: true` lets users set their order. `min` prevents turning off too many via the editor. Use Left/Right or `h`/`l` between chips, Enter or Space to toggle, and Shift with Left/Right or `H`/`L` to reorder. |
| `threshold` | Supply `keys` mapping two or three of `warn`, `high`, `crit` to distinct stored keys, a `fallback` map by level, and numeric `from`, `to`, `step` and a `unit`; heat bounds are declared in °C. `direction: "up"` reaches a level at or above it; `"down"` at or below it. `colors` overrides the editor's yellow/orange/red bands. Moving a level pushes neighbours that would cross; a row reset clears every level. Use `Thresholds.read(instance, row)` and `Thresholds.level(value, levels, row.direction)` in your own QML; `Colors.levelColor(level)` supplies the standard warning colours. |
| `action` | One string per `gesture`: `left`, `middle`, `right`, `scroll` or `doubleLeft`. Specify `fallback`, `builtins: [{value, label}]` and optionally `allow` (kinds offered: `none`, `builtin`, `panel`, `page`, `command`). Values are `"none"`, a bare built-in ID, `"panel:<name>"`, `"page:<id>"` or `"cmd:<command>"`. Older `builtin:` and `settings:` spellings are accepted. An action's `legacyKey` reads a plain command as `cmd:`. Choosing Default clears the current override, so a saved legacy command can still apply. Row reset clears both keys; selecting Nothing explicitly stores `none`. Clearing the command field does not replace the saved action: choose Default or Nothing instead. |

## Wiring gestures and previews

Unknown template tokens are omitted in the format example and in built-in template renderers. A warning does not rewrite the saved format. User widgets decide how to render the string; use [`Fmt.fill`](../services/Fmt.qml) to get the same omission behaviour.

An `action` row alone does not handle input. Use [`BarUi.WidgetActions`](../components/bar/WidgetActions.qml) over the area that takes the gestures; pass `bar` and `instance`, plus a `builtins` map of callbacks. It reads `WidgetCatalog.actionsFor(instance.type)` unless you supply `rows`. `WidgetCatalog.action()` uses `onLeftClick`, `onMiddleClick`, `onRightClick` and `onScroll` for the four built-in gestures it generates. For `doubleLeft`, declare the row and its key yourself; while a double-left binding is set, the single left action waits out the double-click interval.

Set `unavailable` to the built-in IDs that cannot run at the moment. The runner treats those bindings as Nothing without changing storage; the preview describes the configured action, not its temporary availability. Panel names are allowlisted in [ClickAction](../lib/ClickAction.js); page IDs and aliases come from [SettingsTabs](../services/SettingsTabs.qml). The `allow` field only controls editor choices; it is not a runtime permission check. Scroll dispatch takes full wheel steps and drops a partial step on reversal or after 300 ms idle (see [WheelSteps](../lib/WheelSteps.qml)). Built-in scroll callbacks get `up` or `down`.

A user manifest defaults to `"preview": "drawn"`: the editor draws the icon and optional `previewSample` without loading your QML. `"live"` and `"sample"` both load the real component; `sample` is a convention to show stand-in data, not a sandbox. The stub `bar` provides `preview: true`, no screen and no Control Center. Built-ins receive it at construction, but user widgets receive it **after loading** if they declare `bar`. Do not opt in if completion handlers or bindings can start side effects before the stub arrives. Use the manifest's optional text `clickHint` for fixed behaviour and `look` flags (`surface`, `decoration`, `color`, `icon`) to hide shared appearance rows that don't apply. A loaded widget can supply `previewNote` to explain why it is hidden.

### Runtime limits

The preview intercepts gestures and `WidgetActions` refuses to dispatch on a preview bar. This does not sandbox QML. **Run it now** in the command editor is separate from the preview and really executes the typed command. Action commands use `sh -c` with your session's permissions, no polling timeout and no automatic undo. A scroll command substitutes `{dir}` with `up` or `down`; the test button uses `up`. Only enter commands you trust, and check what they change before testing them.

Custom's output command is different: it polls on the real bar and uses a sample in preview. For a nonzero saved interval it enforces a 500 ms minimum (the picker starts at 1 s); an unset or zero interval uses 5 s. [`PolledProcess`](../lib/PolledProcess.qml) also floors its recurring timer at 250 ms, does not overlap runs within one poller, and stops an in-flight poll after a default 10 s, discarding partial output. Polling is still per instance where the widget owns its poller. Editor slider ranges and part minima are controls, not universal validation of hand-edited `settings.json`.
Brightness adjustments are bounded by the configured minimum and 100%. Audio
scroll-up respects its configured maximum without lowering a volume that is
already above it; scroll-down stops at zero. These bounds apply to the
widgets’ own adjustments, not arbitrary gesture commands.
