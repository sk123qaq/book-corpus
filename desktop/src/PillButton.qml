import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Rectangle {
    id: root
    property string text: ""
    property string variant: "ghost" // "primary" | "ghost" | "soft" | "teal" | "danger"
    property bool compact: false
    property string iconName: ""
    property string trailingIcon: ""
    property string toolTipText: ""
    property int horizontalPadding: compact ? 13 : 18
    property int fontSize: compact ? Math.max(10, theme.fontSize - 2) : Math.max(11, theme.fontSize - 1)
    property bool checked: false
    signal clicked()

    readonly property bool hovered: ma.containsMouse && root.enabled
    readonly property bool pressed: ma.pressed && root.enabled
    readonly property bool isActiveAccent: variant === "primary" || checked

    implicitHeight: compact ? 30 : 36
    implicitWidth: contentRow.implicitWidth + horizontalPadding * 2
    radius: height / 2
    opacity: 1.0

    border.width: (isActiveAccent && root.enabled) ? 0 : 1
    border.color: {
        if (!root.enabled)
            return Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.08 : 0.14)
        if (variant === "danger")
            return Qt.rgba(theme.danger.r, theme.danger.g, theme.danger.b, hovered ? 0.55 : 0.30)
        if (variant === "teal")
            return Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, hovered ? 0.52 : 0.32)
        if (variant === "soft")
            return hovered ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.40)
                           : Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.14 : 0.20)
        return hovered ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.34)
                       : (theme.light ? Qt.rgba(1, 1, 1, 0.92) : Qt.rgba(1, 1, 1, 0.14))
    }

    gradient: (isActiveAccent && root.enabled) ? primaryGrad : null
    color: {
        if (!root.enabled)
            return Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.055 : 0.10)
        if (isActiveAccent) return "transparent"
        if (variant === "teal")
            return Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, pressed ? 0.20 : (hovered ? 0.15 : 0.10))
        if (variant === "danger")
            return Qt.rgba(theme.danger.r, theme.danger.g, theme.danger.b, pressed ? 0.14 : (hovered ? 0.10 : 0.05))
        if (variant === "soft")
            return theme.light
                   ? (hovered ? "#fffdfa" : Qt.rgba(1, 0.992, 0.980, 0.84))
                   : Qt.rgba(theme.surface.r, theme.surface.g, theme.surface.b, hovered ? 0.95 : 0.78)
        return theme.light
               ? (hovered ? "#fffdfa" : Qt.rgba(0.996, 0.992, 0.984, 0.82))
               : Qt.rgba(theme.surface.r, theme.surface.g, theme.surface.b, hovered ? 0.92 : 0.74)
    }

    Gradient {
        id: primaryGrad
        orientation: Gradient.Horizontal
        GradientStop {
            position: 0.0
            color: root.pressed ? Qt.darker(theme.accent, 1.12)
                                : (root.hovered ? Qt.lighter(theme.accent, 1.10) : Qt.lighter(theme.accent, 1.05))
        }
        GradientStop {
            position: 1.0
            color: root.pressed ? Qt.darker(theme.accent, 1.24)
                                : (root.hovered ? Qt.darker(theme.accent, 1.12) : Qt.darker(theme.accent, 1.18))
        }
    }

    // Subtle elevation ring for ghost/soft buttons on warm paper
    Rectangle {
        visible: !root.isActiveAccent && variant === "ghost" && theme.light
        anchors.fill: parent
        anchors.margins: -1
        radius: root.radius + 1
        color: "transparent"
        border.width: 1
        border.color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, root.hovered ? 0.12 : 0.08)
        z: -1
    }

    readonly property color contentColor: {
        if (!root.enabled) return Qt.rgba(theme.muted.r, theme.muted.g, theme.muted.b, 0.82)
        if (isActiveAccent) return theme.accentForeground
        if (variant === "teal") return theme.light ? Qt.darker(theme.accent, 1.32) : theme.accent
        if (variant === "danger") return theme.danger
        return theme.foreground
    }

    RowLayout {
        id: contentRow
        anchors.centerIn: parent
        spacing: 6

        AppIcon {
            visible: root.iconName.length > 0
            name: root.iconName
            iconSize: root.compact ? 13 : 15
            iconColor: root.contentColor
        }

        Label {
            visible: root.text.length > 0
            text: root.text
            color: root.contentColor
            font.pixelSize: root.fontSize
            font.weight: (root.isActiveAccent || root.variant === "teal" || root.compact) ? Font.DemiBold : Font.Medium
            verticalAlignment: Text.AlignVCenter
        }

        AppIcon {
            visible: root.trailingIcon.length > 0
            name: root.trailingIcon
            iconSize: root.compact ? 13 : 14
            iconColor: root.contentColor
        }
    }

    ToolTip.visible: root.toolTipText.length > 0 && ma.containsMouse
    ToolTip.text: root.toolTipText

    MouseArea {
        id: ma
        anchors.fill: parent
        enabled: root.enabled
        hoverEnabled: true
        cursorShape: root.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
        onClicked: root.clicked()
    }
}
