import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Item {
    id: root
    property bool checked: false
    property string text: ""
    property int fontSize: Math.max(11, theme.fontSize - 1)
    signal toggled(bool checked)

    implicitHeight: Math.max(22, row.implicitHeight)
    implicitWidth: row.implicitWidth
    opacity: enabled ? 1.0 : 0.50

    RowLayout {
        id: row
        anchors.verticalCenter: parent.verticalCenter
        spacing: 8

        Rectangle {
            id: box
            width: 17
            height: 17
            radius: 6
            color: root.checked
                   ? theme.accent
                   : (theme.light ? Qt.rgba(1, 0.992, 0.980, 0.85) : Qt.rgba(theme.surfaceAlt.r, theme.surfaceAlt.g, theme.surfaceAlt.b, 0.72))
            border.width: 1.5
            border.color: root.checked
                          ? theme.accent
                          : (ma.containsMouse
                             ? theme.accent
                             : Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.26 : 0.30))
            Behavior on color { ColorAnimation { duration: 130 } }
            Behavior on border.color { ColorAnimation { duration: 130 } }

            AppIcon {
                anchors.centerIn: parent
                visible: root.checked
                name: "check"
                iconSize: 11
                strokeWidth: 2.6
                iconColor: theme.light ? "#ffffff" : theme.background
            }
        }

        Label {
            visible: root.text.length > 0
            text: root.text
            color: theme.foreground
            font.pixelSize: root.fontSize
            verticalAlignment: Text.AlignVCenter
        }
    }

    MouseArea {
        id: ma
        anchors.fill: parent
        anchors.margins: -3
        hoverEnabled: true
        cursorShape: root.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
        onClicked: {
            if (!root.enabled) return
            root.checked = !root.checked
            root.toggled(root.checked)
        }
    }
}
