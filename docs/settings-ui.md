# Settings UI foundation

The shared rules the Settings window's controls follow. Tokens live in
`services/Ui.qml`; this note says which token goes where.

## Fonts

Two roles. Settings first; other panels keep the mono font until they are
swept.

| Role | Token | Used for |
|---|---|---|
| sans | `Ui.uiFont` (Settings → Fonts → Interface font, `general.uiFontFamily`, default fontconfig `sans-serif`) | words people read: the page header (category, title), sidebar labels, `Card` title + description, `OptionRow` title + description + hint, `SettingsToggle` / `PrimarySwitch` label + description, `SectionHeader`, `LabeledSettingRow` / `StyledSlider` / `StyledDropdown` labels, `SegmentedControl` captions, Settings button captions (`TextButton.fontFamily`), `StatusLine`, `LinkButton`, `ConfirmButton`'s question |
| mono | `Ui.monoFont` (= `Settings.fontFamily`, the Nerd Font) | data: slider values, the dropdown field and its list, text fields, paths, keys and key help, IDs, numbers, commands, format codes, logs, and every Nerd Font glyph |

`StyledText` defaults to mono. A sans spot sets
`font.family: Services.Ui.uiFont`. For a description or hint, use
`components/Prose.qml` (sans, `textSmall`, muted, wrapped, capped at
`proseWidth`); Card and OptionRow use it. `TextButton.fontFamily` defaults to the interface font. Set it to the mono
font when the button displays a shortcut or a Nerd Font glyph.

## Spacing and widths

| Token | Value | For |
|---|---|---|
| `spaceXs…spaceXl` | 4 / 8 / 12 / 16 / 24 | the only gaps and paddings |
| `rowSpacing` | 12 | rows inside a Card |
| `cardSpacing` | 24 | Cards on a page (`SettingsPage.contentSpacing`'s default; pages don't override it) |
| `proseWidth` | `px(520)`, ~75 characters | cap on descriptions and hints: `width: Math.min(parent.width, Ui.proseWidth)` |
| `labelWidth` | `px(140)` | the one label column in label \| control rows; the default `labelWidth` of `LabeledSettingRow`, `StyledSlider`, `StyledDropdown`, `SegmentedControl` |
| `sliderMaxWidth` | `px(360)` | longest slider track |
| `sliderValueWidth` | `px(64)` | fixed value column after a slider, value left-aligned so it sits just after the track end (a longer `valueText` elides) |

Page headers and content share the same maximum width and stay centred in
the space beside the Settings sidebar. Long pages and the widget editor use
the shared scrollbar. Label columns give way to the controls as the window
narrows, and fields and tabs grow with the panel text size.

Card pads its content by `spaceLg` on every side; PrimarySwitch uses the same
padding, so its switch lines up with the switches in the Cards below.

## Shapes and states

- Radius: `radiusSm/Md/Lg`, or `pillRadius(h)` for pill parts (switch track
  and thumb, slider handle, status dots). Radius 0 in Settings is square
  everywhere; no literal or `height / 2` radius.
- Disabled: `opacity: Services.Ui.enabledOpacity(<id>)` on the control, and
  its keyboard calls do nothing. Only one level dims: `enabledOpacity`
  returns `disabledOpacity` for the topmost disabled item and 1 for anything
  inside an ancestor that already dims (Item.enabled propagates). Card,
  OptionRow (so ChoiceRow, SliderRow, PresetChoice), SettingsToggle,
  StyledSlider, StyledDropdown, SegmentedControl, TextButton, ConfirmButton
  and LinkButton use it. A disabled control is still a cursor stop.
- One accent (`Colors.accent`) marks state; hover is `Ui.menuHoverColor`;
  selection is `components/InteractiveListRow.qml`.

## Shared controls

