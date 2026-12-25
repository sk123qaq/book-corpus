import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

ComboBox {
    id: root
    property bool pill: true
    property var labelFunc: null
    property string popupTextOverride: ""

    implicitWidth: pill ? 116 : 160
    implicitHeight: pill ? 30 : 36
    font.pixelSize: pill ? Math.max(10, theme.fontSize - 2) : Math.max(11, theme.fontSize - 1)
    leftPadding: 0
    rightPadding: 0
    topPadding: 0
    bottomPadding: 0
    hoverEnabled: true

    function itemLabel(val) {
        if (labelFunc) return String(labelFunc(val))
        return val === undefined || val === null ? "" : String(val)
    }

    indicator: AppIcon {
        x: root.width - width - 10
        y: (root.height - height) / 2
        name: "chevronDown"
        iconSize: 13
        iconColor: root.popup.visible
                   ? (theme.light ? Qt.darker(theme.accent, 1.30) : theme.accent)
                   : theme.muted
        rotation: root.popup.visible ? 180 : 0
        Behavior on rotation { NumberAnimation { duration: 140 } }
    }

    contentItem: Label {
        leftPadding: 13
        rightPadding: 28
        text: root.displayText
        font.pixelSize: root.font.pixelSize
        font.weight: root.pill ? Font.DemiBold : Font.Medium
        color: root.enabled ? theme.foreground : theme.muted
        verticalAlignment: Text.AlignVCenter
        elide: Text.ElideRight
    }

    background: Item {
        Rectangle {
            visible: root.activeFocus || root.popup.visible
            anchors.fill: bodyRect
            anchors.margins: -3
            radius: bodyRect.radius + 3
            color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.14 : 0.22)
        }
        Rectangle {
            id: bodyRect
            anchors.fill: parent
            radius: root.pill ? height / 2 : 12
            color: theme.light
                   ? (root.hovered || root.pressed || root.popup.visible
                      ? "#fffdfa"
                      : Qt.rgba(1, 0.992, 0.980, 0.82))
                   : (root.hovered || root.pressed || root.popup.visible
                      ? Qt.rgba(theme.surfaceAlt.r, theme.surfaceAlt.g, theme.surfaceAlt.b, 0.95)
                      : Qt.rgba(theme.surfaceAlt.r, theme.surfaceAlt.g, theme.surfaceAlt.b, 0.72))
            border.width: 1
            border.color: root.activeFocus || root.popup.visible
                          ? theme.accent
                          : (root.hovered
                             ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.42)
                             : Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? (root.pill ? 0.14 : 0.10) : 0.20))
            Behavior on border.color { ColorAnimation { duration: 140 } }
        }
    }

    delegate: ItemDelegate {
        id: optDel
        required property var modelData
        required property int index
        width: popList.width
        height: 32
        highlighted: root.highlightedIndex === index
        hoverEnabled: true

        readonly property bool isCurrent: root.currentIndex === index

        contentItem: RowLayout {
            spacing: 8
            Label {
                text: root.itemLabel(optDel.modelData)
                font.pixelSize: Math.max(10, theme.fontSize - 2)
                font.weight: optDel.isCurrent ? Font.Bold : Font.Normal
                color: optDel.isCurrent
                       ? (theme.light ? Qt.darker(theme.accent, 1.32) : theme.accent)
                       : theme.foreground
                verticalAlignment: Text.AlignVCenter
                elide: Text.ElideRight
                Layout.fillWidth: true
            }
            AppIcon {
                visible: optDel.isCurrent
                name: "check"
                iconSize: 12
                iconColor: theme.light ? Qt.darker(theme.accent, 1.32) : theme.accent
                strokeWidth: 2.4
            }
        }

        background: Rectangle {
            radius: 8
            color: (optDel.isCurrent || optDel.hovered || optDel.highlighted)
                   ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.13 : 0.22)
                   : "transparent"
        }
    }

    popup: Popup {
        parent: Overlay.overlay
        x: {
            if (!Overlay.overlay) return 0
            const p = root.mapToItem(Overlay.overlay, 0, root.height + 5)
            return Math.max(8, Math.min(p.x, Overlay.overlay.width - width - 8))
        }
        y: {
            if (!Overlay.overlay) return root.height + 5
            const p = root.mapToItem(Overlay.overlay, 0, root.height + 5)
            const oh = Overlay.overlay.height
            if (p.y + implicitHeight > oh - 12 && p.y - root.height - implicitHeight - 10 > 8)
                return p.y - root.height - implicitHeight - 10
            return p.y
        }
        width: Math.max(root.width, 118)
        implicitHeight: Math.min(260, popList.implicitHeight + 10)
        padding: 5
        z: 1000
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside

        background: Item {
            Rectangle {
                anchors.fill: popRect
                anchors.topMargin: 4
                anchors.bottomMargin: -4
                anchors.leftMargin: -1
                anchors.rightMargin: -1
                radius: 13
                color: theme.light
                       ? Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.10)
                       : Qt.rgba(0, 0, 0, 0.40)
            }
            Rectangle {
                id: popRect
                anchors.fill: parent
                radius: 12
                color: theme.light ? "#fffdfa" : theme.surface
                border.width: 1
                border.color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.14 : 0.22)
            }
        }

        contentItem: ListView {
            id: popList
            clip: true
            implicitHeight: contentHeight
            model: root.popup.visible ? root.delegateModel : null
            currentIndex: root.highlightedIndex
            ScrollIndicator.vertical: ScrollIndicator {}
        }
    }
}
