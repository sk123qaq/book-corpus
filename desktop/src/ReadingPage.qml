import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

Item {
    id: root
    objectName: "readingPage"

    readonly property string serif: "Noto Serif CJK SC"
    readonly property var heroRecent: readingModel.shelfRecent.length > 0 ? readingModel.shelfRecent[0] : ({})
    readonly property var heroBook: readingModel.heroBook || ({})

    // Paper theme palette (auto | warm | cold | night)
    readonly property string paperThemeKey: backend.readerPaperTheme || "auto"
    readonly property bool paperDark: paperThemeKey === "night" ? true
                                      : (paperThemeKey === "warm" || paperThemeKey === "cold" ? false : !theme.light)
    readonly property color paperBg: paperThemeKey === "warm" ? "#fffcf6"
                                     : (paperThemeKey === "cold" ? "#f7fafc"
                                        : (paperThemeKey === "night" ? "#1c1f26"
                                           : (theme.light ? Qt.rgba(1.0, 0.992, 0.980, 0.94)
                                                          : Qt.rgba(theme.surface.r, theme.surface.g, theme.surface.b, 0.90))))
    readonly property color paperBorder: paperThemeKey === "warm" ? "#e9dfd0"
                                         : (paperThemeKey === "cold" ? "#dce5ee"
                                            : (paperThemeKey === "night" ? "#2e3440"
                                               : (theme.light ? Qt.rgba(1, 1, 1, 0.96) : Qt.rgba(1, 1, 1, 0.10))))
    readonly property color paperFg: paperThemeKey === "warm" ? "#1e1b18"
                                     : (paperThemeKey === "cold" ? "#1a2028"
                                        : (paperThemeKey === "night" ? "#e4e2db" : theme.foreground))
    readonly property color paperMuted: paperThemeKey === "warm" ? "#6f665b"
                                        : (paperThemeKey === "cold" ? "#5a6778"
                                           : (paperThemeKey === "night" ? "#9aa1b0" : theme.muted))
    readonly property color paperAccent: paperThemeKey === "warm" ? "#1e5b47"
                                         : (paperThemeKey === "cold" ? "#1f4f66"
                                            : (paperThemeKey === "night" ? "#7aa2f7"
                                               : (theme.light ? Qt.darker(theme.accent, 1.30) : theme.accent)))
    readonly property color paperQuoteBg: paperThemeKey === "warm" ? "#f4eee2"
                                          : (paperThemeKey === "cold" ? "#ebf2f7"
                                             : (paperThemeKey === "night" ? "#252a34"
                                                : Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.09 : 0.16)))
    readonly property color paperPinBg: paperThemeKey === "warm" ? "#f6f1e6"
                                        : (paperThemeKey === "cold" ? "#eef3f7"
                                           : (paperThemeKey === "night" ? "#232833"
                                              : (theme.light ? Qt.rgba(0.96, 0.94, 0.89, 0.88)
                                                             : Qt.rgba(theme.surfaceAlt.r, theme.surfaceAlt.g, theme.surfaceAlt.b, 0.78))))
    readonly property color paperHlBg: paperDark ? "#594b1e" : "#fae8a4"
    readonly property color paperLineCol: paperDark ? Qt.rgba(1, 1, 1, 0.11) : Qt.rgba(0.12, 0.10, 0.08, 0.10)
    readonly property color paperCodeBg: paperDark ? "#232730" : Qt.rgba(0.12, 0.10, 0.08, 0.05)

    // Arrival & highlight state
    readonly property var arr: (readingModel.arrival && typeof readingModel.arrival === "object")
                               ? readingModel.arrival : ({})
    readonly property var arrBlockIds: listOf(arr.blockIds)
    readonly property string arrFrom: String(arr.from || "")
    readonly property string arrQuery: String(arr.query || "")
    readonly property string arrHl: String(arr.hl || "")
    readonly property string arrFn: String(arr.fn || "")
    readonly property int arrSrcN: Number(arr.src_n || arr.srcN || 0)

    property string hoveredTermKey: ""
    readonly property var hoveredTermInfo: hoveredTermKey.length > 0 ? findTermInfo(hoveredTermKey) : null
    property var hoveredFnInfo: null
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
    property string activeQuoteBlockId: ""
    property string activeQuoteText: ""
    property string activeFootnoteDefBlockId: ""
    property var footnoteReturn: null
    property var fnTipData: null
    property var expandedNoteIds: ({})
    property var expandedOrigBlocks: ({})
    property string activeBlockId: ""
    property string _pendingAnchorBlockId: ""
    property var estimateDialogData: ({})
    readonly property string zhMode: readingModel.effectiveZhViewMode
    readonly property bool hasZhAny: {
        const st = String(readingModel.zhHansStatus || "")
        if (st === "ready" || st === "partial") return true
        const blocks = (readingModel.zhHans && typeof readingModel.zhHans === "object") ? readingModel.zhHans.blocks : null
        return Boolean(blocks && typeof blocks === "object" && Object.keys(blocks).length > 0)
    }
    property string _lastBookUid: ""
    property string _lastSelUid: ""
    property int _lastSelCh: 0
    property int _lastArrivalChKey: 0
    property string _lastArrivalUidKey: ""
    property bool _resetScrollOnBlocks: false
    property bool _suppressProgressSync: false

    function resetReaderScrollToTop() {
        root._suppressProgressSync = true
        progressSyncTimer.stop()
        scrollSyncTimer.stop()
        readerFlickable.cancelFlick()
        readerFlickable.contentY = 0
        Qt.callLater(function() {
            root._suppressProgressSync = false
        })
    }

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
            if (root._lastBookUid === readingModel.selectedUid)
                return
            root._lastBookUid = readingModel.selectedUid
            root.hideSelectionBar()
            readingModel.multiSelector.clearSelection()
            arrivalFocusTimer.stop()
            resumeBlockTimer.stop()
            root._resetScrollOnBlocks = true
            root.resetReaderScrollToTop()
            root.expandedNoteIds = ({})
            root.expandedOrigBlocks = ({})
            root.activeBlockId = ""
            root._pendingAnchorBlockId = ""
            root.flashedBlockId = ""
            root.activeQuoteBlockId = ""
            root.activeQuoteText = ""
            root.activeFootnoteDefBlockId = ""
            root.footnoteReturn = null
            root.hoveredFnInfo = null
            fnTipPopup.close()
        }
        function onChapterChanged() {
            if (root._lastSelUid !== readingModel.selectedUid || root._lastSelCh !== readingModel.selectedChapterNum) {
                root._lastSelUid = readingModel.selectedUid
                root._lastSelCh = readingModel.selectedChapterNum
                root.hideSelectionBar()
                readingModel.multiSelector.clearSelection()
                arrivalFocusTimer.stop()
                resumeBlockTimer.stop()
                root._resetScrollOnBlocks = true
                root.resetReaderScrollToTop()
                root.expandedNoteIds = ({})
                root.expandedOrigBlocks = ({})
                root.activeBlockId = ""
                root._pendingAnchorBlockId = ""
                root.flashedBlockId = ""
                root.activeQuoteBlockId = ""
                root.activeQuoteText = ""
                root.activeFootnoteDefBlockId = ""
                root.footnoteReturn = null
                root.hoveredFnInfo = null
                fnTipPopup.close()
                root.maybeAutoExpandArrivalOrig()
                if (readingModel.chapterBlocks.length > 0) {
                    root._resetScrollOnBlocks = false
                    if (readingModel.arrivalActive && root.arrBlockIds.length > 0)
                        arrivalFocusTimer.restart()
                    else if (readingModel.pendingResumeBlockId.length > 0)
                        resumeBlockTimer.restart()
                    else
                        Qt.callLater(root.resetReaderScrollToTop)
                }
            } else if (readingModel.chapterBlocks.length > 0 && root._resetScrollOnBlocks) {
                root._resetScrollOnBlocks = false
                root.maybeAutoExpandArrivalOrig()
                if (readingModel.arrivalActive && root.arrBlockIds.length > 0) {
                    root._lastArrivalUidKey = readingModel.selectedUid
                    root._lastArrivalChKey = readingModel.selectedChapterNum
                    arrivalFocusTimer.restart()
                } else if (readingModel.pendingResumeBlockId.length > 0) {
                    resumeBlockTimer.restart()
                } else {
                    root.resetReaderScrollToTop()
                    Qt.callLater(root.resetReaderScrollToTop)
                }
            } else if (readingModel.arrivalActive && root.arrBlockIds.length > 0
                       && readingModel.chapterBlocks.length > 0
                       && (root._lastArrivalUidKey !== readingModel.selectedUid || root._lastArrivalChKey !== readingModel.selectedChapterNum)) {
                root._lastArrivalUidKey = readingModel.selectedUid
                root._lastArrivalChKey = readingModel.selectedChapterNum
                root.maybeAutoExpandArrivalOrig()
                arrivalFocusTimer.restart()
            } else if (!readingModel.arrivalActive && readingModel.pendingResumeBlockId.length > 0
                       && readingModel.chapterBlocks.length > 0) {
                resumeBlockTimer.restart()
            }
        }
        function onArrivalChanged() {
            root.maybeAutoExpandArrivalOrig()
            if (readingModel.arrivalActive && root.arrBlockIds.length > 0 && readingModel.chapterBlocks.length > 0)
                arrivalFocusTimer.restart()
        }
        function onZhHansChanged() {
            root.maybeAutoExpandArrivalOrig()
        }
        function onZhHansEstimateReady(estimate) {
            root.estimateDialogData = estimate || ({})
            bookZhHansEstimateDialog.open()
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
                root.focusBlock(anchorBlockId, "")
        }
    }

    Connections {
        target: readingModel.multiSelector
        function onMultiSelectionStarted() {
            selBarTimer.stop()
            root.selBarVisible = false
            root.selQueryOpen = false
            if (root.activeEditor)
                root.activeEditor = null
        }
        function onMultiSelectionFinished(blockIds, combinedText, sceneX, sceneY, sceneBottomY) {
            const ids = root.listOf(blockIds)
            const txt = String(combinedText || "").trim()
            if (!txt.length) return
            root.selBlockIds = ids
            root.selText = txt
            root.selQueryOpen = false
            const pt = paperStage.mapFromItem(null, sceneX, sceneY)
            const ptBot = paperStage.mapFromItem(null, sceneX, sceneBottomY)
            root.clampSelBar(pt.x + 80, pt.y, ptBot.y)
            root.selBarVisible = true
        }
    }

    Timer {
        id: arrivalFocusTimer
        interval: 90
        repeat: false
        onTriggered: {
            if (readingModel.arrivalActive && root.arrBlockIds.length > 0) {
                root._lastArrivalUidKey = readingModel.selectedUid
                root._lastArrivalChKey = readingModel.selectedChapterNum
                root.focusBlock(String(root.arrBlockIds[0]), root.arrHl)
            }
        }
    }

    Timer {
        id: resumeBlockTimer
        interval: 90
        repeat: false
        onTriggered: {
            const bid = String(readingModel.pendingResumeBlockId || "").trim()
            if (bid.length > 0 && !readingModel.arrivalActive) {
                root.scrollToBlockQuietly(bid)
                readingModel.clearPendingResumeBlock()
            }
        }
    }

    Timer {
        id: progressSyncTimer
        interval: 1800
        repeat: false
        onTriggered: {
            if (readingModel.viewMode === "reader"
                    && readingModel.selectedUid.length > 0
                    && readingModel.selectedChapterNum > 0
                    && root.activeBlockId.length > 0) {
                readingModel.recordChapterProgress(
                    readingModel.selectedUid,
                    readingModel.selectedChapterNum,
                    root.activeBlockId)
            }
        }
    }

    Timer {
        id: selBarTimer
        interval: 120
        repeat: false
        onTriggered: {
            if (readingModel.multiSelector.active) return
            const ed = root.pendingEditor
            if (!ed) return
            const txt = String(ed.selectedText || "").trim()
            if (!txt.length) return
            if (root.activeEditor && root.activeEditor !== ed)
                root.activeEditor.deselect()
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

    Timer {
        id: quoteHighlightTimer
        interval: 6000
        repeat: false
        onTriggered: {
            root.activeQuoteBlockId = ""
            root.activeQuoteText = ""
        }
    }

    Timer {
        id: scrollSyncTimer
        interval: 80
        repeat: false
        onTriggered: root.syncScrollPosition()
    }

    Timer {
        id: zhAnchorRestoreTimer
        interval: 40
        repeat: false
        onTriggered: {
            const target = String(root._pendingAnchorBlockId || "").trim()
            root._pendingAnchorBlockId = ""
            if (!target) return
            const blocks = root.listOf(readingModel.chapterBlocks)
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
                readerFlickable.contentY = Math.max(0, Math.min(maxY, pt.y - Math.max(36, readerFlickable.height * 0.24)))
            }
        }
    }

    // Keyboard shortcuts for Reader
    Shortcut {
        sequence: "Escape"
        enabled: backend.activeTab === "reading" && readingModel.viewMode === "reader"
                 && (root.selBarVisible || readingModel.multiSelector.active || fnTipPopup.opened || root.footnoteReturn !== null)
        onActivated: {
            root.hideSelectionBar()
            readingModel.multiSelector.clearSelection()
            fnTipPopup.close()
            root.footnoteReturn = null
            root.activeFootnoteDefBlockId = ""
        }
    }

    Shortcut {
        sequences: [StandardKey.Copy]
        enabled: backend.activeTab === "reading" && readingModel.viewMode === "reader"
                 && readingModel.multiSelector.active && root.selText.length > 0
        onActivated: backend.copyText(root.selText)
    }

    Shortcut {
        sequence: "["
        enabled: backend.activeTab === "reading" && readingModel.viewMode === "reader" && !root.isTypingInField()
        onActivated: readingModel.chapterPanelOpen = !readingModel.chapterPanelOpen
    }

    Shortcut {
        sequence: "]"
        enabled: backend.activeTab === "reading" && readingModel.viewMode === "reader" && !root.isTypingInField()
        onActivated: readingModel.companionPanelOpen = !readingModel.companionPanelOpen
    }

    Shortcut {
        sequence: "F"
        enabled: backend.activeTab === "reading" && readingModel.viewMode === "reader" && !root.isTypingInField()
        onActivated: readingModel.toggleFocusMode()
    }

    function isTypingInField() {
        const f = root.Window.activeFocusItem
        if (!f) return false
        if (f.readOnly === true) return false
        return (typeof f.echoMode === "number") || (typeof f.textFormat === "number")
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

    function findTermInfo(key) {
        const k = String(key || "").trim()
        if (!k) return null
        const defs = readingModel.chapterTermDefs || ({})
        if (defs[k]) return defs[k]
        const gl = listOf(readingModel.unifiedGlossary)
        for (let i = 0; i < gl.length; i++) {
            const it = gl[i]
            if (it && String(it.term || "") === k)
                return { key: k, def: it.def || "", label: it.badgeText || "", noteIdx: it.noteIdx !== undefined ? Number(it.noteIdx) : -1 }
        }
        return null
    }

    function setHoveredTerm(link) {
        setHoveredLink(link, "", [])
    }

    function setHoveredLink(link, blkId, fnRefs) {
        const s = String(link || "")
        if (s.indexOf("term:") === 0) {
            hoveredTermKey = decodeURIComponent(s.slice(5))
            hoveredFnInfo = null
            return
        }
        hoveredTermKey = ""
        if (s.indexOf("fn:") === 0) {
            const idx = parseInt(s.slice(3), 10)
            const refs = listOf(fnRefs)
            if (idx >= 0 && idx < refs.length && refs[idx]) {
                const ref = refs[idx]
                const ch = (ref.target_chapter && typeof ref.target_chapter === "object") ? ref.target_chapter : null
                const preview = String(ref.preview || (ch && ch.preview) || "").trim()
                const chip = ref.target_block
                             ? "本章注释"
                             : (ch && ch.n ? ("第 " + ch.n + " 章 · " + (ch.title || "注释")) : "跨章注释")
                hoveredFnInfo = {
                    marker: String(ref.marker || (idx + 1)),
                    chip: chip,
                    preview: preview,
                    isLocal: Boolean(ref.target_block)
                }
                return
            }
        }
        hoveredFnInfo = null
    }

    function activateRichLink(link, blkId, fnRefs) {
        const s = String(link || "")
        if (s.indexOf("term:") === 0) {
            const key = decodeURIComponent(s.slice(5))
            const info = findTermInfo(key)
            hoveredTermKey = ""
            hoveredFnInfo = null
            if (info && Number(info.noteIdx) >= 0) {
                readingModel.companionPanelOpen = true
                readingModel.clearToolResult()
                companionDock.stage = "during"
                companionDock.duringNoteIdx = Number(info.noteIdx)
                companionDock.focusedTerm = key
            } else {
                readingModel.chapterPanelOpen = true
                readingModel.spineTab = "terms"
                readingSpine.focusedGlossaryTerm = key
            }
            return
        }
        if (s.indexOf("fn:") === 0) {
            hoveredFnInfo = null
            const idx = parseInt(s.slice(3), 10)
            const refs = listOf(fnRefs)
            if (idx >= 0 && idx < refs.length)
                handleFootnoteClick(refs[idx], blkId)
        }
    }

    function handleFootnoteClick(ref, srcBlkId) {
        if (!ref) return
        const marker = String(ref.marker || "")
        if (ref.target_block) {
            const tgt = String(ref.target_block)
            activeFootnoteDefBlockId = tgt
            footnoteReturn = { sourceBlockId: srcBlkId, targetBlockId: tgt, marker: marker }
            fnTipPopup.close()
            focusBlock(tgt, "")
            return
        }
        const ch = (ref.target_chapter && typeof ref.target_chapter === "object") ? ref.target_chapter : null
        const preview = String(ref.preview || (ch && ch.preview) || "").trim()
        fnTipData = {
            marker: marker,
            status: String(ref.status || "unresolved"),
            targetFile: String(ref.target_file || ""),
            targetChapter: ch,
            preview: preview
        }
        fnTipPopup.open()
    }

    function findHlRange(raw, probe) {
        if (!raw) return null
        const probeList = Array.isArray(probe) ? probe : [probe]
        const candidates = []
        for (let k = 0; k < probeList.length; k++) {
            const p = String(probeList[k] || "").trim()
            if (!p) continue
            if (candidates.indexOf(p) < 0) candidates.push(p)
            if (p.length > 32 && candidates.indexOf(p.slice(0, 32)) < 0) candidates.push(p.slice(0, 32))
            if (p.length > 16 && candidates.indexOf(p.slice(0, 16)) < 0) candidates.push(p.slice(0, 16))
        }
        for (let i = 0; i < candidates.length; i++) {
            const idx = raw.indexOf(candidates[i])
            if (idx >= 0) return [idx, idx + candidates[i].length]
        }
        return null
    }

    function activeProbeForBlock(blkId) {
        if (activeQuoteBlockId && activeQuoteBlockId === blkId && activeQuoteText)
            return [activeQuoteText]
        if (readingModel.arrivalActive && arrBlockIds.indexOf(blkId) >= 0) {
            const out = []
            if (root.zhMode !== "orig" && readingModel.chapterLanguage === "zh-Hant" && readingModel.arrivalHlZh)
                out.push(readingModel.arrivalHlZh)
            if (arrHl)
                out.push(arrHl)
            if (out.length) return out
        }
        return []
    }

    function zhSummaryBadge(book) {
        const s = (book && typeof book === "object") ? book.zh_hans_summary : null
        if (!s || typeof s !== "object") return ""
        const done = Number(s.done_chapters || 0)
        const total = Number(s.total_chapters || 0)
        if (done <= 0) return ""
        if (total > 0 && done >= total) return "简"
        return total > 0 ? ("简 " + done + "/" + total) : "简"
    }

    function displayBookTitle(book) {
        if (!book || typeof book !== "object") return ""
        if (readingModel.zhViewMode !== "orig" && book.zh_title)
            return String(book.zh_title)
        return String(book.title || book.title_short || book.uid || "")
    }

    function isOrigExpanded(blkId) {
        return Boolean(expandedOrigBlocks[String(blkId || "")])
    }

    function toggleOrigExpanded(blkId) {
        const id = String(blkId || "").trim()
        if (!id) return
        const next = ({})
        const keys = Object.keys(expandedOrigBlocks)
        for (let i = 0; i < keys.length; i++)
            next[keys[i]] = expandedOrigBlocks[keys[i]]
        if (next[id]) delete next[id]
        else next[id] = true
        expandedOrigBlocks = next
    }

    function maybeAutoExpandArrivalOrig() {
        if (!readingModel.arrivalActive || !arrHl || readingModel.chapterLanguage !== "foreign") return
        if (root.zhMode !== "zh" || !arrBlockIds.length) return
        const next = ({})
        const keys = Object.keys(expandedOrigBlocks)
        for (let i = 0; i < keys.length; i++)
            next[keys[i]] = expandedOrigBlocks[keys[i]]
        let changed = false
        for (let i = 0; i < arrBlockIds.length; i++) {
            const bid = String(arrBlockIds[i] || "").trim()
            if (bid && !next[bid]) {
                next[bid] = true
                changed = true
            }
        }
        if (changed) expandedOrigBlocks = next
    }

    function switchZhViewModeAnchored(mode) {
        const cur = String(activeBlockId || "")
        if (cur) _pendingAnchorBlockId = cur
        readingModel.setZhViewMode(mode)
        if (cur) zhAnchorRestoreTimer.restart()
    }

    function effectiveFnRefsFor(origRefs, zhOffsets, zhPreviews) {
        const refs = listOf(origRefs)
        if (!refs.length) return []
        const offsets = listOf(zhOffsets)
        const previews = listOf(zhPreviews)
        const out = []
        for (let i = 0; i < refs.length; i++) {
            const src = refs[i]
            if (!src || typeof src !== "object") continue
            const copy = ({})
            const ks = Object.keys(src)
            for (let j = 0; j < ks.length; j++)
                copy[ks[j]] = src[ks[j]]
            if (i < offsets.length && offsets[i] !== null && offsets[i] !== undefined)
                copy.pos = Number(offsets[i])
            if (i < previews.length && previews[i] !== null && previews[i] !== undefined) {
                const pv = String(previews[i])
                if (pv.length > 0) {
                    copy.preview = pv
                    if (src.target_chapter && typeof src.target_chapter === "object") {
                        const chCopy = ({})
                        const cks = Object.keys(src.target_chapter)
                        for (let j = 0; j < cks.length; j++)
                            chCopy[cks[j]] = src.target_chapter[cks[j]]
                        chCopy.preview = pv
                        copy.target_chapter = chCopy
                    }
                }
            }
            out.push(copy)
        }
        return out
    }

    function effectiveItemFnRefsFor(origItemRefs, zhItemOffsets, zhItemPreviews) {
        const lists = listOf(origItemRefs)
        const offLists = listOf(zhItemOffsets)
        const pvLists = listOf(zhItemPreviews)
        const out = []
        for (let i = 0; i < lists.length; i++) {
            const itemOff = (i < offLists.length) ? offLists[i] : []
            const itemPv = (i < pvLists.length) ? pvLists[i] : []
            out.push(effectiveFnRefsFor(lists[i], itemOff, itemPv))
        }
        return out
    }

    function origCardHtml(rawText, blkId, lineHeightVal) {
        const raw = String(rawText || "")
        if (!raw) return ""
        const lhPct = Math.round((lineHeightVal || 1.62) * 100)
        const probe = (readingModel.arrivalActive && arrBlockIds.indexOf(blkId) >= 0 && arrHl) ? arrHl : ""
        const hl = findHlRange(raw, probe)
        let inner = ""
        if (hl) {
            inner = escapeHtml(raw.slice(0, hl[0]))
                    + '<span style="background-color:' + String(root.paperHlBg) + ';">'
                    + escapeHtml(raw.slice(hl[0], hl[1])) + '</span>'
                    + escapeHtml(raw.slice(hl[1]))
        } else {
            inner = escapeHtml(raw)
        }
        return '<div style="line-height:' + lhPct + '%;">' + inner.replace(/\n/g, "<br>") + '</div>'
    }

    // Offset-safe HTML builder for footnote refs + highlight span + first-occurrence inline marks
    function renderRichText(rawText, blkId, fnRefs, enableTerms) {
        const raw = String(rawText || "")
        if (!raw) return ""

        const probe = activeProbeForBlock(blkId)
        const hl = findHlRange(raw, probe)
        const refs = listOf(fnRefs)

        // Collect inline mark ranges (non-overlapping with hl and each other)
        const marks = []
        if (enableTerms && backend.readerInlineMarks && blkId) {
            const blockMarks = listOf(readingModel.inlineMarksForBlock(blkId))
            for (let i = 0; i < blockMarks.length; i++) {
                const m = blockMarks[i]
                const term = String((m && m.term) || "")
                if (term.length < 2) continue
                const idx = raw.indexOf(term)
                if (idx < 0) continue
                const end = idx + term.length
                let overlaps = false
                if (hl && !(end <= hl[0] || idx >= hl[1])) overlaps = true
                for (let j = 0; j < marks.length; j++) {
                    if (!(end <= marks[j].start || idx >= marks[j].end)) {
                        overlaps = true
                        break
                    }
                }
                if (!overlaps)
                    marks.push({ start: idx, end: end, term: term })
            }
        }

        // Collect split boundaries
        const ptsMap = ({})
        ptsMap[0] = true
        ptsMap[raw.length] = true
        if (hl) {
            ptsMap[hl[0]] = true
            ptsMap[hl[1]] = true
        }
        for (let i = 0; i < marks.length; i++) {
            ptsMap[marks[i].start] = true
            ptsMap[marks[i].end] = true
        }
        const byPos = ({})
        for (let i = 0; i < refs.length; i++) {
            const r = refs[i]
            if (!r) continue
            const p = Math.max(0, Math.min(raw.length, Number(r.pos || 0)))
            ptsMap[p] = true
            if (!byPos[p]) byPos[p] = []
            byPos[p].push({ idx: i, ref: r })
        }

        const pts = Object.keys(ptsMap).map(function(k) { return Number(k) }).sort(function(a, b) { return a - b })
        const fnLocalCol = String(root.paperAccent)
        const fnExtCol = String(root.paperMuted)
        const termFgCol = String(root.paperFg)
        const hlBgCol = String(root.paperHlBg)

        function renderFnTags(pos) {
            const arr = byPos[pos]
            if (!arr || !arr.length) return ""
            let s = ""
            for (let i = 0; i < arr.length; i++) {
                const entry = arr[i]
                const marker = String(entry.ref.marker || (entry.idx + 1))
                const hasTarget = Boolean(entry.ref.target_block || (entry.ref.target_chapter && entry.ref.target_chapter.block_id))
                const col = hasTarget ? fnLocalCol : fnExtCol
                s += '<a href="fn:' + entry.idx + '" style="color:' + col + ';text-decoration:none;font-weight:600;"><sup>[' + escapeHtml(marker) + ']</sup></a>'
            }
            return s
        }

        let out = renderFnTags(0)
        for (let i = 0; i < pts.length - 1; i++) {
            const a = pts[i]
            const b = pts[i + 1]
            if (b > a) {
                const chunk = escapeHtml(raw.slice(a, b))
                let inTerm = null
                for (let m = 0; m < marks.length; m++) {
                    if (a >= marks[m].start && b <= marks[m].end) {
                        inTerm = marks[m].term
                        break
                    }
                }
                const inHl = Boolean(hl && a >= hl[0] && b <= hl[1])
                if (inHl) {
                    out += '<span style="background-color:' + hlBgCol + ';">' + chunk + '</span>'
                } else if (inTerm) {
                    out += '<a href="term:' + encodeURIComponent(inTerm)
                         + '" style="color:' + termFgCol + ';text-decoration:underline;text-decoration-style:dotted;">' + chunk + '</a>'
                } else {
                    out += chunk
                }
            }
            out += renderFnTags(b)
        }
        return out
    }

    function richBlockHtml(rawText, blkId, fnRefs, enableTerms, lineHeightVal) {
        const lhPct = Math.round((lineHeightVal || backend.readerLineHeight || 1.85) * 100)
        const inner = renderRichText(rawText, blkId, fnRefs, enableTerms)
        return '<div style="line-height:' + lhPct + '%;">' + inner.replace(/\n/g, "<br>") + '</div>'
    }

    function arrivalBlockText() {
        const blocks = listOf(readingModel.chapterBlocks)
        if (!arrBlockIds.length) return arrHl
        const out = []
        for (let i = 0; i < blocks.length; i++) {
            const b = blocks[i]
            if (b && arrBlockIds.indexOf(String(b.id || "")) >= 0) {
                const t = String(b.clean_text || b.text || "").trim()
                if (t) out.push(t)
            }
        }
        return out.length ? out.join("\n") : arrHl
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
        readingModel.multiSelector.clearSelection()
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

    function scrollToBlockQuietly(bid) {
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
            root._suppressProgressSync = true
            const pt = item.mapToItem(blocksCol, 0, 0)
            const maxY = Math.max(0, readerFlickable.contentHeight - readerFlickable.height)
            readerFlickable.contentY = Math.max(0, Math.min(maxY, pt.y - Math.max(40, readerFlickable.height * 0.28)))
            Qt.callLater(function() {
                root._suppressProgressSync = false
            })
        }
    }

    function focusBlock(bid, quoteText) {
        const target = String(bid || "").trim()
        if (!target) return
        scrollToBlockQuietly(target)
        root.flashedBlockId = target
        flashTimer.restart()
        const qt = String(quoteText || "").trim()
        if (qt.length > 0) {
            root.activeQuoteBlockId = target
            root.activeQuoteText = qt
            quoteHighlightTimer.restart()
        }
    }

    function syncScrollPosition() {
        if (readingModel.viewMode !== "reader" || !blocksRepeater.count) return
        const targetY = readerFlickable.contentY + readerFlickable.height * 0.34
        let curBid = ""
        for (let i = 0; i < blocksRepeater.count; i++) {
            const item = blocksRepeater.itemAt(i)
            if (!item) continue
            const pt = item.mapToItem(blocksCol, 0, 0)
            if (pt.y + item.height >= targetY) {
                curBid = String(item.blkId || "")
                break
            }
        }
        if (!curBid) return
        if (curBid !== root.activeBlockId) {
            root.activeBlockId = curBid
            if (!root._suppressProgressSync
                    && readingModel.selectedUid.length > 0
                    && readingModel.selectedChapterNum > 0)
                progressSyncTimer.restart()
        }
        const cmap = (readingModel.chapterMap && typeof readingModel.chapterMap === "object")
                     ? readingModel.chapterMap : ({})
        const sections = listOf(cmap.sections)
        let foundSec = -1
        for (let s = 0; s < sections.length; s++) {
            const bids = listOf(sections[s] && sections[s].block_ids)
            if (bids.indexOf(curBid) >= 0) {
                foundSec = s
                break
            }
        }
        if (foundSec !== readingSpine.activeSectionIdx)
            readingSpine.activeSectionIdx = foundSec
        companionDock.onActiveBlock(curBid)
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
            return "我的书架 · " + readingModel.shelfModel.count + " 本可读"
        if (readingModel.viewMode === "catalog")
            return "全库书目 · " + readingModel.catalogBooks.length + " 条"
        if (readingModel.viewMode === "records")
            return "伴读操作日志 · " + readingModel.recordsLogs.length + " 条"
        if (readingModel.selectedUid.length > 0)
            return "《" + (root.displayBookTitle(readingModel.currentBook) || readingModel.selectedUid) + "》 · 第 " + readingModel.selectedChapterNum + " 章"
        return "阅读"
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.leftMargin: 24
        anchors.rightMargin: 22
        anchors.topMargin: 12
        anchors.bottomMargin: 14
        spacing: 12

        // Frosted sub-navigation bar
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
                        { key: "reader", label: "阅读", icon: "book" },
                        { key: "records", label: "日志", icon: "clock" }
                    ]
                    onSelected: function(key) { readingModel.viewMode = key }
                }

                Item { Layout.fillWidth: true }

                Label {
                    text: root.whereText()
                    font.pixelSize: Math.max(10, theme.fontSize - 2)
                    color: theme.muted
                    elide: Text.ElideRight
                    Layout.maximumWidth: 280
                }

                // zh-Hans conversion / bilingual switch controls
                PillButton {
                    visible: readingModel.viewMode === "reader"
                             && readingModel.chapterBlocks.length > 0
                             && !root.hasZhAny
                             && !readingModel.zhHansRunning
                             && readingModel.chapterLanguage === "zh-Hant"
                    text: "转为简体"
                    compact: true
                    implicitHeight: 28
                    horizontalPadding: 11
                    fontSize: 11
                    variant: "primary"
                    toolTipText: "使用 OpenCC 将全书转为简体中文"
                    onClicked: readingModel.convertChapterZhHans("auto", false)
                }

                Item {
                    id: foreignTranslateWrap
                    visible: readingModel.viewMode === "reader"
                             && readingModel.chapterBlocks.length > 0
                             && !root.hasZhAny
                             && !readingModel.zhHansRunning
                             && readingModel.chapterLanguage === "foreign"
                    implicitWidth: foreignTranslateBtn.implicitWidth
                    implicitHeight: foreignTranslateBtn.implicitHeight

                    PillButton {
                        id: foreignTranslateBtn
                        text: "译为简体 ▾"
                        compact: true
                        implicitHeight: 28
                        horizontalPadding: 11
                        fontSize: 11
                        variant: "primary"
                        onClicked: {
                            if (foreignTranslateMenu.opened) foreignTranslateMenu.close()
                            else foreignTranslateMenu.open()
                        }
                    }

                    Popup {
                        id: foreignTranslateMenu
                        x: Math.round(foreignTranslateWrap.width - width)
                        y: foreignTranslateWrap.height + 6
                        width: 152
                        padding: 6
                        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutsideParent
                        background: Rectangle {
                            radius: 12
                            color: theme.light ? Qt.rgba(1, 0.994, 0.985, 0.97) : Qt.rgba(theme.surface.r, theme.surface.g, theme.surface.b, 0.98)
                            border.width: 1
                            border.color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.12 : 0.18)
                        }
                        contentItem: ColumnLayout {
                            spacing: 4
                            PillButton {
                                Layout.fillWidth: true
                                compact: true
                                implicitHeight: 28
                                variant: "ghost"
                                text: "译本章"
                                onClicked: {
                                    foreignTranslateMenu.close()
                                    readingModel.convertChapterZhHans("llm", false)
                                }
                            }
                            PillButton {
                                Layout.fillWidth: true
                                compact: true
                                implicitHeight: 28
                                variant: "ghost"
                                text: "译全书…"
                                onClicked: {
                                    foreignTranslateMenu.close()
                                    readingModel.fetchBookZhHansEstimate()
                                }
                            }
                        }
                    }
                }

                SegmentedBar {
                    visible: readingModel.viewMode === "reader" && root.hasZhAny
                    itemHeight: 26
                    currentKey: readingModel.zhViewMode
                    items: [
                        { key: "zh", label: "简体" },
                        { key: "bilingual", label: "对照" },
                        { key: "orig", label: "原文" }
                    ]
                    onSelected: function(key) { root.switchZhViewModeAnchored(key) }
                }

                Item {
                    id: zhMoreWrap
                    visible: readingModel.viewMode === "reader" && root.hasZhAny && !readingModel.zhHansRunning
                    implicitWidth: zhMoreBtn.implicitWidth
                    implicitHeight: zhMoreBtn.implicitHeight

                    PillButton {
                        id: zhMoreBtn
                        text: "⋯"
                        compact: true
                        implicitHeight: 28
                        horizontalPadding: 9
                        fontSize: 12
                        variant: "ghost"
                        toolTipText: "简体转换更多操作"
                        onClicked: {
                            if (zhMoreMenu.opened) zhMoreMenu.close()
                            else zhMoreMenu.open()
                        }
                    }

                    Popup {
                        id: zhMoreMenu
                        x: Math.round(zhMoreWrap.width - width)
                        y: zhMoreWrap.height + 6
                        width: 158
                        padding: 6
                        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutsideParent
                        background: Rectangle {
                            radius: 12
                            color: theme.light ? Qt.rgba(1, 0.994, 0.985, 0.97) : Qt.rgba(theme.surface.r, theme.surface.g, theme.surface.b, 0.98)
                            border.width: 1
                            border.color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.12 : 0.18)
                        }
                        contentItem: ColumnLayout {
                            spacing: 4
                            PillButton {
                                visible: readingModel.zhHansStatus === "partial"
                                Layout.fillWidth: true
                                compact: true
                                implicitHeight: 28
                                variant: "ghost"
                                text: "继续翻译"
                                onClicked: {
                                    zhMoreMenu.close()
                                    readingModel.convertChapterZhHans("llm", false)
                                }
                            }
                            PillButton {
                                Layout.fillWidth: true
                                compact: true
                                implicitHeight: 28
                                variant: "ghost"
                                text: (readingModel.zhHansMethod === "opencc" || readingModel.chapterLanguage === "zh-Hant")
                                      ? "重新转换" : "重新翻译"
                                onClicked: {
                                    zhMoreMenu.close()
                                    const useOpenCc = (readingModel.zhHansMethod === "opencc" || readingModel.chapterLanguage === "zh-Hant")
                                    readingModel.convertChapterZhHans(useOpenCc ? "opencc" : "llm", true)
                                }
                            }
                            PillButton {
                                Layout.fillWidth: true
                                compact: true
                                implicitHeight: 28
                                variant: "ghost"
                                text: "译全书…"
                                onClicked: {
                                    zhMoreMenu.close()
                                    readingModel.fetchBookZhHansEstimate()
                                }
                            }
                        }
                    }
                }

                SegmentedBar {
                    visible: readingModel.viewMode === "reader"
                    itemHeight: 26
                    currentKey: backend.readerPaperTheme
                    items: [
                        { key: "auto", label: "跟随" },
                        { key: "warm", label: "暖纸" },
                        { key: "cold", label: "冷纸" },
                        { key: "night", label: "夜读" }
                    ]
                    onSelected: function(key) { backend.readerPaperTheme = key }
                }

                TypographyPopover {
                    visible: readingModel.viewMode === "reader"
                }

                PillButton {
                    visible: readingModel.viewMode === "reader"
                    text: "书脊"
                    iconName: "list"
                    compact: true
                    variant: readingModel.chapterPanelOpen ? "teal" : "ghost"
                    toolTipText: readingModel.chapterPanelOpen ? "收起左侧书脊 ([)" : "展开左侧书脊 ([)"
                    onClicked: readingModel.chapterPanelOpen = !readingModel.chapterPanelOpen
                }

                PillButton {
                    visible: readingModel.viewMode === "reader"
                    text: "伴读坞"
                    iconName: "sparkles"
                    compact: true
                    variant: readingModel.companionPanelOpen ? "teal" : "ghost"
                    toolTipText: readingModel.companionPanelOpen ? "收起伴读坞 (])" : "展开读前 / 读中 / 读后伴读坞 (])"
                    onClicked: readingModel.companionPanelOpen = !readingModel.companionPanelOpen
                }
            }
        }

        StackLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            currentIndex: readingModel.viewMode === "catalog" ? 1
                        : (readingModel.viewMode === "reader" ? 2
                           : (readingModel.viewMode === "records" ? 3 : 0))

            // 0: 书架（封面墙）
            Item {
                ColumnLayout {
                    anchors.fill: parent
                    spacing: 14

                    ColumnLayout {
                        visible: readingModel.shelfStatusFilter === "all"
                                 && readingModel.shelfRecent.length > 0
                                 && readingModel.shelfQuery.trim().length === 0
                                 && Object.keys(root.heroBook).length > 0
                        Layout.fillWidth: true
                        spacing: 10

                        GlassCard {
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
                                            text: root.displayBookTitle(root.heroBook)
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
                                        text: "《" + root.displayBookTitle(root.heroBook) + "》"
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

                        // Compact horizontal strip for additional recently read books (up to 4)
                        RowLayout {
                            visible: readingModel.shelfRecent.length > 1
                            Layout.fillWidth: true
                            spacing: 10

                            Label {
                                text: "最近在读"
                                font.pixelSize: Math.max(10, theme.fontSize - 2)
                                font.weight: Font.DemiBold
                                color: theme.muted
                                Layout.alignment: Qt.AlignVCenter
                            }

                            Flickable {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 64
                                contentWidth: recentStripRow.implicitWidth
                                contentHeight: 64
                                clip: true
                                boundsBehavior: Flickable.StopAtBounds

                                Row {
                                    id: recentStripRow
                                    spacing: 10

                                    Repeater {
                                        model: readingModel.shelfRecent.slice(1, 5)
                                        delegate: Rectangle {
                                            id: miniRecentCard
                                            required property var modelData
                                            readonly property string mUid: String((modelData && modelData.uid) || "")
                                            readonly property int mCh: Number((modelData && modelData.n) || 0)
                                            readonly property int mTotal: Math.max(0, Number((modelData && modelData.chapters) || 0))
                                            readonly property string mTitle: (readingModel.zhViewMode !== "orig" && modelData && modelData.zh_title)
                                                                           ? String(modelData.zh_title)
                                                                           : String((modelData && (modelData.book_title || modelData.uid)) || "")
                                            readonly property string mSub: (mTotal > 0 ? ("第 " + mCh + "/" + mTotal + " 章") : ("第 " + mCh + " 章"))
                                                                         + ((modelData && modelData.title) ? (" · " + String(modelData.title)) : "")
                                            readonly property real mRatio: mTotal > 0 ? Math.min(1, Math.max(0.05, mCh / mTotal)) : 0

                                            width: 224
                                            height: 64
                                            radius: 12
                                            color: miniMa.containsMouse
                                                   ? (theme.light ? Qt.rgba(1, 0.992, 0.980, 0.94) : Qt.rgba(theme.surface.r, theme.surface.g, theme.surface.b, 0.92))
                                                   : (theme.light ? Qt.rgba(1, 0.992, 0.980, 0.78) : Qt.rgba(theme.surface.r, theme.surface.g, theme.surface.b, 0.70))
                                            border.width: 1
                                            border.color: miniMa.containsMouse
                                                          ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.36)
                                                          : Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.08 : 0.14)

                                            Rectangle {
                                                anchors.left: parent.left
                                                anchors.top: parent.top
                                                anchors.bottom: parent.bottom
                                                anchors.topMargin: 8
                                                anchors.bottomMargin: 8
                                                width: 4
                                                radius: 2
                                                color: root.coverPair(miniRecentCard.mUid)[0]
                                            }

                                            Text {
                                                anchors.left: parent.left
                                                anchors.right: parent.right
                                                anchors.top: parent.top
                                                anchors.leftMargin: 13
                                                anchors.rightMargin: 10
                                                anchors.topMargin: 11
                                                text: miniRecentCard.mTitle
                                                font.pixelSize: Math.max(11, theme.fontSize - 1)
                                                font.weight: Font.DemiBold
                                                color: theme.foreground
                                                elide: Text.ElideRight
                                            }

                                            Text {
                                                anchors.left: parent.left
                                                anchors.right: parent.right
                                                anchors.top: parent.top
                                                anchors.leftMargin: 13
                                                anchors.rightMargin: 10
                                                anchors.topMargin: 32
                                                text: miniRecentCard.mSub
                                                font.pixelSize: Math.max(9, theme.fontSize - 3)
                                                color: theme.muted
                                                elide: Text.ElideRight
                                            }

                                            Rectangle {
                                                visible: miniRecentCard.mRatio > 0
                                                anchors.left: parent.left
                                                anchors.right: parent.right
                                                anchors.bottom: parent.bottom
                                                anchors.leftMargin: 12
                                                anchors.rightMargin: 10
                                                anchors.bottomMargin: 6
                                                height: 3
                                                radius: 1.5
                                                color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.08)
                                                Rectangle {
                                                    anchors.left: parent.left
                                                    anchors.top: parent.top
                                                    anchors.bottom: parent.bottom
                                                    width: parent.width * miniRecentCard.mRatio
                                                    radius: 1.5
                                                    color: theme.accent
                                                }
                                            }

                                            MouseArea {
                                                id: miniMa
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: readingModel.openBook(miniRecentCard.mUid, miniRecentCard.mCh)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 10

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 180
                            Layout.maximumWidth: 340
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

                        SegmentedBar {
                            itemHeight: 28
                            currentKey: readingModel.shelfStatusFilter
                            items: [
                                { key: "all", label: "全部" },
                                { key: "reading", label: readingModel.shelfModel.readingCount > 0 ? ("在读 " + readingModel.shelfModel.readingCount) : "在读" },
                                { key: "finished", label: readingModel.shelfModel.finishedCount > 0 ? ("已读 " + readingModel.shelfModel.finishedCount) : "已读" },
                                { key: "notes", label: readingModel.shelfModel.notesCount > 0 ? ("有伴读 " + readingModel.shelfModel.notesCount) : "有伴读" }
                            ]
                            onSelected: function(key) { readingModel.shelfStatusFilter = key }
                        }

                        Label {
                            text: (readingModel.busy && readingModel.shelfBooks.length === 0)
                                  ? "正在读取书架…"
                                  : (readingModel.shelfModel.count + " 本")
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

                    GridView {
                        id: shelfGrid
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        reuseItems: true
                        cacheBuffer: 612
                        boundsBehavior: Flickable.StopAtBounds
                        maximumFlickVelocity: 6000
                        flickDeceleration: 2400
                        cellWidth: Math.max(200, Math.floor(width / Math.max(2, Math.floor(width / 238))))
                        cellHeight: 204
                        model: readingModel.shelfModel
                        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                        delegate: Item {
                            id: shelfCard
                            required property string uid
                            required property string displayTitle
                            required property string author
                            required property string subject
                            required property string metaText
                            required property color coverTop
                            required property color coverBottom
                            required property string zhBadge
                            required property string recentLabel
                            required property string readingStatus
                            required property double progressRatio
                            required property string statusBadge

                            readonly property bool cardHovered: cardMa.containsMouse && !shelfGrid.moving
                            readonly property string badgeText: statusBadge.length > 0 ? statusBadge : recentLabel
                            readonly property bool isFinished: readingStatus === "finished"

                            width: shelfGrid.cellWidth
                            height: shelfGrid.cellHeight

                            // Lightweight soft drop shadow (no clip, no Behavior)
                            Rectangle {
                                x: 6
                                y: 9
                                width: parent.width - 12
                                height: parent.height - 11
                                radius: 17
                                color: theme.light
                                       ? Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, shelfCard.cardHovered ? 0.08 : 0.045)
                                       : Qt.rgba(0, 0, 0, shelfCard.cardHovered ? 0.28 : 0.18)
                            }

                            // Card surface (zero clip, zero QtQuick.Layouts, zero JS calls)
                            Rectangle {
                                id: cardBody
                                anchors.fill: parent
                                anchors.margins: 7
                                radius: 16
                                color: theme.light
                                       ? Qt.rgba(1.0, 0.992, 0.980, 0.90)
                                       : Qt.rgba(theme.surface.r, theme.surface.g, theme.surface.b, 0.76)
                                border.width: 1
                                border.color: shelfCard.cardHovered
                                              ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.36)
                                              : Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.09 : 0.18)

                                Rectangle {
                                    id: coverRect
                                    anchors.top: parent.top
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.margins: 10
                                    height: 132
                                    radius: 11
                                    gradient: Gradient {
                                        orientation: Gradient.Vertical
                                        GradientStop { position: 0.0; color: shelfCard.coverTop }
                                        GradientStop { position: 1.0; color: shelfCard.coverBottom }
                                    }

                                    // Subtle book spine accent inset cleanly inside rounded corners
                                    Rectangle {
                                        x: 0
                                        y: 10
                                        width: 4
                                        height: parent.height - 20
                                        radius: 2
                                        color: Qt.rgba(1, 1, 1, 0.22)
                                    }

                                    Text {
                                        id: coverAuthorTxt
                                        anchors.top: parent.top
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.topMargin: 11
                                        anchors.leftMargin: 11
                                        anchors.rightMargin: 11
                                        text: shelfCard.author
                                        font.pixelSize: 9
                                        color: Qt.rgba(1, 1, 1, 0.85)
                                        elide: Text.ElideRight
                                    }

                                    Text {
                                        anchors.top: coverAuthorTxt.bottom
                                        anchors.topMargin: 5
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.leftMargin: 11
                                        anchors.rightMargin: 11
                                        text: shelfCard.displayTitle
                                        font.family: root.serif
                                        font.pixelSize: theme.fontSize + 2
                                        font.weight: Font.Bold
                                        color: "white"
                                        wrapMode: Text.Wrap
                                        maximumLineCount: 3
                                        elide: Text.ElideRight
                                    }

                                    Rectangle {
                                        id: coverZhPill
                                        visible: shelfCard.zhBadge.length > 0
                                        anchors.right: parent.right
                                        anchors.bottom: parent.bottom
                                        anchors.rightMargin: 10
                                        anchors.bottomMargin: 9
                                        width: coverZhLbl.implicitWidth + 9
                                        height: 16
                                        radius: 8
                                        color: Qt.rgba(1, 1, 1, 0.24)
                                        Text {
                                            id: coverZhLbl
                                            anchors.centerIn: parent
                                            text: shelfCard.zhBadge
                                            font.pixelSize: 9
                                            font.weight: Font.DemiBold
                                            color: "white"
                                        }
                                    }

                                    Text {
                                        visible: shelfCard.subject.length > 0
                                        anchors.left: parent.left
                                        anchors.right: coverZhPill.visible ? coverZhPill.left : parent.right
                                        anchors.bottom: parent.bottom
                                        anchors.leftMargin: 11
                                        anchors.rightMargin: coverZhPill.visible ? 6 : 11
                                        anchors.bottomMargin: 10
                                        text: shelfCard.subject
                                        font.pixelSize: 9
                                        color: Qt.rgba(1, 1, 1, 0.78)
                                        elide: Text.ElideRight
                                    }
                                    Rectangle {
                                        visible: shelfCard.readingStatus === "reading" && shelfCard.progressRatio > 0
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.bottom: parent.bottom
                                        anchors.leftMargin: 8
                                        anchors.rightMargin: 8
                                        anchors.bottomMargin: 4
                                        height: 3
                                        radius: 1.5
                                        color: Qt.rgba(1, 1, 1, 0.22)
                                        Rectangle {
                                            anchors.left: parent.left
                                            anchors.top: parent.top
                                            anchors.bottom: parent.bottom
                                            width: parent.width * shelfCard.progressRatio
                                            radius: 1.5
                                            color: Qt.rgba(1, 1, 1, 0.88)
                                        }
                                    }
                                }

                                Text {
                                    id: cardTitleTxt
                                    anchors.top: coverRect.bottom
                                    anchors.topMargin: 8
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.leftMargin: 13
                                    anchors.rightMargin: 13
                                    text: shelfCard.displayTitle
                                    font.pixelSize: Math.max(11, theme.fontSize)
                                    font.weight: Font.DemiBold
                                    color: theme.foreground
                                    elide: Text.ElideRight
                                }

                                Rectangle {
                                    id: recentPill
                                    visible: shelfCard.badgeText.length > 0
                                    anchors.right: parent.right
                                    anchors.bottom: parent.bottom
                                    anchors.rightMargin: 12
                                    anchors.bottomMargin: 9
                                    width: rtBadgeLbl.implicitWidth + 12
                                    height: 16
                                    radius: 8
                                    color: shelfCard.isFinished
                                           ? Qt.rgba(theme.success.r, theme.success.g, theme.success.b, theme.light ? 0.16 : 0.24)
                                           : Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.13)
                                    Text {
                                        id: rtBadgeLbl
                                        anchors.centerIn: parent
                                        text: shelfCard.badgeText
                                        font.pixelSize: Math.max(9, theme.fontSize - 4)
                                        font.weight: Font.DemiBold
                                        color: shelfCard.isFinished
                                               ? (theme.light ? "#2f7d6b" : theme.success)
                                               : (theme.light ? Qt.darker(theme.accent, 1.30) : theme.accent)
                                    }
                                }

                                Text {
                                    anchors.left: parent.left
                                    anchors.right: recentPill.visible ? recentPill.left : parent.right
                                    anchors.bottom: parent.bottom
                                    anchors.leftMargin: 13
                                    anchors.rightMargin: recentPill.visible ? 6 : 13
                                    anchors.bottomMargin: 10
                                    text: shelfCard.metaText
                                    font.pixelSize: Math.max(10, theme.fontSize - 3)
                                    color: theme.light ? Qt.darker(theme.accent, 1.15) : theme.accent
                                    elide: Text.ElideRight
                                }

                                MouseArea {
                                    id: cardMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: function(mouse) {
                                        if (mouse.button === Qt.RightButton) {
                                            shelfCardMenu.targetUid = shelfCard.uid
                                            shelfCardMenu.targetStatus = shelfCard.readingStatus
                                            shelfCardMenu.popup()
                                        } else {
                                            readingModel.openBook(shelfCard.uid, 0)
                                        }
                                    }
                                }
                            }
                        }
                    }

                    Menu {
                        id: shelfCardMenu
                        property string targetUid: ""
                        property string targetStatus: "unread"

                        MenuItem {
                            text: shelfCardMenu.targetStatus === "reading" ? "继续阅读" : "翻开阅读"
                            onTriggered: {
                                if (shelfCardMenu.targetUid.length > 0)
                                    readingModel.openBook(shelfCardMenu.targetUid, 0)
                            }
                        }
                        MenuItem {
                            text: shelfCardMenu.targetStatus === "finished" ? "改回在读" : "标为已读完"
                            onTriggered: {
                                if (shelfCardMenu.targetUid.length > 0)
                                    readingModel.setBookReadingStatus(
                                        shelfCardMenu.targetUid,
                                        shelfCardMenu.targetStatus === "finished" ? "reading" : "finished",
                                        0)
                            }
                        }
                        MenuItem {
                            visible: shelfCardMenu.targetStatus !== "unread"
                            height: visible ? implicitHeight : 0
                            text: "移出阅读记录"
                            onTriggered: {
                                if (shelfCardMenu.targetUid.length > 0)
                                    readingModel.setBookReadingStatus(shelfCardMenu.targetUid, "unread", 0)
                            }
                        }
                    }

                    Label {
                        visible: !readingModel.busy && readingModel.shelfModel.count === 0
                        Layout.alignment: Qt.AlignHCenter
                        Layout.bottomMargin: 40
                        text: {
                            if (readingModel.shelfBooks.length === 0) return "书架还是空的"
                            if (readingModel.shelfQuery.trim().length > 0) return "没有匹配的书，换个关键词试试"
                            if (readingModel.shelfStatusFilter === "reading") return "还没有在读的书"
                            if (readingModel.shelfStatusFilter === "finished") return "还没有标为已读的书"
                            if (readingModel.shelfStatusFilter === "notes") return "还没有带伴读记录的书"
                            return "没有匹配的书，换个关键词试试"
                        }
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
                                reuseItems: true
                                cacheBuffer: 460
                                boundsBehavior: Flickable.StopAtBounds
                                maximumFlickVelocity: 6000
                                flickDeceleration: 2400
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
                                        RowLayout {
                                            Layout.fillWidth: true
                                            spacing: 6
                                            Label {
                                                text: root.displayBookTitle(modelData)
                                                Layout.fillWidth: true
                                                elide: Text.ElideRight
                                                color: theme.foreground
                                                font.weight: Font.DemiBold
                                            }
                                            Rectangle {
                                                readonly property string zb: root.zhSummaryBadge(modelData)
                                                visible: zb.length > 0
                                                implicitWidth: catZhLbl.implicitWidth + 10
                                                implicitHeight: 17
                                                radius: 8
                                                color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.14 : 0.22)
                                                Label {
                                                    id: catZhLbl
                                                    anchors.centerIn: parent
                                                    text: parent.zb
                                                    font.pixelSize: 9
                                                    font.weight: Font.DemiBold
                                                    color: theme.light ? Qt.darker(theme.accent, 1.35) : theme.accent
                                                }
                                            }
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

            // 2: 阅读（ReadingSpine + 纸面舞台 + ReadingCompanionDock）
            Item {
                RowLayout {
                    anchors.fill: parent
                    spacing: 14

                    ReadingSpine {
                        id: readingSpine
                        visible: readingModel.chapterPanelOpen
                        Layout.preferredWidth: 268
                        Layout.fillHeight: true
                        onJumpToBlock: function(bid) { root.focusBlock(bid, "") }
                    }

                    // 纸面舞台
                    GlassCard {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        cardRadius: 20

                        SoftGlow {
                            visible: root.paperThemeKey === "auto"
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
                            color: root.paperBg
                            border.width: 1
                            border.color: root.paperBorder
                            clip: true

                            // Top 3px reading progress bar
                            Rectangle {
                                id: progressTrack
                                anchors.top: parent.top
                                anchors.left: parent.left
                                anchors.right: parent.right
                                height: 3
                                z: 20
                                color: "transparent"
                                Rectangle {
                                    anchors.top: parent.top
                                    anchors.left: parent.left
                                    height: parent.height
                                    color: root.paperAccent
                                    width: {
                                        const denom = Math.max(1, readerFlickable.contentHeight - readerFlickable.height)
                                        const pct = Math.max(0, Math.min(1, readerFlickable.contentY / denom))
                                        return parent.width * pct
                                    }
                                }
                            }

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
                                        Label { text: root.displayBookTitle(readingModel.currentBook); color: root.paperMuted; font.pixelSize: Math.max(10, theme.fontSize - 2) }
                                        Label {
                                            visible: (readingModel.currentBook.subject || readingModel.currentBook.category || "").length > 0
                                            text: "·"
                                            color: root.paperMuted
                                        }
                                        Label { text: readingModel.currentBook.subject || readingModel.currentBook.category || ""; color: root.paperMuted; font.pixelSize: Math.max(10, theme.fontSize - 2) }
                                        GlassChip {
                                            visible: (readingModel.effectiveProfile.name || "").length > 0
                                            text: readingModel.effectiveProfile.name || ""
                                            variant: "accent"
                                            chipHeight: 21
                                        }
                                        Item { Layout.fillWidth: true }
                                        Label {
                                            visible: readingModel.chapterBlocks.length === 0
                                            text: readingModel.busy ? "正在加载章节…" : "从书架或书目选择一本书开始阅读"
                                            color: root.paperMuted
                                            font.pixelSize: Math.max(10, theme.fontSize - 2)
                                        }
                                    }

                                    // Slim zh-Hans translation progress bar
                                    Rectangle {
                                        visible: readingModel.zhHansRunning || readingModel.zhHansBookRunning
                                        Layout.fillWidth: true
                                        implicitHeight: 34
                                        radius: 10
                                        color: Qt.rgba(root.paperAccent.r, root.paperAccent.g, root.paperAccent.b, root.paperDark ? 0.16 : 0.08)
                                        border.width: 1
                                        border.color: Qt.rgba(root.paperAccent.r, root.paperAccent.g, root.paperAccent.b, 0.24)

                                        RowLayout {
                                            anchors.fill: parent
                                            anchors.leftMargin: 12
                                            anchors.rightMargin: 8
                                            spacing: 8

                                            BusyIndicator {
                                                running: readingModel.zhHansRunning || readingModel.zhHansBookRunning
                                                implicitWidth: 16
                                                implicitHeight: 16
                                            }

                                            Label {
                                                Layout.fillWidth: true
                                                text: readingModel.zhHansProgressText || "正在转换为简体…"
                                                font.pixelSize: Math.max(10, theme.fontSize - 2)
                                                font.weight: Font.Medium
                                                color: root.paperFg
                                                elide: Text.ElideRight
                                            }

                                            PillButton {
                                                text: "取消"
                                                compact: true
                                                implicitHeight: 22
                                                horizontalPadding: 9
                                                fontSize: 10
                                                variant: "ghost"
                                                onClicked: {
                                                    if (readingModel.zhHansRunning) readingModel.cancelChapterZhHans()
                                                    else readingModel.cancelBookZhHans()
                                                }
                                            }
                                        }
                                    }

                                    // Arrival banner
                                    Rectangle {
                                        visible: readingModel.arrivalActive && readingModel.chapterBlocks.length > 0
                                        Layout.fillWidth: true
                                        implicitHeight: arrFlow.implicitHeight + 16
                                        radius: 12
                                        color: Qt.rgba(root.paperAccent.r, root.paperAccent.g, root.paperAccent.b, root.paperDark ? 0.16 : 0.08)
                                        border.width: 1
                                        border.color: Qt.rgba(root.paperAccent.r, root.paperAccent.g, root.paperAccent.b, 0.28)

                                        Flow {
                                            id: arrFlow
                                            anchors.left: parent.left
                                            anchors.right: parent.right
                                            anchors.verticalCenter: parent.verticalCenter
                                            anchors.leftMargin: 12
                                            anchors.rightMargin: 10
                                            spacing: 7

                                            GlassChip {
                                                text: root.arrFrom === "daily" ? "来自往期日课"
                                                      : (root.arrFrom === "footnote" ? "来自正文注释" : "来自书库检索")
                                                variant: "accent"
                                                chipHeight: 22
                                            }
                                            Label {
                                                visible: root.arrQuery.length > 0 || root.arrFn.length > 0
                                                text: root.arrQuery.length > 0 ? ("「" + root.arrQuery + "」") : ("注 [" + root.arrFn + "]")
                                                font.pixelSize: Math.max(10, theme.fontSize - 2)
                                                font.weight: Font.DemiBold
                                                color: root.paperFg
                                                elide: Text.ElideRight
                                                verticalAlignment: Text.AlignVCenter
                                                height: 24
                                            }
                                            PillButton {
                                                visible: root.arrBlockIds.length > 0
                                                text: "定位到 " + root.arrBlockIds.slice(0, 2).join(", ")
                                                compact: true
                                                implicitHeight: 24
                                                horizontalPadding: 9
                                                fontSize: 10
                                                variant: "soft"
                                                onClicked: root.focusBlock(String(root.arrBlockIds[0]), root.arrHl)
                                            }
                                            PillButton {
                                                text: "解释这段"
                                                compact: true
                                                implicitHeight: 24
                                                horizontalPadding: 9
                                                fontSize: 10
                                                variant: "primary"
                                                onClicked: {
                                                    const blocks = root.listOf(readingModel.chapterBlocks)
                                                    const ids = root.arrBlockIds.length
                                                                ? root.arrBlockIds
                                                                : (blocks.length > 0 ? [String(blocks[0].id || "")] : [])
                                                    readingModel.runSelectionAssist("explain", "说透这句", ids, root.arrivalBlockText(), "", false)
                                                }
                                            }
                                            PillButton {
                                                visible: root.arrQuery.length > 0
                                                text: "带原问题追问"
                                                compact: true
                                                implicitHeight: 24
                                                horizontalPadding: 9
                                                fontSize: 10
                                                variant: "teal"
                                                onClicked: {
                                                    const blocks = root.listOf(readingModel.chapterBlocks)
                                                    const ids = root.arrBlockIds.length
                                                                ? root.arrBlockIds
                                                                : (blocks.length > 0 ? [String(blocks[0].id || "")] : [])
                                                    readingModel.setSelection(ids, root.arrivalBlockText())
                                                    readingModel.companionPanelOpen = true
                                                    companionDock.setAskText(root.arrQuery)
                                                    companionDock.focusAskInput()
                                                }
                                            }
                                            PillButton {
                                                visible: root.arrFrom === "search" && root.arrQuery.length > 0
                                                text: "去书库重搜 ↗"
                                                compact: true
                                                implicitHeight: 24
                                                horizontalPadding: 9
                                                fontSize: 10
                                                variant: "ghost"
                                                onClicked: {
                                                    backend.switchTab("search")
                                                    searchModel.ask(root.arrQuery)
                                                }
                                            }
                                            PillButton {
                                                visible: root.arrFrom === "footnote" && root.arrSrcN > 0
                                                text: "回到第 " + root.arrSrcN + " 章"
                                                compact: true
                                                implicitHeight: 24
                                                horizontalPadding: 9
                                                fontSize: 10
                                                variant: "soft"
                                                onClicked: readingModel.selectChapter(root.arrSrcN)
                                            }
                                            PillButton {
                                                text: "×"
                                                compact: true
                                                implicitHeight: 24
                                                horizontalPadding: 8
                                                fontSize: 11
                                                variant: "ghost"
                                                onClicked: readingModel.dismissArrival()
                                            }
                                        }
                                    }

                                    Label {
                                        visible: readingModel.chapterBlocks.length > 0
                                        text: (root.zhMode !== "orig" && readingModel.zhHansTitle.length > 0)
                                              ? readingModel.zhHansTitle
                                              : (readingModel.chapterInfo.title || "")
                                        font.family: backend.readerFontFamily
                                        font.pixelSize: backend.readerFontSize + 10
                                        font.weight: Font.Bold
                                        color: root.paperFg
                                        wrapMode: Text.Wrap
                                        Layout.fillWidth: true
                                    }

                                    RowLayout {
                                        visible: readingModel.chapterBlocks.length > 0
                                        Layout.fillWidth: true
                                        spacing: 16
                                        Label { text: "<b>" + root.formatChars(readingModel.chapterInfo.chars) + "</b>"; textFormat: Text.RichText; font.pixelSize: Math.max(10, theme.fontSize - 2); color: root.paperMuted }
                                        Label { text: "约 <b>" + (readingModel.chapterInfo.minutes || 1) + "</b> 分钟"; textFormat: Text.RichText; font.pixelSize: Math.max(10, theme.fontSize - 2); color: root.paperMuted }
                                        Label { text: "<b>" + readingModel.chapterParas + "</b> 段"; textFormat: Text.RichText; font.pixelSize: Math.max(10, theme.fontSize - 2); color: root.paperMuted }
                                        Label {
                                            visible: backend.readerInlineMarks && readingModel.unifiedGlossary.length > 0
                                            text: "术语标线已开启"
                                            color: root.paperAccent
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
                                    color: root.paperLineCol
                                }

                                // Scrollable paper body
                                Flickable {
                                    id: readerFlickable
                                    objectName: "readerFlickable"
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    contentWidth: width
                                    contentHeight: blocksCol.implicitHeight + 56
                                    clip: true
                                    boundsBehavior: Flickable.StopAtBounds
                                    maximumFlickVelocity: 6000
                                    flickDeceleration: 2400
                                    ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                                    Component.onCompleted: readingModel.multiSelector.setContainer(readerFlickable)
                                    onContentYChanged: scrollSyncTimer.restart()

                                    TapHandler {
                                        onTapped: root.hideSelectionBar()
                                    }

                                    ColumnLayout {
                                        id: blocksCol
                                        readonly property int actionGutter: (root.zhMode === "zh"
                                                                             && readingModel.zhHansStatus !== "none")
                                                                            ? 58 : 30
                                        width: Math.min(Math.max(240, parent.width - 56), backend.readerMeasure + actionGutter)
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
                                                readonly property var zhBlk: (readingModel.zhHans && readingModel.zhHans.blocks)
                                                                             ? readingModel.zhBlockFor(blkId) : ({})
                                                readonly property string zhBlkStatus: String((zhBlk && zhBlk.status) || "")
                                                readonly property bool zhIsRefused: root.zhMode !== "orig"
                                                                                    && (zhBlkStatus === "refused" || zhBlkStatus === "failed")
                                                readonly property bool hasZh: readingModel.hasZhBlock(blkId)
                                                readonly property bool showZh: root.zhMode !== "orig" && hasZh
                                                readonly property bool showOrigCard: hasZh && (root.zhMode === "bilingual"
                                                                                               || (root.zhMode === "zh" && root.isOrigExpanded(blkId)))
                                                readonly property string origText: String(modelData.clean_text || modelData.text || "")
                                                readonly property string btext: (showZh && zhBlk.text !== undefined && String(zhBlk.text || "").length > 0)
                                                                                ? String(zhBlk.text) : origText
                                                readonly property var effectiveFnRefs: showZh
                                                                                       ? root.effectiveFnRefsFor(modelData.fn_refs, zhBlk.fn_offsets, zhBlk.fn_previews)
                                                                                       : modelData.fn_refs
                                                readonly property int headingLevel: Number(modelData.level || 2)
                                                readonly property bool isSelected: blkId.length > 0 && root.selBlockIds.indexOf(blkId) >= 0
                                                readonly property bool isFlashed: blkId.length > 0 && root.flashedBlockId === blkId
                                                readonly property bool isActiveFnDef: blkId.length > 0 && root.activeFootnoteDefBlockId === blkId
                                                readonly property var pinnedNotes: root.notesForBlock(blkId, index)

                                                HoverHandler { id: blkHover }

                                                Rectangle {
                                                    visible: blkItem.isFlashed || blkItem.isSelected || blkItem.isActiveFnDef
                                                    anchors.fill: parent
                                                    anchors.leftMargin: -10
                                                    anchors.rightMargin: -6
                                                    anchors.topMargin: -4
                                                    anchors.bottomMargin: -2
                                                    radius: 10
                                                    color: (blkItem.isFlashed || blkItem.isActiveFnDef)
                                                           ? Qt.rgba(root.paperAccent.r, root.paperAccent.g, root.paperAccent.b, root.paperDark ? 0.20 : 0.12)
                                                           : Qt.rgba(root.paperAccent.r, root.paperAccent.g, root.paperAccent.b, root.paperDark ? 0.10 : 0.06)
                                                    border.width: 1
                                                    border.color: Qt.rgba(root.paperAccent.r, root.paperAccent.g, root.paperAccent.b,
                                                                          (blkItem.isFlashed || blkItem.isActiveFnDef) ? 0.45 : 0.22)
                                                }

                                                // Subtle paragraph-end 原 peek toggle button (zh mode only, inside dedicated right gutter)
                                                Rectangle {
                                                    id: origPeekBtn
                                                    readonly property bool expanded: root.isOrigExpanded(blkItem.blkId)
                                                    visible: root.zhMode === "zh" && blkItem.hasZh && blkItem.bk !== "image"
                                                    anchors.top: parent.top
                                                    anchors.right: trigBtn.left
                                                    anchors.rightMargin: 4
                                                    anchors.topMargin: 4
                                                    width: 22
                                                    height: 22
                                                    radius: 11
                                                    z: 5
                                                    opacity: (expanded || blkHover.hovered || origPeekMa.containsMouse) ? 1.0 : 0.32
                                                    color: (expanded || origPeekMa.containsMouse)
                                                           ? Qt.rgba(root.paperAccent.r, root.paperAccent.g, root.paperAccent.b, 0.16)
                                                           : root.paperBg
                                                    border.width: 1
                                                    border.color: Qt.rgba(root.paperAccent.r, root.paperAccent.g, root.paperAccent.b,
                                                                          (expanded || origPeekMa.containsMouse) ? 0.42 : 0.22)

                                                    Label {
                                                        anchors.centerIn: parent
                                                        text: "原"
                                                        font.pixelSize: 10
                                                        font.weight: origPeekBtn.expanded ? Font.DemiBold : Font.Normal
                                                        color: root.paperAccent
                                                    }

                                                    ToolTip.visible: origPeekMa.containsMouse
                                                    ToolTip.text: origPeekBtn.expanded ? "收起本段原文" : "速览本段原文"

                                                    MouseArea {
                                                        id: origPeekMa
                                                        anchors.fill: parent
                                                        hoverEnabled: true
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: root.toggleOrigExpanded(blkItem.blkId)
                                                    }
                                                }

                                                // Subtle paragraph-end ✦ trigger button (inside dedicated right gutter, clear of scrollbar)
                                                Rectangle {
                                                    id: trigBtn
                                                    visible: blkItem.bk !== "image" && blkItem.btext.length > 0
                                                             && (blkHover.hovered || blkItem.isSelected || trigMa.containsMouse)
                                                    anchors.top: parent.top
                                                    anchors.right: parent.right
                                                    anchors.rightMargin: 2
                                                    anchors.topMargin: 4
                                                    width: 22
                                                    height: 22
                                                    radius: 11
                                                    z: 5
                                                    color: (trigMa.containsMouse || blkItem.isSelected)
                                                           ? Qt.rgba(root.paperAccent.r, root.paperAccent.g, root.paperAccent.b, 0.18)
                                                           : root.paperBg
                                                    border.width: 1
                                                    border.color: Qt.rgba(root.paperAccent.r, root.paperAccent.g, root.paperAccent.b, trigMa.containsMouse ? 0.45 : 0.24)

                                                    Label {
                                                        anchors.centerIn: parent
                                                        text: "✦"
                                                        font.pixelSize: 11
                                                        color: root.paperAccent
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
                                                    anchors.rightMargin: blocksCol.actionGutter
                                                    anchors.top: parent.top
                                                    anchors.topMargin: 2
                                                    spacing: 4

                                                    // Refused / Failed fallback badge
                                                    RowLayout {
                                                        visible: blkItem.zhIsRefused
                                                        Layout.fillWidth: true
                                                        Item { Layout.fillWidth: true }
                                                        GlassChip {
                                                            text: blkItem.zhBlkStatus === "refused"
                                                                  ? "模型拒译 · 保留原文" : "翻译失败 · 保留原文"
                                                            variant: "warn"
                                                            chipHeight: 19
                                                            fontSize: 9
                                                        }
                                                    }

                                                    // Heading with H1/H2/H3/H4 hierarchy
                                                    TextEdit {
                                                        visible: blkItem.bk === "heading" && blkItem.btext.length > 0
                                                        Layout.fillWidth: true
                                                        Layout.topMargin: blkItem.headingLevel <= 1 ? 14 : (blkItem.headingLevel === 2 ? 10 : 6)
                                                        text: visible ? root.richBlockHtml(blkItem.btext, blkItem.blkId, blkItem.effectiveFnRefs, false, 1.35) : ""
                                                        textFormat: TextEdit.RichText
                                                        readOnly: true
                                                        selectByMouse: true
                                                        selectByKeyboard: true
                                                        persistentSelection: true
                                                        font.family: backend.readerFontFamily
                                                        font.pixelSize: backend.readerFontSize + (blkItem.headingLevel <= 1 ? 8 : (blkItem.headingLevel === 2 ? 5 : (blkItem.headingLevel === 3 ? 2 : 0)))
                                                        font.weight: Font.Bold
                                                        color: root.paperFg
                                                        selectionColor: Qt.rgba(root.paperAccent.r, root.paperAccent.g, root.paperAccent.b, root.paperDark ? 0.38 : 0.25)
                                                        selectedTextColor: root.paperFg
                                                        wrapMode: TextEdit.Wrap
                                                        Component.onCompleted: if (visible) readingModel.multiSelector.registerEditor(this, blkItem.blkId, blkItem.index * 100)
                                                        Component.onDestruction: readingModel.multiSelector.unregisterEditor(this)
                                                        onVisibleChanged: {
                                                            if (visible) readingModel.multiSelector.registerEditor(this, blkItem.blkId, blkItem.index * 100)
                                                            else readingModel.multiSelector.unregisterEditor(this)
                                                        }
                                                        onLinkHovered: function(link) { root.setHoveredLink(link, blkItem.blkId, blkItem.effectiveFnRefs) }
                                                        onLinkActivated: function(link) { root.activateRichLink(link, blkItem.blkId, blkItem.effectiveFnRefs) }
                                                        onSelectedTextChanged: {
                                                            if (!readingModel.multiSelector.active && String(selectedText || "").trim().length > 0) {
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

                                                    // Paragraph
                                                    TextEdit {
                                                        visible: blkItem.bk === "paragraph"
                                                        Layout.fillWidth: true
                                                        text: visible ? root.richBlockHtml(blkItem.btext, blkItem.blkId, blkItem.effectiveFnRefs, true, backend.readerLineHeight) : ""
                                                        textFormat: TextEdit.RichText
                                                        readOnly: true
                                                        selectByMouse: true
                                                        selectByKeyboard: true
                                                        persistentSelection: true
                                                        font.family: backend.readerFontFamily
                                                        font.pixelSize: backend.readerFontSize
                                                        color: root.paperFg
                                                        selectionColor: Qt.rgba(root.paperAccent.r, root.paperAccent.g, root.paperAccent.b, root.paperDark ? 0.38 : 0.25)
                                                        selectedTextColor: root.paperFg
                                                        wrapMode: TextEdit.Wrap
                                                        Component.onCompleted: if (visible) readingModel.multiSelector.registerEditor(this, blkItem.blkId, blkItem.index * 100)
                                                        Component.onDestruction: readingModel.multiSelector.unregisterEditor(this)
                                                        onVisibleChanged: {
                                                            if (visible) readingModel.multiSelector.registerEditor(this, blkItem.blkId, blkItem.index * 100)
                                                            else readingModel.multiSelector.unregisterEditor(this)
                                                        }
                                                        onLinkHovered: function(link) { root.setHoveredLink(link, blkItem.blkId, blkItem.effectiveFnRefs) }
                                                        onLinkActivated: function(link) { root.activateRichLink(link, blkItem.blkId, blkItem.effectiveFnRefs) }
                                                        onSelectedTextChanged: {
                                                            if (!readingModel.multiSelector.active && String(selectedText || "").trim().length > 0) {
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

                                                    // Real list block
                                                    ColumnLayout {
                                                        id: listBlockCol
                                                        visible: blkItem.bk === "list"
                                                        Layout.fillWidth: true
                                                        Layout.leftMargin: 12
                                                        spacing: 6
                                                        readonly property var origListItems: root.listOf(blkItem.modelData.items)
                                                        readonly property var zhListItems: blkItem.showZh ? root.listOf(blkItem.zhBlk.items) : []
                                                        readonly property var listItems: zhListItems.length > 0 ? zhListItems : origListItems
                                                        readonly property var origItemFnRefs: root.listOf(blkItem.modelData.item_fn_refs)
                                                        readonly property var itemFnRefs: blkItem.showZh
                                                                                          ? root.effectiveItemFnRefsFor(origItemFnRefs, blkItem.zhBlk.item_fn_offsets, blkItem.zhBlk.item_fn_previews)
                                                                                          : origItemFnRefs
                                                        readonly property bool isOrdered: Boolean(blkItem.modelData.ordered)

                                                        Repeater {
                                                            model: blkItem.bk === "list"
                                                                   ? (listBlockCol.listItems.length > 0 ? listBlockCol.listItems : (blkItem.btext ? [blkItem.btext] : []))
                                                                   : []
                                                            delegate: RowLayout {
                                                                id: liRow
                                                                required property var modelData
                                                                required property int index
                                                                readonly property var itemRefs: (index < listBlockCol.itemFnRefs.length) ? listBlockCol.itemFnRefs[index] : []
                                                                Layout.fillWidth: true
                                                                spacing: 8
                                                                Label {
                                                                    Layout.alignment: Qt.AlignTop
                                                                    Layout.topMargin: 2
                                                                    text: listBlockCol.isOrdered ? ((liRow.index + 1) + ".") : "•"
                                                                    font.family: backend.readerFontFamily
                                                                    font.pixelSize: backend.readerFontSize
                                                                    font.weight: Font.DemiBold
                                                                    color: root.paperAccent
                                                                }
                                                                TextEdit {
                                                                    Layout.fillWidth: true
                                                                    text: root.richBlockHtml(String(liRow.modelData || ""), blkItem.blkId, liRow.itemRefs, true, backend.readerLineHeight)
                                                                    textFormat: TextEdit.RichText
                                                                    readOnly: true
                                                                    selectByMouse: true
                                                                    selectByKeyboard: true
                                                                    persistentSelection: true
                                                                    font.family: backend.readerFontFamily
                                                                    font.pixelSize: backend.readerFontSize
                                                                    color: root.paperFg
                                                                    selectionColor: Qt.rgba(root.paperAccent.r, root.paperAccent.g, root.paperAccent.b, root.paperDark ? 0.38 : 0.25)
                                                                    selectedTextColor: root.paperFg
                                                                    wrapMode: TextEdit.Wrap
                                                                    Component.onCompleted: readingModel.multiSelector.registerEditor(this, blkItem.blkId, blkItem.index * 100 + liRow.index)
                                                                    Component.onDestruction: readingModel.multiSelector.unregisterEditor(this)
                                                                    onLinkHovered: function(link) { root.setHoveredLink(link, blkItem.blkId, liRow.itemRefs) }
                                                                    onLinkActivated: function(link) { root.activateRichLink(link, blkItem.blkId, liRow.itemRefs) }
                                                                    onSelectedTextChanged: {
                                                                        if (!readingModel.multiSelector.active && String(selectedText || "").trim().length > 0) {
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
                                                        }
                                                    }

                                                    // Quote block
                                                    Rectangle {
                                                        visible: blkItem.bk === "quote"
                                                        Layout.fillWidth: true
                                                        Layout.topMargin: 4
                                                        Layout.bottomMargin: 4
                                                        implicitHeight: qBlkLbl.implicitHeight + 24
                                                        radius: 14
                                                        color: root.paperQuoteBg
                                                        border.width: 1
                                                        border.color: root.paperLineCol
                                                        Rectangle {
                                                            anchors.left: parent.left
                                                            anchors.top: parent.top
                                                            anchors.bottom: parent.bottom
                                                            anchors.topMargin: 10
                                                            anchors.bottomMargin: 10
                                                            width: 3
                                                            radius: 2
                                                            color: root.paperAccent
                                                        }
                                                        TextEdit {
                                                            id: qBlkLbl
                                                            anchors.left: parent.left
                                                            anchors.right: parent.right
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            anchors.leftMargin: 20
                                                            anchors.rightMargin: 18
                                                            text: blkItem.bk === "quote" ? root.richBlockHtml(blkItem.btext, blkItem.blkId, blkItem.effectiveFnRefs, true, Math.max(1.6, backend.readerLineHeight - 0.1)) : ""
                                                            textFormat: TextEdit.RichText
                                                            readOnly: true
                                                            selectByMouse: true
                                                            selectByKeyboard: true
                                                            persistentSelection: true
                                                            font.family: backend.readerFontFamily
                                                            font.pixelSize: Math.max(14, backend.readerFontSize - 1)
                                                            font.weight: Font.DemiBold
                                                            color: root.paperDark ? root.paperFg : Qt.darker(root.paperAccent, 1.15)
                                                            selectionColor: Qt.rgba(root.paperAccent.r, root.paperAccent.g, root.paperAccent.b, root.paperDark ? 0.38 : 0.25)
                                                            selectedTextColor: root.paperFg
                                                            wrapMode: TextEdit.Wrap
                                                            Component.onCompleted: if (visible) readingModel.multiSelector.registerEditor(this, blkItem.blkId, blkItem.index * 100)
                                                            Component.onDestruction: readingModel.multiSelector.unregisterEditor(this)
                                                            onVisibleChanged: {
                                                                if (visible) readingModel.multiSelector.registerEditor(this, blkItem.blkId, blkItem.index * 100)
                                                                else readingModel.multiSelector.unregisterEditor(this)
                                                            }
                                                            onLinkHovered: function(link) { root.setHoveredLink(link, blkItem.blkId, blkItem.effectiveFnRefs) }
                                                            onLinkActivated: function(link) { root.activateRichLink(link, blkItem.blkId, blkItem.effectiveFnRefs) }
                                                            onSelectedTextChanged: {
                                                                if (!readingModel.multiSelector.active && String(selectedText || "").trim().length > 0) {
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

                                                    // Real table block
                                                    Flickable {
                                                        id: tblFlick
                                                        visible: blkItem.bk === "table"
                                                        Layout.fillWidth: true
                                                        implicitHeight: visible ? (tblCol.implicitHeight + 6) : 0
                                                        contentWidth: Math.max(width, tblCol.implicitWidth)
                                                        clip: true
                                                        ScrollBar.horizontal: ScrollBar { policy: ScrollBar.AsNeeded }
                                                        readonly property var origTblHead: blkItem.bk === "table" ? root.listOf(blkItem.modelData.head) : []
                                                        readonly property var origTblRows: blkItem.bk === "table" ? root.listOf(blkItem.modelData.rows) : []
                                                        readonly property var zhTblHead: (blkItem.bk === "table" && blkItem.showZh) ? root.listOf(blkItem.zhBlk.head) : []
                                                        readonly property var zhTblRows: (blkItem.bk === "table" && blkItem.showZh) ? root.listOf(blkItem.zhBlk.rows) : []
                                                        readonly property var tblHead: zhTblHead.length > 0 ? zhTblHead : origTblHead
                                                        readonly property var tblRows: zhTblRows.length > 0 ? zhTblRows : origTblRows
                                                        readonly property var colWidths: {
                                                            const widths = []
                                                            const head = tblHead
                                                            const rows = tblRows
                                                            let cols = head.length
                                                            for (let r = 0; r < rows.length; r++)
                                                                cols = Math.max(cols, root.listOf(rows[r]).length)
                                                            const charPx = Math.max(11, backend.readerFontSize - 2)
                                                            for (let c = 0; c < cols; c++) {
                                                                let maxLen = c < head.length ? String(head[c] || "").length : 0
                                                                for (let r = 0; r < rows.length; r++) {
                                                                    const cells = root.listOf(rows[r])
                                                                    if (c < cells.length)
                                                                        maxLen = Math.max(maxLen, String(cells[c] || "").length)
                                                                }
                                                                widths.push(Math.max(104, Math.min(260, Math.round(maxLen * charPx * 0.92 + 24))))
                                                            }
                                                            return widths
                                                        }
                                                        function colW(c) {
                                                            return (c >= 0 && c < colWidths.length) ? colWidths[c] : 120
                                                        }

                                                        Column {
                                                            id: tblCol
                                                            spacing: 0

                                                            RowLayout {
                                                                visible: tblFlick.tblHead.length > 0
                                                                spacing: 0
                                                                Repeater {
                                                                    model: tblFlick.tblHead
                                                                    delegate: Rectangle {
                                                                        required property var modelData
                                                                        required property int index
                                                                        Layout.preferredWidth: tblFlick.colW(index)
                                                                        Layout.fillHeight: true
                                                                        implicitHeight: Math.max(32, cellHeadEdit.implicitHeight + 12)
                                                                        color: root.paperCodeBg
                                                                        border.width: 1
                                                                        border.color: root.paperLineCol
                                                                        TextEdit {
                                                                            id: cellHeadEdit
                                                                            anchors.left: parent.left
                                                                            anchors.right: parent.right
                                                                            anchors.verticalCenter: parent.verticalCenter
                                                                            anchors.leftMargin: 10
                                                                            anchors.rightMargin: 10
                                                                            readOnly: true
                                                                            selectByMouse: true
                                                                            wrapMode: TextEdit.Wrap
                                                                            text: String(modelData || "")
                                                                            font.family: backend.readerFontFamily
                                                                            font.pixelSize: Math.max(12, backend.readerFontSize - 2)
                                                                            font.weight: Font.Bold
                                                                            color: root.paperFg
                                                                        }
                                                                    }
                                                                }
                                                            }

                                                            Repeater {
                                                                model: tblFlick.tblRows
                                                                delegate: RowLayout {
                                                                    id: tblRow
                                                                    required property var modelData
                                                                    spacing: 0
                                                                    Repeater {
                                                                        model: root.listOf(tblRow.modelData)
                                                                        delegate: Rectangle {
                                                                            required property var modelData
                                                                            required property int index
                                                                            Layout.preferredWidth: tblFlick.colW(index)
                                                                            Layout.fillHeight: true
                                                                            implicitHeight: Math.max(30, cellEdit.implicitHeight + 12)
                                                                            color: "transparent"
                                                                            border.width: 1
                                                                            border.color: root.paperLineCol
                                                                            TextEdit {
                                                                                id: cellEdit
                                                                                anchors.left: parent.left
                                                                                anchors.right: parent.right
                                                                                anchors.verticalCenter: parent.verticalCenter
                                                                                anchors.leftMargin: 10
                                                                                anchors.rightMargin: 10
                                                                                readOnly: true
                                                                                selectByMouse: true
                                                                                wrapMode: TextEdit.Wrap
                                                                                text: String(modelData || "")
                                                                                font.family: backend.readerFontFamily
                                                                                font.pixelSize: Math.max(12, backend.readerFontSize - 2)
                                                                                color: root.paperFg
                                                                            }
                                                                        }
                                                                    }
                                                                }
                                                            }
                                                        }
                                                    }

                                                    // Footnote definition block
                                                    RowLayout {
                                                        id: fnRow
                                                        visible: blkItem.bk === "footnote" && blkItem.btext.length > 0
                                                        Layout.fillWidth: true
                                                        spacing: 8
                                                        readonly property string fnMarker: String(blkItem.modelData.marker || "")
                                                        readonly property var fnBackRefs: root.listOf(blkItem.modelData.ref_blocks)

                                                        GlassChip {
                                                            visible: fnRow.fnMarker.length > 0
                                                            Layout.alignment: Qt.AlignTop
                                                            Layout.topMargin: 1
                                                            text: "[" + fnRow.fnMarker + "]"
                                                            variant: blkItem.isActiveFnDef ? "accent" : "neutral"
                                                            chipHeight: 19
                                                            fontSize: 9
                                                        }

                                                        TextEdit {
                                                            Layout.fillWidth: true
                                                            text: blkItem.bk === "footnote" ? root.richBlockHtml(blkItem.btext, blkItem.blkId, blkItem.effectiveFnRefs, false, 1.55) : ""
                                                            textFormat: TextEdit.RichText
                                                            readOnly: true
                                                            selectByMouse: true
                                                            selectByKeyboard: true
                                                            persistentSelection: true
                                                            font.family: backend.readerFontFamily
                                                            font.pixelSize: Math.max(12, backend.readerFontSize - 3)
                                                            color: root.paperMuted
                                                            selectionColor: Qt.rgba(root.paperAccent.r, root.paperAccent.g, root.paperAccent.b, root.paperDark ? 0.38 : 0.25)
                                                            selectedTextColor: root.paperFg
                                                            wrapMode: TextEdit.Wrap
                                                            Component.onCompleted: if (visible) readingModel.multiSelector.registerEditor(this, blkItem.blkId, blkItem.index * 100)
                                                            Component.onDestruction: readingModel.multiSelector.unregisterEditor(this)
                                                            onVisibleChanged: {
                                                                if (visible) readingModel.multiSelector.registerEditor(this, blkItem.blkId, blkItem.index * 100)
                                                                else readingModel.multiSelector.unregisterEditor(this)
                                                            }
                                                            onLinkHovered: function(link) { root.setHoveredLink(link, blkItem.blkId, blkItem.effectiveFnRefs) }
                                                            onLinkActivated: function(link) { root.activateRichLink(link, blkItem.blkId, blkItem.effectiveFnRefs) }
                                                            onSelectedTextChanged: {
                                                                if (!readingModel.multiSelector.active && String(selectedText || "").trim().length > 0) {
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

                                                        PillButton {
                                                            visible: fnRow.fnBackRefs.length > 0
                                                            Layout.alignment: Qt.AlignTop
                                                            text: "↩ 返回正文"
                                                            compact: true
                                                            implicitHeight: 22
                                                            horizontalPadding: 8
                                                            fontSize: 9
                                                            variant: "ghost"
                                                            onClicked: {
                                                                root.focusBlock(String(fnRow.fnBackRefs[0]), "")
                                                                root.footnoteReturn = null
                                                                root.activeFootnoteDefBlockId = ""
                                                            }
                                                        }
                                                    }

                                                    // Code block
                                                    Rectangle {
                                                        visible: blkItem.bk === "code" && blkItem.btext.length > 0
                                                        Layout.fillWidth: true
                                                        implicitHeight: codeEdit.implicitHeight + 18
                                                        radius: 10
                                                        color: root.paperCodeBg
                                                        border.width: 1
                                                        border.color: root.paperLineCol
                                                        TextEdit {
                                                            id: codeEdit
                                                            anchors.fill: parent
                                                            anchors.margins: 9
                                                            text: blkItem.btext
                                                            textFormat: TextEdit.PlainText
                                                            readOnly: true
                                                            selectByMouse: true
                                                            selectByKeyboard: true
                                                            persistentSelection: true
                                                            font.family: "monospace"
                                                            font.pixelSize: Math.max(12, backend.readerFontSize - 2)
                                                            color: root.paperFg
                                                            selectionColor: Qt.rgba(root.paperAccent.r, root.paperAccent.g, root.paperAccent.b, root.paperDark ? 0.38 : 0.25)
                                                            selectedTextColor: root.paperFg
                                                            wrapMode: TextEdit.Wrap
                                                            Component.onCompleted: if (visible) readingModel.multiSelector.registerEditor(this, blkItem.blkId, blkItem.index * 100)
                                                            Component.onDestruction: readingModel.multiSelector.unregisterEditor(this)
                                                            onVisibleChanged: {
                                                                if (visible) readingModel.multiSelector.registerEditor(this, blkItem.blkId, blkItem.index * 100)
                                                                else readingModel.multiSelector.unregisterEditor(this)
                                                            }
                                                            onSelectedTextChanged: {
                                                                if (!readingModel.multiSelector.active && String(selectedText || "").trim().length > 0) {
                                                                    root.pendingEditor = this
                                                                    root.pendingBlockId = blkItem.blkId
                                                                    root.pendingBlockIndex = blkItem.index
                                                                    selBarTimer.restart()
                                                                }
                                                            }
                                                        }
                                                    }

                                                    // Image block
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
                                                            color: root.paperPinBg
                                                            border.width: 1
                                                            border.color: root.paperLineCol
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
                                                                color: root.paperMuted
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
                                                            color: root.paperMuted
                                                            wrapMode: Text.Wrap
                                                        }
                                                    }

                                                    // Original-text card (bilingual mode or single-paragraph peek in zh mode).
                                                    // Intentionally NOT registered with readingModel.multiSelector so cross-block
                                                    // selection captures continuous Simplified Chinese prose.
                                                    Rectangle {
                                                        visible: blkItem.showOrigCard
                                                                 && (blkItem.bk === "heading" || blkItem.bk === "paragraph"
                                                                     || blkItem.bk === "quote" || blkItem.bk === "footnote"
                                                                     || blkItem.bk === "list" || blkItem.bk === "table")
                                                        Layout.fillWidth: true
                                                        Layout.topMargin: 3
                                                        Layout.bottomMargin: 2
                                                        implicitHeight: origCardInner.implicitHeight + 16
                                                        radius: 10
                                                        color: root.paperQuoteBg
                                                        border.width: 1
                                                        border.color: root.paperLineCol

                                                        Rectangle {
                                                            anchors.left: parent.left
                                                            anchors.top: parent.top
                                                            anchors.bottom: parent.bottom
                                                            anchors.topMargin: 7
                                                            anchors.bottomMargin: 7
                                                            width: 2
                                                            radius: 1
                                                            color: Qt.rgba(root.paperAccent.r, root.paperAccent.g, root.paperAccent.b, 0.45)
                                                        }

                                                        ColumnLayout {
                                                            id: origCardInner
                                                            anchors.left: parent.left
                                                            anchors.right: parent.right
                                                            anchors.top: parent.top
                                                            anchors.leftMargin: 13
                                                            anchors.rightMargin: 11
                                                            anchors.topMargin: 8
                                                            spacing: 4

                                                            RowLayout {
                                                                Layout.fillWidth: true
                                                                Label {
                                                                    text: "原文"
                                                                    font.pixelSize: 9
                                                                    font.weight: Font.DemiBold
                                                                    color: root.paperMuted
                                                                }
                                                                Item { Layout.fillWidth: true }
                                                                PillButton {
                                                                    visible: root.zhMode === "zh"
                                                                    text: "收起"
                                                                    compact: true
                                                                    implicitHeight: 19
                                                                    horizontalPadding: 7
                                                                    fontSize: 9
                                                                    variant: "ghost"
                                                                    onClicked: root.toggleOrigExpanded(blkItem.blkId)
                                                                }
                                                            }

                                                            TextEdit {
                                                                visible: blkItem.bk === "heading" || blkItem.bk === "paragraph"
                                                                         || blkItem.bk === "quote" || blkItem.bk === "footnote"
                                                                Layout.fillWidth: true
                                                                readOnly: true
                                                                selectByMouse: true
                                                                wrapMode: TextEdit.Wrap
                                                                textFormat: TextEdit.RichText
                                                                text: visible ? root.origCardHtml(blkItem.origText, blkItem.blkId, 1.58) : ""
                                                                font.family: backend.readerFontFamily
                                                                font.pixelSize: Math.max(12, backend.readerFontSize - 2)
                                                                color: root.paperMuted
                                                                selectionColor: Qt.rgba(root.paperAccent.r, root.paperAccent.g, root.paperAccent.b, root.paperDark ? 0.34 : 0.22)
                                                                selectedTextColor: root.paperFg
                                                            }

                                                            ColumnLayout {
                                                                visible: blkItem.bk === "list"
                                                                Layout.fillWidth: true
                                                                spacing: 3
                                                                Repeater {
                                                                    model: (blkItem.showOrigCard && blkItem.bk === "list")
                                                                           ? root.listOf(blkItem.modelData.items) : []
                                                                    delegate: RowLayout {
                                                                        required property var modelData
                                                                        required property int index
                                                                        Layout.fillWidth: true
                                                                        spacing: 6
                                                                        Label {
                                                                            Layout.alignment: Qt.AlignTop
                                                                            text: Boolean(blkItem.modelData.ordered) ? ((index + 1) + ".") : "•"
                                                                            font.pixelSize: Math.max(12, backend.readerFontSize - 2)
                                                                            color: root.paperMuted
                                                                        }
                                                                        TextEdit {
                                                                            Layout.fillWidth: true
                                                                            readOnly: true
                                                                            selectByMouse: true
                                                                            wrapMode: TextEdit.Wrap
                                                                            textFormat: TextEdit.RichText
                                                                            text: root.origCardHtml(String(modelData || ""), blkItem.blkId, 1.52)
                                                                            font.family: backend.readerFontFamily
                                                                            font.pixelSize: Math.max(12, backend.readerFontSize - 2)
                                                                            color: root.paperMuted
                                                                        }
                                                                    }
                                                                }
                                                            }

                                                            ColumnLayout {
                                                                visible: blkItem.bk === "table"
                                                                Layout.fillWidth: true
                                                                spacing: 2
                                                                Repeater {
                                                                    model: {
                                                                        if (!blkItem.showOrigCard || blkItem.bk !== "table") return []
                                                                        const lines = []
                                                                        const h = root.listOf(blkItem.modelData.head)
                                                                        if (h.length) lines.push(h.join(" ｜ "))
                                                                        const rs = root.listOf(blkItem.modelData.rows)
                                                                        for (let r = 0; r < rs.length; r++)
                                                                            lines.push(root.listOf(rs[r]).join(" ｜ "))
                                                                        return lines
                                                                    }
                                                                    delegate: TextEdit {
                                                                        required property var modelData
                                                                        Layout.fillWidth: true
                                                                        readOnly: true
                                                                        selectByMouse: true
                                                                        wrapMode: TextEdit.Wrap
                                                                        text: String(modelData || "")
                                                                        font.family: backend.readerFontFamily
                                                                        font.pixelSize: Math.max(12, backend.readerFontSize - 2)
                                                                        color: root.paperMuted
                                                                    }
                                                                }
                                                            }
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
                                                                color: root.paperPinBg
                                                                border.width: 1
                                                                border.color: Qt.rgba(root.paperAccent.r, root.paperAccent.g, root.paperAccent.b, 0.24)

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
                                                                                color: root.paperFg
                                                                                elide: Text.ElideRight
                                                                            }
                                                                            Label {
                                                                                visible: pinCard.metaTxt.length > 0
                                                                                text: pinCard.metaTxt
                                                                                font.family: "monospace"
                                                                                font.pixelSize: Math.max(9, theme.fontSize - 3)
                                                                                color: root.paperMuted
                                                                            }
                                                                            AppIcon {
                                                                                name: pinCard.expanded ? "chevronDown" : "chevronRight"
                                                                                iconSize: 13
                                                                                iconColor: root.paperMuted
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
                                                                            onFocusBlockRequested: function(bid) { root.focusBlock(bid, "") }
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
                                                                            color: root.paperFg
                                                                            selectionColor: Qt.rgba(root.paperAccent.r, root.paperAccent.g, root.paperAccent.b, root.paperDark ? 0.38 : 0.25)
                                                                            selectedTextColor: root.paperFg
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

                                            // Last-chapter completion prompt
                                            Rectangle {
                                                id: lastChapterCard
                                                visible: readingModel.chapters.length > 0
                                                         && root.chapterIndex() === readingModel.chapters.length - 1
                                                readonly property bool isFin: readingModel.currentBookStatus === "finished"
                                                readonly property string finDate: String((readingModel.currentBookProgress && readingModel.currentBookProgress.finished_at) || "").slice(0, 10)
                                                Layout.fillWidth: true
                                                implicitHeight: finCardRow.implicitHeight + 28
                                                radius: 14
                                                color: isFin
                                                       ? Qt.rgba(theme.success.r, theme.success.g, theme.success.b, root.paperDark ? 0.14 : 0.08)
                                                       : root.paperQuoteBg
                                                border.width: 1
                                                border.color: isFin
                                                              ? Qt.rgba(theme.success.r, theme.success.g, theme.success.b, 0.34)
                                                              : root.paperLineCol

                                                RowLayout {
                                                    id: finCardRow
                                                    anchors.left: parent.left
                                                    anchors.right: parent.right
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    anchors.leftMargin: 18
                                                    anchors.rightMargin: 16
                                                    spacing: 12

                                                    ColumnLayout {
                                                        Layout.fillWidth: true
                                                        spacing: 3
                                                        Label {
                                                            text: lastChapterCard.isFin
                                                                  ? ("✓ 本书已读完" + (lastChapterCard.finDate.length > 0 ? (" · " + lastChapterCard.finDate) : ""))
                                                                  : "已读到全书最后一章"
                                                            font.pixelSize: Math.max(12, theme.fontSize)
                                                            font.weight: Font.Bold
                                                            color: lastChapterCard.isFin
                                                                   ? (root.paperDark ? theme.success : "#2f7d6b")
                                                                   : root.paperFg
                                                        }
                                                        Label {
                                                            visible: !lastChapterCard.isFin
                                                            Layout.fillWidth: true
                                                            text: "可以手动标记本书已读完，方便在书架和阅读历程里回顾。"
                                                            font.pixelSize: Math.max(10, theme.fontSize - 2)
                                                            color: root.paperMuted
                                                            wrapMode: Text.Wrap
                                                        }
                                                    }

                                                    PillButton {
                                                        text: lastChapterCard.isFin ? "改回在读" : "标为已读完"
                                                        variant: lastChapterCard.isFin ? "ghost" : "primary"
                                                        compact: true
                                                        horizontalPadding: 14
                                                        onClicked: readingModel.setBookReadingStatus(
                                                            readingModel.selectedUid,
                                                            lastChapterCard.isFin ? "reading" : "finished",
                                                            readingModel.selectedChapterNum)
                                                    }
                                                }
                                            }

                                            Rectangle {
                                                Layout.fillWidth: true
                                                Layout.preferredHeight: 1
                                                color: root.paperLineCol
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
                                                    color: root.paperLineCol
                                                    Rectangle {
                                                        anchors.left: parent.left
                                                        anchors.top: parent.top
                                                        anchors.bottom: parent.bottom
                                                        width: parent.width * (readingModel.chapters.length > 0
                                                            ? Math.max(0.03, (root.chapterIndex() + 1) / readingModel.chapters.length) : 0)
                                                        radius: 3
                                                        color: root.paperAccent
                                                    }
                                                }

                                                Label {
                                                    text: "第 " + (root.chapterIndex() + 1) + " / " + readingModel.chapters.length + " 章"
                                                    color: root.paperMuted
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

                            // Floating bottom footnote return bar
                            Rectangle {
                                id: fnReturnBar
                                visible: root.footnoteReturn !== null
                                anchors.horizontalCenter: parent.horizontalCenter
                                anchors.bottom: parent.bottom
                                anchors.bottomMargin: 16
                                z: 55
                                implicitWidth: fnRetRow.implicitWidth + 24
                                implicitHeight: 38
                                radius: 19
                                color: root.paperPinBg
                                border.width: 1
                                border.color: Qt.rgba(root.paperAccent.r, root.paperAccent.g, root.paperAccent.b, 0.42)

                                RowLayout {
                                    id: fnRetRow
                                    anchors.centerIn: parent
                                    spacing: 10
                                    Label {
                                        text: "正在查看注 [" + (root.footnoteReturn ? root.footnoteReturn.marker : "") + "]"
                                        font.pixelSize: Math.max(11, theme.fontSize - 1)
                                        font.weight: Font.DemiBold
                                        color: root.paperFg
                                    }
                                    PillButton {
                                        text: "↩ 返回正文"
                                        compact: true
                                        implicitHeight: 24
                                        horizontalPadding: 10
                                        variant: "teal"
                                        onClicked: {
                                            if (root.footnoteReturn && root.footnoteReturn.sourceBlockId)
                                                root.focusBlock(String(root.footnoteReturn.sourceBlockId), "")
                                            root.footnoteReturn = null
                                            root.activeFootnoteDefBlockId = ""
                                        }
                                    }
                                    PillButton {
                                        text: "×"
                                        compact: true
                                        implicitHeight: 24
                                        horizontalPadding: 8
                                        variant: "ghost"
                                        onClicked: {
                                            root.footnoteReturn = null
                                            root.activeFootnoteDefBlockId = ""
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
                                anchors.bottomMargin: root.footnoteReturn !== null ? 64 : 18
                                width: Math.min(parent.width - 48, 460)
                                implicitHeight: tipCol.implicitHeight + 24
                                radius: 16
                                z: 50
                                color: root.paperPinBg
                                border.width: 1
                                border.color: Qt.rgba(root.paperAccent.r, root.paperAccent.g, root.paperAccent.b, 0.34)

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
                                            color: root.paperFg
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
                                        color: root.paperFg
                                        wrapMode: Text.Wrap
                                    }

                                    Label {
                                        Layout.fillWidth: true
                                        text: "点击查看详情 →"
                                        font.pixelSize: Math.max(11, theme.fontSize - 2)
                                        color: root.paperAccent
                                    }
                                }
                            }

                            // Floating footnote hover preview card inside paper stage
                            Rectangle {
                                id: fnHoverCard
                                visible: root.hoveredFnInfo !== null && !root.selBarVisible && !fnTipPopup.opened
                                anchors.horizontalCenter: parent.horizontalCenter
                                anchors.bottom: parent.bottom
                                anchors.bottomMargin: root.footnoteReturn !== null ? 64 : 18
                                width: Math.min(parent.width - 48, 480)
                                implicitHeight: fnHoverCol.implicitHeight + 24
                                radius: 16
                                z: 51
                                color: root.paperPinBg
                                border.width: 1
                                border.color: Qt.rgba(root.paperAccent.r, root.paperAccent.g, root.paperAccent.b, 0.34)

                                ColumnLayout {
                                    id: fnHoverCol
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.top: parent.top
                                    anchors.margins: 12
                                    spacing: 6

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 8
                                        Label {
                                            text: "注 [" + (root.hoveredFnInfo ? root.hoveredFnInfo.marker : "") + "]"
                                            font.family: backend.readerFontFamily
                                            font.pixelSize: Math.max(14, backend.readerFontSize - 1)
                                            font.weight: Font.Bold
                                            color: root.paperFg
                                        }
                                        GlassChip {
                                            text: (root.hoveredFnInfo && root.hoveredFnInfo.chip) ? String(root.hoveredFnInfo.chip) : "跨章注释"
                                            variant: "accent"
                                            chipHeight: 20
                                        }
                                        Item { Layout.fillWidth: true }
                                    }

                                    Label {
                                        Layout.fillWidth: true
                                        text: (root.hoveredFnInfo && root.hoveredFnInfo.preview)
                                              ? String(root.hoveredFnInfo.preview)
                                              : "点击查看注释详情"
                                        font.family: backend.readerFontFamily
                                        font.pixelSize: Math.max(13, backend.readerFontSize - 2)
                                        lineHeight: 1.55
                                        color: root.paperFg
                                        wrapMode: Text.Wrap
                                        maximumLineCount: 4
                                        elide: Text.ElideRight
                                    }

                                    Label {
                                        Layout.fillWidth: true
                                        text: "点击跳转到注释 / 查看完整内容 →"
                                        font.pixelSize: Math.max(11, theme.fontSize - 2)
                                        color: root.paperAccent
                                    }
                                }
                            }

                            // External / unresolved footnote popover
                            Popup {
                                id: fnTipPopup
                                parent: paperStage
                                anchors.centerIn: parent
                                width: Math.min(paperStage.width - 40, 460)
                                padding: 14
                                closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside

                                background: Rectangle {
                                    radius: 14
                                    color: root.paperBg
                                    border.width: 1
                                    border.color: Qt.rgba(root.paperAccent.r, root.paperAccent.g, root.paperAccent.b, 0.36)
                                }

                                contentItem: ColumnLayout {
                                    id: fnTipCol
                                    spacing: 10
                                    readonly property var d: root.fnTipData || ({})
                                    readonly property var targetCh: d.targetChapter || null
                                    readonly property string previewText: String(d.preview || (targetCh && targetCh.preview) || "").trim()
                                    readonly property var noteChs: root.listOf((readingModel.chapterFootnotes && readingModel.chapterFootnotes.note_chapters) || [])

                                    RowLayout {
                                        Layout.fillWidth: true
                                        Label {
                                            text: "注 [" + (fnTipCol.d.marker || "") + "] " + (fnTipCol.previewText.length > 0 ? "（跨章注释）" : "不在本章中")
                                            font.pixelSize: Math.max(12, theme.fontSize)
                                            font.weight: Font.Bold
                                            color: root.paperFg
                                            Layout.fillWidth: true
                                        }
                                        PillButton {
                                            text: "×"
                                            compact: true
                                            implicitHeight: 22
                                            horizontalPadding: 8
                                            variant: "ghost"
                                            onClicked: fnTipPopup.close()
                                        }
                                    }

                                    Rectangle {
                                        visible: fnTipCol.previewText.length > 0
                                        Layout.fillWidth: true
                                        implicitHeight: Math.min(200, fnTipPreviewEdit.implicitHeight + 16)
                                        radius: 10
                                        color: root.paperPinBg
                                        border.width: 1
                                        border.color: root.paperLineCol

                                        Flickable {
                                            anchors.fill: parent
                                            anchors.margins: 8
                                            contentWidth: width
                                            contentHeight: fnTipPreviewEdit.implicitHeight
                                            clip: true
                                            boundsBehavior: Flickable.StopAtBounds

                                            TextEdit {
                                                id: fnTipPreviewEdit
                                                width: parent.width
                                                text: fnTipCol.previewText
                                                textFormat: TextEdit.PlainText
                                                readOnly: true
                                                selectByMouse: true
                                                selectByKeyboard: true
                                                wrapMode: TextEdit.Wrap
                                                font.family: backend.readerFontFamily
                                                font.pixelSize: Math.max(13, backend.readerFontSize - 2)
                                                color: root.paperFg
                                                selectionColor: Qt.rgba(root.paperAccent.r, root.paperAccent.g, root.paperAccent.b, root.paperDark ? 0.38 : 0.25)
                                                selectedTextColor: root.paperFg
                                            }
                                        }
                                    }

                                    Label {
                                        Layout.fillWidth: true
                                        wrapMode: Text.Wrap
                                        font.pixelSize: Math.max(11, theme.fontSize - 1)
                                        lineHeight: 1.55
                                        color: root.paperMuted
                                        text: {
                                            const st = String(fnTipCol.d.status || "unresolved")
                                            const ch = fnTipCol.targetCh
                                            if (st === "external_chapter" && ch && ch.n)
                                                return "该条注释位于本书另一章节「第 " + ch.n + " 章 · " + (ch.title || "注释") + "」。"
                                            if (st === "external_candidate" && ch && ch.n && ch.block_id)
                                                return "正文与注释分属不同文件，已在「第 " + ch.n + " 章 · " + (ch.title || "注释") + "」中定位到对应注文："
                                            if (st === "external_candidate" && fnTipCol.noteChs.length > 0)
                                                return "当前章节未包含该条注文，可在以下注释章节中查看："
                                            return "当前章节末尾未找到对应注释，可能汇总在其他章节或原书转档时未保留。"
                                                   + (fnTipCol.d.targetFile ? ("\n原链接指向：" + fnTipCol.d.targetFile) : "")
                                        }
                                    }

                                    Flow {
                                        Layout.fillWidth: true
                                        spacing: 7

                                        PillButton {
                                            visible: Boolean(fnTipCol.targetCh && fnTipCol.targetCh.n)
                                            text: (fnTipCol.targetCh && fnTipCol.targetCh.block_id)
                                                  ? ("打开第 " + fnTipCol.targetCh.n + " 章 · " + (fnTipCol.targetCh.title || "注释") + " ↗")
                                                  : ("打开第 " + ((fnTipCol.targetCh && fnTipCol.targetCh.n) || "") + " 章 ↗")
                                            compact: true
                                            variant: "primary"
                                            onClicked: {
                                                const ch = fnTipCol.targetCh
                                                const m = String(fnTipCol.d.marker || "")
                                                fnTipPopup.close()
                                                readingModel.openChapterLink(readingModel.selectedUid, Number(ch.n), {
                                                    from: "footnote",
                                                    fn: m,
                                                    src_n: readingModel.selectedChapterNum,
                                                    blockIds: ch.block_id ? [String(ch.block_id)] : []
                                                })
                                            }
                                        }

                                        Repeater {
                                            model: (!fnTipCol.targetCh && String(fnTipCol.d.status || "") === "external_candidate")
                                                   ? fnTipCol.noteChs.slice(0, 3) : []
                                            delegate: PillButton {
                                                required property var modelData
                                                text: "第 " + modelData.n + " 章 · " + (modelData.title || "注释") + " ↗"
                                                compact: true
                                                variant: "teal"
                                                onClicked: {
                                                    fnTipPopup.close()
                                                    readingModel.openChapterLink(readingModel.selectedUid, Number(modelData.n), {
                                                        from: "footnote",
                                                        fn: String(fnTipCol.d.marker || ""),
                                                        src_n: readingModel.selectedChapterNum
                                                    })
                                                }
                                            }
                                        }

                                        PillButton {
                                            visible: !fnTipCol.targetCh && (String(fnTipCol.d.status || "") !== "external_candidate" || fnTipCol.noteChs.length === 0)
                                            text: "查看全书目录"
                                            compact: true
                                            variant: "soft"
                                            onClicked: {
                                                fnTipPopup.close()
                                                readingModel.chapterPanelOpen = true
                                                readingModel.spineTab = "toc"
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // 伴读坞
                    ReadingCompanionDock {
                        id: companionDock
                        visible: readingModel.companionPanelOpen && readingModel.selectedUid.length > 0
                        Layout.preferredWidth: 360
                        Layout.fillHeight: true
                        onFocusBlockRequested: function(bid, qt) { root.focusBlock(bid, qt) }
                    }
                }
            }

            // 3: 操作日志 (records)
            ReadingRecordsView {}
        }
    }

    // Estimate confirmation dialog for whole-book LLM translation
    GlassDialog {
        id: bookZhHansEstimateDialog
        objectName: "bookZhHansEstimateDialog"
        dialogTitle: "全书译为简体"
        badgeText: String(root.estimateDialogData.recommended_mode || "") === "opencc" ? "OpenCC" : "AI 翻译"
        width: 400

        bodyContent: ColumnLayout {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.leftMargin: 22
            anchors.rightMargin: 22
            spacing: 10

            Label {
                Layout.fillWidth: true
                text: "将对本书尚未翻译的章节启动后台队列翻译，可随时取消。"
                font.pixelSize: Math.max(12, theme.fontSize)
                color: theme.foreground
                wrapMode: Text.Wrap
            }

            Rectangle {
                Layout.fillWidth: true
                implicitHeight: estGrid.implicitHeight + 18
                radius: 12
                color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.04 : 0.09)
                border.width: 1
                border.color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.08 : 0.14)

                GridLayout {
                    id: estGrid
                    anchors.fill: parent
                    anchors.margins: 12
                    columns: 2
                    rowSpacing: 6
                    columnSpacing: 16

                    Label { text: "待译章数"; font.pixelSize: Math.max(11, theme.fontSize - 1); color: theme.muted }
                    Label {
                        text: Number(root.estimateDialogData.pending_chapters || 0)
                              + " / " + Number(root.estimateDialogData.total_chapters || 0) + " 章"
                        font.pixelSize: Math.max(11, theme.fontSize - 1)
                        font.weight: Font.DemiBold
                        color: theme.foreground
                    }

                    Label { text: "待译字数"; font.pixelSize: Math.max(11, theme.fontSize - 1); color: theme.muted }
                    Label {
                        text: root.formatChars(root.estimateDialogData.pending_chars || 0)
                        font.pixelSize: Math.max(11, theme.fontSize - 1)
                        font.weight: Font.DemiBold
                        color: theme.foreground
                    }

                    Label { text: "预估批次数"; font.pixelSize: Math.max(11, theme.fontSize - 1); color: theme.muted }
                    Label {
                        text: Number(root.estimateDialogData.estimated_chunks || 0) + " 批"
                        font.pixelSize: Math.max(11, theme.fontSize - 1)
                        font.weight: Font.DemiBold
                        color: theme.foreground
                    }
                }
            }
        }

        footerContent: [
            Item { Layout.fillWidth: true },
            PillButton {
                text: "取消"
                variant: "soft"
                onClicked: bookZhHansEstimateDialog.close()
            },
            PillButton {
                text: "开始全书翻译"
                variant: "primary"
                onClicked: {
                    const mode = String(root.estimateDialogData.recommended_mode || "llm")
                    bookZhHansEstimateDialog.close()
                    readingModel.startBookZhHans(mode, false)
                }
            }
        ]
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