| Control | Where | Use for |
|---|---|---|
| `StatusLine` | `components/` | a result or problem line; `kind` info/ok/warn/error/loading is set explicitly |
| `ConfirmButton` | `components/` | every destructive action: inline "Remove X?" → confirm / Keep, resets after 4 s or when you leave. An owner may call `arm()` itself (ServiceRow asks when its switch turns autostart off: `visible: armed`) |
| `LinkButton` | `components/` | a link that opens a Settings page (`pageId`, via `Actions.settingsPage`) or runs an in-page action |
| `PresetChoice` | `components/settings/` | a number with usual values (durations) plus Custom… with a slider |
| `TryButton` | `components/settings/` | "Send test notification", "Show the volume popup": does it, then says so (`doneText` through `TextButton.shownText`, width reserved for the wider caption) |
| `PrimarySwitch` | `components/settings/` | a page's own on/off (Wi-Fi, Bluetooth), first row of the page; a SettingsToggle with `padding`, `labelSize`, `labelBold`, `showHighlight: false` and its own Card-like surface |
| `SliderRow { compact: true }` | `components/settings/` | one line, title \| slider \| value (`OptionRow.showHeading: false`; the description goes under the slider) |
| `StyledSlider.defaultValue` | `components/` | set it to draw a tick at the default (`NaN`, the default, draws none) |
| Advanced options | `Card { collapsible: true; expanded: false; title: "Advanced" }` | rarely changed settings, after the Card they belong to |
| `KeyNavGrid` | `components/settings/` | a grid of tiles that is **one** cursor stop (see *Grid stops*): `selectedIndex`, `selectionVisible`, `columns` (from `minCellWidth`), `extraKeys` → `extraKeyPressed(key, index)`, `activated(index)` for Enter and clicks, `showIndex(index)` to move and scroll to a cell (after a model change). Home/End, PageUp/PageDown (± the rows that fit in `height`); other letters pass through to the page |
| `PrimaryButton` | `components/settings/` | a card's one main action ("Install all", "+ Add app", "Create", "Save"): TextButton filled with the accent, sans, bold |
| `ChoiceCard` | `components/settings/` | one of a few big choices as a card with a radio mark (Password prompts' Use): `title`, `description`, `chosen`, `picked()`; its children (status, a Test button) show under the chosen one only. The head is the cursor leaf |
| `PageTabs` | `components/settings/` | a page's own tabs: `SectionTabs` in the sans font as one stop, Left/Right switch, no wrap past the ends (`sections`, `current`, `counts`, `selected(id)`); the current tab gets the 2 px focus border through `SectionTabs.focusedId` while it holds the cursor |

Every one of them is a KeyNavCursor leaf (`cursor` + `keyActivate()`, and
`keyAdjust()` where Left/Right means something) or a wrapper the cursor
walks into, so a page needs no navigation code. A collapsible Card's title
is a stop of its own (Enter opens / closes it), placed inside the Card so
the cursor still walks its rows. `tests/settingsfoundation.qml` checks them
as the cursor sees them.

WifiNetworkRow and BluetoothDeviceRow are composites: the row (Enter = its
click: connect / pair, never disconnect), then Disconnect when connected and
Forget (a ConfirmButton) when saved; the redundant Connect / Pair button is no
stop. A page holding them calls `refreshStops()` when its list changes, since
a row's stops change without changing its height. Their narrow form in the
Control Center list stays mouse-only (no cursor there), its Forget just ✕
(`wide: false`, no question; the confirm caption says Forget).

A WifiNetworkRow's Disconnect asks first (a ConfirmButton, "Stay connected"
to keep) when the row's `lastLink` is true: by default
`net.connected && Services.Wifi.onlyUplink`, where `onlyUplink` means no other
Wi-Fi or wired device is connected. Quickshell.Networking doesn't see phone or
Bluetooth tethers, so it errs toward asking. The narrow Control Center row
asks too, with "Go offline" / "Stay connected".

Pages that write config keep their main actions honest about what is pending:

- **Monitors:** "Use this layout at every login" saves the live layout, so it
  shows only when nothing is pending (`canSaveForLogin: !dirty &&
  !confirmingMonitorLayout`): not with unapplied edits, during the keep/revert
  countdown, or while Apply runs.
