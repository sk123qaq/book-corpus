import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

Item {
    id: root

    Component.onCompleted: if (backend.gatewayReady && backend.hasValidWorkspace) searchModel.activate()

    Connections {
        target: backend
        function onStateChanged() {
            if (backend.activeTab === "search" && backend.gatewayReady)
                searchModel.activate()
        }
    }

    RowLayout {
        anchors.fill: parent
        spacing: 0

        // Left: Native sessions sidebar
        Rectangle {
            Layout.preferredWidth: 290
            Layout.fillHeight: true
            color: theme.surface

            Rectangle { anchors.right: parent.right; anchors.top: parent.top; anchors.bottom: parent.bottom; width: 1; color: theme.border }

            ColumnLayout {
                anchors.fill: parent
                spacing: 0

                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.margins: 12
                    spacing: 8

                    RowLayout {
                        Layout.fillWidth: true
                        Label {
                            text: "研究会话"
                            font.weight: Font.DemiBold
                            color: theme.foreground
                            Layout.fillWidth: true
                        }
                        Button {
                            id: newSessBtn
                            text: "+ 新提问"
                            implicitHeight: 30
                            leftPadding: 10
                            rightPadding: 10
                            background: Rectangle {
                                radius: Math.min(6, Math.max(theme.radius, 3))
                                color: theme.accent
                            }
                            contentItem: Label {
                                text: newSessBtn.text
                                color: theme.accentForeground
                                font.pixelSize: Math.max(10, theme.fontSize - 2)
                                font.weight: Font.DemiBold
                                horizontalAlignment: Text.AlignHCenter
                                verticalAlignment: Text.AlignVCenter
                            }
                            onClicked: {
                                searchModel.newSession()
                                askField.forceActiveFocus()
                            }
                        }
                    }

                    TextField {
                        Layout.fillWidth: true
                        placeholderText: "筛选历史会话…"
                        text: searchModel.sessionQuery
                        onTextChanged: searchModel.sessionQuery = text
                    }
                }

                Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: theme.border }

                ListView {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true
                    model: searchModel.filteredSessions
                    ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                    delegate: Rectangle {
                        required property var modelData
                        readonly property bool sel: modelData.id === searchModel.currentSessionId
                        width: ListView.view.width
                        height: sCol.implicitHeight + 20
                        color: sel ? theme.colors.selection : (sMa.containsMouse ? theme.surfaceAlt : "transparent")

                        Rectangle {
                            visible: sel
                            anchors.left: parent.left
                            anchors.top: parent.top
                            anchors.bottom: parent.bottom
                            width: 3
                            color: theme.accent
                        }

                        RowLayout {
                            id: sCol
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.leftMargin: 12
                            anchors.rightMargin: 6
                            spacing: 4

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 3
                                Label {
                                    text: modelData.last_question || modelData.question || "未命名会话"
                                    font.weight: sel ? Font.DemiBold : Font.Normal
                                    color: theme.foreground
                                    elide: Text.ElideRight
                                    Layout.fillWidth: true
                                }
                                Label {
                                    text: (modelData.turns || 1) + " 轮 · " + (modelData.answer_state || "")
                                    font.pixelSize: Math.max(9, theme.fontSize - 3)
                                    color: theme.muted
                                }
                            }

                            ToolButton {
                                text: "×"
                                visible: sMa.containsMouse || sel
                                implicitWidth: 26
                                implicitHeight: 26
                                padding: 0
                                ToolTip.visible: hovered
                                ToolTip.text: "删除会话"
                                onClicked: searchModel.deleteSession(modelData.id || "")
                            }
                        }

                        Rectangle { anchors.bottom: parent.bottom; anchors.left: parent.left; anchors.right: parent.right; height: 1; color: theme.border }

                        MouseArea {
                            id: sMa
                            anchors.fill: parent
                            hoverEnabled: true
                            acceptedButtons: Qt.LeftButton
                            cursorShape: Qt.PointingHandCursor
                            z: -1
                            onClicked: searchModel.loadSession(modelData.id || "")
                        }
                    }
                }

                Label {
                    Layout.alignment: Qt.AlignHCenter
                    Layout.topMargin: 24
                    Layout.bottomMargin: 24
                    visible: searchModel.filteredSessions.length === 0
                    text: "暂无会话记录"
                    color: theme.muted
                }
            }
        }

        // Right: Native Ask box + Streaming answer + Book cards + Citations
        ColumnLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 0

            // Top bar for thinking level & fallback toggle
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 42
                color: theme.surface
                Rectangle { anchors.bottom: parent.bottom; anchors.left: parent.left; anchors.right: parent.right; height: 1; color: theme.border }

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 16
                    anchors.rightMargin: 12
                    spacing: 10

                    Label {
                        text: searchModel.currentSessionId.length > 0
                              ? ("会话 " + searchModel.currentSessionId.slice(0, 8) + " · " + searchModel.turns.length + " 轮")
                              : "新研究对话"
                        color: theme.muted
                    }

                    Item { Layout.fillWidth: true }

                    Label { text: "思考深度"; color: theme.muted; font.pixelSize: Math.max(10, theme.fontSize - 2) }
                    ComboBox {
                        id: thinkCombo
                        implicitWidth: 96
                        model: ["off", "low", "medium", "high"]
                        currentIndex: Math.max(0, model.indexOf(searchModel.thinkingLevel))
                        onActivated: searchModel.thinkingLevel = currentText
                    }

                    ToolButton {
                        text: "导出"
                        visible: searchModel.currentSessionId.length > 0
                        onClicked: searchModel.exportCurrentSession()
                    }

                    ToolButton {
                        text: searchModel.webFallback ? "返回原生视图" : "经典网页轨迹"
                        font.pixelSize: Math.max(11, theme.fontSize - 2)
                        onClicked: searchModel.webFallback = !searchModel.webFallback
                    }
                }
            }

            StackLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                currentIndex: searchModel.webFallback ? 1 : 0

                // 0: Native Q&A Stage
                Item {
                    ColumnLayout {
                        anchors.fill: parent
                        spacing: 0

                        // Turn switcher strip (multi-turn sessions)
                        Rectangle {
                            visible: searchModel.turns.length > 1
                            Layout.fillWidth: true
                            Layout.preferredHeight: 34
                            color: theme.surfaceAlt
                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 16
                                spacing: 6
                                Repeater {
                                    model: searchModel.turns
                                    delegate: Rectangle {
                                        required property int index
                                        required property var modelData
                                        readonly property bool active: index === searchModel.selectedTurnIndex
                                        Layout.preferredHeight: 24
                                        Layout.preferredWidth: tnLbl.implicitWidth + 16
                                        radius: 12
                                        color: active ? theme.accent : theme.surface
                                        border.color: theme.border
                                        border.width: 1
                                        Label {
                                            id: tnLbl
                                            anchors.centerIn: parent
                                            text: "第 " + (modelData.n || (index + 1)) + " 轮"
                                            font.pixelSize: Math.max(10, theme.fontSize - 3)
                                            color: active ? theme.accentForeground : theme.foreground
                                        }
                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: searchModel.selectedTurnIndex = index
                                        }
                                    }
                                }
                                Item { Layout.fillWidth: true }
                            }
                        }

                        // Scrollable answer & citations pane
                        Flickable {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            contentWidth: width
                            contentHeight: ansCol.implicitHeight + 48
                            clip: true
                            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                            ColumnLayout {
                                id: ansCol
                                width: Math.min(parent.width - 48, 860)
                                anchors.horizontalCenter: parent.horizontalCenter
                                anchors.top: parent.top
                                anchors.topMargin: 24
                                spacing: 18

                                // Empty welcome state
                                ColumnLayout {
                                    visible: searchModel.turns.length === 0 && !searchModel.running
                                    Layout.fillWidth: true
                                    Layout.topMargin: 80
                                    spacing: 10
                                    Label {
                                        text: "问一句，找到原文"
                                        font.pixelSize: theme.fontSize + 14
                                        font.bold: true
                                        color: theme.foreground
                                        Layout.alignment: Qt.AlignHCenter
                                    }
                                    Label {
                                        text: "系统会切词检索、聚合成书卡，再通过 SSE 流式生成带逐字引证的回答。"
                                        color: theme.muted
                                        Layout.alignment: Qt.AlignHCenter
                                    }
                                }

                                // Question bubble
                                Rectangle {
                                    visible: (searchModel.activeTurn.question || "").length > 0
                                    Layout.fillWidth: true
                                    implicitHeight: qLbl.implicitHeight + 24
                                    radius: Math.min(10, Math.max(theme.radius, 5))
                                    color: theme.surfaceAlt
                                    border.color: theme.border
                                    border.width: 1
                                    Label {
                                        id: qLbl
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.verticalCenter: parent.verticalCenter
                                        anchors.margins: 14
                                        text: searchModel.activeTurn.question || ""
                                        font.pixelSize: theme.fontSize + 3
                                        font.bold: true
                                        color: theme.foreground
                                        wrapMode: Text.Wrap
                                    }
                                }

                                // Book cards
                                ColumnLayout {
                                    visible: searchModel.activeCards.length > 0
                                    Layout.fillWidth: true
                                    spacing: 8
                                    Label { text: "候选书卡"; font.weight: Font.DemiBold; color: theme.muted }
                                    Flow {
                                        Layout.fillWidth: true
                                        spacing: 8
                                        Repeater {
                                            model: searchModel.activeCards
                                            delegate: Rectangle {
                                                required property var modelData
                                                width: Math.min(260, bcLbl.implicitWidth + 28)
                                                height: bcLbl.implicitHeight + 16
                                                radius: Math.min(8, Math.max(theme.radius, 4))
                                                color: bcMa.containsMouse ? theme.surfaceAlt : theme.surface
                                                border.color: theme.border
                                                border.width: 1
                                                Label {
                                                    id: bcLbl
                                                    anchors.centerIn: parent
                                                    text: "《" + (modelData.title || modelData.book || modelData.uid || "") + "》"
                                                    color: theme.foreground
                                                    elide: Text.ElideRight
                                                    width: Math.min(implicitWidth, 232)
                                                }
                                                MouseArea {
                                                    id: bcMa
                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: searchModel.openBookCard(modelData)
                                                }
                                            }
                                        }
                                    }
                                }

                                // Streaming status bar
                                RowLayout {
                                    visible: searchModel.running || searchModel.streaming || searchModel.streamStatus.length > 0
                                    Layout.fillWidth: true
                                    spacing: 8
                                    BusyIndicator {
                                        visible: searchModel.running || searchModel.streaming
                                        running: visible
                                        Layout.preferredWidth: 18
                                        Layout.preferredHeight: 18
                                        Material.accent: theme.accent
                                    }
                                    Label {
                                        text: searchModel.streamStatus
                                        color: theme.accent
                                        Layout.fillWidth: true
                                    }
                                    Button {
                                        visible: searchModel.streaming
                                        text: "暂停"
                                        flat: true
                                        onClicked: searchModel.pauseAnswer()
                                    }
                                    Button {
                                        visible: !searchModel.streaming && Boolean(searchModel.activeTurn.question)
                                        text: "重新回答"
                                        flat: true
                                        onClicked: searchModel.answerActiveTurn(true, false)
                                    }
                                }

                                // Answer card
                                Rectangle {
                                    visible: searchModel.activeAnswerText.length > 0
                                    Layout.fillWidth: true
                                    implicitHeight: ansLbl.implicitHeight + 36
                                    radius: Math.min(12, Math.max(theme.radius, 6))
                                    color: theme.surface
                                    border.color: theme.border
                                    border.width: 1
                                    Label {
                                        id: ansLbl
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.top: parent.top
                                        anchors.margins: 18
                                        text: searchModel.activeAnswerText
                                        font.pixelSize: theme.fontSize + 1
                                        lineHeight: 1.75
                                        color: theme.foreground
                                        wrapMode: Text.Wrap
                                    }
                                }

                                // Verbatim citations (click -> jump directly to native ReadingPage!)
                                ColumnLayout {
                                    visible: searchModel.activeCitations.length > 0
                                    Layout.fillWidth: true
                                    spacing: 8
                                    Label {
                                        text: "原文引证（点击直达伴读）"
                                        font.weight: Font.DemiBold
                                        color: theme.accent
                                    }
                                    Repeater {
                                        model: searchModel.activeCitations
                                        delegate: Rectangle {
                                            required property var modelData
                                            Layout.fillWidth: true
                                            implicitHeight: ciCol.implicitHeight + 20
                                            radius: Math.min(8, Math.max(theme.radius, 4))
                                            color: ciMa.containsMouse ? theme.surfaceAlt : theme.surface
                                            border.color: theme.border
                                            border.width: 1
                                            ColumnLayout {
                                                id: ciCol
                                                anchors.left: parent.left
                                                anchors.right: parent.right
                                                anchors.verticalCenter: parent.verticalCenter
                                                anchors.margins: 12
                                                spacing: 3
                                                Label {
                                                    text: (modelData.book_title || modelData.title || modelData.book || modelData.uid || "")
                                                          + (modelData.chapter ? (" · " + modelData.chapter)
                                                                               : (modelData.path ? (" · " + modelData.path) : ""))
                                                    font.pixelSize: Math.max(10, theme.fontSize - 2)
                                                    font.weight: Font.DemiBold
                                                    color: theme.accent
                                                    elide: Text.ElideMiddle
                                                    Layout.fillWidth: true
                                                }
                                                Label {
                                                    text: "「" + (modelData.quote || "") + "」"
                                                    color: theme.foreground
                                                    wrapMode: Text.Wrap
                                                    Layout.fillWidth: true
                                                }
                                            }
                                            MouseArea {
                                                id: ciMa
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: searchModel.openCitation(modelData)
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        // Native bottom composer
                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 68
                            color: theme.surface
                            Rectangle { anchors.top: parent.top; anchors.left: parent.left; anchors.right: parent.right; height: 1; color: theme.border }

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 16
                                anchors.rightMargin: 16
                                spacing: 10

                                TextField {
                                    id: askField
                                    Layout.fillWidth: true
                                    placeholderText: "向书库提问（回车发送，例如：礼治社会靠什么维持秩序）…"
                                    onAccepted: {
                                        if (text.trim().length > 0 && !searchModel.running) {
                                            searchModel.ask(text.trim())
                                            text = ""
                                        }
                                    }
                                }

                                Button {
                                    id: sendBtn
                                    text: searchModel.running ? "检索中…" : "提问"
                                    implicitHeight: 38
                                    leftPadding: 18
                                    rightPadding: 18
                                    enabled: !searchModel.running && askField.text.trim().length > 0
                                    background: Rectangle {
                                        radius: Math.min(8, Math.max(theme.radius, 4))
                                        color: sendBtn.enabled ? theme.accent : theme.surfaceAlt
                                    }
                                    contentItem: Label {
                                        text: sendBtn.text
                                        color: sendBtn.enabled ? theme.accentForeground : theme.muted
                                        font.weight: Font.DemiBold
                                        horizontalAlignment: Text.AlignHCenter
                                        verticalAlignment: Text.AlignVCenter
                                    }
                                    onClicked: {
                                        searchModel.ask(askField.text.trim())
                                        askField.text = ""
                                    }
                                }
                            }
                        }
                    }
                }

                // 1: Optional classic Web trajectory fallback
                Item {
                    Loader {
                        anchors.fill: parent
                        active: searchModel.webFallback && searchModel.searchBaseUrl.length > 0
                        source: active ? "qrc:/WebWorkspacePage.qml" : ""
                    }
                }
            }
        }
    }
}
