import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Rectangle {
    id: root
    color: Qt.rgba(theme.surfaceAlt.r, theme.surfaceAlt.g, theme.surfaceAlt.b, theme.light ? 0.86 : 0.78)

    readonly property bool collapsed: backend.sidebarCollapsed
    readonly property int navWidth: collapsed ? 64 : 208
    signal openImport()
    signal openSettings()
    signal openPalette()

    Rectangle {
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        width: 1
        color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.08 : 0.14)
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.leftMargin: collapsed ? 8 : 12
        anchors.rightMargin: collapsed ? 8 : 12
        anchors.topMargin: 16
        anchors.bottomMargin: 14
        spacing: 4

        // Brand seal header
        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: collapsed ? 0 : 4
            Layout.rightMargin: collapsed ? 0 : 2
            Layout.bottomMargin: 12
            spacing: 10

            Image {
                source: "qrc:/book-corpus.svg"
                Layout.preferredWidth: 30
                Layout.preferredHeight: 30
                sourceSize.width: 60
                sourceSize.height: 60
                Layout.alignment: Qt.AlignHCenter | Qt.AlignVCenter
                fillMode: Image.PreserveAspectFit
            }

            ColumnLayout {
                visible: !root.collapsed
                Layout.fillWidth: true
                spacing: 0

                Label {
                    text: "书库"
                    font.pixelSize: theme.fontSize + 5
                    font.weight: Font.Bold
                    color: theme.foreground
                    elide: Text.ElideRight
                    Layout.fillWidth: true
                }
                Label {
                    text: "Book Corpus"
                    font.pixelSize: Math.max(10, theme.fontSize - 3)
                    color: theme.muted
                    elide: Text.ElideRight
                    Layout.fillWidth: true
                }
            }

            Rectangle {
                visible: !root.collapsed
                width: 26
                height: 26
                radius: 8
                color: colMa.containsMouse
                       ? Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.08)
                       : "transparent"

                AppIcon {
                    anchors.centerIn: parent
                    name: "collapse"
                    iconSize: 14
                    strokeWidth: 2
                    iconColor: colMa.containsMouse ? theme.foreground : theme.muted
                }
                ToolTip.visible: colMa.containsMouse
                ToolTip.text: "收起侧栏 (Ctrl+B)"
                MouseArea {
                    id: colMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: backend.sidebarCollapsed = true
                }
            }
        }

        // Primary navigation
        Repeater {
            model: [
                { key: "home", icon: "home", label: "今日概览", hint: "Ctrl+1" },
                { key: "search", icon: "search", label: "找一段", hint: "Ctrl+2" },
                { key: "reading", icon: "book", label: "翻开书", hint: "Ctrl+3" },
                { key: "daily", icon: "clock", label: "往期日课", hint: "Ctrl+4" },
                { key: "ops", icon: "sliders", label: "操作台", hint: "Ctrl+5" },
                { key: "mobile", icon: "phone", label: "手机同步", hint: "Ctrl+6" }
            ]

            delegate: Rectangle {
                required property var modelData
                readonly property bool selected: backend.activeTab === modelData.key
                Layout.fillWidth: true
                Layout.preferredHeight: 38
                radius: 11

                gradient: selected ? navActiveGrad : null
                color: selected ? "transparent"
                                : (navMouse.containsMouse
                                   ? Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.065)
                                   : "transparent")
                border.width: selected ? 1 : 0
                border.color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.20)

                Gradient {
                    id: navActiveGrad
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0.0; color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.20 : 0.26) }
                    GradientStop { position: 1.0; color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.08 : 0.12) }
                }

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: root.collapsed ? 0 : 12
                    anchors.rightMargin: root.collapsed ? 0 : 10
                    spacing: 10

                    Item {
                        Layout.preferredWidth: root.collapsed ? root.navWidth - 16 : 18
                        Layout.preferredHeight: 18
                        AppIcon {
                            anchors.centerIn: parent
                            name: modelData.icon
                            iconSize: 16
                            iconColor: selected ? theme.accent : (navMouse.containsMouse ? theme.foreground : theme.muted)
                        }
                    }

                    Label {
                        visible: !root.collapsed
                        text: modelData.label
                        font.pixelSize: theme.fontSize
                        font.weight: selected ? Font.DemiBold : Font.Normal
                        color: selected ? (theme.light ? Qt.darker(theme.accent, 1.38) : theme.foreground)
                                        : (navMouse.containsMouse ? theme.foreground : theme.muted)
                        Layout.fillWidth: true
                        elide: Text.ElideRight
                    }

                    Label {
                        visible: !root.collapsed && navMouse.containsMouse && !selected
                        text: modelData.hint
                        font.family: "monospace"
                        font.pixelSize: Math.max(9, theme.fontSize - 4)
                        color: theme.muted
                    }
                }

                ToolTip.visible: root.collapsed && navMouse.containsMouse
                ToolTip.text: modelData.label + " (" + modelData.hint + ")"

                MouseArea {
                    id: navMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: backend.switchTab(modelData.key)
                }
            }
        }

        Item { Layout.fillHeight: true }

        // Workspace glass badge
        GlassCard {
            visible: !root.collapsed && backend.currentWorkspace.length > 0
            Layout.fillWidth: true
            Layout.preferredHeight: wsCol.implicitHeight + 20
            Layout.bottomMargin: 6
            cardRadius: 12
            bgAlpha: theme.light ? 0.68 : 0.60
            hovered: wsMa.containsMouse

            ColumnLayout {
                id: wsCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: 12
                anchors.rightMargin: 12
                spacing: 2

                Label {
                    text: "当前工作区"
                    font.pixelSize: Math.max(9, theme.fontSize - 3)
                    color: theme.muted
                }
                Label {
                    text: backend.overview.workspace_name || backend.currentWorkspace.split("/").pop() || "书库"
                    font.pixelSize: Math.max(11, theme.fontSize - 1)
                    font.weight: Font.DemiBold
                    color: theme.foreground
                    elide: Text.ElideRight
                    Layout.fillWidth: true
                }
                Label {
                    text: backend.currentWorkspace
                    font.family: "monospace"
                    font.pixelSize: Math.max(9, theme.fontSize - 4)
                    color: theme.muted
                    elide: Text.ElideMiddle
                    Layout.fillWidth: true
                }
            }

            MouseArea {
                id: wsMa
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.openSettings()
            }
        }

        // Bottom actions
        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 36
            radius: 11
            color: importMa.containsMouse
                   ? Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.07)
                   : "transparent"

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: root.collapsed ? 0 : 12
                anchors.rightMargin: root.collapsed ? 0 : 10
                spacing: 9

                Item {
                    Layout.preferredWidth: root.collapsed ? root.navWidth - 16 : 18
                    Layout.preferredHeight: 18
                    AppIcon {
                        anchors.centerIn: parent
                        name: "plus"
                        iconSize: 15
                        iconColor: theme.accent
                    }
                }
                Label {
                    visible: !root.collapsed
                    text: "导入电子书"
                    font.pixelSize: Math.max(11, theme.fontSize - 1)
                    color: theme.foreground
                    Layout.fillWidth: true
                }
            }
            ToolTip.visible: root.collapsed && importMa.containsMouse
            ToolTip.text: "导入电子书 (Ctrl+O)"
            MouseArea {
                id: importMa
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.openImport()
            }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 36
            radius: 11
            color: settingsMa.containsMouse
                   ? Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.07)
                   : "transparent"

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: root.collapsed ? 0 : 12
                anchors.rightMargin: root.collapsed ? 0 : 10
                spacing: 9

                Item {
                    Layout.preferredWidth: root.collapsed ? root.navWidth - 16 : 18
                    Layout.preferredHeight: 18
                    AppIcon {
                        anchors.centerIn: parent
                        name: "settings"
                        iconSize: 15
                        iconColor: theme.muted
                    }
                }
                Label {
                    visible: !root.collapsed
                    text: "设置与环境检查"
                    font.pixelSize: Math.max(11, theme.fontSize - 1)
                    color: theme.muted
                    Layout.fillWidth: true
                }
            }
            ToolTip.visible: root.collapsed && settingsMa.containsMouse
            ToolTip.text: "设置与环境检查 (Ctrl+,)"
            MouseArea {
                id: settingsMa
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.openSettings()
            }
        }

        Rectangle {
            visible: root.collapsed
            Layout.alignment: Qt.AlignHCenter
            width: 34
            height: 28
            radius: 8
            color: expMa.containsMouse
                   ? Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.08)
                   : "transparent"

            AppIcon {
                anchors.centerIn: parent
                name: "expand"
                iconSize: 14
                strokeWidth: 2
                iconColor: expMa.containsMouse ? theme.foreground : theme.muted
            }
            ToolTip.visible: expMa.containsMouse
            ToolTip.text: "展开侧栏 (Ctrl+B)"
            MouseArea {
                id: expMa
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: backend.sidebarCollapsed = false
            }
        }
    }
}
