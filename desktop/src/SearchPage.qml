import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

Item {
    id: root

    property bool relatedBelowOpen: false

    function booksNoteText() {
        let focusTitle = ""
        let chosen = 0
        const choices = searchModel.bookChoices || []
        for (let i = 0; i < choices.length; i++) {
            if (choices[i].role === "focus") focusTitle = choices[i].source.title || ""
            if (choices[i].selected) chosen++
        }
        let notes = []
        if (focusTitle.length > 0) notes.push("先答《" + focusTitle + "》，其他书只补它没有的角度。")
        if (choices.length > 10) notes.push("候选超过 10 本，最多选 10 本。")
        if (chosen > 1) notes.push("选中 2 本以上时，回答跨书，上下文预算 3,000 字。")
        return notes.join(" ")
    }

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

                                // 回答用书（选书回答，普通模式）
                                Rectangle {
                                    visible: !searchModel.relatedMode && searchModel.bookChoices.length >= 2
                                    Layout.fillWidth: true
                                    radius: 14
                                    color: theme.surfaceAlt
                                    border.color: theme.border
                                    border.width: 1
                                    implicitHeight: booksCol.implicitHeight + 28

                                    ColumnLayout {
                                        id: booksCol
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.top: parent.top
                                        anchors.margins: 14
                                        spacing: 10

                                        RowLayout {
                                            Layout.fillWidth: true
                                            spacing: 10
                                            Label {
                                                text: "回答用书 · " + searchModel.bookChoices.length + " 本"
                                                font.weight: Font.DemiBold
                                                font.pixelSize: theme.fontSize + 1
                                                color: theme.foreground
                                            }
                                            Label {
                                                text: "已选 " + searchModel.chosenBookCount + "/" + searchModel.bookChoices.length + " 本"
                                                color: theme.muted
                                                font.pixelSize: Math.max(10, theme.fontSize - 2)
                                            }
                                            Item { Layout.fillWidth: true }
                                            Button {
                                                text: searchModel.chosenBookCount >= searchModel.bookChoices.length ? "清空" : "全选"
                                                flat: true
                                                font.pixelSize: Math.max(10, theme.fontSize - 2)
                                                onClicked: searchModel.toggleAllBooks()
                                            }
                                        }

                                        Flow {
                                            Layout.fillWidth: true
                                            spacing: 8
                                            Repeater {
                                                model: searchModel.bookChoices
                                                delegate: RowLayout {
                                                    required property var modelData
                                                    readonly property string srcKey: (modelData.source.path || "") + "|" + (modelData.source.line || 1)
                                                    spacing: 2

                                                    Rectangle {
                                                        Layout.preferredWidth: pickRow.implicitWidth + 24
                                                        Layout.preferredHeight: 32
                                                        radius: 16
                                                        color: modelData.selected ? theme.colors.selection : theme.surface
                                                        border.color: modelData.selected ? theme.accent : theme.border
                                                        border.width: 1

                                                        RowLayout {
                                                            id: pickRow
                                                            anchors.centerIn: parent
                                                            spacing: 7
                                                            Rectangle {
                                                                Layout.preferredWidth: 16
                                                                Layout.preferredHeight: 16
                                                                radius: 8
                                                                color: modelData.selected ? theme.accent : "transparent"
                                                                border.color: modelData.selected ? theme.accent : theme.muted
                                                                border.width: 1
                                                                Label {
                                                                    anchors.centerIn: parent
                                                                    text: modelData.selected ? "✓" : "+"
                                                                    font.pixelSize: 10
                                                                    font.weight: Font.DemiBold
                                                                    color: modelData.selected ? theme.accentForeground : theme.muted
                                                                }
                                                            }
                                                            Label {
                                                                text: "《" + (modelData.source.title || modelData.source.book || "") + "》"
                                                                font.pixelSize: Math.max(11, theme.fontSize - 2)
                                                                font.weight: modelData.selected ? Font.DemiBold : Font.Normal
                                                                color: modelData.selected ? theme.foreground : theme.muted
                                                                elide: Text.ElideRight
                                                                Layout.maximumWidth: 220
                                                            }
                                                            Label {
                                                                visible: modelData.role === "focus" || modelData.role === "top"
                                                                text: modelData.role === "focus" ? "指定" : "首选"
                                                                font.pixelSize: 9
                                                                color: theme.accent
                                                            }
                                                        }
                                                        MouseArea {
                                                            anchors.fill: parent
                                                            hoverEnabled: !modelData.locked
                                                            cursorShape: modelData.locked ? Qt.ArrowCursor : Qt.PointingHandCursor
                                                            onClicked: searchModel.toggleBookChoice(srcKey)
                                                        }
                                                    }
                                                    ToolButton {
                                                        text: "↗"
                                                        implicitWidth: 24
                                                        implicitHeight: 24
                                                        padding: 0
                                                        ToolTip.visible: hovered
                                                        ToolTip.text: "在伴读查看《" + (modelData.source.title || "") + "》"
                                                        onClicked: searchModel.openBookCard(modelData.source)
                                                    }
                                                }
                                            }
                                        }

                                        Label {
                                            visible: root.booksNoteText().length > 0
                                            Layout.fillWidth: true
                                            text: root.booksNoteText()
                                            color: theme.muted
                                            font.pixelSize: Math.max(10, theme.fontSize - 3)
                                            wrapMode: Text.Wrap
                                        }

                                        Rectangle {
                                            visible: searchModel.booksStale
                                            Layout.fillWidth: true
                                            Layout.preferredHeight: 42
                                            radius: 10
                                            color: theme.colors.selection
                                            border.color: theme.accent
                                            border.width: 1
                                            RowLayout {
                                                anchors.fill: parent
                                                anchors.leftMargin: 12
                                                anchors.rightMargin: 8
                                                spacing: 10
                                                Label {
                                                    text: "当前回答按 " + searchModel.answerBookCount + " 本生成"
                                                    color: theme.muted
                                                    font.pixelSize: Math.max(10, theme.fontSize - 2)
                                                    Layout.fillWidth: true
                                                }
                                                Button {
                                                    text: "用这 " + searchModel.chosenBookCount + " 本重新回答"
                                                    flat: true
                                                    font.weight: Font.DemiBold
                                                    font.pixelSize: Math.max(10, theme.fontSize - 2)
                                                    onClicked: searchModel.reanswerWithChosen()
                                                }
                                            }
                                        }
                                    }
                                }

                                // 跨书找相关（阈值筛书，related 模式）
                                Rectangle {
                                    visible: searchModel.relatedMode
                                    Layout.fillWidth: true
                                    radius: 14
                                    color: theme.surfaceAlt
                                    border.color: theme.border
                                    border.width: 1
                                    implicitHeight: relCol.implicitHeight + 28

                                    ColumnLayout {
                                        id: relCol
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.top: parent.top
                                        anchors.margins: 14
                                        spacing: 10

                                        RowLayout {
                                            Layout.fillWidth: true
                                            spacing: 10
                                            Label {
                                                text: "跨书找相关"
                                                font.weight: Font.DemiBold
                                                font.pixelSize: theme.fontSize + 1
                                                color: theme.foreground
                                            }
                                            Rectangle {
                                                width: relBadgeLbl.implicitWidth + 20
                                                height: 22
                                                radius: 11
                                                color: theme.colors.selection
                                                border.color: theme.accent
                                                border.width: 1
                                                Label {
                                                    id: relBadgeLbl
                                                    anchors.centerIn: parent
                                                    text: "先按相关性降序排列 · 再按阈值筛选"
                                                    font.pixelSize: 10
                                                    font.weight: Font.DemiBold
                                                    color: theme.accent
                                                }
                                            }
                                            Item { Layout.fillWidth: true }
                                        }

                                        Label {
                                            text: searchModel.relatedExcludeText
                                            color: theme.muted
                                            font.pixelSize: Math.max(10, theme.fontSize - 3)
                                        }

                                        Rectangle {
                                            Layout.fillWidth: true
                                            radius: 10
                                            color: theme.surface
                                            border.color: theme.border
                                            border.width: 1
                                            implicitHeight: thrCol.implicitHeight + 20

                                            ColumnLayout {
                                                id: thrCol
                                                anchors.left: parent.left
                                                anchors.right: parent.right
                                                anchors.top: parent.top
                                                anchors.margins: 12
                                                spacing: 6

                                                RowLayout {
                                                    Layout.fillWidth: true
                                                    spacing: 12
                                                    Label { text: "相关性阈值"; font.weight: Font.DemiBold; color: theme.foreground }
                                                    Slider {
                                                        Layout.fillWidth: true
                                                        from: 0
                                                        to: 95
                                                        stepSize: 5
                                                        snapMode: Slider.SnapAlways
                                                        value: Math.round(searchModel.relatedThreshold * 100)
                                                        onMoved: searchModel.setRelatedThreshold(Math.round(value))
                                                    }
                                                    Label {
                                                        text: "≥ " + Math.round(searchModel.relatedThreshold * 100) + "%"
                                                        font.weight: Font.DemiBold
                                                        color: theme.accent
                                                        Layout.preferredWidth: 52
                                                        horizontalAlignment: Text.AlignRight
                                                    }
                                                }

                                                RowLayout {
                                                    Layout.fillWidth: true
                                                    spacing: 7
                                                    Label {
                                                        text: "常用预设"
                                                        color: theme.muted
                                                        font.pixelSize: Math.max(9, theme.fontSize - 3)
                                                    }
                                                    Repeater {
                                                        model: [35, 45, 60, 75]
                                                        delegate: Rectangle {
                                                            required property int modelData
                                                            readonly property bool active: Math.round(searchModel.relatedThreshold * 100) === modelData
                                                            width: presetLbl.implicitWidth + 22
                                                            height: 24
                                                            radius: 12
                                                            color: active ? theme.accent : theme.surfaceAlt
                                                            border.color: active ? theme.accent : theme.border
                                                            border.width: 1
                                                            Label {
                                                                id: presetLbl
                                                                anchors.centerIn: parent
                                                                text: "≥ " + modelData + "%"
                                                                font.pixelSize: Math.max(9, theme.fontSize - 3)
                                                                font.weight: active ? Font.DemiBold : Font.Normal
                                                                color: active ? theme.accentForeground : theme.muted
                                                            }
                                                            MouseArea {
                                                                anchors.fill: parent
                                                                cursorShape: Qt.PointingHandCursor
                                                                onClicked: searchModel.setRelatedThreshold(modelData)
                                                            }
                                                        }
                                                    }
                                                }
                                            }
                                        }

                                        Label {
                                            Layout.fillWidth: true
                                            text: searchModel.relatedSummary
                                            color: theme.muted
                                            font.pixelSize: Math.max(10, theme.fontSize - 2)
                                            wrapMode: Text.Wrap
                                        }

                                        Rectangle {
                                            visible: searchModel.relatedQualified.length === 0
                                                     && (searchModel.relatedQualified.length + searchModel.relatedBelow.length) > 0
                                            Layout.fillWidth: true
                                            Layout.preferredHeight: 40
                                            radius: 10
                                            color: "transparent"
                                            border.color: theme.accent
                                            border.width: 1
                                            RowLayout {
                                                anchors.fill: parent
                                                anchors.leftMargin: 12
                                                anchors.rightMargin: 8
                                                spacing: 10
                                                Label {
                                                    text: "当前阈值过高（≥ " + Math.round(searchModel.relatedThreshold * 100) + "%），所有候选书均在折叠区。"
                                                    color: theme.muted
                                                    font.pixelSize: Math.max(10, theme.fontSize - 2)
                                                    Layout.fillWidth: true
                                                    elide: Text.ElideRight
                                                }
                                                Button {
                                                    text: "调低阈值到 " + searchModel.relatedRecoveryPct + "%"
                                                    flat: true
                                                    font.weight: Font.DemiBold
                                                    font.pixelSize: Math.max(10, theme.fontSize - 2)
                                                    onClicked: searchModel.lowerRelatedThresholdToMax()
                                                }
                                            }
                                        }

                                        Repeater {
                                            model: searchModel.relatedQualified
                                            delegate: Rectangle {
                                                required property var modelData
                                                required property int index
                                                Layout.fillWidth: true
                                                implicitHeight: relCardRow.implicitHeight + 22
                                                radius: 12
                                                color: theme.surface
                                                border.color: theme.accent
                                                border.width: 1

                                                RowLayout {
                                                    id: relCardRow
                                                    anchors.left: parent.left
                                                    anchors.right: parent.right
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    anchors.margins: 12
                                                    spacing: 12

                                                    Rectangle {
                                                        Layout.preferredWidth: pickLbl2.implicitWidth + 22
                                                        Layout.preferredHeight: 28
                                                        radius: 14
                                                        color: searchModel.relatedChosenCount > 0 && Boolean(modelData.picked) ? theme.accent : theme.surfaceAlt
                                                        border.color: theme.border
                                                        border.width: 1
                                                        Label {
                                                            id: pickLbl2
                                                            anchors.centerIn: parent
                                                            text: Boolean(modelData.picked) ? "✓ 已选" : "+ 纳入"
                                                            font.pixelSize: Math.max(10, theme.fontSize - 3)
                                                            font.weight: Boolean(modelData.picked) ? Font.DemiBold : Font.Normal
                                                            color: Boolean(modelData.picked) ? theme.accentForeground : theme.muted
                                                        }
                                                        MouseArea {
                                                            anchors.fill: parent
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: searchModel.toggleRelatedPick(modelData.book || "")
                                                        }
                                                    }

                                                    ColumnLayout {
                                                        Layout.fillWidth: true
                                                        spacing: 3
                                                        RowLayout {
                                                            Layout.fillWidth: true
                                                            spacing: 8
                                                            Rectangle {
                                                                width: rankLbl.implicitWidth + 14
                                                                height: 20
                                                                radius: 6
                                                                color: theme.accent
                                                                Label {
                                                                    id: rankLbl
                                                                    anchors.centerIn: parent
                                                                    text: "#" + (index + 1)
                                                                    font.pixelSize: 10
                                                                    font.weight: Font.DemiBold
                                                                    color: theme.accentForeground
                                                                }
                                                            }
                                                            Label {
                                                                text: "《" + (modelData.title || "") + "》"
                                                                font.weight: Font.DemiBold
                                                                color: theme.foreground
                                                                elide: Text.ElideRight
                                                            }
                                                            Label {
                                                                text: (modelData.chapter || "") + (modelData.chapter ? " · " : "") + "L" + (modelData.line || 1)
                                                                color: theme.muted
                                                                font.pixelSize: Math.max(9, theme.fontSize - 3)
                                                                elide: Text.ElideRight
                                                            }
                                                        }
                                                        Label {
                                                            visible: (modelData.snippet || "").length > 0
                                                            Layout.fillWidth: true
                                                            text: modelData.snippet || ""
                                                            color: theme.muted
                                                            font.pixelSize: Math.max(10, theme.fontSize - 2)
                                                            lineHeight: 1.5
                                                            wrapMode: Text.Wrap
                                                            maximumLineCount: 3
                                                            elide: Text.ElideRight
                                                        }
                                                    }

                                                    ColumnLayout {
                                                        Layout.preferredWidth: 118
                                                        spacing: 4
                                                        Rectangle {
                                                            Layout.fillWidth: true
                                                            Layout.preferredHeight: 6
                                                            radius: 3
                                                            color: theme.border
                                                            Rectangle {
                                                                anchors.left: parent.left
                                                                anchors.top: parent.top
                                                                anchors.bottom: parent.bottom
                                                                width: parent.width * Math.min(1, Math.max(0, Number(modelData.relevance || 0)))
                                                                radius: 3
                                                                color: theme.accent
                                                            }
                                                        }
                                                        RowLayout {
                                                            Layout.fillWidth: true
                                                            Label {
                                                                text: Math.round(Number(modelData.relevance || 0) * 100) + "%"
                                                                font.weight: Font.DemiBold
                                                                font.pixelSize: Math.max(10, theme.fontSize - 2)
                                                                color: theme.accent
                                                                Layout.fillWidth: true
                                                                horizontalAlignment: Text.AlignRight
                                                            }
                                                            ToolButton {
                                                                text: "精读 ↗"
                                                                font.pixelSize: Math.max(10, theme.fontSize - 2)
                                                                onClicked: searchModel.openCitation(modelData)
                                                            }
                                                        }
                                                    }
                                                }
                                            }
                                        }

                                        ToolButton {
                                            Layout.fillWidth: true
                                            visible: searchModel.relatedBelow.length > 0
                                            text: (root.relatedBelowOpen || searchModel.relatedQualified.length === 0 ? "▾ " : "▸ ")
                                                  + "低于当前阈值（" + searchModel.relatedBelow.length + " 本不参与回答 · 仍保持降序排列）"
                                            font.pixelSize: Math.max(10, theme.fontSize - 2)
                                            onClicked: root.relatedBelowOpen = !root.relatedBelowOpen
                                        }

                                        Repeater {
                                            model: searchModel.relatedBelow
                                            delegate: Rectangle {
                                                required property var modelData
                                                required property int index
                                                visible: root.relatedBelowOpen || searchModel.relatedQualified.length === 0
                                                Layout.fillWidth: true
                                                implicitHeight: belowRow.implicitHeight + 22
                                                radius: 12
                                                opacity: 0.65
                                                color: theme.surface
                                                border.color: theme.border
                                                border.width: 1

                                                RowLayout {
                                                    id: belowRow
                                                    anchors.left: parent.left
                                                    anchors.right: parent.right
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    anchors.margins: 12
                                                    spacing: 12

                                                    Rectangle {
                                                        width: rankLbl2.implicitWidth + 14
                                                        height: 20
                                                        radius: 6
                                                        color: theme.muted
                                                        Label {
                                                            id: rankLbl2
                                                            anchors.centerIn: parent
                                                            text: "#" + (searchModel.relatedQualified.length + index + 1)
                                                            font.pixelSize: 10
                                                            font.weight: Font.DemiBold
                                                            color: theme.accentForeground
                                                        }
                                                    }

                                                    ColumnLayout {
                                                        Layout.fillWidth: true
                                                        spacing: 3
                                                        RowLayout {
                                                            Layout.fillWidth: true
                                                            spacing: 8
                                                            Label {
                                                                text: "《" + (modelData.title || "") + "》"
                                                                font.weight: Font.DemiBold
                                                                color: theme.foreground
                                                                elide: Text.ElideRight
                                                            }
                                                            Label {
                                                                text: (modelData.chapter || "") + (modelData.chapter ? " · " : "") + "L" + (modelData.line || 1)
                                                                color: theme.muted
                                                                font.pixelSize: Math.max(9, theme.fontSize - 3)
                                                                elide: Text.ElideRight
                                                            }
                                                        }
                                                        Label {
                                                            visible: (modelData.snippet || "").length > 0
                                                            Layout.fillWidth: true
                                                            text: modelData.snippet || ""
                                                            color: theme.muted
                                                            font.pixelSize: Math.max(10, theme.fontSize - 2)
                                                            lineHeight: 1.5
                                                            wrapMode: Text.Wrap
                                                            maximumLineCount: 3
                                                            elide: Text.ElideRight
                                                        }
                                                    }

                                                    ColumnLayout {
                                                        Layout.preferredWidth: 118
                                                        spacing: 4
                                                        Rectangle {
                                                            Layout.fillWidth: true
                                                            Layout.preferredHeight: 6
                                                            radius: 3
                                                            color: theme.border
                                                            Rectangle {
                                                                anchors.left: parent.left
                                                                anchors.top: parent.top
                                                                anchors.bottom: parent.bottom
                                                                width: parent.width * Math.min(1, Math.max(0, Number(modelData.relevance || 0)))
                                                                radius: 3
                                                                color: theme.muted
                                                            }
                                                        }
                                                        RowLayout {
                                                            Layout.fillWidth: true
                                                            Label {
                                                                text: Math.round(Number(modelData.relevance || 0) * 100) + "%"
                                                                font.pixelSize: Math.max(10, theme.fontSize - 2)
                                                                color: theme.muted
                                                                Layout.fillWidth: true
                                                                horizontalAlignment: Text.AlignRight
                                                            }
                                                            ToolButton {
                                                                text: "精读 ↗"
                                                                font.pixelSize: Math.max(10, theme.fontSize - 2)
                                                                onClicked: searchModel.openCitation(modelData)
                                                            }
                                                        }
                                                    }
                                                }
                                            }
                                        }

                                        Rectangle {
                                            visible: searchModel.relatedBooksStale
                                            Layout.fillWidth: true
                                            Layout.preferredHeight: 42
                                            radius: 10
                                            color: theme.colors.selection
                                            border.color: theme.accent
                                            border.width: 1
                                            RowLayout {
                                                anchors.fill: parent
                                                anchors.leftMargin: 12
                                                anchors.rightMargin: 8
                                                spacing: 10
                                                Label {
                                                    text: "当前回答按 " + searchModel.answerBookCount + " 本生成"
                                                    color: theme.muted
                                                    font.pixelSize: Math.max(10, theme.fontSize - 2)
                                                    Layout.fillWidth: true
                                                }
                                                Button {
                                                    text: "用这 " + searchModel.relatedChosenCount + " 本重新回答"
                                                    flat: true
                                                    font.weight: Font.DemiBold
                                                    font.pixelSize: Math.max(10, theme.fontSize - 2)
                                                    onClicked: searchModel.reanswerWithChosen()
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
                                            ToolButton {
                                                anchors.right: parent.right
                                                anchors.bottom: parent.bottom
                                                anchors.margins: 6
                                                visible: !searchModel.relatedMode && !searchModel.running && !searchModel.streaming
                                                text: "跨书找相关 ↗"
                                                font.pixelSize: Math.max(9, theme.fontSize - 3)
                                                font.weight: Font.DemiBold
                                                onClicked: searchModel.startRelated(modelData)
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
