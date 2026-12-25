import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

GlassDialog {
    id: dlg
    objectName: "wizardDialog"
    width: 560
    dialogTitle: "欢迎使用 Book Corpus"
    showCloseButton: !backend.needsWizard
    closePolicy: backend.needsWizard ? Popup.NoAutoClose : (Popup.CloseOnEscape | Popup.CloseOnPressOutside)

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

    bodyContent: ColumnLayout {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: 22
        anchors.rightMargin: 22
        anchors.topMargin: 4
        anchors.bottomMargin: 18
        spacing: 16

        Label {
            text: "选择一个本地文件夹作为你的个人书库。所有书籍文件、索引与日课都保存在该文件夹中，不上传第三方云盘。"
            wrapMode: Text.Wrap
            color: theme.muted
            font.pixelSize: Math.max(11, theme.fontSize - 1)
            Layout.fillWidth: true
        }

        SegmentedBar {
            currentKey: dlg.createMode ? "create" : "open"
            items: [
                { key: "create", label: "新建书库" },
                { key: "open", label: "打开已有书库" }
            ]
            onSelected: function(key) {
                dlg.createMode = (key === "create")
                if (dlg.createMode && !pathField.text)
                    pathField.text = backend.defaultNewWorkspace
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 8
            GlassInput {
                id: pathField
                Layout.fillWidth: true
                label: "书库文件夹"
                placeholderText: dlg.createMode ? "例如 ~/Documents/我的书库" : "选择书库文件夹"
            }
            PillButton {
                Layout.alignment: Qt.AlignBottom
                Layout.bottomMargin: 2
                text: "浏览…"
                variant: "soft"
                onClicked: backend.pickWorkspaceDirectory(dlg.createMode ? "wizard-create" : "wizard-open")
            }
        }

        GlassCheckBox {
            visible: dlg.createMode
            checked: dlg.installSample
            text: "同时装入示例书《阿Q正传》，立即体验检索与伴读"
            onToggled: function(c) { dlg.installSample = c }
        }

        Item { Layout.preferredHeight: 4 }
    }

    footerContent: [
        Item { Layout.fillWidth: true },
        PillButton {
            visible: !backend.needsWizard
            text: "取消"
            variant: "ghost"
            onClicked: dlg.close()
        },
        PillButton {
            text: dlg.createMode ? "创建并进入" : "打开书库"
            variant: "primary"
            enabled: pathField.text.trim().length > 0 && !backend.busy
            onClicked: {
                if (dlg.createMode)
                    backend.initWorkspace(pathField.text.trim(), dlg.installSample)
                else
                    backend.activateWorkspace(pathField.text.trim())
                dlg.close()
            }
        }
    ]
}
