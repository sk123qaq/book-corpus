import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

Item {
    id: root

    readonly property string serif: "Noto Serif CJK SC"
    readonly property var heroRecent: readingModel.shelfRecent.length > 0 ? readingModel.shelfRecent[0] : ({})
    readonly property var heroBook: bookByUid(heroRecent.uid || "")
    property string hoveredTermKey: ""
    readonly property var hoveredTermInfo: hoveredTermKey.length > 0
                                           ? ((readingModel.chapterTermDefs || ({}))[hoveredTermKey] || null)
                                           : null
    property string lightboxImageUrl: ""
    property string lightboxCaption: ""

    property var activeEditor: null
    property var pendingEditor: null
    property string pendingBlockId: ""
    property int pendingBlockIndex: -1
    property var selBlockIds: []
    property string selText: ""
    property bool selBarVisible: false
    property real selBarX: 24
    property real selBarY: 24
    property bool selQueryOpen: false
    property string flashedBlockId: ""
    property var expandedNoteIds: ({})
    property string _lastSelUid: ""
    property int _lastSelCh: 0

    Component.onCompleted: if (backend.gatewayReady && backend.hasValidWorkspace) readingModel.activate()

    Connections {
        target: backend
        function onStateChanged() {
            if (backend.activeTab === "reading" && backend.gatewayReady)
                readingModel.activate()
        }
    }

    Connections {
        target: readingModel
        function onBookChanged() {
            root.hideSelectionBar()
            root.expandedNoteIds = ({})
            root.flashedBlockId = ""
        }
        function onChapterChanged() {
            if (root._lastSelUid !== readingModel.selectedUid || root._lastSelCh !== readingModel.selectedChapterNum) {
                root._lastSelUid = readingModel.selectedUid
                root._lastSelCh = readingModel.selectedChapterNum
                root.hideSelectionBar()
                root.expandedNoteIds = ({})
                root.flashedBlockId = ""
            }
        }
        function onNotePinned(noteId, anchorBlockId) {
            if (noteId) {
                const next = ({})
                const keys = Object.keys(root.expandedNoteIds)
                for (let i = 0; i < keys.length; i++)
                    next[keys[i]] = root.expandedNoteIds[keys[i]]
                next[String(noteId)] = true
                root.expandedNoteIds = next
            }
            if (anchorBlockId)
                root.focusBlock(anchorBlockId)
        }
    }

    Timer {
        id: selBarTimer
        interval: 120
        repeat: false
        onTriggered: {
            const ed = root.pendingEditor
            if (!ed) return
            const txt = String(ed.selectedText || "").trim()
            if (!txt.length) return
            if (root.activeEditor && root.activeEditor !== ed) {
                root.activeEditor.deselect()
            }
            root.activeEditor = ed
            root.selBlockIds = root.pendingBlockId ? [root.pendingBlockId] : []
            root.selText = txt
            root.selQueryOpen = false
            root.positionSelectionBarForEditor(ed)
            root.selBarVisible = true
        }
    }

    Timer {
        id: flashTimer
        interval: 2200
        repeat: false
        onTriggered: root.flashedBlockId = ""
    }

    Shortcut {
        sequence: "Escape"
        enabled: backend.activeTab === "reading" && readingModel.viewMode === "reader" && root.selBarVisible
        onActivated: root.hideSelectionBar()
    }

    function formatChars(n) {
        const v = Number(n || 0)
        if (v >= 10000) return (v / 10000).toFixed(1).replace(/\.0$/, "") + " 万字"
        return v + " 字"
    }

    function coverPair(seed) {
        const pairs = [
            ["#5d1f26", "#2c1013"], ["#274156", "#101d29"], ["#7a5a22", "#3d2c0e"],
            ["#2e4a3e", "#14231c"], ["#4a3556", "#211629"], ["#6d3a2a", "#331a12"],
            ["#334155", "#171f2a"], ["#5c4632", "#2b1f14"], ["#2f4a44", "#14231f"],
            ["#71313d", "#341219"]
        ]
        const s = String(seed || "")
        let h = 0
        for (let i = 0; i < s.length; i++) h = (h * 31 + s.charCodeAt(i)) >>> 0
        return pairs[h % pairs.length]
    }

    function bookByUid(uid) {
        for (let i = 0; i < readingModel.shelfBooks.length; i++) {
            const b = readingModel.shelfBooks[i]
            if (b.uid === uid) return b
        }
        return ({})
    }

    function shelfMeta(b) {
        return (b.chapter_count || b.chapters || 0) + " 章 · " + formatChars(b.chars)
    }

    function escapeHtml(t) {
        return String(t || "").replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
    }

    function assetUrl(rel) {
        const r = String(rel || "").trim()
        if (!r || !readingModel.readingBaseUrl || !readingModel.selectedUid)
            return ""
        return readingModel.readingBaseUrl
               + "/api/asset?uid=" + encodeURIComponent(readingModel.selectedUid)
               + "&rel=" + encodeURIComponent(r)
    }

    function setHoveredTerm(link) {
        const s = String(link || "")
        if (s.indexOf("term:") === 0)
            hoveredTermKey = decodeURIComponent(s.slice(5))
        else
            hoveredTermKey = ""
    }

    function activateTermLink(link) {
        const s = String(link || "")
        if (s.indexOf("term:") !== 0)
            return
        const key = decodeURIComponent(s.slice(5))
        const info = (readingModel.chapterTermDefs || ({}))[key]
        readingModel.companionPanelOpen = true
        readingModel.clearToolResult()
        companionDock.stage = "during"
        if (info && Number(info.noteIdx) >= 0)
            companionDock.duringNoteIdx = Number(info.noteIdx)
        hoveredTermKey = ""
    }

    function richText(t) {
        const raw = String(t || "")
        const terms = readingModel.chapterTerms || []
        if (!raw || !terms.length)
            return escapeHtml(raw)
        const accentCss = String(theme.light ? Qt.darker(theme.accent, 1.25) : theme.accent)
        // Non-overlapping segment split so shorter terms never corrupt inserted <a> tags.
        let segments = [{ matched: false, text: raw }]
        for (let i = 0; i < terms.length; i++) {
            const term = String(terms[i] || "")
            if (term.length < 2) continue
            const next = []
            let matchedThisTerm = false
            for (let s = 0; s < segments.length; s++) {
                const seg = segments[s]
                if (seg.matched || matchedThisTerm) {
                    next.push(seg)
                    continue
                }
                const idx = seg.text.indexOf(term)
                if (idx >= 0) {
                    if (idx > 0)
                        next.push({ matched: false, text: seg.text.slice(0, idx) })
                    next.push({ matched: true, text: term })
                    const after = seg.text.slice(idx + term.length)
                    if (after.length > 0)
                        next.push({ matched: false, text: after })
                    matchedThisTerm = true
                } else {
                    next.push(seg)
                }
            }
            segments = next
        }
        let out = ""
        for (let j = 0; j < segments.length; j++) {
            const seg = segments[j]
            if (seg.matched) {
                out += '<a href="term:' + encodeURIComponent(seg.text)
                     + '" style="color:' + accentCss + ';text-decoration:underline;">'
                     + escapeHtml(seg.text) + '</a>'
            } else {
                out += escapeHtml(seg.text)
            }
        }
        return out
    }

    function richBlockHtml(rawText, isRich, lineHeightVal) {
        const lhPct = Math.round((lineHeightVal || backend.readerLineHeight || 1.85) * 100)
        const inner = isRich ? richText(rawText) : escapeHtml(rawText)
        return '<div style="line-height:' + lhPct + '%;">' + inner.replace(/\n/g, "<br>") + '</div>'
    }

    function actionLabel(action) {
        const map = {
            chapter_map: "知识地图",
            diagram: "图解此段",
            explain: "说透这句",
            translate: "词义/译注",
            critique: "拆解前提",
            ask: "问这段",
            checklist: "自检清单",
            failure_postmortem: "反例与失效复盘",
            narrative_clues: "叙事视角与伏笔线索",
            imagery: "意象、潜台词与细读",
            historical_dossier: "人物与名物档案",
            compare_context: "他书对照",
            concept_glossary: "核心概念与公式词典",
            boundary_check: "演进与适用边界",
            sparring_dossier: "学术交锋档案",
            counterexample_lab: "反例与现实检验",
            method_audit: "方法与样本局限",
            actor_incentives: "行动者激励与博弈",
            craft_notes: "工艺流派考据"
        }
        const k = String(action || "")
        return map[k] || k || "旁批"
    }

    function listOf(v) {
        return (v && v.length !== undefined && typeof v !== "string") ? v : []
    }

    function notesForBlock(bid, blkIdx) {
        const all = listOf(readingModel.assistNotes)
        if (!all.length) return []
        const blocks = listOf(readingModel.chapterBlocks)
        const firstId = blocks.length > 0 ? String((blocks[0] && blocks[0].id) || "") : ""
        const out = []
        for (let i = 0; i < all.length; i++) {
            const note = all[i]
            if (!note) continue
            const ids = listOf(note.block_ids)
            const anchor = ids.length > 0 ? String(ids[ids.length - 1] || "") : firstId
            if (anchor === bid || (!anchor && blkIdx === 0))
                out.push(note)
        }
        return out
    }

    function isNoteExpanded(noteId) {
        return Boolean(expandedNoteIds[String(noteId || "")])
    }

    function toggleNoteExpanded(noteId) {
        const k = String(noteId || "")
        if (!k) return
        const next = ({})
        const keys = Object.keys(expandedNoteIds)
        for (let i = 0; i < keys.length; i++)
            next[keys[i]] = expandedNoteIds[keys[i]]
        next[k] = !next[k]
        expandedNoteIds = next
    }

    function seedRelatedQuery(text) {
        const clean = String(text || "").replace(/^[#>\-\*\s]+/, "").replace(/\s+/g, " ").trim()
        if (clean.length <= 32) return clean
        const cut = clean.slice(0, 32)
        const punct = Math.max(cut.lastIndexOf("。"), cut.lastIndexOf("，"), cut.lastIndexOf("；"), cut.lastIndexOf(" "))
        return (punct >= 8 ? cut.slice(0, punct) : cut).trim()
    }

    function openRelatedInSearch(queryText) {
        const q = String(queryText || "").replace(/\s+/g, " ").trim()
        if (!q) {
            backend.showToast("请先输入或选中有效检索词", true)
            return
        }
        const firstBid = (selBlockIds && selBlockIds.length > 0) ? String(selBlockIds[0]) : ""
        let srcPath = ""
        let srcLine = 1
        const blocks = listOf(readingModel.chapterBlocks)
        for (let i = 0; i < blocks.length; i++) {
            if (String(blocks[i].id || "") === firstBid) {
                if (blocks[i].source_file)
                    srcPath = "books/" + readingModel.selectedUid + "/md/" + blocks[i].source_file
                if (Number(blocks[i].start_line) > 0)
                    srcLine = Number(blocks[i].start_line)
                break
            }
        }
        hideSelectionBar()
        backend.switchTab("search")
        searchModel.startRelated({
            uid: readingModel.selectedUid,
            book_title: readingModel.currentBook.title || readingModel.selectedUid,
            quote: q,
            path: srcPath,
            line: srcLine
        })
    }

    function hideSelectionBar() {
        selBarTimer.stop()
        selBarVisible = false
        selQueryOpen = false
    }

    function clampSelBar(rawX, rawY, anchorBottomY) {
        const bw = selectionBar.implicitWidth > 0 ? selectionBar.implicitWidth : 420
        const bh = selectionBar.implicitHeight > 0 ? selectionBar.implicitHeight : 44
        const maxX = Math.max(12, paperStage.width - bw - 12)
        selBarX = Math.max(12, Math.min(maxX, rawX - bw / 2))
        if (rawY > bh + 16)
            selBarY = rawY - bh - 10
        else
            selBarY = Math.min(Math.max(12, paperStage.height - bh - 12), (anchorBottomY || rawY + 24) + 10)
    }

    function positionSelectionBarForEditor(ed) {
        if (!ed || !paperStage) return
        const startPos = Math.min(ed.selectionStart, ed.selectionEnd)
        const r = ed.positionToRectangle(startPos)
        const pt = ed.mapToItem(paperStage, r.x, r.y)
        const ptEnd = ed.mapToItem(paperStage, r.x, r.y + r.height)
        clampSelBar(pt.x + Math.max(20, Math.min(180, ed.width * 0.25)), pt.y, ptEnd.y)
    }

    function triggerParagraphSelection(anchorItem, bid, btext, blkIdx, shiftHeld) {
        if (root.activeEditor) {
            root.activeEditor.deselect()
            root.activeEditor = null
        }
        const blocks = listOf(readingModel.chapterBlocks)
        if (shiftHeld && selBlockIds.length > 0 && blkIdx >= 0) {
            let firstIdx = blkIdx
            for (let i = 0; i < blocks.length; i++) {
                if (String(blocks[i].id || "") === String(selBlockIds[0])) {
                    firstIdx = i
                    break
                }
            }
            const lo = Math.min(firstIdx, blkIdx)
            const hi = Math.max(firstIdx, blkIdx)
            const ids = []
            const txts = []
            for (let j = lo; j <= hi; j++) {
                const b = blocks[j]
                if (!b) continue
                const id = String(b.id || "")
                if (id) ids.push(id)
                const t = String(b.clean_text || b.text || "").trim()
                if (t) txts.push(t)
            }
            selBlockIds = ids
            selText = txts.join("\n")
        } else {
            selBlockIds = bid ? [bid] : []
            selText = String(btext || "").trim()
        }
        selQueryOpen = false
        if (anchorItem && paperStage) {
            const pt = anchorItem.mapToItem(paperStage, anchorItem.width / 2, 0)
            const ptBot = anchorItem.mapToItem(paperStage, anchorItem.width / 2, anchorItem.height)
            clampSelBar(pt.x - 120, pt.y, ptBot.y)
        }
        selBarVisible = true
    }

    function focusBlock(bid) {
        const target = String(bid || "").trim()
        if (!target) return
        const blocks = listOf(readingModel.chapterBlocks)
        let idx = -1
        for (let i = 0; i < blocks.length; i++) {
            if (String(blocks[i].id || "") === target) {
                idx = i
                break
            }
        }
        if (idx < 0) return
        const item = blocksRepeater.itemAt(idx)
        if (item) {
            const pt = item.mapToItem(blocksCol, 0, 0)
            const maxY = Math.max(0, readerFlickable.contentHeight - readerFlickable.height)
            const nextY = Math.max(0, Math.min(maxY, pt.y - Math.max(40, readerFlickable.height * 0.28)))
            readerFlickable.contentY = nextY
        }
        root.flashedBlockId = target
        flashTimer.restart()
    }

    function chapterIndex() {
        for (let i = 0; i < readingModel.chapters.length; i++)
            if (Number(readingModel.chapters[i].n) === Number(readingModel.selectedChapterNum)) return i
        return -1
    }

    function neighborChapter(delta) {
        const i = chapterIndex()
        const j = i + delta
        if (i < 0 || j < 0 || j >= readingModel.chapters.length) return 0
        return Number(readingModel.chapters[j].n) || 0
    }

    function whereText() {
        if (readingModel.viewMode === "shelf")
            return "我的书架 · " + readingModel.filteredShelfBooks.length + " 本可读"
        if (readingModel.viewMode === "catalog")
            return "全库书目 · " + readingModel.catalogBooks.length + " 条"
        if (readingModel.selectedUid.length > 0)
            return "《" + (readingModel.currentBook.title || readingModel.selectedUid) + "》 · 第 " + readingModel.selectedChapterNum + " 章"
        return "阅读"
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.leftMargin: 24
        anchors.rightMargin: 22
        anchors.topMargin: 12
        anchors.bottomMargin: 14
        spacing: 12

        // Frosted sub-navigation bar (no duplicate refresh button)
        GlassCard {
            Layout.fillWidth: true
            Layout.preferredHeight: 48
            cardRadius: 16

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 9
                anchors.rightMargin: 10
                spacing: 8

                SegmentedBar {
                    currentKey: readingModel.viewMode
                    items: [
                        { key: "shelf", label: "书架", icon: "grid" },
                        { key: "catalog", label: "书目", icon: "list" },
                        { key: "reader", label: "阅读", icon: "book" }
                    ]
                    onSelected: function(key) { readingModel.viewMode = key }
                }

                Item { Layout.fillWidth: true }

                Label {
                    text: root.whereText()
                    font.pixelSize: Math.max(10, theme.fontSize - 2)
                    color: theme.muted
                    elide: Text.ElideRight
                    Layout.maximumWidth: 320
                }

                TypographyPopover {
                    visible: readingModel.viewMode === "reader"
                }

                PillButton {
                    visible: readingModel.viewMode === "reader"
                    text: "章节轨"
                    iconName: "list"
                    compact: true
                    variant: readingModel.chapterPanelOpen ? "teal" : "ghost"
                    toolTipText: readingModel.chapterPanelOpen ? "收起章节轨" : "展开章节轨"
                    onClicked: readingModel.chapterPanelOpen = !readingModel.chapterPanelOpen
                }

                PillButton {
                    visible: readingModel.viewMode === "reader"
                    text: "伴读坞"
                    iconName: "sparkles"
                    compact: true
                    variant: readingModel.companionPanelOpen ? "teal" : "ghost"
                    toolTipText: readingModel.companionPanelOpen ? "收起伴读坞" : "展开读前 / 读中 / 读后伴读坞"
                    onClicked: readingModel.companionPanelOpen = !readingModel.companionPanelOpen
                }
            }
        }

        StackLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            currentIndex: readingModel.viewMode === "catalog" ? 1
                        : (readingModel.viewMode === "reader" ? 2 : 0)

            // 0: 书架（默认且仅展示封面墙，无重复的列表切换按钮）
            Item {
                ColumnLayout {
                    anchors.fill: parent
                    spacing: 14

                    // 继续读 hero glass card
                    GlassCard {
                        visible: readingModel.shelfRecent.length > 0
                                 && readingModel.shelfQuery.trim().length === 0
                                 && Object.keys(root.heroBook).length > 0
                        Layout.fillWidth: true
                        Layout.preferredHeight: 140
                        cardRadius: 20

                        SoftGlow {
                            anchors.fill: parent
                            glowColor: theme.accent
                            glowAlpha: theme.light ? 0.16 : 0.18
                            centerX: 0.90
                            centerY: -0.10
                            radiusPx: 260
                        }

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 22
                            anchors.rightMargin: 22
                            anchors.topMargin: 16
                            anchors.bottomMargin: 16
                            spacing: 20

                            // Hero book cover
                            Rectangle {
                                Layout.preferredWidth: 76
                                Layout.preferredHeight: 104
                                radius: 9
                                clip: true
                                gradient: Gradient {
                                    orientation: Gradient.Vertical
                                    GradientStop { position: 0.0; color: root.coverPair(root.heroBook.uid || root.heroRecent.uid || "")[0] }
                                    GradientStop { position: 1.0; color: root.coverPair(root.heroBook.uid || root.heroRecent.uid || "")[1] }
                                }
                                Rectangle {
                                    anchors.left: parent.left
                                    anchors.top: parent.top
                                    anchors.bottom: parent.bottom
                                    width: 4
                                    color: Qt.rgba(1, 1, 1, 0.22)
                                }
                                ColumnLayout {
                                    anchors.fill: parent
                                    anchors.margins: 9
                                    spacing: 4
                                    Label {
                                        text: root.heroBook.author || ""
                                        font.pixelSize: 8
                                        color: Qt.rgba(1, 1, 1, 0.85)
                                        elide: Text.ElideRight
                                        Layout.fillWidth: true
                                    }
                                    Label {
                                        text: root.heroBook.title || ""
                                        font.family: root.serif
                                        font.pixelSize: 13
                                        font.weight: Font.Bold
                                        color: "white"
                                        wrapMode: Text.Wrap
                                        maximumLineCount: 3
                                        elide: Text.ElideRight
                                        Layout.fillWidth: true
                                    }
                                }
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 4
                                Label {
                                    text: "继续读"
                                    font.pixelSize: Math.max(10, theme.fontSize - 2)
                                    font.weight: Font.DemiBold
                                    color: theme.light ? Qt.darker(theme.accent, 1.30) : theme.accent
                                }
                                Label {
                                    text: "《" + (root.heroBook.title || "") + "》"
                                    font.family: root.serif
                                    font.pixelSize: theme.fontSize + 10
                                    font.weight: Font.Bold
                                    color: theme.foreground
                                    elide: Text.ElideRight
                                    Layout.fillWidth: true
                                }
                                Label {
                                    text: "第 " + (root.heroRecent.n || "") + " 章「" + (root.heroRecent.title || "") + "」"
                                          + (root.heroBook.author ? (" · " + root.heroBook.author) : "")
                                          + (root.heroBook.chapters || root.heroBook.chapter_count ? (" · " + root.shelfMeta(root.heroBook)) : "")
                                    font.pixelSize: Math.max(11, theme.fontSize - 1)
                                    color: theme.muted
                                    elide: Text.ElideRight
                                    Layout.fillWidth: true
                                }
                                Rectangle {
                                    Layout.preferredWidth: 240
                                    Layout.preferredHeight: 6
                                    Layout.topMargin: 4
                                    radius: 3
                                    color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.10)
                                    Rectangle {
                                        anchors.left: parent.left
                                        anchors.top: parent.top
                                        anchors.bottom: parent.bottom
                                        width: parent.width * Math.min(1, Math.max(0.04,
                                            Number(root.heroRecent.n || 0)
                                            / Math.max(1, Number(root.heroBook.chapters || root.heroBook.chapter_count || 1))))
                                        radius: 3
                                        color: theme.accent
                                    }
                                }
                                Label {
                                    readonly property int curN: Number(root.heroRecent.n || 0)
                                    readonly property int totN: Math.max(1, Number(root.heroBook.chapters || root.heroBook.chapter_count || 1))
                                    text: "全书第 " + curN + " 章 / 共 " + totN + " 章 · 已读 " + ((curN / totN) * 100).toFixed(1) + "%"
                                    font.pixelSize: Math.max(10, theme.fontSize - 3)
                                    color: theme.muted
                                }
                            }

                            PillButton {
                                text: "翻开续读"
                                variant: "primary"
                                horizontalPadding: 22
                                onClicked: readingModel.openBook(root.heroRecent.uid || "",
                                                                   Number(root.heroRecent.n || 0))
                            }
                        }
                    }

                    // Search toolbar (no 封面墙/列表 toggle)
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 12

                        Rectangle {
                            Layout.preferredWidth: 340
                            Layout.preferredHeight: 36
                            radius: 18
                            color: theme.light ? Qt.rgba(1, 0.992, 0.980, 0.78) : Qt.rgba(theme.surface.r, theme.surface.g, theme.surface.b, 0.72)
                            border.width: 1
                            border.color: shelfSearchInput.activeFocus
                                          ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.45)
                                          : Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.10 : 0.18)

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 13
                                anchors.rightMargin: 12
                                spacing: 8
                                AppIcon { name: "search"; iconSize: 15; iconColor: theme.muted }
                                TextInput {
                                    id: shelfSearchInput
                                    Layout.fillWidth: true
                                    color: theme.foreground
                                    font.pixelSize: Math.max(11, theme.fontSize - 1)
                                    clip: true
                                    selectByMouse: true
                                    text: readingModel.shelfQuery
                                    onTextChanged: readingModel.shelfQuery = text
                                    Label {
                                        visible: !parent.text.length && !parent.activeFocus
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: "搜书架（书名、作者、分类、编号）…"
                                        color: theme.muted
                                        font.pixelSize: parent.font.pixelSize
                                    }
                                }
                            }
                        }

                        Label {
                            text: (readingModel.busy && readingModel.shelfBooks.length === 0)
                                  ? "正在读取书架…"
                                  : (readingModel.filteredShelfBooks.length + " 本可读")
                            font.pixelSize: Math.max(10, theme.fontSize - 2)
                            color: theme.muted
                        }

                        BusyIndicator {
                            visible: readingModel.busy && readingModel.shelfBooks.length === 0
                            running: visible
                            Layout.preferredWidth: 18
                            Layout.preferredHeight: 18
                            Material.accent: theme.accent
                        }
                        Item { Layout.fillWidth: true }
                    }

                    // Cover wall grid (sole default view)
                    GridView {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        cellWidth: Math.max(200, Math.floor(width / Math.max(2, Math.floor(width / 238))))
                        cellHeight: 204
                        model: readingModel.filteredShelfBooks
                        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                        delegate: Item {
                            required property var modelData
                            width: GridView.view.cellWidth
                            height: GridView.view.cellHeight

                            GlassCard {
                                anchors.fill: parent
                                anchors.margins: 7
                                cardRadius: 16
                                hovered: cardMa.containsMouse

                                ColumnLayout {
                                    anchors.fill: parent
                                    anchors.margins: 10
                                    spacing: 8

                                    Rectangle {
                                        Layout.fillWidth: true
                                        Layout.preferredHeight: 132
                                        radius: 11
                                        clip: true
                                        gradient: Gradient {
                                            orientation: Gradient.Vertical
                                            GradientStop { position: 0.0; color: root.coverPair(modelData.uid || modelData.title || "")[0] }
                                            GradientStop { position: 1.0; color: root.coverPair(modelData.uid || modelData.title || "")[1] }
                                        }
                                        Rectangle {
                                            anchors.left: parent.left
                                            anchors.top: parent.top
                                            anchors.bottom: parent.bottom
                                            width: 4
                                            color: Qt.rgba(1, 1, 1, 0.22)
                                        }
                                        ColumnLayout {
                                            anchors.fill: parent
                                            anchors.margins: 11
                                            spacing: 5
                                            Label {
                                                text: modelData.author || "未知作者"
                                                font.pixelSize: 9
                                                color: Qt.rgba(1, 1, 1, 0.85)
                                                elide: Text.ElideRight
                                                Layout.fillWidth: true
                                            }
                                            Label {
                                                text: modelData.title || modelData.uid
                                                font.family: root.serif
                                                font.pixelSize: theme.fontSize + 2
                                                font.weight: Font.Bold
                                                color: "white"
                                                wrapMode: Text.Wrap
                                                maximumLineCount: 3
                                                elide: Text.ElideRight
                                                Layout.fillWidth: true
                                            }
                                            Item { Layout.fillHeight: true }
                                            Label {
                                                text: modelData.subject || ""
                                                font.pixelSize: 9
                                                color: Qt.rgba(1, 1, 1, 0.78)
                                                visible: (modelData.subject || "").length > 0
                                                elide: Text.ElideRight
                                                Layout.fillWidth: true
                                            }
                                        }
                                    }

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        Layout.leftMargin: 3
                                        Layout.rightMargin: 3
                                        spacing: 2
                                        Label {
                                            text: modelData.title || modelData.uid
                                            font.pixelSize: Math.max(11, theme.fontSize)
                                            font.weight: Font.DemiBold
                                            color: theme.foreground
                                            elide: Text.ElideRight
                                            Layout.fillWidth: true
                                        }
                                        RowLayout {
                                            Layout.fillWidth: true
                                            spacing: 6
                                            Label {
                                                text: root.shelfMeta(modelData)
                                                font.pixelSize: Math.max(10, theme.fontSize - 3)
                                                color: theme.light ? Qt.darker(theme.accent, 1.15) : theme.accent
                                                Layout.fillWidth: true
                                                elide: Text.ElideRight
                                            }
                                            Rectangle {
                                                visible: readingModel.shelfRecent.length > 0
                                                         && readingModel.shelfRecent[0].uid === modelData.uid
                                                implicitWidth: rtBadgeLbl.implicitWidth + 12
                                                implicitHeight: 16
                                                radius: 8
                                                color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.13)
                                                Label {
                                                    id: rtBadgeLbl
                                                    anchors.centerIn: parent
                                                    text: "读至第 " + (readingModel.shelfRecent.length > 0 ? readingModel.shelfRecent[0].n : "") + " 章"
                                                    font.pixelSize: Math.max(9, theme.fontSize - 4)
                                                    font.weight: Font.DemiBold
                                                    color: theme.light ? Qt.darker(theme.accent, 1.30) : theme.accent
                                                }
                                            }
                                        }
                                    }
                                }

                                MouseArea {
                                    id: cardMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: readingModel.openBook(modelData.uid || "", 0)
                                }
                            }
                        }
                    }

                    Label {
                        visible: !readingModel.busy && readingModel.filteredShelfBooks.length === 0
                        Layout.alignment: Qt.AlignHCenter
                        Layout.bottomMargin: 40
                        text: readingModel.shelfBooks.length === 0 ? "书架还是空的" : "没有匹配的书，换个关键词试试"
                        color: theme.muted
                    }
                }
            }

            // 1: 书目（分类筛选 + 玻璃长表）
            Item {
                ColumnLayout {
                    anchors.fill: parent
                    spacing: 12

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 10

                        Rectangle {
                            Layout.preferredWidth: 360
                            Layout.preferredHeight: 36
                            radius: 18
                            color: theme.light ? Qt.rgba(1, 0.992, 0.980, 0.78) : Qt.rgba(theme.surface.r, theme.surface.g, theme.surface.b, 0.72)
                            border.width: 1
                            border.color: catSearchInput.activeFocus
                                          ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.45)
                                          : Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.10 : 0.18)

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 13
                                anchors.rightMargin: 12
                                spacing: 8
                                AppIcon { name: "search"; iconSize: 15; iconColor: theme.muted }
                                TextInput {
                                    id: catSearchInput
                                    Layout.fillWidth: true
                                    color: theme.foreground
                                    font.pixelSize: Math.max(11, theme.fontSize - 1)
                                    clip: true
                                    selectByMouse: true
                                    text: readingModel.catalogQuery
                                    onTextChanged: readingModel.catalogQuery = text
                                    onAccepted: readingModel.refreshCatalog()
                                    Label {
                                        visible: !parent.text.length && !parent.activeFocus
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: "按书名、作者或分类搜索全库书目…"
                                        color: theme.muted
                                        font.pixelSize: parent.font.pixelSize
                                    }
                                }
                            }
                        }

                        PillButton {
                            text: "查询"
                            variant: "primary"
                            horizontalPadding: 20
                            onClicked: readingModel.refreshCatalog()
                        }

                        Label {
                            text: "共 " + readingModel.catalogBooks.length + " 条"
                            font.pixelSize: Math.max(10, theme.fontSize - 2)
                            color: theme.muted
                        }
                        Item { Layout.fillWidth: true }
                    }

                    Flow {
                        Layout.fillWidth: true
                        spacing: 7
                        visible: readingModel.subjects.length > 0
                        Repeater {
                            model: ["__all__"].concat(readingModel.subjects)
                            delegate: Rectangle {
                                required property var modelData
                                readonly property string subjVal: modelData === "__all__" ? "" : String(modelData)
                                readonly property bool active: readingModel.catalogSubject === subjVal
                                width: chipLbl.implicitWidth + 26
                                height: 28
                                radius: 14
                                gradient: active ? subjGrad : null
                                color: active ? "transparent"
                                              : (chipMa.containsMouse
                                                 ? (theme.light ? "#fffdfa" : theme.surfaceAlt)
                                                 : (theme.light ? Qt.rgba(1, 0.992, 0.980, 0.72) : theme.surface))
                                border.color: active ? "transparent"
                                                     : Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.09 : 0.16)
                                border.width: 1

                                Gradient {
                                    id: subjGrad
                                    orientation: Gradient.Horizontal
                                    GradientStop { position: 0.0; color: Qt.lighter(theme.accent, 1.06) }
                                    GradientStop { position: 1.0; color: Qt.darker(theme.accent, 1.18) }
                                }

                                Label {
                                    id: chipLbl
                                    anchors.centerIn: parent
                                    text: modelData === "__all__" ? "全部分类" : String(modelData)
                                    font.pixelSize: Math.max(10, theme.fontSize - 2)
                                    font.weight: active ? Font.DemiBold : Font.Normal
                                    color: active ? theme.accentForeground : theme.muted
                                }
                                MouseArea {
                                    id: chipMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: readingModel.catalogSubject = subjVal
                                }
                            }
                        }
                    }

                    GlassCard {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        cardRadius: 18

                        ColumnLayout {
                            anchors.fill: parent
                            spacing: 0

                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 36
                                color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.045 : 0.08)
                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 16
                                    anchors.rightMargin: 16
                                    spacing: 12
                                    Label { text: "编号"; Layout.preferredWidth: 74; font.pixelSize: Math.max(10, theme.fontSize - 3); color: theme.muted }
                                    Label { text: "书名"; Layout.fillWidth: true; font.pixelSize: Math.max(10, theme.fontSize - 3); color: theme.muted }
                                    Label { text: "作者"; Layout.preferredWidth: 150; font.pixelSize: Math.max(10, theme.fontSize - 3); color: theme.muted }
                                    Label { text: "章数"; Layout.preferredWidth: 68; font.pixelSize: Math.max(10, theme.fontSize - 3); color: theme.muted }
                                    Label { text: "字数"; Layout.preferredWidth: 96; font.pixelSize: Math.max(10, theme.fontSize - 3); color: theme.muted }
                                    Label { text: "分类"; Layout.preferredWidth: 112; font.pixelSize: Math.max(10, theme.fontSize - 3); color: theme.muted }
                                    Label { text: "操作"; Layout.preferredWidth: 68; horizontalAlignment: Text.AlignRight; font.pixelSize: Math.max(10, theme.fontSize - 3); color: theme.muted }
                                }
                            }

                            ListView {
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                clip: true
                                model: readingModel.catalogBooks
                                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                                delegate: Rectangle {
                                    required property var modelData
                                    width: ListView.view.width
                                    height: 46
                                    color: cMa.containsMouse
                                           ? (theme.light ? Qt.rgba(1, 0.992, 0.980, 0.72) : Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.10))
                                           : "transparent"

                                    Rectangle {
                                        anchors.top: parent.top
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        height: 1
                                        color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.065 : 0.10)
                                    }

                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: 16
                                        anchors.rightMargin: 16
                                        spacing: 12
                                        Label {
                                            text: modelData.uid || ""
                                            Layout.preferredWidth: 74
                                            font.family: "monospace"
                                            color: theme.light ? Qt.darker(theme.accent, 1.30) : theme.accent
                                            font.pixelSize: Math.max(10, theme.fontSize - 2)
                                        }
                                        Label {
                                            text: modelData.title || ""
                                            Layout.fillWidth: true
                                            elide: Text.ElideRight
                                            color: theme.foreground
                                            font.weight: Font.DemiBold
                                        }
                                        Label { text: modelData.author || ""; Layout.preferredWidth: 150; color: theme.muted; font.pixelSize: Math.max(11, theme.fontSize - 2); elide: Text.ElideRight }
                                        Label { text: (modelData.chapters || modelData.chapter_count || 0) + " 章"; Layout.preferredWidth: 68; font.pixelSize: Math.max(11, theme.fontSize - 2); color: theme.muted }
                                        Label { text: root.formatChars(modelData.chars); Layout.preferredWidth: 96; font.pixelSize: Math.max(11, theme.fontSize - 2); color: theme.muted }
                                        Label { text: modelData.subject || modelData.category || ""; Layout.preferredWidth: 112; font.pixelSize: Math.max(11, theme.fontSize - 2); color: theme.muted; elide: Text.ElideRight }
                                        PillButton {
                                            Layout.preferredWidth: 62
                                            implicitHeight: 26
                                            text: "翻开"
                                            compact: true
                                            horizontalPadding: 10
                                            variant: cMa.containsMouse ? "teal" : "soft"
                                            onClicked: readingModel.openBook(modelData.uid || "", 0)
                                        }
                                    }
                                    MouseArea {
                                        id: cMa
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        z: -1
                                        onClicked: readingModel.openBook(modelData.uid || "", 0)
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // 2: 阅读（章节轨 + 纸面舞台 + 按需点击「伴读坞」展开的读前/读中/读后）
            Item {
                RowLayout {
                    anchors.fill: parent
                    spacing: 14

                    // 章节轨
                    GlassCard {
                        visible: readingModel.chapterPanelOpen
                        Layout.preferredWidth: 250
                        Layout.fillHeight: true
                        cardRadius: 18

                        ColumnLayout {
                            anchors.fill: parent
                            spacing: 0

                            RowLayout {
                                Layout.fillWidth: true
                                Layout.leftMargin: 14
                                Layout.rightMargin: 14
                                Layout.topMargin: 14
                                Layout.bottomMargin: 12
                                spacing: 11

                                Rectangle {
                                    Layout.preferredWidth: 40
                                    Layout.preferredHeight: 54
                                    radius: 6
                                    clip: true
                                    gradient: Gradient {
                                        orientation: Gradient.Vertical
                                        GradientStop { position: 0.0; color: root.coverPair(readingModel.selectedUid || readingModel.currentBook.title || "")[0] }
                                        GradientStop { position: 1.0; color: root.coverPair(readingModel.selectedUid || readingModel.currentBook.title || "")[1] }
                                    }
                                    Rectangle {
                                        anchors.left: parent.left
                                        anchors.top: parent.top
                                        anchors.bottom: parent.bottom
                                        width: 3
                                        color: Qt.rgba(1, 1, 1, 0.22)
                                    }
                                    Label {
                                        anchors.centerIn: parent
                                        width: parent.width - 8
                                        text: readingModel.currentBook.title || ""
                                        font.family: root.serif
                                        font.pixelSize: 7
                                        font.weight: Font.Bold
                                        color: "white"
                                        wrapMode: Text.Wrap
                                        maximumLineCount: 3
                                        horizontalAlignment: Text.AlignHCenter
                                    }
                                }

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 2
                                    Label {
                                        text: readingModel.currentBook.title || "未选书籍"
                                        font.weight: Font.DemiBold
                                        color: theme.foreground
                                        elide: Text.ElideRight
                                        Layout.fillWidth: true
                                    }
                                    Label {
                                        text: (readingModel.currentBook.author || "") + (readingModel.chapters.length > 0 ? (" · " + readingModel.chapters.length + " 章") : "")
                                        font.pixelSize: Math.max(10, theme.fontSize - 3)
                                        color: theme.muted
                                        elide: Text.ElideRight
                                        Layout.fillWidth: true
                                    }
                                }
                            }

                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 1
                                color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.075 : 0.12)
                            }

                            ListView {
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                Layout.leftMargin: 8
                                Layout.rightMargin: 8
                                Layout.topMargin: 7
                                Layout.bottomMargin: 10
                                clip: true
                                spacing: 2
                                model: readingModel.chapters
                                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
                                currentIndex: root.chapterIndex()

                                delegate: Rectangle {
                                    required property var modelData
                                    readonly property int chNum: Number(modelData.n || modelData.ordinal || 0)
                                    readonly property bool sel: chNum === readingModel.selectedChapterNum
                                    readonly property bool done: Number(modelData.ops_count || 0) > 0
                                    width: ListView.view.width
                                    height: chCol.implicitHeight + 16
                                    radius: 11
                                    border.width: sel ? 1 : 0
                                    border.color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.24)
                                    gradient: sel ? chSelGrad : null
                                    color: sel ? "transparent"
                                               : (chMa.containsMouse
                                                  ? (theme.light ? Qt.rgba(1, 0.992, 0.980, 0.65) : Qt.rgba(theme.surfaceAlt.r, theme.surfaceAlt.g, theme.surfaceAlt.b, 0.55))
                                                  : "transparent")

                                    Gradient {
                                        id: chSelGrad
                                        orientation: Gradient.Horizontal
                                        GradientStop { position: 0.0; color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.18 : 0.24) }
                                        GradientStop { position: 1.0; color: Qt.rgba(theme.surface.r, theme.surface.g, theme.surface.b, theme.light ? 0.80 : 0.55) }
                                    }

                                    RowLayout {
                                        id: chCol
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.verticalCenter: parent.verticalCenter
                                        anchors.leftMargin: 10
                                        anchors.rightMargin: 10
                                        spacing: 9

                                        Rectangle {
                                            Layout.preferredWidth: 9
                                            Layout.preferredHeight: 9
                                            radius: 5
                                            color: sel ? theme.accent : (done ? (theme.light ? "#6ab5a2" : theme.success) : "transparent")
                                            border.color: sel ? theme.accent : (done ? (theme.light ? "#6ab5a2" : theme.success) : theme.muted)
                                            border.width: 1.8
                                        }

                                        ColumnLayout {
                                            Layout.fillWidth: true
                                            spacing: 1
                                            Label {
                                                text: modelData.title || modelData.stem || ("第 " + chNum + " 章")
                                                font.pixelSize: Math.max(11, theme.fontSize - 1)
                                                font.weight: sel ? Font.DemiBold : Font.Normal
                                                color: sel ? (theme.light ? Qt.darker(theme.accent, 1.45) : theme.foreground)
                                                           : (done ? theme.foreground : theme.muted)
                                                elide: Text.ElideRight
                                                Layout.fillWidth: true
                                            }
                                            Label {
                                                text: (modelData.minutes || 1) + " 分钟"
                                                      + (modelData.has_map ? " · 含导图" : "")
                                                font.pixelSize: Math.max(9, theme.fontSize - 3)
                                                color: theme.muted
                                            }
                                        }

                                        Rectangle {
                                            visible: Number(modelData.note_count || 0) > 0
                                            implicitWidth: ntLbl.implicitWidth + 10
                                            implicitHeight: 16
                                            radius: 8
                                            color: Qt.rgba(0.843, 0.510, 0.494, 0.17)
                                            Label {
                                                id: ntLbl
                                                anchors.centerIn: parent
                                                text: modelData.note_count + " 批注"
                                                font.pixelSize: 9
                                                color: theme.light ? "#a35652" : "#e5a3a0"
                                            }
                                        }
                                    }
                                    MouseArea {
                                        id: chMa
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: readingModel.selectChapter(chNum)
                                    }
                                }
                            }
                        }
                    }

                    // 纸面舞台
                    GlassCard {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        cardRadius: 20

                        SoftGlow {
                            anchors.fill: parent
                            glowColor: theme.accent
                            glowAlpha: theme.light ? 0.11 : 0.14
                            centerX: 0.90
                            centerY: -0.05
                            radiusPx: 260
                        }

                        Rectangle {
                            id: paperStage
                            anchors.fill: parent
                            anchors.margins: 13
                            radius: 15
                            color: theme.light ? Qt.rgba(1.0, 0.992, 0.980, 0.94) : Qt.rgba(theme.surface.r, theme.surface.g, theme.surface.b, 0.90)
                            border.width: 1
                            border.color: theme.light ? Qt.rgba(1, 1, 1, 0.96) : Qt.rgba(1, 1, 1, 0.10)
                            clip: true

                            ColumnLayout {
                                anchors.fill: parent
                                spacing: 0

                                // Paper header
                                ColumnLayout {
                                    Layout.fillWidth: true
                                    Layout.leftMargin: 28
                                    Layout.rightMargin: 28
                                    Layout.topMargin: 16
                                    spacing: 8

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 8
                                        Label { text: readingModel.currentBook.title || ""; color: theme.muted; font.pixelSize: Math.max(10, theme.fontSize - 2) }
                                        Label {
                                            visible: (readingModel.currentBook.subject || readingModel.currentBook.category || "").length > 0
                                            text: "·"
                                            color: theme.muted
                                        }
                                        Label { text: readingModel.currentBook.subject || readingModel.currentBook.category || ""; color: theme.muted; font.pixelSize: Math.max(10, theme.fontSize - 2) }
                                        GlassChip {
                                            visible: (readingModel.readingProfile.name || "").length > 0
                                            text: readingModel.readingProfile.name || ""
                                            variant: "accent"
                                            chipHeight: 21
                                        }
                                        Item { Layout.fillWidth: true }
                                        Label {
                                            visible: readingModel.chapterBlocks.length === 0
                                            text: readingModel.busy ? "正在加载章节…" : "从书架或书目选择一本书开始阅读"
                                            color: theme.muted
                                            font.pixelSize: Math.max(10, theme.fontSize - 2)
                                        }
                                    }

                                    Label {
                                        visible: readingModel.chapterBlocks.length > 0
                                        text: readingModel.chapterInfo.title || ""
                                        font.family: backend.readerFontFamily
                                        font.pixelSize: backend.readerFontSize + 10
                                        font.weight: Font.Bold
                                        color: theme.foreground
                                        wrapMode: Text.Wrap
                                        Layout.fillWidth: true
                                    }

                                    RowLayout {
                                        visible: readingModel.chapterBlocks.length > 0
                                        Layout.fillWidth: true
                                        spacing: 16
                                        Label { text: "<b>" + root.formatChars(readingModel.chapterInfo.chars) + "</b>"; textFormat: Text.RichText; font.pixelSize: Math.max(10, theme.fontSize - 2); color: theme.muted }
                                        Label { text: "约 <b>" + (readingModel.chapterInfo.minutes || 1) + "</b> 分钟"; textFormat: Text.RichText; font.pixelSize: Math.max(10, theme.fontSize - 2); color: theme.muted }
                                        Label { text: "<b>" + readingModel.chapterParas + "</b> 段"; textFormat: Text.RichText; font.pixelSize: Math.max(10, theme.fontSize - 2); color: theme.muted }
                                        Label {
                                            visible: readingModel.chapterTerms.length > 0
                                            text: "术语高亮已开启"
                                            color: theme.light ? Qt.darker(theme.accent, 1.30) : theme.accent
                                            font.pixelSize: Math.max(10, theme.fontSize - 2)
                                        }
                                        Item { Layout.fillWidth: true }
                                        PillButton {
                                            visible: readingModel.assistNotes.length > 0
                                            text: "旁批 (" + readingModel.assistNotes.length + ")"
                                            compact: true
                                            implicitHeight: 24
                                            horizontalPadding: 10
                                            variant: readingModel.showPins ? "teal" : "ghost"
                                            toolTipText: readingModel.showPins ? "隐藏正文旁的批注卡片" : "显示正文旁的批注卡片"
                                            onClicked: readingModel.showPins = !readingModel.showPins
                                        }
                                    }
                                }

                                Rectangle {
                                    visible: readingModel.chapterBlocks.length > 0
                                    Layout.fillWidth: true
                                    Layout.leftMargin: 28
                                    Layout.rightMargin: 28
                                    Layout.topMargin: 12
                                    Layout.preferredHeight: 1
                                    color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.08 : 0.14)
                                }

                                // Scrollable paper body
                                Flickable {
                                    id: readerFlickable
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    contentWidth: width
                                    contentHeight: blocksCol.implicitHeight + 56
                                    clip: true
                                    ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                                    TapHandler {
                                        onTapped: root.hideSelectionBar()
                                    }

                                    ColumnLayout {
                                        id: blocksCol
                                        width: Math.min(parent.width - 52, 650)
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        anchors.top: parent.top
                                        anchors.topMargin: 18
                                        spacing: 13

                                        Repeater {
                                            id: blocksRepeater
                                            model: readingModel.chapterBlocks
                                            delegate: Item {
                                                id: blkItem
                                                required property var modelData
                                                required property int index
                                                Layout.fillWidth: true
                                                implicitHeight: blkCol.implicitHeight + 6
                                                readonly property string blkId: String(modelData.id || "")
                                                readonly property string bk: String(modelData.kind || "paragraph")
                                                readonly property string btext: String(modelData.clean_text || modelData.text || "")
                                                readonly property bool isSelected: blkId.length > 0 && root.selBlockIds.indexOf(blkId) >= 0
                                                readonly property bool isFlashed: blkId.length > 0 && root.flashedBlockId === blkId
                                                readonly property var pinnedNotes: root.notesForBlock(blkId, index)

                                                HoverHandler {
                                                    id: blkHover
                                                }

                                                Rectangle {
                                                    visible: blkItem.isFlashed || blkItem.isSelected
                                                    anchors.fill: parent
                                                    anchors.leftMargin: -10
                                                    anchors.rightMargin: -10
                                                    anchors.topMargin: -4
                                                    anchors.bottomMargin: -2
                                                    radius: 10
                                                    color: blkItem.isFlashed
                                                           ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.14 : 0.22)
                                                           : Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.06 : 0.10)
                                                    border.width: 1
                                                    border.color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, blkItem.isFlashed ? 0.45 : 0.22)
                                                }

                                                // Subtle paragraph-end ✦ trigger button
                                                Rectangle {
                                                    id: trigBtn
                                                    visible: blkItem.bk !== "image" && blkItem.btext.length > 0
                                                             && (blkHover.hovered || blkItem.isSelected || trigMa.containsMouse)
                                                    anchors.top: parent.top
                                                    anchors.right: parent.right
                                                    anchors.rightMargin: -28
                                                    anchors.topMargin: 4
                                                    width: 22
                                                    height: 22
                                                    radius: 11
                                                    z: 5
                                                    color: (trigMa.containsMouse || blkItem.isSelected)
                                                           ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.18)
                                                           : (theme.light ? Qt.rgba(1, 0.992, 0.980, 0.85) : Qt.rgba(theme.surfaceAlt.r, theme.surfaceAlt.g, theme.surfaceAlt.b, 0.85))
                                                    border.width: 1
                                                    border.color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, trigMa.containsMouse ? 0.45 : 0.22)

                                                    Label {
                                                        anchors.centerIn: parent
                                                        text: "✦"
                                                        font.pixelSize: 11
                                                        color: theme.light ? Qt.darker(theme.accent, 1.25) : theme.accent
                                                    }

                                                    MouseArea {
                                                        id: trigMa
                                                        anchors.fill: parent
                                                        hoverEnabled: true
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: function(mouse) {
                                                            root.triggerParagraphSelection(trigBtn, blkItem.blkId, blkItem.btext, blkItem.index, Boolean(mouse.modifiers & Qt.ShiftModifier))
                                                        }
                                                    }
                                                }

                                                ColumnLayout {
                                                    id: blkCol
                                                    anchors.left: parent.left
                                                    anchors.right: parent.right
                                                    anchors.top: parent.top
                                                    anchors.topMargin: 2
                                                    spacing: 4

                                                    TextEdit {
                                                        visible: blkItem.bk === "heading" && blkItem.btext.length > 0
                                                        Layout.fillWidth: true
                                                        Layout.topMargin: 8
                                                        text: root.richBlockHtml(blkItem.btext, false, 1.35)
                                                        textFormat: TextEdit.RichText
                                                        readOnly: true
                                                        selectByMouse: true
                                                        selectByKeyboard: true
                                                        persistentSelection: true
                                                        font.family: backend.readerFontFamily
                                                        font.pixelSize: backend.readerFontSize + 4
                                                        font.weight: Font.Bold
                                                        color: theme.foreground
                                                        selectionColor: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.25 : 0.38)
                                                        selectedTextColor: theme.foreground
                                                        wrapMode: TextEdit.Wrap
                                                        onSelectedTextChanged: {
                                                            if (String(selectedText || "").trim().length > 0) {
                                                                root.pendingEditor = this
                                                                root.pendingBlockId = blkItem.blkId
                                                                root.pendingBlockIndex = blkItem.index
                                                                selBarTimer.restart()
                                                            }
                                                        }
                                                    }
                                                    TextEdit {
                                                        visible: blkItem.bk === "paragraph" || blkItem.bk === "list"
                                                        Layout.fillWidth: true
                                                        text: root.richBlockHtml(blkItem.btext, true, backend.readerLineHeight)
                                                        textFormat: TextEdit.RichText
                                                        readOnly: true
                                                        selectByMouse: true
                                                        selectByKeyboard: true
                                                        persistentSelection: true
                                                        font.family: backend.readerFontFamily
                                                        font.pixelSize: backend.readerFontSize
                                                        color: theme.foreground
                                                        selectionColor: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.25 : 0.38)
                                                        selectedTextColor: theme.foreground
                                                        wrapMode: TextEdit.Wrap
                                                        onLinkHovered: function(link) { root.setHoveredTerm(link) }
                                                        onLinkActivated: function(link) { root.activateTermLink(link) }
                                                        onSelectedTextChanged: {
                                                            if (String(selectedText || "").trim().length > 0) {
                                                                root.pendingEditor = this
                                                                root.pendingBlockId = blkItem.blkId
                                                                root.pendingBlockIndex = blkItem.index
                                                                selBarTimer.restart()
                                                            }
                                                        }
                                                        HoverHandler {
                                                            cursorShape: parent.hoveredLink.length > 0 ? Qt.PointingHandCursor : Qt.IBeamCursor
                                                        }
                                                    }
                                                    Rectangle {
                                                        visible: blkItem.bk === "quote"
                                                        Layout.fillWidth: true
                                                        Layout.topMargin: 4
                                                        Layout.bottomMargin: 4
                                                        implicitHeight: qBlkLbl.implicitHeight + 24
                                                        radius: 14
                                                        color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.09 : 0.16)
                                                        border.width: 1
                                                        border.color: theme.light ? Qt.rgba(1, 1, 1, 0.90) : Qt.rgba(1, 1, 1, 0.12)
                                                        Rectangle {
                                                            anchors.left: parent.left
                                                            anchors.top: parent.top
                                                            anchors.bottom: parent.bottom
                                                            anchors.topMargin: 10
                                                            anchors.bottomMargin: 10
                                                            width: 3
                                                            radius: 2
                                                            color: theme.accent
                                                        }
                                                        TextEdit {
                                                            id: qBlkLbl
                                                            anchors.left: parent.left
                                                            anchors.right: parent.right
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            anchors.leftMargin: 20
                                                            anchors.rightMargin: 18
                                                            text: root.richBlockHtml(blkItem.btext, true, Math.max(1.6, backend.readerLineHeight - 0.1))
                                                            textFormat: TextEdit.RichText
                                                            readOnly: true
                                                            selectByMouse: true
                                                            selectByKeyboard: true
                                                            persistentSelection: true
                                                            font.family: backend.readerFontFamily
                                                            font.pixelSize: Math.max(14, backend.readerFontSize - 1)
                                                            font.weight: Font.DemiBold
                                                            color: theme.light ? Qt.darker(theme.accent, 1.48) : theme.foreground
                                                            selectionColor: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.25 : 0.38)
                                                            selectedTextColor: theme.foreground
                                                            wrapMode: TextEdit.Wrap
                                                            onLinkHovered: function(link) { root.setHoveredTerm(link) }
                                                            onLinkActivated: function(link) { root.activateTermLink(link) }
                                                            onSelectedTextChanged: {
                                                                if (String(selectedText || "").trim().length > 0) {
                                                                    root.pendingEditor = this
                                                                    root.pendingBlockId = blkItem.blkId
                                                                    root.pendingBlockIndex = blkItem.index
                                                                    selBarTimer.restart()
                                                                }
                                                            }
                                                            HoverHandler {
                                                                cursorShape: parent.hoveredLink.length > 0 ? Qt.PointingHandCursor : Qt.IBeamCursor
                                                            }
                                                        }
                                                    }
                                                    TextEdit {
                                                        visible: blkItem.bk === "footnote" && blkItem.btext.length > 0
                                                        Layout.fillWidth: true
                                                        text: root.richBlockHtml(blkItem.btext, false, 1.55)
                                                        textFormat: TextEdit.RichText
                                                        readOnly: true
                                                        selectByMouse: true
                                                        selectByKeyboard: true
                                                        persistentSelection: true
                                                        font.family: backend.readerFontFamily
                                                        font.pixelSize: Math.max(12, backend.readerFontSize - 3)
                                                        color: theme.muted
                                                        selectionColor: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.25 : 0.38)
                                                        selectedTextColor: theme.foreground
                                                        wrapMode: TextEdit.Wrap
                                                        onSelectedTextChanged: {
                                                            if (String(selectedText || "").trim().length > 0) {
                                                                root.pendingEditor = this
                                                                root.pendingBlockId = blkItem.blkId
                                                                root.pendingBlockIndex = blkItem.index
                                                                selBarTimer.restart()
                                                            }
                                                        }
                                                    }
                                                    TextEdit {
                                                        visible: (blkItem.bk === "code" || blkItem.bk === "table") && blkItem.btext.length > 0
                                                        Layout.fillWidth: true
                                                        text: blkItem.btext
                                                        textFormat: TextEdit.PlainText
                                                        readOnly: true
                                                        selectByMouse: true
                                                        selectByKeyboard: true
                                                        persistentSelection: true
                                                        font.family: "monospace"
                                                        font.pixelSize: Math.max(12, backend.readerFontSize - 2)
                                                        color: theme.muted
                                                        selectionColor: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.25 : 0.38)
                                                        selectedTextColor: theme.foreground
                                                        wrapMode: TextEdit.Wrap
                                                        onSelectedTextChanged: {
                                                            if (String(selectedText || "").trim().length > 0) {
                                                                root.pendingEditor = this
                                                                root.pendingBlockId = blkItem.blkId
                                                                root.pendingBlockIndex = blkItem.index
                                                                selBarTimer.restart()
                                                            }
                                                        }
                                                    }
                                                    ColumnLayout {
                                                        id: imgBlock
                                                        visible: blkItem.bk === "image"
                                                        Layout.fillWidth: true
                                                        Layout.topMargin: 8
                                                        Layout.bottomMargin: 8
                                                        spacing: 6
                                                        readonly property string imgUrl: root.assetUrl(blkItem.modelData.rel)
                                                        readonly property string imgCap: blkItem.btext

                                                        Rectangle {
                                                            Layout.alignment: Qt.AlignHCenter
                                                            implicitWidth: Math.min(blocksCol.width - 12,
                                                                                    chapterImg.status === Image.Ready && chapterImg.sourceSize.width > 0
                                                                                    ? Math.max(180, Math.min(chapterImg.sourceSize.width + 16, blocksCol.width - 12))
                                                                                    : 320)
                                                            implicitHeight: chapterImg.status === Image.Ready && chapterImg.sourceSize.width > 0
                                                                            ? Math.min(540, Math.round((implicitWidth - 16) * (chapterImg.sourceSize.height / Math.max(1, chapterImg.sourceSize.width)))) + 16
                                                                            : 140
                                                            radius: 12
                                                            color: theme.light ? Qt.rgba(1, 0.992, 0.980, 0.85) : Qt.rgba(theme.surfaceAlt.r, theme.surfaceAlt.g, theme.surfaceAlt.b, 0.72)
                                                            border.width: 1
                                                            border.color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.08 : 0.14)
                                                            visible: imgBlock.imgUrl.length > 0

                                                            Image {
                                                                id: chapterImg
                                                                anchors.fill: parent
                                                                anchors.margins: 8
                                                                source: imgBlock.imgUrl
                                                                fillMode: Image.PreserveAspectFit
                                                                asynchronous: true
                                                                mipmap: true
                                                            }

                                                            Label {
                                                                anchors.centerIn: parent
                                                                visible: chapterImg.status === Image.Error
                                                                text: "图片加载失败"
                                                                font.pixelSize: Math.max(12, theme.fontSize - 1)
                                                                color: theme.muted
                                                            }

                                                            BusyIndicator {
                                                                anchors.centerIn: parent
                                                                visible: chapterImg.status === Image.Loading
                                                                running: visible
                                                                width: 24
                                                                height: 24
                                                            }

                                                            MouseArea {
                                                                anchors.fill: parent
                                                                cursorShape: chapterImg.status === Image.Ready ? Qt.PointingHandCursor : Qt.ArrowCursor
                                                                enabled: chapterImg.status === Image.Ready
                                                                onClicked: {
                                                                    root.lightboxImageUrl = imgBlock.imgUrl
                                                                    root.lightboxCaption = imgBlock.imgCap
                                                                    imageLightboxDialog.open()
                                                                }
                                                            }
                                                        }

                                                        Label {
                                                            visible: imgBlock.imgCap.length > 0
                                                            Layout.fillWidth: true
                                                            horizontalAlignment: Text.AlignHCenter
                                                            text: imgBlock.imgCap
                                                            font.family: backend.readerFontFamily
                                                            font.pixelSize: Math.max(12, backend.readerFontSize - 3)
                                                            color: theme.muted
                                                            wrapMode: Text.Wrap
                                                        }
                                                    }

                                                    // Inline collapsible pinned margin notes (批注)
                                                    ColumnLayout {
                                                        visible: readingModel.showPins && blkItem.pinnedNotes.length > 0
                                                        Layout.fillWidth: true
                                                        Layout.topMargin: 4
                                                        spacing: 6

                                                        Repeater {
                                                            model: blkItem.pinnedNotes
                                                            delegate: Rectangle {
                                                                id: pinCard
                                                                required property var modelData
                                                                readonly property string noteId: String(modelData.id || "")
                                                                readonly property bool expanded: root.isNoteExpanded(noteId)
                                                                readonly property string rawExcerpt: String(modelData.title || modelData.selected_text || modelData.content || "").replace(/\s+/g, " ").trim()
                                                                readonly property string excerpt: rawExcerpt.length > 44 ? rawExcerpt.slice(0, 44) + "…" : rawExcerpt
                                                                readonly property var noteIds: root.listOf(modelData.block_ids)
                                                                readonly property string metaTxt: noteIds.join(", ") + (modelData.stale ? " · 原文已变" : "")
                                                                readonly property var noteFig: (modelData.figure && typeof modelData.figure === "object") ? modelData.figure : null
                                                                readonly property string noteHtml: String(modelData.diagram_html || "")
                                                                readonly property string noteContent: String(modelData.content || "").trim()

                                                                Layout.fillWidth: true
                                                                implicitHeight: pinInner.implicitHeight + 16
                                                                radius: 12
                                                                color: theme.light ? Qt.rgba(0.96, 0.94, 0.89, 0.88) : Qt.rgba(theme.surfaceAlt.r, theme.surfaceAlt.g, theme.surfaceAlt.b, 0.78)
                                                                border.width: 1
                                                                border.color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.24)

                                                                ColumnLayout {
                                                                    id: pinInner
                                                                    anchors.left: parent.left
                                                                    anchors.right: parent.right
                                                                    anchors.top: parent.top
                                                                    anchors.margins: 8
                                                                    spacing: 8

                                                                    MouseArea {
                                                                        Layout.fillWidth: true
                                                                        implicitHeight: pinHdr.implicitHeight + 2
                                                                        cursorShape: Qt.PointingHandCursor
                                                                        onClicked: root.toggleNoteExpanded(pinCard.noteId)

                                                                        RowLayout {
                                                                            id: pinHdr
                                                                            anchors.fill: parent
                                                                            spacing: 8
                                                                            GlassChip {
                                                                                text: "批注 · " + root.actionLabel(pinCard.modelData.action)
                                                                                variant: "accent"
                                                                                chipHeight: 20
                                                                            }
                                                                            Label {
                                                                                Layout.fillWidth: true
                                                                                text: pinCard.excerpt || "点击展开查看旁批"
                                                                                font.pixelSize: Math.max(11, theme.fontSize - 1)
                                                                                font.weight: Font.Medium
                                                                                color: theme.foreground
                                                                                elide: Text.ElideRight
                                                                            }
                                                                            Label {
                                                                                visible: pinCard.metaTxt.length > 0
                                                                                text: pinCard.metaTxt
                                                                                font.family: "monospace"
                                                                                font.pixelSize: Math.max(9, theme.fontSize - 3)
                                                                                color: theme.muted
                                                                            }
                                                                            AppIcon {
                                                                                name: pinCard.expanded ? "chevronDown" : "chevronRight"
                                                                                iconSize: 13
                                                                                iconColor: theme.muted
                                                                            }
                                                                        }
                                                                    }

                                                                    ColumnLayout {
                                                                        visible: pinCard.expanded
                                                                        Layout.fillWidth: true
                                                                        spacing: 8

                                                                        DiagramWebView {
                                                                            visible: pinCard.expanded && (pinCard.noteFig !== null || pinCard.noteHtml.length > 0)
                                                                            Layout.fillWidth: true
                                                                            figureData: pinCard.noteFig
                                                                            fallbackHtml: pinCard.noteHtml
                                                                            compact: true
                                                                            onFocusBlockRequested: function(bid) { root.focusBlock(bid) }
                                                                        }

                                                                        TextEdit {
                                                                            visible: pinCard.noteContent.length > 0
                                                                            Layout.fillWidth: true
                                                                            readOnly: true
                                                                            selectByMouse: true
                                                                            wrapMode: TextEdit.Wrap
                                                                            textFormat: TextEdit.RichText
                                                                            text: companionDock.markdownToHtml(pinCard.noteContent, Math.max(13, backend.readerFontSize - 2))
                                                                            font.family: backend.readerFontFamily
                                                                            font.pixelSize: Math.max(13, backend.readerFontSize - 2)
                                                                            color: theme.foreground
                                                                            selectionColor: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.25 : 0.38)
                                                                            selectedTextColor: theme.foreground
                                                                        }

                                                                        RowLayout {
                                                                            Layout.fillWidth: true
                                                                            Item { Layout.fillWidth: true }
                                                                            PillButton {
                                                                                text: "移除"
                                                                                compact: true
                                                                                variant: "ghost"
                                                                                implicitHeight: 24
                                                                                horizontalPadding: 10
                                                                                onClicked: readingModel.deleteAssistNote(pinCard.noteId)
                                                                            }
                                                                        }
                                                                    }
                                                                }
                                                            }
                                                        }
                                                    }
                                                }
                                            }
                                        }

                                        // Bottom chapter navigation
                                        ColumnLayout {
                                            visible: readingModel.chapterBlocks.length > 0
                                            Layout.fillWidth: true
                                            Layout.topMargin: 12
                                            spacing: 12

                                            Rectangle {
                                                Layout.fillWidth: true
                                                Layout.preferredHeight: 1
                                                color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.10 : 0.16)
                                            }

                                            RowLayout {
                                                Layout.fillWidth: true
                                                spacing: 12

                                                PillButton {
                                                    text: "上一章"
                                                    iconName: "arrowLeft"
                                                    compact: true
                                                    variant: "soft"
                                                    enabled: root.chapterIndex() > 0
                                                    onClicked: { const n = root.neighborChapter(-1); if (n > 0) readingModel.selectChapter(n) }
                                                }

                                                Rectangle {
                                                    Layout.fillWidth: true
                                                    Layout.preferredHeight: 5
                                                    radius: 3
                                                    color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.10)
                                                    Rectangle {
                                                        anchors.left: parent.left
                                                        anchors.top: parent.top
                                                        anchors.bottom: parent.bottom
                                                        width: parent.width * (readingModel.chapters.length > 0
                                                            ? Math.max(0.03, (root.chapterIndex() + 1) / readingModel.chapters.length) : 0)
                                                        radius: 3
                                                        color: theme.accent
                                                    }
                                                }

                                                Label {
                                                    text: "第 " + (root.chapterIndex() + 1) + " / " + readingModel.chapters.length + " 章"
                                                    color: theme.muted
                                                    font.pixelSize: Math.max(10, theme.fontSize - 2)
                                                }

                                                PillButton {
                                                    text: "下一章"
                                                    trailingIcon: "arrowRight"
                                                    compact: true
                                                    variant: "teal"
                                                    enabled: root.chapterIndex() >= 0 && root.chapterIndex() < readingModel.chapters.length - 1
                                                    onClicked: { const n = root.neighborChapter(1); if (n > 0) readingModel.selectChapter(n) }
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            // Floating 划词伴读工具条 inside paper stage
                            GlassCard {
                                id: selectionBar
                                objectName: "selectionBar"
                                visible: root.selBarVisible && root.selText.length > 0
                                x: root.selBarX
                                y: root.selBarY
                                z: 60
                                cardRadius: 15
                                implicitWidth: selBarCol.implicitWidth + 24
                                implicitHeight: selBarCol.implicitHeight + 16

                                ColumnLayout {
                                    id: selBarCol
                                    anchors.centerIn: parent
                                    spacing: 6

                                    RowLayout {
                                        spacing: 4

                                        Repeater {
                                            model: readingModel.chapterToolbar
                                            delegate: PillButton {
                                                required property var modelData
                                                readonly property string act: String(modelData.action || "")
                                                readonly property string lbl: String(modelData.label || act)
                                                text: lbl
                                                compact: true
                                                variant: act === "ask" ? "teal" : "ghost"
                                                implicitHeight: 28
                                                horizontalPadding: 10
                                                onClicked: {
                                                    if (act === "ask") {
                                                        readingModel.setSelection(root.selBlockIds, root.selText)
                                                        readingModel.companionPanelOpen = true
                                                        root.hideSelectionBar()
                                                        companionDock.focusAskInput()
                                                    } else {
                                                        readingModel.runSelectionAssist(act, lbl, root.selBlockIds, root.selText, "", false)
                                                        root.hideSelectionBar()
                                                    }
                                                }
                                            }
                                        }

                                        Rectangle {
                                            Layout.preferredWidth: 1
                                            Layout.preferredHeight: 16
                                            Layout.leftMargin: 3
                                            Layout.rightMargin: 3
                                            color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.14 : 0.22)
                                        }

                                        PillButton {
                                            text: "他书提及 ↗"
                                            compact: true
                                            variant: "soft"
                                            implicitHeight: 28
                                            horizontalPadding: 10
                                            toolTipText: "在本地书库其他书中检索相关论述"
                                            onClicked: {
                                                const raw = String(root.selText || "").replace(/\s+/g, " ").trim()
                                                if (!raw) return
                                                if (raw.length > 40) {
                                                    relatedQueryInput.text = root.seedRelatedQuery(raw)
                                                    root.selQueryOpen = true
                                                    relatedQueryInput.forceActiveFocus()
                                                } else {
                                                    root.openRelatedInSearch(raw)
                                                }
                                            }
                                        }

                                        PillButton {
                                            text: "复制"
                                            compact: true
                                            variant: "ghost"
                                            implicitHeight: 28
                                            horizontalPadding: 9
                                            onClicked: {
                                                backend.copyText(root.selText)
                                                root.hideSelectionBar()
                                            }
                                        }
                                    }

                                    RowLayout {
                                        visible: root.selQueryOpen
                                        Layout.fillWidth: true
                                        spacing: 6
                                        GlassInput {
                                            id: relatedQueryInput
                                            Layout.fillWidth: true
                                            Layout.preferredWidth: 260
                                            fieldHeight: 30
                                            pill: true
                                            placeholderText: "输入检索词…"
                                            onAccepted: root.openRelatedInSearch(text)
                                        }
                                        PillButton {
                                            text: "检索 ↗"
                                            compact: true
                                            variant: "primary"
                                            implicitHeight: 30
                                            horizontalPadding: 11
                                            onClicked: root.openRelatedInSearch(relatedQueryInput.text)
                                        }
                                        PillButton {
                                            text: "取消"
                                            compact: true
                                            variant: "ghost"
                                            implicitHeight: 30
                                            horizontalPadding: 8
                                            onClicked: root.selQueryOpen = false
                                        }
                                    }
                                }
                            }

                            // Floating term hover tooltip card inside paper stage
                            Rectangle {
                                id: termTipCard
                                visible: root.hoveredTermKey.length > 0 && root.hoveredTermInfo !== null && !root.selBarVisible
                                anchors.horizontalCenter: parent.horizontalCenter
                                anchors.bottom: parent.bottom
                                anchors.bottomMargin: 18
                                width: Math.min(parent.width - 48, 460)
                                implicitHeight: tipCol.implicitHeight + 24
                                radius: 16
                                z: 50
                                color: theme.light ? Qt.rgba(1, 0.994, 0.985, 0.96)
                                                   : Qt.rgba(theme.surface.r, theme.surface.g, theme.surface.b, 0.96)
                                border.width: 1
                                border.color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.34)

                                ColumnLayout {
                                    id: tipCol
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.top: parent.top
                                    anchors.margins: 12
                                    spacing: 6

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 8
                                        Label {
                                            text: root.hoveredTermKey
                                            font.family: backend.readerFontFamily
                                            font.pixelSize: Math.max(14, backend.readerFontSize - 1)
                                            font.weight: Font.Bold
                                            color: theme.foreground
                                        }
                                        GlassChip {
                                            text: (root.hoveredTermInfo && root.hoveredTermInfo.label) ? String(root.hoveredTermInfo.label) : "背景与术语"
                                            variant: "accent"
                                            chipHeight: 20
                                        }
                                        Item { Layout.fillWidth: true }
                                    }

                                    Label {
                                        Layout.fillWidth: true
                                        text: (root.hoveredTermInfo && root.hoveredTermInfo.def)
                                              ? String(root.hoveredTermInfo.def)
                                              : "暂无详细释义"
                                        font.family: backend.readerFontFamily
                                        font.pixelSize: Math.max(13, backend.readerFontSize - 2)
                                        lineHeight: 1.55
                                        color: theme.foreground
                                        wrapMode: Text.Wrap
                                    }

                                    Label {
                                        Layout.fillWidth: true
                                        text: "点击在伴读坞中查看详情 →"
                                        font.pixelSize: Math.max(11, theme.fontSize - 2)
                                        color: theme.light ? Qt.darker(theme.accent, 1.32) : theme.accent
                                    }
                                }
                            }
                        }
                    }

                    // 伴读坞（默认收起，点击顶部「伴读坞」按钮后展示读前 / 读中 / 读后与常驻按需工具）
                    ReadingCompanionDock {
                        id: companionDock
                        visible: readingModel.companionPanelOpen && readingModel.selectedUid.length > 0
                        Layout.preferredWidth: 360
                        Layout.fillHeight: true
                        onFocusBlockRequested: function(bid) { root.focusBlock(bid) }
                    }
                }
            }
        }
    }

    // Lightbox dialog for chapter images
    GlassDialog {
        id: imageLightboxDialog
        objectName: "imageLightboxDialog"
        dialogTitle: root.lightboxCaption || "插图"
        width: Math.min(root.width - 40, 860)
        height: Math.min(root.height - 40, 720)

        bodyContent: Item {
            anchors.fill: parent
            Image {
                anchors.fill: parent
                anchors.margins: 14
                source: root.lightboxImageUrl
                fillMode: Image.PreserveAspectFit
                mipmap: true
            }
        }

        footerContent: [
            Item { Layout.fillWidth: true },
            PillButton {
                text: "关闭"
                variant: "soft"
                onClicked: imageLightboxDialog.close()
            }
        ]
    }
}
