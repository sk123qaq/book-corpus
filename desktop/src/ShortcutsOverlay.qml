import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

Dialog {
    id: dlg
    objectName: "shortcutsOverlay"
    anchors.centerIn: Overlay.overlay
    width: 460
    padding: 20
    modal: true
    title: "键盘快捷键"
    background: Rectangle {
        color: theme.surface
        border.color: theme.border
        border.width: 1
        radius: Math.min(12, Math.max(theme.radius, 6))
    }

    ColumnLayout {
        anchors.left: parent.left
        anchors.right: parent.right
        spacing: 8

        Repeater {
            model: [
                { key: "Ctrl+K", desc: "打开命令面板" },
                { key: "Ctrl+1", desc: "今日概览" },
                { key: "Ctrl+2", desc: "找一段（检索与问答）" },
                { key: "Ctrl+3", desc: "翻开书（伴读与蓝图）" },
                { key: "Ctrl+4", desc: "往期日课" },
                { key: "Ctrl+5", desc: "统一操作台" },
                { key: "Ctrl+O", desc: "导入电子书到收件箱" },
                { key: "Ctrl+,", desc: "设置与系统体检" },
                { key: "Ctrl+B", desc: "展开 / 收起左侧栏" },
                { key: "F1 / Ctrl+?", desc: "显示本快捷键面板" },
                { key: "Ctrl+Q", desc: "安全退出并清理后端进程" }
            ]
            delegate: RowLayout {
                required property var modelData
                Layout.fillWidth: true
                spacing: 12
                Rectangle {
                    Layout.preferredWidth: 108
                    Layout.preferredHeight: 26
                    radius: Math.min(5, Math.max(theme.radius, 3))
                    color: theme.surfaceAlt
                    border.color: theme.border
                    border.width: 1
                    Label {
                        anchors.centerIn: parent
                        text: modelData.key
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

        RowLayout {
            Layout.fillWidth: true
            Layout.topMargin: 8
            Item { Layout.fillWidth: true }
            Button {
                text: "知道了"
                Material.roundedScale: theme.radius
                onClicked: dlg.close()
            }
        }
    }
}
