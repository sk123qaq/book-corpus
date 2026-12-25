import QtQuick

Item {
    id: root
    property int cardRadius: 18
    property bool hovered: false
    property bool highlighted: false
    property color tintColor: "transparent"
    property color borderOverride: "transparent"
    property real bgAlpha: theme.light ? 0.90 : 0.72
    property bool showShadow: true
    default property alias contentData: inner.data

    // Soft layered drop shadow (zero shader dependencies, clean in offscreen & Wayland)
    Rectangle {
        visible: root.showShadow
        anchors.fill: body
        anchors.topMargin: root.hovered ? 3 : 2
        anchors.leftMargin: -1
        anchors.rightMargin: -1
        anchors.bottomMargin: root.hovered ? -5 : -3
        radius: root.cardRadius + 1
        color: theme.light
               ? Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, root.hovered ? 0.08 : 0.045)
               : Qt.rgba(0, 0, 0, root.hovered ? 0.28 : 0.18)
        Behavior on anchors.bottomMargin { NumberAnimation { duration: 150 } }
    }

    // Subtle crisp outer hairline so frosted white borders stay legible on warm paper
    Rectangle {
        anchors.fill: body
        anchors.margins: -1
        radius: root.cardRadius + 1
        color: "transparent"
        border.width: 1
        border.color: root.borderOverride.a > 0 ? root.borderOverride
                    : (root.highlighted ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.36)
                    : (root.hovered ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.28)
                    : Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.075 : 0.18)))
        Behavior on border.color { ColorAnimation { duration: 160 } }
    }

    Rectangle {
        id: body
        anchors.fill: parent
        radius: root.cardRadius
        clip: true
        border.width: 1
        border.color: theme.light ? Qt.rgba(1, 1, 1, 0.88) : Qt.rgba(1, 1, 1, 0.10)
        gradient: Gradient {
            GradientStop {
                position: 0.0
                color: root.tintColor.a > 0
                       ? Qt.tint(Qt.rgba(theme.surface.r, theme.surface.g, theme.surface.b, root.bgAlpha),
                                 Qt.rgba(root.tintColor.r, root.tintColor.g, root.tintColor.b, theme.light ? 0.12 : 0.16))
                       : (theme.light
                          ? Qt.rgba(1.0, 0.992, 0.980, root.bgAlpha)
                          : Qt.rgba(theme.surface.r, theme.surface.g, theme.surface.b, root.bgAlpha))
            }
            GradientStop {
                position: 1.0
                color: root.tintColor.a > 0
                       ? Qt.tint(Qt.rgba(theme.surface.r, theme.surface.g, theme.surface.b, Math.max(0.55, root.bgAlpha - 0.12)),
                                 Qt.rgba(root.tintColor.r, root.tintColor.g, root.tintColor.b, theme.light ? 0.05 : 0.08))
                       : (theme.light
                          ? Qt.rgba(0.996, 0.980, 0.957, Math.max(0.58, root.bgAlpha - 0.14))
                          : Qt.rgba(theme.surfaceAlt.r, theme.surfaceAlt.g, theme.surfaceAlt.b, Math.max(0.58, root.bgAlpha - 0.10)))
            }
        }

        Item {
            id: inner
            anchors.fill: parent
        }
    }
}
