import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Item {
    id: root
    objectName: "readingRecordsView"

    property string subTab: "history" // "history" | "ops"
    property string historyFilter: "all" // "all" | "finished" | "reading"
    property bool filterCurrentBook: false

    readonly property var summary: (readingModel.recordsSummary && typeof readingModel.recordsSummary === "object")
                                   ? readingModel.recordsSummary : ({})
    readonly property var allLogs: listOf(readingModel.recordsLogs)
    readonly property var displayedLogs: filterLogs()

    readonly property var histSummary: (readingModel.readingHistorySummary && typeof readingModel.readingHistorySummary === "object")
                                       ? readingModel.readingHistorySummary : ({})
    readonly property var allHistory: listOf(readingModel.readingHistory)
    readonly property var displayedHistory: filterHistory()

    function listOf(v) {
        return (v && v.length !== undefined && typeof v !== "string") ? v : []
    }

    function filterLogs() {
        if (!filterCurrentBook || !readingModel.selectedUid)
            return allLogs
        const out = []
        for (let i = 0; i < allLogs.length; i++) {
            const it = allLogs[i]
            if (it && String(it.uid || "") === readingModel.selectedUid)
                out.push(it)
        }
        return out
    }

    function filterHistory() {
        if (historyFilter === "all")
            return allHistory
        const out = []
        for (let i = 0; i < allHistory.length; i++) {
            const it = allHistory[i]
            if (it && String(it.status || "") === historyFilter)
                out.push(it)
        }
        return out
    }

    function formatDate(ts) {
        if (!ts) return "—"
        return String(ts).slice(0, 10)
    }

    function formatTs(ts) {
        if (!ts) return "—"
        return String(ts).replace("T", " ").replace(/[+-]\d{2}:\d{2}$/, "")
    }

    function historyTitle(item) {
        if (!item) return ""
        if (readingModel.zhViewMode !== "orig" && item.zh_title)
            return String(item.zh_title)
        return String(item.title || item.uid || "未知书籍")
    }

    function actionLabel(action) {
        const map = {
            chapter_map: "章节小节",
            companion: "三态伴读",
            diagram: "图解此段",
            explain: "说透这句",
            translate: "词义/译注",
            critique: "拆解前提",
            ask: "问这段",
            pin: "钉住旁批",
            unpin: "移除旁批",
            checklist: "自检清单",
            failure_postmortem: "反例与失效复盘",
            narrative_clues: "叙事视角与伏笔线索",
            imagery: "意象与细读",
            historical_dossier: "人物与名物档案",
            compare_context: "他书对照",
            concept_glossary: "核心概念词典",
            boundary_check: "演进与适用边界",
            sparring_dossier: "学术交锋档案",
            counterexample_lab: "反例与现实检验",
            method_audit: "方法与样本局限",
            actor_incentives: "行动者激励与博弈",
            craft_notes: "工艺流派考据"
        }
        const k = String(action || "")
        return map[k] || k || "操作"
    }

    function statusVariant(item) {
        if (!item) return "neutral"
        const st = String(item.status || "").toLowerCase()
        if (st === "error" || item.error) return "danger"
        if (item.cached || st === "cached") return "accent"
        if (st === "ok" || !st) return "ok"
        return "neutral"
    }

    function statusLabel(item) {
        if (!item) return ""
        const st = String(item.status || "").toLowerCase()
        if (st === "error" || item.error) return "error"
        if (item.cached || st === "cached") return "cached"
        return st || "ok"
    }

    function metaLine(item) {
        if (!item) return ""
        const parts = []
        if (item.model) parts.push(String(item.model))
        if (Number(item.tokens || 0) > 0) parts.push(Number(item.tokens) + " tokens")
        if (Number(item.elapsed_ms || 0) > 0) parts.push((Number(item.elapsed_ms) / 1000).toFixed(1) + "s")
        else if (Number(item.elapsed_sec || 0) > 0) parts.push(Number(item.elapsed_sec) + "s")
        return parts.join(" · ")
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 12

        // Header bar with sub-view switcher + contextual summary chips
        GlassCard {
            Layout.fillWidth: true
            implicitHeight: hdrRow.implicitHeight + 20
            cardRadius: 18

            RowLayout {
                id: hdrRow
                anchors.fill: parent
                anchors.leftMargin: 14
                anchors.rightMargin: 14
                anchors.topMargin: 10
                anchors.bottomMargin: 10
                spacing: 10

                SegmentedBar {
                    itemHeight: 28
                    currentKey: root.subTab
                    items: [
                        { key: "history", label: "阅读历程" },
                        { key: "ops", label: "AI 操作日志" }
                    ]
                    onSelected: function(key) {
                        root.subTab = key
                        if (key === "history") readingModel.refreshReadingHistory()
                        else readingModel.refreshRecords()
                    }
                }

                // History summary chips
                Flow {
                    visible: root.subTab === "history"
                    Layout.fillWidth: true
                    spacing: 7
                    GlassChip {
                        text: "已读完 " + Number(root.histSummary.finished_books || 0) + " 本"
                        variant: "ok"
                        chipHeight: 22
                    }
                    GlassChip {
                        text: "在读 " + Number(root.histSummary.reading_books || 0) + " 本"
                        variant: "accent"
                        chipHeight: 22
                    }
                    GlassChip {
                        text: "累计读过 " + Number(root.histSummary.total_read_chapters || 0) + " 章"
                        variant: "neutral"
                        chipHeight: 22
                    }
                    GlassChip {
                        visible: Number(root.histSummary.finished_this_month || 0) > 0
                        text: "本月已读 " + Number(root.histSummary.finished_this_month || 0) + " 本"
                        variant: "ok"
                        chipHeight: 22
                    }
                }

                // AI ops log summary chips
                Flow {
                    visible: root.subTab === "ops"
                    Layout.fillWidth: true
                    spacing: 7
                    GlassChip {
                        text: (Number(root.summary.total || root.allLogs.length)) + " 条日志"
                        variant: "neutral"
                        chipHeight: 22
                    }
                    GlassChip {
                        visible: root.summary.chapters !== undefined
                        text: Number(root.summary.chapters || 0) + " 章留痕"
                        variant: "accent"
                        chipHeight: 22
                    }
                    GlassChip {
                        visible: Number(root.summary.cached || 0) > 0
                        text: "缓存 " + Number(root.summary.cached || 0)
                        variant: "ok"
                        chipHeight: 22
                    }
                    GlassChip {
                        visible: Number(root.summary.tokens || 0) > 0
                        text: Number(root.summary.tokens || 0) + " tokens"
                        variant: "neutral"
                        chipHeight: 22
                    }
                    GlassChip {
                        visible: Number(root.summary.assist || 0) > 0
                        text: Number(root.summary.assist || 0) + " 次伴读"
                        variant: "neutral"
                        chipHeight: 22
                    }
                    GlassChip {
                        visible: Number(root.summary.chapter_map || 0) > 0
                        text: Number(root.summary.chapter_map || 0) + " 张导图"
                        variant: "neutral"
                        chipHeight: 22
                    }
                    GlassChip {
                        visible: Number(root.summary.error || 0) > 0
                        text: Number(root.summary.error || 0) + " 失败"
                        variant: "danger"
                        chipHeight: 22
                    }
                }

                // History status filter pills
                SegmentedBar {
                    visible: root.subTab === "history"
                    itemHeight: 26
                    currentKey: root.historyFilter
                    items: [
                        { key: "all", label: "全部" },
                        { key: "finished", label: "已读完" },
                        { key: "reading", label: "在读" }
                    ]
                    onSelected: function(key) { root.historyFilter = key }
                }

                PillButton {
                    visible: root.subTab === "ops" && readingModel.selectedUid.length > 0
                    text: root.filterCurrentBook ? "仅看当前书" : "全部书籍"
                    compact: true
                    variant: root.filterCurrentBook ? "teal" : "soft"
                    onClicked: root.filterCurrentBook = !root.filterCurrentBook
                }

                PillButton {
                    text: "刷新"
                    iconName: "refresh"
                    compact: true
                    variant: "soft"
                    onClicked: {
                        readingModel.refreshReadingHistory()
                        readingModel.refreshRecords()
                    }
                }
            }
        }

        // Sub-view 0: 阅读历程
        GlassCard {
            visible: root.subTab === "history"
            Layout.fillWidth: true
            Layout.fillHeight: true
            cardRadius: 18

            ListView {
                id: historyList
                anchors.fill: parent
                anchors.margins: 10
                clip: true
                reuseItems: true
                boundsBehavior: Flickable.StopAtBounds
                maximumFlickVelocity: 6000
                flickDeceleration: 2400
                spacing: 6
                model: root.displayedHistory
                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                delegate: Rectangle {
                    id: hRow
                    required property var modelData
                    readonly property string rowUid: String((modelData && modelData.uid) || "")
                    readonly property string rowStatus: String((modelData && modelData.status) || "reading")
                    readonly property bool isFin: rowStatus === "finished"
                    readonly property int lastCh: Number((modelData && modelData.last_chapter) || 0)
                    readonly property int totalCh: Math.max(0, Number((modelData && modelData.chapters) || 0))
                    readonly property int readCh: Number((modelData && modelData.read_chapters_count) || 0)
                    readonly property real ratio: isFin ? 1.0 : (totalCh > 0 ? Math.min(1, Math.max(0, readCh / totalCh)) : 0)
                    readonly property string dateStr: root.formatDate(isFin ? (modelData && modelData.finished_at) : (modelData && modelData.last_read_at))
                    readonly property string lastChTitle: String((modelData && modelData.last_chapter_title) || "")

                    width: ListView.view.width
                    height: 68
                    radius: 13
                    color: hMa.containsMouse
                           ? (theme.light ? Qt.rgba(1, 0.992, 0.980, 0.88) : Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.10))
                           : (theme.light ? Qt.rgba(1, 0.992, 0.980, 0.56) : Qt.rgba(theme.surfaceAlt.r, theme.surfaceAlt.g, theme.surfaceAlt.b, 0.44))
                    border.width: 1
                    border.color: hMa.containsMouse
                                  ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.30)
                                  : Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.07 : 0.11)

                    MouseArea {
                        id: hMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: hRow.rowUid.length > 0 ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onClicked: {
                            if (hRow.rowUid.length > 0)
                                readingModel.openBook(hRow.rowUid, hRow.lastCh > 0 ? hRow.lastCh : 1)
                        }
                    }

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 14
                        anchors.rightMargin: 12
                        spacing: 12

                        Label {
                            Layout.preferredWidth: 78
                            text: hRow.dateStr
                            font.family: "monospace"
                            font.pixelSize: Math.max(10, theme.fontSize - 2)
                            color: theme.muted
                        }

                        GlassChip {
                            text: hRow.isFin ? "已读完" : "在读"
                            variant: hRow.isFin ? "ok" : "accent"
                            chipHeight: 20
                            fontSize: 9
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 3

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8
                                Label {
                                    text: root.historyTitle(hRow.modelData)
                                    font.pixelSize: Math.max(12, theme.fontSize)
                                    font.weight: Font.Bold
                                    color: theme.foreground
                                    elide: Text.ElideRight
                                    Layout.maximumWidth: 320
                                }
                                Label {
                                    visible: Boolean(hRow.modelData && hRow.modelData.author)
                                    text: String((hRow.modelData && hRow.modelData.author) || "")
                                    font.pixelSize: Math.max(10, theme.fontSize - 2)
                                    color: theme.muted
                                    elide: Text.ElideRight
                                    Layout.fillWidth: true
                                }
                            }

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8
                                Label {
                                    text: hRow.totalCh > 0
                                          ? ("已读 " + hRow.readCh + " / " + hRow.totalCh + " 章")
                                          : ("已读 " + hRow.readCh + " 章")
                                    font.pixelSize: Math.max(10, theme.fontSize - 3)
                                    color: theme.muted
                                }
                                Rectangle {
                                    visible: hRow.totalCh > 0 || hRow.isFin
                                    Layout.preferredWidth: 88
                                    Layout.preferredHeight: 4
                                    radius: 2
                                    color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.10)
                                    Rectangle {
                                        anchors.left: parent.left
                                        anchors.top: parent.top
                                        anchors.bottom: parent.bottom
                                        width: parent.width * hRow.ratio
                                        radius: 2
                                        color: hRow.isFin ? (theme.light ? "#2f7d6b" : theme.success) : theme.accent
                                    }
                                }
                                Label {
                                    visible: hRow.lastChTitle.length > 0
                                    text: hRow.lastChTitle
                                    font.pixelSize: Math.max(10, theme.fontSize - 3)
                                    color: theme.muted
                                    elide: Text.ElideRight
                                    Layout.fillWidth: true
                                }
                            }
                        }

                        PillButton {
                            text: hRow.isFin ? "改回在读" : "标为已读"
                            variant: "ghost"
                            compact: true
                            implicitHeight: 26
                            horizontalPadding: 10
                            onClicked: readingModel.setBookReadingStatus(
                                hRow.rowUid,
                                hRow.isFin ? "reading" : "finished",
                                hRow.lastCh)
                        }

                        PillButton {
                            text: hRow.isFin ? "重读" : "继续读"
                            variant: hRow.isFin ? "soft" : "teal"
                            compact: true
                            implicitHeight: 26
                            horizontalPadding: 12
                            onClicked: readingModel.openBook(hRow.rowUid, hRow.lastCh > 0 ? hRow.lastCh : 1)
                        }
                    }
                }
            }

            ColumnLayout {
                anchors.centerIn: parent
                visible: root.displayedHistory.length === 0
                spacing: 6
                Label {
                    text: root.historyFilter === "finished"
                          ? "还没有标为已读完的书"
                          : (root.historyFilter === "reading" ? "当前没有在读的书" : "还没有阅读历程记录")
                    font.pixelSize: theme.fontSize + 2
                    font.weight: Font.DemiBold
                    color: theme.foreground
                    Layout.alignment: Qt.AlignHCenter
                }
                Label {
                    text: "在书架翻开一本书或标为已读完后，进度和读完记录会自动出现在这里。"
                    font.pixelSize: Math.max(10, theme.fontSize - 2)
                    color: theme.muted
                    Layout.alignment: Qt.AlignHCenter
                }
            }
        }

        // Sub-view 1: AI 操作日志
        GlassCard {
            visible: root.subTab === "ops"
            Layout.fillWidth: true
            Layout.fillHeight: true
            cardRadius: 18

            ListView {
                id: logsList
                anchors.fill: parent
                anchors.margins: 10
                clip: true
                reuseItems: true
                boundsBehavior: Flickable.StopAtBounds
                maximumFlickVelocity: 6000
                flickDeceleration: 2400
                spacing: 6
                model: root.displayedLogs
                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                delegate: Rectangle {
                    id: logRow
                    required property var modelData
                    readonly property string rowUid: String((modelData && modelData.uid) || "")
                    readonly property int rowCh: Number((modelData && (modelData.n || modelData.chapter_n)) || 0)
                    readonly property string rowMeta: root.metaLine(modelData)
                    readonly property string rowSummary: String((modelData && (modelData.summary || modelData.error || "")) || "")

                    width: ListView.view.width
                    implicitHeight: rowInner.implicitHeight + 20
                    radius: 13
                    color: rowMa.containsMouse
                           ? (theme.light ? Qt.rgba(1, 0.992, 0.980, 0.88) : Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.10))
                           : (theme.light ? Qt.rgba(1, 0.992, 0.980, 0.56) : Qt.rgba(theme.surfaceAlt.r, theme.surfaceAlt.g, theme.surfaceAlt.b, 0.44))
                    border.width: 1
                    border.color: rowMa.containsMouse
                                  ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.30)
                                  : Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.07 : 0.11)

                    ColumnLayout {
                        id: rowInner
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: 10
                        spacing: 5

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8

                            Label {
                                text: root.formatTs(logRow.modelData && (logRow.modelData.ts || logRow.modelData.timestamp))
                                font.family: "monospace"
                                font.pixelSize: Math.max(9, theme.fontSize - 3)
                                color: theme.muted
                            }

                            Label {
                                text: (logRow.modelData && (logRow.modelData.book_title || logRow.rowUid)) || "未知书籍"
                                font.pixelSize: Math.max(11, theme.fontSize - 1)
                                font.weight: Font.Bold
                                color: theme.foreground
                                elide: Text.ElideRight
                                Layout.maximumWidth: 260
                            }

                            Label {
                                visible: logRow.rowCh > 0
                                text: "第 " + logRow.rowCh + " 章"
                                font.pixelSize: Math.max(10, theme.fontSize - 2)
                                color: theme.muted
                            }

                            GlassChip {
                                text: root.actionLabel(logRow.modelData && logRow.modelData.action)
                                variant: "accent"
                                chipHeight: 19
                                fontSize: 9
                            }

                            GlassChip {
                                text: root.statusLabel(logRow.modelData)
                                variant: root.statusVariant(logRow.modelData)
                                chipHeight: 19
                                fontSize: 9
                            }

                            Item { Layout.fillWidth: true }

                            Label {
                                visible: logRow.rowMeta.length > 0
                                text: logRow.rowMeta
                                font.family: "monospace"
                                font.pixelSize: Math.max(9, theme.fontSize - 3)
                                color: theme.muted
                            }

                            Label {
                                visible: logRow.rowUid.length > 0
                                text: "打开 →"
                                font.pixelSize: Math.max(10, theme.fontSize - 2)
                                font.weight: Font.DemiBold
                                color: theme.light ? Qt.darker(theme.accent, 1.30) : theme.accent
                            }
                        }

                        Label {
                            visible: logRow.rowSummary.length > 0
                            Layout.fillWidth: true
                            text: logRow.rowSummary
                            font.pixelSize: Math.max(10, theme.fontSize - 2)
                            lineHeight: 1.5
                            color: (logRow.modelData && logRow.modelData.error) ? theme.danger : theme.muted
                            wrapMode: Text.Wrap
                            maximumLineCount: 2
                            elide: Text.ElideRight
                        }
                    }

                    MouseArea {
                        id: rowMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: logRow.rowUid.length > 0 ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onClicked: {
                            if (logRow.rowUid.length > 0)
                                readingModel.openBook(logRow.rowUid, logRow.rowCh > 0 ? logRow.rowCh : 1)
                        }
                    }
                }
            }

            ColumnLayout {
                anchors.centerIn: parent
                visible: root.displayedLogs.length === 0
                spacing: 6
                Label {
                    text: root.filterCurrentBook ? "当前书籍暂无操作日志" : "还没有伴读操作日志"
                    font.pixelSize: theme.fontSize + 2
                    font.weight: Font.DemiBold
                    color: theme.foreground
                    Layout.alignment: Qt.AlignHCenter
                }
                Label {
                    text: "生成章节小节、三态伴读或使用划词追问后，记录会自动显示在这里。"
                    font.pixelSize: Math.max(10, theme.fontSize - 2)
                    color: theme.muted
                    Layout.alignment: Qt.AlignHCenter
                }
            }
        }
    }
}
