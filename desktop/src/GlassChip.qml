import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Rectangle {
    id: root
    property string text: ""
    property string variant: "neutral" // "neutral" | "accent" | "ok" | "warn" | "danger" | "rose"
    property bool showDot: false
    property int chipHeight: 23
    property int fontSize: Math.max(10, theme.fontSize - 3)

    readonly property color fgColor: {
        if (variant === "accent") return theme.light ? Qt.darker(theme.accent, 1.32) : Qt.lighter(theme.accent, 1.2)
        if (variant === "ok") return theme.light ? "#2f7d6b" : theme.success
        if (variant === "warn") return theme.light ? "#96620e" : theme.warning
        if (variant === "danger") return theme.danger
        if (variant === "rose") return theme.light ? "#a35652" : theme.colors.cyan
        return theme.muted
    }

    readonly property color baseColor: {
        if (variant === "accent") return theme.accent
        if (variant === "ok") return theme.light ? "#2f7d6b" : theme.success
        if (variant === "warn") return theme.warning
        if (variant === "danger") return theme.danger
        if (variant === "rose") return theme.colors.cyan || theme.danger
        return theme.foreground
    }

    implicitHeight: chipHeight
    implicitWidth: row.implicitWidth + 18
    radius: height / 2
    color: variant === "neutral"
           ? (theme.light ? Qt.rgba(1, 0.992, 0.980, 0.76) : Qt.rgba(theme.surface.r, theme.surface.g, theme.surface.b, 0.65))
           : Qt.rgba(baseColor.r, baseColor.g, baseColor.b, theme.light ? 0.13 : 0.18)
    border.width: 1
    border.color: variant === "neutral"
                  ? Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.09 : 0.16)
                  : Qt.rgba(baseColor.r, baseColor.g, baseColor.b, theme.light ? 0.22 : 0.30)

    RowLayout {
        id: row
        anchors.centerIn: parent
        spacing: 5

        Rectangle {
            visible: root.showDot
            width: 5
            height: 5
            radius: 3
            color: root.fgColor
        }

        Label {
            text: root.text
            color: root.fgColor
            font.pixelSize: root.fontSize
            font.weight: variant === "neutral" ? Font.Medium : Font.DemiBold
            verticalAlignment: Text.AlignVCenter
        }
    }
}
