import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

Dialog {
    id: dlg
    objectName: "commandPalette"
    anchors.centerIn: Overlay.overlay
    width: 520
    modal: true
    title: ""
    header: Item {}
    padding: 0
    background: Rectangle {
        color: theme.surface
        border.color: theme.border
        border.width: 1
        radius: Math.min(12, Math.max(theme.radius, 6))
    }

    signal openImport()
    signal openSettings()
    signal openShortcuts()

    readonly property var allCommands: [
        { id: "tab:home", title: "今日概览", desc: "Ctrl+1 · 查看库统计、今日日课与书架速览" },
        { id: "tab:search", title: "找一段", desc: "Ctrl+2 · 全文检索与原文引证问答" },
        { id: "tab:reading", title: "翻开书", desc: "Ctrl+3 · 书架、目录、正文伴读与结构蓝图" },
        { id: "tab:daily", title: "往期日课", desc: "Ctrl+4 · 浏览每日一章归档" },
        { id: "tab:ops", title: "操作台", desc: "Ctrl+5 · 入库拆章、人账与维护" },
        { id: "act:import", title: "导入电子书到收件箱", desc: "Ctrl+O · 调用系统原生文件选择器" },
        { id: "act:settings", title: "设置与系统体检", desc: "Ctrl+, · 工作区、AI 端点与 libsecret" },
        { id: "act:sidebar", title: "展开 / 收起侧栏", desc: "Ctrl+B" },
        { id: "act:refresh", title: "刷新概览与日课", desc: "重新读取当前工作区数据" },
        { id: "act:shortcuts", title: "查看键盘快捷键", desc: "F1 / Ctrl+?" }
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

    ColumnLayout {
        anchors.left: parent.left
        anchors.right: parent.right
        spacing: 0

        TextField {
            id: filterField
            Layout.fillWidth: true
            Layout.margins: 12
            placeholderText: "输入命令或视图名（回车执行，Esc 关闭）…"
            onTextChanged: cmdList.currentIndex = 0
            onAccepted: dlg.runCommand(dlg.filteredCommands[cmdList.currentIndex])
            Keys.onDownPressed: if (cmdList.currentIndex < dlg.filteredCommands.length - 1) cmdList.currentIndex += 1
            Keys.onUpPressed: if (cmdList.currentIndex > 0) cmdList.currentIndex -= 1
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 1
            color: theme.border
        }

        ListView {
            id: cmdList
            Layout.fillWidth: true
            implicitHeight: Math.min(320, Math.max(88, dlg.filteredCommands.length * 52))
            clip: true
            model: dlg.filteredCommands
            delegate: Rectangle {
                required property int index
                required property var modelData
                width: ListView.view.width
                height: 52
                color: index === cmdList.currentIndex ? theme.colors.selection
                                                      : (cMa.containsMouse ? theme.surfaceAlt : "transparent")
                ColumnLayout {
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.leftMargin: 16
                    anchors.rightMargin: 16
                    spacing: 2
                    Label {
                        text: modelData.title
                        font.weight: Font.DemiBold
                        color: theme.foreground
                    }
                    Label {
                        text: modelData.desc
                        font.pixelSize: Math.max(10, theme.fontSize - 2)
                        color: theme.muted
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
