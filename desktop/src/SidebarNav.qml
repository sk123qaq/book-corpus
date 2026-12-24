import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

Rectangle {
    id: root
    color: theme.surfaceAlt

    readonly property bool collapsed: backend.sidebarCollapsed
    readonly property int navWidth: collapsed ? 60 : 216
    signal openImport()
    signal openSettings()
    signal openPalette()

    Rectangle {
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        width: 1
        color: theme.border
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: collapsed ? 8 : 12
        spacing: 6

        // Brand seal header
        RowLayout {
            Layout.fillWidth: true
            Layout.bottomMargin: 8
            spacing: 10

            Image {
                source: "qrc:/book-corpus.svg"
                Layout.preferredWidth: 28
                Layout.preferredHeight: 28
                sourceSize.width: 56
                sourceSize.height: 56
                Layout.alignment: Qt.AlignHCenter | Qt.AlignVCenter
                fillMode: Image.PreserveAspectFit
            }

            ColumnLayout {
                visible: !root.collapsed
                Layout.fillWidth: true
                spacing: 0

                Label {
                    text: "书库"
                    font.pixelSize: theme.fontSize + 2
                    font.bold: true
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

            ToolButton {
                visible: !root.collapsed
                implicitWidth: 28
                implicitHeight: 28
                padding: 0
                text: "«"
                font.pixelSize: theme.fontSize + 1
                ToolTip.visible: hovered
                ToolTip.text: "收起侧栏 (Ctrl+B)"
                onClicked: backend.sidebarCollapsed = true
            }
        }

        // Primary navigation
        Repeater {
            model: [
                { key: "home", glyph: "⌂", label: "今日概览", hint: "Ctrl+1" },
                { key: "search", glyph: "⌕", label: "找一段", hint: "Ctrl+2" },
                { key: "reading", glyph: "◫", label: "翻开书", hint: "Ctrl+3" },
                { key: "daily", glyph: "◷", label: "往期日课", hint: "Ctrl+4" },
                { key: "ops", glyph: "⚙", label: "操作台", hint: "Ctrl+5" }
            ]

            delegate: Rectangle {
                required property var modelData
                readonly property bool selected: backend.activeTab === modelData.key
                Layout.fillWidth: true
                Layout.preferredHeight: 38
                radius: Math.min(8, Math.max(theme.radius, 4))
                color: selected ? theme.colors.selection
                                : (navMouse.containsMouse ? Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.06) : "transparent")

                Rectangle {
                    visible: selected
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    width: 3
                    height: 18
                    radius: 2
                    color: theme.accent
                }

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: root.collapsed ? 0 : 12
                    anchors.rightMargin: root.collapsed ? 0 : 10
                    spacing: 10

                    Label {
                        text: modelData.glyph
                        font.pixelSize: theme.fontSize + 2
                        color: selected ? theme.accent : theme.muted
                        Layout.preferredWidth: root.collapsed ? navWidth - 16 : 20
                        horizontalAlignment: Text.AlignHCenter
                    }

                    Label {
                        visible: !root.collapsed
                        text: modelData.label
                        font.pixelSize: theme.fontSize
                        font.weight: selected ? Font.DemiBold : Font.Normal
                        color: selected ? theme.foreground : theme.foreground
                        Layout.fillWidth: true
                        elide: Text.ElideRight
                    }

                    Label {
                        visible: !root.collapsed && navMouse.containsMouse
                        text: modelData.hint
                        font.pixelSize: Math.max(9, theme.fontSize - 3)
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

        // Workspace badge
        Rectangle {
            visible: !root.collapsed && backend.currentWorkspace.length > 0
            Layout.fillWidth: true
            Layout.preferredHeight: wsCol.implicitHeight + 16
            radius: Math.min(8, Math.max(theme.radius, 4))
            color: theme.surface
            border.color: theme.border
            border.width: 1

            ColumnLayout {
                id: wsCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.margins: 10
                spacing: 2

                Label {
                    text: "当前工作区"
                    font.pixelSize: Math.max(10, theme.fontSize - 3)
                    color: theme.muted
                }
                Label {
                    text: backend.overview.workspace_name || backend.currentWorkspace.split("/").pop() || "书库"
                    font.pixelSize: theme.fontSize - 1
                    font.weight: Font.DemiBold
                    color: theme.foreground
                    elide: Text.ElideRight
                    Layout.fillWidth: true
                }
                Label {
                    text: backend.currentWorkspace
                    font.pixelSize: Math.max(9, theme.fontSize - 4)
                    color: theme.muted
                    elide: Text.ElideMiddle
                    Layout.fillWidth: true
                }
            }

            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: root.openSettings()
            }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 1
            color: theme.border
            Layout.topMargin: 4
            Layout.bottomMargin: 4
        }

        // Bottom actions
        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 34
            radius: Math.min(8, Math.max(theme.radius, 4))
            color: importMa.containsMouse ? Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.06) : "transparent"

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: root.collapsed ? 0 : 12
                anchors.rightMargin: root.collapsed ? 0 : 10
                spacing: 10

                Label {
                    text: "+"
                    font.pixelSize: theme.fontSize + 4
                    color: theme.accent
                    Layout.preferredWidth: root.collapsed ? navWidth - 16 : 20
                    horizontalAlignment: Text.AlignHCenter
                }
                Label {
                    visible: !root.collapsed
                    text: "导入电子书"
                    font.pixelSize: theme.fontSize - 1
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
            Layout.preferredHeight: 34
            radius: Math.min(8, Math.max(theme.radius, 4))
            color: settingsMa.containsMouse ? Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.06) : "transparent"

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: root.collapsed ? 0 : 12
                anchors.rightMargin: root.collapsed ? 0 : 10
                spacing: 10

                Label {
                    text: "≡"
                    font.pixelSize: theme.fontSize + 2
                    color: theme.muted
                    Layout.preferredWidth: root.collapsed ? navWidth - 16 : 20
                    horizontalAlignment: Text.AlignHCenter
                }
                Label {
                    visible: !root.collapsed
                    text: "设置与体检"
                    font.pixelSize: theme.fontSize - 1
                    color: theme.foreground
                    Layout.fillWidth: true
                }
            }
            ToolTip.visible: root.collapsed && settingsMa.containsMouse
            ToolTip.text: "设置与体检 (Ctrl+,)"
            MouseArea {
                id: settingsMa
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.openSettings()
            }
        }

        ToolButton {
            visible: root.collapsed
            Layout.alignment: Qt.AlignHCenter
            implicitWidth: 36
            implicitHeight: 28
            padding: 0
            text: "»"
            ToolTip.visible: hovered
            ToolTip.text: "展开侧栏 (Ctrl+B)"
            onClicked: backend.sidebarCollapsed = false
        }
    }
}
