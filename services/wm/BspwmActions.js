.pragma library

const windows = "Windows";
const workspaces = "Workspaces";
const monitors = "Monitors";
const directions = [["west", "left"], ["south", "down"], ["north", "up"], ["east", "right"]];
const shellActions = {
    launcher: "Open app launcher", settings: "Open Settings", themes: "Choose theme", clipboard: "Open clipboard history",
    clipimages: "Open copied images", wallpaper: "Choose wallpaper", processes: "Open process manager",
    powermenu: "Open power menu", windowswitcher: "Switch windows", emoji: "Open emoji picker",
    notepad: "Open notepad", weather: "Show weather", screenshot: "Take a screenshot"
};

function shellCommand(action) { return "qs -c revenant ipc call shell " + action; }

const presets = makePresets();

function makePresets() {
    const rows = [
        [windows, "Close window", "bspc node -c"],
        [windows, "Focus windows by direction", "bspc node -f {west,south,north,east}", "super + {Left,Down,Up,Right}"],
        [windows, "Swap windows by direction", "bspc node -s {west,south,north,east}", "super + shift + {Left,Down,Up,Right}"],
        [windows, "Move window by direction", "bspc node -n {west,south,north,east} --follow", "super + shift + {Left,Down,Up,Right}"],
        [windows, "Focus last window", "bspc node -f last.window.!hidden"],
        [windows, "Focus next window", "bspc node -f next.local.window.!hidden"],
        [windows, "Focus previous window", "bspc node -f prev.local.window.!hidden"],
        [windows, "Toggle floating window", "bspc node -t '~floating'"],
        [windows, "Toggle fullscreen", "bspc node -t '~fullscreen'"],
        [windows, "Toggle monocle layout", "bspc desktop -l next"],
        [windows, "Balance window sizes", "bspc node -B"],
        [windows, "Resize window left", "bspc node -z right -10 0 || bspc node -z left -10 0"],
        [windows, "Resize window right", "bspc node -z right 10 0 || bspc node -z left 10 0"],
        [windows, "Resize window up", "bspc node -z top 0 -10 || bspc node -z bottom 0 -10"],
        [windows, "Resize window down", "bspc node -z top 0 10 || bspc node -z bottom 0 10"],
        [windows, "Cancel split preselection", "bspc node -p cancel"],
        [workspaces, "Switch to last workspace", "bspc desktop -f last"],
        [workspaces, "Switch to next workspace", "bspc desktop -f next.local"],
        [workspaces, "Switch to previous workspace", "bspc desktop -f prev.local"]
    ];
    for (const [direction, label] of directions) {
        rows.push(
            [windows, "Focus window " + label, "bspc node -f " + direction],
            [windows, "Swap window " + label, "bspc node -s " + direction],
            [windows, "Move window " + label, "bspc node -n " + direction + " --follow"],
            [windows, "Preselect split " + label, "bspc node -p " + direction],
            [monitors, "Focus monitor " + label, "bspc monitor -f " + direction],
            [monitors, "Move window to monitor " + label, "bspc node -m " + direction + " --follow"],
            [monitors, "Move workspace to monitor " + label, "bspc desktop -m " + direction + " --follow"]
        );
    }
    for (let number = 1; number <= 9; number++) {
        rows.push([workspaces, "Switch to workspace " + number, "bspc desktop -f '^" + number + "'"],
                  [workspaces, "Move window to workspace " + number, "bspc node -d '^" + number + "'"]);
    }
    rows.push(["Session", "Restart BSPWM", "bspc wm -r"], ["Session", "Log out of BSPWM", "bspc quit"]);
    for (const [action, title] of Object.entries(shellActions))
        rows.push(["Revenant panels", title, shellCommand(action)]);
    return rows.map(([section, title, command, keys]) => ({ section, title, command, keys }));
}

const bspwmFlags = {
    "--close": "-c", "--focus": "-f", "--swap": "-s", "--state": "-t", "--layout": "-l",
    "--balance": "-B", "--presel-dir": "-p", "--to-desktop": "-d", "--to-monitor": "-m", "--to-node": "-n", "--restart": "-r"
};
const presetsByCommand = new Map(presets.map(preset => [bspwmCommand(preset.command), preset]));

