import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

Dialog {
    id: dlg
    objectName: "settingsDialog"
    anchors.centerIn: Overlay.overlay
    width: 680
    height: 540
    padding: 20
    modal: true
    title: "设置与系统体检"
    background: Rectangle {
        color: theme.surface
        border.color: theme.border
        border.width: 1
        radius: Math.min(12, Math.max(theme.radius, 6))
    }

    property string probeStatus: ""
    property bool probeOk: false

    function syncModelFields() {
        const vals = (backend.modelSettings && backend.modelSettings.values) ? backend.modelSettings.values : ({})
        apiCombo.currentIndex = vals.api === "anthropic-messages" ? 1 : 0
        providerField.text = vals.provider || ""
        modelField.text = vals.model || ""
        baseUrlField.text = vals.base_url || ""
        thinkingField.text = vals.thinking || "high"
        apiKeyField.text = ""
        wsField.text = backend.currentWorkspace
    }

    onOpened: {
        probeStatus = ""
        syncModelFields()
        backend.refreshModelSettings()
        backend.refreshDoctor()
    }

    Connections {
        target: backend
        function onModelChanged() { if (dlg.opened) dlg.syncModelFields() }
        function onDirectoryPicked(purpose, path) {
            if (purpose === "settings-ws") wsField.text = path
        }
        function onModelProbeFinished(ok, summary) {
            dlg.probeOk = ok
            dlg.probeStatus = summary
        }
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 12

        TabBar {
            id: tabBar
            Layout.fillWidth: true
            TabButton { text: "工作区" }
            TabButton { text: "AI 模型" }
            TabButton { text: "系统体检" }
        }

        StackLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            currentIndex: tabBar.currentIndex

            // Tab 0: Workspace
            Item {
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 12
                    spacing: 12

                    Label {
                        text: "当前工作区目录"
                        font.weight: Font.DemiBold
                        color: theme.foreground
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8
                        TextField {
                            id: wsField
                            Layout.fillWidth: true
                            placeholderText: "包含 books.toml 的书库根目录"
                        }
                        Button {
                            text: "浏览…"
                            Material.roundedScale: theme.radius
                            onClicked: backend.pickWorkspaceDirectory("settings-ws")
                        }
                        Button {
                            id: switchWsBtn
                            text: "切换"
                            implicitHeight: 36
                            leftPadding: 16
                            rightPadding: 16
                            background: Rectangle {
                                radius: Math.min(8, Math.max(theme.radius, 4))
                                color: switchWsBtn.pressed ? Qt.darker(theme.accent, 1.15) : theme.accent
                            }
                            contentItem: Label {
                                text: switchWsBtn.text
                                color: theme.accentForeground
                                font.weight: Font.DemiBold
                                horizontalAlignment: Text.AlignHCenter
                                verticalAlignment: Text.AlignVCenter
                            }
                            onClicked: {
                                backend.activateWorkspace(wsField.text.trim())
                                dlg.close()
                            }
                        }
                    }

                    Label {
                        text: "最近打开"
                        color: theme.muted
                        font.pixelSize: Math.max(11, theme.fontSize - 2)
                        visible: backend.recentWorkspaces.length > 0
                    }

                    ListView {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        model: backend.recentWorkspaces
                        delegate: Rectangle {
                            required property string modelData
                            width: ListView.view.width
                            height: 36
                            radius: Math.min(6, Math.max(theme.radius, 3))
                            color: rMa.containsMouse ? theme.surfaceAlt : "transparent"
                            Label {
                                anchors.fill: parent
                                anchors.leftMargin: 10
                                anchors.rightMargin: 10
                                verticalAlignment: Text.AlignVCenter
                                text: modelData
                                elide: Text.ElideMiddle
                                color: modelData === backend.currentWorkspace ? theme.accent : theme.foreground
                            }
                            MouseArea {
                                id: rMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: wsField.text = modelData
                            }
                        }
                    }

                    Label {
                        text: "主题来源：" + theme.source + (theme.light ? " · 浅色" : " · 深色") + " · 圆角 " + theme.radius + "px · 字号 " + theme.fontSize + "px"
                        color: theme.muted
                        font.pixelSize: Math.max(10, theme.fontSize - 2)
                    }
                }
            }

            // Tab 1: AI Model
            Item {
                Flickable {
                    anchors.fill: parent
                    anchors.margins: 12
                    contentWidth: width
                    contentHeight: aiCol.implicitHeight + 16
                    clip: true

                    ColumnLayout {
                        id: aiCol
                        width: parent.width
                        spacing: 10

                        Label {
                            text: backend.secretStoreAvailable
                                  ? "API Key 保存在系统密钥环（libsecret / Secret Service），绝不写入 books.toml。"
                                  : "当前构建未链接 libsecret，请通过环境变量传入 API Key。"
                            wrapMode: Text.Wrap
                            color: theme.muted
                            font.pixelSize: Math.max(11, theme.fontSize - 2)
                            Layout.fillWidth: true
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 10
                            Label { text: "协议"; Layout.preferredWidth: 80; color: theme.foreground }
                            ComboBox {
                                id: apiCombo
                                Layout.fillWidth: true
                                model: ["OpenAI 兼容 (openai-completions)", "Anthropic 原生 (anthropic-messages)"]
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 10
                            Label { text: "Provider"; Layout.preferredWidth: 80; color: theme.foreground }
                            TextField { id: providerField; Layout.fillWidth: true; placeholderText: "例如 opencode-go / anthropic / custom" }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 10
                            Label { text: "模型 ID"; Layout.preferredWidth: 80; color: theme.foreground }
                            TextField { id: modelField; Layout.fillWidth: true; placeholderText: "例如 deepseek-v4.1-flash / claude-sonnet-4" }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 10
                            Label { text: "Base URL"; Layout.preferredWidth: 80; color: theme.foreground }
                            TextField { id: baseUrlField; Layout.fillWidth: true; placeholderText: "https://.../v1" }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 10
                            Label { text: "思考等级"; Layout.preferredWidth: 80; color: theme.foreground }
                            TextField { id: thinkingField; Layout.fillWidth: true; placeholderText: "off / low / medium / high" }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 10
                            Label { text: "API Key"; Layout.preferredWidth: 80; color: theme.foreground }
                            TextField {
                                id: apiKeyField
                                Layout.fillWidth: true
                                echoMode: TextInput.Password
                                placeholderText: backend.hasApiKey ? "已存入密钥环（留空保持不变）" : "sk-..."
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8
                            Label {
                                Layout.fillWidth: true
                                text: dlg.probeStatus
                                color: dlg.probeOk ? theme.success : theme.danger
                                wrapMode: Text.Wrap
                                font.pixelSize: Math.max(11, theme.fontSize - 2)
                            }
                            Button {
                                text: "测试连通"
                                Material.roundedScale: theme.radius
                                onClicked: {
                                    dlg.probeStatus = "正在测试…"
                                    backend.probeModel({
                                        api: apiCombo.currentIndex === 1 ? "anthropic-messages" : "openai-completions",
                                        provider: providerField.text.trim(),
                                        model: modelField.text.trim(),
                                        base_url: baseUrlField.text.trim(),
                                        thinking: thinkingField.text.trim()
                                    }, apiKeyField.text)
                                }
                            }
                            Button {
                                id: saveModelBtn
                                text: "保存"
                                implicitHeight: 36
                                leftPadding: 16
                                rightPadding: 16
                                background: Rectangle {
                                    radius: Math.min(8, Math.max(theme.radius, 4))
                                    color: saveModelBtn.pressed ? Qt.darker(theme.accent, 1.15) : theme.accent
                                }
                                contentItem: Label {
                                    text: saveModelBtn.text
                                    color: theme.accentForeground
                                    font.weight: Font.DemiBold
                                    horizontalAlignment: Text.AlignHCenter
                                    verticalAlignment: Text.AlignVCenter
                                }
                                onClicked: {
                                    backend.saveModelSettings({
                                        api: apiCombo.currentIndex === 1 ? "anthropic-messages" : "openai-completions",
                                        provider: providerField.text.trim(),
                                        model: modelField.text.trim(),
                                        base_url: baseUrlField.text.trim(),
                                        thinking: thinkingField.text.trim()
                                    }, apiKeyField.text)
                                }
                            }
                        }
                    }
                }
            }

            // Tab 2: Doctor
            Item {
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 12
                    spacing: 10

                    RowLayout {
                        Layout.fillWidth: true
                        Label {
                            text: "版本 " + backend.appVersion + " · Python 后端与外部工具状态"
                            color: theme.muted
                            Layout.fillWidth: true
                        }
                        Button {
                            text: "重新体检"
                            flat: true
                            Material.roundedScale: theme.radius
                            onClicked: backend.refreshDoctor()
                        }
                    }

                    ListView {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        spacing: 6
                        model: (backend.doctor && backend.doctor.workspace ? backend.doctor.workspace : [])
                               .concat(backend.doctor && backend.doctor.preflight ? backend.doctor.preflight : [])
                        delegate: Rectangle {
                            required property var modelData
                            width: ListView.view.width
                            height: docRow.implicitHeight + 16
                            radius: Math.min(6, Math.max(theme.radius, 3))
                            color: theme.surfaceAlt

                            RowLayout {
                                id: docRow
                                anchors.fill: parent
                                anchors.margins: 10
                                spacing: 10
                                Rectangle {
                                    Layout.preferredWidth: 8
                                    Layout.preferredHeight: 8
                                    radius: 4
                                    color: (modelData.level === "ok" || modelData.status === "ok")
                                           ? theme.success
                                           : ((modelData.level === "fail" || modelData.status === "fail") ? theme.danger : theme.warning)
                                }
                                Label {
                                    text: modelData.label || modelData.key || ""
                                    font.weight: Font.DemiBold
                                    color: theme.foreground
                                    Layout.preferredWidth: 130
                                    elide: Text.ElideRight
                                }
                                Label {
                                    text: modelData.detail || modelData.message || ""
                                    color: theme.muted
                                    wrapMode: Text.Wrap
                                    Layout.fillWidth: true
                                }
                            }
                        }
                    }
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Item { Layout.fillWidth: true }
            Button {
                text: "关闭"
                Material.roundedScale: theme.radius
                onClicked: dlg.close()
            }
        }
    }
}
