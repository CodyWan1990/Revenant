import QtQuick
import "../services" as Services
import "../components" as Components
import "../lib/VimKeys.js" as Vim

/// Alt+Tab window switcher — replaces `rofi -show window`.
/// Lists open windows MRU-first (Services.Wm.windows); the previously focused window is
/// pre-selected so a quick Alt+Tab → Enter swaps to the last window.
Components.OverlayPanel {
    id: sw

    title: Services.Paths.shellName + "-window-switcher"

    onOpened: {
        search.text = "";
        selectedIndex = (filteredEntries.length >= 2) ? 1 : 0;
    }
    onFocusRequested: search.forceActiveFocus()

    property string fontFamily: Services.Settings.fontFamily
    property int selectedIndex: 0

    property var filteredEntries: Services.Fuzzy.filter(Services.Wm.windows ?? [],
        search.text, w => (w.title ?? "") + " " + (w.appId ?? ""))

    // Empty search → pre-select the previous window (index 1); while filtering → top match.
    onFilteredEntriesChanged: selectedIndex = (search.text === "" && filteredEntries.length >= 2) ? 1 : 0

    function selectWindow() {
        if (selectedIndex >= 0 && selectedIndex < filteredEntries.length) {
            Services.Wm.focusWindow(filteredEntries[selectedIndex].id);
        }
        close();
    }

    function moveSelection(delta) {
        let n = filteredEntries.length;
        if (n === 0) return;
        selectedIndex = (selectedIndex + delta + n) % n;
        listView.positionViewAtIndex(selectedIndex, ListView.Contain);
    }

    // ─── Vim mode (components/VimKeys.qml); j/k wrap like the arrows ───
    function showEntry(index) {
        const n = filteredEntries.length;
        if (n === 0) return;
        selectedIndex = Math.max(0, Math.min(n - 1, index));
        listView.positionViewAtIndex(selectedIndex, ListView.Contain);
    }
    function vimStep(dx, dy) { if (dy !== 0) moveSelection(dy); }
    function vimEdge(dir) { showEntry(dir < 0 ? 0 : filteredEntries.length - 1); }
    function vimHalfPage(dir) { showEntry(selectedIndex + dir * Vim.halfRows(listView.height, 44)); }

    Components.OverlaySurface {
        anchors.centerIn: parent
        width: 600
        height: 500
        opacity: sw.contentOpacity

        Column {
            anchors.fill: parent

            // ─── Header bar ───
            Components.SearchHeader {
                id: header
                icon: "\uf2d2"
                placeholder: "Search windows..."
                showPlaceholder: search.text.length === 0
                info: sw.filteredEntries.length + " windows"
                topLeftRadius: Services.Ui.radiusLg
                topRightRadius: Services.Ui.radiusLg

                TextInput {
                    id: search
                    anchors.fill: parent
                    verticalAlignment: TextInput.AlignVCenter
                    color: Services.Colors.foreground
                    font.family: sw.fontFamily
                    font.pixelSize: Services.Ui.textTitle
                    clip: true

                    // Vim mode: keys go to the shared translator first (no-op while off).
                    Keys.forwardTo: sw.vimForward
                    Keys.onEscapePressed: sw.close()
                    Keys.onReturnPressed: sw.selectWindow()
                    Keys.onTabPressed: sw.moveSelection(1)
                    Keys.onBacktabPressed: sw.moveSelection(-1)
                    Keys.onUpPressed: sw.moveSelection(-1)
                    Keys.onDownPressed: sw.moveSelection(1)
                }
            }

            // ─── Window list ───
            ListView {
                id: listView
                width: parent.width
                height: parent.height - header.height
                model: sw.filteredEntries
                clip: true
                currentIndex: sw.selectedIndex

                delegate: Components.InteractiveListRow {
                    required property var modelData
                    required property int index

                    width: listView.width
                    height: 44
                    selected: index === sw.selectedIndex
                    onPointerMoved: sw.selectedIndex = index
                    onClicked: {
                        sw.selectedIndex = index;
                        sw.selectWindow();
                    }

                    Column {
                        anchors.left: parent.left
                        anchors.leftMargin: 16
                        anchors.right: parent.right
                        anchors.rightMargin: 16
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 1

                        // Titles and app IDs are set by the window itself, so they go
                        // through StyledText, which is PlainText by default.
                        Components.StyledText {
                            width: parent.width
                            text: modelData.title && modelData.title.length > 0
                                ? modelData.title : "(untitled)"
                            color: index === sw.selectedIndex
                                ? Services.Ui.menuSelectionText
                                : Services.Colors.foreground
                            font.pixelSize: Services.Ui.textBodyLarge
                            elide: Text.ElideRight
                            maximumLineCount: 1
                        }

                        Components.StyledText {
                            width: parent.width
                            text: modelData.appId ?? ""
                            visible: text.length > 0
                            color: index === sw.selectedIndex
                                ? Services.Ui.menuSelectionText
                                : Services.Colors.surfaceVariantText
                            font.pixelSize: Services.Ui.textCaption
                            elide: Text.ElideRight
                            maximumLineCount: 1
                        }
                    }
                }
            }
        }
    }
}
