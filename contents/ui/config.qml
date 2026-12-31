import QtQuick
import QtQuick.Controls as QtControls
import QtQuick.Layouts as QtLayouts
import QtQuick.Dialogs
import org.kde.kirigami as Kirigami
import org.kde.kcmutils as KCM

KCM.SimpleKCM {
    id: config_page

    property alias cfg_flush_time: config_flush_time.value
    property alias cfg_time_offset: config_time_offset.value
    property string cfg_text_color
    property string cfg_text_font
    property string cfg_first_language
    property string cfg_second_language
    property string cfg_second_language_wrapping
    property string cfg_text_align
    property string cfg_api_mode
    property alias cfg_data_dir: data_dir_field.text

    readonly property font previewFont: cfg_text_font ? cfg_text_font : Kirigami.Theme.defaultFont

    function formatFontLabel() {
        if (!cfg_text_font) {
            return i18n("Default");
        }
        const f = previewFont;
        const sizeLabel = f.pointSize > 0 ? (f.pointSize + "pt") : (f.pixelSize > 0 ? (f.pixelSize + "px") : "");
        return sizeLabel ? (f.family + ", " + sizeLabel) : f.family;
    }

    Kirigami.FormLayout {
        QtLayouts.RowLayout {
            Kirigami.FormData.label: i18n("Flush time:")
            QtControls.SpinBox {
                id: config_flush_time
                from: 10
                to: 2000
                stepSize: 10
            }
            QtControls.Label {
                text: i18n("ms (10~2000ms)")
            }
        }

        QtLayouts.RowLayout {
            Kirigami.FormData.label: i18n("Time offset:")
            QtControls.SpinBox {
                id: config_time_offset
                from: -2000
                to: 2000
                stepSize: 500
            }
            QtControls.Label {
                text: i18n("ms (-2000~2000ms)")
            }
        }

        QtLayouts.RowLayout {
            Kirigami.FormData.label: i18n("Color:")
            Rectangle {
                implicitHeight: 24
                implicitWidth: 24
                border.color: Kirigami.Theme.textColor
                color: config_page.cfg_text_color || "white"
                radius: 4
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        text_color.selectedColor = config_page.cfg_text_color || "white";
                        text_color.open();
                    }
                }
            }
            QtControls.Label {
                text: config_page.cfg_text_color || "white"
            }

            ColorDialog {
                id: text_color
                title: i18n("Set text color")
                onAccepted: {
                    config_page.cfg_text_color = text_color.selectedColor.toString();
                }
            }
        }

        QtLayouts.RowLayout {
            Kirigami.FormData.label: i18n("Font:")
            QtControls.Button {
                id: font_button
                text: config_page.formatFontLabel()
                onClicked: {
                    text_font.selectedFont = config_page.previewFont;
                    text_font.open();
                }
            }
            QtControls.Button {
                text: i18n("Reset")
                enabled: config_page.cfg_text_font !== ""
                onClicked: config_page.cfg_text_font = ""
            }

            FontDialog {
                id: text_font
                onAccepted: {
                    config_page.cfg_text_font = text_font.selectedFont;
                }
            }
        }

        QtLayouts.ColumnLayout {
            Kirigami.FormData.label: i18n("First language:")
            Kirigami.FormData.buddyFor: first_lang_original

            QtControls.RadioButton {
                id: first_lang_original
                text: "original"
                checked: config_page.cfg_first_language === "original" || config_page.cfg_first_language === ""
                onClicked: config_page.cfg_first_language = "original"
            }
            QtControls.RadioButton {
                text: "translated"
                checked: config_page.cfg_first_language === "translated"
                onClicked: config_page.cfg_first_language = "translated"
            }
            QtControls.RadioButton {
                text: "romaji"
                enabled: config_page.cfg_api_mode === "legacy"
                checked: config_page.cfg_first_language === "romaji"
                onClicked: config_page.cfg_first_language = "romaji"
            }
        }

        QtLayouts.ColumnLayout {
            Kirigami.FormData.label: i18n("Second language wrapping:")
            Kirigami.FormData.buddyFor: wrap_disable

            QtControls.RadioButton {
                id: wrap_disable
                text: "disable"
                checked: config_page.cfg_second_language_wrapping === "disable" || config_page.cfg_second_language_wrapping === ""
                onClicked: config_page.cfg_second_language_wrapping = "disable"
            }
            QtControls.RadioButton {
                text: "enable"
                checked: config_page.cfg_second_language_wrapping === "enable"
                onClicked: config_page.cfg_second_language_wrapping = "enable"
            }
        }

        QtLayouts.ColumnLayout {
            Kirigami.FormData.label: i18n("Second language:")
            Kirigami.FormData.buddyFor: second_lang_disable

            QtControls.RadioButton {
                id: second_lang_disable
                text: "disable"
                checked: config_page.cfg_second_language === "disable" || config_page.cfg_second_language === ""
                onClicked: config_page.cfg_second_language = "disable"
            }
            QtControls.RadioButton {
                text: "original"
                checked: config_page.cfg_second_language === "original"
                onClicked: config_page.cfg_second_language = "original"
            }
            QtControls.RadioButton {
                text: "translated"
                checked: config_page.cfg_second_language === "translated"
                onClicked: config_page.cfg_second_language = "translated"
            }
            QtControls.RadioButton {
                text: "romaji"
                enabled: config_page.cfg_api_mode === "legacy"
                checked: config_page.cfg_second_language === "romaji"
                onClicked: config_page.cfg_second_language = "romaji"
            }
        }

        QtLayouts.ColumnLayout {
            Kirigami.FormData.label: i18n("Text align:")
            Kirigami.FormData.buddyFor: align_left

            QtControls.RadioButton {
                id: align_left
                text: "Left"
                checked: config_page.cfg_text_align === "Left" || config_page.cfg_text_align === ""
                onClicked: config_page.cfg_text_align = "Left"
            }
            QtControls.RadioButton {
                text: "Center"
                checked: config_page.cfg_text_align === "Center"
                onClicked: config_page.cfg_text_align = "Center"
            }
            QtControls.RadioButton {
                text: "Right"
                checked: config_page.cfg_text_align === "Right"
                onClicked: config_page.cfg_text_align = "Right"
            }
        }

        QtLayouts.ColumnLayout {
            Kirigami.FormData.label: i18n("YesPlayMusic API:")
            Kirigami.FormData.buddyFor: api_mode_v3

            QtControls.RadioButton {
                id: api_mode_v3
                text: i18n("v3.1+ (Plugin Bridge)")
                checked: config_page.cfg_api_mode !== "legacy"
                onClicked: {
                    config_page.cfg_api_mode = "v3";
                    if (config_page.cfg_first_language === "romaji") {
                        config_page.cfg_first_language = "original";
                    }
                    if (config_page.cfg_second_language === "romaji") {
                        config_page.cfg_second_language = "disable";
                    }
                }
            }
            QtControls.RadioButton {
                text: i18n("Legacy (HTTP API)")
                checked: config_page.cfg_api_mode === "legacy"
                onClicked: config_page.cfg_api_mode = "legacy"
            }
        }

        QtControls.TextField {
            id: data_dir_field
            Kirigami.FormData.label: i18n("Bridge data dir:")
            QtLayouts.Layout.fillWidth: true
            enabled: config_page.cfg_api_mode !== "legacy"
            placeholderText: i18n("Auto (~/.config/YesPlayMusic-go or ~/.local/share/YesPlayMusic)")
        }
    }
}
