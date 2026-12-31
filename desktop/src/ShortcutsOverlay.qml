import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

GlassDialog {
    id: dlg
    objectName: "shortcutsOverlay"
    width: 472
    dialogTitle: "键盘快捷键"

    bodyContent: ColumnLayout {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: 22
        anchors.rightMargin: 22
        anchors.topMargin: 4
        anchors.bottomMargin: 18
        spacing: 9

        Repeater {
            model: [
                { key: "Ctrl+K", desc: "打开命令面板" },
                { key: "Ctrl+1", desc: "今日概览" },
                { key: "Ctrl+2", desc: "找一段（检索与问答）" },
                { key: "Ctrl+3", desc: "翻开书（书架与伴读）" },
                { key: "Ctrl+4", desc: "往期日课" },
                { key: "Ctrl+5", desc: "操作台" },
                { key: "Ctrl+6", desc: "手机同步" },
                { key: "Ctrl+O", desc: "导入电子书到收件箱" },
                { key: "Ctrl+,", desc: "设置与运行环境检查" },
                { key: "Ctrl+B", desc: "展开 / 收起左侧栏" },
                { key: "[", desc: "展开 / 收起左侧书脊" },
                { key: "]", desc: "展开 / 收起右侧伴读" },
                { key: "F", desc: "专注阅读模式" },
                { key: "Ctrl+=/−/0", desc: "调整或重置正文字号" },
                { key: "F1 / Ctrl+?", desc: "显示快捷键面板" },
                { key: "Ctrl+Q", desc: "安全退出应用" }
            ]
            delegate: RowLayout {
                required property var modelData
                Layout.fillWidth: true
                spacing: 12
                Rectangle {
                    Layout.preferredWidth: 108
                    Layout.preferredHeight: 26
                    radius: 8
                    color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.055 : 0.12)
                    border.color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.09 : 0.16)
                    border.width: 1
                    Label {
                        anchors.centerIn: parent
                        text: modelData.key
                        font.family: "monospace"
                        font.pixelSize: Math.max(10, theme.fontSize - 2)
                        font.weight: Font.DemiBold
                        color: theme.foreground
                    }
                }
                Label {
                    text: modelData.desc
                    color: theme.muted
                    Layout.fillWidth: true
                }
            }
        }
        Item { Layout.preferredHeight: 2 }
    }

    footerContent: [
        Item { Layout.fillWidth: true },
        PillButton { text: "知道了"; variant: "primary"; onClicked: dlg.close() }
    ]
}
