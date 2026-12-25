import QtQuick

Item {
    id: root
    property bool checked: false
    signal toggled(bool value)

    implicitWidth: 38
    implicitHeight: 22
    opacity: enabled ? 1.0 : 0.45

    Rectangle {
        id: track
        anchors.fill: parent
        radius: height / 2
        gradient: root.checked ? onGrad : null
        color: root.checked ? "transparent"
                            : Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.20 : 0.28)

        Gradient {
            id: onGrad
            orientation: Gradient.Horizontal
            GradientStop { position: 0.0; color: Qt.lighter(theme.accent, 1.06) }
            GradientStop { position: 1.0; color: Qt.darker(theme.accent, 1.18) }
        }

        Rectangle {
            id: knob
            width: 18
            height: 18
            radius: 9
            y: 2
            x: root.checked ? parent.width - width - 2 : 2
            color: "#FFFFFF"
            border.width: 1
            border.color: Qt.rgba(0, 0, 0, 0.08)

            Behavior on x { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
        }
    }

    MouseArea {
        anchors.fill: parent
        enabled: root.enabled
        cursorShape: root.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
        onClicked: root.toggled(!root.checked)
    }
}