function bspwmCommand(command) {
    return command.trim().replace(/^bspc\s+(node|desktop|monitor|wm)\s+(--[a-z-]+|-[a-zA-Z])(?=\s|$)/,
        (prefix, domain, flag) => "bspc " + domain + " " + (bspwmFlags[flag] ?? flag))
        .replace(/(['"])([~^][a-z0-9]+)\1/g, "$2");
}

function presetFor(command) {
    const shell = /^qs\s+ipc\s+--path\s+.+?\s+call\s+shell\s+(\w+)$/.exec(command.trim());
    return presetsByCommand.get(shell ? shellCommand(shell[1]) : bspwmCommand(command));
}

// A compound or parameterized command stays intact in the editor.
const knownCommands = [
    [/^bspc node -f \{(?:west|east|south|north)(?:,|\})/, "Focus windows by direction"],
    [/^bspc node -s \{(?:west|east|south|north)(?:,|\})/, "Swap windows by direction"],
    [/^bspc node -n \{(?:west|east|south|north)(?:,|\})/, "Move window by direction"],
    [/^bspc node -z (right|left|top|bottom) /, match => "Resize window " + match[1] + " edge"],
    [/^bspc node -p \{/, "Preselect split direction"],
    [/^bspc node -t ~floating -g marked=off$/, "Toggle floating window"],
    [/^bspc node -f last.window.!hidden \|\| bspc node -f /, "Focus last window"],
    [/^bspc node -t floating -g marked=on -g hidden=on$/, "Send window to scratchpad"],
    [/^if bspc query -N -n focused.marked.*hidden=off/, "Show or hide scratchpad"],
    [/^if bspc query -N -n focused.floating.*last.local.tiled/, "Switch focus between tiled and floating windows"],
    [/^bspc desktop -f \{|^set -- \{[0-9]-[0-9]\}; .*bspc desktop -f /, "Switch by workspace number"],
    [/^set -- ([0-9]); .*bspc desktop -f last; else bspc desktop -f /,
        match => "Switch to workspace " + match[1] + " or last workspace"],
    [/^bspc node -d \{/, "Move window by workspace number"],
    [/^bspc desktop -f [%^]?([A-Za-z0-9_.-]+)$/, match => "Switch to workspace " + match[1]],
    [/^bspc node -d [%^]?([A-Za-z0-9_.-]+)(?: --follow)?$/, match => "Move window to workspace " + match[1]],
    [/^bspc monitor -f \{/, "Focus monitors by direction"],
    [/^bspc node -m \{/, "Move window between monitors"],
    [/^bspc desktop -m \{/, "Move workspace between monitors"],
    [/bspwmrc["']?\s+1;\s*kill\s+-USR1/, "Reload BSPWM and sxhkd"],
    [/^pactl set-sink-mute /, "Toggle audio mute"],
    [/^pactl set-sink-volume \S+ \+\d+%$/, "Raise volume"],
    [/^pactl set-sink-volume \S+ -\d+%$/, "Lower volume"],
    [/^pactl set-sink-volume /, "Adjust volume"],
    [/screenshot-capture\.sh["']?\s+(\w+|\{[^}]+\})/, match => match[1].startsWith("{") ? "Capture screenshots" : "Capture screenshot · " + match[1]]
];

function desktopId(command) {
    const fallback = /^if command -v ([\w.-]+)\s+[^;]+;\s*then\s+\1\b[^;]*;\s*else\s+(flatpak run [^;]+);\s*fi$/.exec(command);
    const match = /^(?:;\s*)?(?:gtk-launch\s+|flatpak\s+run\s+)["']?([A-Za-z0-9_.+][A-Za-z0-9_.+-]*)["']?(?:\s|$)/
        .exec(fallback?.[2] ?? command);
    return match?.[1]?.replace(/\.desktop$/, "") ?? "";
}

function executable(command) {
    const match = /^["']?((?:\$HOME\/|~\/)?[\w./+-]+)["']?(?:\s|$)/.exec(command);
    return match?.[1]?.split("/").pop() ?? "";
}

function appFor(command, apps, entries) {
    const desktop = desktopId(command);
    if (desktop) return apps.find(app => app.id.replace(/\.desktop$/, "") === desktop);
    if (/[;|&]/.test(command)) return undefined;
    const program = executable(command);
    if (!program || /^(?:env|exec|gio|sh|bash|zsh|python[0-9.]*|flatpak|xdg-open)$/.test(program)) return undefined;
    const candidates = entries.filter(entry => entry.command[0]?.split("/").pop() === program);
    if (candidates.length === 1) return apps.find(app => app.id === candidates[0].id);
    return apps.find(app => app.id.replace(/\.desktop$/, "") === program);
}

function describe(command, apps, entries) {
    const preset = presetFor(command);
    if (preset) return preset.title;
    const key = bspwmCommand(command);
    for (const [pattern, title] of knownCommands) {
        const match = pattern.exec(key);
        if (match) return typeof title === "function" ? title(match) : title;
    }
    const shell = /^qs\s+.*\bipc call shell (\w+|\{[^}]+\})/.exec(command);
    if (shell) {
        if (Object.prototype.hasOwnProperty.call(shellActions, shell[1])) return shellActions[shell[1]];
        return shell[1].startsWith("{") ? "Open Revenant panels" : "Revenant · " + shell[1];
    }
    const app = appFor(command, apps, entries);
    if (app) return "Open " + app.name;
    const desktop = desktopId(command);
    if (desktop) return "Open " + desktop.split(".").pop().replace(/[-_]+/g, " ");
    const program = executable(command);
    if (program && !/^(bspc|if|for|while|case|set|sh|bash|zsh|exec)$/.test(program))
        return "Run " + program;
    return command;
}
