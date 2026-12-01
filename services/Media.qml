pragma Singleton
import QtQuick
import Quickshell.Services.Mpris

/// Shared MPRIS player selection and presentation helpers.
QtObject {
    id: root

    readonly property var players: Mpris.players.values
    readonly property var playingPlayer: {
        for (const player of players)
            if (player.playbackState !== MprisPlaybackState.Stopped)
                return player;
        return null;
    }
    /// MprisPlaybackState values by name, for code that may not import Mpris
    /// itself (only this service does; check-architecture.sh).
    readonly property var playbackStates: ({ stopped: MprisPlaybackState.Stopped,
        paused: MprisPlaybackState.Paused, playing: MprisPlaybackState.Playing })
    /// The player a media widget shows: pickFrom(players, preferred).
    function pick(preferred) { return pickFrom(players, preferred); }
    /// Of `list`: no `preferred` → the first not stopped (playingPlayer).
    /// Else the player whose name contains it (any case) while it plays,
    /// else any that plays, else the preferred one paused, else the first
    /// not stopped: a paused preferred player never hides one playing.
    function pickFrom(list, preferred) {
        const want = String(preferred ?? "").trim().toLowerCase();
        const live = Array.from(list ?? []).filter(p => p.playbackState !== MprisPlaybackState.Stopped);
        if (want === "")
            return live[0] ?? null;
        const wanted = live.filter(p => String(p.identity ?? "").toLowerCase().includes(want));
        return wanted.find(p => p.isPlaying) ?? live.find(p => p.isPlaying) ?? wanted[0] ?? live[0] ?? null;
    }
    readonly property var availablePlayer: playingPlayer
        ?? (players.length > 0 ? players[0] : null)

    function formatTime(seconds) {
        let total = Math.max(0, Math.floor(seconds || 0));
        let minutes = Math.floor(total / 60);
        let remainder = total % 60;
        return minutes + ":" + (remainder < 10 ? "0" : "") + remainder;
    }

    function playerIcon(identity) {
        let name = (identity || "").toLowerCase();
        if (name.includes("firefox")) return "🦊";
        if (name.includes("spotify")) return "🎧";
        if (name.includes("chromium")) return "🌐";
        if (name.includes("feishin")) return "🐟";
        if (name.includes("jellyfin")) return "🪼";
        if (name.includes("vivaldi")) return "🔴";
        if (name.includes("mpv")) return "🎬";
        if (name.includes("vlc")) return "🔶";
        if (name.includes("celluloid")) return "🎞";
        return "♫";
    }
}