- **Keybinds:** "Replace the other one" (a ConfirmButton, asks first) takes
  the keys off the clashing shortcut and saves or adds this one as one
  all-or-nothing change: the `replace` operation of
  `scripts/i3/i3-key-editor.py`, written through `i3_config.py`'s
  `replace_files_and_reload`, so if i3 rejects any of it nothing is written.
  Save, Add and Replace share the form's `canSubmit`.

## Grid stops and page keys

A grid of tiles is one stop that moves in 2-D inside itself (the contract
is in `KeyNavCursor.qml`'s header; `KeyNavGrid` implements it):

| Member | Called | Contract |
|---|---|---|
| `keyNavigate(dx, dy)` → bool | Up/Down (`dy` ±1) and Left/Right (`dx` ±1, instead of `keyAdjust`) while it holds the cursor | true = moved or stayed inside; false = the cursor leaves as usual (Up on the top row) |
| `keyEnter(delta)` | the cursor just arrived, from above (+1) or below (-1) | optional; pick the cell to show |
| `keyPress(key, text, modifiers)` → bool | any other key while it holds the cursor (any stop may have it) | optional; Home/End, PageUp/PageDown, the owner's `extraKeys`; true = handled |

A stop without `keyNavigate` behaves as before. In the page zone,
SettingsWindow hands keys it has no binding for to `SettingsPage.keyPress`
(→ the cursor's stop), then to the page's own optional
`pageKey(key, text, modifiers)` → bool: type-to-search and tab shortcuts
(Themes & wallpapers: Ctrl+1/2/3, typing goes to the tab's search). A grid
must leave letters alone unless they are in its `extraKeys`, or typing
can't reach the search.

Vim mode (Settings → Shell style → Vim keys) drives the same calls from
`h j k l`, `gg`/`G` (`jumpCursor`) and `Ctrl+d`/`Ctrl+u` (`halfPage`); in
NORMAL, unmapped letters reach the cursor's `keyPress` but never `pageKey`'s
type-to-search. See [vim-mode.md](vim-mode.md).

A page that scrolls to one of its parts on a section jump (`FontsPage`,
`NetworkPage`, via their `section` property) sets `SettingsPage.entryItem`
to that part. The next time the cursor enters the page (Enter / `l` from the
sidebar), `KeyNavCursor.entryIndex()` starts it at the first stop at or
below that part instead of the top, once; moving the cursor clears it.

When the stops are recomputed (`KeyNavCursor.refresh()`, on every page),
the cursor stays on the stop it held even if stops appear or vanish around
it (a "Back to …" button showing above a grid); only if that stop is gone
does it keep the index, clamped to the list.

A page whose parts swap without changing the column's height (tabs of one
height) calls `refreshStops()` itself (`Qt.callLater`), since SettingsPage
only notices height and child changes.

## Widget options editor

Settings → Bar → Widgets → a widget's **Options** opens
[`WidgetEditor`](../components/widgeteditor/WidgetEditor.qml). See
[Bar widget options](widget-options.md) for the controls, storage and user
widget schema.

| Part | Role |
|---|---|
| [`BarWidgetsPage`](../panels/settings/pages/BarWidgetsPage.qml) | Owns the edited bar layout and applies `widgetPatched(patch)` and `spacerOptionEdited(key, value, applyToAll)` from the editor. |
| [`WidgetEditor`](../components/widgeteditor/WidgetEditor.qml) and [`EditorHeader`](../components/widgeteditor/EditorHeader.qml) | Pin Back, widget identity and location, reset confirmation and preview above scrolling cards. The editor builds patches; `undefined` removes an override. The header disarms a pending reset before Esc goes back. |
| [`OptionGroupCard`](../components/widgeteditor/OptionGroupCard.qml) and [`LookRows`](../components/widgeteditor/LookRows.qml) | Main, Appearance, Click & scroll and Advanced. Advanced starts collapsed and its expansion is remembered per type for the session. Applicable shared look controls follow the widget-specific Appearance rows. |
| [`OptionRowShell`](../components/widgeteditor/OptionRowShell.qml) and [`SettingsOptionEditor`](../components/settings/SettingsOptionEditor.qml) | Label and control columns, stacked below `Ui.px(640)`. The shell adds a changed marker, default caption and reset slot to the shared editor. Its cursor stops are the control's plus ↺ when reset is available; Delete or Vim NORMAL `x` resets from any of those stops. The shared editor dispatches the four richer row types as well as the existing controls. |
| [`WidgetPreview`](../components/widgeteditor/WidgetPreview.qml) and [`PreviewBar`](../components/bar/PreviewBar.qml) | The non-focusable strip loads live/sample widgets with a preview bar (no screen or Control Center), or draws a picture. An input shield describes gestures; it doesn't dispatch them. |
| [`WidgetActions`](../components/bar/WidgetActions.qml) | On the real bar, dispatches configured gestures to widget callbacks, allowlisted panels, Settings pages or shell commands. Dispatch is disabled for a preview bar. |

[`WidgetCatalog`](../services/WidgetCatalog.qml) owns the option specs and
fallbacks. [`OptionSpec`](../lib/OptionSpec.js) normalizes rows, resolves
conditions and values, derives stored keys, builds patches and supplies
format examples. [`ClickAction`](../lib/ClickAction.js) parses and describes
action strings; [`Thresholds`](../lib/Thresholds.js) reads warning levels and
keeps them ordered in the editor. See the tests for [option handling](../tests/widgetoptions.qml),
[editor keys](../tests/widgeteditorkeys.qml) and [gesture dispatch](../tests/widgetclicks.qml).

## Themes & wallpapers parts

| Part | Where | Is |
|---|---|---|
| `ThemePage` | `panels/settings/pages/` | the coordinator: Now strip, `PageTabs`, one body per tab sized to fill the page (`bodyHeight`); `section` (aliases `presets` / `colours` / `wallpapers`) opens a tab; the last tab is kept for the session; tab bodies fade with `Ui.durOpen`; owns `wallpaperTarget` (`"*"` = all monitors); `closeDetail()` chains the parts' Esc |
| `CurrentLook` | `panels/appearance/` | Current desktop preview (`MonitorMiniMap`), theme and wallpaper in use, Save as look, Change wallpaper, Undo colour change, and the hooks error (`Theme.lastError`). `monitorClicked(output)` opens Wallpapers for a monitor or `"*"` for all. `lookSaved()` opens Looks. `cancelEdit()` closes the name field. |
| `LooksView` · `LookEditor` | `panels/appearance/` | Preset tiles in a `KeyNavGrid` and an Edit drawer below the grid. Theme selections and wallpaper choices update the saved look. Select the tile to apply it. E opens the editor, and Delete twice removes the selected look. |
| `ColoursView` | `panels/appearance/` | Search, All / Dark / Light / Mine filters, New theme button, and `ThemeCard`s in a `KeyNavGrid`. `clearSearch()` and `typeKey()` handle keyboard search. |
| `WallpapersView` · `WallpaperFolderRow` | `panels/appearance/` | Monitor selector (`target` in, `targetPicked(output)` out), folder, search and picture grid. In the Looks editor, the grid saves the choice to the look, and All monitors replaces any saved individual wallpapers. Change folder… opens an editable path. Enter saves via `Settings.setWallpaperDir`, and Esc cancels. |
| `LookTile` | `components/appearance/` | A saved look's wallpaper preview and theme name. Quick theme hides the editor action and uses the same tile to apply a look. |
| `ThemeCard` | `components/appearance/` | one theme as a mini shell painted from its own palette; `theme`, `selected`, `current`, `showLightTag` |
| `MonitorMiniMap` | `components/appearance/` | the screens laid out from their geometry, each with its wallpaper and a `MiniBar`; `wallpapers`, `selected`, `clickable`, `maxPictureWidth` (caps the layout's width, 0 = none), `monitorClicked(output)` |
| `MiniBar` | `components/appearance/` | a tiny bar in any palette (`bg`, `fg`, `accent`, `showClock`) |

The quick theme picker panel (`panels/ThemePicker.qml`) still uses
`ThemesView` and the `ThemeBuilder` modal.

## Helpers added with these controls

| Name | Where | Does |
|---|---|---|
| `Settings.uiFontChoice` / `uiFontFamily` | `services/Settings.qml` | the Interface font as picked (`general.uiFontFamily`) / as used (falls back to `sans-serif` when not installed); `Ui.uiFont` reads `uiFontFamily` |
| `Actions.settingsPage(id)` | `services/Actions.qml` | signal that opens Settings at a page id from `services/SettingsTabs.qml`; what `LinkButton.pageId` uses |
| `Fmt.linkSpeed(speed)` | `services/Fmt.qml` | `"100 Mb/s"` / `"2.5 Gb/s"` from a number or nmcli's text; `""` when unknown. Settings → Network uses it |
| `Session.sleepsBeforeBlank(vals)` | `services/Session.qml` | the DPMS standby minute when it comes no later than blanking (so the blank never shows), else 0; Screen & power warns with it |
| `Settings.applyBarPresetKeepingCurrent(name, output)` | `services/Settings.qml` | applies a bar preset after saving the current bar as `Before <name>` (replacing an older one), unless a preset already holds it; returns the backup's name or `""`. Replaces `applyBarPreset` |
| `Theme.themes[].dark`, `darkCount`, `lightCount` | `services/Theme.qml` | light/dark per theme (`meta.dark`, else bg luminance) and the counts, for the Colours filter |
| `Theme.previousSlug`, `applyPrevious()` | `services/Theme.qml` | the theme before the last `apply()` this session; one level of "Back to …" (wallpapers untouched) |
| `Theme.lastError` | `services/Theme.qml` | the last apply's theme hooks failed (cleared by the next apply) |
| `Theme.loading` | `services/Theme.qml` | the themes folders are being read (`refresh()` running) |
| `SettingField.submitted(value)`, `cancelled()` | `components/SettingField.qml` | Enter / Esc in the field; use `submitted` when only an explicit confirm may save (`edited` also fires on focus loss) |
| `SettingField.typeKey(key, text)` → bool | `components/SettingField.qml` | type into the field without focusing it (type-to-search): printable text appends, Backspace deletes; false otherwise and for Backspace on an empty field |
| `SwatchRow.dotRadius` | `components/SwatchRow.qml` | the dots' corner radius (default `size / 2`, round) |
| `SectionTabs.focusedId` | `components/SectionTabs.qml` | the tab the keyboard cursor is on: 2 px accent border |
| `Theme.saveCurrentPreset(name)`, `updatePresetFromScreen(id)` | `services/Theme.qml` | save the screen as a look (same name = update, keeps its bar layout; returns the id) / update one from the screen |
| `keywords: [...]` on a page or alias | `services/SettingsTabs.qml` | extra words the sidebar search finds a page by. On an alias (one part of a page, e.g. `wifi` → `network`) they find the page and open it at that part |
| `SettingsTabs.searchHit(page, query)` | `services/SettingsTabs.qml` | `{ alias: "" }` when the page's title, category or `keywords` match, `{ alias: <id> }` when only an alias's `keywords` do, else `null`; the sidebar filter uses it (`searchAlias` on the row) |
| `SettingsTabs.recall(page, key, fallback)`, `remember(page, key, value)` | `services/SettingsTabs.qml` | session memory for pages, which are rebuilt on every open (not saved) |
| `SectionTabs.fontFamily` | `components/SectionTabs.qml` | the titles' font (mono by default; `PageTabs` passes `Ui.uiFont`) |
| `Updates.lastChecked`, `upgradeAll()` | `services/Updates.qml` | when the last round of checks finished (ms, 0 = not this session) for "Last checked …"; every source with updates, each in its own terminal |
| `DefaultAppRow` · `GapsPreview` | `components/settings/` | page-private: a Default apps row (current app's icon from `Apps.all` + dropdown, `fieldX` for lines under it); Windows & gaps' picture of two tiled windows from the draft gaps / tiled border |
| `polkit-agent.sh status` | `scripts/system/` | prints `running NAME`, `installed NAME` or `none`; the Polkit page shows it |
| `categories` | `assets/default-app-roles.json`, `default-apps.py` output | the desktop categories that fit a Default apps row, so the page can warn when the current handler doesn't fit (e.g. an archiver for documents) |
