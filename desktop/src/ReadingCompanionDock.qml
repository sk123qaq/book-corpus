import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

GlassCard {
    id: dock
    cardRadius: 18

    property string stage: "during"
    property int duringNoteIdx: 0
    property var revealedHints: ({})
    property bool scopeExpanded: false
    property bool quiet: false
    property bool followScroll: true
    property string focusedTerm: ""

    signal focusBlockRequested(string blockId, string quoteText)

    function focusAskInput() {
        askInput.forceActiveFocus()
    }

    function setAskText(txt) {
        askInput.text = String(txt || "")
    }

    function onActiveBlock(bid) {
        if (stage !== "during" || !followScroll || !bid) return
        const idx = readingModel.noteIndexForBlock(String(bid))
        if (idx >= 0 && idx < duringNotes.length && idx !== duringNoteIdx)
            duringNoteIdx = idx
    }

    function jumpToStation(idx) {
        if (idx < 0 || idx >= duringNotes.length) return
        followScroll = false
        followResumeTimer.restart()
        duringNoteIdx = idx
        const n = duringNotes[idx]
        const bids = listOf(n && n.block_ids)
        if (bids.length > 0)
            focusBlockRequested(String(bids[0]), "")
    }

    function toolMetaLine() {
        const parts = []
        if (dock.toolRes.cached) parts.push("命中全章缓存")
        if (dock.toolRes.model) parts.push(String(dock.toolRes.model))
        if (Number(dock.toolRes.tokens || 0) > 0) parts.push(Number(dock.toolRes.tokens) + " tokens")
        if (Number(dock.toolRes.elapsed_ms || 0) > 0) parts.push((Number(dock.toolRes.elapsed_ms) / 1000).toFixed(1) + "s")
        return parts.join(" · ")
    }

    Timer {
        id: followResumeTimer
        interval: 1200
        repeat: false
        onTriggered: dock.followScroll = true
    }

    function escapeHtml(t) {
        return String(t || "").replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
    }

    function formatInlineMd(t) {
        let s = escapeHtml(t)
        s = s.replace(/`([^`]+)`/g, '<code style="font-family:monospace;background-color:' + (theme.light ? '#efe9dc' : '#2d3139') + ';">$1</code>')
        s = s.replace(/\*\*([^*]+)\*\*/g, '<b>$1</b>')
        s = s.replace(/\*([^*]+)\*/g, '<i>$1</i>')
        return s
    }

    function markdownToHtml(md, basePx) {
        const lines = String(md || "").replace(/\r\n/g, "\n").split("\n")
        const sz = basePx || dock.bodySize
        const lhPct = Math.round(dock.bodyLineHeight * 100)
        const hCol = String(theme.foreground)
        const accentCol = String(dock.kickerColor)
        const qBg = theme.light ? "#f5f0e5" : "#262a33"
        const codeBg = theme.light ? "#f2ece0" : "#22262e"
        const out = []
        let paraBuf = []
        let quoteBuf = []
        let listItems = []
        let listType = ""
        let inCode = false
        let codeBuf = []

        function flushPara() {
            if (!paraBuf.length) return
            out.push('<p style="margin:0 0 9px 0;line-height:' + lhPct + '%;">' + formatInlineMd(paraBuf.join(" ")) + '</p>')
            paraBuf = []
        }
        function flushQuote() {
            if (!quoteBuf.length) return
            out.push('<p style="margin:6px 0 9px 0;padding:6px 12px;background-color:' + qBg + ';border-left:3px solid ' + accentCol + ';line-height:' + lhPct + '%;">' + formatInlineMd(quoteBuf.join("<br>")) + '</p>')
            quoteBuf = []
        }
        function flushList() {
            if (!listItems.length) return
            const tag = listType === "ol" ? "ol" : "ul"
            out.push('<' + tag + ' style="margin:4px 0 10px 18px;padding:0;">' + listItems.map(function(x) { return '<li style="margin:2px 0;line-height:' + lhPct + '%;">' + formatInlineMd(x) + '</li>' }).join("") + '</' + tag + '>')
            listItems = []
            listType = ""
        }
        function flushAll() { flushPara(); flushQuote(); flushList() }

        for (let i = 0; i < lines.length; i++) {
            const line = lines[i]
            if (/^\s*```/.test(line)) {
                flushAll()
                if (inCode) {
                    out.push('<pre style="margin:8px 0;padding:8px 12px;background-color:' + codeBg + ';font-family:monospace;font-size:' + Math.max(12, sz - 2) + 'px;white-space:pre-wrap;">' + escapeHtml(codeBuf.join("\n")) + '</pre>')
                    codeBuf = []
                    inCode = false
                } else {
                    inCode = true
                }
                continue
            }
            if (inCode) { codeBuf.push(line); continue }
            if (!line.trim()) { flushAll(); continue }
            const hm = line.match(/^\s*(#{1,4})\s+(.+?)\s*$/)
            if (hm) {
                flushAll()
                const lvl = hm[1].length
                const hsz = lvl === 1 ? sz + 4 : (lvl === 2 ? sz + 3 : (lvl === 3 ? sz + 2 : sz + 1))
                out.push('<h' + lvl + ' style="margin:12px 0 5px 0;font-size:' + hsz + 'px;font-weight:700;color:' + (lvl <= 2 ? hCol : accentCol) + ';line-height:135%;">' + formatInlineMd(hm[2]) + '</h' + lvl + '>')
                continue
            }
            const qm = line.match(/^\s*>\s?(.*)$/)
            if (qm) { flushPara(); flushList(); quoteBuf.push(qm[1]); continue }
            const ulm = line.match(/^\s*[-*•]\s+(.+)$/)
            if (ulm) { flushPara(); flushQuote(); if (listType && listType !== "ul") flushList(); listType = "ul"; listItems.push(ulm[1]); continue }
            const olm = line.match(/^\s*\d+[.)、]\s+(.+)$/)
            if (olm) { flushPara(); flushQuote(); if (listType && listType !== "ol") flushList(); listType = "ol"; listItems.push(olm[1]); continue }
            flushQuote(); flushList(); paraBuf.push(line)
        }
        if (inCode && codeBuf.length) {
            out.push('<pre style="margin:8px 0;padding:8px 12px;background-color:' + codeBg + ';font-family:monospace;font-size:' + Math.max(12, sz - 2) + 'px;white-space:pre-wrap;">' + escapeHtml(codeBuf.join("\n")) + '</pre>')
        }
        flushAll()
        return out.join("")
    }

    readonly property string serif: "Noto Serif CJK SC"
    readonly property string bodyFont: backend.readerFontFamily
    readonly property int bodySize: Math.max(14, backend.readerFontSize - 1)
    readonly property int subSize: Math.max(13, backend.readerFontSize - 2)
    readonly property int metaSize: Math.max(11, theme.fontSize - 2)
    readonly property real bodyLineHeight: Math.max(1.60, backend.readerLineHeight - 0.15)
    readonly property color subTextColor: theme.light ? Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.88)
                                                      : Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.90)
    readonly property var doc: (readingModel.effectiveCompanionDoc && typeof readingModel.effectiveCompanionDoc === "object")
                               ? readingModel.effectiveCompanionDoc : ({})
    readonly property var prof: (readingModel.effectiveProfile && typeof readingModel.effectiveProfile === "object")
                                ? readingModel.effectiveProfile : ({})
    readonly property bool hasCurated: readingModel.hasCuratedCompanion
    readonly property bool hasCompanion: Object.keys(doc).length > 0
    readonly property var pre: doc.pre || ({})
    readonly property var duringObj: doc.during || ({})
    readonly property var duringNotes: listOf(duringObj.notes)
    readonly property int clampedNoteIdx: duringNotes.length > 0
                                          ? Math.max(0, Math.min(duringNotes.length - 1, duringNoteIdx))
                                          : 0
    readonly property var curNote: duringNotes.length > 0 ? duringNotes[clampedNoteIdx] : ({})
    readonly property var post: doc.post || ({})
    readonly property var postTools: listOf(readingModel.postTools)
    readonly property var toolRes: (readingModel.toolResult && typeof readingModel.toolResult === "object")
                                   ? readingModel.toolResult : ({})
    readonly property var toolFig: (toolRes.figure && typeof toolRes.figure === "object") ? toolRes.figure : null
    readonly property var toolFigData: (toolFig && toolFig.data && typeof toolFig.data === "object") ? toolFig.data : ({})
    readonly property bool toolNotApplicable: String(toolFigData.mode || "") === "not_applicable"
    readonly property string toolSvgRaw: extractSvg(toolRes.diagram_html)
    readonly property string toolMarkdown: cleanMarkdown(toolRes.content)
    readonly property var toolSources: listOf(toolRes.sources)
    readonly property var toolRecallMeta: (toolRes.recall_meta && typeof toolRes.recall_meta === "object")
                                          ? toolRes.recall_meta : null
    readonly property bool suppressSummary: toolFig !== null
                                            && readingModel.isRedundantSummary(toolMarkdown, String(toolFig.reading_note || ""))
    readonly property string toolMetaText: toolMetaLine()

    readonly property color subBg: theme.light ? Qt.rgba(1, 0.992, 0.980, 0.76)
                                               : Qt.rgba(theme.surfaceAlt.r, theme.surfaceAlt.g, theme.surfaceAlt.b, 0.66)
    readonly property color subBorder: theme.light ? Qt.rgba(1, 1, 1, 0.92) : Qt.rgba(1, 1, 1, 0.12)
    readonly property color kickerColor: theme.light ? Qt.darker(theme.accent, 1.32) : theme.accent
    readonly property color warnBg: theme.light ? Qt.rgba(0.96, 0.87, 0.66, 0.34)
                                                : Qt.rgba(0.75, 0.56, 0.22, 0.18)
    readonly property color warnBorder: theme.light ? Qt.rgba(0.72, 0.50, 0.12, 0.28)
                                                    : Qt.rgba(0.90, 0.68, 0.28, 0.34)
    readonly property color warnText: theme.light ? "#7a520e" : "#f0cb7e"

    // Safe list check for Qt 6 QML (QVariantList may fail Array.isArray)
    function listOf(v) {
        return (v && v.length !== undefined && typeof v !== "string") ? v : []
    }

    function extractSvg(html) {
        const s = String(html || "")
        const m = s.match(/<svg[\s\S]*?<\/svg>/i)
        return m ? m[0] : ""
    }

    function cleanMarkdown(text) {
        return String(text || "").replace(/<!--[\s\S]*?-->/g, "").trim()
    }

    function isHintOpen(idx) {
        return Boolean(revealedHints[String(idx)])
    }

    function toggleHint(idx) {
        const next = ({})
        const keys = Object.keys(revealedHints)
        for (let i = 0; i < keys.length; i++)
            next[keys[i]] = revealedHints[keys[i]]
        const k = String(idx)
        next[k] = !next[k]
        revealedHints = next
    }

    function parseToolKey(tk) {
        const s = String(tk || "")
        const idx = s.indexOf(":")
        if (idx < 0) return { kind: "extension", key: s }
        return { kind: s.slice(0, idx), key: s.slice(idx + 1) }
    }

    function preTermKeys() {
        const out = ({})
        const gl = listOf(pre.glossary)
        for (let i = 0; i < gl.length; i++) {
            const t = String((gl[i] && gl[i].term) || "").trim().toLowerCase()
            if (t) out[t] = true
        }
        return out
    }

    function noteVisibleTerms(note) {
        const terms = listOf(note && note.terms)
        const preKeys = preTermKeys()
        const out = []
        for (let i = 0; i < terms.length; i++) {
            const t = terms[i]
            if (!t || !t.key) continue
            const norm = String(t.key).trim().toLowerCase()
            if (norm && !preKeys[norm])
                out.push(t)
        }
        return out
    }

    function hasProp(obj, key) {
        return obj && Object.prototype.hasOwnProperty.call(obj, key)
    }

    function showTensions() {
        const ts = listOf(post.tensions)
        if (ts.length === 0) return false
        if (!hasProp(prof, "tensions_label")) return true
        return String(prof.tensions_label || "") !== ""
    }

    function showDebunked() {
        const ds = listOf(post.debunked)
        if (ds.length === 0) return false
        if (!hasProp(prof, "debunked_label")) return true
        return String(prof.debunked_label || "") !== ""
    }

    function showUncertain() {
        const us = listOf(post.uncertainties)
        if (us.length === 0) return false
        if (!hasProp(prof, "uncertain_label")) return true
        return String(prof.uncertain_label || "") !== ""
    }

    function evidenceMethod() {
        if (!prof.show_evidence_note || !post.evidence || typeof post.evidence !== "object")
            return ""
        return String(post.evidence.method || "").trim()
    }

    function evidenceLimits() {
        if (!prof.show_evidence_note || !post.evidence || typeof post.evidence !== "object")
            return []
        const raw = listOf(post.evidence.limits)
        const out = []
        for (let i = 0; i < raw.length; i++) {
            const s = String(raw[i] || "").trim()
            if (s) out.push(s)
        }
        return out
    }

    Connections {
        target: readingModel
        function onBookChanged() {
            dock.duringNoteIdx = 0
            dock.revealedHints = ({})
            dock.scopeExpanded = false
        }
        function onChapterChanged() {
            dock.duringNoteIdx = Math.min(dock.duringNoteIdx, Math.max(0, dock.duringNotes.length - 1))
        }
    }

    property string _lastUid: ""
    property int _lastChapter: 0
    onDocChanged: {
        if (_lastUid !== readingModel.selectedUid || _lastChapter !== readingModel.selectedChapterNum) {
            _lastUid = readingModel.selectedUid
            _lastChapter = readingModel.selectedChapterNum
            duringNoteIdx = 0
            revealedHints = ({})
            scopeExpanded = false
        }
    }

    // Sub-card helper component (strict distinct header row)
    component SubCard: Rectangle {
        property bool warn: false
        property bool danger: false
        default property alias content: inner.data
        Layout.fillWidth: true
        implicitHeight: inner.implicitHeight + 24
        radius: 14
        color: danger ? (theme.light ? Qt.rgba(0.86, 0.28, 0.24, 0.10) : Qt.rgba(0.86, 0.28, 0.24, 0.18))
               : (warn ? dock.warnBg : dock.subBg)
        border.width: 1
        border.color: danger ? Qt.rgba(0.82, 0.24, 0.22, 0.34)
                      : (warn ? dock.warnBorder : dock.subBorder)

        ColumnLayout {
            id: inner
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 12
            spacing: 7
        }
    }

    component SectionHead: RowLayout {
        property string title: ""
        property string badge: ""
        property string badgeVariant: "neutral"
        property bool warn: false
        Layout.fillWidth: true
        spacing: 8

        Label {
            text: parent.title
            Layout.fillWidth: true
            font.pixelSize: Math.max(12, dock.subSize)
            font.weight: Font.Bold
            color: parent.warn ? dock.warnText : dock.kickerColor
            elide: Text.ElideRight
        }
        GlassChip {
            visible: parent.badge.length > 0
            text: parent.badge
            variant: parent.badgeVariant
            chipHeight: 20
        }
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        Flickable {
            Layout.fillWidth: true
            Layout.fillHeight: true
            contentWidth: width
            contentHeight: dockCol.implicitHeight + 24
            clip: true
            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

            ColumnLayout {
                id: dockCol
                width: parent.width - 28
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.top: parent.top
                anchors.topMargin: 14
                spacing: 10

            // Header
            RowLayout {
                Layout.fillWidth: true
                spacing: 10
                Rectangle {
                    width: 30
                    height: 30
                    radius: 15
                    gradient: Gradient {
                        orientation: Gradient.Horizontal
                        GradientStop { position: 0.0; color: Qt.lighter(theme.accent, 1.06) }
                        GradientStop { position: 1.0; color: Qt.darker(theme.accent, 1.18) }
                    }
                    Label {
                        anchors.centerIn: parent
                        text: "伴"
                        font.family: dock.serif
                        font.pixelSize: theme.fontSize
                        font.weight: Font.Bold
                        color: theme.accentForeground
                    }
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 1
                    Label { text: "伴读坞"; font.weight: Font.Bold; color: theme.foreground }
                    Label {
                        text: (dock.prof.name || "本章") + " · 三态"
                        font.pixelSize: Math.max(9, theme.fontSize - 3)
                        color: theme.muted
                        elide: Text.ElideRight
                    }
                }
                PillButton {
                    text: "收起"
                    compact: true
                    variant: "ghost"
                    horizontalPadding: 11
                    onClicked: readingModel.companionPanelOpen = false
                }
            }

            // =================================================================
            // Mode A: Active Post-Tool Result View
            // =================================================================
            ColumnLayout {
                visible: readingModel.activeToolKey.length > 0
                Layout.fillWidth: true
                spacing: 10

                // Action bar
                SubCard {
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6
                        PillButton {
                            text: "← 返回三态伴读"
                            compact: true
                            variant: "ghost"
                            horizontalPadding: 9
                            implicitHeight: 26
                            onClicked: readingModel.clearToolResult()
                        }
                        Item { Layout.fillWidth: true }
                        GlassChip {
                            visible: Boolean(dock.toolRes.cached) && !readingModel.toolRunning && readingModel.toolError.length === 0
                            text: "已缓存"
                            variant: "accent"
                            chipHeight: 20
                        }
                    }
                    Label {
                        Layout.fillWidth: true
                        text: readingModel.activeToolLabel || readingModel.activeToolKey
                        font.family: dock.serif
                        font.pixelSize: theme.fontSize + 1
                        font.weight: Font.Bold
                        color: theme.foreground
                        wrapMode: Text.Wrap
                    }
                    Flow {
                        visible: !readingModel.toolRunning
                        Layout.fillWidth: true
                        spacing: 6
                        PillButton {
                            text: "重新生成"
                            iconName: "refresh"
                            compact: true
                            variant: "soft"
                            implicitHeight: 26
                            horizontalPadding: 10
                            onClicked: {
                                if (readingModel.activeToolScope === "selection") {
                                    const parsedSel = dock.parseToolKey(readingModel.activeToolKey)
                                    readingModel.runSelectionAssist(parsedSel.key, readingModel.activeToolLabel,
                                                                      readingModel.activeSelectionBlockIds,
                                                                      readingModel.activeSelectionText,
                                                                      readingModel.activeToolQuestion, true)
                                } else {
                                    const parsed = dock.parseToolKey(readingModel.activeToolKey)
                                    if (parsed.key === "ask" && readingModel.activeToolQuestion.length > 0)
                                        readingModel.askCompanion(readingModel.activeToolQuestion, false)
                                    else
                                        readingModel.runPostTool(parsed.kind, parsed.key, readingModel.activeToolLabel, true)
                                }
                            }
                        }
                        PillButton {
                            visible: readingModel.canPinResult
                            enabled: !readingModel.pinning
                            text: readingModel.pinning ? "正在钉住…" : "钉住到段落"
                            iconName: "plus"
                            compact: true
                            variant: "soft"
                            implicitHeight: 26
                            horizontalPadding: 10
                            onClicked: readingModel.pinCurrentResult()
                        }
                        PillButton {
                            visible: dock.toolFig !== null || dock.toolSvgRaw.length > 0 || dock.toolMarkdown.length > 0
                            text: "放大查看"
                            iconName: "expand"
                            compact: true
                            variant: "teal"
                            implicitHeight: 26
                            horizontalPadding: 10
                            onClicked: toolZoomDialog.open()
                        }
                    }

                    RowLayout {
                        visible: readingModel.activeToolScope === "selection" && readingModel.activeSelectionBlockIds.length > 0
                        Layout.fillWidth: true
                        spacing: 6
                        GlassChip {
                            text: "已选 " + readingModel.activeSelectionBlockIds.slice(0, 3).join(", ")
                                  + (readingModel.activeSelectionBlockIds.length > 3 ? " 等" : "")
                            variant: "accent"
                            chipHeight: 20
                        }
                        Item { Layout.fillWidth: true }
                        PillButton {
                            text: "改按全章"
                            compact: true
                            variant: "ghost"
                            implicitHeight: 23
                            horizontalPadding: 8
                            onClicked: readingModel.switchActiveToolToChapter()
                        }
                    }
                }

                // Selected passage preview card
                SubCard {
                    visible: readingModel.activeToolScope === "selection"
                             && (readingModel.activeSelectionText.length > 0 || readingModel.activeToolQuestion.length > 0)
                    SectionHead { title: "所选原文" }
                    Label {
                        visible: readingModel.activeSelectionText.length > 0
                        Layout.fillWidth: true
                        text: "“" + readingModel.activeSelectionText + "”"
                        font.family: dock.bodyFont
                        font.pixelSize: dock.subSize
                        lineHeight: 1.58
                        color: dock.subTextColor
                        wrapMode: Text.Wrap
                        maximumLineCount: 5
                        elide: Text.ElideRight
                    }
                    Label {
                        visible: readingModel.activeToolQuestion.length > 0
                        Layout.fillWidth: true
                        text: "追问：" + readingModel.activeToolQuestion
                        font.family: dock.bodyFont
                        font.pixelSize: dock.subSize
                        font.weight: Font.DemiBold
                        lineHeight: 1.55
                        color: theme.foreground
                        wrapMode: Text.Wrap
                    }
                }

                // Loading state (with live streaming preview)
                SubCard {
                    visible: readingModel.toolRunning
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 10
                        BusyIndicator {
                            running: readingModel.toolRunning
                            implicitWidth: 22
                            implicitHeight: 22
                        }
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 1
                            Label {
                                Layout.fillWidth: true
                                text: "正在基于本章生成「" + readingModel.activeToolLabel + "」…"
                                font.pixelSize: Math.max(10, theme.fontSize - 1)
                                color: theme.foreground
                                wrapMode: Text.Wrap
                            }
                            Label {
                                text: readingModel.toolElapsedSec > 0
                                      ? ("已用时 " + readingModel.toolElapsedSec + " 秒")
                                      : "等待模型响应…"
                                font.pixelSize: Math.max(9, theme.fontSize - 3)
                                color: theme.muted
                            }
                        }
                    }
                    PillButton {
                        text: "取消"
                        compact: true
                        variant: "ghost"
                        implicitHeight: 26
                        horizontalPadding: 12
                        onClicked: readingModel.cancelActiveTool()
                    }
                }

                // Live streaming text while running
                SubCard {
                    visible: readingModel.toolRunning && readingModel.streamingText.length > 0
                    SectionHead { title: "实时生成中"; badge: "流式"; badgeVariant: "accent" }
                    TextEdit {
                        Layout.fillWidth: true
                        readOnly: true
                        selectByMouse: true
                        wrapMode: TextEdit.Wrap
                        textFormat: TextEdit.RichText
                        text: dock.markdownToHtml(readingModel.streamingText, dock.bodySize)
                        font.family: dock.bodyFont
                        font.pixelSize: dock.bodySize
                        color: theme.foreground
                        selectionColor: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.25 : 0.38)
                        selectedTextColor: theme.foreground
                    }
                }

                // Error state
                SubCard {
                    visible: !readingModel.toolRunning && readingModel.toolError.length > 0
                    danger: true
                    SectionHead { title: "生成失败" }
                    Label {
                        Layout.fillWidth: true
                        text: readingModel.toolError
                        font.pixelSize: Math.max(10, theme.fontSize - 1)
                        lineHeight: 1.55
                        color: theme.foreground
                        wrapMode: Text.Wrap
                    }
                    PillButton {
                        text: "重试"
                        iconName: "refresh"
                        compact: true
                        variant: "soft"
                        implicitHeight: 27
                        onClicked: {
                            const parsed = dock.parseToolKey(readingModel.activeToolKey)
                            readingModel.runPostTool(parsed.kind, parsed.key, readingModel.activeToolLabel, false)
                        }
                    }
                }

                // Figure / Blueprint Diagram result (renders immediately even while streaming)
                SubCard {
                    visible: readingModel.toolError.length === 0
                             && (dock.toolFig !== null || dock.toolSvgRaw.length > 0)
                    SectionHead {
                        title: (dock.toolFig && (dock.toolFig.caption || dock.toolFig.title))
                               ? String(dock.toolFig.caption || dock.toolFig.title)
                               : "本章图示"
                        badge: dock.toolNotApplicable ? "不适用" : ""
                        badgeVariant: "neutral"
                    }
                    DiagramWebView {
                        visible: readingModel.activeToolKey.length > 0 && !toolZoomDialog.opened
                        Layout.fillWidth: true
                        figureData: dock.toolFig
                        fallbackHtml: String(dock.toolRes.diagram_html || "")
                        compact: true
                        onFocusBlockRequested: function(bid) { dock.focusBlockRequested(bid, "") }
                    }
                    Label {
                        visible: Boolean(dock.toolFig && dock.toolFig.reading_note)
                                 && !(backend.webEngineAvailable && dock.toolFig !== null)
                        Layout.fillWidth: true
                        text: String((dock.toolFig && dock.toolFig.reading_note) || "")
                        font.family: dock.bodyFont
                        font.pixelSize: dock.subSize
                        lineHeight: 1.6
                        color: dock.subTextColor
                        wrapMode: Text.Wrap
                    }
                }

                // Markdown content result (selectable; suppressed if redundant with figure reading_note)
                SubCard {
                    visible: !readingModel.toolRunning && readingModel.toolError.length === 0
                             && dock.toolMarkdown.length > 0 && !dock.suppressSummary
                    SectionHead { title: "解读正文" }
                    TextEdit {
                        Layout.fillWidth: true
                        readOnly: true
                        selectByMouse: true
                        wrapMode: TextEdit.Wrap
                        textFormat: TextEdit.RichText
                        text: dock.markdownToHtml(dock.toolMarkdown, dock.bodySize)
                        font.family: dock.bodyFont
                        font.pixelSize: dock.bodySize
                        color: theme.foreground
                        selectionColor: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.25 : 0.38)
                        selectedTextColor: theme.foreground
                    }
                }

                // Sources card (with recall_meta header & clickable chapter links)
                SubCard {
                    visible: !readingModel.toolRunning && readingModel.toolError.length === 0
                             && (dock.toolSources.length > 0 || dock.toolRecallMeta !== null)
                    SectionHead {
                        title: "本地书库召回来源"
                        badge: dock.toolSources.length > 0 ? (dock.toolSources.length + " 条") : ""
                    }
                    GlassChip {
                        readonly property var qs: dock.toolRecallMeta ? dock.listOf(dock.toolRecallMeta.queries) : []
                        visible: qs.length > 0
                        text: "检索词：" + qs.join(" / ")
                        variant: "accent"
                        chipHeight: 20
                        fontSize: 9
                    }
                    Label {
                        visible: dock.toolSources.length === 0 && dock.toolRecallMeta !== null
                        Layout.fillWidth: true
                        text: String((dock.toolRecallMeta && dock.toolRecallMeta.reason)
                                     || "本地书库暂未命中相关他书段落，未编造他书对照。")
                        font.family: dock.bodyFont
                        font.pixelSize: dock.subSize
                        lineHeight: 1.55
                        color: theme.muted
                        wrapMode: Text.Wrap
                    }
                    Repeater {
                        model: dock.toolSources
                        delegate: Rectangle {
                            id: srcItem
                            required property var modelData
                            readonly property string srcMeta: [modelData.author, modelData.subject].filter(Boolean).join(" · ")
                            readonly property string srcExcerpt: String(modelData.excerpt || modelData.snippet || modelData.text || modelData.quote || "")
                            Layout.fillWidth: true
                            implicitHeight: srcCol.implicitHeight + 16
                            radius: 10
                            color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.035 : 0.08)
                            ColumnLayout {
                                id: srcCol
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.top: parent.top
                                anchors.margins: 8
                                spacing: 4
                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 6
                                    Label {
                                        Layout.fillWidth: true
                                        text: "《" + String(srcItem.modelData.title || srcItem.modelData.book_title || srcItem.modelData.uid || "书库来源") + "》"
                                        font.pixelSize: Math.max(10, theme.fontSize - 2)
                                        font.weight: Font.Bold
                                        color: theme.foreground
                                        elide: Text.ElideRight
                                    }
                                    PillButton {
                                        text: srcItem.modelData.href ? "打开该章 ↗" : "检索查看 ↗"
                                        compact: true
                                        implicitHeight: 22
                                        horizontalPadding: 8
                                        fontSize: 9
                                        variant: "teal"
                                        onClicked: {
                                            if (srcItem.modelData.href) {
                                                readingModel.openHref(String(srcItem.modelData.href))
                                            } else {
                                                const mq = dock.listOf(srcItem.modelData.matched_queries)
                                                const q = mq.length > 0 ? String(mq[0]) : String(srcItem.modelData.title || "")
                                                backend.switchTab("search")
                                                searchModel.startRelated({
                                                    uid: String(srcItem.modelData.uid || readingModel.selectedUid),
                                                    book_title: String(srcItem.modelData.title || ""),
                                                    quote: q
                                                })
                                            }
                                        }
                                    }
                                }
                                Label {
                                    visible: srcItem.srcMeta.length > 0
                                    Layout.fillWidth: true
                                    text: srcItem.srcMeta
                                    font.pixelSize: Math.max(9, theme.fontSize - 3)
                                    color: theme.muted
                                    elide: Text.ElideRight
                                }
                                Label {
                                    visible: srcItem.srcExcerpt.length > 0
                                    Layout.fillWidth: true
                                    text: srcItem.srcExcerpt
                                    font.family: dock.bodyFont
                                    font.pixelSize: dock.subSize
                                    lineHeight: 1.58
                                    color: dock.subTextColor
                                    wrapMode: Text.Wrap
                                    maximumLineCount: 4
                                    elide: Text.ElideRight
                                }
                            }
                        }
                    }
                }

                // Result metadata line
                Label {
                    visible: !readingModel.toolRunning && readingModel.toolError.length === 0 && dock.toolMetaText.length > 0
                    Layout.fillWidth: true
                    Layout.leftMargin: 4
                    text: dock.toolMetaText
                    font.family: "monospace"
                    font.pixelSize: Math.max(9, theme.fontSize - 3)
                    color: theme.muted
                    wrapMode: Text.Wrap
                }
            }

            // =================================================================
            // Mode B: Three-Stage Companion View
            // =================================================================
            ColumnLayout {
                visible: readingModel.activeToolKey.length === 0
                Layout.fillWidth: true
                spacing: 10

                SegmentedBar {
                    Layout.fillWidth: true
                    stretch: true
                    itemHeight: 30
                    currentKey: dock.stage
                    items: [
                        { key: "before", label: "读前" },
                        { key: "during", label: "读中" },
                        { key: "after", label: "读后" }
                    ]
                    onSelected: function(key) { dock.stage = key }
                }

                // Permanent compact on-demand tool strip (visible on all 3 stages)
                SubCard {
                    visible: dock.postTools.length > 0
                    Flow {
                        Layout.fillWidth: true
                        spacing: 7
                        Repeater {
                            model: dock.postTools
                            delegate: PillButton {
                                required property var modelData
                                readonly property string tKind: String(modelData.kind || "extension")
                                readonly property string tKey: String(modelData.key || "")
                                readonly property string tLabel: String(modelData.label || modelData.title || tKey)
                                readonly property bool isCached: readingModel.cachedTools.length >= 0 && readingModel.isPostToolCached(tKind, tKey)
                                readonly property bool isLoading: readingModel.loadingToolKeys.length >= 0 && readingModel.isToolLoading(tKind, tKey)
                                compact: true
                                implicitHeight: 28
                                horizontalPadding: 12
                                text: (isLoading ? "… " : "") + tLabel
                                iconName: (!isLoading && isCached) ? "check" : ""
                                variant: isLoading ? "primary" : (isCached ? "teal" : "soft")
                                onClicked: readingModel.runPostTool(tKind, tKey, tLabel, false)
                            }
                        }
                    }
                }

                // Top zh-Hans companion refresh notice (generated from original text)
                Rectangle {
                    visible: !readingModel.generatingCompanion
                             && readingModel.effectiveZhViewMode !== "orig"
                             && Boolean(readingModel.zhHans && readingModel.zhHans.companion_needs_refresh)
                    Layout.fillWidth: true
                    implicitHeight: zhRefreshRow.implicitHeight + 14
                    radius: 11
                    color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.10 : 0.16)
                    border.width: 1
                    border.color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.28)

                    RowLayout {
                        id: zhRefreshRow
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.leftMargin: 11
                        anchors.rightMargin: 9
                        spacing: 8

                        Label {
                            Layout.fillWidth: true
                            text: "当前伴读基于原文生成"
                            font.pixelSize: Math.max(10, theme.fontSize - 2)
                            color: theme.foreground
                            wrapMode: Text.Wrap
                        }

                        PillButton {
                            text: "重新生成"
                            compact: true
                            implicitHeight: 24
                            horizontalPadding: 10
                            fontSize: 10
                            variant: "primary"
                            onClicked: readingModel.generateCompanion(true)
                        }
                    }
                }

                // Top companion generation banner (fallback skeleton renders below!)
                SubCard {
                    visible: readingModel.generatingCompanion || !dock.hasCurated
                    SectionHead {
                        title: readingModel.generatingCompanion
                               ? "正在生成精编三态伴读稿…"
                               : (readingModel.companionStale ? "伴读稿已过期" : "当前显示自动骨架")
                        badge: (!readingModel.generatingCompanion && dock.doc.isFallback) ? "未精编" : ""
                        badgeVariant: "warn"
                    }
                    RowLayout {
                        visible: readingModel.generatingCompanion
                        Layout.fillWidth: true
                        spacing: 8
                        BusyIndicator {
                            running: readingModel.generatingCompanion
                            implicitWidth: 20
                            implicitHeight: 20
                        }
                        Label {
                            Layout.fillWidth: true
                            text: readingModel.companionElapsedSec > 0
                                  ? ("已用时 " + readingModel.companionElapsedSec + " 秒")
                                  : "正在请求模型…"
                            font.pixelSize: Math.max(10, theme.fontSize - 2)
                            color: theme.muted
                        }
                        PillButton {
                            text: "取消生成"
                            compact: true
                            implicitHeight: 25
                            horizontalPadding: 10
                            variant: "ghost"
                            onClicked: readingModel.cancelCompanion()
                        }
                    }
                    Label {
                        visible: !readingModel.generatingCompanion
                        Layout.fillWidth: true
                        text: readingModel.companionStale
                              ? "检测到章节正文已更新，请重新生成三态伴读稿。"
                              : "包含读前路标与词表、读中随查卡片，以及读后核心张力与复盘锚点。"
                        font.family: dock.bodyFont
                        font.pixelSize: dock.subSize
                        lineHeight: 1.55
                        color: dock.subTextColor
                        wrapMode: Text.Wrap
                    }
                    Label {
                        visible: !readingModel.generatingCompanion && readingModel.companionError.length > 0
                        Layout.fillWidth: true
                        text: readingModel.companionError
                        font.pixelSize: Math.max(10, theme.fontSize - 2)
                        color: theme.danger
                        wrapMode: Text.Wrap
                    }
                    PillButton {
                        visible: !readingModel.generatingCompanion
                        Layout.fillWidth: true
                        text: readingModel.companionStale ? "重新生成三态伴读 →" : "生成三态伴读 →"
                        variant: "primary"
                        compact: true
                        implicitHeight: 30
                        onClicked: readingModel.generateCompanion(readingModel.companionStale)
                    }
                }

                // -------------------- 读前 (before) --------------------
                ColumnLayout {
                    visible: dock.hasCompanion && dock.stage === "before"
                    Layout.fillWidth: true
                    spacing: 9

                    // 1. 开卷一句话
                    SubCard {
                        visible: Boolean(dock.pre.opening)
                        SectionHead {
                            title: "开卷一句话"
                            badge: String(dock.doc.read_minutes || "")
                        }
                        Label {
                            Layout.fillWidth: true
                            text: String(dock.pre.opening || "")
                            font.family: dock.bodyFont
                            font.pixelSize: dock.bodySize + 1
                            lineHeight: dock.bodyLineHeight
                            color: theme.foreground
                            wrapMode: Text.Wrap
                        }
                        GlassChip {
                            visible: Boolean(dock.doc.genre_label)
                            text: String(dock.doc.genre_label || "")
                            variant: "accent"
                            chipHeight: 20
                        }
                    }

                    // 2. 阅读路标
                    SubCard {
                        visible: dock.listOf(dock.pre.stops).length > 0
                        SectionHead { title: "阅读路标" }
                        Repeater {
                            model: dock.listOf(dock.pre.stops)
                            delegate: Rectangle {
                                id: stopItem
                                required property var modelData
                                required property int index
                                readonly property string bid: String((modelData && modelData.block_id) || "")
                                Layout.fillWidth: true
                                implicitHeight: stopCol.implicitHeight + 10
                                radius: 8
                                color: stopMa.containsMouse
                                       ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.08 : 0.14)
                                       : "transparent"
                                ColumnLayout {
                                    id: stopCol
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.top: parent.top
                                    anchors.margins: 5
                                    spacing: 3
                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 6
                                        Label {
                                            Layout.fillWidth: true
                                            text: (stopItem.index + 1) + ". " + String(stopItem.modelData.title || "")
                                            font.family: dock.bodyFont
                                            font.pixelSize: dock.bodySize
                                            font.weight: Font.DemiBold
                                            color: theme.foreground
                                            wrapMode: Text.Wrap
                                        }
                                        Label {
                                            visible: Boolean(stopItem.modelData.pct_label)
                                            text: String(stopItem.modelData.pct_label || "")
                                            font.family: "monospace"
                                            font.pixelSize: Math.max(9, theme.fontSize - 3)
                                            color: theme.muted
                                        }
                                    }
                                    Label {
                                        visible: Boolean(stopItem.modelData.desc)
                                        Layout.fillWidth: true
                                        text: String(stopItem.modelData.desc || "")
                                        font.family: dock.bodyFont
                                        font.pixelSize: dock.subSize
                                        lineHeight: 1.6
                                        color: dock.subTextColor
                                        wrapMode: Text.Wrap
                                    }
                                }
                                MouseArea {
                                    id: stopMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        dock.stage = "during"
                                        if (stopItem.bid)
                                            dock.focusBlockRequested(stopItem.bid, "")
                                    }
                                }
                            }
                        }
                    }

                    // 3. 出场人物（动态 label）
                    SubCard {
                        visible: dock.listOf(dock.doc.people).length > 0
                        SectionHead {
                            title: String(dock.prof.people_label || "出场人物")
                            badge: dock.listOf(dock.doc.people).length + " 位"
                        }
                        Repeater {
                            model: dock.listOf(dock.doc.people)
                            delegate: Rectangle {
                                id: pplItem
                                required property var modelData
                                readonly property string bid: String((modelData && modelData.block_id) || "")
                                Layout.fillWidth: true
                                implicitHeight: pplCol.implicitHeight + 8
                                radius: 8
                                color: (pplItem.bid && pplMa.containsMouse)
                                       ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.08 : 0.14)
                                       : "transparent"
                                ColumnLayout {
                                    id: pplCol
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.top: parent.top
                                    anchors.margins: 4
                                    spacing: 2
                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 6
                                        Label {
                                            text: String(pplItem.modelData.name || "")
                                            font.family: dock.bodyFont
                                            font.pixelSize: dock.bodySize
                                            font.weight: Font.Bold
                                            color: theme.foreground
                                        }
                                        GlassChip {
                                            visible: Boolean(pplItem.modelData.stance)
                                            text: String(pplItem.modelData.stance || "")
                                            variant: "neutral"
                                            chipHeight: 19
                                        }
                                        Item { Layout.fillWidth: true }
                                        Label {
                                            visible: pplItem.bid.length > 0
                                            text: "定位 →"
                                            font.pixelSize: 9
                                            color: dock.kickerColor
                                        }
                                    }
                                    Label {
                                        visible: Boolean(pplItem.modelData.role)
                                        Layout.fillWidth: true
                                        text: String(pplItem.modelData.role || "")
                                        font.family: dock.bodyFont
                                        font.pixelSize: dock.subSize
                                        lineHeight: 1.58
                                        color: dock.subTextColor
                                        wrapMode: Text.Wrap
                                    }
                                }
                                MouseArea {
                                    id: pplMa
                                    anchors.fill: parent
                                    hoverEnabled: pplItem.bid.length > 0
                                    cursorShape: pplItem.bid.length > 0 ? Qt.PointingHandCursor : Qt.ArrowCursor
                                    onClicked: {
                                        if (pplItem.bid) dock.focusBlockRequested(pplItem.bid, "")
                                    }
                                }
                            }
                        }
                    }

                    // 4. 带着问题读
                    SubCard {
                        visible: dock.listOf(dock.pre.questions).length > 0
                        SectionHead {
                            title: "带着问题读"
                            badge: String(dock.prof.questions_badge || "先想再读")
                            badgeVariant: "accent"
                        }
                        Repeater {
                            model: dock.listOf(dock.pre.questions)
                            delegate: ColumnLayout {
                                required property var modelData
                                required property int index
                                readonly property bool open: dock.isHintOpen(index)
                                Layout.fillWidth: true
                                spacing: 5
                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 6
                                    Label {
                                        Layout.fillWidth: true
                                        text: "Q" + (index + 1) + " · " + String(modelData.q || "")
                                        font.family: dock.bodyFont
                                        font.pixelSize: dock.bodySize
                                        lineHeight: 1.58
                                        color: theme.foreground
                                        wrapMode: Text.Wrap
                                    }
                                    PillButton {
                                        visible: Boolean(modelData.hint)
                                        text: open ? "收起" : "看线索"
                                        compact: true
                                        variant: "ghost"
                                        implicitHeight: 23
                                        horizontalPadding: 8
                                        onClicked: dock.toggleHint(index)
                                    }
                                }
                                Rectangle {
                                    visible: open && Boolean(modelData.hint)
                                    Layout.fillWidth: true
                                    implicitHeight: hintCol.implicitHeight + 12
                                    radius: 8
                                    color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.08 : 0.14)
                                    ColumnLayout {
                                        id: hintCol
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.top: parent.top
                                        anchors.margins: 6
                                        spacing: 4
                                        Label {
                                            Layout.fillWidth: true
                                            text: String(modelData.hint || "")
                                            font.family: dock.bodyFont
                                            font.pixelSize: dock.subSize
                                            lineHeight: 1.58
                                            color: theme.foreground
                                            wrapMode: Text.Wrap
                                        }
                                        RowLayout {
                                            visible: Boolean(modelData.block_id)
                                            Layout.fillWidth: true
                                            Item { Layout.fillWidth: true }
                                            PillButton {
                                                text: "定位 →"
                                                compact: true
                                                implicitHeight: 22
                                                horizontalPadding: 8
                                                fontSize: 9
                                                variant: "teal"
                                                onClicked: dock.focusBlockRequested(String(modelData.block_id || ""), "")
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // 5. 读前先认这几个词
                    SubCard {
                        visible: dock.listOf(dock.pre.glossary).length > 0
                        SectionHead { title: "读前先认这几个词"; badge: "伴读补充" }
                        Repeater {
                            model: dock.listOf(dock.pre.glossary)
                            delegate: ColumnLayout {
                                required property var modelData
                                Layout.fillWidth: true
                                spacing: 2
                                Label {
                                    Layout.fillWidth: true
                                    text: String(modelData.term || "")
                                    font.family: dock.bodyFont
                                    font.pixelSize: dock.bodySize
                                    font.weight: Font.Bold
                                    color: theme.foreground
                                    wrapMode: Text.Wrap
                                }
                                Label {
                                    visible: Boolean(modelData.def)
                                    Layout.fillWidth: true
                                    text: String(modelData.def || "")
                                    font.family: dock.bodyFont
                                    font.pixelSize: dock.subSize
                                    lineHeight: 1.58
                                    color: dock.subTextColor
                                    wrapMode: Text.Wrap
                                }
                            }
                        }
                    }

                    // 6. 诚实边界
                    SubCard {
                        visible: Boolean(dock.pre.scope_note)
                        SectionHead { title: "诚实边界" }
                        Label {
                            Layout.fillWidth: true
                            text: String(dock.pre.scope_note || "")
                            font.family: dock.bodyFont
                            font.pixelSize: dock.subSize
                            lineHeight: 1.6
                            color: dock.subTextColor
                            wrapMode: Text.Wrap
                        }
                    }

                    PillButton {
                        Layout.fillWidth: true
                        text: "骨架看清了，进入『读中随查』 →"
                        variant: "teal"
                        compact: true
                        implicitHeight: 32
                        onClicked: dock.stage = "during"
                    }
                }

                // -------------------- 读中 (during) --------------------
                ColumnLayout {
                    visible: dock.hasCompanion && dock.stage === "during"
                    Layout.fillWidth: true
                    spacing: 9

                    // Legend & display toggles
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 5
                        GlassChip { text: "原话"; variant: "accent"; chipHeight: 18; fontSize: 9 }
                        GlassChip { text: "存疑"; variant: "warn"; chipHeight: 18; fontSize: 9 }
                        GlassChip { text: "补充"; variant: "neutral"; chipHeight: 18; fontSize: 9 }
                        Item { Layout.fillWidth: true }
                        PillButton {
                            text: backend.readerInlineMarks ? "标线：开" : "标线：关"
                            compact: true
                            implicitHeight: 22
                            horizontalPadding: 8
                            fontSize: 9
                            variant: backend.readerInlineMarks ? "teal" : "ghost"
                            onClicked: backend.readerInlineMarks = !backend.readerInlineMarks
                        }
                        PillButton {
                            text: dock.quiet ? "极简" : "完整"
                            compact: true
                            implicitHeight: 22
                            horizontalPadding: 8
                            fontSize: 9
                            variant: dock.quiet ? "soft" : "ghost"
                            onClicked: dock.quiet = !dock.quiet
                        }
                    }

                    SubCard {
                        visible: dock.duringNotes.length === 0
                        SectionHead { title: "读中随查" }
                        Label {
                            Layout.fillWidth: true
                            text: "本章暂无随查卡片"
                            font.pixelSize: Math.max(10, theme.fontSize - 2)
                            color: theme.muted
                        }
                    }

                    // Quick-jump station chips
                    Flow {
                        visible: dock.duringNotes.length > 1
                        Layout.fillWidth: true
                        spacing: 5
                        Repeater {
                            model: dock.duringNotes
                            delegate: PillButton {
                                required property var modelData
                                required property int index
                                compact: true
                                implicitHeight: 22
                                horizontalPadding: 8
                                fontSize: 9
                                text: String(index + 1)
                                variant: index === dock.clampedNoteIdx ? "primary" : "ghost"
                                onClicked: dock.jumpToStation(index)
                            }
                        }
                    }

                    // Station header + pager
                    SubCard {
                        visible: dock.duringNotes.length > 0
                        SectionHead {
                            title: String(dock.curNote.title || "本节")
                            badge: String(dock.curNote.pct_label || "")
                        }
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 6
                            GlassChip {
                                visible: Boolean(dock.curNote.action)
                                text: String(dock.curNote.action || "")
                                variant: "accent"
                                chipHeight: 20
                            }
                            Label {
                                text: "第 " + (dock.clampedNoteIdx + 1) + " / " + dock.duringNotes.length + " 站"
                                font.pixelSize: Math.max(9, theme.fontSize - 3)
                                color: theme.muted
                            }
                            Item { Layout.fillWidth: true }
                        }
                        RowLayout {
                            visible: dock.duringNotes.length > 1
                            Layout.fillWidth: true
                            spacing: 8
                            PillButton {
                                Layout.fillWidth: true
                                text: "← 上一站"
                                compact: true
                                variant: "soft"
                                implicitHeight: 26
                                enabled: dock.clampedNoteIdx > 0
                                onClicked: dock.jumpToStation(dock.clampedNoteIdx - 1)
                            }
                            PillButton {
                                visible: dock.clampedNoteIdx < dock.duringNotes.length - 1
                                Layout.fillWidth: true
                                text: "下一站 →"
                                compact: true
                                variant: "soft"
                                implicitHeight: 26
                                onClicked: dock.jumpToStation(dock.clampedNoteIdx + 1)
                            }
                            PillButton {
                                visible: dock.clampedNoteIdx >= dock.duringNotes.length - 1
                                Layout.fillWidth: true
                                text: "去读后复盘 →"
                                compact: true
                                variant: "teal"
                                implicitHeight: 26
                                onClicked: dock.stage = "after"
                            }
                        }
                        PillButton {
                            visible: dock.duringNotes.length === 1
                            Layout.fillWidth: true
                            text: "去读后复盘 →"
                            compact: true
                            variant: "teal"
                            implicitHeight: 26
                            onClicked: dock.stage = "after"
                        }
                    }

                    // 本节脉络
                    SubCard {
                        visible: dock.duringNotes.length > 0 && Boolean(dock.curNote.move)
                        SectionHead { title: "本节脉络" }
                        Label {
                            Layout.fillWidth: true
                            text: String(dock.curNote.move || "")
                            font.family: dock.bodyFont
                            font.pixelSize: dock.bodySize
                            lineHeight: dock.bodyLineHeight
                            color: theme.foreground
                            wrapMode: Text.Wrap
                        }
                    }

                    // 卡点扫障 (hidden in quiet mode)
                    SubCard {
                        visible: !dock.quiet && dock.duringNotes.length > 0 && dock.noteVisibleTerms(dock.curNote).length > 0
                        SectionHead { title: "卡点扫障" }
                        Repeater {
                            model: dock.noteVisibleTerms(dock.curNote)
                            delegate: Rectangle {
                                id: termItem
                                required property var modelData
                                readonly property bool isFocused: dock.focusedTerm.length > 0
                                                                  && dock.focusedTerm === String(modelData.key || "")
                                Layout.fillWidth: true
                                implicitHeight: termCol.implicitHeight + 10
                                radius: 9
                                color: isFocused
                                       ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.14 : 0.24)
                                       : "transparent"
                                border.width: isFocused ? 1 : 0
                                border.color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.50)

                                ColumnLayout {
                                    id: termCol
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.top: parent.top
                                    anchors.margins: 5
                                    spacing: 3
                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 6
                                        Label {
                                            text: String(termItem.modelData.key || "")
                                            font.family: dock.bodyFont
                                            font.pixelSize: dock.bodySize
                                            font.weight: Font.Bold
                                            color: theme.foreground
                                        }
                                        Item { Layout.fillWidth: true }
                                        GlassChip {
                                            visible: Boolean(termItem.modelData.label)
                                            text: String(termItem.modelData.label || "伴读补充")
                                            variant: "neutral"
                                            chipHeight: 19
                                        }
                                    }
                                    Label {
                                        visible: Boolean(termItem.modelData.def)
                                        Layout.fillWidth: true
                                        text: String(termItem.modelData.def || "")
                                        font.family: dock.bodyFont
                                        font.pixelSize: dock.subSize
                                        lineHeight: 1.58
                                        color: dock.subTextColor
                                        wrapMode: Text.Wrap
                                    }
                                }
                            }
                        }
                    }

                    // 作者保留态度提醒
                    SubCard {
                        visible: dock.duringNotes.length > 0 && Boolean(dock.curNote.uncertain)
                        warn: true
                        SectionHead { title: "作者保留态度提醒"; warn: true }
                        Label {
                            Layout.fillWidth: true
                            text: String(dock.curNote.uncertain || "")
                            font.family: dock.bodyFont
                            font.pixelSize: dock.subSize
                            lineHeight: 1.62
                            color: theme.foreground
                            wrapMode: Text.Wrap
                        }
                    }

                    // 原味原句
                    SubCard {
                        visible: dock.duringNotes.length > 0 && dock.listOf(dock.curNote.quotes).length > 0
                        SectionHead { title: "原味原句（点击跳原文并高亮）" }
                        Repeater {
                            model: dock.listOf(dock.curNote.quotes)
                            delegate: Rectangle {
                                id: qItem
                                required property var modelData
                                readonly property string bid: String((modelData && modelData.block_id) || "")
                                readonly property string qtxt: String((modelData && modelData.text) || "")
                                Layout.fillWidth: true
                                implicitHeight: qCol.implicitHeight + 8
                                radius: 8
                                color: (qItem.bid && qMa.containsMouse)
                                       ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.08 : 0.14)
                                       : "transparent"
                                ColumnLayout {
                                    id: qCol
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.top: parent.top
                                    anchors.margins: 4
                                    spacing: 4
                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 8
                                        Rectangle {
                                            Layout.preferredWidth: 3
                                            Layout.fillHeight: true
                                            radius: 2
                                            color: theme.accent
                                        }
                                        Label {
                                            Layout.fillWidth: true
                                            text: "“" + qItem.qtxt + "”"
                                            font.family: dock.bodyFont
                                            font.pixelSize: dock.bodySize
                                            lineHeight: dock.bodyLineHeight
                                            color: theme.foreground
                                            wrapMode: Text.Wrap
                                        }
                                    }
                                    Label {
                                        visible: Boolean(qItem.modelData.note)
                                        Layout.fillWidth: true
                                        Layout.leftMargin: 11
                                        text: String(qItem.modelData.note || "")
                                        font.family: dock.bodyFont
                                        font.pixelSize: dock.subSize
                                        lineHeight: 1.55
                                        color: dock.subTextColor
                                        wrapMode: Text.Wrap
                                    }
                                }
                                MouseArea {
                                    id: qMa
                                    anchors.fill: parent
                                    hoverEnabled: qItem.bid.length > 0
                                    cursorShape: qItem.bid.length > 0 ? Qt.PointingHandCursor : Qt.ArrowCursor
                                    onClicked: {
                                        if (qItem.bid) dock.focusBlockRequested(qItem.bid, qItem.qtxt)
                                    }
                                }
                            }
                        }
                    }

                    // 往下读留意 (hidden in quiet mode)
                    SubCard {
                        visible: !dock.quiet && dock.duringNotes.length > 0 && Boolean(dock.curNote.next_tip)
                        SectionHead { title: "往下读留意" }
                        Label {
                            Layout.fillWidth: true
                            text: String(dock.curNote.next_tip || "")
                            font.family: dock.bodyFont
                            font.pixelSize: dock.subSize
                            lineHeight: 1.62
                            color: theme.foreground
                            wrapMode: Text.Wrap
                        }
                    }
                }

                // -------------------- 读后 (after) --------------------
                ColumnLayout {
                    visible: dock.hasCompanion && dock.stage === "after"
                    Layout.fillWidth: true
                    spacing: 9

                    // 1. Core thesis
                    SubCard {
                        visible: Boolean(dock.prof.show_core_thesis) && Boolean(dock.post.core_thesis)
                        SectionHead {
                            title: String(dock.prof.core_thesis_label || "核心论点")
                            badge: "全章主旨"
                            badgeVariant: "accent"
                        }
                        Label {
                            Layout.fillWidth: true
                            text: String(dock.post.core_thesis || "")
                            font.family: dock.bodyFont
                            font.pixelSize: dock.bodySize + 1
                            lineHeight: dock.bodyLineHeight
                            color: theme.foreground
                            wrapMode: Text.Wrap
                        }
                    }

                    // 2. 三天后还能记住的锚点
                    SubCard {
                        visible: dock.listOf(dock.post.hooks).length > 0
                        SectionHead { title: "三天后还能记住的锚点" }
                        Repeater {
                            model: dock.listOf(dock.post.hooks)
                            delegate: ColumnLayout {
                                required property var modelData
                                Layout.fillWidth: true
                                spacing: 4
                                GlassChip {
                                    visible: Boolean(modelData.kind_label)
                                    text: String(modelData.kind_label || "")
                                    variant: "accent"
                                    chipHeight: 19
                                }
                                Label {
                                    visible: Boolean(modelData.headline)
                                    Layout.fillWidth: true
                                    text: String(modelData.headline || "")
                                    font.family: dock.bodyFont
                                    font.pixelSize: dock.bodySize
                                    font.weight: Font.DemiBold
                                    lineHeight: 1.58
                                    color: theme.foreground
                                    wrapMode: Text.Wrap
                                }
                                Rectangle {
                                    visible: Boolean(modelData.quote)
                                    Layout.fillWidth: true
                                    implicitHeight: hkQLbl.implicitHeight + 8
                                    radius: 7
                                    color: (Boolean(modelData.block_id) && hkQMa.containsMouse)
                                           ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.10 : 0.16)
                                           : "transparent"
                                    Label {
                                        id: hkQLbl
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.top: parent.top
                                        anchors.margins: 4
                                        text: "“" + String(modelData.quote || "") + "”"
                                        font.family: dock.bodyFont
                                        font.pixelSize: dock.subSize
                                        lineHeight: 1.6
                                        color: Boolean(modelData.block_id) ? dock.kickerColor : dock.subTextColor
                                        wrapMode: Text.Wrap
                                    }
                                    MouseArea {
                                        id: hkQMa
                                        anchors.fill: parent
                                        hoverEnabled: Boolean(modelData.block_id)
                                        cursorShape: Boolean(modelData.block_id) ? Qt.PointingHandCursor : Qt.ArrowCursor
                                        onClicked: {
                                            if (modelData.block_id)
                                                dock.focusBlockRequested(String(modelData.block_id), String(modelData.quote || ""))
                                        }
                                    }
                                }
                                Label {
                                    visible: Boolean(modelData.section_label)
                                    Layout.fillWidth: true
                                    text: String(modelData.section_label || "")
                                    font.pixelSize: Math.max(9, theme.fontSize - 3)
                                    color: theme.muted
                                }
                            }
                        }
                    }

                    // 3. 核心张力 (tensions)
                    SubCard {
                        visible: dock.showTensions()
                        SectionHead { title: String(dock.prof.tensions_label || "核心张力") }
                        Repeater {
                            model: dock.listOf(dock.post.tensions)
                            delegate: ColumnLayout {
                                required property var modelData
                                Layout.fillWidth: true
                                spacing: 5
                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 6
                                    Label {
                                        Layout.fillWidth: true
                                        text: String(modelData.title || "")
                                        font.family: dock.bodyFont
                                        font.pixelSize: dock.bodySize
                                        font.weight: Font.Bold
                                        color: theme.foreground
                                        wrapMode: Text.Wrap
                                    }
                                    GlassChip {
                                        visible: Boolean(modelData.tag)
                                        text: String(modelData.tag || "")
                                        variant: "neutral"
                                        chipHeight: 19
                                    }
                                }
                                Rectangle {
                                    Layout.fillWidth: true
                                    implicitHeight: leftSide.implicitHeight + 12
                                    radius: 8
                                    color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.035 : 0.08)
                                    ColumnLayout {
                                        id: leftSide
                                        anchors.left: parent.left; anchors.right: parent.right; anchors.top: parent.top; anchors.margins: 6
                                        spacing: 2
                                        Label { text: String(modelData.left_title || ""); font.family: dock.bodyFont; font.pixelSize: dock.subSize; font.weight: Font.Bold; color: theme.foreground; Layout.fillWidth: true; wrapMode: Text.Wrap }
                                        Label { text: String(modelData.left_body || ""); font.family: dock.bodyFont; font.pixelSize: dock.subSize; lineHeight: 1.58; color: theme.foreground; Layout.fillWidth: true; wrapMode: Text.Wrap }
                                    }
                                }
                                Label {
                                    Layout.alignment: Qt.AlignHCenter
                                    text: "VS"
                                    font.pixelSize: Math.max(9, theme.fontSize - 3)
                                    font.weight: Font.Bold
                                    color: dock.kickerColor
                                }
                                Rectangle {
                                    Layout.fillWidth: true
                                    implicitHeight: rightSide.implicitHeight + 12
                                    radius: 8
                                    color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.035 : 0.08)
                                    ColumnLayout {
                                        id: rightSide
                                        anchors.left: parent.left; anchors.right: parent.right; anchors.top: parent.top; anchors.margins: 6
                                        spacing: 2
                                        Label { text: String(modelData.right_title || ""); font.family: dock.bodyFont; font.pixelSize: dock.subSize; font.weight: Font.Bold; color: theme.foreground; Layout.fillWidth: true; wrapMode: Text.Wrap }
                                        Label { text: String(modelData.right_body || ""); font.family: dock.bodyFont; font.pixelSize: dock.subSize; lineHeight: 1.58; color: theme.foreground; Layout.fillWidth: true; wrapMode: Text.Wrap }
                                    }
                                }
                                Label {
                                    visible: Boolean(modelData.deadlock)
                                    Layout.fillWidth: true
                                    text: String(modelData.deadlock || "")
                                    font.family: dock.bodyFont
                                    font.pixelSize: dock.subSize
                                    lineHeight: 1.58
                                    color: dock.subTextColor
                                    wrapMode: Text.Wrap
                                }
                                RowLayout {
                                    visible: Boolean(modelData.block_id)
                                    Layout.fillWidth: true
                                    Item { Layout.fillWidth: true }
                                    PillButton {
                                        text: "核对原文 →"
                                        compact: true
                                        implicitHeight: 22
                                        horizontalPadding: 9
                                        fontSize: 9
                                        variant: "teal"
                                        onClicked: dock.focusBlockRequested(String(modelData.block_id || ""), "")
                                    }
                                }
                            }
                        }
                    }

                    // 4. 误区澄清 (debunked)
                    SubCard {
                        visible: dock.showDebunked()
                        SectionHead {
                            title: String(dock.prof.debunked_label || "误区澄清")
                            badge: String(dock.prof.debunked_badge || "作者实证")
                            badgeVariant: "accent"
                        }
                        Repeater {
                            model: dock.listOf(dock.post.debunked)
                            delegate: ColumnLayout {
                                required property var modelData
                                Layout.fillWidth: true
                                spacing: 3
                                Label {
                                    Layout.fillWidth: true
                                    text: String(modelData.claim || "")
                                    font.family: dock.bodyFont
                                    font.pixelSize: dock.bodySize
                                    font.weight: Font.Bold
                                    color: theme.foreground
                                    wrapMode: Text.Wrap
                                }
                                Label {
                                    visible: Boolean(modelData.finding)
                                    Layout.fillWidth: true
                                    text: String(modelData.finding || "")
                                    font.family: dock.bodyFont
                                    font.pixelSize: dock.subSize
                                    lineHeight: 1.6
                                    color: theme.foreground
                                    wrapMode: Text.Wrap
                                }
                                Rectangle {
                                    visible: Boolean(modelData.quote)
                                    Layout.fillWidth: true
                                    implicitHeight: dbQLbl.implicitHeight + 8
                                    radius: 7
                                    color: (Boolean(modelData.block_id) && dbQMa.containsMouse)
                                           ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.10 : 0.16)
                                           : "transparent"
                                    Label {
                                        id: dbQLbl
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.top: parent.top
                                        anchors.margins: 4
                                        text: "“" + String(modelData.quote || "") + "”"
                                        font.family: dock.bodyFont
                                        font.pixelSize: dock.subSize
                                        lineHeight: 1.6
                                        color: Boolean(modelData.block_id) ? dock.kickerColor : theme.foreground
                                        wrapMode: Text.Wrap
                                    }
                                    MouseArea {
                                        id: dbQMa
                                        anchors.fill: parent
                                        hoverEnabled: Boolean(modelData.block_id)
                                        cursorShape: Boolean(modelData.block_id) ? Qt.PointingHandCursor : Qt.ArrowCursor
                                        onClicked: {
                                            if (modelData.block_id)
                                                dock.focusBlockRequested(String(modelData.block_id), String(modelData.quote || ""))
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // 5. 证据与方法 (evidence)
                    SubCard {
                        visible: dock.evidenceMethod().length > 0 || dock.evidenceLimits().length > 0
                        SectionHead {
                            title: String(dock.prof.evidence_note_label || "证据与方法")
                            badge: "审视提示"
                        }
                        ColumnLayout {
                            visible: dock.evidenceMethod().length > 0
                            Layout.fillWidth: true
                            spacing: 3
                            Label {
                                Layout.fillWidth: true
                                text: String(dock.prof.evidence_method_label || "主要证据与方法")
                                font.pixelSize: Math.max(9, theme.fontSize - 2)
                                font.weight: Font.Bold
                                color: theme.foreground
                            }
                            Label {
                                Layout.fillWidth: true
                                text: dock.evidenceMethod()
                                font.family: dock.bodyFont
                                font.pixelSize: dock.subSize
                                lineHeight: 1.6
                                color: theme.foreground
                                wrapMode: Text.Wrap
                            }
                        }
                        ColumnLayout {
                            visible: dock.evidenceLimits().length > 0
                            Layout.fillWidth: true
                            spacing: 3
                            Label {
                                Layout.fillWidth: true
                                text: String(dock.prof.evidence_limits_label || "识别与样本局限")
                                font.pixelSize: Math.max(9, theme.fontSize - 2)
                                font.weight: Font.Bold
                                color: theme.foreground
                            }
                            Repeater {
                                model: dock.evidenceLimits()
                                delegate: Label {
                                    required property var modelData
                                    Layout.fillWidth: true
                                    text: "• " + String(modelData || "")
                                    font.family: dock.bodyFont
                                    font.pixelSize: dock.subSize
                                    lineHeight: 1.6
                                    color: theme.foreground
                                    wrapMode: Text.Wrap
                                }
                            }
                        }
                    }

                    // 6. 作者没下死话的地方 (uncertainties)
                    SubCard {
                        visible: dock.showUncertain()
                        warn: true
                        SectionHead {
                            title: String(dock.prof.uncertain_label || "作者没下死话的地方")
                            badge: "作者保留"
                            warn: true
                        }
                        Repeater {
                            model: dock.listOf(dock.post.uncertainties)
                            delegate: ColumnLayout {
                                required property var modelData
                                Layout.fillWidth: true
                                spacing: 3
                                Label {
                                    Layout.fillWidth: true
                                    text: String(modelData.topic || "")
                                    font.family: dock.bodyFont
                                    font.pixelSize: dock.bodySize
                                    font.weight: Font.Bold
                                    color: theme.foreground
                                    wrapMode: Text.Wrap
                                }
                                Label {
                                    visible: Boolean(modelData.note)
                                    Layout.fillWidth: true
                                    text: String(modelData.note || "")
                                    font.family: dock.bodyFont
                                    font.pixelSize: dock.subSize
                                    lineHeight: 1.6
                                    color: theme.foreground
                                    wrapMode: Text.Wrap
                                }
                                Rectangle {
                                    visible: Boolean(modelData.quote)
                                    Layout.fillWidth: true
                                    implicitHeight: uncQLbl.implicitHeight + 8
                                    radius: 7
                                    color: (Boolean(modelData.block_id) && uncQMa.containsMouse)
                                           ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.10 : 0.16)
                                           : "transparent"
                                    Label {
                                        id: uncQLbl
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.top: parent.top
                                        anchors.margins: 4
                                        text: "“" + String(modelData.quote || "") + "”"
                                        font.family: dock.bodyFont
                                        font.pixelSize: dock.subSize
                                        lineHeight: 1.6
                                        color: Boolean(modelData.block_id) ? dock.kickerColor : theme.foreground
                                        wrapMode: Text.Wrap
                                    }
                                    MouseArea {
                                        id: uncQMa
                                        anchors.fill: parent
                                        hoverEnabled: Boolean(modelData.block_id)
                                        cursorShape: Boolean(modelData.block_id) ? Qt.PointingHandCursor : Qt.ArrowCursor
                                        onClicked: {
                                            if (modelData.block_id)
                                                dock.focusBlockRequested(String(modelData.block_id), String(modelData.quote || ""))
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // 7. 内容范围说明 (collapsible, default collapsed — NEVER labeled 想一想!)
                    SubCard {
                        visible: Boolean(dock.post.scope_note)
                        MouseArea {
                            Layout.fillWidth: true
                            implicitHeight: scopeHdr.implicitHeight + 2
                            cursorShape: Qt.PointingHandCursor
                            onClicked: dock.scopeExpanded = !dock.scopeExpanded
                            RowLayout {
                                id: scopeHdr
                                anchors.fill: parent
                                spacing: 6
                                Label {
                                    text: "内容范围说明"
                                    Layout.fillWidth: true
                                    font.pixelSize: dock.subSize
                                    font.weight: Font.Bold
                                    color: dock.kickerColor
                                }
                                AppIcon {
                                    name: dock.scopeExpanded ? "chevronDown" : "chevronRight"
                                    iconSize: 13
                                    iconColor: theme.muted
                                }
                            }
                        }
                        Label {
                            visible: dock.scopeExpanded
                            Layout.fillWidth: true
                            text: String(dock.post.scope_note || "")
                            font.family: dock.bodyFont
                            font.pixelSize: dock.subSize
                            lineHeight: 1.6
                            color: dock.subTextColor
                            wrapMode: Text.Wrap
                        }
                    }
                }

                // Bottom compact actions (when companion already exists)
                ColumnLayout {
                    visible: dock.hasCompanion
                    Layout.fillWidth: true
                    Layout.topMargin: 2
                    spacing: 7
                    PillButton {
                        Layout.fillWidth: true
                        enabled: !readingModel.generatingCompanion
                        text: readingModel.generatingCompanion ? "正在重新生成…" : "重新生成伴读稿"
                        variant: "soft"
                        compact: true
                        implicitHeight: 30
                        onClicked: readingModel.generateCompanion(true)
                    }
                    PillButton {
                        Layout.fillWidth: true
                        enabled: !readingModel.generatingCompanion
                        text: "生成章节导图"
                        variant: "ghost"
                        compact: true
                        implicitHeight: 30
                        onClicked: readingModel.generateChapterMap()
                    }
                }

                Label {
                    visible: Boolean(dock.prof.goal)
                    Layout.fillWidth: true
                    text: String(dock.prof.goal || "")
                    font.pixelSize: Math.max(9, theme.fontSize - 3)
                    lineHeight: 1.5
                    color: theme.muted
                    wrapMode: Text.Wrap
                    maximumLineCount: 3
                    elide: Text.ElideRight
                }
            }
        }
        } // Flickable

        // Sticky bottom ask bar
        Rectangle {
            visible: readingModel.selectedUid.length > 0
            Layout.fillWidth: true
            Layout.preferredHeight: 1
            color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.08 : 0.14)
        }

        ColumnLayout {
            visible: readingModel.selectedUid.length > 0
            Layout.fillWidth: true
            Layout.leftMargin: 12
            Layout.rightMargin: 12
            Layout.topMargin: 8
            Layout.bottomMargin: 10
            spacing: 6

            RowLayout {
                visible: readingModel.activeSelectionBlockIds.length > 0
                Layout.fillWidth: true
                spacing: 6
                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: selBarLbl.implicitHeight + 8
                    radius: 8
                    color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.09 : 0.16)
                    Label {
                        id: selBarLbl
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.leftMargin: 8
                        anchors.rightMargin: 8
                        text: "已选：" + (readingModel.activeSelectionText || readingModel.activeSelectionBlockIds.join(", "))
                        font.pixelSize: Math.max(10, theme.fontSize - 2)
                        color: theme.foreground
                        elide: Text.ElideRight
                    }
                }
                PillButton {
                    text: "切回全章 ×"
                    compact: true
                    variant: "ghost"
                    implicitHeight: 24
                    horizontalPadding: 8
                    onClicked: readingModel.clearSelection()
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 7
                GlassInput {
                    id: askInput
                    Layout.fillWidth: true
                    fieldHeight: 34
                    pill: true
                    placeholderText: readingModel.activeSelectionBlockIds.length > 0
                                     ? "输入想问这段话的问题…"
                                     : "对全章或所选段落提问…"
                    onAccepted: {
                        if (!readingModel.toolRunning && text.trim().length > 0) {
                            readingModel.askCompanion(text, true)
                            text = ""
                        }
                    }
                }
                PillButton {
                    text: "追问"
                    compact: true
                    variant: "primary"
                    implicitHeight: 34
                    horizontalPadding: 14
                    enabled: !readingModel.toolRunning && askInput.text.trim().length > 0
                    onClicked: {
                        readingModel.askCompanion(askInput.text, true)
                        askInput.text = ""
                    }
                }
            }
        }
    } // root ColumnLayout

    // Wide GlassDialog for zooming rendered diagram/markdown (native Chromium scrolling)
    GlassDialog {
        id: toolZoomDialog
        width: Math.min((Overlay.overlay ? Overlay.overlay.width : 1180) - 48, 1140)
        height: Math.min((Overlay.overlay ? Overlay.overlay.height : 840) - 48, 820)
        dialogTitle: readingModel.activeToolLabel || "伴读详情"
        badgeText: dock.toolRes.cached ? "已缓存" : ""
        badgeVariant: "accent"

        bodyContent: Item {
            anchors.fill: parent

            DiagramWebView {
                visible: toolZoomDialog.opened && (dock.toolFig !== null || dock.toolSvgRaw.length > 0)
                anchors.fill: parent
                anchors.leftMargin: 16
                anchors.rightMargin: 16
                anchors.bottomMargin: 10
                figureData: dock.toolFig
                fallbackHtml: String(dock.toolRes.diagram_html || "")
                extraMarkdown: dock.toolMarkdown
                fillViewport: true
                wide: true
                compact: false
                onFocusBlockRequested: function(bid) {
                    toolZoomDialog.close()
                    dock.focusBlockRequested(bid, "")
                }
            }

            Flickable {
                visible: toolZoomDialog.opened && dock.toolFig === null && dock.toolSvgRaw.length === 0
                anchors.fill: parent
                anchors.leftMargin: 22
                anchors.rightMargin: 22
                anchors.bottomMargin: 12
                contentWidth: width
                contentHeight: zoomTextCol.implicitHeight + 16
                clip: true
                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                ColumnLayout {
                    id: zoomTextCol
                    width: parent.width
                    spacing: 14

                    TextEdit {
                        visible: dock.toolMarkdown.length > 0
                        Layout.fillWidth: true
                        readOnly: true
                        selectByMouse: true
                        wrapMode: TextEdit.Wrap
                        textFormat: TextEdit.RichText
                        text: dock.markdownToHtml(dock.toolMarkdown, dock.bodySize + 1)
                        font.family: dock.bodyFont
                        font.pixelSize: dock.bodySize + 1
                        color: theme.foreground
                        selectionColor: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.25 : 0.38)
                        selectedTextColor: theme.foreground
                    }
                }
            }
        }

        footerContent: [
            PillButton {
                visible: readingModel.canPinResult
                enabled: !readingModel.pinning
                text: readingModel.pinning ? "正在钉住…" : "钉住到段落"
                iconName: "plus"
                variant: "soft"
                onClicked: readingModel.pinCurrentResult()
            },
            Item { Layout.fillWidth: true },
            PillButton {
                text: "关闭"
                variant: "soft"
                onClicked: toolZoomDialog.close()
            }
        ]
    }
}
