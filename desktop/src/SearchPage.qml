import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

Item {
    id: root

    property bool relatedBelowOpen: false
    readonly property string serif: "Noto Serif CJK SC"
    readonly property var thinkingLevels: ["none", "low", "medium", "high", "xhigh", "max"]

    function escapeHtml(s) {
        return String(s || "")
            .replace(/&/g, "&amp;")
            .replace(/</g, "&lt;")
            .replace(/>/g, "&gt;")
    }

    function formatInlineMd(raw) {
        const codeBg = theme.light ? "rgba(87,82,121,0.09)" : "rgba(255,255,255,0.12)"
        const tokens = []
        let s = escapeHtml(raw)
        s = s.replace(/`([^`]+)`/g, function(_, code) {
            const id = "\x00CODE" + tokens.length + "\x00"
            tokens.push('<span style="font-family:monospace;background-color:' + codeBg + ';">&nbsp;' + code + '&nbsp;</span>')
            return id
        })
        s = s.replace(/\*\*([^*]+)\*\*/g, "<b>$1</b>")
        s = s.replace(/\*([^*\n]+)\*/g, "<i>$1</i>")
        for (let i = 0; i < tokens.length; i++)
            s = s.replace("\x00CODE" + i + "\x00", tokens[i])
        return s
    }

    function markdownToHtml(raw) {
        let text = String(raw || "").replace(/\r\n?/g, "\n")
        if (!text.trim()) return ""
        const lines = text.split("\n")
        if (lines.length && /^\s*#{1,4}\s*$/.test(lines[lines.length - 1]))
            lines.pop()

        const baseSize = backend.readerFontSize
        const lhPct = Math.round(backend.readerLineHeight * 100) + "%"
        const hCol = String(theme.foreground)
        const accentCol = String(theme.light ? Qt.darker(theme.accent, 1.30) : theme.accent)
        const quoteBg = theme.light ? "rgba(86,148,159,0.08)" : "rgba(86,148,159,0.16)"
        const codeBg = theme.light ? "rgba(87,82,121,0.07)" : "rgba(255,255,255,0.08)"
        const hrCol = theme.light ? "rgba(87,82,121,0.16)" : "rgba(255,255,255,0.16)"

        const out = []
        let inCode = false
        let codeBuf = []
        let listType = ""
        let listItems = []
        let paraBuf = []
        let quoteBuf = []

        function flushPara() {
            if (!paraBuf.length) return
            const joined = paraBuf.map(function(l) { return formatInlineMd(l) }).join("<br/>")
            out.push('<p style="margin:0 0 11px 0;line-height:' + lhPct + ';">' + joined + '</p>')
            paraBuf = []
        }
        function flushQuote() {
            if (!quoteBuf.length) return
            const joined = quoteBuf.map(function(l) { return formatInlineMd(l) }).join("<br/>")
            out.push('<div style="margin:10px 0;padding:8px 14px;border-left:3px solid ' + accentCol + ';background-color:' + quoteBg + ';line-height:' + lhPct + ';">' + joined + '</div>')
            quoteBuf = []
        }
        function flushList() {
            if (!listItems.length) return
            const tag = listType === "ol" ? "ol" : "ul"
            out.push('<' + tag + ' style="margin:4px 0 12px 0;line-height:' + lhPct + ';">' +
                     listItems.map(function(it) { return '<li style="margin:3px 0;">' + formatInlineMd(it) + '</li>' }).join("") +
                     '</' + tag + '>')
            listItems = []
            listType = ""
        }
        function flushAll() {
            flushPara()
            flushQuote()
            flushList()
        }

        for (let i = 0; i < lines.length; i++) {
            const line = lines[i]
            if (/^\s*```/.test(line)) {
                if (inCode) {
                    out.push('<pre style="margin:10px 0;padding:10px 14px;background-color:' + codeBg + ';font-family:monospace;font-size:' + Math.max(12, baseSize - 2) + 'px;white-space:pre-wrap;">' + escapeHtml(codeBuf.join("\n")) + '</pre>')
                    codeBuf = []
                    inCode = false
                } else {
                    flushAll()
                    inCode = true
                }
                continue
            }
            if (inCode) {
                codeBuf.push(line)
                continue
            }
            if (!line.trim()) {
                flushAll()
                continue
            }
            const hm = line.match(/^\s*(#{1,4})\s+(.+?)\s*$/)
            if (hm) {
                flushAll()
                const lvl = hm[1].length
                const sz = lvl === 1 ? baseSize + 6 : (lvl === 2 ? baseSize + 4 : (lvl === 3 ? baseSize + 2 : baseSize + 1))
                const col = lvl <= 2 ? hCol : accentCol
                const mt = out.length === 0 ? 2 : (lvl <= 2 ? 18 : 15)
                out.push('<h' + lvl + ' style="margin:' + mt + 'px 0 7px 0;font-size:' + sz + 'px;font-weight:700;color:' + col + ';line-height:135%;">' + formatInlineMd(hm[2]) + '</h' + lvl + '>')
                continue
            }
            if (/^\s*([-*_])\s*\1\s*\1[\s\-*_]*$/.test(line)) {
                flushAll()
                out.push('<hr style="border:none;border-top:1px solid ' + hrCol + ';margin:14px 0;"/>')
                continue
            }
            const qm = line.match(/^\s*>\s?(.*)$/)
            if (qm) {
                flushPara()
                flushList()
                quoteBuf.push(qm[1])
                continue
            }
            const ulm = line.match(/^\s*[-*•]\s+(.+)$/)
            if (ulm) {
                flushPara()
                flushQuote()
                if (listType && listType !== "ul") flushList()
                listType = "ul"
                listItems.push(ulm[1])
                continue
            }
            const olm = line.match(/^\s*\d+[.)、]\s+(.+)$/)
            if (olm) {
                flushPara()
                flushQuote()
                if (listType && listType !== "ol") flushList()
                listType = "ol"
                listItems.push(olm[1])
                continue
            }
            flushQuote()
            flushList()
            paraBuf.push(line)
        }
        if (inCode && codeBuf.length) {
            out.push('<pre style="margin:10px 0;padding:10px 14px;background-color:' + codeBg + ';font-family:monospace;font-size:' + Math.max(12, baseSize - 2) + 'px;white-space:pre-wrap;">' + escapeHtml(codeBuf.join("\n")) + '</pre>')
        }
        flushAll()
        return out.join("")
    }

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

    function activeSessionTitle() {
        const list = searchModel.sessions || []
        for (let i = 0; i < list.length; i++) {
            if (list[i].id === searchModel.currentSessionId)
                return list[i].last_question || list[i].question || "未命名会话"
        }
        return searchModel.activeTurn.question || (searchModel.currentSessionId.length > 0 ? ("会话 " + searchModel.currentSessionId.slice(0, 8)) : "新研究对话")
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
        anchors.leftMargin: 24
        anchors.rightMargin: 22
        anchors.topMargin: 16
        anchors.bottomMargin: 16
        spacing: 16

        // Left: Research sessions glass sidebar
        GlassCard {
            Layout.preferredWidth: 264
            Layout.fillHeight: true
            cardRadius: 20

            ColumnLayout {
                anchors.fill: parent
                spacing: 0

                RowLayout {
                    Layout.fillWidth: true
                    Layout.leftMargin: 15
                    Layout.rightMargin: 13
                    Layout.topMargin: 14
                    Layout.bottomMargin: 10
                    spacing: 8

                    Label {
                        text: "研究会话"
                        font.pixelSize: theme.fontSize + 1
                        font.weight: Font.Bold
                        color: theme.foreground
                    }
                    GlassChip {
                        text: String(searchModel.sessions.length)
                        variant: "accent"
                        chipHeight: 20
                    }
                    Item { Layout.fillWidth: true }
                    PillButton {
                        text: "新提问"
                        iconName: "plus"
                        variant: "primary"
                        compact: true
                        horizontalPadding: 11
                        onClicked: {
                            searchModel.newSession()
                            askInput.forceActiveFocus()
                        }
                    }
                }

                // Pill search filter
                Rectangle {
                    Layout.fillWidth: true
                    Layout.leftMargin: 13
                    Layout.rightMargin: 13
                    Layout.bottomMargin: 10
                    Layout.preferredHeight: 34
                    radius: 17
                    color: theme.light ? Qt.rgba(1, 0.992, 0.980, 0.74) : Qt.rgba(theme.surfaceAlt.r, theme.surfaceAlt.g, theme.surfaceAlt.b, 0.65)
                    border.width: 1
                    border.color: sessFilterInput.activeFocus
                                  ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.45)
                                  : Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.09 : 0.16)

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 11
                        anchors.rightMargin: 10
                        spacing: 7
                        AppIcon { name: "search"; iconSize: 14; iconColor: theme.muted }
                        TextInput {
                            id: sessFilterInput
                            Layout.fillWidth: true
                            color: theme.foreground
                            font.pixelSize: Math.max(10, theme.fontSize - 2)
                            clip: true
                            selectByMouse: true
                            text: searchModel.sessionQuery
                            onTextChanged: searchModel.sessionQuery = text
                            Label {
                                visible: !parent.text.length && !parent.activeFocus
                                anchors.verticalCenter: parent.verticalCenter
                                text: "筛选历史会话…"
                                color: theme.muted
                                font.pixelSize: parent.font.pixelSize
                            }
                        }
                    }
                }

                ListView {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.leftMargin: 10
                    Layout.rightMargin: 10
                    Layout.bottomMargin: 8
                    clip: true
                    spacing: 4
                    model: searchModel.filteredSessions
                    ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                    delegate: Rectangle {
                        required property var modelData
                        readonly property bool sel: modelData.id === searchModel.currentSessionId
                        width: ListView.view.width
                        height: sCol.implicitHeight + 20
                        radius: 13
                        border.width: 1
                        border.color: sel
                                      ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.28)
                                      : (sMa.containsMouse
                                         ? (theme.light ? Qt.rgba(1, 1, 1, 0.85) : Qt.rgba(1, 1, 1, 0.12))
                                         : "transparent")
                        gradient: sel ? sessSelGrad : null
                        color: sel ? "transparent"
                                   : (sMa.containsMouse
                                      ? (theme.light ? Qt.rgba(1, 0.992, 0.980, 0.62) : Qt.rgba(theme.surfaceAlt.r, theme.surfaceAlt.g, theme.surfaceAlt.b, 0.50))
                                      : "transparent")

                        Gradient {
                            id: sessSelGrad
                            orientation: Gradient.Horizontal
                            GradientStop { position: 0.0; color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.17 : 0.24) }
                            GradientStop { position: 1.0; color: Qt.rgba(theme.surface.r, theme.surface.g, theme.surface.b, theme.light ? 0.78 : 0.55) }
                        }

                        Rectangle {
                            visible: sel
                            anchors.left: parent.left
                            anchors.top: parent.top
                            anchors.bottom: parent.bottom
                            anchors.topMargin: 12
                            anchors.bottomMargin: 12
                            width: 3
                            radius: 2
                            color: theme.accent
                        }

                        ColumnLayout {
                            id: sCol
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.leftMargin: 14
                            anchors.rightMargin: 28
                            spacing: 4

                            Label {
                                text: modelData.last_question || modelData.question || "未命名会话"
                                font.pixelSize: Math.max(11, theme.fontSize - 1)
                                font.weight: Font.DemiBold
                                color: sel ? (theme.light ? Qt.darker(theme.accent, 1.45) : theme.foreground) : theme.foreground
                                elide: Text.ElideRight
                                maximumLineCount: 2
                                wrapMode: Text.Wrap
                                Layout.fillWidth: true
                            }
                            Label {
                                text: (modelData.turns || 1) + " 轮"
                                      + ((modelData.answer_state || "").length > 0 ? (" · " + modelData.answer_state) : "")
                                font.pixelSize: Math.max(9, theme.fontSize - 3)
                                color: theme.muted
                            }
                        }

                        Rectangle {
                            visible: sMa.containsMouse || sel
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.rightMargin: 7
                            anchors.topMargin: 7
                            width: 22
                            height: 22
                            radius: 11
                            color: delMa.containsMouse
                                   ? Qt.rgba(theme.danger.r, theme.danger.g, theme.danger.b, 0.14)
                                   : (theme.light ? Qt.rgba(1, 0.992, 0.980, 0.90) : Qt.rgba(theme.surface.r, theme.surface.g, theme.surface.b, 0.85))
                            border.width: 1
                            border.color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.10)

                            AppIcon {
                                anchors.centerIn: parent
                                name: "close"
                                iconSize: 11
                                strokeWidth: 2
                                iconColor: delMa.containsMouse ? theme.danger : theme.muted
                            }
                            MouseArea {
                                id: delMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: searchModel.deleteSession(modelData.id || "")
                            }
                        }

                        MouseArea {
                            id: sMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            z: -1
                            onClicked: searchModel.loadSession(modelData.id || "")
                        }
                    }
                }

                Label {
                    Layout.alignment: Qt.AlignHCenter
                    Layout.topMargin: 10
                    Layout.bottomMargin: 20
                    visible: searchModel.filteredSessions.length === 0
                    text: "暂无会话记录"
                    font.pixelSize: Math.max(11, theme.fontSize - 2)
                    color: theme.muted
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 1
                    color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.08 : 0.14)
                }

                RowLayout {
                    Layout.fillWidth: true
                    Layout.leftMargin: 15
                    Layout.rightMargin: 15
                    Layout.topMargin: 10
                    Layout.bottomMargin: 12
                    spacing: 7
                    Rectangle {
                        width: 6
                        height: 6
                        radius: 3
                        color: theme.light ? "#2f9d7e" : theme.success
                    }
                    Label {
                        text: "本地检索 · 回答带逐字引证"
                        font.pixelSize: Math.max(9, theme.fontSize - 3)
                        color: theme.muted
                    }
                }
            }
        }

        // Right: Q&A glass workspace (classic web trajectory removed)
        ColumnLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 12

            // Header glass bar: session title + full thinking depth selector + export
            GlassCard {
                Layout.fillWidth: true
                Layout.preferredHeight: 48
                cardRadius: 16

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 16
                    anchors.rightMargin: 10
                    spacing: 9

                    Label {
                        text: root.activeSessionTitle()
                        font.pixelSize: Math.max(11, theme.fontSize - 1)
                        font.weight: Font.DemiBold
                        color: theme.foreground
                        elide: Text.ElideRight
                        Layout.fillWidth: true
                    }

                    Rectangle {
                        visible: searchModel.turns.length > 0
                        implicitWidth: turnMetaLbl.implicitWidth + 16
                        implicitHeight: 22
                        radius: 11
                        color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.06 : 0.12)
                        Label {
                            id: turnMetaLbl
                            anchors.centerIn: parent
                            text: searchModel.turns.length + " 轮"
                            font.pixelSize: Math.max(10, theme.fontSize - 3)
                            color: theme.muted
                        }
                    }

                    Rectangle {
                        Layout.preferredWidth: 1
                        Layout.preferredHeight: 18
                        color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.12)
                    }

                    Label {
                        text: "思考深度"
                        color: theme.muted
                        font.pixelSize: Math.max(10, theme.fontSize - 2)
                    }

                    GlassComboBox {
                        id: thinkCombo
                        implicitWidth: 108
                        model: root.thinkingLevels
                        currentIndex: Math.max(0, model.indexOf(searchModel.thinkingLevel))
                        onActivated: searchModel.thinkingLevel = currentText
                    }

                    TypographyPopover {}

                    PillButton {
                        visible: searchModel.currentSessionId.length > 0
                        text: "导出"
                        iconName: "export"
                        compact: true
                        variant: "ghost"
                        onClicked: searchModel.exportCurrentSession()
                    }
                }
            }

            // Scrollable Q&A column
            Flickable {
                Layout.fillWidth: true
                Layout.fillHeight: true
                contentWidth: width
                contentHeight: ansCol.implicitHeight + 36
                clip: true
                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                ColumnLayout {
                    id: ansCol
                    width: Math.min(parent.width - 16, 880)
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.top: parent.top
                    anchors.topMargin: 2
                    spacing: 14

                    // Turn switcher pills
                    RowLayout {
                        visible: searchModel.turns.length > 1
                        Layout.fillWidth: true
                        spacing: 6

                        Repeater {
                            model: searchModel.turns
                            delegate: PillButton {
                                required property int index
                                required property var modelData
                                readonly property bool active: index === searchModel.selectedTurnIndex
                                compact: true
                                implicitHeight: 28
                                horizontalPadding: 13
                                text: "第 " + (modelData.n || (index + 1)) + " 轮"
                                variant: active ? "primary" : "ghost"
                                onClicked: searchModel.selectedTurnIndex = index
                            }
                        }
                        Item { Layout.fillWidth: true }
                        Label {
                            visible: searchModel.currentSessionId.length > 0
                            text: "会话 " + searchModel.currentSessionId.slice(0, 8)
                            font.family: "monospace"
                            font.pixelSize: Math.max(9, theme.fontSize - 3)
                            color: theme.muted
                        }
                    }

                    // Empty welcome state
                    GlassCard {
                        visible: searchModel.turns.length === 0 && !searchModel.running
                        Layout.fillWidth: true
                        Layout.topMargin: 48
                        implicitHeight: welCol.implicitHeight + 68
                        cardRadius: 20

                        ColumnLayout {
                            id: welCol
                            anchors.centerIn: parent
                            width: Math.min(parent.width - 48, 520)
                            spacing: 10

                            Rectangle {
                                Layout.alignment: Qt.AlignHCenter
                                width: 48
                                height: 48
                                radius: 24
                                color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.14)
                                AppIcon {
                                    anchors.centerIn: parent
                                    name: "sparkles"
                                    iconSize: 22
                                    iconColor: theme.light ? Qt.darker(theme.accent, 1.30) : theme.accent
                                }
                            }
                            Label {
                                text: "问一句，找到原文"
                                font.family: root.serif
                                font.pixelSize: theme.fontSize + 15
                                font.weight: Font.Bold
                                color: theme.foreground
                                Layout.alignment: Qt.AlignHCenter
                            }
                            Label {
                                text: "输入问题后自动检索相关书页，并生成带逐字引证的回答。"
                                color: theme.muted
                                font.pixelSize: theme.fontSize
                                horizontalAlignment: Text.AlignHCenter
                                wrapMode: Text.Wrap
                                Layout.fillWidth: true
                            }
                        }
                    }

                    // Question glass card
                    GlassCard {
                        visible: (searchModel.activeTurn.question || "").length > 0
                        Layout.fillWidth: true
                        implicitHeight: qCardCol.implicitHeight + 32
                        cardRadius: 18

                        Rectangle {
                            anchors.left: parent.left
                            anchors.top: parent.top
                            anchors.bottom: parent.bottom
                            anchors.topMargin: 14
                            anchors.bottomMargin: 14
                            width: 4
                            radius: 2
                            color: theme.accent
                        }

                        ColumnLayout {
                            id: qCardCol
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.leftMargin: 24
                            anchors.rightMargin: 22
                            spacing: 6

                            RowLayout {
                                spacing: 6
                                AppIcon { name: "chat"; iconSize: 12; iconColor: theme.muted }
                                Label {
                                    text: "你的提问"
                                    font.pixelSize: Math.max(10, theme.fontSize - 3)
                                    color: theme.muted
                                }
                            }

                            Label {
                                text: searchModel.activeTurn.question || ""
                                font.family: root.serif
                                font.pixelSize: theme.fontSize + 6
                                font.weight: Font.Bold
                                lineHeight: 1.55
                                color: theme.foreground
                                wrapMode: Text.Wrap
                                Layout.fillWidth: true
                            }
                        }
                    }

                    // 回答用书（普通模式）
                    GlassCard {
                        visible: !searchModel.relatedMode && searchModel.bookChoices.length >= 2
                        Layout.fillWidth: true
                        implicitHeight: booksCol.implicitHeight + 30
                        cardRadius: 18

                        ColumnLayout {
                            id: booksCol
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: 16
                            spacing: 11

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
                                    font.pixelSize: Math.max(10, theme.fontSize - 2)
                                }
                                Item { Layout.fillWidth: true }
                                PillButton {
                                    text: searchModel.chosenBookCount >= searchModel.bookChoices.length ? "清空" : "全选"
                                    compact: true
                                    variant: "ghost"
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
                                            Layout.preferredWidth: pickRow.implicitWidth + 22
                                            Layout.preferredHeight: 32
                                            radius: 16
                                            color: modelData.selected
                                                   ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.16 : 0.24)
                                                   : (theme.light ? Qt.rgba(1, 0.992, 0.980, 0.80) : Qt.rgba(theme.surfaceAlt.r, theme.surfaceAlt.g, theme.surfaceAlt.b, 0.65))
                                            border.color: modelData.selected
                                                          ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.44)
                                                          : Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.09 : 0.16)
                                            border.width: 1

                                            RowLayout {
                                                id: pickRow
                                                anchors.centerIn: parent
                                                spacing: 7
                                                Rectangle {
                                                    Layout.preferredWidth: 17
                                                    Layout.preferredHeight: 17
                                                    radius: 9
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
                                                    font.pixelSize: Math.max(11, theme.fontSize - 1)
                                                    font.weight: modelData.selected ? Font.DemiBold : Font.Normal
                                                    color: modelData.selected ? theme.foreground : theme.muted
                                                    elide: Text.ElideRight
                                                    Layout.maximumWidth: 220
                                                }
                                                GlassChip {
                                                    visible: modelData.role === "focus" || modelData.role === "top"
                                                    text: modelData.role === "focus" ? "指定" : "首选"
                                                    variant: modelData.role === "focus" ? "accent" : "rose"
                                                    chipHeight: 18
                                                    fontSize: 9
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
                                font.pixelSize: Math.max(10, theme.fontSize - 2)
                                lineHeight: 1.7
                                wrapMode: Text.Wrap
                            }

                            Rectangle {
                                visible: searchModel.booksStale
                                Layout.fillWidth: true
                                Layout.preferredHeight: 46
                                radius: 13
                                color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.12)
                                border.color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.35)
                                border.width: 1
                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 14
                                    anchors.rightMargin: 8
                                    spacing: 10
                                    Label {
                                        text: "当前回答按 " + searchModel.answerBookCount + " 本生成"
                                        color: theme.muted
                                        font.pixelSize: Math.max(10, theme.fontSize - 2)
                                        Layout.fillWidth: true
                                    }
                                    PillButton {
                                        text: "用这 " + searchModel.chosenBookCount + " 本重新回答"
                                        variant: "primary"
                                        compact: true
                                        onClicked: searchModel.reanswerWithChosen()
                                    }
                                }
                            }
                        }
                    }

                    // 跨书找相关（related 模式）
                    GlassCard {
                        visible: searchModel.relatedMode
                        Layout.fillWidth: true
                        implicitHeight: relCol.implicitHeight + 30
                        cardRadius: 18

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
                                GlassChip {
                                    text: "按相关性降序 · 按阈值筛选"
                                    variant: "accent"
                                    chipHeight: 22
                                }
                                Item { Layout.fillWidth: true }
                            }

                            Label {
                                text: searchModel.relatedExcludeText
                                color: theme.muted
                                font.pixelSize: Math.max(10, theme.fontSize - 2)
                            }

                            Rectangle {
                                Layout.fillWidth: true
                                radius: 13
                                color: theme.light ? Qt.rgba(1, 0.992, 0.980, 0.72) : Qt.rgba(theme.surfaceAlt.r, theme.surfaceAlt.g, theme.surfaceAlt.b, 0.60)
                                border.color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.08 : 0.14)
                                border.width: 1
                                implicitHeight: thrCol.implicitHeight + 22

                                ColumnLayout {
                                    id: thrCol
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.leftMargin: 16
                                    anchors.rightMargin: 16
                                    spacing: 8

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 12
                                        Label { text: "相关性阈值"; font.weight: Font.DemiBold; font.pixelSize: Math.max(11, theme.fontSize - 1); color: theme.foreground }
                                        Rectangle {
                                            id: thrSlider
                                            Layout.fillWidth: true
                                            Layout.preferredHeight: 26
                                            color: "transparent"
                                            readonly property int pct: Math.round(searchModel.relatedThreshold * 100)
                                            Rectangle {
                                                anchors.left: parent.left
                                                anchors.right: parent.right
                                                anchors.verticalCenter: parent.verticalCenter
                                                height: 4
                                                radius: 2
                                                color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.12)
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
                                                color: "#FFFFFF"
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
                                            font.weight: Font.Bold
                                            font.pixelSize: theme.fontSize
                                            color: theme.light ? Qt.darker(theme.accent, 1.30) : theme.accent
                                            Layout.preferredWidth: 56
                                            horizontalAlignment: Text.AlignRight
                                        }
                                    }

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 7
                                        Label { text: "常用预设"; color: theme.muted; font.pixelSize: Math.max(10, theme.fontSize - 2) }
                                        Repeater {
                                            model: [35, 45, 60, 75]
                                            delegate: PillButton {
                                                required property int modelData
                                                readonly property bool active: Math.round(searchModel.relatedThreshold * 100) === modelData
                                                compact: true
                                                implicitHeight: 26
                                                horizontalPadding: 11
                                                text: "≥ " + modelData + "%"
                                                variant: active ? "primary" : "soft"
                                                onClicked: searchModel.setRelatedThreshold(modelData)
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
                                lineHeight: 1.7
                                wrapMode: Text.Wrap
                            }

                            Rectangle {
                                visible: searchModel.relatedQualified.length === 0
                                         && (searchModel.relatedQualified.length + searchModel.relatedBelow.length) > 0
                                Layout.fillWidth: true
                                Layout.preferredHeight: 46
                                radius: 12
                                color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.10)
                                border.color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.30)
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
                                    PillButton {
                                        text: "调低阈值到 " + searchModel.relatedRecoveryPct + "%"
                                        variant: "primary"
                                        compact: true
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
                                    implicitHeight: relCardRow.implicitHeight + 24
                                    radius: 14
                                    color: theme.light ? Qt.rgba(1, 0.992, 0.980, 0.84) : Qt.rgba(theme.surface.r, theme.surface.g, theme.surface.b, 0.72)
                                    border.color: Boolean(modelData.picked) ? theme.accent : Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.10)
                                    border.width: Boolean(modelData.picked) ? 1.5 : 1

                                    RowLayout {
                                        id: relCardRow
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.top: parent.top
                                        anchors.margins: 13
                                        spacing: 12

                                        PillButton {
                                            compact: true
                                            implicitHeight: 26
                                            horizontalPadding: 11
                                            text: Boolean(modelData.picked) ? "✓ 已选" : "+ 纳入"
                                            variant: Boolean(modelData.picked) ? "primary" : "soft"
                                            onClicked: searchModel.toggleRelatedPick(modelData.book || "")
                                        }

                                        ColumnLayout {
                                            Layout.fillWidth: true
                                            spacing: 4
                                            RowLayout {
                                                Layout.fillWidth: true
                                                spacing: 8
                                                GlassChip { text: "#" + (index + 1); variant: "accent"; chipHeight: 20 }
                                                Label {
                                                    text: "《" + (modelData.title || "") + "》"
                                                    font.family: root.serif
                                                    font.weight: Font.Bold
                                                    font.pixelSize: theme.fontSize + 1
                                                    color: theme.foreground
                                                    elide: Text.ElideRight
                                                    Layout.maximumWidth: 380
                                                }
                                                Label {
                                                    text: (modelData.chapter || "") + (modelData.chapter ? " · " : "") + "L" + (modelData.line || 1)
                                                    color: theme.muted
                                                    font.pixelSize: Math.max(10, theme.fontSize - 3)
                                                    elide: Text.ElideRight
                                                }
                                            }
                                            Label {
                                                visible: (modelData.snippet || "").length > 0
                                                Layout.fillWidth: true
                                                text: modelData.snippet || ""
                                                font.family: root.serif
                                                color: theme.muted
                                                font.pixelSize: Math.max(11, theme.fontSize - 1)
                                                lineHeight: 1.75
                                                wrapMode: Text.Wrap
                                                maximumLineCount: 3
                                                elide: Text.ElideRight
                                            }
                                        }

                                        ColumnLayout {
                                            Layout.preferredWidth: 112
                                            spacing: 5
                                            Rectangle {
                                                Layout.fillWidth: true
                                                Layout.preferredHeight: 6
                                                radius: 3
                                                color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.10)
                                                Rectangle {
                                                    anchors.left: parent.left
                                                    anchors.top: parent.top
                                                    anchors.bottom: parent.bottom
                                                    width: parent.width * Math.min(1, Math.max(0, Number(modelData.relevance || 0)))
                                                    radius: 3
                                                    color: theme.accent
                                                }
                                            }
                                            Label {
                                                Layout.fillWidth: true
                                                text: Math.round(Number(modelData.relevance || 0) * 100) + "%"
                                                font.weight: Font.Bold
                                                font.pixelSize: Math.max(10, theme.fontSize - 2)
                                                color: theme.light ? Qt.darker(theme.accent, 1.30) : theme.accent
                                                horizontalAlignment: Text.AlignRight
                                            }
                                            Label {
                                                Layout.fillWidth: true
                                                text: "精读 ↗"
                                                font.weight: Font.DemiBold
                                                font.pixelSize: Math.max(10, theme.fontSize - 2)
                                                color: theme.light ? Qt.darker(theme.accent, 1.30) : theme.accent
                                                horizontalAlignment: Text.AlignRight
                                                MouseArea {
                                                    anchors.fill: parent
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
                                    }
                                    Label {
                                        text: "低于当前阈值（" + searchModel.relatedBelow.length + " 本不参与回答）"
                                        font.pixelSize: Math.max(10, theme.fontSize - 2)
                                        color: theme.muted
                                        Layout.fillWidth: true
                                    }
                                }
                                MouseArea {
                                    anchors.fill: parent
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
                                    implicitHeight: belowRow.implicitHeight + 24
                                    radius: 14
                                    opacity: 0.66
                                    color: theme.light ? Qt.rgba(1, 0.992, 0.980, 0.72) : Qt.rgba(theme.surface.r, theme.surface.g, theme.surface.b, 0.55)
                                    border.color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.10)
                                    border.width: 1

                                    RowLayout {
                                        id: belowRow
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.top: parent.top
                                        anchors.margins: 13
                                        spacing: 12

                                        GlassChip { text: "#" + (searchModel.relatedQualified.length + index + 1); variant: "neutral"; chipHeight: 20 }

                                        ColumnLayout {
                                            Layout.fillWidth: true
                                            spacing: 3
                                            RowLayout {
                                                Layout.fillWidth: true
                                                spacing: 8
                                                Label {
                                                    text: "《" + (modelData.title || "") + "》"
                                                    font.family: root.serif
                                                    font.weight: Font.Bold
                                                    font.pixelSize: theme.fontSize + 1
                                                    color: theme.foreground
                                                    elide: Text.ElideRight
                                                }
                                                Label {
                                                    text: (modelData.chapter || "") + (modelData.chapter ? " · " : "") + "L" + (modelData.line || 1)
                                                    color: theme.muted
                                                    font.pixelSize: Math.max(10, theme.fontSize - 3)
                                                }
                                            }
                                            Label {
                                                visible: (modelData.snippet || "").length > 0
                                                Layout.fillWidth: true
                                                text: modelData.snippet || ""
                                                font.family: root.serif
                                                color: theme.muted
                                                font.pixelSize: Math.max(11, theme.fontSize - 1)
                                                wrapMode: Text.Wrap
                                                maximumLineCount: 2
                                                elide: Text.ElideRight
                                            }
                                        }

                                        ColumnLayout {
                                            Layout.preferredWidth: 84
                                            spacing: 4
                                            Label {
                                                Layout.fillWidth: true
                                                text: Math.round(Number(modelData.relevance || 0) * 100) + "%"
                                                font.weight: Font.DemiBold
                                                color: theme.muted
                                                horizontalAlignment: Text.AlignRight
                                            }
                                            Label {
                                                Layout.fillWidth: true
                                                text: "精读 ↗"
                                                font.pixelSize: Math.max(10, theme.fontSize - 2)
                                                color: theme.light ? Qt.darker(theme.accent, 1.30) : theme.accent
                                                horizontalAlignment: Text.AlignRight
                                                MouseArea {
                                                    anchors.fill: parent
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
                                radius: 13
                                color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.12)
                                border.color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.35)
                                border.width: 1
                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 14
                                    anchors.rightMargin: 8
                                    spacing: 10
                                    Label {
                                        text: "当前回答按 " + searchModel.answerBookCount + " 本生成"
                                        color: theme.muted
                                        font.pixelSize: Math.max(10, theme.fontSize - 2)
                                        Layout.fillWidth: true
                                    }
                                    PillButton {
                                        text: "用这 " + searchModel.relatedChosenCount + " 本重新回答"
                                        variant: "primary"
                                        compact: true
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
                        spacing: 9
                        BusyIndicator {
                            visible: searchModel.running || searchModel.streaming
                            running: visible
                            Layout.preferredWidth: 18
                            Layout.preferredHeight: 18
                            Material.accent: theme.accent
                        }
                        Label {
                            text: searchModel.streamStatus
                            font.pixelSize: Math.max(11, theme.fontSize - 2)
                            color: theme.light ? Qt.darker(theme.accent, 1.30) : theme.accent
                            Layout.fillWidth: true
                        }
                        PillButton {
                            visible: searchModel.streaming
                            text: "暂停"
                            compact: true
                            variant: "soft"
                            onClicked: searchModel.pauseAnswer()
                        }
                        PillButton {
                            visible: !searchModel.streaming && Boolean(searchModel.activeTurn.question)
                            text: "重新回答"
                            compact: true
                            variant: "ghost"
                            onClicked: searchModel.answerActiveTurn(true, false)
                        }
                    }

                    // Answer glass card
                    GlassCard {
                        visible: searchModel.activeAnswerText.length > 0
                        Layout.fillWidth: true
                        implicitHeight: ansInner.implicitHeight + 36
                        cardRadius: 20

                        SoftGlow {
                            anchors.fill: parent
                            glowColor: theme.accent
                            glowAlpha: theme.light ? 0.13 : 0.16
                            centerX: 0.90
                            centerY: -0.08
                            radiusPx: 240
                        }

                        ColumnLayout {
                            id: ansInner
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.leftMargin: 24
                            anchors.rightMargin: 24
                            anchors.topMargin: 20
                            spacing: 13

                            TextEdit {
                                Layout.fillWidth: true
                                readOnly: true
                                selectByMouse: true
                                textFormat: TextEdit.RichText
                                wrapMode: TextEdit.Wrap
                                padding: 0
                                text: root.markdownToHtml(searchModel.activeAnswerText)
                                font.family: backend.readerFontFamily
                                font.pixelSize: backend.readerFontSize
                                color: theme.foreground
                                selectionColor: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.28)
                                selectedTextColor: theme.foreground
                            }

                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 1
                                color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.08 : 0.14)
                            }

                            Flow {
                                Layout.fillWidth: true
                                spacing: 7
                                GlassChip {
                                    visible: searchModel.answerBookCount > 0
                                    text: "按 " + searchModel.answerBookCount + " 本书生成"
                                    variant: "accent"
                                    chipHeight: 22
                                }
                                GlassChip {
                                    visible: searchModel.activeCitations.length > 0
                                    text: searchModel.activeCitations.length + " 条逐字引证"
                                    variant: "neutral"
                                    chipHeight: 22
                                }
                                GlassChip {
                                    text: "思考 " + searchModel.thinkingLevel
                                    variant: "neutral"
                                    chipHeight: 22
                                }
                            }
                        }
                    }

                    // Verbatim citations
                    ColumnLayout {
                        visible: searchModel.activeCitations.length > 0
                        Layout.fillWidth: true
                        spacing: 9

                        RowLayout {
                            spacing: 8
                            Label {
                                text: "原文引证（点击直达伴读）"
                                font.pixelSize: theme.fontSize
                                font.weight: Font.Bold
                                color: theme.foreground
                            }
                            GlassChip {
                                text: searchModel.activeCitations.length + " 条"
                                variant: "accent"
                                chipHeight: 20
                            }
                        }

                        Repeater {
                            model: searchModel.activeCitations
                            delegate: GlassCard {
                                required property var modelData
                                Layout.fillWidth: true
                                implicitHeight: citeRow.implicitHeight + 26
                                cardRadius: 16
                                hovered: ciMa.containsMouse

                                RowLayout {
                                    id: citeRow
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.leftMargin: 16
                                    anchors.rightMargin: 16
                                    spacing: 13

                                    Rectangle {
                                        Layout.alignment: Qt.AlignTop
                                        Layout.topMargin: 2
                                        width: Math.min(bkLbl.implicitWidth + 20, 190)
                                        height: bkLbl.implicitHeight + 10
                                        radius: 9
                                        color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.13)
                                        border.color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.22)
                                        border.width: 1
                                        Label {
                                            id: bkLbl
                                            anchors.centerIn: parent
                                            width: parent.width - 14
                                            horizontalAlignment: Text.AlignHCenter
                                            text: "《" + (modelData.book_title || modelData.title || modelData.book || modelData.uid || "") + "》"
                                            font.family: root.serif
                                            font.pixelSize: Math.max(10, theme.fontSize - 2)
                                            font.weight: Font.DemiBold
                                            color: theme.light ? Qt.darker(theme.accent, 1.30) : theme.accent
                                            elide: Text.ElideRight
                                        }
                                    }

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 4
                                        Label {
                                            text: "「" + (modelData.quote || "") + "」"
                                            font.family: root.serif
                                            font.pixelSize: theme.fontSize
                                            lineHeight: 1.85
                                            color: theme.foreground
                                            wrapMode: Text.Wrap
                                            Layout.fillWidth: true
                                        }
                                        Label {
                                            visible: ((modelData.chapter || "") + (modelData.path || "")).length > 0
                                            text: modelData.chapter ? (modelData.chapter + (modelData.line ? " · L" + modelData.line : "")) : (modelData.path || "")
                                            font.pixelSize: Math.max(10, theme.fontSize - 3)
                                            color: theme.muted
                                            elide: Text.ElideRight
                                            Layout.fillWidth: true
                                        }
                                    }

                                    ColumnLayout {
                                        Layout.alignment: Qt.AlignTop
                                        spacing: 4
                                        Label {
                                            text: "直达伴读 ↗"
                                            font.pixelSize: Math.max(10, theme.fontSize - 2)
                                            font.weight: Font.DemiBold
                                            color: theme.light ? Qt.darker(theme.accent, 1.30) : theme.accent
                                            Layout.alignment: Qt.AlignRight
                                        }
                                        PillButton {
                                            visible: !searchModel.relatedMode && !searchModel.running && !searchModel.streaming
                                            text: "跨书找相关 ↗"
                                            compact: true
                                            implicitHeight: 24
                                            horizontalPadding: 9
                                            fontSize: 10
                                            variant: "soft"
                                            Layout.alignment: Qt.AlignRight
                                            onClicked: searchModel.startRelated(modelData)
                                        }
                                    }
                                }

                                MouseArea {
                                    id: ciMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    z: -1
                                    onClicked: searchModel.openCitation(modelData)
                                }
                            }
                        }
                    }
                }
            }

            // Book scope chip when launched from ReadingSpine
            RowLayout {
                visible: searchModel.scopedBookUid.length > 0
                Layout.fillWidth: true
                spacing: 8

                Rectangle {
                    implicitWidth: scopeRow.implicitWidth + 18
                    implicitHeight: 26
                    radius: 13
                    color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.14 : 0.22)
                    border.width: 1
                    border.color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.36)

                    RowLayout {
                        id: scopeRow
                        anchors.centerIn: parent
                        spacing: 6
                        Label {
                            text: "限定本书：《" + (searchModel.scopedBookTitle || searchModel.scopedBookUid) + "》"
                            font.pixelSize: Math.max(10, theme.fontSize - 2)
                            font.weight: Font.DemiBold
                            color: theme.light ? Qt.darker(theme.accent, 1.32) : theme.accent
                        }
                        Label {
                            text: "×"
                            font.pixelSize: Math.max(11, theme.fontSize - 1)
                            font.weight: Font.Bold
                            color: theme.light ? Qt.darker(theme.accent, 1.32) : theme.accent
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: searchModel.clearBookScope()
                    }
                }
                Item { Layout.fillWidth: true }
            }

            // Floating glass composer bar
            GlassCard {
                Layout.fillWidth: true
                Layout.preferredHeight: 56
                cardRadius: 18

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 14
                    anchors.rightMargin: 9
                    spacing: 11

                    Rectangle {
                        width: 28
                        height: 28
                        radius: 14
                        color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.16)
                        AppIcon {
                            anchors.centerIn: parent
                            name: "sparkles"
                            iconSize: 14
                            iconColor: theme.light ? Qt.darker(theme.accent, 1.30) : theme.accent
                        }
                    }

                    TextInput {
                        id: askInput
                        Layout.fillWidth: true
                        color: theme.foreground
                        font.pixelSize: theme.fontSize
                        clip: true
                        selectByMouse: true
                        onAccepted: {
                            if (text.trim().length > 0 && !searchModel.running) {
                                searchModel.ask(text.trim())
                                text = ""
                            }
                        }
                        Label {
                            visible: !parent.text.length && !parent.activeFocus
                            anchors.verticalCenter: parent.verticalCenter
                            text: "继续追问（回车发送，例如：礼治和法治的区别在哪）…"
                            color: theme.muted
                            font.pixelSize: parent.font.pixelSize
                        }
                    }

                    PillButton {
                        text: searchModel.running ? "检索中…" : "提问"
                        variant: "primary"
                        implicitHeight: 38
                        horizontalPadding: 22
                        enabled: !searchModel.running && askInput.text.trim().length > 0
                        onClicked: {
                            searchModel.ask(askInput.text.trim())
                            askInput.text = ""
                        }
                    }
                }
            }
        }
    }
}
