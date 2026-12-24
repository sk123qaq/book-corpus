import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

Dialog {
    id: dlg
    objectName: "wizardDialog"
    anchors.centerIn: Overlay.overlay
    width: 560
    padding: 20
    modal: true
    closePolicy: backend.needsWizard ? Popup.NoAutoClose : (Popup.CloseOnEscape | Popup.CloseOnPressOutside)
    title: "欢迎使用 Book Corpus"
    background: Rectangle {
        color: theme.surface
        border.color: theme.border
        border.width: 1
        radius: Math.min(12, Math.max(theme.radius, 6))
    }

    property bool createMode: true
    property bool installSample: true

    Connections {
        target: backend
        function onDirectoryPicked(purpose, path) {
            if (purpose === "wizard-create") {
                dlg.createMode = true
                pathField.text = path
            } else if (purpose === "wizard-open") {
                dlg.createMode = false
                pathField.text = path
            }
        }
    }

    onOpened: {
        if (!pathField.text)
            pathField.text = backend.currentWorkspace || backend.defaultNewWorkspace
        pathField.forceActiveFocus()
    }

    ColumnLayout {
        anchors.left: parent.left
        anchors.right: parent.right
        spacing: 16

        Label {
            text: "选择一个本地目录作为你的个人书库。所有书籍源文件、索引与日课都保存在该目录中，绝不上传第三方云盘。"
            wrapMode: Text.Wrap
            color: theme.muted
            font.pixelSize: theme.fontSize - 1
            Layout.fillWidth: true
        }

        RowLayout {
            spacing: 10
            Button {
                text: "新建书库"
                checkable: true
                checked: dlg.createMode
                Material.roundedScale: theme.radius
                onClicked: {
                    dlg.createMode = true
                    if (!pathField.text) pathField.text = backend.defaultNewWorkspace
                }
            }
            Button {
                text: "打开已有书库"
                checkable: true
                checked: !dlg.createMode
                Material.roundedScale: theme.radius
                onClicked: dlg.createMode = false
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 8
            TextField {
                id: pathField
                Layout.fillWidth: true
                placeholderText: dlg.createMode ? "新书库目录（例如 ~/Documents/我的书库）" : "含 books.toml 的书库目录"
            }
            Button {
                text: "浏览…"
                Material.roundedScale: theme.radius
                onClicked: backend.pickWorkspaceDirectory(dlg.createMode ? "wizard-create" : "wizard-open")
            }
        }

        CheckBox {
            visible: dlg.createMode
            checked: dlg.installSample
            text: "顺便装入内置样书《阿Q正传》，立即体验检索与伴读"
            onToggled: dlg.installSample = checked
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 8
            Item { Layout.fillWidth: true }
            Button {
                text: "取消"
                visible: !backend.needsWizard
                flat: true
                Material.roundedScale: theme.radius
                onClicked: dlg.close()
            }
            Button {
                id: wizardConfirmBtn
                text: dlg.createMode ? "创建并进入" : "打开书库"
                implicitHeight: 36
                leftPadding: 18
                rightPadding: 18
                enabled: pathField.text.trim().length > 0 && !backend.busy
                background: Rectangle {
                    radius: Math.min(8, Math.max(theme.radius, 4))
                    color: !wizardConfirmBtn.enabled ? theme.surfaceAlt : theme.accent
                }
                contentItem: Label {
                    text: wizardConfirmBtn.text
                    color: wizardConfirmBtn.enabled ? theme.accentForeground : theme.muted
                    font.weight: Font.DemiBold
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                }
                onClicked: {
                    if (dlg.createMode)
                        backend.initWorkspace(pathField.text.trim(), dlg.installSample)
                    else
                        backend.activateWorkspace(pathField.text.trim())
                    dlg.close()
                }
            }
        }
    }
}
