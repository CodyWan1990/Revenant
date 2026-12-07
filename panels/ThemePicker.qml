import QtQuick
import "../services" as Services
import "../components" as Components
import "appearance" as Appearance

Components.OverlayPanel {
    id: picker

    title: Services.Paths.shellName + "-theme-picker"
    readonly property string fontFamily: Services.Settings.fontFamily
    property string previewSlug: ""
    onPreviewSlugChanged: Services.Colors.previewSlug = previewSlug
    onIsOpenChanged: if (!isOpen) previewSlug = ""

    Connections {
        target: Services.Theme
        function onThemeCommitStarted() { picker.previewSlug = ""; }
    }

    function audition(slug) { previewSlug = slug; }

    function applyPreview() {
        if (isOpen && previewSlug) Services.Theme.apply(previewSlug);
    }

    onOpened: {
        creatingTheme = false;
        themesView.reset();
        Services.Theme.refresh();
        themeSelectedIndex = Math.max(0,
            Services.Theme.themes.findIndex(theme => theme.slug === Services.Theme.currentSlug));
    }
    onFocusRequested: if (!creatingTheme) themesView.focusView()

    // ─── Themes state ─── (filtered grid model lives in ThemesView)
    property int themeSelectedIndex: 0

    // ─── Theme creator state ───
    property bool creatingTheme: false
    // Vim mode: the new-theme form (ThemeBuilder) has no NORMAL, its fields
    // type straight away, so the mode is INSERT while it's open. Closing it
    // gives the keys back to the search field (and with them the vim keys).
    onCreatingThemeChanged: {
        if (creatingTheme) {
            Services.KeyMode.enterInsert(picker);
        } else {
            Services.KeyMode.leaveInsert(picker);
            if (isOpen) themesView.focusView();
        }
    }
    property string newThemeName: ""
    property var newPalette: ({})
    property int activeSlotIndex: 0
    readonly property var themeSlots: [
        { key: "bg",      label: "Background", def: "#1f2430" },
        { key: "fg",      label: "Foreground", def: "#cbccc6" },
        { key: "comment",   label: "Muted",     def: "#5c6773" },
        { key: "selection", label: "Selection", def: "#34455a" },
        { key: "red",     label: "Red",        def: "#f28779" },
        { key: "green",   label: "Green",      def: "#bae67e" },
        { key: "yellow",  label: "Yellow",     def: "#ffd580" },
        { key: "blue",    label: "Blue",       def: "#73d0ff" },
        { key: "mauve",   label: "Purple",     def: "#d4bfff" },
        { key: "cyan",    label: "Cyan",       def: "#95e6cb" }
    ]

    // Vim mode (components/VimKeys.qml): the grid lives in ThemesView.
    function vimStep(dx, dy) { themesView.vimStep(dx, dy); }
    function vimEdge(dir) { themesView.vimEdge(dir); }
    function vimHalfPage(dir) { themesView.vimHalfPage(dir); }

    function openCreateTheme() {
        previewSlug = "";
        let pal = {};
        for (let slot of themeSlots) pal[slot.key] = slot.def;
        newPalette = pal;
        newThemeName = "";
        activeSlotIndex = 0;
        creatingTheme = true;
    }

    function activeSlotColor() {
        return newPalette[themeSlots[activeSlotIndex].key] || "#000000";
    }

    function setSlotColor(key, hex) {
        let p = {};
        for (let k in newPalette) p[k] = newPalette[k];
        p[key] = hex;
        newPalette = p;
    }

    function saveNewTheme() {
        if (newThemeName.trim() === "") return;
        Services.Theme.saveTheme(newThemeName, newPalette);
        creatingTheme = false;
    }

    Components.OverlaySurface {
        anchors.centerIn: parent
        width: Math.min(940, (Services.Wm.focusedScreen?.width ?? 1280) - 32)
        height: Math.min(660, (Services.Wm.focusedScreen?.height ?? 900) - Services.Settings.barFor(Services.Wm.focusedScreen?.name ?? "").height - 32)
        opacity: picker.contentOpacity

        Appearance.ThemesView {
            id: themesView
            anchors.fill: parent
            picker: picker
        }

        Appearance.ThemeBuilder {
            anchors.fill: parent
            z: 100
            picker: picker
        }
    }
}
