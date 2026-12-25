import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Rectangle {
    id: root
    property var items: [] // [{ key: "...", label: "...", icon: "" }]
    property string currentKey: ""
    property int itemHeight: 30
    property bool stretch: false
    signal selected(string key)

    implicitHeight: itemHeight + 6
    implicitWidth: row.implicitWidth + 6
    radius: height / 2
    color: theme.light ? Qt.rgba(1, 0.992, 0.980, 0.72) : Qt.rgba(theme.surfaceAlt.r, theme.surfaceAlt.g, theme.surfaceAlt.b, 0.72)
    border.width: 1
    border.color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.09 : 0.16)

    RowLayout {
        id: row
        anchors.fill: parent
        anchors.margins: 3
        spacing: 2

        Repeater {
            model: root.items

            delegate: Rectangle {
                required property var modelData
                readonly property bool active: root.currentKey === modelData.key
                Layout.fillWidth: root.stretch
                Layout.preferredHeight: root.itemHeight
                implicitWidth: segRow.implicitWidth + 24
                radius: root.itemHeight / 2

                gradient: active ? activeGrad : null
                color: active ? "transparent"
                              : (segMa.containsMouse
                                 ? Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.05)
                                 : "transparent")

                Gradient {
                    id: activeGrad
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0.0; color: Qt.lighter(theme.accent, 1.06) }
                    GradientStop { position: 1.0; color: Qt.darker(theme.accent, 1.18) }
                }

                RowLayout {
                    id: segRow
                    anchors.centerIn: parent
                    spacing: 5

                    AppIcon {
                        visible: Boolean(modelData.icon)
                        name: modelData.icon || ""
                        iconSize: 13
                        iconColor: active ? theme.accentForeground
                                          : (segMa.containsMouse ? theme.foreground : theme.muted)
                    }

                    Label {
                        text: modelData.label || ""
                        font.pixelSize: Math.max(10, theme.fontSize - 1)
                        font.weight: active ? Font.DemiBold : Font.Normal
                        color: active ? theme.accentForeground
                                      : (segMa.containsMouse ? theme.foreground : theme.muted)
                        verticalAlignment: Text.AlignVCenter
                    }
                }

                MouseArea {
                    id: segMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.selected(modelData.key)
                }
            }
        }
    }
}
