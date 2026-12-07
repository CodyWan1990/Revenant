import QtQuick
import QtQuick.Layouts
import "../services" as Services
import "../components" as Components
import "../components/appearance" as AppearanceUi
import "../components/bar" as BarUi

/// Quick theme: the current desktop and three small galleries for switching it.
BarUi.BarWidget {
    id: root

    icon: "theme"
    defaultAccent: Services.Colors.color5
    clickable: true
    onClicked: themePopup.isOpen ? themePopup.close() : themePopup.open()

    readonly property var presets: Services.Settings.themePresets ?? []
    readonly property var sections: [
        { id: "looks", title: "Looks", icon: "\uf02e", page: "presets", manage: "Manage looks",
            shown: instance.showPresets ?? true },
        { id: "colours", title: "Colours", icon: "\uf1fc", page: "colours", manage: "Colour settings",
            shown: instance.showColours ?? true },
        { id: "wallpapers", title: "Wallpapers", icon: "\uf03e", page: "wallpapers", manage: "Wallpaper settings",
            shown: instance.showWallpapers ?? true }
    ].filter(section => section.shown)
    property string section: ""
    readonly property var currentSection: sections.find(s => s.id === section)
        ?? sections.find(s => s.id === "looks" && presets.length > 0)
        ?? sections.find(s => s.id === "colours") ?? sections[0] ?? null
    readonly property string activeSection: currentSection?.id ?? ""
    onActiveSectionChanged: library?.positionViewAtBeginning()
    readonly property bool wallpapersVisible: themePopup.isOpen && activeSection === "wallpapers"
    onWallpapersVisibleChanged: if (wallpapersVisible) Services.Wallpaper.loadFiles()

    readonly property var currentTheme: Services.Theme.themes.find(t => t.slug === Services.Theme.currentSlug)
    readonly property var liveWallpapers: Services.Wallpaper.current
    readonly property var activeWallpapers: (Services.Settings.barOutputs.length > 0 ? Services.Settings.barOutputs : ["*"])
        .map(output => liveWallpapers[output] ?? liveWallpapers["*"] ?? "")
    readonly property string wallpaperSummary: activeWallpapers.some(path => path !== activeWallpapers[0])
        ? "Individual wallpapers" : activeWallpapers[0].split("/").pop() || "No wallpaper"
    property string colourFilter: "all"

    Components.WidgetPopup {
        id: themePopup
        bar: root.bar
        parentWidget: root
        title: "Themes & wallpapers"
        titleIcon: "theme"
        contentWidth: root.instance.popupWidth ?? 460
        contentHeight: Math.min(root.instance.maxPopupHeight ?? 560,
            headerSpace + hubHeader.height + Math.ceil(library.count / library.columns) * library.cellHeight + contentMargins * 2)
        accentColor: Services.Colors.color5

        onOpening: { Services.Theme.refresh(); Services.Wallpaper.refresh(); }

        Item {
            id: frame
            anchors.fill: parent

            GridView {
                id: library
                anchors.fill: parent
                anchors.topMargin: inlineHeader ? 0 : hubHeader.height
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                // Very short popups need to scroll the controls as well as the gallery.
                readonly property bool inlineHeader: frame.height < hubHeader.height + cellHeight
                onInlineHeaderChanged: scrollStart.restart()
                readonly property int columns: root.activeSection === "wallpapers" ? Math.max(1, root.instance.wallpaperColumns ?? 2)
                    : Math.max(1, Math.floor(width / Services.Ui.px(180)))
                cellWidth: Math.floor(width / columns)
                cellHeight: root.activeSection === "colours" ? Services.Ui.px(134)
                    : Math.round(cellWidth * 9 / 16) + Services.Ui.px(root.activeSection === "looks" ? 42 : 30)
                model: !themePopup.visible ? [] : root.activeSection === "looks" ? root.presets
                    : root.activeSection === "wallpapers" ? Services.Wallpaper.files
                    : root.activeSection === "colours" ? Services.Theme.themes.filter(theme =>
                        root.colourFilter === "all" || (root.colourFilter === "mine" ? theme.userFile
                        : theme.dark === (root.colourFilter === "dark"))) : []

                header: Item {
                    width: library.width
                    height: library.inlineHeader ? hubHeader.height : 0
                }

                Timer {
                    id: scrollStart
                    interval: 0
                    onTriggered: library.positionViewAtBeginning()
                }

                delegate: Item {
                    id: cell
                    required property var modelData
                    width: library.cellWidth
                    height: library.cellHeight
                    Loader {
                        anchors.fill: parent
                        anchors.margins: Services.Ui.spaceXs
                        sourceComponent: root.activeSection === "looks" ? lookCard
                            : root.activeSection === "colours" ? themeCard : wallpaperCard

                        Component {
                            id: lookCard
                            AppearanceUi.LookTile {
                                preset: cell.modelData
                                active: Services.Theme.activePreset?.id === cell.modelData.id
                                showEdit: false
                                onClicked: {
                                    const id = cell.modelData.id;
                                    themePopup.close();
                                    Services.Theme.applyPreset(id);
                                }
                            }
                        }

                        Component {
                            id: themeCard
                            AppearanceUi.ThemeCard {
                                theme: cell.modelData
                                showLightTag: root.colourFilter === "all"
                                current: Services.Theme.currentSlug === cell.modelData.slug
                                onClicked: {
                                    Services.Theme.apply(cell.modelData.slug);
                                    if (root.instance.closeOnPick ?? false)
                                        themePopup.close();
                                }
                            }
                        }

                        Component {
                            id: wallpaperCard
                            Components.InteractiveListRow {
                                id: wallpaper
                                readonly property string path: Services.Wallpaper.pathOf(String(cell.modelData))
                                readonly property bool current: root.activeWallpapers.every(applied =>
                                    Services.Wallpaper.same(applied, path))
                                tile: true
                                radius: Services.Ui.radiusMd
                                idleColor: Services.Colors.surfaceContainerLow
                                border.color: hovered || current ? themePopup.widgetAccent : Services.Colors.outlineVariant
                                border.width: current ? 2 : 1
                                onClicked: {
                                    Services.Wallpaper.set(path, "*");
                                    if (root.instance.closeOnPick ?? false)
                                        themePopup.close();
                                }

                                Image {
                                    anchors.fill: parent
                                    anchors.margins: Services.Ui.spaceXs
                                    anchors.bottomMargin: Services.Ui.px(24)
                                    source: "file://" + wallpaper.path
                                    sourceSize.width: 440
                                    sourceSize.height: 248
                                    fillMode: Image.PreserveAspectCrop
                                    clip: true
                                    asynchronous: true
                                }
                                Components.StyledText {
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.bottom: parent.bottom
                                    anchors.margins: Services.Ui.spaceSm
                                    anchors.bottomMargin: Services.Ui.spaceXs
                                    text: (wallpaper.current ? "✓ " : "") + cell.modelData
                                    color: wallpaper.current ? themePopup.widgetAccent : Services.Colors.foreground
                                    font.family: Services.Ui.uiFont
                                    font.pixelSize: Services.Ui.textSmall
                                    font.bold: wallpaper.current
                                    elide: Text.ElideMiddle
                                }
                            }
                        }
                    }
                }
            }

            Rectangle {
                id: hubHeader
                parent: library.inlineHeader && library.headerItem ? library.headerItem : frame
                width: frame.width
                height: controls.implicitHeight + Services.Ui.spaceSm
                z: 2
                color: themePopup.surface === "pill" ? (root.bar?.widgetSurfaceColor ?? Services.Colors.widgetSurface) : themePopup.color

                ColumnLayout {
                    id: controls
                    width: parent.width
                    spacing: Services.Ui.spaceSm

                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: desktop.implicitHeight + Services.Ui.spaceMd * 2
                        radius: Services.Ui.radiusMd
                        color: Services.Colors.surfaceContainerLow
                        border.width: 1
                        border.color: Services.Colors.outlineVariant

                        RowLayout {
                            id: desktop
                            x: Services.Ui.spaceMd
                            y: Services.Ui.spaceMd
                            width: parent.width - Services.Ui.spaceMd * 2
                            spacing: Services.Ui.spaceMd

                            AppearanceUi.MonitorMiniMap {
                                wallpapers: themePopup.visible ? root.liveWallpapers : ({})
                                pictureHeight: Services.Ui.px(84)
                                maxPictureWidth: Math.max(1, Math.floor(desktop.width * 0.46))
                                showNames: false
                            }
                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: Services.Ui.spaceXs

                                Components.StyledText {
                                    text: "Current desktop"
                                    color: Services.Colors.surfaceVariantText
                                    font.family: Services.Ui.uiFont
                                    font.pixelSize: Services.Ui.textSmall
                                }
                                Components.StyledText {
                                    Layout.fillWidth: true
                                    text: root.currentTheme?.name ?? (Services.Theme.currentSlug || "No theme")
                                    font.family: Services.Ui.uiFont
                                    font.pixelSize: Services.Ui.textTitle
                                    font.bold: true
                                    elide: Text.ElideRight
                                }
                                Components.SwatchRow {
                                    colors: root.currentTheme?.swatches ?? []
                                    visible: colors.length > 0
                                    size: Services.Ui.px(10)
                                    dotRadius: Services.Ui.radiusSm
                                }
                                Components.StyledText {
                                    Layout.fillWidth: true
                                    text: Services.Theme.activePreset ? "Look · " + Services.Theme.activePreset.name
                                        : root.wallpaperSummary
                                    color: Services.Colors.primaryContainerText
                                    font.family: Services.Ui.uiFont
                                    font.pixelSize: Services.Ui.textSmall
                                    elide: Text.ElideRight
                                }
                            }
                        }
                    }

                    Components.SectionTabs {
                        Layout.fillWidth: true
                        visible: root.sections.length > 1
                        sections: root.sections
                        current: root.activeSection
                        fill: true
                        fontFamily: Services.Ui.uiFont
                        onSelected: id => root.section = id
                    }

                    Components.SegmentedControl {
                        Layout.fillWidth: true
                        visible: root.activeSection === "colours"
                        model: ["all", "dark", "light", "mine"]
                        currentValue: root.colourFilter
                        onSelected: value => root.colourFilter = value
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Services.Ui.spaceSm

                        Components.StyledText {
                            Layout.fillWidth: true
                            visible: root.activeSection === "wallpapers"
                            text: "Applies to all monitors"
                            color: Services.Colors.surfaceVariantText
                            font.family: Services.Ui.uiFont
                            font.pixelSize: Services.Ui.textSmall
                            elide: Text.ElideRight
                        }
                        Item { Layout.fillWidth: true; visible: root.activeSection !== "wallpapers" }
                        Components.LinkButton {
                            visible: root.activeSection !== "wallpapers"
                                && Services.Theme.slugs.includes(Services.Theme.previousSlug)
                            text: "Undo colours"
                            onClicked: Services.Theme.applyPrevious()
                        }
                        Components.TextButton {
                            text: root.currentSection?.manage ?? "Appearance settings"
                            fontFamily: Services.Ui.uiFont
                            buttonHeight: Services.Ui.px(28)
                            horizontalPadding: Services.Ui.spaceSm
                            onClicked: {
                                themePopup.close();
                                Services.Actions.settingsPage(root.currentSection?.page ?? "theme");
                            }
                        }
                    }

                    Components.StatusLine {
                        Layout.fillWidth: true
                        kind: "error"
                        text: root.activeSection === "wallpapers" ? Services.Wallpaper.error : Services.Theme.lastError
                    }
                    Components.Prose {
                        Layout.fillWidth: true
                        visible: library.count === 0 && root.activeSection !== ""
                        text: root.activeSection === "looks" ? "Save a look in Settings to switch to it here."
                            : root.activeSection === "wallpapers" ? (Services.Wallpaper.filesLoading
                                ? "Loading wallpapers…" : "Choose a wallpaper folder in Settings.")
                            : Services.Theme.loading ? "Loading themes…" : "No themes in this filter."
                    }
                }
            }

        }
    }
}
