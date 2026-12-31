import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Item {
    id: root
    readonly property string serif: "Noto Serif CJK SC"
    readonly property var planItems: (opsModel.importPlan.plan && opsModel.importPlan.plan.length !== undefined) ? opsModel.importPlan.plan : []
    readonly property string planJobId: String(opsModel.importPlan.job_id || "")
    readonly property bool isLegacyPlan: Boolean(opsModel.importPlan.legacy)

    property var draftItems: []

    // Replace-book picker dialog state
    property int replaceRowIndex: -1
    property var replaceResults: []

    // PDF decision dialog state
    property string decisionUid: ""
    property string decisionTitle: ""
    property int decisionPages: 0
    property var decisionTextLayer: null
    property var decisionSuggestion: null

    // Stock PDF settle & batch selection state
    property string settleUid: ""
    property string settleTitle: ""
    property string settleRoute: "OCR"
    property var pdfPicks: ({})
    property int pdfPickCount: 0
    property var archivedRunUids: []
    property int archivedRunCount: 0

    // Staged accept dialog state
    property string acceptUid: ""
    property string acceptTitle: ""
    property string acceptBatch: ""
    property bool acceptIsPdf: false

    readonly property var untriagedPdfList: {
        const out = []
        const list = opsModel.pdfBooks || []
        for (let i = 0; i < list.length; i++) {
            if (list[i].disposition === "untriaged")
                out.push(list[i])
        }
        return out
    }

    readonly property var stagedItems: {
        const out = []
        const sp = opsModel.stagedSplit || []
        for (let i = 0; i < sp.length; i++)
            out.push(Object.assign({}, sp[i], { _kind: "split" }))
        const pd = opsModel.stagedPdf || []
        for (let i = 0; i < pd.length; i++)
            out.push(Object.assign({}, pd[i], { _kind: "pdf" }))
        return out
    }

    readonly property bool hasActionNeeded: opsModel.actionNeededCount > 0
                                            || untriagedPdfList.length > 0
                                            || stagedItems.length > 0
                                            || opsModel.pendingEbooks.length > 0
                                            || opsModel.pendingDocs.length > 0
                                            || opsModel.pendingManual.length > 0

    readonly property bool hasLowerContent: opsModel.pipelineRecent.length > 0 || hasActionNeeded

    onPlanItemsChanged: {
        draftItems = JSON.parse(JSON.stringify(planItems || []))
    }

    Connections {
        target: opsModel
        function onLedgerChanged() {
            if (replacePickerDialog.opened)
                root.refreshReplaceResults()
        }
    }

    function fmtBytes(n) {
        const v = Number(n || 0)
        if (v >= 1048576) return (v / 1048576).toFixed(1) + " MB"
        if (v >= 1024) return (v / 1024).toFixed(0) + " KB"
        return v > 0 ? (v + " B") : "—"
    }

    function formatSubjects(sub) {
        if (!sub) return ""
        const raw = Array.isArray(sub) ? sub.join("/") : String(sub)
        const parts = raw.split(/[\/，,]/g)
        const out = []
        for (let i = 0; i < parts.length; i++) {
            const s = parts[i].trim()
            if (s.length > 0) out.push(s)
        }
        return out.join(" / ")
    }

    function parseSubjects(raw) {
        const parts = String(raw || "").split(/[\/，,]/g)
        const out = []
        for (let i = 0; i < parts.length; i++) {
            const s = parts[i].trim()
            if (s.length > 0) out.push(s)
        }
        return out.length > 0 ? out : ["其他"]
    }

    function statusLabel(st) {
        const m = {
            new: "新书",
            replace: "换源",
            in_library: "已在库",
            batch_dup: "批次重复",
            same_format: "同格式已在库",
            weaker: "格式更低",
            fuzzy: "书名待核",
            candidates: "多本同名"
        }
        return m[st] || st || "待核"
    }

    function statusVariant(st) {
        if (st === "new") return "ok"
        if (st === "in_library" || st === "batch_dup") return "danger"
        return "warn"
    }

    function actionLabel(act) {
        const m = { add: "新增", replace: "换源", delete: "删除", review: "待核" }
        return m[act] || act || "待核"
    }

    function updateDraft(idx, field, value) {
        const copy = JSON.parse(JSON.stringify(draftItems || []))
        if (idx < 0 || idx >= copy.length) return
        copy[idx][field] = value
        draftItems = copy
    }

    function reviewCount() {
        let n = 0
        for (let i = 0; i < draftItems.length; i++)
            if (draftItems[i].action === "review") n++
        return n
    }

    function openReplacePicker(idx) {
        replaceRowIndex = idx
        replaceSearchField.text = (draftItems[idx] && draftItems[idx].title) ? String(draftItems[idx].title) : ""
        opsModel.ensureLedgerLoaded()
        refreshReplaceResults()
        replacePickerDialog.open()
    }

    function refreshReplaceResults() {
        replaceResults = opsModel.searchBooksForReplace(replaceSearchField.text.trim())
    }

    function togglePdfPick(uid) {
        const next = Object.assign({}, pdfPicks)
        if (next[uid]) delete next[uid]
        else next[uid] = true
        pdfPicks = next
        pdfPickCount = Object.keys(next).length
    }

    function dispLabel(d) {
        if (d === "convert") return "可转"
        if (d === "gallery") return "存档·图册"
        if (d === "ja") return "存档·非中英文"
        return "待检测"
    }

    function dispVariant(d) {
        if (d === "convert") return "ok"
        if (d === "gallery" || d === "ja") return "neutral"
        return "warn"
    }

    function progLabel(p) {
        const m = {
            todo: "未开始", running: "在跑", landed: "已落地",
            failed: "失败", deferred: "暂缓", staged: "待确认"
        }
        return m[p] || p || "未开始"
    }

    function progVariant(p) {
        if (p === "landed") return "ok"
        if (p === "failed") return "danger"
        if (p === "running" || p === "staged" || p === "deferred") return "warn"
        return "neutral"
    }

    function routeLabel(r) {
        const m = {
            "OCR": "扫描识别",
            "本地抽文本": "直接抽取",
            "不转-记图册": "存档·图册",
            "日文暂缓": "存档·非中英文",
            "人工确认": "待人工判断"
        }
        return m[r] || r || "未定"
    }

    function stagedStatusLabel(st) {
        const m = {
            landed: "已入库", replaced: "已替换", accepted: "已通过",
            "skipped-has-md": "已有正文", "staged-green": "已过检未入库",
            staged: "待确认", "staged-review": "待复核", "no-stage": "暂存区空",
            "split-failed": "拆章失败", "convert-failed": "转格式失败",
            "pdf-failed": "转写失败", "api-fatal": "识别中断", error: "异常",
            pending_review: "待复核"
        }
        return m[st] || st || "待复核"
    }

    function pdfCount(tag) {
        return Number((opsModel.pdfCounts && opsModel.pdfCounts[tag]) || 0)
    }

    function findPdfBook(uid) {
        const list = opsModel.pdfBooks || []
        for (let i = 0; i < list.length; i++) {
            if (list[i].uid === uid) return list[i]
        }
        return null
    }

    function openPdfDecision(uid) {
        const book = findPdfBook(uid)
        decisionUid = String(uid || "")
        decisionTitle = book ? String(book.title || uid) : String(uid || "")
        decisionPages = book ? Number(book.pages || 0) : 0
        decisionTextLayer = book ? book.text_layer : null
        decisionSuggestion = book ? book.suggestion : null
        opsModel.fetchPdfTriageInfo(decisionUid)
        pdfDecisionDialog.open()
    }

    function textLayerLabel(tl) {
        if (tl === true) return "有清晰文本层"
        if (tl === false) return "扫描版或图片"
        return "检测中"
    }

    function textLayerVariant(tl) {
        if (tl === true) return "ok"
        if (tl === false) return "warn"
        return "neutral"
    }

    function stageBadgeLabel(st) {
        const m = {
            importing: "入库中",
            converting: "处理中",
            syncing: "更新索引",
            ready: "可阅读",
            needs_decision: "待决定",
            failed: "出错",
            archived: "已存档"
        }
        return m[st] || st || "—"
    }

    function stageBadgeVariant(st) {
        if (st === "ready") return "ok"
        if (st === "failed") return "danger"
        if (st === "needs_decision" || st === "importing" || st === "converting" || st === "syncing") return "warn"
        return "neutral"
    }

    function stepState(stage, stepIdx) {
        // Steps: 0=入库, 1=转正文, 2=建索引, 3=可阅读
        if (stage === "ready") return "done"
        if (stage === "archived") return stepIdx === 0 ? "done" : "muted"
        if (stage === "importing") return stepIdx === 0 ? "active" : "todo"
        if (stage === "converting") return stepIdx === 0 ? "done" : (stepIdx === 1 ? "active" : "todo")
        if (stage === "needs_decision") return stepIdx === 0 ? "done" : (stepIdx === 1 ? "warn" : "todo")
        if (stage === "failed") return stepIdx === 0 ? "done" : (stepIdx === 1 ? "fail" : "todo")
        if (stage === "syncing") return stepIdx <= 1 ? "done" : (stepIdx === 2 ? "active" : "todo")
        return "todo"
    }

    function stepColor(state) {
        if (state === "done") return theme.light ? "#2f7d6b" : theme.success
        if (state === "active") return theme.accent
        if (state === "warn") return theme.warning
        if (state === "fail") return theme.danger
        return Qt.rgba(theme.muted.r, theme.muted.g, theme.muted.b, 0.45)
    }

    function triggerBatchRunPdf() {
        const uids = Object.keys(pdfPicks)
        if (uids.length === 0) return
        let archivedCount = 0
        for (let i = 0; i < uids.length; i++) {
            const b = findPdfBook(uids[i])
            if (b && (b.disposition === "gallery" || b.disposition === "ja"))
                archivedCount++
        }
        if (archivedCount > 0) {
            archivedRunUids = uids
            archivedRunCount = archivedCount
            archivedRunConfirmDialog.open()
        } else {
            opsModel.runPdf(uids, false)
            pdfPicks = ({})
            pdfPickCount = 0
        }
    }

    function scrollToCard(item) {
        if (!item) return
        const mapped = item.mapToItem(pipeCol, 0, 0)
        const targetY = Math.max(0, Math.min(pipeFlick.contentHeight - pipeFlick.height, mapped.y - 12))
        pipeFlick.contentY = targetY
    }

    Flickable {
        id: pipeFlick
        anchors.fill: parent
        contentWidth: width
        contentHeight: pipeCol.implicitHeight + 36
        clip: true
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        ColumnLayout {
            id: pipeCol
            width: Math.min(parent.width, 1140)
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: parent.top
            spacing: 14

            // ──────────────────────────────────────────────────────────────
            // Section A · 书库可读率概览条 (Compact Hero Card with SoftGlow)
            // ──────────────────────────────────────────────────────────────
            GlassCard {
                Layout.fillWidth: true
                implicitHeight: heroCol.implicitHeight + 28
                cardRadius: 20

                SoftGlow {
                    anchors.fill: parent
                    glowColor: theme.accent
                    glowAlpha: theme.light ? 0.14 : 0.18
                    centerX: 0.90
                    centerY: -0.15
                    radiusPx: 260
                }

                ColumnLayout {
                    id: heroCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.leftMargin: 22
                    anchors.rightMargin: 20
                    spacing: 11

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 16

                        RowLayout {
                            spacing: 6
                            Label {
                                text: "书库可读率"
                                font.pixelSize: Math.max(10, theme.fontSize - 2)
                                font.weight: Font.DemiBold
                                color: theme.light ? Qt.darker(theme.accent, 1.30) : theme.accent
                                Layout.alignment: Qt.AlignVCenter
                                Layout.rightMargin: 4
                            }
                            Label {
                                text: (opsModel.statusLoading && !opsModel.summaryMetrics.libKnown) ? "…"
                                      : (opsModel.summaryMetrics.libKnown
                                         ? Number(opsModel.summaryMetrics.readyPct || 0).toFixed(1)
                                         : "—")
                                font.pixelSize: theme.fontSize + 15
                                font.weight: Font.Bold
                                color: theme.light ? Qt.darker(theme.accent, 1.35) : theme.foreground
                            }
                            Label {
                                visible: Boolean(opsModel.summaryMetrics.libKnown)
                                text: "%"
                                font.pixelSize: Math.max(10, theme.fontSize - 2)
                                color: theme.muted
                                Layout.alignment: Qt.AlignBottom
                                Layout.bottomMargin: 4
                            }
                        }

                        RowLayout {
                            visible: Boolean(opsModel.summaryMetrics.libKnown)
                            spacing: 8
                            Label {
                                text: "共 <b style='color:" + theme.foreground + "'>" + (opsModel.summaryMetrics.books || 0) + "</b> 本"
                                textFormat: Text.RichText
                                font.pixelSize: Math.max(10, theme.fontSize - 2)
                                color: theme.muted
                            }
                            Label {
                                text: "· 已可读 <b style='color:" + theme.foreground + "'>" + (opsModel.summaryMetrics.readable || 0) + "</b>"
                                textFormat: Text.RichText
                                font.pixelSize: Math.max(10, theme.fontSize - 2)
                                color: theme.muted
                            }
                            PillButton {
                                compact: true
                                implicitHeight: 24
                                horizontalPadding: 10
                                fontSize: 10
                                variant: "soft"
                                text: "待转 " + (opsModel.summaryMetrics.toConvert || 0)
                                onClicked: {
                                    opsModel.pdfFilterTag = "all"
                                    opsModel.pdfSectionExpanded = true
                                    root.scrollToCard(stockPdfCard)
                                }
                            }
                            PillButton {
                                compact: true
                                implicitHeight: 24
                                horizontalPadding: 10
                                fontSize: 10
                                variant: "soft"
                                text: "PDF 存档 " + (opsModel.summaryMetrics.archiveBooks || 0)
                                onClicked: {
                                    opsModel.pdfFilterTag = "gallery"
                                    opsModel.pdfSectionExpanded = true
                                    root.scrollToCard(stockPdfCard)
                                }
                            }
                            PillButton {
                                visible: Number(opsModel.summaryMetrics.coldCount || 0) > 0
                                compact: true
                                implicitHeight: 24
                                horizontalPadding: 10
                                fontSize: 10
                                variant: "soft"
                                text: "已移出 " + (opsModel.summaryMetrics.coldCount || 0)
                                onClicked: opsModel.openSection("ledger", "cold")
                            }
                        }

                        Item { Layout.fillWidth: true }

                        PillButton {
                            text: "选择文件投递…"
                            iconName: "upload"
                            variant: "primary"
                            onClicked: backend.pickAndImportBooks()
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 9
                        radius: 5
                        color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.09)
                        Rectangle {
                            anchors.left: parent.left
                            anchors.top: parent.top
                            anchors.bottom: parent.bottom
                            width: parent.width * Math.min(1, Math.max(0, (opsModel.summaryMetrics.readyPct || 0) / 100.0))
                            radius: 5
                            gradient: Gradient {
                                orientation: Gradient.Horizontal
                                GradientStop { position: 0.0; color: "#8ecabf" }
                                GradientStop { position: 1.0; color: "#4f9e8a" }
                            }
                        }
                    }
                }
            }

            // ──────────────────────────────────────────────────────────────
            // Section B · 投递与同屏核对区 (Drop & In-Page Review)
            // ──────────────────────────────────────────────────────────────

            // Legacy plan banner
            GlassCard {
                visible: root.isLegacyPlan
                Layout.fillWidth: true
                implicitHeight: 46
                cardRadius: 14
                borderOverride: Qt.rgba(theme.warning.r, theme.warning.g, theme.warning.b, 0.45)

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 16
                    anchors.rightMargin: 16
                    spacing: 10
                    Label {
                        text: "检测到旧版清单，请重新扫描收件箱以生成新核对清单。"
                        color: theme.foreground
                        font.weight: Font.Medium
                        Layout.fillWidth: true
                    }
                    PillButton {
                        text: "重新扫描"
                        compact: true
                        variant: "soft"
                        onClicked: opsModel.scanInbox()
                    }
                }
            }

            // State 1 — Scanning
            GlassCard {
                visible: opsModel.scanningInbox
                Layout.fillWidth: true
                implicitHeight: 82
                cardRadius: 18
                tintColor: theme.accent

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 22
                    anchors.rightMargin: 22
                    spacing: 14

                    Rectangle {
                        Layout.preferredWidth: 36; Layout.preferredHeight: 36; radius: 18
                        color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.16)
                        AppIcon {
                            anchors.centerIn: parent
                            name: "sparkles"
                            iconSize: 18
                            iconColor: theme.light ? Qt.darker(theme.accent, 1.30) : theme.accent
                        }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2
                        Label {
                            text: "正在自动识别新书书名与分类…"
                            font.family: root.serif
                            font.pixelSize: theme.fontSize + 2
                            font.weight: Font.Bold
                            color: theme.foreground
                        }
                        Label {
                            text: "识别完成后会在这里弹出核对清单，供你确认后入库。"
                            font.pixelSize: Math.max(10, theme.fontSize - 2)
                            color: theme.muted
                        }
                    }
                }
            }

            // State 2 — Review Checklist
            GlassCard {
                visible: root.draftItems.length > 0 && !opsModel.scanningInbox
                Layout.fillWidth: true
                implicitHeight: reviewCol.implicitHeight
                cardRadius: 18

                ColumnLayout {
                    id: reviewCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    spacing: 0

                    RowLayout {
                        Layout.fillWidth: true
                        Layout.leftMargin: 18
                        Layout.rightMargin: 14
                        Layout.topMargin: 13
                        Layout.bottomMargin: 13
                        spacing: 9

                        Label {
                            text: "入库核对清单（" + root.draftItems.length + "）"
                            font.family: root.serif
                            font.pixelSize: theme.fontSize + 2
                            font.weight: Font.Bold
                            color: theme.foreground
                        }
                        GlassChip {
                            visible: root.reviewCount() > 0
                            text: "待核 " + root.reviewCount() + " 行"
                            variant: "warn"
                            showDot: true
                            chipHeight: 22
                        }
                        Item { Layout.fillWidth: true }
                        PillButton {
                            text: "重新扫描"
                            compact: true
                            variant: "ghost"
                            enabled: !opsModel.busy && !opsModel.importingBooks
                            onClicked: opsModel.scanInbox()
                        }
                        PillButton {
                            text: opsModel.importingBooks ? "正在入库…" : "确认并入库"
                            compact: true
                            variant: "primary"
                            enabled: root.reviewCount() === 0 && !opsModel.busy && !opsModel.importingBooks && root.planJobId.length > 0
                            onClicked: opsModel.applyImportDraft(root.planJobId, root.draftItems)
                        }
                    }

                    // Header row
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 34
                        color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.045 : 0.08)
                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 18
                            anchors.rightMargin: 16
                            spacing: 12
                            Label { text: "文件 / 状态"; Layout.preferredWidth: 230; Layout.fillWidth: false; font.pixelSize: Math.max(10, theme.fontSize - 3); color: theme.muted }
                            Label { text: "书名"; Layout.preferredWidth: 0; Layout.fillWidth: true; font.pixelSize: Math.max(10, theme.fontSize - 3); color: theme.muted }
                            Label { text: "分类"; Layout.preferredWidth: 210; Layout.fillWidth: false; font.pixelSize: Math.max(10, theme.fontSize - 3); color: theme.muted }
                            Label { text: "处理方式"; Layout.preferredWidth: 210; Layout.fillWidth: false; font.pixelSize: Math.max(10, theme.fontSize - 3); color: theme.muted }
                        }
                    }

                    Repeater {
                        model: root.draftItems
                        delegate: Rectangle {
                            required property int index
                            required property var modelData
                            readonly property bool hasNote: Boolean(modelData.note && String(modelData.note).trim().length > 0)
                            readonly property bool isReplace: modelData.action === "replace"
                            Layout.fillWidth: true
                            implicitHeight: rowInner.implicitHeight + 18
                            color: "transparent"

                            Rectangle {
                                anchors.top: parent.top
                                anchors.left: parent.left
                                anchors.right: parent.right
                                height: 1
                                color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.065 : 0.10)
                            }

                            ColumnLayout {
                                id: rowInner
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.leftMargin: 18
                                anchors.rightMargin: 16
                                spacing: 5

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 12

                                    // 文件 / 状态
                                    ColumnLayout {
                                        Layout.preferredWidth: 230
                                        Layout.fillWidth: false
                                        spacing: 4
                                        Label {
                                            text: modelData.file || ""
                                            Layout.fillWidth: true
                                            elide: Text.ElideMiddle
                                            font.pixelSize: Math.max(11, theme.fontSize - 1)
                                            font.weight: Font.Medium
                                            color: theme.foreground
                                        }
                                        RowLayout {
                                            spacing: 5
                                            GlassChip {
                                                text: root.statusLabel(modelData.status)
                                                variant: root.statusVariant(modelData.status)
                                                chipHeight: 19
                                                fontSize: Math.max(9, theme.fontSize - 4)
                                            }
                                            GlassChip {
                                                visible: Boolean(modelData.classify)
                                                text: "AI 预填"
                                                variant: "accent"
                                                chipHeight: 19
                                                fontSize: Math.max(9, theme.fontSize - 4)
                                            }
                                        }
                                    }

                                    // 书名
                                    GlassInput {
                                        Layout.preferredWidth: 0
                                        Layout.fillWidth: true
                                        fieldHeight: 32
                                        text: modelData.title || ""
                                        placeholderText: "请输入书名"
                                        onTextEdited: function(v) {
                                            if (index >= 0 && index < root.draftItems.length)
                                                root.draftItems[index].title = v.trim()
                                        }
                                        onEditingFinished: {
                                            const v = text.trim()
                                            if (v !== (modelData.title || ""))
                                                root.updateDraft(index, "title", v)
                                        }
                                    }

                                    // 分类 (一级 / 二级)
                                    GlassInput {
                                        Layout.preferredWidth: 210
                                        Layout.fillWidth: false
                                        fieldHeight: 32
                                        text: root.formatSubjects(modelData.subjects)
                                        placeholderText: "一级 / 二级"
                                        onTextEdited: function(v) {
                                            if (index >= 0 && index < root.draftItems.length)
                                                root.draftItems[index].subjects = root.parseSubjects(v)
                                        }
                                        onEditingFinished: {
                                            const nextArr = root.parseSubjects(text)
                                            if (nextArr.join(" / ") !== root.formatSubjects(modelData.subjects))
                                                root.updateDraft(index, "subjects", nextArr)
                                        }
                                    }

                                    // 处理方式 + replace book picker
                                    RowLayout {
                                        Layout.preferredWidth: 210
                                        Layout.fillWidth: false
                                        spacing: 6
                                        GlassComboBox {
                                            Layout.preferredWidth: isReplace ? 88 : 112
                                            pill: true
                                            model: ["add", "replace", "delete", "review"]
                                            labelFunc: function(v) { return root.actionLabel(v) }
                                            displayText: root.actionLabel(currentText)
                                            currentIndex: Math.max(0, model.indexOf(modelData.action || "review"))
                                            onActivated: root.updateDraft(index, "action", currentText)
                                        }
                                        PillButton {
                                            visible: isReplace
                                            Layout.fillWidth: true
                                            compact: true
                                            implicitHeight: 30
                                            horizontalPadding: 9
                                            fontSize: Math.max(10, theme.fontSize - 3)
                                            variant: modelData.uid ? "teal" : "soft"
                                            text: modelData.uid ? ("替换 " + modelData.uid) : "选已有书…"
                                            onClicked: root.openReplacePicker(index)
                                        }
                                    }
                                }

                                Label {
                                    visible: hasNote
                                    text: String(modelData.note || "")
                                    font.pixelSize: Math.max(10, theme.fontSize - 3)
                                    color: modelData.status === "new"
                                           ? theme.muted
                                           : (theme.light ? "#96620e" : theme.warning)
                                    wrapMode: Text.Wrap
                                    Layout.fillWidth: true
                                }
                            }
                        }
                    }

                    Item { Layout.preferredHeight: 6 }
                }
            }

            // State 3 — Inbox files waiting without plan
            GlassCard {
                visible: opsModel.inboxItems.length > 0 && root.draftItems.length === 0 && !opsModel.scanningInbox
                Layout.fillWidth: true
                implicitHeight: waitingCol.implicitHeight
                cardRadius: 18

                ColumnLayout {
                    id: waitingCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    spacing: 0

                    RowLayout {
                        Layout.fillWidth: true
                        Layout.leftMargin: 18
                        Layout.rightMargin: 14
                        Layout.topMargin: 12
                        Layout.bottomMargin: 12
                        spacing: 10
                        Label {
                            text: "收件箱待识别（" + opsModel.inboxItems.length + "）"
                            font.family: root.serif
                            font.pixelSize: theme.fontSize + 2
                            font.weight: Font.Bold
                            color: theme.foreground
                        }
                        Item { Layout.fillWidth: true }
                        PillButton {
                            text: "开始识别"
                            iconName: "sparkles"
                            compact: true
                            variant: "primary"
                            onClicked: opsModel.scanInbox()
                        }
                    }

                    Repeater {
                        model: opsModel.inboxItems
                        delegate: Rectangle {
                            required property var modelData
                            Layout.fillWidth: true
                            height: 44
                            color: "transparent"
                            Rectangle {
                                anchors.top: parent.top; anchors.left: parent.left; anchors.right: parent.right; height: 1
                                color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.065 : 0.10)
                            }
                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 18
                                anchors.rightMargin: 18
                                spacing: 12
                                Label {
                                    text: modelData.name || modelData.file || ""
                                    Layout.fillWidth: true
                                    font.weight: Font.Medium
                                    color: theme.foreground
                                    elide: Text.ElideMiddle
                                }
                                GlassChip {
                                    text: String(modelData.format || modelData.ext || "").toUpperCase()
                                    variant: "accent"
                                    chipHeight: 20
                                }
                                Label {
                                    text: root.fmtBytes(modelData.bytes || modelData.size)
                                    font.pixelSize: Math.max(10, theme.fontSize - 2)
                                    color: theme.muted
                                }
                            }
                        }
                    }
                    Item { Layout.preferredHeight: 4 }
                }
            }

            // State 4 — Empty Dropzone
            GlassCard {
                visible: opsModel.inboxItems.length === 0 && root.draftItems.length === 0 && !opsModel.scanningInbox
                Layout.fillWidth: true
                implicitHeight: root.hasLowerContent ? 186 : 290
                cardRadius: 20

                Rectangle {
                    anchors.fill: parent
                    anchors.margins: 16
                    radius: 14
                    color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.04 : 0.08)
                    border.width: 1
                    border.color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.28)

                    ColumnLayout {
                        anchors.centerIn: parent
                        width: Math.min(parent.width - 40, 480)
                        spacing: 9

                        Rectangle {
                            Layout.alignment: Qt.AlignHCenter
                            Layout.preferredWidth: 44
                            Layout.preferredHeight: 44
                            radius: 22
                            color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.16)
                            AppIcon {
                                anchors.centerIn: parent
                                name: "upload"
                                iconSize: 20
                                iconColor: theme.light ? Qt.darker(theme.accent, 1.30) : theme.accent
                            }
                        }

                        Label {
                            Layout.alignment: Qt.AlignHCenter
                            text: "拖入电子书到窗口任意位置，或点击「选择文件投递…」"
                            font.family: root.serif
                            font.pixelSize: theme.fontSize + 2
                            font.weight: Font.Bold
                            color: theme.foreground
                            horizontalAlignment: Text.AlignHCenter
                            wrapMode: Text.Wrap
                            Layout.fillWidth: true
                        }

                        RowLayout {
                            Layout.alignment: Qt.AlignHCenter
                            Layout.topMargin: 2
                            spacing: 6
                            Repeater {
                                model: ["EPUB", "PDF", "MOBI", "AZW3", "TXT", "DOCX"]
                                delegate: GlassChip {
                                    required property string modelData
                                    text: modelData
                                    variant: "neutral"
                                    chipHeight: 21
                                }
                            }
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: backend.pickAndImportBooks()
                    }
                }
            }

            // Ignored files notice
            GlassCard {
                visible: opsModel.inboxIgnored.length > 0
                Layout.fillWidth: true
                implicitHeight: igCol.implicitHeight + 24
                cardRadius: 16

                ColumnLayout {
                    id: igCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 16
                    spacing: 5
                    Label {
                        text: "已忽略不支持的文件（" + opsModel.inboxIgnored.length + "）"
                        font.weight: Font.DemiBold
                        color: theme.muted
                    }
                    Repeater {
                        model: opsModel.inboxIgnored
                        delegate: Label {
                            required property var modelData
                            text: (modelData.name || String(modelData)) + (modelData.reason ? (" · " + modelData.reason) : "")
                            font.pixelSize: Math.max(10, theme.fontSize - 2)
                            color: theme.muted
                            Layout.fillWidth: true
                            elide: Text.ElideMiddle
                        }
                    }
                }
            }

            // ──────────────────────────────────────────────────────────────
            // Section C · 单书流水线追踪区 (Recent Pipeline)
            // ──────────────────────────────────────────────────────────────
            ColumnLayout {
                visible: opsModel.pipelineRecent.length > 0
                Layout.fillWidth: true
                spacing: 9

                RowLayout {
                    Layout.leftMargin: 2
                    spacing: 8
                    Label {
                        text: "近期处理进度"
                        font.family: root.serif
                        font.pixelSize: theme.fontSize + 2
                        font.weight: Font.Bold
                        color: theme.foreground
                    }
                    GlassChip {
                        text: String(opsModel.pipelineRecent.length) + " 本"
                        variant: "neutral"
                        chipHeight: 20
                    }
                }

                GlassCard {
                    Layout.fillWidth: true
                    implicitHeight: recentCol.implicitHeight
                    cardRadius: 18

                    ColumnLayout {
                        id: recentCol
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        spacing: 0

                        Repeater {
                            model: opsModel.pipelineRecent
                            delegate: Rectangle {
                                required property int index
                                required property var modelData
                                readonly property string st: String(modelData.stage || "")
                                readonly property string decKind: String(modelData.decision_kind || "")
                                Layout.fillWidth: true
                                implicitHeight: recRow.implicitHeight + 22
                                color: "transparent"

                                Rectangle {
                                    visible: index > 0
                                    anchors.top: parent.top
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    height: 1
                                    color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.065 : 0.10)
                                }

                                RowLayout {
                                    id: recRow
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.leftMargin: 18
                                    anchors.rightMargin: 16
                                    spacing: 14

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 4

                                        RowLayout {
                                            Layout.fillWidth: true
                                            spacing: 7
                                            Label {
                                                text: modelData.title || "未命名书籍"
                                                font.weight: Font.DemiBold
                                                color: theme.foreground
                                                elide: Text.ElideRight
                                                Layout.maximumWidth: 340
                                            }
                                            GlassChip {
                                                visible: Boolean(modelData.format)
                                                text: String(modelData.format || "").toUpperCase()
                                                variant: "neutral"
                                                chipHeight: 19
                                                fontSize: Math.max(9, theme.fontSize - 4)
                                            }
                                            GlassChip {
                                                text: root.stageBadgeLabel(st)
                                                variant: root.stageBadgeVariant(st)
                                                showDot: st === "converting" || st === "importing" || st === "syncing"
                                                chipHeight: 19
                                                fontSize: Math.max(9, theme.fontSize - 4)
                                            }
                                        }

                                        // 4-step compact progress pills + subtitle
                                        RowLayout {
                                            Layout.fillWidth: true
                                            spacing: 6
                                            Repeater {
                                                model: ["入库", "转正文", "建索引", "可阅读"]
                                                delegate: RowLayout {
                                                    required property int index
                                                    required property string modelData
                                                    readonly property string pState: root.stepState(st, index)
                                                    readonly property color pCol: root.stepColor(pState)
                                                    spacing: 4
                                                    Label {
                                                        visible: index > 0
                                                        text: "→"
                                                        font.pixelSize: Math.max(9, theme.fontSize - 4)
                                                        color: Qt.rgba(theme.muted.r, theme.muted.g, theme.muted.b, 0.55)
                                                    }
                                                    Rectangle {
                                                        Layout.preferredWidth: 7; Layout.preferredHeight: 7; radius: 4
                                                        color: pCol
                                                    }
                                                    Label {
                                                        text: modelData
                                                        font.pixelSize: Math.max(10, theme.fontSize - 3)
                                                        font.weight: (pState === "active" || pState === "done" || pState === "warn" || pState === "fail") ? Font.DemiBold : Font.Normal
                                                        color: pState === "todo" || pState === "muted" ? theme.muted : pCol
                                                    }
                                                }
                                            }
                                            Label {
                                                visible: Boolean(modelData.status_text)
                                                text: "·  " + String(modelData.status_text || "")
                                                font.pixelSize: Math.max(10, theme.fontSize - 3)
                                                color: theme.muted
                                                elide: Text.ElideRight
                                                Layout.fillWidth: true
                                            }
                                        }
                                    }

                                    // Right CTA
                                    PillButton {
                                        visible: Boolean(modelData.readable)
                                        text: "立即翻开阅读"
                                        iconName: "bookOpen"
                                        compact: true
                                        variant: "teal"
                                        onClicked: backend.openBookInReader(String(modelData.uid || ""), 0)
                                    }
                                    PillButton {
                                        visible: !Boolean(modelData.readable) && st === "needs_decision"
                                        text: "去处理"
                                        compact: true
                                        variant: "soft"
                                        trailingIcon: "arrowRight"
                                        onClicked: {
                                            if (decKind === "pdf_triage") {
                                                root.openPdfDecision(String(modelData.uid || ""))
                                            } else if (decKind === "split_staged" || decKind === "pdf_staged") {
                                                root.acceptUid = String(modelData.uid || "")
                                                root.acceptTitle = String(modelData.title || "")
                                                root.acceptBatch = String(modelData.batch || "")
                                                root.acceptIsPdf = (decKind === "pdf_staged")
                                                acceptReasonInput.text = ""
                                                acceptDialog.open()
                                            } else {
                                                root.scrollToCard(actionInboxCard)
                                            }
                                        }
                                    }
                                    PillButton {
                                        visible: !Boolean(modelData.readable) && st === "failed"
                                        text: "看日志"
                                        compact: true
                                        variant: "ghost"
                                        onClicked: {
                                            if (modelData.job_id)
                                                opsModel.selectJob(String(modelData.job_id))
                                            opsModel.openSection("logs")
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // ──────────────────────────────────────────────────────────────
            // Section D · 「待你决定」统一异常收件箱 + 折叠存量 PDF 队列
            // ──────────────────────────────────────────────────────────────
            GlassCard {
                id: actionInboxCard
                visible: root.hasActionNeeded
                Layout.fillWidth: true
                implicitHeight: actionCol.implicitHeight + 28
                cardRadius: 18

                ColumnLayout {
                    id: actionCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.leftMargin: 18
                    anchors.rightMargin: 18
                    spacing: 14

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 9
                        Label {
                            text: "待你决定"
                            font.family: root.serif
                            font.pixelSize: theme.fontSize + 2
                            font.weight: Font.Bold
                            color: theme.foreground
                        }
                        GlassChip {
                            visible: opsModel.actionNeededCount > 0
                            text: String(opsModel.actionNeededCount) + " 项"
                            variant: "warn"
                            showDot: true
                            chipHeight: 21
                        }
                        Item { Layout.fillWidth: true }
                    }

                    // 1. 待定 PDF（disposition === "untriaged"）
                    ColumnLayout {
                        visible: root.untriagedPdfList.length > 0
                        Layout.fillWidth: true
                        spacing: 8

                        RowLayout {
                            spacing: 8
                            Label {
                                text: "待定 PDF"
                                font.weight: Font.DemiBold
                                color: theme.foreground
                            }
                            GlassChip {
                                text: String(root.untriagedPdfList.length) + " 本"
                                variant: "warn"
                                chipHeight: 19
                            }
                        }

                        Repeater {
                            model: root.untriagedPdfList
                            delegate: Rectangle {
                                required property var modelData
                                readonly property string uid: String(modelData.uid || "")
                                readonly property bool hasText: modelData.text_layer === true
                                readonly property var sug: modelData.suggestion || null
                                Layout.fillWidth: true
                                implicitHeight: pdfActRow.implicitHeight + 16
                                radius: 13
                                color: theme.light ? Qt.rgba(1, 0.992, 0.980, 0.72) : Qt.rgba(theme.surfaceAlt.r, theme.surfaceAlt.g, theme.surfaceAlt.b, 0.50)
                                border.width: 1
                                border.color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.08 : 0.14)

                                RowLayout {
                                    id: pdfActRow
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.leftMargin: 14
                                    anchors.rightMargin: 12
                                    spacing: 10

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 3
                                        RowLayout {
                                            spacing: 7
                                            Label {
                                                text: modelData.title || "未命名 PDF"
                                                font.weight: Font.DemiBold
                                                color: theme.foreground
                                                elide: Text.ElideRight
                                                Layout.maximumWidth: 420
                                            }
                                            Label {
                                                visible: Number(modelData.pages || 0) > 0
                                                text: String(modelData.pages) + " 页"
                                                font.pixelSize: Math.max(10, theme.fontSize - 3)
                                                color: theme.muted
                                            }
                                            GlassChip {
                                                text: root.textLayerLabel(modelData.text_layer)
                                                variant: root.textLayerVariant(modelData.text_layer)
                                                chipHeight: 19
                                                fontSize: Math.max(9, theme.fontSize - 4)
                                            }
                                            GlassChip {
                                                visible: Boolean(sug && sug.route)
                                                text: "AI 建议：" + root.routeLabel(sug ? sug.route : "")
                                                variant: "accent"
                                                chipHeight: 19
                                                fontSize: Math.max(9, theme.fontSize - 4)
                                            }
                                        }
                                    }

                                    PillButton {
                                        visible: hasText
                                        text: "直接抽取"
                                        compact: true
                                        implicitHeight: 28
                                        variant: "teal"
                                        enabled: !opsModel.busy
                                        onClicked: opsModel.settleAndRunPdf(uid, "本地抽文本")
                                    }
                                    PillButton {
                                        text: "看图并决定"
                                        compact: true
                                        implicitHeight: 28
                                        variant: "soft"
                                        onClicked: root.openPdfDecision(uid)
                                    }
                                }
                            }
                        }
                    }

                    // 2. 暂存区待复核 / 失败（split + pdf）
                    ColumnLayout {
                        visible: root.stagedItems.length > 0
                        Layout.fillWidth: true
                        spacing: 8

                        RowLayout {
                            spacing: 8
                            Label {
                                text: "待复核与异常记录"
                                font.weight: Font.DemiBold
                                color: theme.foreground
                            }
                            GlassChip {
                                text: String(root.stagedItems.length) + " 项"
                                variant: "warn"
                                chipHeight: 19
                            }
                        }

                        Repeater {
                            model: root.stagedItems
                            delegate: Rectangle {
                                required property var modelData
                                readonly property bool isPdfItem: modelData._kind === "pdf"
                                Layout.fillWidth: true
                                implicitHeight: stgRow.implicitHeight + 16
                                radius: 13
                                color: theme.light ? Qt.rgba(1, 0.992, 0.980, 0.72) : Qt.rgba(theme.surfaceAlt.r, theme.surfaceAlt.g, theme.surfaceAlt.b, 0.50)
                                border.width: 1
                                border.color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.08 : 0.14)

                                RowLayout {
                                    id: stgRow
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.leftMargin: 14
                                    anchors.rightMargin: 12
                                    spacing: 10

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 3
                                        RowLayout {
                                            spacing: 7
                                            GlassChip {
                                                text: isPdfItem ? "PDF 告警" : "拆章告警"
                                                variant: "warn"
                                                chipHeight: 19
                                                fontSize: Math.max(9, theme.fontSize - 4)
                                            }
                                            Label {
                                                text: modelData.title || "未命名书籍"
                                                font.weight: Font.DemiBold
                                                color: theme.foreground
                                                elide: Text.ElideRight
                                                Layout.maximumWidth: 380
                                            }
                                            GlassChip {
                                                text: root.stagedStatusLabel(modelData.status)
                                                variant: "neutral"
                                                chipHeight: 19
                                                fontSize: Math.max(9, theme.fontSize - 4)
                                            }
                                        }
                                        Label {
                                            visible: Boolean(modelData.reason)
                                            text: String(modelData.reason || "")
                                            font.pixelSize: Math.max(10, theme.fontSize - 3)
                                            color: theme.muted
                                            wrapMode: Text.Wrap
                                            Layout.fillWidth: true
                                        }
                                    }

                                    PillButton {
                                        visible: !isPdfItem
                                        text: "查问题"
                                        compact: true
                                        implicitHeight: 27
                                        variant: "ghost"
                                        onClicked: opsModel.inspectSplit(String(modelData.batch || ""), String(modelData.uid || ""))
                                    }
                                    PillButton {
                                        visible: !isPdfItem
                                        text: "重查"
                                        compact: true
                                        implicitHeight: 27
                                        variant: "soft"
                                        onClicked: opsModel.recheckSplit(String(modelData.batch || ""), String(modelData.uid || ""))
                                    }
                                    PillButton {
                                        text: "确认通过"
                                        compact: true
                                        implicitHeight: 27
                                        variant: "teal"
                                        onClicked: {
                                            root.acceptUid = String(modelData.uid || "")
                                            root.acceptTitle = String(modelData.title || "")
                                            root.acceptBatch = String(modelData.batch || "")
                                            root.acceptIsPdf = isPdfItem
                                            acceptReasonInput.text = ""
                                            acceptDialog.open()
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // 3. 待补转电子书 / 文档（legacy 或关闭自动拆章时出现）
                    Rectangle {
                        visible: opsModel.pendingEbooks.length > 0 || opsModel.pendingDocs.length > 0
                        Layout.fillWidth: true
                        implicitHeight: legacyRow.implicitHeight + 16
                        radius: 13
                        color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.08 : 0.14)
                        border.width: 1
                        border.color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.22)

                        RowLayout {
                            id: legacyRow
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.leftMargin: 14
                            anchors.rightMargin: 12
                            spacing: 10
                            Label {
                                text: "尚有待转正文的电子书或文档"
                                font.weight: Font.Medium
                                color: theme.foreground
                                Layout.fillWidth: true
                            }
                            PillButton {
                                visible: opsModel.pendingEbooks.length > 0
                                text: "批量拆章 (" + opsModel.pendingEbooks.length + ")"
                                compact: true
                                implicitHeight: 28
                                variant: "primary"
                                enabled: !opsModel.busy
                                onClicked: {
                                    const uids = []
                                    for (let i = 0; i < opsModel.pendingEbooks.length; i++)
                                        uids.push(String(opsModel.pendingEbooks[i].uid || ""))
                                    opsModel.runSplit(uids, false)
                                }
                            }
                            PillButton {
                                visible: opsModel.pendingDocs.length > 0
                                text: "批量转文档 (" + opsModel.pendingDocs.length + ")"
                                compact: true
                                implicitHeight: 28
                                variant: "teal"
                                enabled: !opsModel.busy
                                onClicked: {
                                    const uids = []
                                    for (let i = 0; i < opsModel.pendingDocs.length; i++)
                                        uids.push(String(opsModel.pendingDocs[i].uid || ""))
                                    opsModel.runDocs(uids)
                                }
                            }
                        }
                    }

                    // 4. 手工格式（仅当有待处理项时显示）
                    ColumnLayout {
                        visible: opsModel.pendingManual.length > 0
                        Layout.fillWidth: true
                        spacing: 8

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8
                            Label {
                                text: "需手工处理的格式"
                                font.weight: Font.DemiBold
                                color: theme.foreground
                            }
                            GlassChip {
                                text: String(opsModel.pendingManual.length) + " 本"
                                variant: "neutral"
                                chipHeight: 19
                            }
                            Item { Layout.fillWidth: true }
                            PillButton {
                                text: "扫描已放入的正文"
                                compact: true
                                implicitHeight: 27
                                variant: "soft"
                                enabled: !opsModel.busy
                                onClicked: opsModel.rescanManual()
                            }
                        }

                        Repeater {
                            model: opsModel.pendingManual
                            delegate: Rectangle {
                                required property var modelData
                                Layout.fillWidth: true
                                height: 42
                                radius: 11
                                color: theme.light ? Qt.rgba(1, 0.992, 0.980, 0.70) : Qt.rgba(theme.surfaceAlt.r, theme.surfaceAlt.g, theme.surfaceAlt.b, 0.48)
                                border.width: 1
                                border.color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.07 : 0.12)
                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 14
                                    anchors.rightMargin: 14
                                    spacing: 10
                                    Label {
                                        text: modelData.title || "未命名"
                                        font.weight: Font.Medium
                                        color: theme.foreground
                                        Layout.fillWidth: true
                                        elide: Text.ElideRight
                                    }
                                    GlassChip {
                                        text: String(modelData.format || "未知").toUpperCase()
                                        variant: "neutral"
                                        chipHeight: 19
                                    }
                                    Label {
                                        text: "放入章节正文后重新扫描"
                                        font.pixelSize: Math.max(10, theme.fontSize - 3)
                                        color: theme.muted
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // ──────────────────────────────────────────────────────────────
            // Collapsible · 存量 PDF 队列与存档管理
            // ──────────────────────────────────────────────────────────────
            GlassCard {
                id: stockPdfCard
                Layout.fillWidth: true
                implicitHeight: stockCol.implicitHeight + 28
                cardRadius: 18

                readonly property int used: Number((opsModel.pdfToday && opsModel.pdfToday.used) || 0)
                readonly property int cap: Math.max(1, Number((opsModel.pdfToday && opsModel.pdfToday.cap) || 20000))

                ColumnLayout {
                    id: stockCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.leftMargin: 18
                    anchors.rightMargin: 18
                    spacing: 12

                    Item {
                        Layout.fillWidth: true
                        implicitHeight: stockHeaderRow.implicitHeight
                        RowLayout {
                            id: stockHeaderRow
                            anchors.fill: parent
                            spacing: 9
                            AppIcon {
                                name: opsModel.pdfSectionExpanded ? "chevronDown" : "chevronRight"
                                iconSize: 15
                                iconColor: theme.muted
                            }
                            Label {
                                text: "存量 PDF 队列与存档管理"
                                font.family: root.serif
                                font.pixelSize: theme.fontSize + 1
                                font.weight: Font.Bold
                                color: theme.foreground
                            }
                            GlassChip {
                                text: "共 " + opsModel.pdfBooks.length + " 本"
                                variant: "neutral"
                                chipHeight: 20
                            }
                            Item { Layout.fillWidth: true }
                            Label {
                                text: "今日额度 " + stockPdfCard.used + " / " + stockPdfCard.cap + " 页"
                                font.pixelSize: Math.max(10, theme.fontSize - 3)
                                color: theme.muted
                            }
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: opsModel.pdfSectionExpanded = !opsModel.pdfSectionExpanded
                        }
                    }

                    ColumnLayout {
                        visible: opsModel.pdfSectionExpanded
                        Layout.fillWidth: true
                        spacing: 12

                        // 4-card disposition strip
                        GridLayout {
                            Layout.fillWidth: true
                            columns: width < 700 ? 2 : 4
                            columnSpacing: 10
                            rowSpacing: 10

                            Repeater {
                                model: [
                                    { key: "convert", label: "可转" },
                                    { key: "untriaged", label: "待检测" },
                                    { key: "gallery", label: "存档·图册" },
                                    { key: "ja", label: "存档·非中英文" }
                                ]
                                delegate: Rectangle {
                                    required property var modelData
                                    readonly property bool active: opsModel.pdfFilterTag === modelData.key
                                    Layout.fillWidth: true
                                    implicitHeight: 56
                                    radius: 13
                                    color: active
                                           ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.16 : 0.24)
                                           : (stripMa.containsMouse
                                              ? (theme.light ? "#fffdfa" : Qt.rgba(theme.surfaceAlt.r, theme.surfaceAlt.g, theme.surfaceAlt.b, 0.80))
                                              : (theme.light ? Qt.rgba(1, 0.992, 0.980, 0.72) : Qt.rgba(theme.surfaceAlt.r, theme.surfaceAlt.g, theme.surfaceAlt.b, 0.55)))
                                    border.width: active ? 1.5 : 1
                                    border.color: active
                                                  ? theme.accent
                                                  : Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.09 : 0.16)

                                    ColumnLayout {
                                        anchors.left: parent.left; anchors.right: parent.right
                                        anchors.verticalCenter: parent.verticalCenter
                                        anchors.leftMargin: 14; anchors.rightMargin: 14
                                        spacing: 2
                                        Label {
                                            text: modelData.label
                                            font.pixelSize: Math.max(10, theme.fontSize - 2)
                                            font.weight: Font.DemiBold
                                            color: active ? (theme.light ? Qt.darker(theme.accent, 1.3) : theme.accent) : theme.muted
                                        }
                                        Label {
                                            text: root.pdfCount(modelData.key) + " 本"
                                            font.pixelSize: theme.fontSize + 4
                                            font.weight: Font.Bold
                                            color: theme.foreground
                                        }
                                    }
                                    MouseArea {
                                        id: stripMa
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: opsModel.pdfFilterTag = (active ? "all" : modelData.key)
                                    }
                                }
                            }
                        }

                        // Quota bar + batch probe button
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 12
                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 6
                                radius: 3
                                color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.09)
                                Rectangle {
                                    anchors.left: parent.left; anchors.top: parent.top; anchors.bottom: parent.bottom
                                    width: parent.width * Math.min(1, stockPdfCard.used / stockPdfCard.cap)
                                    radius: 3
                                    color: theme.accent
                                }
                            }
                            PillButton {
                                text: "批量检测待检测"
                                compact: true
                                implicitHeight: 28
                                variant: "soft"
                                enabled: root.pdfCount("untriaged") > 0 && !opsModel.busy
                                onClicked: opsModel.triagePdfBatch()
                            }
                        }

                        // Filter & batch action toolbar
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8

                            GlassInput {
                                Layout.preferredWidth: 220
                                pill: true
                                fieldHeight: 31
                                iconName: "search"
                                placeholderText: "搜索书名…"
                                text: opsModel.pdfQuery
                                onTextEdited: function(v) { opsModel.pdfQuery = v }
                            }

                            GlassComboBox {
                                implicitWidth: 126
                                model: ["all", "convert", "untriaged", "gallery", "ja"]
                                labelFunc: function(v) { return v === "all" ? "全部状态" : root.dispLabel(v) }
                                displayText: currentText === "all" ? "全部状态" : root.dispLabel(currentText)
                                currentIndex: Math.max(0, model.indexOf(opsModel.pdfFilterTag))
                                onActivated: opsModel.pdfFilterTag = currentText
                            }

                            GlassComboBox {
                                implicitWidth: 118
                                model: ["all", "todo", "running", "failed", "staged", "deferred"]
                                labelFunc: function(v) { return v === "all" ? "全部进度" : root.progLabel(v) }
                                displayText: currentText === "all" ? "全部进度" : root.progLabel(currentText)
                                currentIndex: Math.max(0, model.indexOf(opsModel.pdfFilterProgress))
                                onActivated: opsModel.pdfFilterProgress = currentText
                            }

                            GlassComboBox {
                                implicitWidth: 124
                                model: ["pages", "pages-asc", "uid"]
                                labelFunc: function(v) { return v === "pages" ? "页数多到少" : (v === "pages-asc" ? "页数少到多" : "按录入顺序") }
                                displayText: currentText === "pages" ? "页数多到少" : (currentText === "pages-asc" ? "页数少到多" : "按录入顺序")
                                currentIndex: Math.max(0, model.indexOf(opsModel.pdfSort))
                                onActivated: opsModel.pdfSort = currentText
                            }

                            Label {
                                text: opsModel.filteredPdfBooks.length + " 本"
                                font.pixelSize: Math.max(10, theme.fontSize - 2)
                                color: theme.muted
                            }

                            Item { Layout.fillWidth: true }

                            PillButton {
                                text: "开始转写选中 (" + root.pdfPickCount + ")"
                                compact: true
                                implicitHeight: 29
                                variant: "primary"
                                enabled: root.pdfPickCount > 0 && !opsModel.busy
                                onClicked: root.triggerBatchRunPdf()
                            }
                        }

                        // PDF table
                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: opsModel.filteredPdfBooks.length > 0
                                                    ? Math.min(416, 36 + opsModel.filteredPdfBooks.length * 48)
                                                    : 108
                            radius: 13
                            color: "transparent"
                            border.width: 1
                            border.color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.08 : 0.14)
                            clip: true

                            ColumnLayout {
                                anchors.fill: parent
                                spacing: 0

                                Rectangle {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 34
                                    color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.045 : 0.08)
                                    RowLayout {
                                        anchors.fill: parent; anchors.leftMargin: 12; anchors.rightMargin: 14; spacing: 8
                                        Item { Layout.preferredWidth: 28; Layout.fillWidth: false }
                                        Label { text: "书名"; Layout.preferredWidth: 0; Layout.fillWidth: true; font.pixelSize: 10; color: theme.muted }
                                        Label { text: "页数"; Layout.preferredWidth: 58; Layout.fillWidth: false; font.pixelSize: 10; color: theme.muted }
                                        Label { text: "状态"; Layout.preferredWidth: 104; Layout.fillWidth: false; font.pixelSize: 10; color: theme.muted }
                                        Label { text: "进度"; Layout.preferredWidth: 74; Layout.fillWidth: false; font.pixelSize: 10; color: theme.muted }
                                        Label { text: "操作"; Layout.preferredWidth: 146; Layout.fillWidth: false; horizontalAlignment: Text.AlignRight; font.pixelSize: 10; color: theme.muted }
                                    }
                                }

                                ListView {
                                    visible: opsModel.filteredPdfBooks.length > 0
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    clip: true
                                    model: opsModel.filteredPdfBooks
                                    ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                                    delegate: Rectangle {
                                        required property var modelData
                                        readonly property string uid: String(modelData.uid || "")
                                        readonly property bool picked: Boolean(root.pdfPicks[uid])
                                        width: ListView.view.width
                                        height: 48
                                        color: picked ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.11) : "transparent"

                                        Rectangle {
                                            anchors.top: parent.top; anchors.left: parent.left; anchors.right: parent.right; height: 1
                                            color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.07)
                                        }

                                        RowLayout {
                                            anchors.fill: parent; anchors.leftMargin: 12; anchors.rightMargin: 14; spacing: 8
                                            GlassCheckBox {
                                                Layout.preferredWidth: 28; Layout.fillWidth: false
                                                checked: picked
                                                onToggled: root.togglePdfPick(uid)
                                            }
                                            Label {
                                                text: (modelData.title || "未命名 PDF") + (modelData.why ? (" · " + modelData.why) : "")
                                                Layout.preferredWidth: 0; Layout.fillWidth: true
                                                font.weight: Font.DemiBold; elide: Text.ElideRight; color: theme.foreground
                                            }
                                            Label {
                                                text: modelData.pages ? String(modelData.pages) : "—"
                                                Layout.preferredWidth: 58; Layout.fillWidth: false
                                                color: theme.muted; font.pixelSize: 11
                                            }
                                            Item {
                                                Layout.preferredWidth: 104; Layout.fillWidth: false; Layout.fillHeight: true
                                                GlassChip {
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    text: root.dispLabel(modelData.disposition)
                                                    variant: root.dispVariant(modelData.disposition)
                                                    chipHeight: 20
                                                }
                                            }
                                            Item {
                                                Layout.preferredWidth: 74; Layout.fillWidth: false; Layout.fillHeight: true
                                                GlassChip {
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    text: root.progLabel(modelData.progress)
                                                    variant: root.progVariant(modelData.progress)
                                                    chipHeight: 20
                                                }
                                            }
                                            Row {
                                                Layout.preferredWidth: 146; Layout.fillWidth: false; layoutDirection: Qt.RightToLeft; spacing: 5
                                                PillButton {
                                                    text: "改处置"; compact: true; implicitHeight: 25; horizontalPadding: 9; fontSize: 10; variant: "teal"
                                                    onClicked: {
                                                        root.settleUid = uid
                                                        root.settleTitle = String(modelData.title || "未命名 PDF")
                                                        root.settleRoute = modelData.route || (modelData.disposition === "gallery" ? "不转-记图册" : (modelData.disposition === "ja" ? "日文暂缓" : "OCR"))
                                                        settleDialog.open()
                                                    }
                                                }
                                                PillButton {
                                                    text: "看图决定"; compact: true; implicitHeight: 25; horizontalPadding: 9; fontSize: 10; variant: "soft"
                                                    onClicked: root.openPdfDecision(uid)
                                                }
                                            }
                                        }
                                    }
                                }

                                Label {
                                    visible: opsModel.filteredPdfBooks.length === 0
                                    Layout.alignment: Qt.AlignHCenter
                                    Layout.topMargin: 24
                                    Layout.bottomMargin: 24
                                    text: "当前筛选下没有 PDF"
                                    color: theme.muted
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // ──────────────────────────────────────────────────────────────────────
    // Dialog 1: Replace Book Picker
    // ──────────────────────────────────────────────────────────────────────
    GlassDialog {
        id: replacePickerDialog
        width: 560
        height: 460
        dialogTitle: "选择要替换的已有书"

        onOpened: {
            replaceSearchField.forceActiveFocus()
            root.refreshReplaceResults()
        }

        bodyContent: ColumnLayout {
            anchors.fill: parent
            anchors.leftMargin: 22
            anchors.rightMargin: 22
            anchors.bottomMargin: 12
            spacing: 10

            GlassInput {
                id: replaceSearchField
                Layout.fillWidth: true
                pill: true
                iconName: "search"
                showClear: true
                placeholderText: "按书名或分类搜索已有书…"
                onTextEdited: root.refreshReplaceResults()
                onAccepted: root.refreshReplaceResults()
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: 13
                color: "transparent"
                border.width: 1
                border.color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.08 : 0.14)
                clip: true

                ListView {
                    visible: root.replaceResults.length > 0
                    anchors.fill: parent
                    clip: true
                    model: root.replaceResults
                    ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                    delegate: Rectangle {
                        required property var modelData
                        width: ListView.view.width
                        height: 50
                        color: rpMa.containsMouse
                               ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.12 : 0.20)
                               : "transparent"
                        Rectangle {
                            anchors.top: parent.top; anchors.left: parent.left; anchors.right: parent.right; height: 1
                            color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.06)
                        }
                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 14
                            anchors.rightMargin: 14
                            spacing: 10
                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 1
                                Label {
                                    text: modelData.title || ""
                                    font.weight: Font.DemiBold
                                    color: theme.foreground
                                    elide: Text.ElideRight
                                    Layout.fillWidth: true
                                }
                                Label {
                                    visible: Boolean(modelData.subject)
                                    text: String(modelData.subject || "")
                                    font.pixelSize: Math.max(10, theme.fontSize - 3)
                                    color: theme.muted
                                    elide: Text.ElideRight
                                    Layout.fillWidth: true
                                }
                            }
                            PillButton {
                                text: "选择"
                                compact: true
                                implicitHeight: 26
                                variant: "teal"
                                onClicked: {
                                    if (root.replaceRowIndex >= 0)
                                        root.updateDraft(root.replaceRowIndex, "uid", String(modelData.uid || ""))
                                    replacePickerDialog.close()
                                }
                            }
                        }
                        MouseArea {
                            id: rpMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            z: -1
                            onClicked: {
                                if (root.replaceRowIndex >= 0)
                                    root.updateDraft(root.replaceRowIndex, "uid", String(modelData.uid || ""))
                                replacePickerDialog.close()
                            }
                        }
                    }
                }

                Label {
                    visible: root.replaceResults.length === 0
                    anchors.centerIn: parent
                    text: opsModel.ledgerTotalCount === 0 ? "正在载入书目列表…" : "没有匹配的书目"
                    color: theme.muted
                }
            }
        }

        footerContent: [
            Item { Layout.fillWidth: true },
            PillButton { text: "关闭"; variant: "ghost"; onClicked: replacePickerDialog.close() }
        ]
    }

    // ──────────────────────────────────────────────────────────────────────
    // Dialog 2: PDF Visual Decision Dialog (with real page thumbnails!)
    // ──────────────────────────────────────────────────────────────────────
    GlassDialog {
        id: pdfDecisionDialog
        width: 680
        dialogTitle: root.decisionTitle || "PDF 决定"

        readonly property var infoRes: opsModel.pdfTriageInfo.result || null
        readonly property var infoModel: (infoRes && infoRes.model) ? infoRes.model : null
        readonly property var thumbsList: (opsModel.pdfTriageInfo.uid === root.decisionUid && opsModel.pdfTriageInfo.thumbs && opsModel.pdfTriageInfo.thumbs.length !== undefined)
                                          ? opsModel.pdfTriageInfo.thumbs.slice(0, 3)
                                          : []
        readonly property string effectiveRoute: {
            if (infoModel && infoModel.route) return String(infoModel.route)
            if (infoRes && infoRes.route) return String(infoRes.route)
            if (root.decisionSuggestion && root.decisionSuggestion.route) return String(root.decisionSuggestion.route)
            return ""
        }
        readonly property string effectiveReason: {
            if (infoModel && infoModel.reason) return String(infoModel.reason)
            if (infoRes && infoRes.reason) return String(infoRes.reason)
            if (root.decisionSuggestion && root.decisionSuggestion.reason) return String(root.decisionSuggestion.reason)
            return ""
        }

        bodyContent: ColumnLayout {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.leftMargin: 22
            anchors.rightMargin: 22
            anchors.topMargin: 4
            anchors.bottomMargin: 18
            spacing: 14

            // Summary badges
            Flow {
                Layout.fillWidth: true
                spacing: 8
                GlassChip {
                    visible: root.decisionPages > 0
                    text: "共 " + root.decisionPages + " 页"
                    variant: "neutral"
                    chipHeight: 22
                }
                GlassChip {
                    text: root.textLayerLabel(root.decisionTextLayer)
                    variant: root.textLayerVariant(root.decisionTextLayer)
                    chipHeight: 22
                }
                GlassChip {
                    visible: pdfDecisionDialog.effectiveRoute.length > 0
                    text: "AI 建议：" + root.routeLabel(pdfDecisionDialog.effectiveRoute)
                    variant: "accent"
                    chipHeight: 22
                }
            }

            Label {
                visible: pdfDecisionDialog.effectiveReason.length > 0
                text: pdfDecisionDialog.effectiveReason
                color: theme.muted
                font.pixelSize: Math.max(11, theme.fontSize - 1)
                wrapMode: Text.Wrap
                Layout.fillWidth: true
            }

            // Up to 3 page thumbnails row
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 248
                radius: 14
                color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.04 : 0.08)
                border.width: 1
                border.color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.07 : 0.14)

                RowLayout {
                    visible: pdfDecisionDialog.thumbsList.length > 0
                    anchors.fill: parent
                    anchors.margins: 12
                    spacing: 12

                    Repeater {
                        model: pdfDecisionDialog.thumbsList
                        delegate: Rectangle {
                            required property string modelData
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            radius: 10
                            clip: true
                            color: theme.light ? "#fffdfa" : theme.surfaceAlt
                            border.width: 1
                            border.color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.09 : 0.16)

                            Image {
                                id: thumbImg
                                anchors.fill: parent
                                anchors.margins: 4
                                fillMode: Image.PreserveAspectFit
                                asynchronous: true
                                cache: true
                                source: opsModel.apiFileUrl(modelData)
                            }

                            Label {
                                visible: thumbImg.status === Image.Error
                                anchors.centerIn: parent
                                text: "预览图加载失败"
                                font.pixelSize: Math.max(10, theme.fontSize - 2)
                                color: theme.muted
                            }
                        }
                    }
                }

                Label {
                    visible: pdfDecisionDialog.thumbsList.length === 0
                    anchors.centerIn: parent
                    text: "暂未生成预览图，可点下方「AI 辅助判断」"
                    color: theme.muted
                    font.pixelSize: Math.max(11, theme.fontSize - 1)
                }
            }

            // Decision buttons
            Flow {
                Layout.fillWidth: true
                spacing: 8
                PillButton {
                    text: "直接抽取正文（免费）"
                    variant: root.decisionTextLayer === true ? "primary" : "teal"
                    enabled: root.decisionUid.length > 0 && !opsModel.busy
                    onClicked: {
                        opsModel.settleAndRunPdf(root.decisionUid, "本地抽文本")
                        pdfDecisionDialog.close()
                    }
                }
                PillButton {
                    text: "扫描识别 (OCR)"
                    variant: root.decisionTextLayer === false ? "primary" : "soft"
                    enabled: root.decisionUid.length > 0 && !opsModel.busy
                    onClicked: {
                        opsModel.settleAndRunPdf(root.decisionUid, "OCR")
                        pdfDecisionDialog.close()
                    }
                }
                PillButton {
                    text: "存档·图册"
                    variant: "ghost"
                    enabled: root.decisionUid.length > 0 && !opsModel.busy
                    onClicked: {
                        opsModel.settlePdf([{ uid: root.decisionUid, route: "不转-记图册" }])
                        pdfDecisionDialog.close()
                    }
                }
                PillButton {
                    text: "存档·非中英文"
                    variant: "ghost"
                    enabled: root.decisionUid.length > 0 && !opsModel.busy
                    onClicked: {
                        opsModel.settlePdf([{ uid: root.decisionUid, route: "日文暂缓" }])
                        pdfDecisionDialog.close()
                    }
                }
                PillButton {
                    text: "AI 辅助判断"
                    iconName: "sparkles"
                    variant: "soft"
                    enabled: root.decisionUid.length > 0 && !opsModel.busy
                    onClicked: {
                        opsModel.triagePdf(root.decisionUid)
                        pdfDecisionDialog.close()
                    }
                }
            }
        }

        footerContent: [
            Item { Layout.fillWidth: true },
            PillButton { text: "关闭"; variant: "ghost"; onClicked: pdfDecisionDialog.close() }
        ]
    }

    // ──────────────────────────────────────────────────────────────────────
    // Dialog 3: Quick Settle PDF Route (stock queue)
    // ──────────────────────────────────────────────────────────────────────
    GlassDialog {
        id: settleDialog
        width: 420
        dialogTitle: "修改处理方式"

        bodyContent: ColumnLayout {
            anchors.left: parent.left; anchors.right: parent.right
            anchors.leftMargin: 22; anchors.rightMargin: 22
            anchors.topMargin: 4; anchors.bottomMargin: 18
            spacing: 10
            Label {
                visible: root.settleTitle.length > 0
                text: root.settleTitle
                font.weight: Font.DemiBold
                color: theme.foreground
                wrapMode: Text.Wrap
                Layout.fillWidth: true
            }
            Label {
                text: "处理方式"
                font.pixelSize: Math.max(10, theme.fontSize - 2)
                font.weight: Font.Medium
                color: theme.muted
                Layout.leftMargin: 2
            }
            GlassComboBox {
                id: settleCombo
                Layout.fillWidth: true
                pill: false
                model: ["OCR", "本地抽文本", "不转-记图册", "日文暂缓"]
                labelFunc: function(v) { return root.routeLabel(v) }
                displayText: root.routeLabel(currentText)
                currentIndex: Math.max(0, model.indexOf(root.settleRoute))
            }
            Item { Layout.preferredHeight: 4 }
        }

        footerContent: [
            Item { Layout.fillWidth: true },
            PillButton { text: "取消"; variant: "ghost"; onClicked: settleDialog.close() },
            PillButton {
                text: "确认"; variant: "primary"
                onClicked: {
                    opsModel.settlePdf([{ uid: root.settleUid, route: settleCombo.currentText }])
                    settleDialog.close()
                }
            }
        ]
    }

    // ──────────────────────────────────────────────────────────────────────
    // Dialog 4: Accept Staged Split / PDF Book
    // ──────────────────────────────────────────────────────────────────────
    GlassDialog {
        id: acceptDialog
        width: 440
        dialogTitle: "确认通过并入库"

        bodyContent: ColumnLayout {
            anchors.left: parent.left; anchors.right: parent.right
            anchors.leftMargin: 22; anchors.rightMargin: 22
            anchors.topMargin: 4; anchors.bottomMargin: 18
            spacing: 12
            Label {
                visible: root.acceptTitle.length > 0
                text: root.acceptTitle
                font.weight: Font.DemiBold
                color: theme.foreground
                wrapMode: Text.Wrap
                Layout.fillWidth: true
            }
            GlassInput {
                id: acceptReasonInput
                Layout.fillWidth: true
                label: "通过原因"
                placeholderText: "填写人工复核通过的原因…"
            }
            Item { Layout.preferredHeight: 4 }
        }

        footerContent: [
            Item { Layout.fillWidth: true },
            PillButton { text: "取消"; variant: "ghost"; onClicked: acceptDialog.close() },
            PillButton {
                text: "确认通过"; variant: "primary"
                enabled: acceptReasonInput.text.trim().length > 0
                onClicked: {
                    if (root.acceptIsPdf)
                        opsModel.acceptPdf(root.acceptBatch, root.acceptUid, acceptReasonInput.text.trim())
                    else
                        opsModel.acceptSplit(root.acceptBatch, root.acceptUid, acceptReasonInput.text.trim())
                    acceptDialog.close()
                }
            }
        ]
    }

    // ──────────────────────────────────────────────────────────────────────
    // Dialog 5: Confirm Running Archived PDFs (gallery / ja -> force=true)
    // ──────────────────────────────────────────────────────────────────────
    GlassDialog {
        id: archivedRunConfirmDialog
        width: 440
        dangerTone: true
        dialogTitle: "确认转写已存档 PDF"

        bodyContent: ColumnLayout {
            anchors.left: parent.left; anchors.right: parent.right
            anchors.leftMargin: 22; anchors.rightMargin: 22
            anchors.topMargin: 4; anchors.bottomMargin: 18
            spacing: 8
            Label {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                text: "选中的 " + root.archivedRunUids.length + " 本书中包含 " + root.archivedRunCount + " 本已存档（图册或非中英文）的 PDF。"
                color: theme.foreground
                font.weight: Font.DemiBold
            }
            Label {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                text: "这些书默认按政策只存不转。确认强制转写吗？"
                color: theme.muted
            }
            Item { Layout.preferredHeight: 4 }
        }

        footerContent: [
            Item { Layout.fillWidth: true },
            PillButton { text: "取消"; variant: "ghost"; onClicked: archivedRunConfirmDialog.close() },
            PillButton {
                text: "强制转写"
                variant: "danger"
                onClicked: {
                    opsModel.runPdf(root.archivedRunUids, true)
                    root.pdfPicks = ({})
                    root.pdfPickCount = 0
                    archivedRunConfirmDialog.close()
                }
            }
        ]
    }
}
