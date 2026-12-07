pragma Singleton

import QtQuick
import Qt.labs.folderlistmodel
import QtQml.Models
import "../lib" as Lib
import "../lib/OptionSpec.js" as OptionSpec
import "." as Services

/// Every bar widget type, in the order Settings → Bar → Widgets lists them.
/// One entry is the whole registration: TopBar loads `file` from widgets/,
/// BarWidgetsPage shows `name` + `icon` (an Icons.qml key) and renders `options`, and
/// Settings.normalizeWidget() keeps exactly the option keys declared here
/// (optionKeys, through lib/OptionSpec.js keysOf, nested keys included).
/// Adding a widget type = a file in widgets/ + one entry below.
///
/// The user's own widgets (<config>/widgets/<id>/widget.json + Widget.qml,
/// discovered in QML) join as `userEntries`, type
/// "user:<id>", with the same entry shape plus `about`, `path` and `mtime`.
///
/// A widget reads each option as `instance.<key> ?? <fallback>`, with the
/// same fallback as its row here, or as valueOf(instance, key), which takes
/// the fallback from here. `hidden` types still load (old settings
/// files use them) but aren't offered; `optionsFrom` borrows another type's
/// options. Optional `requires: "<feature>"` (a key of Services.Wm.features,
/// as in SettingsTabs.qml) offers the type only when the WM backend has it;
/// one already on the bar stays there and hides itself.
///
/// Entry fields besides type/name/icon/file/options (all optional):
///   preview        how the options editor previews it: "live" (the real
///                  widget, inert; default for built-ins), "sample" (the real
///                  widget with bar.preview true: it starts no process and
///                  shows sample data), "drawn" (icon + sample text, not
///                  loaded; default for user widgets). previewMode(type).
///   previewSample  the text a drawn/sample preview shows (else `samples`).
///   clickHint      what clicks do when it has no action rows: a line, or per
///                  gesture { left, middle, right, scroll, doubleLeft } ({} =
///                  nothing); the editor's Click & scroll card and preview.
///   look           { surface, decoration, color, icon }: which shared look
///                  rows apply (default all true). look(type).
///
/// Option row types:
///   bool | text | note (static text, no key) | csv (comma list stored as array)
///   int / float  from, to, step, decimals, unit (`suffix` is the older name);
///                `scale` stores value*scale; `presets: [{ value, label }]`
///                (values as stored, like `fallback`) shows usual values as
///                buttons plus Custom… (the slider)
///   preset       choices [{ value, label }]; allowCustom (default true) adds a
///                "Custom…" entry revealing a raw field; `hint` documents the
///                placeholders a template row accepts ({name} tokens in the
///                hint make the new editor show it as a `format` row)
///   choice/enum  choices: plain strings or { value, label }
///   palette      a Colors.paletteKeys dropdown; "auto" uses the widget fallback
///   multi        a checklist stored as an array of the checked values:
///                `choices: [{ value, label, description? }]`, or
///                `choicesFrom: "mounts"` (Services.Disks.choices); `emptyText`
///   format       a text template with a live example: `engine` "template"
///                ({name}, the default) | "qtdate" | "strftime", `tokens:
///                [{ token, label, sample }]`, `choices`, `allowEmpty`,
///                `emptyLabel`, `sampleValues`
///   parts        which pieces show, as chips: `store: "keys"` (each part
///                { key, label, fallback, sample } is its own bool key; the
///                row's `key` is only a name) or `store: "array"` (parts
///                { value, label }; the row's key holds the shown values,
///                `reorderable` = in that order); `min`
///   threshold    ordered warning levels: `keys: { warn, high, crit }` (2 or
///                3 stored keys), `fallback: { warn, … }`, from, to, step,
///                unit, `direction` "up" | "down", `colors`
///                (lib/Thresholds.js)
///   action       what a click or scroll does: `gesture` left | middle |
///                right | scroll | doubleLeft, value "none" | "<builtin id>"
///                | "panel:<name>" | "page:<id>" | "cmd:<command>"
///                (lib/ClickAction.js), `builtins: [{ value, label }]`,
///                `allow` (kinds offered); a legacyKey's plain string reads
///                as "cmd:<it>"
///   { section: "Title" }  a heading inside its group's card
///
/// Fields every keyed row may have: key, label, type, description,
/// fallback (`default` is accepted as another name for it), hidden,
/// legacyKey (an older key read when the row's own is unset), and
///   showIf      "key" (truthy) | "!key" (falsy) | { key, is: v } |
///               { key, in: [v, …] } | { key, not: v } | { key, has: v }
///               (a list value holds v); values with fallbacks
///   group       "main" | "appearance" | "actions" | "advanced" (the card it
///               goes in; on a section, the default for the rows after it).
///               A list that sets no group anywhere is all "main", as before.
///   advanced    true = group "advanced"
///   resettable  false hides the row's reset and skips it in Reset all
/// lib/OptionSpec.js reads all of this (normalize, groups, visible, valueOf).
QtObject {
    id: root

    /// Qt date-format codes (OptionSpec.QT_DATE_TOKENS) for a `format`
    /// row's chips, in the order given.
    function qtTokens(codes) {
        return codes.map(code => OptionSpec.QT_DATE_TOKENS.find(t => t.token === code)).filter(t => t !== undefined);
    }

    // Each type's own click actions, offered for every click gesture.
    readonly property var clockClicks: [{ value: "calendar", label: "Show the calendar" }]
    readonly property var audioClicks: [{ value: "mute", label: "Mute or unmute" },
                                        { value: "popup", label: "Show the volume and devices" },
                                        { value: "micMute", label: "Mute or unmute the microphone" }]
    readonly property var brightnessClicks: [{ value: "popup", label: "Show the brightness slider" }]
    readonly property var mediaClicks: [{ value: "popup", label: "Show the player" },
                                        { value: "playPause", label: "Play or pause" },
                                        { value: "next", label: "Next song" },
                                        { value: "previous", label: "Previous song" }]
    readonly property var controlCenterClicks: [{ value: "open", label: "Open the Control Center" },
                                                { value: "notifications", label: "Open the Control Center on notifications" },
                                                { value: "dnd", label: "Turn Do Not Disturb on or off" }]
    readonly property var notificationClicks: [{ value: "popup", label: "Show the notifications" },
                                               { value: "dnd", label: "Turn Do Not Disturb on or off" },
                                               { value: "clear", label: "Clear them all" }]
    readonly property var keyboardClicks: [{ value: "next", label: "Switch to the next layout listed" }]
    readonly property var sysMonitorClicks: [{ value: "popup", label: "Show the details" },
                                             { value: "processes", label: "Open the task manager" }]
    readonly property var clipboardClicks: [{ value: "open", label: "Open the clipboard" },
                                            { value: "clear", label: "Clear the history (click twice)" }]
    readonly property var idleClicks: [{ value: "popup", label: "Show the keep-awake switch" },
                                       { value: "toggle", label: "Turn keep-awake on or off" }]
    readonly property var powerProfileClicks: [{ value: "popup", label: "Choose a power profile" },
                                               { value: "cycle", label: "Switch to the next profile" }]
    /// The button widgets' one action each (Menu, Power, …): open their panel.
    function openClick(label) { return [{ value: "open", label: label }]; }

    /// One `action` row for the Click & scroll card. Every built-in type
    /// stores a gesture under the same key: onLeftClick, onMiddleClick,
    /// onRightClick, onScroll. `builtins`: [{ value, label }]; `extra`:
    /// more row fields (allow, legacyKey, description).
    function action(gesture, fallback, builtins, extra) {
        const names = { left: ["onLeftClick", "Left click"], middle: ["onMiddleClick", "Middle click"],
                        right: ["onRightClick", "Right click"], scroll: ["onScroll", "Scroll"] };
        return Object.assign({ key: names[gesture][0], label: names[gesture][1], type: "action", gesture: gesture,
                               group: "actions", fallback: fallback, builtins: builtins ?? [] }, extra ?? {});
    }

    readonly property var entries: [
        { type: "workspaces", name: "Workspaces", icon: "window", file: "Workspaces.qml", preview: "sample", clickHint: { left: "Go to that workspace", scroll: "Switch workspace, when Scroll to switch is on" }, requires: "workspaces",
          look: { icon: false }, options: [
            { key: "format", label: "Label format", type: "format", fallback: "{indicator} {name}",
              tokens: [{ token: "name", label: "Workspace name (its number if it has none)", sample: "web" },
                       { token: "index", label: "Workspace number", sample: "1" },
                       { token: "indicator", label: "Marker (below)", sample: "\u25cf" }],
              choices: [{ value: "{indicator} {name}", label: "Marker and name" },
                        { value: "{name}", label: "Name only" },
                        { value: "{index}", label: "Number only" },
                        { value: "{indicator}", label: "Marker only" }] },
            { key: "indicator", label: "Default marker", type: "text", fallback: "", description: "The symbol used for {indicator}. Leave blank for a dot." },
            { key: "vacantMode", label: "Empty workspaces", type: "preset",
              fallback: "inherit", allowCustom: false,
              choices: [{ value: "inherit", label: "Follow Bar → Appearance" },
                        { value: "show", label: "Always show" },
                        { value: "hide", label: "Always hide" }], description: "Whether workspaces with nothing open still get a button." },
            { key: "bold", label: "Bold labels", type: "bool", fallback: true },
            { key: "tagScale", label: "Button size", type: "float",
              from: 0.8, to: 2.5, step: 0.1, decimals: 1, unit: "×", fallback: 1.3, group: "appearance",
              description: "1.0× matches the bar text." },
            { key: "underlineHeight", label: "Focus underline", type: "int",
              from: 0, to: 8, unit: "px", fallback: 2, group: "appearance", description: "Set to 0 to hide it." },
            { key: "itemSpacing", label: "Between buttons", type: "int",
              from: 0, to: 20, unit: "px", fallback: 4, group: "appearance" },
            { key: "tagPadding", label: "Inside each button", type: "int",
              from: 0, to: 24, unit: "px", fallback: 4, group: "appearance" },
            { key: "activeColor", label: "Focused workspace and underline", type: "palette", fallback: "auto", group: "appearance" },
            { key: "visibleColor", label: "On another monitor", type: "palette", fallback: "auto", group: "appearance" },
            { key: "urgentColor", label: "Wants attention", type: "palette", fallback: "auto", group: "appearance" },
            { key: "occupiedColor", label: "Has windows", type: "palette", fallback: "auto", group: "appearance" },
            { key: "vacantColor", label: "Empty", type: "palette", fallback: "auto", group: "appearance" },
            { key: "hoverColor", label: "Under the pointer", type: "palette", fallback: "auto", group: "appearance" },
            { key: "scrollEnabled", label: "Scroll to switch", type: "bool", fallback: false, group: "actions", description: "Scroll over the buttons to move between workspaces." },
            { key: "reverseScroll", label: "Reverse scrolling", type: "bool", fallback: false, group: "actions", showIf: "scrollEnabled" },
            root.action("middle", "none"),
            root.action("right", "none"),
            { type: "note", text: "Leave a field blank to use the default marker.", group: "advanced" },
            { key: "focusedGlyph", label: "Focused workspace", type: "text", fallback: "", group: "advanced" },
            { key: "visibleGlyph", label: "On another monitor", type: "text", fallback: "", group: "advanced" },
            { key: "urgentGlyph", label: "Wants attention", type: "text", fallback: "", group: "advanced" },
            { key: "otherGlyph", label: "Other workspaces", type: "text", fallback: "", group: "advanced" }
        ] },

        { type: "windowTitle", name: "Window title", icon: "window", file: "WindowTitle.qml", clickHint: {}, options: [
            { key: "maxWidth", label: "Widest it gets", type: "int", from: 80, to: 900, unit: "px", fallback: 360, group: "main",
              description: "Longer titles are cut short with \"…\"." },
            { key: "prefix", label: "Text before", type: "text", fallback: "| ", group: "appearance",
              description: "Shown before the icon and the title, like | ." },
            { key: "colorTitle", label: "Coloured title", type: "bool", fallback: false, group: "appearance",
              description: "The title in the widget's colour (below) instead of the bar's text colour." }
        ] },

        { type: "clock", name: "Clock", icon: "clock", file: "Clock.qml", clickHint: { left: "Show the calendar" }, options: [
            { key: "show", label: "Show", type: "parts", store: "array", reorderable: true, min: 1,
              fallback: ["day", "date", "time"], description: "Click a part to show or hide it; ‹ › on a shown one moves it.",
              parts: [{ value: "day", label: "Weekday", sample: "Monday" },
                      { value: "date", label: "Date", sample: "January 5, 2026" },
                      { value: "time", label: "Time", sample: "03:04 PM" }] },
            { key: "weekdayFormat", label: "Weekday", type: "format", engine: "qtdate", fallback: "dddd",
              showIf: { key: "show", has: "day" }, tokens: root.qtTokens(["dddd", "ddd"]),
              choices: [{ value: "dddd", label: "Monday" }, { value: "ddd", label: "Mon" }] },
            { key: "dateFormat", label: "Date", type: "format", engine: "qtdate", fallback: "MMMM d, yyyy",
              showIf: { key: "show", has: "date" }, tokens: root.qtTokens(["d", "dd", "MMMM", "MMM", "M", "MM", "yyyy", "yy"]),
              choices: [{ value: "MMMM d, yyyy", label: "January 5, 2026" },
                        { value: "MMM d", label: "Jan 5" },
                        { value: "d MMMM", label: "5 January" },
                        { value: "yyyy-MM-dd", label: "2026-01-05" },
                        { value: "d/M/yyyy", label: "5/1/2026" }] },
            { key: "timeFormat", label: "Time", type: "format", engine: "qtdate", fallback: "hh:mm AP",
              showIf: { key: "show", has: "time" }, tokens: root.qtTokens(["h", "hh", "H", "HH", "mm", "ss", "AP", "ap"]),
              choices: [{ value: "hh:mm AP", label: "03:04 PM" },
                        { value: "h:mm AP", label: "3:04 PM" },
                        { value: "HH:mm", label: "15:04 (24-hour)" },
                        { value: "HH:mm:ss", label: "15:04:05 (24-hour)" }] },
            { key: "colorText", label: "Coloured text", type: "bool", fallback: false, group: "appearance",
              description: "The text in the widget's colour (below) instead of the bar's text colour." },
            { key: "dayIcon", label: "Calendar icon", type: "bool", fallback: true, group: "appearance",
              description: "A small calendar before the weekday." },
            { key: "timeIcon", label: "Clock icon", type: "bool", fallback: true, group: "appearance",
              description: "A small clock before the time." },
            root.action("left", "calendar", root.clockClicks),
            root.action("middle", "none", root.clockClicks),
            root.action("right", "none", root.clockClicks)
        ] },

        { type: "weather", name: "Weather", icon: "temp", file: "Weather.qml", clickHint: { left: "Show the forecast" }, options: [
            { key: "shown", label: "Show", type: "parts", store: "keys", group: "main",
              parts: [{ key: "showCity", label: "Town", fallback: false, sample: "Paris" },
                      { key: "showCondition", label: "Sky", fallback: false, sample: "Cloudy" },
                      { key: "showUnit", label: "°C / °F", fallback: true, sample: "14°C" },
                      { key: "showFeelsLike", label: "Feels like", fallback: false, sample: "feels 12°" }] }
        ] },

        { type: "media", name: "Media player", icon: "music", file: "Media.qml", preview: "sample", clickHint: { left: "Show the player (its buttons play, pause and skip)" }, options: [
            { key: "format", label: "What to show", type: "format", fallback: "{artist} - {title}",
              tokens: [{ token: "title", label: "Song or video title", sample: "Song title" },
                       { token: "artist", label: "Artist", sample: "Artist" },
                       { token: "album", label: "Album", sample: "Album" },
                       { token: "player", label: "The app playing it", sample: "Spotify" }],
              choices: [{ value: "{artist} - {title}", label: "Artist - Title" },
                        { value: "{title}", label: "Title only" },
                        { value: "{title} — {artist}", label: "Title — Artist" },
                        { value: "{player}: {title}", label: "Player: Title" }], description: "What the bar says about the song or video." },
            { key: "hideWhenPaused", label: "Hide when paused", type: "bool", fallback: false,
              description: "Only on the bar while something plays." },
            { key: "maxWidth", label: "Widest it gets", type: "int", from: 80, to: 600, unit: "px", fallback: 250, group: "appearance",
              description: "Longer text is cut short with \"…\"." },
            { key: "showControls", label: "Previous / play / next buttons", type: "bool", fallback: true, group: "appearance" },
            { key: "visualizer", label: "Dancing bars", type: "choice", choices: [{ value: "both", label: "Bar and popup" }, { value: "bar", label: "On the bar" }, { value: "popup", label: "In the popup" }, { value: "off", label: "Off" }],
              fallback: "both", group: "appearance", description: "Bars that move with the sound. The popup opens when you click the song." },
            { key: "vizBars", label: "Bars on the bar", type: "int", from: 4, to: 16, fallback: 8, group: "appearance",
              showIf: { key: "visualizer", in: ["both", "bar"] } },
            { key: "maxChars", label: "Longest text", type: "int", from: 8, to: 120, unit: "chars", fallback: 35, advanced: true,
              description: "Cut short after this many letters, as well as at the width above." },
            { key: "preferredPlayer", label: "Preferred player", type: "text", fallback: "", advanced: true,
              description: "When several apps play, show this one: part of its name, like spotify or firefox. Empty: the first one." },
            root.action("left", "popup", root.mediaClicks, { description: "On the song's name; the buttons beside it keep their jobs." }),
            root.action("middle", "none", root.mediaClicks),
            root.action("right", "none", root.mediaClicks),
            root.action("scroll", "none", [{ value: "skip", label: "Change the song (down: next, up: previous)" },
                                           { value: "seek", label: "Move through the song, 5 s per step" }])
        ] },

        { type: "sysMonitor", name: "System monitor", icon: "cpu", file: "SysMonitor.qml", clickHint: { left: "Show the details" }, options: [
            { key: "devices", label: "Show", type: "parts", store: "keys",
              description: "Each one is a reading on the bar. The graphics card needs an AMD card.",
              parts: [{ key: "showCpu", label: "Processor", fallback: true, sample: "CPU" },
                      { key: "showMemory", label: "Memory", fallback: true, sample: "RAM" },
                      { key: "showGpu", label: "Graphics card", fallback: true, sample: "GPU" }] },
            { key: "cpuParts", label: "Processor shows", type: "parts", store: "keys", showIf: "showCpu",
              parts: [{ key: "cpuUsage", label: "Usage", fallback: true, sample: "12%" },
                      { key: "showTemp", label: "Temperature", fallback: true, sample: "45\u00b0C" },
                      { key: "cpuClock", label: "Speed", fallback: false, sample: "2.40GHz" }] },
            { type: "note", text: "Your own text under Advanced replaces these.", showIf: "cpuCustom" },
            { key: "memParts", label: "Memory shows", type: "parts", store: "keys", showIf: "showMemory",
              parts: [{ key: "memUsage", label: "Usage", fallback: true, sample: "40%" },
                      { key: "memUsed", label: "Used / total", fallback: false, sample: "12/32GB" }] },
            { type: "note", text: "Your own text under Advanced replaces these.", showIf: "memCustom" },
            { key: "gpuParts", label: "Graphics card shows", type: "parts", store: "keys", showIf: "showGpu",
              parts: [{ key: "gpuUsage", label: "Usage", fallback: true, sample: "8%" },
                      { key: "showGpuTemp", label: "Temperature", fallback: true, sample: "52\u00b0C" },
                      { key: "gpuVram", label: "Video memory", fallback: false, sample: "3.1/16GB" }] },
            { type: "note", text: "Your own text under Advanced replaces these.", showIf: "gpuCustom" },
            { key: "labelStyle", label: "Mark each reading with", type: "preset", fallback: "icon", allowCustom: false, group: "appearance",
              choices: [{ value: "icon", label: "Icon" }, { value: "text", label: "Text (CPU, RAM, GPU)" },
                        { value: "none", label: "None" }] },
            { key: "usageLevels", label: "Usage colours", type: "threshold", group: "appearance",
              keys: { warn: "warnPct", high: "highPct", crit: "critPct" }, fallback: { warn: 50, high: 65, crit: 80 },
              from: 0, to: 100, unit: "%", direction: "up",
              description: "How busy the processor and graphics card are, and how full the memory is." },
            { key: "cpuTempLevels", label: "Processor heat colours", type: "threshold", group: "appearance", showIf: "showCpu",
              keys: { warn: "cpuTempWarn", high: "cpuTempHigh", crit: "cpuTempCrit" }, fallback: { warn: 65, high: 75, crit: 100 },
              from: 30, to: 110, unit: "\u00b0C", direction: "up" },
            { key: "gpuTempLevels", label: "Graphics card heat colours", type: "threshold", group: "appearance", showIf: "showGpu",
              keys: { warn: "gpuTempWarn", high: "gpuTempHigh", crit: "gpuTempCrit" }, fallback: { warn: 70, high: 85, crit: 100 },
              from: 30, to: 110, unit: "\u00b0C", direction: "up" },
            { section: "Your own text", group: "advanced" },
            { type: "note", text: "Text set here replaces that part's switches. Usage and temperature keep their colours." },
            { key: "cpuCustom", label: "Processor", type: "format", fallback: "", allowEmpty: true, emptyLabel: "Off: use the switches",
              showIf: "showCpu", tokens: [{ token: "pct", label: "Usage", sample: "12%" },
                                          { token: "temp", label: "Temperature", sample: "45\u00b0C" },
                                          { token: "ghz", label: "Speed in GHz", sample: "2.40" },
                                          { token: "cores", label: "Number of cores", sample: "16" }] },
            { key: "memCustom", label: "Memory", type: "format", fallback: "", allowEmpty: true, emptyLabel: "Off: use the switches",
              showIf: "showMemory", tokens: [{ token: "pct", label: "Usage", sample: "40%" },
                                             { token: "used", label: "Used, in GB", sample: "12" },
                                             { token: "total", label: "Total, in GB", sample: "32" },
                                             { token: "free", label: "Free, in GB", sample: "20" }] },
            { key: "gpuCustom", label: "Graphics card", type: "format", fallback: "", allowEmpty: true, emptyLabel: "Off: use the switches",
              showIf: "showGpu", tokens: [{ token: "pct", label: "Usage", sample: "8%" },
                                          { token: "temp", label: "Temperature", sample: "52\u00b0C" },
                                          { token: "vram", label: "Video memory used, in GB", sample: "3.1" },
                                          { token: "vramTotal", label: "Video memory, in GB", sample: "16" }] },
            root.action("left", "popup", root.sysMonitorClicks),
            root.action("middle", "none", root.sysMonitorClicks),
            root.action("right", "none", root.sysMonitorClicks)
        ] },

        { type: "audio", name: "Audio", icon: "vol-high", file: "Audio.qml", clickHint: { left: "Mute or unmute", right: "Show the volume and devices", scroll: "Change the volume" }, options: [
            { key: "showPercent", label: "Show the volume number", type: "bool", fallback: true },
            { key: "muteLabel", label: "Muted text", type: "text", fallback: "MUTE", description: "Shown instead of the volume while sound is muted." },
            root.action("left", "mute", root.audioClicks),
            root.action("middle", "none", root.audioClicks),
            root.action("right", "popup", root.audioClicks),
            root.action("scroll", "volume", [{ value: "volume", label: "Change the volume" }]),
            { key: "scrollStep", label: "Change per scroll", type: "int", from: 1, to: 25, unit: "%", fallback: 5, group: "actions",
              showIf: { key: "onScroll", is: "volume" }, description: "How much one scroll over the widget changes the volume." },
            { key: "maxVolume", label: "Loudest allowed", type: "int", from: 100, to: 150, unit: "%", fallback: 100, advanced: true, description: "Above 100% makes quiet things louder, but can sound distorted." }
        ] },

        { type: "systemTray", name: "System tray", icon: "window", file: "SystemTray.qml", clickHint: { left: "Open the app (or its menu)", middle: "The app's second action", right: "The app's menu", scroll: "Passed to the app" },
          look: { surface: true, decoration: true, color: true, icon: false }, options: [
            { key: "hideWhenEmpty", label: "Hide when there are no icons", type: "bool", fallback: true, group: "main" },
            { key: "showPassive", label: "Show inactive tray icons", type: "bool", fallback: false, group: "main",
              description: "Some apps keep an icon here even while they are idle." },
            { key: "iconSize", label: "Icon size", type: "int", from: 10, to: 40, unit: "px", fallback: 20, group: "appearance" },
            { key: "itemSpacing", label: "Space between icons", type: "int", from: 0, to: 20, unit: "px", fallback: 4, group: "appearance" },
            { key: "tintSymbolic", label: "Recolour plain icons", type: "bool", fallback: true, group: "appearance",
              description: "One-colour (symbolic) icons in the bar's text colour. Off: as the app draws them." }
        ] },

        { type: "diskUsage", name: "Disks", icon: "disk", file: "DiskUsage.qml", clickHint: { left: "Show the drives" }, options: [
            { key: "mounts", label: "Drives to show", type: "multi", choicesFrom: "mounts", fallback: ["/"],
              emptyText: "No drives found yet." },
            { key: "shown", label: "Each drive shows", type: "parts", store: "keys",
              parts: [{ key: "showPercent", label: "How full", fallback: true, sample: "45%" },
                      { key: "showUsed", label: "Used / total", fallback: false, sample: "120G/500G" },
                      { key: "showFree", label: "Free space", fallback: false, sample: "380G free" }] },
            { type: "note", text: "Your own text (under Advanced) is set, so these are ignored. Clear it to use them again.",
              showIf: "custom" },
            { key: "labelStyle", label: "Mark each drive with", type: "preset", fallback: "icon", allowCustom: false, group: "appearance",
              choices: [{ value: "icon", label: "Icon (plus the name when several)" },
                        { value: "name", label: "Drive name" }, { value: "none", label: "None" }] },
            { key: "levels", label: "Warning colours", type: "threshold", group: "appearance",
              keys: { warn: "warnPct", high: "highPct", crit: "critPct" }, fallback: { warn: 60, high: 80, crit: 90 },
              from: 0, to: 100, unit: "%", direction: "up", description: "How full a drive is." },
            { key: "custom", label: "Your own text", type: "format", fallback: "", legacyKey: "format", advanced: true,
              allowEmpty: true, emptyLabel: "Off: use the switches",
              description: "Replaces the switches. Sizes are in GB.",
              tokens: [{ token: "pct", label: "How full", sample: "45%" },
                       { token: "used", label: "Used, in GB", sample: "120" },
                       { token: "total", label: "Size, in GB", sample: "500" },
                       { token: "free", label: "Free, in GB", sample: "380" },
                       { token: "name", label: "Drive name", sample: "root" }] },
            // Older single-drive widgets: kept so their settings survive a save.
            { key: "path", type: "text", fallback: "", hidden: true },
            { key: "format", type: "text", fallback: "", hidden: true }
        ] },

        { type: "network", name: "Network speed", icon: "net", file: "Network.qml", clickHint: { left: "Show both speeds" }, options: [
            { key: "format", label: "What to show", type: "format", fallback: "↓{rx} ↑{tx}",
              tokens: [{ token: "rx", label: "Download speed", sample: "1.2MB/s" },
                       { token: "tx", label: "Upload speed", sample: "64.0KB/s" }],
              choices: [{ value: "↓{rx} ↑{tx}", label: "↓ Down ↑ Up" },
                        { value: "{rx} / {tx}", label: "Down / Up" },
                        { value: "↓{rx}", label: "Download only" },
                        { value: "↑{tx}", label: "Upload only" }], description: "How fast data is coming in (↓) and going out (↑)." },
            { key: "units", label: "Speeds in", type: "choice", fallback: "bytes", group: "appearance",
              choices: [{ value: "bytes", label: "Bytes (MB/s)" }, { value: "bits", label: "Bits (Mb/s)" }],
              description: "Internet plans are usually sold in bits per second (Mb/s)." }
        ] },

        { type: "uptime", name: "Uptime", icon: "uptime", file: "Uptime.qml", clickHint: {}, options: [
            { key: "format", label: "What to show", type: "preset", fallback: "auto", allowCustom: false,
              choices: [{ value: "auto", label: "3d 4h 20m (skip zero units)" },
                        { value: "dhm", label: "0d 4h 20m (always days)" },
                        { value: "hm", label: "76h 20m (hours)" },
                        { value: "d", label: "3d (days only)" },
                        { value: "long", label: "3 days, 4 hours, 20 minutes" }] },
            { key: "intervalSec", label: "Update every", type: "int", from: 10, to: 3600, unit: "s", fallback: 60, advanced: true,
              presets: [{ value: 30, label: "30 s" }, { value: 60, label: "1 min" }, { value: 300, label: "5 min" }],
              description: "It counts whole minutes, so under a minute changes little." }
        ] },

        { type: "clipboard", name: "Clipboard", icon: "clipboard", file: "Clipboard.qml", preview: "sample", options: [
            { key: "hideWhenOff", label: "Hide when the history is off", type: "bool", fallback: false, group: "main",
              description: "Off: it says \"off\" while CopyQ isn't available." },
            root.action("left", "open", root.clipboardClicks),
            root.action("middle", "none", root.clipboardClicks),
            root.action("right", "clear", root.clipboardClicks),
            { key: "intervalSec", label: "Check every", type: "int", from: 1, to: 60, unit: "s", fallback: 2, advanced: true,
              presets: [{ value: 1, label: "1 s" }, { value: 2, label: "2 s" }, { value: 5, label: "5 s" }, { value: 10, label: "10 s" }],
              description: "Clipboard widgets share a count. The shortest interval on the bar sets how often it checks." }
        ] },

        { type: "visualizer", name: "Audio visualiser", icon: "music", file: "Visualizer.qml", preview: "sample", clickHint: {},
          look: { icon: false }, options: [
            { key: "bars", label: "Number of bars", type: "int", from: 4, to: 32, fallback: 12, group: "main" },
            { key: "alwaysOn", label: "Keep running when nothing plays", type: "bool", fallback: false, group: "main",
              description: "Uses a little more power. Off: it takes no room while nothing plays." },
            { key: "barWidth", label: "Bar thickness", type: "int", from: 2, to: 8, unit: "px", fallback: 3, group: "appearance" }
        ] },

        { type: "privacy", name: "Privacy indicator", icon: "mic", file: "Privacy.qml", preview: "sample", clickHint: { left: "Show which apps" }, options: [
            { key: "watch", label: "Lights up for", type: "parts", store: "keys", group: "main", min: 1,
              description: "It takes no room while none of these is in use.",
              parts: [{ key: "showMic", label: "Microphone", fallback: true },
                      { key: "showCamera", label: "Camera", fallback: true }] }
        ] },

        { type: "keybindsButton", name: "Keybinds", icon: "help", file: "KeybindsButton.qml", requires: "keybindList", options: [
            root.action("left", "open", root.openClick("Open the keyboard shortcuts")),
            root.action("middle", "none", root.openClick("Open the keyboard shortcuts")),
            root.action("right", "none", root.openClick("Open the keyboard shortcuts"))
        ] },

        { type: "notepad", name: "Notepad", icon: "note", file: "Notepad.qml", options: [
            root.action("left", "open", root.openClick("Open the notepad")),
            root.action("middle", "none", root.openClick("Open the notepad")),
            root.action("right", "none", root.openClick("Open the notepad"))
        ] },

        { type: "colorPicker", name: "Colour picker", icon: "picker", file: "ColorPicker.qml", clickHint: { left: "Pick a colour from the screen" }, options: [
            { key: "copyAs", label: "Copy as", type: "choice", fallback: "hex", group: "main",
              choices: [{ value: "hex", label: "#1e90ff" }, { value: "HEX", label: "#1E90FF" },
                        { value: "rgb", label: "rgb(30, 144, 255)" }, { value: "hsl", label: "hsl(210, 100%, 56%)" }],
              description: "How the picked colour goes to the clipboard." },
            { key: "showLast", label: "Show the last colour picked", type: "bool", fallback: true, group: "appearance",
              description: "A small swatch next to the icon." }
        ] },

        { type: "keyboard", name: "Keyboard & Caps Lock", icon: "keyboard", file: "Keyboard.qml", preview: "sample", clickHint: { left: "Switch to the next layout listed" }, options: [
            { key: "showLayout", label: "Show the layout (like US)", type: "bool", fallback: true },
            { key: "layouts", label: "Layouts to switch between", type: "text", fallback: "", description: "Keyboard layouts to switch between when you click it, separated by commas (for example: us, de)." },
            { key: "capsOsd", label: "Popup for Caps Lock", type: "bool", fallback: true, description: "Show a popup when Caps Lock turns on or off." },
            { key: "showNum", label: "Show Num Lock too", type: "bool", fallback: false },
            root.action("left", "next", root.keyboardClicks, { description: "Switching needs two or more layouts listed above." }),
            root.action("middle", "none", root.keyboardClicks),
            root.action("right", "none", root.keyboardClicks),
            root.action("scroll", "none", [{ value: "cycle", label: "Switch layout (down: next, up: previous)" }])
        ] },

        { type: "runningApps", name: "Running apps", icon: "window", file: "RunningApps.qml", preview: "sample", clickHint: { left: "Go to that window" }, requires: "windows",
          look: { icon: false }, options: [
            { key: "scope", label: "Which apps", type: "choice", choices: [{ value: "workspace", label: "This workspace" }, { value: "output", label: "This monitor" }, { value: "all", label: "Everywhere" }], fallback: "workspace",
              group: "main", description: "Which open windows get an icon." },
            { key: "iconSize", label: "Icon size", type: "int", from: 12, to: 28, unit: "px", fallback: 18, group: "appearance" },
            { key: "itemSpacing", label: "Space between icons", type: "int", from: 0, to: 20, unit: "px", fallback: 6, group: "appearance" },
            { key: "focusDecoration", label: "Focus decoration", type: "choice", fallback: "underline", group: "appearance",
              choices: [{ value: "underline", label: "Underline" }, { value: "highlight", label: "Highlight" },
                        { value: "box", label: "Box" }, { value: "bubble", label: "Bubble" }],
              description: "How to mark the icon of the focused window." },
            { key: "dimUnfocused", label: "Fade the other windows", type: "bool", fallback: true, group: "appearance",
              description: "Icons of windows you aren't using are dimmer." }
        ] },

        { type: "temperature", name: "Temperature", icon: "temp", file: "Temperature.qml", clickHint: { left: "Show every sensor" }, options: [
            { key: "source", label: "Sensor", type: "choice", choices: [{ value: "cpu", label: "Processor" }, { value: "gpu", label: "Graphics card" }], fallback: "cpu",
              showIf: { key: "sensorId", is: "" }, description: "Which part's temperature to show." },
            { key: "sensorId", label: "Other sensor", type: "preset", choicesFrom: "sensors", fallback: "",
              choices: [{ value: "", label: "None: the one above" }],
              description: "Any other sensor, like a drive. It replaces the choice above." },
            { key: "showLabel", label: "Show the sensor's name", type: "bool", fallback: false, group: "appearance" },
            { key: "levels", label: "Heat colours", type: "threshold", group: "appearance",
              keys: { warn: "warn", high: "high", crit: "crit" }, fallback: { warn: 65, high: 75, crit: 90 },
              from: 30, to: 110, unit: "\u00b0C", direction: "up", description: "The reading changes colour as it gets hotter." }
        ] },

        { type: "powerProfile", name: "Power profile", icon: "profile-balanced", file: "PowerProfile.qml", preview: "sample", options: [
            { key: "showName", label: "Show the profile's name", type: "bool", fallback: false, group: "main",
              description: "Like \"Balanced\" next to the icon. Needs power-profiles-daemon." },
            root.action("left", "popup", root.powerProfileClicks),
            root.action("middle", "none", root.powerProfileClicks),
            root.action("right", "none", root.powerProfileClicks),
            root.action("scroll", "none", [{ value: "cycle", label: "Switch profile (up: faster, down: quieter)" }])
        ] },

        { type: "idleInhibitor", name: "Keep awake", icon: "coffee", file: "IdleInhibitor.qml", options: [
            { key: "showLabel", label: "Show \"Awake\" / \"Idle\" text", type: "bool", fallback: false, group: "main",
              description: "Idle: the screen blanks and sleeps as set in Settings → Screen & power." },
            root.action("left", "popup", root.idleClicks),
            root.action("middle", "none", root.idleClicks),
            root.action("right", "none", root.idleClicks)
        ] },

        { type: "brightness", name: "Brightness", icon: "bright-high", file: "Brightness.qml", preview: "sample", clickHint: { left: "Show the brightness slider" }, options: [
            { key: "minPercent", label: "Lowest brightness", type: "int", from: 0, to: 50, unit: "%", fallback: 1, group: "main",
              description: "The lowest the slider goes, so the screen never goes fully dark." },
            root.action("left", "popup", root.brightnessClicks),
            root.action("middle", "none", root.brightnessClicks),
            root.action("right", "none", root.brightnessClicks),
            root.action("scroll", "none", [{ value: "adjust", label: "Change the brightness" }]),
            { key: "scrollStep", label: "Change per scroll", type: "int", from: 1, to: 25, unit: "%", fallback: 5, group: "actions",
              showIf: { key: "onScroll", is: "adjust" }, description: "How much one scroll over the widget changes the brightness." },
            { key: "command", label: "Program", type: "text", fallback: "brightnessctl", advanced: true,
              description: "The program used to change brightness. Leave this unless the slider does nothing." },
            { key: "intervalSec", label: "Check every", type: "int", from: 1, to: 120, unit: "s", fallback: 5, advanced: true,
              presets: [{ value: 2, label: "2 s" }, { value: 5, label: "5 s" }, { value: 10, label: "10 s" }, { value: 30, label: "30 s" }],
              description: "How often it re-reads the brightness, in case something else changed it." }
        ] },

        { type: "battery", name: "Battery", icon: "power", file: "Battery.qml", preview: "sample", clickHint: { left: "Show the battery details" }, options: [
            { key: "shown", label: "Show", type: "parts", store: "keys",
              parts: [{ key: "showPercent", label: "Percent", fallback: true, sample: "80%" },
                      { key: "showTime", label: "Time left", fallback: false, sample: "2h 30m" }] },
            { key: "hideWhenFull", label: "Hide when full and plugged in", type: "bool", fallback: false },
            { key: "levels", label: "Warning colours", type: "threshold", group: "appearance",
              keys: { warn: "warnPct", high: "lowPct", crit: "critPct" }, fallback: { warn: 50, high: 30, crit: 15 },
              from: 0, to: 100, unit: "%", direction: "down",
              description: "The reading changes colour as the battery runs down; green while charging." }
        ] },

        { type: "headset", name: "Headset", icon: "headset", file: "Headset.qml", preview: "sample", clickHint: { left: "Show the headset's battery and lights" }, options: [
            { key: "showPercent", label: "Show the battery number", type: "bool", fallback: true, group: "main",
              description: "Off: only the icon. It is hidden while no headset is connected." },
            { key: "intervalSec", label: "Check every", type: "int", from: 10, to: 600, unit: "s", fallback: 60, advanced: true,
              presets: [{ value: 30, label: "30 s" }, { value: 60, label: "1 min" }, { value: 300, label: "5 min" }],
              description: "How often it asks headsetcontrol for the battery level." }
        ] },

        { type: "themeSwitcher", name: "Quick theme", icon: "theme", file: "ThemeSwitcher.qml", clickHint: { left: "Show themes and wallpapers" }, options: [
            { key: "sections", label: "Tabs to show", type: "parts", store: "keys", group: "main",
              description: "Looks restore saved colours and wallpapers. A wallpaper from the widget goes on every monitor.",
              parts: [{ key: "showPresets", label: "Looks", fallback: true },
                      { key: "showColours", label: "Colour themes", fallback: true },
                      { key: "showWallpapers", label: "Wallpapers", fallback: true }] },
            { key: "closeOnPick", label: "Close after picking", type: "bool", fallback: false, group: "main",
              description: "Close the dropdown once you pick a colour theme or a wallpaper (a preset always closes it)." },
            { key: "wallpaperColumns", label: "Wallpapers per row", type: "int", group: "appearance", showIf: "showWallpapers",
              from: 1, to: 4, fallback: 2, description: "Fewer per row makes each picture bigger." },
            { key: "popupWidth", label: "Dropdown width", type: "int", advanced: true,
              from: 300, to: 900, unit: "px", fallback: 460, description: "How wide the dropdown is." },
            { key: "maxPopupHeight", label: "Dropdown height", type: "int", advanced: true,
              from: 120, to: 1200, unit: "px", fallback: 560, description: "How tall the dropdown gets before it scrolls." }
        ] },

        { type: "controlCenter", name: "Control Center", icon: "settings", file: "ControlCenter.qml", clickHint: { left: "Open the Control Center", right: "Turn Do Not Disturb on or off" }, options: [
            { key: "indicators", label: "Show", type: "parts", store: "keys", group: "main",
              parts: [{ key: "showNetwork", label: "Network", fallback: true },
                      { key: "showBluetooth", label: "Bluetooth", fallback: true },
                      { key: "showNotifications", label: "Notification count", fallback: true },
                      { key: "showUpdates", label: "Update count", fallback: true }] },
            { key: "showNetworkName", label: "Wi-Fi network's name", type: "bool", fallback: false, group: "main", showIf: "showNetwork" },
            { key: "updatesOnlyWhenAvailable", label: "Only when there are updates", type: "bool", fallback: true,
              group: "main", showIf: "showUpdates" },
            { key: "openOn", label: "Opens to", type: "choice", group: "actions",
              choices: [{ value: "last", label: "Where I left it" }, { value: "network", label: "Network" },
                        { value: "bluetooth", label: "Bluetooth" }, { value: "notifications", label: "Notifications" },
                        { value: "updates", label: "Updates" }], fallback: "last", description: "Which page the Control Center shows when you open it." },
            root.action("left", "open", root.controlCenterClicks),
            root.action("middle", "none", root.controlCenterClicks),
            root.action("right", "dnd", root.controlCenterClicks)
        ] },

        { type: "notifications", name: "Notifications", icon: "notif", file: "Notifications.qml", preview: "sample", clickHint: { left: "Show the notifications", right: "Turn Do Not Disturb on or off" }, options: [
            { key: "hideWhenZero", label: "Hide when there are none", type: "bool", fallback: false },
            root.action("left", "popup", root.notificationClicks),
            root.action("middle", "none", root.notificationClicks),
            root.action("right", "dnd", root.notificationClicks)
        ] },

        { type: "menu", name: "Launcher button", icon: "apps", file: "Menu.qml", options: [
            { key: "glyph", label: "Symbol", type: "text", fallback: "", group: "appearance",
              description: "A character shown instead of the icon, like \u2630. Empty: the apps icon in your icon style." },
            root.action("left", "open", root.openClick("Open the app launcher")),
            root.action("middle", "none", root.openClick("Open the app launcher")),
            root.action("right", "none", root.openClick("Open the app launcher"))
        ] },

        { type: "settings", name: "Settings", icon: "settings", file: "Settings.qml", options: [
            root.action("left", "open", root.openClick("Open Settings")),
            root.action("middle", "none", root.openClick("Open Settings")),
            root.action("right", "none", root.openClick("Open Settings"))
        ] },

        { type: "wallpaper", name: "Wallpapers", icon: "wallpaper", file: "Wallpaper.qml", options: [
            root.action("left", "open", root.openClick("Open the wallpapers")),
            root.action("middle", "none", root.openClick("Open the wallpapers")),
            root.action("right", "none", root.openClick("Open the wallpapers"))
        ] },

        { type: "power", name: "Power", icon: "power", file: "Power.qml", options: [
            root.action("left", "open", root.openClick("Open the power menu")),
            root.action("middle", "none", root.openClick("Open the power menu")),
            root.action("right", "none", root.openClick("Open the power menu"))
        ] },

        { type: "separator", name: "Spacer / Separator", icon: "", file: "Separator.qml", clickHint: {},
          look: { surface: false, decoration: false, color: true, icon: false }, options: [
            { key: "width", label: "Width", type: "int", from: 2, to: 400, unit: "px", fallback: 12, group: "main",
              presets: [{ value: 6, label: "6px" }, { value: 12, label: "12px" }, { value: 18, label: "18px" },
                        { value: 24, label: "24px" }, { value: 50, label: "50px" }],
              description: "How much space it takes on the bar." },
            { key: "hideGlyph", label: "No symbol", type: "bool", fallback: false, group: "main", description: "Just empty space, with no symbol in it." },
            { key: "glyph", label: "Symbol", type: "text", fallback: "", group: "main", description: "Shown in the middle of the space, like | or •." },
            { key: "glyphSize", label: "Symbol size", type: "int", from: 0, to: 32, unit: "px", fallback: 0, group: "appearance",
              presets: [{ value: 0, label: "Bar text" }, { value: 10, label: "10px" }, { value: 14, label: "14px" }, { value: 18, label: "18px" }],
              description: "Bar text: the size of the bar's text." }
        ] },

        { type: "custom", name: "Custom", icon: "window", file: "Custom.qml", clickHint: { left: "Run its click command, if one is set" }, preview: "sample", previewSample: "\u2026output\u2026",
          look: { icon: false }, options: [
            { type: "note", text: "Commands run as you, through sh -c.", group: "main" },
            { key: "command", label: "Command", type: "text", fallback: "", group: "main", description: "A terminal command. The first line it prints is shown on the bar." },
            { key: "intervalMs", label: "Run again every", type: "int", from: 1, to: 60, step: 0.1, decimals: 3, unit: "s",
              scale: 1000, fallback: 5000, group: "main",
              presets: [{ value: 1000, label: "1 s" }, { value: 5000, label: "5 s" }, { value: 30000, label: "30 s" }, { value: 60000, label: "1 min" }],
              description: "How often the command runs again." },
            { key: "label", label: "Text when the output is empty", type: "text", fallback: "", group: "main", description: "Shown on the bar while the command prints nothing (or hasn't run yet)." },
            { key: "icon", label: "Icon", type: "text", fallback: "", group: "appearance", description: "A symbol or emoji shown first (optional)." },
            root.action("left", "none", [], { legacyKey: "onClick" }),
            root.action("middle", "none"),
            root.action("right", "none"),
            root.action("scroll", "none"),
            // The older "When clicked, run" command: Left click reads it
            // (legacyKey); kept so a save doesn't drop it.
            { key: "onClick", type: "text", fallback: "", hidden: true }
        ] },

        { type: "spacer", name: "Spacer / Separator", icon: "", file: "Separator.qml", hidden: true, optionsFrom: "separator" }
    ]

    /// The user's widgets, from the watched folders below.
    property var userEntries: []
    /// [{ id, message }] for folders in the widgets dir that couldn't be used.
    property var userErrors: []
    /// Where they live (<config>/widgets).
    readonly property string userDir: Services.Paths.configDir + "/widgets"
    readonly property var allEntries: entries.concat(userEntries)

    readonly property var byType: {
        const map = {};
        for (const entry of allEntries) map[entry.type] = entry;
        return map;
    }
    /// The types offered in the editor, in display order: not hidden, and
    /// what they `require` is available.
    readonly property var types: allEntries.filter(entry => !entry.hidden && Services.Wm.has(entry.requires))
        .map(entry => entry.type)

    /// One plain sentence per type: what it shows or does. Settings → Bar →
    /// Widgets shows it in the Add list and on the widget's options page.
    readonly property var blurbs: ({
        workspaces: "Buttons for your workspaces (virtual desktops); click one to switch to it.",
        windowTitle: "The name of the window you're using.",
        clock: "The time and date. Click it for a calendar.",
        weather: "The current temperature and sky. Set your city under Shell → Weather.",
        media: "What's playing in your music or video app, with play/pause.",
        sysMonitor: "How busy your processor, memory and graphics card are.",
        audio: "Your volume. Scroll over it to change it, click to mute, right-click for a slider.",
        systemTray: "Small icons that apps like Discord or Steam add while they run.",
        diskUsage: "How full your drives are.",
        network: "How fast data is going up and down right now.",
        uptime: "How long the computer has been on.",
        clipboard: "How many items you've copied. Click to open your clipboard history.",
        visualizer: "Bars that dance to whatever is playing.",
        privacy: "Lights up while an app is using your microphone or camera.",
        keybindsButton: "Shows your keyboard shortcuts.",
        notepad: "A quick scratch pad for notes.",
        colorPicker: "Pick any colour on the screen and copy its code.",
        keyboard: "Your keyboard layout, and whether Caps Lock is on.",
        runningApps: "An icon for each open app, like a taskbar.",
        temperature: "A temperature from your sensors: the processor, the graphics card or another part.",
        powerProfile: "Switch between power saving, balanced and performance.",
        idleInhibitor: "A coffee cup: while it's on, the screen won't sleep.",
        brightness: "Your screen brightness. Click it for a slider.",
        battery: "How much battery is left (laptops).",
        headset: "Battery of a connected gaming headset (needs the headsetcontrol program).",
        themeSwitcher: "Preview the current desktop and switch looks, colour themes or wallpapers.",
        controlCenter: "Wi-Fi, Bluetooth, notifications and updates in one button.",
        notifications: "Your notifications, and Do Not Disturb.",
        menu: "Opens the app launcher.",
        settings: "Opens this Settings window.",
        wallpaper: "Opens the wallpaper picker.",
        power: "Lock, log out, restart or shut down.",
        separator: "Space or a divider between widgets.",
        custom: "Shows the output of your own command (for people comfortable with the terminal)."
    })
    function about(type) { return blurbs[type] ?? byType[type]?.about ?? ""; }
    function isUser(type) { return String(type).startsWith("user:"); }

    function has(type) { return byType[type] !== undefined; }
    function name(type) { return byType[type]?.name ?? type; }
    function icon(type) { return byType[type]?.icon ?? ""; }
    function options(type) {
        const entry = byType[type];
        return (entry?.optionsFrom ? byType[entry.optionsFrom]?.options : entry?.options) ?? [];
    }
    /// options(type) in the editor's form (OptionSpec.normalize: aliases,
    /// groups, legacy template presets as `format`).
    function rows(type) { return OptionSpec.normalize(options(type)); }
    // Value reads share the normalized schema until the catalog changes.
    readonly property var normalizedValueRows: new Map()
    onAllEntriesChanged: normalizedValueRows?.clear()
    function valueRows(type) {
        const raw = options(type);
        if (raw.length === 0) return raw;
        let normalized = normalizedValueRows.get(raw);
        if (normalized === undefined) {
            normalized = OptionSpec.normalize(raw);
            normalizedValueRows.set(raw, normalized);
        }
        return normalized;
    }
    /// The row that owns `key` (a plain row's key, a part's or a level's).
    function spec(type, key) {
        return rows(type).find(row => OptionSpec.keysOf(row).includes(key)) ?? null;
    }
    /// A widget's option value with the catalog's fallback:
    /// valueOf(root.instance, "timeFormat").
    function valueOf(instance, key) {
        return OptionSpec.valueOfKey(valueRows(instance?.type ?? ""), instance, key);
    }
    /// Every option of `type` for an instance, fallbacks filled in:
    /// { <key>: value } (valueOf for each stored key, nested ones too).
    /// Widgets bind one: `readonly property var opts: values("clock", instance)`.
    function values(type, instance) {
        return OptionSpec.values(valueRows(type), instance);
    }
    /// The type's `action` rows (what WidgetActions runs).
    function actionsFor(type) { return rows(type).filter(row => row.type === "action"); }
    /// "live" | "sample" | "drawn" (see the header).
    function previewMode(type) {
        const entry = byType[type];
        return entry?.preview ?? (isUser(type) ? "drawn" : "live");
    }
    /// What a picture of the bar shows next to the icon (BarPreview);
    /// undefined when nothing.
    function sample(type) { return samples[type]; }
    /// What the options editor's drawn/sample preview shows: the entry's
    /// `previewSample`, else sample(type).
    function previewSample(type) { return byType[type]?.previewSample ?? samples[type]; }
    /// What clicking does, for types whose clicks aren't action rows:
    /// `clickHint` is a line ("Shows the calendar"), or per gesture
    /// ({ left, middle, right, scroll, doubleLeft }; {} = clicks do nothing).
    function clickHintOf(type) {
        const entry = byType[type];
        return entry?.clickHint ?? byType[entry?.optionsFrom]?.clickHint;
    }
    /// What `gesture` does by the hint: its text, "Nothing" when the hint
    /// lists gestures but not this one, "" when the type gives no hint.
    function clickHintFor(type, gesture) {
        const hint = clickHintOf(type);
        if (typeof hint === "string")
            return gesture === "left" ? hint : "";
        return hint ? hint[gesture] ?? "Nothing" : "";
    }
    /// The hint as one line for the editor's Click & scroll card ("Click:
    /// Show the calendar · Right click: …"); "" when none or nothing happens.
    function clickHint(type) {
        const hint = clickHintOf(type);
        if (typeof hint === "string")
            return hint ? "Click: " + hint : "";
        const names = { left: "Click", middle: "Middle click", right: "Right click", scroll: "Scroll", doubleLeft: "Double click" };
        return Object.keys(names).filter(g => hint?.[g]).map(g => names[g] + ": " + hint[g]).join("  \u00b7  ");
    }
    /// Which shared look rows apply to the type.
    function look(type) {
        return Object.assign({ surface: true, decoration: true, color: true, icon: true },
            byType[type === "spacer" ? "separator" : type]?.look ?? {});
    }
    /// What a widget shows next to its icon in pictures of the bar; types
    /// not listed show only the icon, or their name when they have no icon.
    readonly property var samples: ({
        clock: "12:45", workspaces: "1  2  3", windowTitle: "Window title", audio: "45%",
        sysMonitor: "8%", temperature: "52°", diskUsage: "120/500GB", network: "1.2MB/s",
        battery: "80%", brightness: "60%", weather: "14°", keyboard: "us", uptime: "3h",
        media: "Song title", headset: "70%"
    })

    /// Loader source for a type, or "" for an unknown one.
    function url(type) {
        const entry = byType[type];
        if (!entry && isUser(type)) noteMissing(type);
        // ?v=<mtime>: a new URL after an edit, so the Loader builds the new
        // version instead of the engine's cached one (live reload).
        if (entry?.path) return entry.url + "?v=" + entry.mtime;
        return entry?.file ? Qt.resolvedUrl("../widgets/" + entry.file) : "";
    }

    /// Re-read the user's widgets folder. Runs at start, when Settings → Bar →
    /// Widgets opens, from IPC `reloadWidgets`, when a listed widget's files
    /// change, and when the bar needs a user widget it hasn't seen.
    /// The bar met a user widget the catalog doesn't know (its folder was made
    /// after the last scan): look again. At most once per type every few
    /// seconds, so a widget whose folder is gone can't make it scan in a loop;
    /// a later settings change still retries, for a folder made meanwhile.
    function noteMissing(type) {
        const now = Date.now();
        if (now - (missingAt[type] ?? -1e9) < 5000) return;
        missingAt[type] = now;   // plain bookkeeping: mutating emits nothing, on purpose
        Qt.callLater(rescanUser);
    }
    property var missingAt: ({})

    readonly property url userFolderUrl: "file://" + userDir.split("/").map(encodeURIComponent).join("/")

    function rescanUser() {
        // Qt cannot watch a directory that does not exist yet.
        if (!folders.count || !isWidgetFolder(folders.get(0, "filePath"))) {
            folders.folder = Qt.resolvedUrl("../");
            folders.folder = userFolderUrl;
        }
        for (let i = 0; i < manifests.count; i++)
            (manifests.objectAt(i) as Lib.UserWidgetManifest)?.reload();
    }

    function isWidgetFolder(path) {
        return typeof path === "string" && path.slice(0, path.lastIndexOf("/")) === userDir;
    }

    readonly property FolderListModel folders: FolderListModel {
        folder: root.userFolderUrl
        showFiles: false
        showDirs: true
        showDotAndDotDot: false
        sortCaseSensitive: true
    }

    readonly property Instantiator manifests: Instantiator {
        model: String(root.folders.folder) === String(root.userFolderUrl) ? root.folders : null
        delegate: Lib.UserWidgetManifest {
            required property string filePath
            folder: root.isWidgetFolder(filePath) ? filePath : ""
            onResultChanged: Qt.callLater(root.collectUserWidgets)
        }
        onObjectAdded: Qt.callLater(root.collectUserWidgets)
        onObjectRemoved: Qt.callLater(root.collectUserWidgets)
    }

    function collectUserWidgets() {
        const entries = [], errors = [];
        for (let i = 0; i < manifests.count; i++) {
            const manifest = manifests.objectAt(i) as Lib.UserWidgetManifest;
            if (!manifest?.folder) continue;
            const result = manifest.result;
            if (result?.entry) entries.push(result.entry);
            else if (result?.error) errors.push({ id: manifest.widgetId, message: result.error });
        }
        if (JSON.stringify(entries) !== JSON.stringify(userEntries)) userEntries = entries;
        if (JSON.stringify(errors) === JSON.stringify(userErrors)) return;
        for (const error of errors)
            if (!userErrors.some(old => old.id === error.id && old.message === error.message))
                console.warn("WidgetCatalog: widgets/" + error.id + ":", error.message);
        userErrors = errors;
    }

    /// Every option key any type declares. normalizeWidget() carries these
    /// through a save/load round-trip and drops anything else. Derived rather
    /// than hand-listed: a hand-listed one silently ate new keys. Includes
    /// the keys nested in parts / threshold rows (OptionSpec.keysOf).
    readonly property var optionKeys: {
        const seen = {};
        for (const entry of allEntries)
            for (const key of OptionSpec.allKeys(entry.options ?? []))
                seen[key] = true;
        return Object.keys(seen);
    }
}
