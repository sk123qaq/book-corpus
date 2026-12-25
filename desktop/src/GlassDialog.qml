import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Dialog {
    id: root
    property string badgeText: ""
    property string badgeVariant: "accent"
    property bool dangerTone: false
    property bool showCloseButton: true
    property bool hideHeader: false
    property string dialogTitle: ""
    property alias bodyContent: bodyItem.data
    property alias footerContent: footRow.data

    parent: Overlay.overlay
    anchors.centerIn: Overlay.overlay
    modal: true
    padding: 0
    topPadding: 0
    bottomPadding: 0
    leftPadding: 0
    rightPadding: 0
    header: Item { height: 0 }
    footer: Item { height: 0 }

    Overlay.modal: Rectangle {
        color: theme.light
               ? Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.22)
               : Qt.rgba(0, 0, 0, 0.52)
    }

    background: Item {
        property real radius: 22
        Rectangle {
            anchors.fill: card
            anchors.topMargin: 10
            anchors.bottomMargin: -10
            anchors.leftMargin: -4
            anchors.rightMargin: -4
            radius: 24
            color: theme.light
                   ? Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.14)
                   : Qt.rgba(0, 0, 0, 0.45)
        }
        Rectangle {
            id: card
            anchors.fill: parent
            radius: 22
            clip: true
            color: theme.light ? "#fffdfa" : theme.surface
            border.width: 1
            border.color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.10 : 0.20)

            SoftGlow {
                anchors.fill: parent
                glowColor: root.dangerTone ? theme.danger : theme.accent
                glowAlpha: theme.light ? 0.12 : 0.16
                centerX: 0.96
                centerY: 0.0
                radiusPx: 260
            }
        }
    }

    contentItem: ColumnLayout {
        spacing: 0

        // Clean header (no flat gray slab)
        RowLayout {
            visible: !root.hideHeader
            Layout.fillWidth: true
            Layout.leftMargin: 22
            Layout.rightMargin: 18
            Layout.topMargin: 18
            Layout.bottomMargin: 12
            spacing: 10

            Label {
                text: root.dialogTitle || root.title
                font.family: "Noto Serif CJK SC"
                font.pixelSize: theme.fontSize + 6
                font.weight: Font.Bold
                color: theme.foreground
                elide: Text.ElideRight
                Layout.maximumWidth: root.width - 150
            }

            GlassChip {
                visible: root.badgeText.length > 0
                text: root.badgeText
                variant: root.badgeVariant
                chipHeight: 22
            }

            Item { Layout.fillWidth: true }

            Rectangle {
                visible: root.showCloseButton
                width: 30; height: 30; radius: 15
                color: closeMa.containsMouse
                       ? Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.09)
                       : Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.045)
                border.width: 1
                border.color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.08 : 0.15)
                AppIcon { anchors.centerIn: parent; name: "close"; iconSize: 13; iconColor: theme.muted }
                MouseArea {
                    id: closeMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.close()
                }
            }
        }

        // Body
        Item {
            id: bodyItem
            Layout.fillWidth: true
            Layout.fillHeight: true
            implicitHeight: childrenRect.height
        }

        // Footer (auto-hides if empty)
        Rectangle {
            visible: footRow.children.length > 0
            Layout.fillWidth: true
            Layout.preferredHeight: 1
            color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.08 : 0.14)
        }

        RowLayout {
            id: footRow
            visible: children.length > 0
            Layout.fillWidth: true
            Layout.leftMargin: 22
            Layout.rightMargin: 22
            Layout.topMargin: 13
            Layout.bottomMargin: 16
            spacing: 8
        }
    }
}
