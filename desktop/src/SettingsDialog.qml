import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

GlassDialog {
    id: dlg
    objectName: "settingsDialog"
    width: 680
    height: 560
    dialogTitle: "设置与运行环境检查"

    property string currentTab: "workspace"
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

    bodyContent: ColumnLayout {
        anchors.fill: parent
        anchors.leftMargin: 22
        anchors.rightMargin: 22
        anchors.bottomMargin: 12
        spacing: 14

        RowLayout {
            Layout.fillWidth: true
            SegmentedBar {
                currentKey: dlg.currentTab
                itemHeight: 30
                items: [
                    { key: "workspace", label: "工作区" },
                    { key: "ai", label: "AI 端点" },
                    { key: "doctor", label: "运行环境检查" }
                ]
                onSelected: function(key) { dlg.currentTab = key }
            }
            Item { Layout.fillWidth: true }
        }

        StackLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            currentIndex: dlg.currentTab === "workspace" ? 0 : (dlg.currentTab === "ai" ? 1 : 2)

            // Tab 0: Workspace
            Item {
                ColumnLayout {
                    anchors.fill: parent
                    spacing: 12

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8
                        GlassInput {
                            id: wsField
                            Layout.fillWidth: true
                            label: "当前工作区目录"
                            placeholderText: "选择书库文件夹"
                        }
                        PillButton {
                            Layout.alignment: Qt.AlignBottom
                            Layout.bottomMargin: 2
                            text: "浏览…"
                            variant: "soft"
                            onClicked: backend.pickWorkspaceDirectory("settings-ws")
                        }
                        PillButton {
                            Layout.alignment: Qt.AlignBottom
                            Layout.bottomMargin: 2
                            text: "切换"
                            variant: "primary"
                            onClicked: {
                                backend.activateWorkspace(wsField.text.trim())
                                dlg.close()
                            }
                        }
                    }

                    Label {
                        text: "最近打开"
                        color: theme.muted
                        font.pixelSize: Math.max(10, theme.fontSize - 2)
                        font.weight: Font.Medium
                        visible: backend.recentWorkspaces.length > 0
                        Layout.topMargin: 4
                    }

                    ListView {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        spacing: 4
                        model: backend.recentWorkspaces
                        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
                        delegate: Rectangle {
                            required property string modelData
                            width: ListView.view.width
                            height: 38
                            radius: 10
                            color: rMa.containsMouse
                                   ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.11 : 0.20)
                                   : Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.035 : 0.07)
                            Label {
                                anchors.fill: parent
                                anchors.leftMargin: 12
                                anchors.rightMargin: 12
                                verticalAlignment: Text.AlignVCenter
                                text: modelData
                                elide: Text.ElideMiddle
                                color: modelData === backend.currentWorkspace
                                       ? (theme.light ? Qt.darker(theme.accent, 1.3) : theme.accent)
                                       : theme.foreground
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
                        text: "主题：" + theme.source + (theme.light ? " · 浅色" : " · 深色") + " · 字号 " + theme.fontSize + "px"
                        color: theme.muted
                        font.pixelSize: Math.max(10, theme.fontSize - 3)
                    }
                }
            }

            // Tab 1: AI Model (keep API Key, AI 端点, OpenAI / Anthropic as requested)
            Item {
                Flickable {
                    anchors.fill: parent
                    contentWidth: width
                    contentHeight: aiCol.implicitHeight + 12
                    clip: true
                    ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                    ColumnLayout {
                        id: aiCol
                        width: parent.width
                        spacing: 12

                        Label {
                            text: backend.secretStoreAvailable
                                  ? "API Key 保存在系统钥匙串中，不写入书库文件。"
                                  : "当前环境请通过环境变量传入 API Key。"
                            wrapMode: Text.Wrap
                            color: theme.muted
                            font.pixelSize: Math.max(10, theme.fontSize - 2)
                            Layout.fillWidth: true
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 12
                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 5
                                Label { text: "协议"; font.pixelSize: Math.max(10, theme.fontSize - 2); font.weight: Font.Medium; color: theme.muted; Layout.leftMargin: 2 }
                                GlassComboBox {
                                    id: apiCombo
                                    Layout.fillWidth: true
                                    pill: false
                                    model: ["OpenAI 兼容", "Anthropic 原生"]
                                }
                            }
                            GlassInput {
                                id: providerField
                                Layout.fillWidth: true
                                label: "Provider"
                                placeholderText: "例如 opencode-go / anthropic / custom"
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 12
                            GlassInput {
                                id: modelField
                                Layout.fillWidth: true
                                label: "模型 ID"
                                placeholderText: "例如 deepseek-v4.1-flash / claude-sonnet-4"
                            }
                            GlassInput {
                                id: thinkingField
                                Layout.preferredWidth: 168
                                label: "默认思考等级"
                                mono: true
                                placeholderText: "none / low / high"
                            }
                        }

                        GlassInput {
                            id: baseUrlField
                            Layout.fillWidth: true
                            label: "Base URL"
                            mono: true
                            placeholderText: "https://.../v1"
                        }

                        GlassInput {
                            id: apiKeyField
                            Layout.fillWidth: true
                            label: "API Key"
                            mono: true
                            echoMode: TextInput.Password
                            placeholderText: backend.hasApiKey ? "已保存（留空保持不变）" : "sk-..."
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8
                            Layout.topMargin: 4
                            Label {
                                Layout.fillWidth: true
                                text: dlg.probeStatus
                                color: dlg.probeOk ? theme.success : theme.danger
                                wrapMode: Text.Wrap
                                font.pixelSize: Math.max(11, theme.fontSize - 2)
                            }
                            PillButton {
                                text: "测试连通"
                                variant: "soft"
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
                            PillButton {
                                text: "保存"
                                variant: "primary"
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
                    spacing: 10

                    RowLayout {
                        Layout.fillWidth: true
                        Label {
                            text: "版本 " + backend.appVersion
                            color: theme.muted
                            Layout.fillWidth: true
                        }
                        PillButton {
                            text: "重新检查"
                            variant: "soft"
                            compact: true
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
                        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
                        delegate: Rectangle {
                            required property var modelData
                            width: ListView.view.width
                            implicitHeight: docRow.implicitHeight + 16
                            radius: 12
                            color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.04 : 0.08)

                            RowLayout {
                                id: docRow
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.margins: 11
                                spacing: 10
                                Rectangle {
                                    Layout.preferredWidth: 8
                                    Layout.preferredHeight: 8
                                    radius: 4
                                    color: (modelData.level === "ok" || modelData.status === "ok")
                                           ? (theme.light ? "#2f7d6b" : theme.success)
                                           : ((modelData.level === "fail" || modelData.status === "fail") ? theme.danger : theme.warning)
                                }
                                Label {
                                    text: modelData.label || modelData.key || ""
                                    font.weight: Font.DemiBold
                                    color: theme.foreground
                                    Layout.preferredWidth: 132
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
    }

    footerContent: [
        Item { Layout.fillWidth: true },
        PillButton { text: "关闭"; variant: "soft"; onClicked: dlg.close() }
    ]
}
