import QtQuick
import QtQuick.Layouts
import "../../components" as Components
import "../../components/settings" as SettingsUi
import "../../services" as Services

SettingsUi.SettingsPage {
    id: root
    anchors.fill: parent
    horizontalPadding: Services.Ui.spaceXl

    readonly property int cardWidth: Math.min(rowWidth, Services.Ui.px(660))

    readonly property var backend: Services.Wm.bspwm
    readonly property var workspaces: backend.workspaces.slice().sort((a, b) => a.idx - b.idx)
    readonly property var duplicateNames: new Set(workspaces.map(w => w.name)
        .filter((name, index, names) => names.indexOf(name) !== index))
    readonly property var monitorLabels: {
        const labels = Object.create(null);
        for (const name of backend.monitorNames)
            labels[name] = name === backend.primaryOutput ? name + " (primary)" : name;
        return labels;
    }
    readonly property bool editable: backend.ready && !backend.optionsBusy && backend.monitorNames.length > 1
    readonly property bool canEditWorkspaces: backend.ready && !backend.optionsBusy
    readonly property var placement: workspaces.filter(w => !duplicateNames.has(w.name))
        .map(w => ({ workspace: w.name, output: outputFor(w) }))
    readonly property bool dirty: workspaces.some(w => outputFor(w) !== w.output)
    readonly property bool leavesMonitorEmpty: dirty && backend.monitorNames.some(
        name => !workspaces.some(w => outputFor(w) === name))
    property var draft: ({})
    property string message: ""
    property bool failed: false
    property double editingId: 0
    property string editedName: ""

    function outputFor(workspace) {
        const output = draft[workspace.id];
        return backend.monitorNames.includes(output) ? output : workspace.output;
    }

    function setOutput(workspace, output) {
        draft = Object.assign({}, draft, { [workspace.id]: output });
    }

    Connections {
        target: Services.Wm.bspwm
        function onPlacementFinished(applied, message, failed) {
            const remaining = Object.assign({}, root.draft);
            for (const w of root.workspaces)
                if (applied.some(row => row.workspace === w.name)) delete remaining[w.id];
            root.draft = remaining;
            root.failed = failed;
            root.message = message || "Workspace placement saved.";
        }

        function onWorkspaceAdded(name, error) {
            if (!error) workspaceName.text = "";
            addCard.error = error;
            addCard.message = error || "Added workspace " + name + ".";
        }

        function onWorkspaceEdited(result, error) {
            root.failed = !!error;
            root.message = error || (result.name === null ? "Removed workspace " + result.workspace + "."
                : "Renamed workspace " + result.workspace + " to " + result.name + ".");
            if (!error) root.editingId = 0;
        }
    }

    Components.Card {
        x: root.horizontalPadding
        width: root.cardWidth
        title: "Workspace placement"

        Column {
            id: workspaceTable
            width: parent.width
            visible: root.workspaces.length > 0
            spacing: 0

            readonly property int rowHeight: 40
            readonly property bool stacked: width < Services.Ui.px(270)
            readonly property int monitorWidth: Math.min(Services.Ui.px(270), width * 0.54)
            readonly property int actionWidth: Services.Ui.px(68)

            RowLayout {
                width: parent.width
                spacing: Services.Ui.spaceSm
                visible: !workspaceTable.stacked

                Components.StyledText {
                    Layout.fillWidth: true
                    leftPadding: Services.Ui.spaceXs
                    bottomPadding: Services.Ui.spaceSm
                    text: workspaceTable.width < Services.Ui.px(370) ? "Name" : "Workspace"
                    font.family: Services.Ui.uiFont
                    font.pixelSize: Services.Ui.textSmall
                    font.bold: true
                    color: Services.Colors.surfaceVariantText
                    elide: Text.ElideRight
                }

                Components.StyledText {
                    Layout.preferredWidth: workspaceTable.monitorWidth
                    leftPadding: Services.Ui.spaceXs
                    bottomPadding: Services.Ui.spaceSm
                    text: "Monitor"
                    font.family: Services.Ui.uiFont
                    font.pixelSize: Services.Ui.textSmall
                    font.bold: true
                    color: Services.Colors.surfaceVariantText
                    elide: Text.ElideRight
                }

                Item { Layout.preferredWidth: workspaceTable.actionWidth }
            }

            Repeater {
                model: root.workspaces

                delegate: Column {
                    id: workspaceRow
                    required property var modelData
                    width: parent.width
                    spacing: 0

                    readonly property bool editing: root.editingId === modelData.id
                    readonly property string proposedName: editing ? root.editedName.trim() : ""
                    readonly property bool duplicate: proposedName !== modelData.name
                        && root.workspaces.some(w => w.name === proposedName)
                    readonly property bool canRename: proposedName !== "" && proposedName !== modelData.name && !duplicate
                    readonly property bool canRemove: root.workspaces.some(w => w.output === modelData.output && w.id !== modelData.id)

                    function rename() {
                        if (root.canEditWorkspaces && canRename)
                            root.backend.editWorkspace(modelData, proposedName);
                    }

                    Rectangle {
                        width: parent.width
                        height: 1
                        color: Services.Ui.subtleBorder
                    }

                    GridLayout {
                        width: parent.width
                        columnSpacing: Services.Ui.spaceSm
                        rowSpacing: 0
                        columns: workspaceTable.stacked ? 2 : 3

                        Item {
                            Layout.row: 0
                            Layout.column: 0
                            Layout.fillWidth: true
                            Layout.preferredHeight: workspaceTable.rowHeight
                            Layout.alignment: Qt.AlignTop

                            Components.StyledText {
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                leftPadding: Services.Ui.spaceXs
                                text: workspaceRow.modelData.name
                                elide: Text.ElideRight
                                font.bold: workspaceRow.modelData.isFocused || workspaceRow.editing
                                color: workspaceRow.modelData.isFocused ? Services.Colors.accent : Services.Colors.foreground
                            }
                        }

                        Components.StyledDropdown {
                            Layout.row: workspaceTable.stacked ? 1 : 0
                            Layout.column: workspaceTable.stacked ? 0 : 1
                            Layout.columnSpan: workspaceTable.stacked ? 2 : 1
                            Layout.fillWidth: workspaceTable.stacked
                            Layout.preferredWidth: workspaceTable.monitorWidth
                            headerHeight: workspaceTable.rowHeight
                            Layout.alignment: Qt.AlignTop
                            model: root.backend.monitorNames
                            labels: root.monitorLabels
                            currentValue: root.outputFor(workspaceRow.modelData)
                            enabled: root.editable && !root.duplicateNames.has(workspaceRow.modelData.name)
                            onSelected: output => root.setOutput(workspaceRow.modelData, output)
                        }

                        Components.TextButton {
                            objectName: "editBspwmWorkspace:" + workspaceRow.modelData.name
                            Layout.row: 0
                            Layout.column: workspaceTable.stacked ? 1 : 2
                            Layout.alignment: Qt.AlignTop
                            Layout.preferredWidth: workspaceTable.actionWidth
                            Layout.topMargin: (workspaceTable.rowHeight - buttonHeight) / 2
                            fontFamily: Services.Ui.uiFont
                            idleColor: workspaceRow.editing ? Services.Ui.fieldColor : "transparent"
                            idleBorderColor: "transparent"
                            text: workspaceRow.editing ? "Cancel" : "Edit"
                            enabled: root.canEditWorkspaces
                            onClicked: {
                                root.message = "";
                                root.failed = false;
                                if (workspaceRow.editing) {
                                    root.editingId = 0;
                                } else {
                                    root.editedName = workspaceRow.modelData.name;
                                    root.editingId = workspaceRow.modelData.id;
                                }
                            }
                        }
                    }

                    Rectangle {
                        width: parent.width
                        implicitHeight: fields.implicitHeight + 2 * Services.Ui.spaceSm
                        radius: Services.Ui.radiusSm
                        color: Services.Colors.surfaceContainerLow
                        visible: workspaceRow.editing

                        Column {
                            id: fields
                            x: Services.Ui.spaceMd
                            y: Services.Ui.spaceSm
                            width: parent.width - 2 * x
                            spacing: Services.Ui.spaceXs

                            SettingsUi.OptionRow {
                                title: "Name or number"

                                Components.SettingField {
                                    objectName: "renameBspwmWorkspaceName"
                                    width: parent.width
                                    text: workspaceRow.editing ? root.editedName : ""
                                    onLiveEdited: if (workspaceRow.editing) root.editedName = text
                                    onSubmitted: workspaceRow.rename()
                                }
                            }

                            Components.StatusLine {
                                kind: workspaceRow.duplicate || root.failed ? "error" : "info"
                                text: workspaceRow.duplicate ? "A workspace with that name already exists."
                                    : root.failed ? root.message
                                    : !workspaceRow.canRemove ? "This monitor needs at least one workspace." : ""
                            }

                            Flow {
                                width: parent.width
                                spacing: Services.Ui.spaceSm

                                Components.TextButton {
                                    objectName: "renameBspwmWorkspace"
                                    text: "Rename"
                                    enabled: root.canEditWorkspaces && workspaceRow.canRename
                                    onClicked: workspaceRow.rename()
                                }

                                Components.ConfirmButton {
                                    objectName: "removeBspwmWorkspace"
                                    enabled: root.canEditWorkspaces && workspaceRow.canRemove
                                    question: "Remove this workspace? Its windows move to a neighboring workspace on this monitor."
                                    onConfirmed: root.backend.editWorkspace(workspaceRow.modelData)
                                }
                            }
                        }
                    }
                }
            }

            Rectangle {
                width: parent.width
                height: 1
                color: Services.Ui.subtleBorder
            }
        }

        Flow {
            width: parent.width
            spacing: Services.Ui.spaceSm

            Components.TextButton {
                text: root.dirty ? "Apply placement" : "Save current placement"
                enabled: root.editable && root.placement.length > 0 && !root.leavesMonitorEmpty
                fontFamily: Services.Ui.uiFont
                fontBold: root.dirty
                idleColor: root.dirty ? Services.Colors.accent : Services.Ui.fieldColor
                idleTextColor: root.dirty ? Services.Colors.background : Services.Colors.foreground
                onClicked: root.backend.placeWorkspaces(root.placement)
            }

            Components.LinkButton {
                text: "Discard"
                visible: root.dirty
                enabled: !root.backend.optionsBusy
                onClicked: { root.draft = {}; root.message = ""; }
            }

            Components.LinkButton {
                text: "Forget saved placement"
                visible: !root.dirty && (Services.Settings.bspwmWorkspacePlacement ?? []).some(row => !row.created)
                enabled: !root.backend.optionsBusy
                onClicked: {
                    Services.Settings.bspwmWorkspacePlacement = Services.Settings.bspwmWorkspacePlacement.filter(row => row.created);
                    root.failed = false;
                    root.message = "Startup placement will apply at the next login.";
                }
            }
        }

        Components.StatusLine {
            kind: root.backend.optionsBusy ? "loading" : root.failed || root.leavesMonitorEmpty ? "error" : "info"
            text: !root.backend.ready ? "Waiting for BSPWM…"
                : root.backend.optionsBusy ? "Working…"
                : root.leavesMonitorEmpty ? "Keep at least one workspace on each monitor."
                : root.message || (root.backend.monitorNames.length < 2 ? "Connect another monitor to move workspaces." : "")
        }

        Components.StatusLine {
            kind: "info"
            text: root.duplicateNames.size > 0 ? "Give workspaces unique names to save their monitor assignments." : ""
        }
    }

    Components.Card {
        id: addCard
        x: root.horizontalPadding
        width: root.cardWidth
        title: "New workspace"
        enabled: root.backend.ready && !root.backend.optionsBusy && root.backend.monitorNames.length > 0

        property string pickedOutput: ""
        property string message: ""
        property string error: ""
        readonly property string name: workspaceName.text.trim()
        readonly property string output: root.backend.monitorNames.includes(pickedOutput) ? pickedOutput
            : root.backend.primaryOutput || (root.backend.monitorNames[0] ?? "")
        readonly property bool nameTaken: root.workspaces.some(w => w.name === name)

        function add() {
            if (enabled && name && !nameTaken && root.backend.addWorkspace(name, output)) {
                message = "";
                error = "";
            }
        }

        GridLayout {
            id: addForm
            width: parent.width
            columns: width >= Services.Ui.px(500) ? 3 : 1
            columnSpacing: Services.Ui.spaceMd
            rowSpacing: Services.Ui.spaceSm

            SettingsUi.OptionRow {
                Layout.fillWidth: true
                Layout.preferredWidth: Services.Ui.px(200)
                topPadding: 0
                bottomPadding: 0
                title: "Name or number"

                Components.SettingField {
                    id: workspaceName
                    objectName: "bspwmWorkspaceName"
                    width: parent.width
                    placeholder: "e.g. 10 or Chat"
                    onSubmitted: addCard.add()
                    onLiveEdited: { addCard.message = ""; addCard.error = ""; }
                }
            }

            SettingsUi.OptionRow {
                Layout.fillWidth: true
                Layout.preferredWidth: Services.Ui.px(210)
                topPadding: 0
                bottomPadding: 0
                title: "Monitor"

                Components.StyledDropdown {
                    objectName: "bspwmWorkspaceMonitor"
                    width: parent.width
                    headerHeight: 32
                    model: root.backend.monitorNames
                    labels: root.monitorLabels
                    currentValue: addCard.output
                    onSelected: output => addCard.pickedOutput = output
                }
            }

            Components.TextButton {
                objectName: "addBspwmWorkspace"
                Layout.alignment: Qt.AlignTop
                Layout.topMargin: addForm.columns === 3 ? workspaceName.parent.y : 0
                text: "Add workspace"
                fontFamily: Services.Ui.uiFont
                fontBold: true
                idleColor: enabled ? Services.Colors.accent : Services.Ui.fieldColor
                idleTextColor: enabled ? Services.Colors.background : Services.Colors.foreground
                enabled: addCard.name !== "" && !addCard.nameTaken && addCard.output !== ""
                onClicked: addCard.add()
            }
        }

        Components.StatusLine {
            kind: addCard.nameTaken || addCard.error ? "error" : "ok"
            text: addCard.nameTaken ? "A workspace with that name already exists." : addCard.message
        }
    }
}
