import QtQuick
import QtQuick.Layouts
import "../../../services" as Services
import "../../../components" as Components
import "../../../components/settings" as SettingsUi

/// Weather: the place and units for the bar's weather widget
/// (services/Weather.qml, Open-Meteo), and what it shows right now.
SettingsUi.SettingsPage {
    id: root
    anchors.fill: parent
    horizontalPadding: 24

    /// The line under the City field: what the lookup found, or why not.
    readonly property var lookup: lookupStatus(Services.Settings.weatherCity, Services.Weather.loaded,
        Services.Weather.errorMessage, Services.Weather.cityName, Services.Weather.region)

    function lookupStatus(city, loaded, error, found, region) {
        if (city.trim().length < 2)
            return { kind: "info", text: "Type a city to see its weather." };
        if (error !== "")
            return { kind: "error", text: error };
        if (!loaded)
            return { kind: "loading", text: "Looking up " + city.trim() + "…" };
        return { kind: "ok", text: "Found: " + found + (region !== "" ? ", " + region : "") };
    }

    // ─── Location ───
    Components.Card {
        x: root.horizontalPadding; width: root.rowWidth
        title: "Your location"
        description: "Used for the weather widget on the bar. A change is saved when you press Enter or leave the box."

        SettingsUi.OptionRow {
            title: "City"
            Components.SettingField {
                width: parent.width
                placeholder: "e.g. London"
                Component.onCompleted: text = Services.Settings.weatherCity
                onEdited: v => Services.Settings.weatherCity = v.trim()
            }
        }
        Components.StatusLine {
            objectName: "lookupStatus"
            kind: root.lookup.kind
            text: root.lookup.text
        }

        SettingsUi.OptionRow {
            title: "Country"
            description: "Optional. Helps when several places share a name (London, UK or London, Canada)."
            Components.SettingField {
                width: parent.width
                placeholder: "e.g. UK or GB"
                Component.onCompleted: text = Services.Settings.weatherCountry
                onEdited: v => Services.Settings.weatherCountry = v.trim()
            }
        }
    }

    // ─── Units ───
    Components.Card {
        x: root.horizontalPadding; width: root.rowWidth
        title: "Units"

        SettingsUi.ChoiceRow {
            showHeading: false
            choices: [{ value: "metric", label: "Celsius (°C)", hint: "Wind in metres per second." },
                      { value: "imperial", label: "Fahrenheit (°F)", hint: "Wind in miles per hour." }]
            value: Services.Settings.weatherUnits
            onSelected: value => Services.Settings.weatherUnits = value
        }
    }

    // ─── Now ───
    Components.Card {
        x: root.horizontalPadding; width: root.rowWidth
        title: "Now"
        description: Services.Weather.loaded && !Services.Weather.error ? "What the bar's weather widget shows." : ""

        RowLayout {
            width: parent.width
            visible: Services.Weather.loaded && !Services.Weather.error
            spacing: 18

            // Condition icon, in the global icon set.
            Components.StyledText {
                textFormat: Text.RichText
                text: Services.Icons.span(Services.Icons.weather(Services.Weather.weatherId, "auto"),
                    "auto", Services.Colors.accent)
                font.pixelSize: Services.Ui.px(44)
            }

            Column {
                spacing: 2
                Components.StyledText {
                    text: Services.Weather.temp + Services.Weather.unitSymbol
                    color: Services.Weather.tempColor
                    font.pixelSize: Services.Ui.px(32)
                    font.bold: true
                }
                Components.StyledText {
                    text: Services.Weather.description.charAt(0).toUpperCase()
                        + Services.Weather.description.slice(1) + " · " + Services.Weather.cityName
                    color: Services.Colors.foreground
                    font.family: Services.Ui.uiFont
                    font.pixelSize: Services.Ui.textBodyLarge
                }
            }

            Item { Layout.fillWidth: true }

            Components.StatRows {
                Layout.preferredWidth: 220
                entries: [
                    ["Feels like", Services.Weather.feelsLike + Services.Weather.unitSymbol],
                    ["Humidity", Services.Weather.humidity + "%"],
                    ["Wind", Services.Weather.windSpeed + " " + Services.Weather.windUnit]
                ]
            }
        }
        // Not loaded yet / failed: the Location card's line says why.
        Components.Prose {
            visible: !Services.Weather.loaded || Services.Weather.error
            text: "Nothing to show yet; see the line under City."
        }

        Components.TextButton {
            text: "Refresh now"
            fontFamily: Services.Ui.uiFont
            enabled: Services.Settings.weatherCity.trim().length >= 2
            onClicked: Services.Weather.refresh()
        }
    }

    Components.LinkButton {
        x: root.horizontalPadding
        text: "Forecast by Open-Meteo"
        font.pixelSize: Services.Ui.textCaption
        onClicked: Qt.openUrlExternally("https://open-meteo.com/")
    }
}
