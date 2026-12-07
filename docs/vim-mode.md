# Vim mode

Optional keyboard control with vim keys for the Settings window and every
keyboard panel. Off by default: **Settings → Shell style → Vim keys**
(`Settings.shellVimMode`, `appearance.vimMode` in `settings.json`). Off
means today's behaviour, unchanged: no key is translated and no badge shows.

## Modes

- **NORMAL**: vim keys navigate. Typing never reaches a text field
  (type-to-search is off).
- **INSERT**: typing. Arrows work in both modes.

There is no `i` key. INSERT starts only from `/` (the search field) or
Enter on a text field (Settings, under the cursor; Notepad's editor).
Enter or Esc leave it; in Notepad's editor only Esc does.

| Key (NORMAL) | Does |
|---|---|
| `j` / `k` | down / up (what Down / Up do) |
| `h` / `l` | left / right, or change the value (what Left / Right do: sliders, segmented controls, tabs, grids) |
| `gg` / `G` | first / last item |
| `Ctrl+d` / `Ctrl+u` | half a page down / up |
| `/` | the panel's or page's search field, in INSERT; stays NORMAL on a panel without a search (power menu) |
| `Enter` | what Enter does today; on a text field under the Settings cursor, start typing (INSERT) |
| `q` | close the panel (straight away; Esc keeps its chain) |
| `Esc` | what Esc does today, in the same order (clear search, disarm a confirm, close a drawer, then close) |
| `Ctrl+h` | Settings page zone: back to the sidebar (= Ctrl+Left) |
| other printable keys, Backspace | nothing (Settings: offered to the cursor's stop first, e.g. a grid's `E`) |

In INSERT: **Esc** returns to NORMAL. **Enter** returns to NORMAL in
single-line fields and *keeps the selection*: in the launcher, clipboard,
window switcher and the others, a second Enter (in NORMAL) activates.
**Ctrl+Enter** is not translated in INSERT, so it keeps its own meaning (the
launcher's force-launch). In a multi-line editor (Notepad) Enter types a
newline and only Esc leaves INSERT.

Settings fields (`SettingField`), with vim on: Enter saves (`submitted`) and
leaves the field; Esc leaves it. Leaving drops the field's focus first
(`SettingsWindow.vimLeaveInsert()`), then gives the keyboard back to the
window, so you are in NORMAL on the same row.

## Parts

| File | Is |
|---|---|
| `services/KeyMode.qml` | the state: `enabled` (the setting), `owner` (the open panel), `mode` (`normal`/`insert`), `modeFor(panel)`, `claim`, `release`, `enterInsert`, `leaveInsert`, `syncFocus`, `isEditable` |
| `lib/VimKeys.js` | the key map as one pure function, `translate(key, text, modifiers, state) → { action, dx, dy, dir, pending }`; checked by `tests/vimkeys.qml` |
| `components/VimKeys.qml` | the translator item: runs `translate`, keeps the `gg` prefix, calls the panel's vim contract |
| `components/KeyModeBadge.qml` | the NORMAL / INSERT badge |
| `components/OverlayPanel.qml` | owns one `VimKeys` (`vimKeys`, `vimForward`) and one badge; `keyModel`, `vimStartMode`, `vimMultiline`; claims the mode in `open()`, releases it in `close()`; tracks text focus for `keyModel: "focus"` |

### State: one mode, owned by the panel handling keys

Only one transient keyboard panel is open at a time (`Ui.exclusivePanel`),
but Settings can stay open alongside it. `open()` claims the mode; `close()`
releases it. Settings also releases the mode on focus loss and reclaims it
on refocus, taking NORMAL or INSERT from the focused control. Every write
names the panel, so a closing panel can't change the next one's mode.

A panel's `keyModel` says how its mode is kept:

| keyModel | Panels | INSERT is |
|---|---|---|
| `explicit` (default) | launcher, clipboard + emoji, window switcher, power menu, theme picker, notepad, processes, keybinds | a flag. The search field (or editor) always holds focus; VimKeys flips the flag on `/`, Enter, Esc and swallows typing in NORMAL |
| `focus` | Settings window | an editable text item holding active focus (`KeyMode.isEditable(Window.activeFocusItem)`); OverlayPanel calls `syncFocus` when that changes. No field signals anything: SettingField, the sidebar search, ThemeBuilder fields and every raw TextInput work as they are |
| `insert` | Polkit and Wi-Fi password prompts | always: typing-first, no NORMAL keys, the badge says INSERT |
| `none` | (none yet) | no vim keys, no badge |

### How keys flow

A panel opts in with one line on the item that holds focus:

```qml
TextInput {
    Keys.forwardTo: panel.vimForward   // [] while vim mode is off
    Keys.onEscapePressed: …            // the panel's handlers, unchanged
}
```

Qt delivers a key to the `Keys.forwardTo` items **before** the item's own
`Keys` handlers and before a TextInput inserts the character. VimKeys
accepts what it translates and leaves everything else unaccepted, so it
carries on to the panel's handlers as today. That is why no panel
reimplements vim keys or touches its existing handlers: it answers a small
duck-typed contract (all optional; full list in `components/VimKeys.qml`'s
header), usually by calling the functions its arrow handlers already call:

| Member | Called for |
|---|---|
| `vimStep(dx, dy)` | `h` `j` `k` `l` |
| `vimEdge(dir)` | `gg` (-1), `G` (+1) |
| `vimHalfPage(dir)` | `Ctrl+d` (+1), `Ctrl+u` (-1) |
| `vimSearch()` → bool | `/`: true = INSERT, false = no search here, stay NORMAL (`PowerMenu`). Missing: INSERT on an `explicit` panel (its field already has focus), nothing otherwise |
| `vimActivate()` → bool | Enter in NORMAL; true = handled (Notepad starts typing) |
| `vimLeaveInsert()` | after Esc/Enter leave INSERT (focus panels drop the field's focus) |
| `vimOtherKey(key, text, mods)` → bool | other printable keys in NORMAL |
| `vimClose()` | `q` (default `close()`) |
| `vimToSidebar()` | `Ctrl+h` (Settings) |
| `vimPassthrough` | true = translate nothing (a shortcut being recorded) |

In a `focus` panel a focused field sees keys first, and the FocusScope
(where `vimForward` sits) only gets what the field didn't take, so INSERT
there needs no translation at all: VimKeys passes everything in INSERT
except an Esc a raw field ignored.

### The `gg` prefix

`translate()` returns `pending: "g"` for a lone `g`; VimKeys keeps it and
starts a 1 s timer (`prefixTimeoutMs`, Vim's `timeoutlen`). A second `g`
before the timer runs out is `gg`; any other key clears the prefix and is
translated on its own; the timeout just clears it.

### Badge

`KeyModeBadge` sits in the bottom-right corner of every OverlayPanel, over
the content (`z` above it, inside the surface's border), so showing it
changes no layout and never resizes the window. Square, mono
(`Ui.monoFont`, `textCaption`, bold), NORMAL on `surfaceContainerHigh`,
INSERT filled with `Colors.accent`. Visible only while vim mode is on and
the panel owns the mode (`KeyMode.modeFor(panel) !== ""`). No animation.

## Per panel

| Panel | `j`/`k` | `h`/`l` | `gg`/`G` | `Ctrl+d`/`u` | `/` | Enter (NORMAL) |
|---|---|---|---|---|---|---|
| Settings, sidebar | page down/up | `l` into the page | first / last listed page | ± half the visible pages | sidebar search | into the page |
| Settings, page | row down/up (`k` past the top → sidebar) | adjust (Left/Right), grid move | first / last stop (grid: Home/End first) | ± half the page's height (grid: PageDown/Up first) | the page's search if it has one (`ThemePage.vimSearch`: Colours / Wallpapers tab), else back to the sidebar search (e.g. the Looks tab) | activate (a text field → INSERT) |
| Launcher (`panels/launcher/AppsView.qml`) | result down/up | grid left/right (list: nothing) | first / last result | ± half the visible rows | search | launch (Ctrl+Enter as today) |
| Clipboard + emoji | entry down/up | images/emoji grid left/right (text: nothing) | first / last | ± half the visible rows | search | paste |
| Window switcher | window down/up | nothing | first / last | ± half | search | focus window |
| Power menu | `j` right, `k` left (one row) | left / right | first / last button | nothing | stays NORMAL (`vimSearch()` returns false) | as today (ask / confirm) |
| Theme picker (`ThemesView`) | grid down/up | grid left/right | first / last theme | ± half the visible rows | search | apply |
| Notepad | cursor a line down/up | cursor a character | start / end of the note | ± half the view | INSERT at the cursor (no search) | INSERT (`vimActivate`; multi-line: only Esc leaves) |
| Processes | process down/up | nothing | first / last | ± half the visible rows | search | nothing (as today) |
| Keybinds panel | scroll 60 px | nothing | top / bottom | ± half the view | search | nothing |
| Polkit, Wi-Fi password | (always INSERT, as today) | | | | | submit |

Keys the panels already bind (Tab, Ctrl+1…, Delete, PageUp/PageDown,
Ctrl+S, Ctrl+H in a password field) pass through untouched. The exception
is Notepad's editor (`vimEditor: true`): in NORMAL every key that could edit
the note is swallowed (Tab, Delete, Backspace, Ctrl+V/X/Z/K, Alt+…), and
only the vim keys, arrows, Home/End, PageUp/PageDown, Esc and Ctrl+S/C/A
reach it (`editorSafe` in `lib/VimKeys.js`).

`Ctrl+d` / `Ctrl+u` on a Settings page move the same number of rows both
ways (half the view at the page's mean row spacing, at least one), so
`Ctrl+d` then `Ctrl+u` returns to the row it started on unless the page's
end cut the move short.

## Decisions

- Panels open in NORMAL: in the launcher, typing an app name needs `/`
  first.
- No `i`: `/` and Enter on a text field are the only ways into INSERT.
- Entering a Settings page right after a search hit on one of its parts
  starts the row cursor at that part, once (`SettingsPage.entryItem`, set by
  `FontsPage` and `NetworkPage`); see [settings-ui.md](settings-ui.md).
- `q` closes outright; Esc keeps its chain (clear search, close a drawer,
  disarm a confirm, then close).
- Enter in INSERT goes back to NORMAL and keeps the selection; it doesn't
  also activate.
- Settings sidebar search with vim on: Esc leaves INSERT and keeps the
  filter (the next Esc, in NORMAL, clears it); Enter leaves INSERT and stays
  in the sidebar, it doesn't enter the page.
- Password prompts stay typing-first (`keyModel: "insert"`): one field, and
  cancelling an admin prompt mustn't take two Escs.
- The Screenshot selector isn't an OverlayPanel: no vim keys, no badge.
- The setting lives next to Animations on Shell style, under
  `appearance.vimMode` like the other `shell*` settings.

## Risks

- **Key order.** This relies on `Keys.forwardTo` running before the item's
  own `Keys` handlers and before TextInput's own input, and on a
  `Keys.onPressed` that doesn't set `accepted` leaving the event unaccepted.
  Both are how Qt 6 works today (`QQuickKeysAttached::keyPressed`); test them
  with a real TextInput in `tests/vimkeys.qml` rather than trusting this
  note. Specific handlers (`Keys.onReturnPressed`) run before `onPressed` on
  the *same* item, which is why VimKeys is a separate forwarded item, not an
  `onPressed` added to each input.
- **Focus.** Transient keyboard panels take X11 focus directly. Settings
  uses a managed FloatingWindow. Most transient panels close when they lose focus.
  Before every synthetic key in a manual test, use
  `xdotool getwindowfocus getwindowname` to verify the intended window
  (`revenant-launcher` for the launcher). `Window.activeFocusItem` (used by
  `keyModel: "focus"`) is null
  while the window isn't active, so Settings reads NORMAL then; harmless,
  because nothing types into an inactive window.
- **Explicit panels keep focus on the search field in NORMAL**, so the text
  cursor still blinks there. Not hidden yet.
- **Grid letter keys** (`KeyNavGrid.extraKeys`, LooksView's `E`) reach their
  stop through `vimOtherKey`; one that collides with a vim key (`h j k l g G
  q /`) would be shadowed. None does today.
- **Keybinds recording**: the capture grabs the keyboard in a script, but
  the page sets `vimPassthrough` anyway so nothing is translated while
  `recordingShortcut`.

## Known limits

- **Theme picker's new-theme editor** (the `ThemeBuilder` modal) has no
  NORMAL: the mode is INSERT while it is open (the badge says so) and its
  fields type straight away; Esc closes it and NORMAL returns.
- **Blinking text cursor in NORMAL** on explicit panels (see *Risks*).
- **Tests:** `tests/vimkeys.qml` checks `translate()`, `KeyMode` and the
  key objects without extra modules; its real-key-press part needs Qt's
  QtTest QML module (Debian: `qml6-module-qttest`) and prints one `skip:`
  line when it's missing (72 checks run then, 159 with it, per Rex's gate
  run). The window switcher, processes, keybinds panel and theme picker
  have no real-key test (the theme picker's INSERT-while-creating is
  checked without key events).

## For panel authors

A new keyboard panel (an `OverlayPanel`) opts in by:

1. Choosing `keyModel` (`explicit` default, `focus`, `insert`, `none`;
   table above). Set `vimMultiline: true` if Enter must type newlines, and
   `vimEditor: true` if NORMAL must not let any editing key through.
2. Putting `Keys.forwardTo: panel.vimForward` on the item holding focus.
3. Answering the members it needs from `components/VimKeys.qml`'s header
   (`vimStep`, `vimEdge`, `vimHalfPage`, `vimSearch`, `vimActivate`, …);
   define `vimSearch()` returning `false` if it has no search field.
4. Binding `vimPassthrough` to true while keys must reach it raw
   (shortcut recording).
