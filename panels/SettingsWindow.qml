import QtQuick
import QtQuick.Controls as Controls
import QtQuick.Layouts
import "../services" as Services
import "../components" as Components

/// Standalone Settings window: a category sidebar on the left and the page on
/// the right, in the shape of Dux Shell's settings modal (MIT). The sidebar is
/// data (services/SettingsTabs.qml); each page is a SettingsPage, so the
/// existing row cursor (KeyNavCursor) drives it.
///
/// Keyboard — two zones:
///   sidebar: Up/Down pick a page · Right/Enter/Tab go into it · type to search
///   page:    Up/Down rows · Left/Right adjust · Enter activates ·
///            Up past the first row, Ctrl+Left or Tab return to the sidebar
///   Esc closes from anywhere (clears the search first).
/// Vim mode (docs/vim-mode.md): keyModel "focus", so INSERT is "a text field
/// has focus"; the vim* functions below answer components/VimKeys.qml.
Components.OverlayPanel {
    id: win

    transientPanel: false
    title: Services.Paths.shellName + "-settings"
    // A useful initial size for WMs that don't tile. The surface follows the
    // actual allocation, not these requested dimensions.
    implicitWidth: Math.min(1360, (Services.Wm.focusedScreen?.width ?? 1920) - 32)
    implicitHeight: Math.min(Math.round((Services.Wm.focusedScreen?.height ?? 1080) * 0.9),
        (Services.Wm.focusedScreen?.height ?? 1080)
            - Services.Settings.barFor(Services.Wm.focusedScreen?.name ?? "").height - 32)
    onBackingWindowVisibleChanged: if (isOpen && !backingWindowVisible) {
        close();
        visible = false;   // reset Quickshell's visibility request before the next open
    }

    keyModel: "focus"
    /// Keybind recording must receive raw keys.
    readonly property bool vimPassthrough: pageItem?.recordingShortcut ?? false

    property string pageId: "bar_appearance"
    readonly property var page: Services.SettingsTabs.pageById(pageId)
        ?? Services.SettingsTabs.pages[0]
    // Commit a live fallback so re-enabling a provider doesn't reopen its editor.
    onPageChanged: if (page && page.id !== pageId) {
        pendingJump = null;
        pageId = page.id;
    }
    /// "sidebar" | "page"
    property string zone: "sidebar"

    /// The loaded page, when it implements the row-cursor contract.
    readonly property var loadedPage: pageLoader.item
    readonly property var pageItem: loadedPage && loadedPage.stepCursor !== undefined ? loadedPage : null
    /// Keys with their own handlers below; the page zone's catch-all leaves them alone.
    readonly property var boundKeys: [Qt.Key_Up, Qt.Key_Down, Qt.Key_Left, Qt.Key_Right, Qt.Key_Return,
        Qt.Key_Enter, Qt.Key_Tab, Qt.Key_Backtab, Qt.Key_Escape]

    /// Sidebar rows after the search filter (categories kept only when one of
    /// their pages matches). A page found only through one part's keywords
    /// carries `searchAlias`, that part's alias id (SettingsTabs.searchHit).
    readonly property var visibleRows: {
        const q = search.text.trim().toLowerCase();
        const tabs = Services.SettingsTabs;
        const rows = tabs.rows;
        if (q === "") return rows;
        const pages = rows.filter(r => r.kind === "page")
            .map(r => ({ row: r, hit: tabs.searchHit(r, q) })).filter(p => p.hit !== null)
            .map(p => p.hit.alias === "" ? p.row : Object.assign({ searchAlias: p.hit.alias }, p.row));
        return rows.map(r => r.kind === "page" ? pages.find(p => p.id === r.id) : r)
            .filter(r => r !== undefined && (r.kind === "page"
                || (r.kind === "category" && pages.some(p => p.category === r.text))));
    }
    readonly property var visiblePages: visibleRows.filter(r => r.kind === "page")

    /// Show a sidebar row's page; a search result found through one of its
    /// parts opens on that part.
    function showRow(row) {
        if (row.searchAlias) selectPage(row.searchAlias);
        else pageId = row.id;
    }

    /// Explicit requests bring an already mapped Settings tile into view.
    function openPage(id, fromAction = false) {
        selectPage(id, fromAction);
        if (!isOpen) {
            open();
            return;
        }
        if (!Services.Wm.has("focusWindow")) return;
        const window = Services.Wm.windows.find(w => w.title === win.title);
        if (window) Services.Wm.focusWindow(window.id);
    }

    /// Select a page by id, or by an alias in SettingsTabs.aliases (a part of
    /// a page: "wallpapers" is the Wallpapers part of the theme page).
    property var pendingJump: null
    function selectPage(id, fromAction = false) {
        const tabs = Services.SettingsTabs;
        const alias = Object.prototype.hasOwnProperty.call(tabs.aliases, id) ? tabs.aliases[id] : null;
        const target = tabs.pageById(alias?.page ?? id);
        if (target && fromAction && alias?.clearSearchOnAction) search.text = "";
        pendingJump = target && alias ? { page: target.id, section: alias.section } : null;
        id = target?.id ?? tabs.pages[0]?.id ?? "";
        const samePage = id === pageId;
        pageId = id;
        // Already loaded: the Loader won't fire onLoaded again.
        if (samePage && pageLoader.item) applyPendingJump(pageLoader.item);
    }

    function applyPendingJump(item) {
        const jump = pendingJump;
        pendingJump = null;
        if (jump && jump.page === page?.id && "section" in item) {
            // Clear first so asking again for the same part scrolls again.
            item.section = "";
            item.section = jump.section;
        }
    }

    /// After a search change: keep the page if it still matches, else show
    /// the first result; either one opens on the part the search found.
    function followSearch() {
        if (!isOpen) return;   // runs a tick late: never reopen a window that just closed
        const list = visiblePages;
        const row = list.find(p => p.id === pageId) ?? list[0];
        if (row && (row.searchAlias || row.id !== pageId)) showRow(row);
    }

    function stepPage(delta) {
        const list = visiblePages;
        if (list.length === 0) return;
        const i = list.findIndex(p => p.id === win.page.id);
        const next = i < 0 ? 0 : Math.max(0, Math.min(list.length - 1, i + delta));
        showRow(list[next]);
    }

    function enterPage() {
        if (!pageItem) return;
        zone = "page";
        pageItem.stepCursor(1);
    }

    function leavePage() {
        if (pageItem) pageItem.clearCursor();
        zone = "sidebar";
    }

    // ─── Arrow keys (and vim mode's h/j/k/l) ───
    function keyUp() {
        if (zone === "sidebar") stepPage(-1);
        else if (pageItem && !pageItem.stepCursor(-1)) leavePage();
    }
    function keyDown() {
        if (zone === "sidebar") stepPage(1);
        else if (pageItem) pageItem.stepCursor(1);
    }
    /// `toSidebar`: Ctrl+Left, which leaves the page instead of adjusting.
    function keyLeft(toSidebar) {
        if (zone === "page" && !toSidebar && pageItem) pageItem.adjust(-1);
        else leavePage();
    }
    function keyRight() {
        if (zone === "sidebar") enterPage();
        else if (pageItem) pageItem.adjust(1);
    }

    // ─── Vim mode (components/VimKeys.qml's contract) ───
    function vimStep(dx, dy) {
        if (dy < 0) keyUp();
        else if (dy > 0) keyDown();
        else if (dx < 0) keyLeft(false);
        else if (dx > 0) keyRight();
    }
    function vimEdge(dir) {
        if (zone === "page") {
            pageItem?.jumpCursor(dir);
            return;
        }
        const list = visiblePages;
        if (list.length > 0) showRow(list[dir < 0 ? 0 : list.length - 1]);
    }
    function vimHalfPage(dir) {
        if (zone === "page") pageItem?.halfPage(dir);
        else stepPage(dir * Math.max(1, Math.floor(sidebarList.height / 36 / 2)));
    }
    function vimToSidebar() { leavePage(); }
    /// `/`: the page's own search (ThemePage's tabs) when it has one, else the sidebar's.
    function vimSearch() {
        if (zone === "page" && typeof loadedPage?.vimSearch === "function" && loadedPage.vimSearch())
            return true;
        leavePage();   // the sidebar search filters the sidebar
        search.forceActiveFocus();
        return true;
    }
    /// Back to NORMAL: the keyboard to the window's key handler, out of the
    /// text field. The field's focus is dropped first: forceActiveFocus on
    /// the FocusScope alone hands active focus straight back to it.
    function vimLeaveInsert() {
        const item = keys.Window.activeFocusItem;
        if (item && item !== keys) item.focus = false;
        keys.forceActiveFocus();
    }
    /// Shift+Left/Right in the page: the cursor's stop may take it (a bigger
    /// step, moving a chip); true = it did.
    function shiftArrow(event) {
        return zone === "page" && (event.modifiers & Qt.ShiftModifier) !== 0
            && (pageItem?.keyPress?.(event.key, "", event.modifiers) ?? false);
    }
    /// Printable keys in NORMAL: only the cursor's stop (a grid's E), never
    /// the page's type-to-search.
    function vimOtherKey(key, text, modifiers) {
        return zone === "page" && (pageItem?.keyPress(key, text, modifiers) ?? false);
    }

    onOpened: { zone = "sidebar"; search.text = ""; }
    // The page stays loaded while the window is hidden; a page holding
    // something it must not keep showing (Connection details' "Show all")
    // gets told the window closed.
    onIsOpenChanged: if (!isOpen && typeof loadedPage?.windowClosed === "function") loadedPage.windowClosed()
    // Vim mode opens in NORMAL, even when the search had focus last time.
    onFocusRequested: Services.KeyMode.enabled ? vimLeaveInsert() : keys.forceActiveFocus()

    Components.OverlaySurface {
        id: surface
        anchors.fill: parent
        opacity: win.contentOpacity

        FocusScope {
            id: keys
            anchors.fill: parent
            focus: true

            Keys.onEscapePressed: {
                if (search.text !== "") search.text = "";
                else if (!win.pageItem?.closeDetail?.()) win.close();
            }
            Keys.onTabPressed: event => {
                event.accepted = true;
                if (win.zone === "sidebar") win.enterPage(); else win.leavePage();
            }
            Keys.forwardTo: win.vimForward
            Keys.onUpPressed: win.keyUp()
            Keys.onDownPressed: win.keyDown()
            Keys.onLeftPressed: event => {
                if (!win.shiftArrow(event)) win.keyLeft((event.modifiers & Qt.ControlModifier) !== 0);
            }
            Keys.onRightPressed: event => { if (!win.shiftArrow(event)) win.keyRight(); }
            Keys.onReturnPressed: win.zone === "sidebar" ? win.enterPage() : win.pageItem?.activate()
            Keys.onEnterPressed: win.zone === "sidebar" ? win.enterPage() : win.pageItem?.activate()
            // Typing in the sidebar searches. In the page, a key goes to the
            // cursor's stop, then to the page's own pageKey() (both optional;
            // see SettingsPage.keyPress); arrows, Enter and Tab never get here
            // as text, so their handlers below still run.
            // Only printable characters: Enter, Tab and Backspace also carry a
            // one-character text code and must reach their own handlers.
            Keys.onPressed: event => {
                if (win.zone === "page") {
                    if (win.boundKeys.includes(event.key)) return;
                    const page = win.pageItem;
                    if (page?.keyPress?.(event.key, event.text, event.modifiers)
                            || (typeof page?.pageKey === "function" && page.pageKey(event.key, event.text, event.modifiers)))
                        event.accepted = true;
                    return;
                }
                if (event.modifiers & Qt.ControlModifier) return;
                if (event.key === Qt.Key_Backspace && search.text !== "") {
                    search.text = search.text.slice(0, -1);
                    event.accepted = true;
                    return;
                }
                if (event.text.length !== 1 || event.text.charCodeAt(0) < 32) return;
                search.text += event.text;
                event.accepted = true;
            }

            RowLayout {
                anchors.fill: parent
                anchors.margins: Services.Ui.frameWidth
                spacing: 0

                // ─── Sidebar ───
                Rectangle {
                    Layout.preferredWidth: Math.min(Services.Ui.px(250), Math.round(surface.width * 0.36))
                    Layout.fillHeight: true
                    clip: true
                    color: Services.Ui.cardColor
                    radius: Services.Ui.radiusMd

                    Column {
                        anchors.fill: parent
                        anchors.margins: Services.Ui.spaceMd
                        spacing: Services.Ui.spaceMd

                        Components.StyledText {
                            text: "Settings"
                            font.family: Services.Ui.uiFont
                            color: Services.Colors.foreground
                            font.pixelSize: Services.Ui.textHeading
                            font.bold: true
                            leftPadding: 6
                        }

                        // Search
                        Rectangle {
                            width: parent.width
                            height: Math.max(36, Services.Ui.textBody + Services.Ui.spaceMd)
                            radius: Services.Ui.radiusMd
                            color: Services.Ui.fieldColor
                            border.color: search.activeFocus ? Services.Colors.accent : Services.Ui.subtleBorder
                            border.width: 1

                            Components.StyledText {
                                anchors.left: parent.left
                                anchors.leftMargin: 14
                                anchors.verticalCenter: parent.verticalCenter
                                text: ""
                                color: Services.Colors.surfaceVariantText
                                font.pixelSize: Services.Ui.textBody
                            }
                            TextInput {
                                id: search
                                objectName: "settingsSearch"   // tests/settingssearch.qml types into it
                                anchors.fill: parent
                                anchors.leftMargin: 36
                                anchors.rightMargin: 12
                                verticalAlignment: TextInput.AlignVCenter
                                color: Services.Colors.foreground
                                font.family: Services.Settings.fontFamily
                                font.pixelSize: Services.Ui.textBody
                                clip: true
                                // The FocusScope types into it; clicks still focus it directly.
                                // Vim mode: Esc and Enter only stop typing (the
                                // filter stays; the next Esc clears it).
                                Keys.onEscapePressed: {
                                    if (Services.KeyMode.enabled) { win.vimLeaveInsert(); return; }
                                    text = "";
                                    keys.forceActiveFocus();
                                }
                                Keys.onDownPressed: keys.forceActiveFocus()
                                Keys.onReturnPressed: {
                                    if (Services.KeyMode.enabled) { win.vimLeaveInsert(); return; }
                                    keys.forceActiveFocus();
                                    win.enterPage();
                                }
                                // Later: visiblePages may not have seen the new text yet.
                                onTextChanged: Qt.callLater(win.followSearch)
                            }
                            Components.StyledText {
                                anchors.left: search.left
                                anchors.verticalCenter: parent.verticalCenter
                                visible: search.text === ""
                                text: "Search settings"
                                font.family: Services.Ui.uiFont
                                color: Services.Colors.surfaceVariantText
                                font.pixelSize: Services.Ui.textBody
                            }
                        }

                        // Categories and pages
                        Flickable {
                            id: sidebarList
                            width: parent.width
                            height: parent.height - y
                            contentHeight: navColumn.implicitHeight
                            clip: true
                            boundsBehavior: Flickable.StopAtBounds
                            Controls.ScrollBar.vertical: Components.SurfaceScrollBar {
                                visible: sidebarList.contentHeight > sidebarList.height
                            }

                            Column {
                                id: navColumn
                                width: sidebarList.width - (sidebarList.contentHeight > sidebarList.height ? Services.Ui.spaceSm : 0)
                                spacing: 2

                                Repeater {
                                    model: win.visibleRows

                                    delegate: Item {
                                        id: navRow
                                        required property var modelData
                                        readonly property bool isPage: modelData.kind === "page"
                                        readonly property bool selected: isPage && modelData.id === win.page.id
                                        readonly property bool material: Services.Settings.iconSet === "material"

                                        width: navColumn.width
                                        height: modelData.kind === "separator" ? 13
                                            : modelData.kind === "category" ? Math.max(30, navLabel.implicitHeight + Services.Ui.spaceSm)
                                            : Math.max(36, navLabel.implicitHeight + Services.Ui.spaceMd)

                                        Rectangle {
                                            visible: navRow.modelData.kind === "separator"
                                            anchors.verticalCenter: parent.verticalCenter
                                            x: 8; width: parent.width - 16; height: 1
                                            color: Services.Colors.outlineVariant
                                        }

                                        Rectangle {
                                            visible: navRow.isPage
                                            anchors.fill: parent
                                            radius: Services.Ui.radiusMd
                                            color: navRow.selected
                                                ? (win.zone === "sidebar" ? Services.Ui.menuSelectionColor
                                                                          : Services.Ui.fieldColor)
                                                : navHover.containsMouse ? Services.Ui.menuHoverColor : "transparent"
                                        }

                                        Rectangle {
                                            visible: navRow.selected
                                            anchors.left: parent.left
                                            anchors.leftMargin: 3
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: 2
                                            height: 16
                                            radius: Services.Ui.radiusSm > 0 ? 1 : 0
                                            color: Services.Colors.accent
                                        }

                                        Row {
                                            visible: navRow.modelData.kind !== "separator"
                                            anchors.verticalCenter: parent.verticalCenter
                                            x: navRow.modelData.child ? 26 : 12
                                            width: navRow.width - x - Services.Ui.spaceXs
                                            spacing: Services.Ui.spaceSm

                                            Text {
                                                id: navIcon
                                                anchors.verticalCenter: parent.verticalCenter
                                                width: Services.Ui.px(20)
                                                horizontalAlignment: Text.AlignHCenter
                                                text: navRow.material ? Services.Icons.materialGlyph(navRow.modelData.material)
                                                                      : (navRow.modelData.nerd ?? "")
                                                font.family: navRow.material ? Services.Icons.materialFamily
                                                                             : Services.Settings.fontFamily
                                                font.pixelSize: navRow.material ? Services.Ui.px(18) : Services.Ui.textSubtitle
                                                color: navRow.selected ? Services.Colors.primaryContainerText
                                                    : navRow.isPage ? Services.Colors.foreground : Services.Colors.surfaceVariantText
                                            }
                                            Components.StyledText {
                                                anchors.verticalCenter: parent.verticalCenter
                                                id: navLabel
                                                text: navRow.modelData.text ?? ""
                                                width: Math.max(0, parent.width - navIcon.width - parent.spacing)
                                                wrapMode: Text.Wrap
                                                font.family: Services.Ui.uiFont
                                                font.pixelSize: navRow.isPage ? Services.Ui.textBodyLarge : Services.Ui.textSmall
                                                font.bold: navRow.selected || !navRow.isPage
                                                color: navRow.selected ? Services.Colors.primaryContainerText
                                                    : navRow.isPage ? Services.Colors.foreground : Services.Colors.surfaceVariantText
                                            }
                                        }

                                        MouseArea {
                                            id: navHover
                                            anchors.fill: parent
                                            enabled: navRow.isPage
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                win.showRow(navRow.modelData);
                                                win.zone = "sidebar";
                                                keys.forceActiveFocus();
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // ─── Page ───
                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: 0

                    // Header: category ▸ page, in the sans font; the key-help
                    // line on the right stays mono (it lists keys).
                    Item {
                        id: pageHeader
                        Layout.fillWidth: true
                        Layout.preferredHeight: Math.max(72, pageHeading.implicitHeight + Services.Ui.spaceXl)
                        readonly property real contentInset: 24 + Math.max(0, width - Services.Ui.settingsPageMaxWidth) / 2

                        Rectangle {
                            anchors.bottom: parent.bottom
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.margins: 1
                            anchors.leftMargin: pageHeader.contentInset
                            anchors.rightMargin: pageHeader.contentInset
                            height: 1
                            color: Services.Ui.subtleBorder
                        }

                        Column {
                            id: pageHeading
                            anchors.left: parent.left
                            anchors.leftMargin: pageHeader.contentInset
                            anchors.right: closeButton.left
                            anchors.rightMargin: Services.Ui.spaceMd
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 2
                            Components.StyledText {
                                id: pageCategory
                                width: parent.width
                                elide: Text.ElideRight
                                visible: (win.page?.category ?? "") !== ""
                                text: win.page?.category ?? ""
                                color: Services.Colors.surfaceVariantText
                                font.family: Services.Ui.uiFont
                                font.pixelSize: Services.Ui.textSmall
                            }
                            Components.StyledText {
                                id: pageTitle
                                width: parent.width
                                elide: Text.ElideRight
                                text: win.page?.text ?? ""
                                color: Services.Colors.foreground
                                font.family: Services.Ui.uiFont
                                font.pixelSize: Services.Ui.px(22)
                                font.bold: true
                            }
                        }

                        Components.StyledText {
                            visible: Math.max(pageTitle.implicitWidth, pageCategory.implicitWidth)
                                + implicitWidth + 16 <= pageHeading.width
                            anchors.right: pageHeading.right
                            anchors.verticalCenter: parent.verticalCenter
                            text: Services.KeyMode.enabled
                                ? (win.zone === "sidebar" ? "j/k pages · l / Enter to edit · / search · q close"
                                                          : "j/k rows · h/l adjust · gg/G · Enter · Ctrl+h back")
                                : (win.zone === "sidebar" ? "→ / Enter to edit · type to search · Esc close"
                                                          : "↑↓ rows · ←→ adjust · Enter · Tab back")
                            color: Services.Colors.surfaceVariantText
                            font.pixelSize: Services.Ui.textCaption
                        }

                        Components.TextButton {
                            id: closeButton
                            objectName: "settingsCloseButton"
                            anchors.right: parent.right
                            anchors.rightMargin: Services.Ui.spaceMd
                            anchors.verticalCenter: parent.verticalCenter
                            text: "\u2715"
                            Accessible.name: "Close Settings"
                            horizontalPadding: Services.Ui.spaceSm
                            idleColor: "transparent"
                            idleTextColor: Services.Colors.surfaceVariantText
                            borderWidth: 0
                            onClicked: win.close()
                        }
                    }

                    Loader {
                        id: pageLoader
                        Layout.fillWidth: true
                        Layout.maximumWidth: Services.Ui.settingsPageMaxWidth
                        Layout.alignment: Qt.AlignHCenter
                        Layout.fillHeight: true
                        readonly property string pageSource: win.page?.source ?? ""
                        property bool completed: false
                        function loadPage() {
                            // Completion handlers must see the real state, even while closed.
                            setSource(pageSource, { pageShown: Qt.binding(() => win.isOpen) });
                        }
                        onPageSourceChanged: if (completed) loadPage()
                        Component.onCompleted: {
                            completed = true;
                            loadPage();
                        }
                        // A new page starts with no row cursor; the sidebar keeps focus.
                        onLoaded: {
                            win.zone = "sidebar";
                            win.applyPendingJump(item);
                        }
                    }
                }
            }
        }
    }
}
