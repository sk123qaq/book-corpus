import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

GlassDialog {
    id: dlg
    objectName: "commandPalette"
    width: 540
    hideHeader: true

    signal openImport()
    signal openSettings()
    signal openShortcuts()

    readonly property var allCommands: [
        { id: "tab:home", title: "今日概览", desc: "查看库统计、今日日课与书架速览", kbd: "Ctrl+1" },
        { id: "tab:search", title: "找一段", desc: "全文检索与原文引证问答", kbd: "Ctrl+2" },
        { id: "tab:reading", title: "翻开书", desc: "书架、书目与正文伴读", kbd: "Ctrl+3" },
        { id: "tab:daily", title: "往期日课", desc: "浏览每日一章归档", kbd: "Ctrl+4" },
        { id: "tab:ops", title: "操作台", desc: "导入处理、书目治理与索引维护", kbd: "Ctrl+5" },
        { id: "tab:mobile", title: "手机同步", desc: "扫码配对、推送书目与接收伴读资料", kbd: "Ctrl+6" },
        { id: "act:import", title: "导入电子书到收件箱", desc: "调用系统文件选择器", kbd: "Ctrl+O" },
        { id: "act:settings", title: "设置与运行环境检查", desc: "工作区与 AI 端点", kbd: "Ctrl+," },
        { id: "act:sidebar", title: "展开 / 收起侧栏", desc: "切换导航栏宽度", kbd: "Ctrl+B" },
        { id: "act:refresh", title: "刷新概览与日课", desc: "重新读取当前工作区数据", kbd: "" },
        { id: "act:shortcuts", title: "查看键盘快捷键", desc: "显示全部快捷键", kbd: "F1" }
    ]

    readonly property var filteredCommands: {
        const q = filterField.text.trim().toLowerCase()
        if (!q) return allCommands
        return allCommands.filter(function(c) {
            return c.title.toLowerCase().indexOf(q) >= 0 || c.desc.toLowerCase().indexOf(q) >= 0
        })
    }

    function runCommand(cmd) {
        if (!cmd) return
        dlg.close()
        if (cmd.id.startsWith("tab:")) backend.switchTab(cmd.id.slice(4))
        else if (cmd.id === "act:import") dlg.openImport()
        else if (cmd.id === "act:settings") dlg.openSettings()
        else if (cmd.id === "act:sidebar") backend.sidebarCollapsed = !backend.sidebarCollapsed
        else if (cmd.id === "act:refresh") backend.refreshAll()
        else if (cmd.id === "act:shortcuts") dlg.openShortcuts()
    }

    onOpened: {
        filterField.text = ""
        cmdList.currentIndex = 0
        filterField.forceActiveFocus()
    }

    bodyContent: ColumnLayout {
        anchors.left: parent.left
        anchors.right: parent.right
        spacing: 0

        Item {
            Layout.fillWidth: true
            Layout.preferredHeight: 62
            GlassInput {
                id: filterField
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: 16
                anchors.rightMargin: 16
                pill: true
                fieldHeight: 38
                iconName: "search"
                showClear: true
                placeholderText: "输入命令或视图名（回车执行，Esc 关闭）…"
                onTextEdited: cmdList.currentIndex = 0
                onAccepted: dlg.runCommand(dlg.filteredCommands[cmdList.currentIndex])
                onDownPressed: if (cmdList.currentIndex < dlg.filteredCommands.length - 1) cmdList.currentIndex += 1
                onUpPressed: if (cmdList.currentIndex > 0) cmdList.currentIndex -= 1
            }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 1
            color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.08 : 0.14)
        }

        ListView {
            id: cmdList
            Layout.fillWidth: true
            Layout.preferredHeight: Math.min(340, Math.max(88, dlg.filteredCommands.length * 52 + 16))
            topMargin: 8
            bottomMargin: 8
            clip: true
            model: dlg.filteredCommands
            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

            delegate: Item {
                required property int index
                required property var modelData
                width: ListView.view.width
                height: 52

                Rectangle {
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 8
                    anchors.topMargin: 1
                    anchors.bottomMargin: 1
                    radius: 12
                    color: index === cmdList.currentIndex || cMa.containsMouse
                           ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.13 : 0.22)
                           : "transparent"

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 14
                        anchors.rightMargin: 14
                        spacing: 12
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 1
                            Label {
                                text: modelData.title
                                font.weight: index === cmdList.currentIndex ? Font.Bold : Font.DemiBold
                                color: theme.foreground
                            }
                            Label {
                                text: modelData.desc
                                font.pixelSize: Math.max(10, theme.fontSize - 2)
                                color: theme.muted
                                elide: Text.ElideRight
                                Layout.fillWidth: true
                            }
                        }
                        Rectangle {
                            visible: modelData.kbd.length > 0
                            implicitWidth: kbdLbl.implicitWidth + 14
                            implicitHeight: 22
                            radius: 6
                            color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.055 : 0.12)
                            border.width: 1
                            border.color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.09 : 0.16)
                            Label {
                                id: kbdLbl
                                anchors.centerIn: parent
                                text: modelData.kbd
                                font.family: "monospace"
                                font.pixelSize: 10
                                color: theme.muted
                            }
                        }
                    }

                    MouseArea {
                        id: cMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: dlg.runCommand(modelData)
                    }
                }
            }
        }
    }
}
