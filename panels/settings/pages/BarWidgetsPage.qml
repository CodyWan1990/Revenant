import QtQuick
import QtQuick.Controls as Controls
import Quickshell
import "../../../services" as Services
import "../../../components" as Components
import "../../../components/settings" as SettingsUi
import "../../../components/settings/BarLayout.js" as BarLayout
import "../../../components/widgeteditor" as WidgetEditorUi

/// Bar widget placement and per-widget settings.
Flickable {
    id: root
    anchors.fill: parent
    contentHeight: col.implicitHeight + Services.Ui.spaceLg
    clip: true
    boundsBehavior: Flickable.StopAtBounds
    Controls.ScrollBar.vertical: Components.SurfaceScrollBar {
        visible: !editor.active && root.contentHeight > root.height
    }
    interactive: draggingId === "" && editingId === ""

    readonly property var activeNav: editor.item ?? nav
    readonly property int cursorIndex: activeNav.cursorIndex
    function stepCursor(delta) { return activeNav.stepCursor(delta); }
    // Vim gg/G and Ctrl+d/u (SettingsWindow calls these on every page).
    function jumpCursor(edge) { activeNav.jumpCursor?.(edge); }
    function halfPage(dir) { activeNav.halfPage?.(dir); }
    function activate() { activeNav.activate(); }
    function adjust(delta) { activeNav.adjust(delta); }
    function clearCursor() { activeNav.clearCursor(); }
    /// Other keys (Delete, vim x) go to the open editor's row under the cursor.
    function keyPress(key, text, modifiers) { return editor.item?.keyPress?.(key, text, modifiers) ?? false; }

    function closeDetail() {
        // The editor's own Esc steps first (WidgetEditor: disarm Reset all…).
        if (editingId !== "" && (editor.item?.closeDetail?.() ?? false))
            return true;
        if (editingId === "" && movingId !== "") {
            moveFromStrip(movingId, "done");
            return true;
        }
        if (editingId === "")
            return false;
        editingId = "";
        nav.refresh();
        return true;
    }

    property SettingsUi.KeyNavCursor nav: SettingsUi.KeyNavCursor {
        scope: col
        flick: root
    }

    Component.onCompleted: { nav.refresh(); if (pageShown) Services.WidgetCatalog.rescanUser(); }
    /// Set by SettingsWindow: a new widget folder shows up when the page opens.
    property bool pageShown: true
    onPageShownChanged: if (pageShown) Services.WidgetCatalog.rescanUser()
    Connections {
        target: col
        function onImplicitHeightChanged() { Qt.callLater(root.nav.refresh); }
    }

    readonly property var sectionOrder: ["left", "center", "right"]
    property string activeSection: "left"

    function sectionLabel(section) {
        return ({ left: "Left", center: "Centre", right: "Right" })[section] ?? section;
    }

    function displayName(w) {
        const n = Services.WidgetCatalog.name(w.type);
        if (Services.WidgetCatalog.isUser(w.type)) return n + " · yours";
        return w.type === "custom" && w.label ? n + " · " + w.label : n;
    }
    readonly property var widgetChoices: {
        const labels = {}, descriptions = {}, types = Services.WidgetCatalog.types.slice();
        for (const type of types) {
            labels[type] = displayName({ type });
            descriptions[type] = Services.WidgetCatalog.about(type);
        }
        return { labels, descriptions, types: types.sort((a, b) => labels[a].localeCompare(labels[b])) };
    }

    readonly property string layoutTarget: Services.Settings.barEditOutput
    readonly property var profile: Services.Settings.barFor(layoutTarget)
    onLayoutTargetChanged: {
        finishDrag(false);
        movingId = "";   // the strip belongs to the other monitor's bar
        if (editingId) closeDetail();
    }

    // Layout operations: pure functions in components/settings/BarLayout.js,
    // applied to this bar's profile.
    function arrayFor(sec) { return profile[sec]; }
    function sections() { return { left: profile.left, center: profile.center, right: profile.right }; }
    function apply(patch) {
        if (Object.keys(patch).length) Services.Settings.setBarValues(layoutTarget, patch);
    }
    function removeAt(sec, i) { apply(BarLayout.removeAt(sections(), sec, i)); }
    function moveWidget(id, toSec, toIndex) { apply(BarLayout.move(sections(), sectionOrder, id, toSec, toIndex)); }
    function moveToSection(id, section) {
        const from = locate(id);
        if (from && from.sec !== section)
            moveWidget(id, section, arrayFor(section).length);
    }
    function add(sec, type) {
        const inst = Services.Settings.normalizeWidget({ type: type });
        apply(BarLayout.append(sections(), sec, inst));
        editingId = inst.id;   // open the editor on the new widget
    }
    function locate(id) { return BarLayout.locate(sections(), sectionOrder, id); }
    function updateWidget(id, patch) { apply(BarLayout.update(sections(), sectionOrder, id, patch)); }
    function updateSpacerOption(id, key, value, applyToAll) {
        apply(BarLayout.updateSpacer(sections(), sectionOrder, id, key, value, applyToAll));
    }

    readonly property var dropTarget: draggingId ? targetAt(
        dragGhost.x + dragGhost.width / 2, dragGhost.y + dragGhost.height / 2, contentY) : null

    function targetAt(x, y, scrollY) {
        if (x < 0 || x >= width || y < 0 || y >= height)
            return null;
        for (let i = 0; i < sectionCards.count; i++) {
            const card = sectionCards.itemAt(i);
            if (!card) continue;
            const point = card.mapFromItem(contentItem, x, y + scrollY);
            if (point.x >= 0 && point.x < card.width && point.y >= 0 && point.y < card.height)
                return card.insertionAt(point.y);
        }
        return null;
    }

    function finishDrag(dropped) {
        const id = draggingId;
        const target = dropped ? dropTarget : null;
        const output = layoutTarget;
        draggingId = "";
        if (id && target) {
            // Applying the move rebuilds the source row and its MouseArea.
            Qt.callLater(() => {
                if (layoutTarget !== output) return;
                moveWidget(id, target.section, target.index);
                activeSection = target.section;
            });
        }
    }

    Timer {
        repeat: true
        interval: 16
        running: root.draggingId !== ""
        onTriggered: {
            const y = dragGhost.y + dragGhost.height / 2;
            const edge = Math.min(Services.Ui.spaceXl * 2, root.height / 4);
            const step = Math.max(-16, Math.min(16, (y < edge ? y - edge
                : Math.max(0, y - (root.height - edge))) / 3));
            root.contentY = Math.max(0, Math.min(root.contentHeight - root.height, root.contentY + step));
        }
    }

    property string draggingId: ""
    /// The row whose Move strip is open (BarWidgetRow).
    property string movingId: ""
    onActiveSectionChanged: if (movingId && locate(movingId)?.sec !== activeSection) movingId = ""

    /// A button on a row's Move strip: `action` is "up", "down", a section
    /// ("left" | "center" | "right") or "done". The rows rebuild after a
    /// move, so the keyboard cursor is put back on the same button of the
    /// widget's new row (on Up after a move to another part, on Move after
    /// Done); a move to another part shows that part. Up/Down turn off (and
    /// are no stops) at the ends, so a move there lands on the other one.
    function moveFromStrip(id, action) {
        const from = locate(id);
        if (!from)
            return;
        let keep = action;
        if (action === "done") {
            movingId = "";
            keep = "toggle";
        } else if (action === "up") {
            moveWidget(id, from.sec, from.index - 1);
        } else if (action === "down") {
            moveWidget(id, from.sec, from.index + 2);
        } else {
            moveToSection(id, action);
            activeSection = action;
            movingId = id;
            keep = "up";
        }
        if (nav.cursorIndex >= 0)
            Qt.callLater(() => {
                nav.refresh();
                const other = ({ up: "down", down: "up" })[keep];
                for (const action of [keep, other, "done"]) {
                    const i = nav.stops.findIndex(stop => stop.item.widgetId === id && stop.item.moveAction === action);
                    if (i >= 0) {
                        nav.setCursor(i);
                        break;
                    }
                }
            });
    }

    property string editingId: ""
    readonly property var editedWidget: editingId === "" ? null : locate(editingId)

    Column {
        id: col
        visible: !editor.active
        width: root.width
        topPadding: Services.Ui.spaceMd
        bottomPadding: Services.Ui.spaceLg
        spacing: Services.Ui.cardSpacing

        Column {
            x: 24
            width: col.width - 48
            spacing: Services.Ui.spaceMd

            SettingsUi.BarMonitorPicker { width: parent.width }
            SettingsUi.BarPreview {
                width: parent.width
                profile: root.profile
                highlightSection: root.dropTarget?.section ?? root.activeSection
            }
        }

        Column {
            x: Services.Ui.spaceXl
            width: col.width - 2 * Services.Ui.spaceXl
            spacing: Services.Ui.spaceMd

            SettingsUi.SectionHeader {
                text: "What's on the bar"
                showDivider: false
            }

            Components.Prose {
                text: "Drag ☰ within or between sections, or use Move on a widget."
            }

            Grid {
                id: board
                width: parent.width
                columns: width >= Services.Ui.px(750) ? 3 : 1
                columnSpacing: Services.Ui.spaceSm
                rowSpacing: Services.Ui.spaceMd

                readonly property real sectionWidth: (width - (columns - 1) * columnSpacing) / columns
                readonly property real tallest: children.reduce((height, child) =>
                    child instanceof Components.Card ? Math.max(height, child.implicitHeight) : height, 0)

                Repeater {
                    id: sectionCards
                    model: root.sectionOrder

                    delegate: Components.Card {
                        id: secCard
                        objectName: section + "WidgetColumn"
                        required property string modelData
                        readonly property string section: modelData
                        readonly property var items: root.arrayFor(section)
                        width: board.sectionWidth
                        height: board.columns === 1 ? implicitHeight : board.tallest
                        title: root.sectionLabel(section) + " (" + items.length + ")"
                        border.color: root.dropTarget?.section === section ? Services.Colors.accent : Services.Ui.subtleBorder

                        function insertionAt(y) {
                            const listY = mapToItem(widgetRows, 0, y).y;
                            for (let i = 0; i < rows.count; i++) {
                                const row = rows.itemAt(i);
                                if (listY < row.y + row.height / 2)
                                    return { section, index: i, line: widgetRows.mapToItem(secCard, 0, row.y).y };
                            }
                            return { section, index: items.length, line: widgetRows.mapToItem(secCard, 0, widgetRows.height).y };
                        }

                        Components.StyledDropdown {
                            objectName: secCard.section + "WidgetPicker"
                            labelWidth: 0
                            model: root.widgetChoices.types
                            labels: root.widgetChoices.labels
                            descriptions: root.widgetChoices.descriptions
                            filterable: true
                            placeholder: "Add widget…"
                            Accessible.name: "Add a widget to the " + root.sectionLabel(secCard.section).toLowerCase()
                            onSelected: value => {
                                root.activeSection = secCard.section;
                                root.add(secCard.section, value);
                            }
                        }

                        Column {
                            id: widgetRows
                            width: parent.width

                            Components.Prose {
                                visible: secCard.items.length === 0
                                text: "Drop a widget here."
                            }

                            Repeater {
                                id: rows
                                model: secCard.items
                                delegate: SettingsUi.BarWidgetRow {
                                    page: root
                                    card: secCard
                                    ghost: dragGhost
                                }
                            }
                        }

                        Rectangle {
                            parent: secCard
                            x: Services.Ui.spaceSm
                            y: Math.max(0, (root.dropTarget?.line ?? 0) - height / 2)
                            width: secCard.width - 2 * x
                            height: 2
                            color: Services.Colors.accent
                            visible: root.dropTarget?.section === secCard.section
                        }
                    }
                }
            }
        }

        Components.Card {
            x: 24
            width: col.width - 48
            title: "Your own widgets"
            description: "Each folder in your widgets folder with a widget.json and a Widget.qml is a widget you can add above "
                + "(marked \u201cyours\u201d). Saving one of its files updates it on the bar."

            Components.StyledText {
                visible: Services.WidgetCatalog.userEntries.length === 0
                width: parent.width
                text: "None yet."
                color: Services.Colors.surfaceVariantText
                font.pixelSize: Services.Ui.textSmall
                wrapMode: Text.WordWrap
            }
            // One entry per widget: its name with a "yours" tag, then its
            // widget.json `about`, so a name doesn't read as a setting label.
            Repeater {
                model: Services.WidgetCatalog.userEntries
                Column {
                    id: userWidget
                    required property var modelData
                    width: parent.width
                    spacing: Services.Ui.spaceXs

                    Row {
                        spacing: Services.Ui.spaceSm
                        Components.StyledText {
                            anchors.verticalCenter: parent.verticalCenter
                            text: userWidget.modelData.name
                            font.pixelSize: Services.Ui.textBody
                            font.bold: true
                        }
                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            width: yoursTag.implicitWidth + Services.Ui.spaceSm * 2
                            height: yoursTag.implicitHeight + Services.Ui.spaceXs
                            radius: Services.Ui.radiusSm
                            color: Services.Ui.fieldColor
                            border.color: Services.Ui.subtleBorder
                            border.width: 1
                            Components.StyledText {
                                id: yoursTag
                                anchors.centerIn: parent
                                text: "yours"
                                color: Services.Colors.surfaceVariantText
                                font.family: Services.Ui.uiFont
                                font.pixelSize: Services.Ui.textCaption
                            }
                        }
                    }
                    Components.StyledText {
                        visible: text !== ""
                        width: parent.width
                        text: userWidget.modelData.about ?? ""
                        color: Services.Colors.surfaceVariantText
                        font.pixelSize: Services.Ui.textSmall
                        wrapMode: Text.WordWrap
                    }
                }
            }
            Repeater {
                model: Services.WidgetCatalog.userErrors
                Components.StyledText {
                    required property var modelData
                    width: parent.width
                    text: modelData.id + ": " + modelData.message
                    color: Services.Colors.red
                    font.pixelSize: Services.Ui.textSmall
                    wrapMode: Text.WordWrap
                }
            }
            Components.StyledText {
                width: parent.width
                text: Services.WidgetCatalog.userDir
                color: Services.Colors.surfaceVariantText
                font.pixelSize: Services.Ui.textSmall
                wrapMode: Text.WrapAnywhere
            }
            Row {
                spacing: 8
                Components.TextButton {
                    text: "Open widgets folder"
                    onClicked: Quickshell.execDetached(["sh", "-c", "mkdir -p \"$1\" && exec xdg-open \"$1\"",
                        "sh", Services.WidgetCatalog.userDir])
                }
                Components.TextButton {
                    text: "Look again"
                    onClicked: Services.WidgetCatalog.rescanUser()
                }
            }
        }

        Components.Card {
            id: presetsCard
            x: 24
            width: col.width - 48
            title: "Layouts"
            description: "Save the bar as it is now — its widgets and look — so you can come back to it after experimenting. \"" + Services.Settings.defaultBarPresetName + "\" is the stock bar."

            readonly property var names: Services.Settings.allBarPresets.map(preset => preset.name)
            property string selectedName: ""
            /// The "Before <name>" layout the last "Use this layout" saved.
            property string lastBackup: ""
            readonly property string presetName: names.includes(selectedName) ? selectedName : names[0] ?? ""

            SettingsUi.OptionRow {
                visible: presetsCard.names.length > 0
                title: "Pick a layout"
                Column {
                    width: parent.width
                    spacing: 8
                    Components.StyledDropdown {
                        width: parent.width
                        labelWidth: 0
                        model: presetsCard.names
                        currentValue: presetsCard.presetName
                        onSelected: name => presetsCard.selectedName = name
                    }
                    Flow {
                        width: parent.width
                        visible: presetsCard.presetName !== ""
                        spacing: Services.Ui.spaceSm

                        Components.TextButton {
                            text: "Use this layout"
                            onClicked: presetsCard.lastBackup =
                                Services.Settings.applyBarPresetKeepingCurrent(presetsCard.presetName, root.layoutTarget)
                        }
                        Components.ConfirmButton {
                            visible: presetsCard.presetName !== Services.Settings.defaultBarPresetName
                            text: "Delete it"
                            confirmText: "Delete"
                            question: "Delete the layout \"" + presetsCard.presetName + "\"?"
                            onConfirmed: {
                                if (presetsCard.lastBackup === presetsCard.presetName)
                                    presetsCard.lastBackup = "";
                                Services.Settings.deleteBarPreset(presetsCard.presetName);
                            }
                        }
                    }
                    Components.StatusLine {
                        kind: "ok"
                        text: presetsCard.lastBackup && presetsCard.names.includes(presetsCard.lastBackup)
                            ? "The bar you had is saved as \"" + presetsCard.lastBackup + "\": pick it above to go back."
                            : ""
                    }
                }
            }

            SettingsUi.OptionRow {
                title: "Save the bar as it is now"
                description: "Give it a name, like \"Work\" or \"Minimal\"."
                Components.SettingField {
                    id: presetNameField
                    width: parent.width
                }
            }
            Components.TextButton {
                readonly property string presetName: presetNameField.text.trim()
                readonly property bool duplicate: presetsCard.names.includes(presetName)
                text: duplicate ? "That name is taken" : "Save layout"
                enabled: presetName !== "" && !duplicate
                onClicked: {
                    if (Services.Settings.saveBarPreset(presetName, root.layoutTarget)) {
                        presetsCard.selectedName = presetName;
                        presetNameField.text = "";
                    }
                }
            }
        }

    }

    Loader {
        id: editor
        parent: root
        anchors.fill: parent
        z: 1
        active: root.editedWidget !== null
        sourceComponent: optionsEditor
    }

    /// A widget's options (components/widgeteditor/WidgetEditor.qml).
    Component {
        id: optionsEditor
        WidgetEditorUi.WidgetEditor {
            loc: root.editedWidget
            layoutTarget: root.layoutTarget
            title: loc ? root.displayName(loc.widget) : ""
            sectionLabel: loc ? root.sectionLabel(loc.sec) : ""
            onBackRequested: root.closeDetail()
            onWidgetPatched: patch => root.updateWidget(root.editingId, patch)
            onSpacerOptionEdited: (key, value, applyToAll) => root.updateSpacerOption(root.editingId, key, value, applyToAll)
        }
    }

    // Floating drag ghost (follows the cursor while a row is dragged).
    Item {
        id: dragGhost
        parent: root
        width: Math.max(110, Math.min(Services.Ui.px(280), ghostText.implicitWidth + Services.Ui.spaceLg))
        height: Math.max(28, ghostText.implicitHeight + Services.Ui.spaceSm)
        z: 1000
        visible: root.draggingId !== ""
        property string label: ""

        Rectangle {
            anchors.fill: parent
            radius: Services.Ui.radiusSm
            color: Services.Colors.accent
            opacity: 0.92
            Components.StyledText {
                id: ghostText
                anchors.centerIn: parent
                text: dragGhost.label
                color: Services.Colors.textOn(Services.Colors.accent)
                font.family: Services.Ui.uiFont
                font.pixelSize: Services.Ui.textSmall
                font.bold: true
                elide: Text.ElideRight
                width: parent.width - 8
                horizontalAlignment: Text.AlignHCenter
            }
        }
    }
}
