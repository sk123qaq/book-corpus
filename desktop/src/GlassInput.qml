import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Item {
    id: root
    property string label: ""
    property alias text: input.text
    property string placeholderText: ""
    property string iconName: ""
    property bool pill: false
    property bool mono: false
    property bool readOnly: false
    property int echoMode: TextInput.Normal
    property int inputMethodHints: Qt.ImhNone
    property bool showClear: false
    property int fieldHeight: pill ? 34 : 36
    property alias inputItem: input

    signal accepted()
    signal editingFinished()
    signal textEdited(string value)
    signal downPressed()
    signal upPressed()

    implicitHeight: col.implicitHeight
    implicitWidth: pill ? 220 : 180

    function forceActiveFocus() {
        input.forceActiveFocus()
    }

    ColumnLayout {
        id: col
        anchors.fill: parent
        spacing: 5

        Label {
            visible: root.label.length > 0
            text: root.label
            font.pixelSize: Math.max(10, theme.fontSize - 2)
            font.weight: Font.Medium
            color: theme.muted
            Layout.leftMargin: 2
        }

        Item {
            Layout.fillWidth: true
            Layout.preferredHeight: root.fieldHeight

            Rectangle {
                visible: input.activeFocus && root.enabled && !root.readOnly
                anchors.fill: bg
                anchors.margins: -3
                radius: bg.radius + 3
                color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.14 : 0.22)
            }

            Rectangle {
                id: bg
                anchors.fill: parent
                radius: root.pill ? height / 2 : 12
                opacity: root.enabled ? 1.0 : 0.56
                color: theme.light
                       ? (input.activeFocus
                          ? "#fffdfa"
                          : (hoverMa.containsMouse ? Qt.rgba(1, 0.992, 0.980, 0.94) : Qt.rgba(1, 0.992, 0.980, 0.78)))
                       : (input.activeFocus
                          ? Qt.rgba(theme.surfaceAlt.r, theme.surfaceAlt.g, theme.surfaceAlt.b, 0.94)
                          : Qt.rgba(theme.surfaceAlt.r, theme.surfaceAlt.g, theme.surfaceAlt.b, 0.68))
                border.width: 1
                border.color: input.activeFocus && root.enabled
                              ? theme.accent
                              : (hoverMa.containsMouse
                                 ? Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.16 : 0.24)
                                 : Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.10 : 0.18))
                Behavior on border.color { ColorAnimation { duration: 140 } }

                MouseArea {
                    id: hoverMa
                    anchors.fill: parent
                    hoverEnabled: true
                    acceptedButtons: Qt.NoButton
                }

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: root.pill ? 14 : 13
                    anchors.rightMargin: root.pill ? 12 : 11
                    spacing: 8

                    AppIcon {
                        visible: root.iconName.length > 0
                        name: root.iconName
                        iconSize: 14
                        iconColor: input.activeFocus ? theme.accent : theme.muted
                    }

                    TextInput {
                        id: input
                        Layout.fillWidth: true
                        verticalAlignment: Text.AlignVCenter
                        color: theme.foreground
                        selectionColor: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.28)
                        selectedTextColor: theme.foreground
                        font.family: root.mono ? "monospace" : ""
                        font.pixelSize: root.mono
                                        ? Math.max(10, theme.fontSize - 2)
                                        : (root.pill ? Math.max(10, theme.fontSize - 2) : Math.max(11, theme.fontSize - 1))
                        clip: true
                        selectByMouse: true
                        readOnly: root.readOnly
                        echoMode: root.echoMode
                        inputMethodHints: root.inputMethodHints
                        enabled: root.enabled
                        onAccepted: root.accepted()
                        onEditingFinished: root.editingFinished()
                        onTextEdited: root.textEdited(text)
                        Keys.onDownPressed: root.downPressed()
                        Keys.onUpPressed: root.upPressed()

                        Label {
                            visible: !input.text.length && root.placeholderText.length > 0
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.left: parent.left
                            anchors.right: parent.right
                            text: root.placeholderText
                            color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.42 : 0.46)
                            font.pixelSize: input.font.pixelSize
                            font.family: input.font.family
                            elide: Text.ElideRight
                        }
                    }

                    Rectangle {
                        visible: root.showClear && input.text.length > 0 && root.enabled && !root.readOnly
                        width: 18; height: 18; radius: 9
                        color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.10)
                        AppIcon { anchors.centerIn: parent; name: "close"; iconSize: 10; iconColor: theme.muted }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                input.text = ""
                                root.textEdited("")
                                input.forceActiveFocus()
                            }
                        }
                    }
                }
            }
        }
    }
}
