import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

Item {
    id: root

    property bool relatedBelowOpen: false
    readonly property string serif: "Noto Serif CJK SC"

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
                        implicitHeight: 30
                        font.pixelSize: Math.max(10, theme.fontSize - 1)
                        leftPadding: 10
                        rightPadding: 10
                        topPadding: 4
                        bottomPadding: 4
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
                                    implicitHeight: qLbl.implicitHeight + 28
                                    radius: Math.min(10, Math.max(theme.radius, 5))
                                    color: theme.surfaceAlt
                                    border.color: theme.border
                                    border.width: 1
                                    Rectangle {
                                        anchors.left: parent.left
                                        anchors.top: parent.top
                                        anchors.bottom: parent.bottom
                                        anchors.topMargin: 10
                                        anchors.bottomMargin: 10
                                        width: 4
                                        radius: 2
                                        color: theme.accent
                                    }
                                    Label {
                                        id: qLbl
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.verticalCenter: parent.verticalCenter
                                        anchors.margins: 14
                                        anchors.leftMargin: 18
                                        text: searchModel.activeTurn.question || ""
                                        font.family: root.serif
                                        font.pixelSize: theme.fontSize + 4
                                        font.bold: true
                                        lineHeight: 1.55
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
                                    implicitHeight: booksCol.implicitHeight + 32

                                    ColumnLayout {
                                        id: booksCol
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.top: parent.top
                                        anchors.margins: 16
                                        spacing: 10

                                        RowLayout {
                                            Layout.fillWidth: true
                                            spacing: 10
                                            Label {
                                                text: "回答用书 · " + searchModel.bookChoices.length + " 本"
                                                font.family: root.serif
                                                font.weight: Font.Bold
                                                font.pixelSize: theme.fontSize + 2
                                                color: theme.foreground
                                            }
                                            Label {
                                                text: "已选 " + searchModel.chosenBookCount + "/" + searchModel.bookChoices.length + " 本"
                                                color: theme.muted
                                                font.pixelSize: Math.max(10, theme.fontSize - 1)
                                            }
                                            Item { Layout.fillWidth: true }
                                            Rectangle {
                                                Layout.preferredWidth: allLbl.implicitWidth + 28
                                                Layout.preferredHeight: 28
                                                radius: 14
                                                color: theme.surface
                                                border.color: theme.border
                                                border.width: 1
                                                Label {
                                                    id: allLbl
                                                    anchors.centerIn: parent
                                                    text: searchModel.chosenBookCount >= searchModel.bookChoices.length ? "清空" : "全选"
                                                    font.pixelSize: Math.max(10, theme.fontSize - 1)
                                                    font.weight: Font.DemiBold
                                                    color: theme.accent
                                                }
                                                MouseArea {
                                                    anchors.fill: parent
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: searchModel.toggleAllBooks()
                                                }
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
                                                        Layout.preferredWidth: pickRow.implicitWidth + 26
                                                        Layout.preferredHeight: 30
                                                        radius: 15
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
                                                                font.pixelSize: theme.fontSize
                                                                font.weight: modelData.selected ? Font.DemiBold : Font.Normal
                                                                color: modelData.selected ? theme.foreground : theme.muted
                                                                elide: Text.ElideRight
                                                                Layout.maximumWidth: 220
                                                            }
                                                            Rectangle {
                                                                visible: modelData.role === "focus" || modelData.role === "top"
                                                                Layout.preferredWidth: tagLbl.implicitWidth + 14
                                                                Layout.preferredHeight: 18
                                                                radius: 9
                                                                color: "transparent"
                                                                border.color: modelData.selected ? theme.accent : Qt.alpha(theme.muted, 0.6)
                                                                border.width: 1
                                                                Label {
                                                                    id: tagLbl
                                                                    anchors.centerIn: parent
                                                                    text: modelData.role === "focus" ? "指定" : "首选"
                                                                    font.pixelSize: Math.max(9, theme.fontSize - 4)
                                                                    color: modelData.selected ? theme.accent : Qt.alpha(theme.muted, 0.85)
                                                                }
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
                                            color: Qt.alpha(theme.muted, 0.82)
                                            font.pixelSize: Math.max(10, theme.fontSize - 1)
                                            lineHeight: 1.7
                                            wrapMode: Text.Wrap
                                        }

                                        Rectangle {
                                            visible: searchModel.booksStale
                                            Layout.fillWidth: true
                                            Layout.preferredHeight: 46
                                            radius: 12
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
                                                Rectangle {
                                                    Layout.preferredWidth: reLbl.implicitWidth + 30
                                                    Layout.preferredHeight: 32
                                                    radius: 16
                                                    color: theme.accent
                                                    Label {
                                                        id: reLbl
                                                        anchors.centerIn: parent
                                                        text: "用这 " + searchModel.chosenBookCount + " 本重新回答"
                                                        font.weight: Font.DemiBold
                                                        font.pixelSize: Math.max(10, theme.fontSize - 1)
                                                        color: theme.accentForeground
                                                    }
                                                    MouseArea {
                                                        anchors.fill: parent
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: searchModel.reanswerWithChosen()
                                                    }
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
                                    implicitHeight: relCol.implicitHeight + 32

                                    ColumnLayout {
                                        id: relCol
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.top: parent.top
                                        anchors.margins: 16
                                        spacing: 10

                                        RowLayout {
                                            Layout.fillWidth: true
                                            spacing: 10
                                            Label {
                                                text: "跨书找相关"
                                                font.family: root.serif
                                                font.weight: Font.Bold
                                                font.pixelSize: theme.fontSize + 2
                                                color: theme.foreground
                                            }
                                            Rectangle {
                                                width: relBadgeLbl.implicitWidth + 22
                                                height: 24
                                                radius: 11
                                                color: theme.colors.selection
                                                border.color: theme.accent
                                                border.width: 1
                                                Label {
                                                    id: relBadgeLbl
                                                    anchors.centerIn: parent
                                                    text: "先按相关性降序排列 · 再按阈值筛选"
                                                    font.pixelSize: Math.max(10, theme.fontSize - 2)
                                                    font.weight: Font.DemiBold
                                                    color: theme.accent
                                                }
                                            }
                                            Item { Layout.fillWidth: true }
                                        }

                                        Label {
                                            text: searchModel.relatedExcludeText
                                            color: Qt.alpha(theme.muted, 0.82)
                                            font.pixelSize: Math.max(10, theme.fontSize - 1)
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
                                                anchors.leftMargin: 16
                                                anchors.rightMargin: 16
                                                anchors.topMargin: 13
                                                anchors.bottomMargin: 13
                                                spacing: 8

                                                RowLayout {
                                                    Layout.fillWidth: true
                                                    spacing: 12
                                                    Label { text: "相关性阈值"; font.weight: Font.DemiBold; font.pixelSize: theme.fontSize; color: theme.foreground }
                                                    Rectangle {
                                                        id: thrSlider
                                                        Layout.fillWidth: true
                                                        Layout.preferredHeight: 26
                                                        readonly property int pct: Math.round(searchModel.relatedThreshold * 100)
                                                        Rectangle {
                                                            anchors.left: parent.left
                                                            anchors.right: parent.right
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            height: 4
                                                            radius: 2
                                                            color: theme.border
                                                            Rectangle {
                                                                anchors.left: parent.left
                                                                anchors.top: parent.top
                                                                anchors.bottom: parent.bottom
                                                                width: parent.width * (thrSlider.pct / 95)
                                                                radius: 2
                                                                color: theme.accent
                                                            }
                                                        }
                                                        Rectangle {
                                                            width: 16
                                                            height: 16
                                                            radius: 8
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            x: Math.max(0, Math.min(parent.width - 16, parent.width * (thrSlider.pct / 95) - 8))
                                                            color: theme.surface
                                                            border.color: theme.accent
                                                            border.width: 2
                                                        }
                                                        MouseArea {
                                                            anchors.fill: parent
                                                            cursorShape: Qt.PointingHandCursor
                                                            function seek(mx) {
                                                                var p = Math.max(0, Math.min(95, Math.round(mx / width * 95 / 5) * 5))
                                                                searchModel.setRelatedThreshold(p)
                                                            }
                                                            onPressed: seek(mouse.x)
                                                            onPositionChanged: if (pressed) seek(mouse.x)
                                                        }
                                                    }
                                                    Label {
                                                        text: "≥ " + Math.round(searchModel.relatedThreshold * 100) + "%"
                                                        font.weight: Font.DemiBold
                                                        font.pixelSize: theme.fontSize + 1
                                                        color: theme.accent
                                                        Layout.preferredWidth: 60
                                                        horizontalAlignment: Text.AlignRight
                                                    }
                                                }

                                                RowLayout {
                                                    Layout.fillWidth: true
                                                    spacing: 7
                                                    Label {
                                                        text: "常用预设"
                                                        color: theme.muted
                                                        font.pixelSize: Math.max(10, theme.fontSize - 2)
                                                    }
                                                    Repeater {
                                                        model: [35, 45, 60, 75]
                                                        delegate: Rectangle {
                                                            required property int modelData
                                                            readonly property bool active: Math.round(searchModel.relatedThreshold * 100) === modelData
                                                            width: presetLbl.implicitWidth + 24
                                                            height: 26
                                                            radius: 13
                                                            color: active ? theme.accent : theme.surfaceAlt
                                                            border.color: active ? theme.accent : theme.border
                                                            border.width: 1
                                                            Label {
                                                                id: presetLbl
                                                                anchors.centerIn: parent
                                                                text: "≥ " + modelData + "%"
                                                                font.pixelSize: Math.max(10, theme.fontSize - 2)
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
                                            font.pixelSize: Math.max(10, theme.fontSize - 1)
                                            lineHeight: 1.75
                                            wrapMode: Text.Wrap
                                        }

                                        Rectangle {
                                            visible: searchModel.relatedQualified.length === 0
                                                     && (searchModel.relatedQualified.length + searchModel.relatedBelow.length) > 0
                                            Layout.fillWidth: true
                                            Layout.preferredHeight: 46
                                            radius: 12
                                            color: Qt.alpha(theme.colors.selection, 0.5)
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
                                                Rectangle {
                                                    Layout.preferredWidth: lowLbl.implicitWidth + 30
                                                    Layout.preferredHeight: 32
                                                    radius: 16
                                                    color: theme.accent
                                                    Label {
                                                        id: lowLbl
                                                        anchors.centerIn: parent
                                                        text: "调低阈值到 " + searchModel.relatedRecoveryPct + "%"
                                                        font.weight: Font.DemiBold
                                                        font.pixelSize: Math.max(10, theme.fontSize - 1)
                                                        color: theme.accentForeground
                                                    }
                                                    MouseArea {
                                                        anchors.fill: parent
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: searchModel.lowerRelatedThresholdToMax()
                                                    }
                                                }
                                            }
                                        }

                                        Repeater {
                                            model: searchModel.relatedQualified
                                            delegate: Rectangle {
                                                required property var modelData
                                                required property int index
                                                Layout.fillWidth: true
                                                implicitHeight: relCardRow.implicitHeight + 26
                                                radius: 13
                                                color: theme.surface
                                                border.color: Boolean(modelData.picked) ? theme.accent : theme.border
                                                border.width: Boolean(modelData.picked) ? 2 : 1

                                                RowLayout {
                                                    id: relCardRow
                                                    anchors.left: parent.left
                                                    anchors.right: parent.right
                                                    anchors.top: parent.top
                                                    anchors.leftMargin: 15
                                                    anchors.rightMargin: 15
                                                    anchors.topMargin: 13
                                                    spacing: 13

                                                    Rectangle {
                                                        Layout.topMargin: 2
                                                        Layout.preferredWidth: pickLbl2.implicitWidth + 24
                                                        Layout.preferredHeight: 26
                                                        radius: 13
                                                        color: searchModel.relatedChosenCount > 0 && Boolean(modelData.picked) ? theme.accent : theme.surfaceAlt
                                                        border.color: theme.border
                                                        border.width: 1
                                                        Label {
                                                            id: pickLbl2
                                                            anchors.centerIn: parent
                                                            text: Boolean(modelData.picked) ? "✓ 已选" : "+ 纳入"
                                                            font.pixelSize: Math.max(10, theme.fontSize - 1)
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
                                                        Layout.minimumWidth: 0
                                                        Layout.preferredWidth: 500
                                                        Layout.maximumWidth: 540
                                                        spacing: 4
                                                        RowLayout {
                                                            Layout.fillWidth: true
                                                            spacing: 8
                                                            Rectangle {
                                                                width: rankLbl.implicitWidth + 16
                                                                height: 22
                                                                radius: 7
                                                                color: theme.accent
                                                                Label {
                                                                    id: rankLbl
                                                                    anchors.centerIn: parent
                                                                    text: "#" + (index + 1)
                                                                    font.family: root.serif
                                                                    font.pixelSize: Math.max(10, theme.fontSize - 1)
                                                                    font.weight: Font.DemiBold
                                                                    color: theme.accentForeground
                                                                }
                                                            }
                                                            Label {
                                                                text: "《" + (modelData.title || "") + "》"
                                                                font.family: root.serif
                                                                font.weight: Font.Bold
                                                                font.pixelSize: theme.fontSize + 2
                                                                color: theme.foreground
                                                                elide: Text.ElideRight
                                                                Layout.maximumWidth: 400
                                                                Layout.minimumWidth: 0
                                                            }
                                                            Label {
                                                                text: (modelData.chapter || "") + (modelData.chapter ? " · " : "") + "L" + (modelData.line || 1)
                                                                color: Qt.alpha(theme.muted, 0.8)
                                                                font.pixelSize: Math.max(10, theme.fontSize - 2)
                                                                elide: Text.ElideRight
                                                                Layout.maximumWidth: 200
                                                                Layout.minimumWidth: 0
                                                            }
                                                        }
                                                        Label {
                                                            visible: (modelData.snippet || "").length > 0
                                                            Layout.fillWidth: true
                                                            Layout.minimumWidth: 0
                                                            Layout.maximumWidth: 480
                                                            text: modelData.snippet || ""
                                                            font.family: root.serif
                                                            color: theme.muted
                                                            font.pixelSize: theme.fontSize
                                                            lineHeight: 1.75
                                                            wrapMode: Text.Wrap
                                                            maximumLineCount: 3
                                                            elide: Text.ElideRight
                                                        }
                                                    }

                                                    ColumnLayout {
                                                        Layout.preferredWidth: 124
                                                        spacing: 5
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
                                                                gradient: Gradient {
                                                                    orientation: Gradient.Horizontal
                                                                    GradientStop { position: 0; color: Qt.lighter(theme.accent, 1.35) }
                                                                    GradientStop { position: 1; color: theme.accent }
                                                                }
                                                            }
                                                        }
                                                        Label {
                                                            Layout.fillWidth: true
                                                            text: Math.round(Number(modelData.relevance || 0) * 100) + "%"
                                                            font.weight: Font.DemiBold
                                                            font.pixelSize: Math.max(10, theme.fontSize - 1)
                                                            color: theme.accent
                                                            horizontalAlignment: Text.AlignRight
                                                        }
                                                        Label {
                                                            Layout.fillWidth: true
                                                            text: "精读 ↗"
                                                            font.weight: Font.DemiBold
                                                            font.pixelSize: Math.max(10, theme.fontSize - 1)
                                                            color: theme.accent
                                                            horizontalAlignment: Text.AlignRight
                                                            font.underline: readMa.containsMouse
                                                            MouseArea {
                                                                id: readMa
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

                                        Item {
                                            Layout.fillWidth: true
                                            visible: searchModel.relatedBelow.length > 0
                                            implicitHeight: 26
                                            RowLayout {
                                                anchors.fill: parent
                                                spacing: 6
                                                Label {
                                                    text: root.relatedBelowOpen || searchModel.relatedQualified.length === 0 ? "▾" : "▸"
                                                    font.pixelSize: Math.max(10, theme.fontSize - 1)
                                                    color: theme.muted
                                                    Layout.alignment: Qt.AlignVCenter
                                                }
                                                Label {
                                                    text: "低于当前阈值（" + searchModel.relatedBelow.length + " 本不参与回答 · 仍保持降序排列）"
                                                    font.pixelSize: Math.max(10, theme.fontSize - 1)
                                                    color: theme.muted
                                                    Layout.fillWidth: true
                                                    Layout.alignment: Qt.AlignVCenter
                                                }
                                            }
                                            MouseArea {
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: root.relatedBelowOpen = !root.relatedBelowOpen
                                            }
                                        }

                                        Repeater {
                                            model: searchModel.relatedBelow
                                            delegate: Rectangle {
                                                required property var modelData
                                                required property int index
                                                visible: root.relatedBelowOpen || searchModel.relatedQualified.length === 0
                                                Layout.fillWidth: true
                                                implicitHeight: belowRow.implicitHeight + 26
                                                radius: 13
                                                opacity: 0.62
                                                color: theme.surface
                                                border.color: theme.border
                                                border.width: 1

                                                RowLayout {
                                                    id: belowRow
                                                    anchors.left: parent.left
                                                    anchors.right: parent.right
                                                    anchors.top: parent.top
                                                    anchors.leftMargin: 15
                                                    anchors.rightMargin: 15
                                                    anchors.topMargin: 13
                                                    spacing: 13

                                                    Rectangle {
                                                        width: rankLbl2.implicitWidth + 16
                                                        height: 22
                                                        radius: 7
                                                        color: theme.muted
                                                        Label {
                                                            id: rankLbl2
                                                            anchors.centerIn: parent
                                                            text: "#" + (searchModel.relatedQualified.length + index + 1)
                                                            font.family: root.serif
                                                            font.pixelSize: Math.max(10, theme.fontSize - 1)
                                                            font.weight: Font.DemiBold
                                                            color: theme.accentForeground
                                                        }
                                                    }

                                                    ColumnLayout {
                                                        Layout.fillWidth: true
                                                        Layout.minimumWidth: 0
                                                        Layout.preferredWidth: 500
                                                        Layout.maximumWidth: 540
                                                        spacing: 4
                                                        RowLayout {
                                                            Layout.fillWidth: true
                                                            spacing: 8
                                                            Label {
                                                                text: "《" + (modelData.title || "") + "》"
                                                                font.family: root.serif
                                                                font.weight: Font.Bold
                                                                font.pixelSize: theme.fontSize + 2
                                                                color: theme.foreground
                                                                elide: Text.ElideRight
                                                                Layout.maximumWidth: 400
                                                                Layout.minimumWidth: 0
                                                            }
                                                            Label {
                                                                text: (modelData.chapter || "") + (modelData.chapter ? " · " : "") + "L" + (modelData.line || 1)
                                                                color: Qt.alpha(theme.muted, 0.8)
                                                                font.pixelSize: Math.max(10, theme.fontSize - 2)
                                                                elide: Text.ElideRight
                                                                Layout.maximumWidth: 200
                                                                Layout.minimumWidth: 0
                                                            }
                                                        }
                                                        Label {
                                                            visible: (modelData.snippet || "").length > 0
                                                            Layout.fillWidth: true
                                                            Layout.minimumWidth: 0
                                                            Layout.maximumWidth: 480
                                                            text: modelData.snippet || ""
                                                            font.family: root.serif
                                                            color: theme.muted
                                                            font.pixelSize: theme.fontSize
                                                            lineHeight: 1.75
                                                            wrapMode: Text.Wrap
                                                            maximumLineCount: 3
                                                            elide: Text.ElideRight
                                                        }
                                                    }

                                                    ColumnLayout {
                                                        Layout.preferredWidth: 124
                                                        spacing: 5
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
                                                        Label {
                                                            Layout.fillWidth: true
                                                            text: Math.round(Number(modelData.relevance || 0) * 100) + "%"
                                                            font.weight: Font.DemiBold
                                                            font.pixelSize: Math.max(10, theme.fontSize - 1)
                                                            color: Qt.alpha(theme.muted, 0.85)
                                                            horizontalAlignment: Text.AlignRight
                                                        }
                                                        Label {
                                                            Layout.fillWidth: true
                                                            text: "精读 ↗"
                                                            font.weight: Font.DemiBold
                                                            font.pixelSize: Math.max(10, theme.fontSize - 1)
                                                            color: theme.accent
                                                            horizontalAlignment: Text.AlignRight
                                                            font.underline: readMa2.containsMouse
                                                            MouseArea {
                                                                id: readMa2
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

                                        Rectangle {
                                            visible: searchModel.relatedBooksStale
                                            Layout.fillWidth: true
                                            Layout.preferredHeight: 46
                                            radius: 12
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
                                                Rectangle {
                                                    Layout.preferredWidth: relReLbl.implicitWidth + 30
                                                    Layout.preferredHeight: 32
                                                    radius: 16
                                                    color: theme.accent
                                                    Label {
                                                        id: relReLbl
                                                        anchors.centerIn: parent
                                                        text: "用这 " + searchModel.relatedChosenCount + " 本重新回答"
                                                        font.weight: Font.DemiBold
                                                        font.pixelSize: Math.max(10, theme.fontSize - 1)
                                                        color: theme.accentForeground
                                                    }
                                                    MouseArea {
                                                        anchors.fill: parent
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: searchModel.reanswerWithChosen()
                                                    }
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
                                        font.family: root.serif
                                        font.pixelSize: theme.fontSize + 1
                                        lineHeight: 1.9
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
                                        font.pixelSize: theme.fontSize
                                        color: theme.foreground
                                    }
                                    Repeater {
                                        model: searchModel.activeCitations
                                        delegate: Rectangle {
                                            required property var modelData
                                            Layout.fillWidth: true
                                            implicitHeight: citeRow.implicitHeight + 24
                                            radius: 13
                                            color: ciMa.containsMouse ? theme.surfaceAlt : theme.surface
                                            border.color: ciMa.containsMouse ? theme.accent : theme.border
                                            border.width: 1

                                            MouseArea {
                                                id: ciMa
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: searchModel.openCitation(modelData)
                                            }

                                            RowLayout {
                                                id: citeRow
                                                anchors.left: parent.left
                                                anchors.right: parent.right
                                                anchors.top: parent.top
                                                anchors.leftMargin: 15
                                                anchors.rightMargin: 15
                                                anchors.topMargin: 12
                                                spacing: 13

                                                Rectangle {
                                                    Layout.alignment: Qt.AlignTop
                                                    Layout.topMargin: 1
                                                    width: Math.min(bkLbl.implicitWidth + 18, 200)
                                                    height: bkLbl.implicitHeight + 10
                                                    radius: 8
                                                    color: theme.colors.selection
                                                    border.color: theme.border
                                                    border.width: 1
                                                    Label {
                                                        id: bkLbl
                                                        anchors.centerIn: parent
                                                        width: parent.width - 16
                                                        horizontalAlignment: Text.AlignHCenter
                                                        text: "《" + (modelData.book_title || modelData.title || modelData.book || modelData.uid || "") + "》"
                                                        font.family: root.serif
                                                        font.pixelSize: Math.max(10, theme.fontSize - 1)
                                                        font.weight: Font.DemiBold
                                                        color: theme.accent
                                                        elide: Text.ElideRight
                                                    }
                                                }

                                                ColumnLayout {
                                                    Layout.fillWidth: true
                                                    spacing: 4
                                                    Label {
                                                        text: "「" + (modelData.quote || "") + "」"
                                                        font.family: root.serif
                                                        font.pixelSize: theme.fontSize + 1
                                                        lineHeight: 1.75
                                                        color: theme.foreground
                                                        wrapMode: Text.Wrap
                                                        Layout.fillWidth: true
                                                    }
                                                    Label {
                                                        visible: ((modelData.chapter || "") + (modelData.path || "")).length > 0
                                                        text: modelData.chapter ? (modelData.chapter + (modelData.line ? " · L" + modelData.line : "")) : (modelData.path || "")
                                                        font.pixelSize: Math.max(9, theme.fontSize - 2)
                                                        color: Qt.alpha(theme.muted, 0.8)
                                                        elide: Text.ElideRight
                                                        Layout.fillWidth: true
                                                    }
                                                }

                                                ColumnLayout {
                                                    Layout.alignment: Qt.AlignTop
                                                    spacing: 2
                                                    Label {
                                                        text: "直达伴读"
                                                        font.pixelSize: Math.max(10, theme.fontSize - 1)
                                                        font.weight: Font.DemiBold
                                                        color: theme.accent
                                                        Layout.alignment: Qt.AlignRight
                                                    }
                                                    ToolButton {
                                                        visible: !searchModel.relatedMode && !searchModel.running && !searchModel.streaming
                                                        text: "跨书找相关 ↗"
                                                        flat: true
                                                        font.pixelSize: Math.max(9, theme.fontSize - 2)
                                                        font.weight: Font.DemiBold
                                                        Layout.alignment: Qt.AlignRight
                                                        onClicked: searchModel.startRelated(modelData)
                                                    }
                                                }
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
