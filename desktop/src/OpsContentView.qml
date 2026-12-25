import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Item {
    id: root

    property var ebookPicks: ({})
    property int ebookPickCount: 0
    property var docPicks: ({})
    property int docPickCount: 0
    property var pdfPicks: ({})
    property int pdfPickCount: 0
    property string settleUid: ""
    property string settleRoute: "OCR"
    property string acceptUid: ""
    property string acceptBatch: ""
    property bool acceptIsPdf: false

    function toggleMap(obj, key) {
        const next = Object.assign({}, obj)
        if (next[key]) delete next[key]
        else next[key] = true
        return next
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

    function splitStatusLabel(st) {
        const m = {
            landed: "已入库", replaced: "已替换", accepted: "已通过",
            "skipped-has-md": "已有正文", "staged-green": "已过检未入库",
            staged: "未复核", "staged-review": "待复核", "no-stage": "暂存区空",
            "split-failed": "拆章失败", "convert-failed": "转格式失败", error: "异常",
            pending_review: "待复核"
        }
        return m[st] || st || "—"
    }

    function fmtBytes(n) {
        const v = Number(n || 0)
        if (v >= 1048576) return (v / 1048576).toFixed(1) + " MB"
        if (v >= 1024) return (v / 1024).toFixed(0) + " KB"
        return v > 0 ? (v + " B") : "—"
    }

    function pdfCount(tag) {
        return Number((opsModel.pdfCounts && opsModel.pdfCounts[tag]) || 0)
    }

    function pendingCount(kind) {
        if (kind === "split") return opsModel.pendingEbooks.length
        if (kind === "docs") return opsModel.pendingDocs.length
        if (kind === "pdf") return opsModel.pdfBooks.length > 0 ? opsModel.pdfBooks.length : Number(opsModel.summaryMetrics.pdfsToConvert || 0)
        return opsModel.pendingManual.length
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 12

        RowLayout {
            Layout.fillWidth: true
            spacing: 10
            SegmentedBar {
                currentKey: opsModel.contentSubTab
                itemHeight: 28
                items: [
                    { key: "split", label: "电子书" + (root.pendingCount("split") > 0 ? (" (" + root.pendingCount("split") + ")") : "") },
                    { key: "docs", label: "文档转正文" + (root.pendingCount("docs") > 0 ? (" (" + root.pendingCount("docs") + ")") : "") },
                    { key: "pdf", label: "PDF 检测与存档" + (root.pendingCount("pdf") > 0 ? (" (" + root.pendingCount("pdf") + ")") : "") },
                    { key: "manual", label: "手工格式" + (root.pendingCount("manual") > 0 ? (" (" + root.pendingCount("manual") + ")") : "") }
                ]
                onSelected: function(key) { opsModel.contentSubTab = key }
            }
            Item { Layout.fillWidth: true }
        }

        StackLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            currentIndex: opsModel.contentSubTab === "split" ? 0
                        : (opsModel.contentSubTab === "docs" ? 1
                        : (opsModel.contentSubTab === "pdf" ? 2 : 3))

            // 0: 电子书拆章
            Item {
                Flickable {
                    anchors.fill: parent
                    contentWidth: width
                    contentHeight: spCol.implicitHeight + 28
                    clip: true
                    ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                    ColumnLayout {
                        id: spCol
                        width: Math.min(parent.width, 1140)
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.top: parent.top
                        spacing: 14

                        GlassCard {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 52
                            cardRadius: 16

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 16; anchors.rightMargin: 12; spacing: 9
                                Label { text: "待拆电子书（" + opsModel.pendingEbooks.length + "）"; font.weight: Font.Bold; color: theme.foreground }
                                Item { Layout.fillWidth: true }
                                PillButton {
                                    text: root.ebookPickCount === opsModel.pendingEbooks.length && opsModel.pendingEbooks.length > 0 ? "清空选择" : "全选"
                                    compact: true; variant: "ghost"
                                    enabled: opsModel.pendingEbooks.length > 0
                                    onClicked: {
                                        if (root.ebookPickCount === opsModel.pendingEbooks.length) {
                                            root.ebookPicks = ({}); root.ebookPickCount = 0
                                        } else {
                                            const m = ({})
                                            for (let i = 0; i < opsModel.pendingEbooks.length; i++)
                                                m[opsModel.pendingEbooks[i].uid] = true
                                            root.ebookPicks = m; root.ebookPickCount = opsModel.pendingEbooks.length
                                        }
                                    }
                                }
                                PillButton {
                                    text: "开始拆章 (" + root.ebookPickCount + ")"
                                    compact: true; variant: "primary"
                                    enabled: root.ebookPickCount > 0 && !opsModel.busy
                                    onClicked: {
                                        opsModel.runSplit(Object.keys(root.ebookPicks), false)
                                        root.ebookPicks = ({}); root.ebookPickCount = 0
                                    }
                                }
                            }
                        }

                        GlassCard {
                            Layout.fillWidth: true
                            implicitHeight: opsModel.pendingEbooks.length > 0 ? Math.min(340, 42 + opsModel.pendingEbooks.length * 46) : 130
                            cardRadius: 18

                            ColumnLayout {
                                anchors.fill: parent; spacing: 0
                                Rectangle {
                                    visible: opsModel.pendingEbooks.length > 0
                                    Layout.fillWidth: true; Layout.preferredHeight: 36
                                    color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.045 : 0.08)
                                    RowLayout {
                                        anchors.fill: parent; anchors.leftMargin: 14; anchors.rightMargin: 16; spacing: 10
                                        Item { Layout.preferredWidth: 28; Layout.fillWidth: false }
                                        Label { text: "编号"; Layout.preferredWidth: 70; Layout.fillWidth: false; font.pixelSize: 10; color: theme.muted }
                                        Label { text: "书名"; Layout.preferredWidth: 0; Layout.fillWidth: true; font.pixelSize: 10; color: theme.muted }
                                        Label { text: "格式"; Layout.preferredWidth: 72; Layout.fillWidth: false; font.pixelSize: 10; color: theme.muted }
                                        Label { text: "大小"; Layout.preferredWidth: 90; Layout.fillWidth: false; horizontalAlignment: Text.AlignRight; font.pixelSize: 10; color: theme.muted }
                                    }
                                }
                                ListView {
                                    visible: opsModel.pendingEbooks.length > 0
                                    Layout.fillWidth: true; Layout.fillHeight: true; clip: true
                                    model: opsModel.pendingEbooks
                                    ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
                                    delegate: Rectangle {
                                        required property var modelData
                                        readonly property string uid: String(modelData.uid || "")
                                        width: ListView.view.width; height: 45; color: "transparent"
                                        Rectangle { anchors.top: parent.top; anchors.left: parent.left; anchors.right: parent.right; height: 1; color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.07) }
                                        RowLayout {
                                            anchors.fill: parent; anchors.leftMargin: 14; anchors.rightMargin: 16; spacing: 10
                                            GlassCheckBox {
                                                Layout.preferredWidth: 28; Layout.fillWidth: false
                                                checked: Boolean(root.ebookPicks[uid])
                                                onToggled: {
                                                    root.ebookPicks = root.toggleMap(root.ebookPicks, uid)
                                                    root.ebookPickCount = Object.keys(root.ebookPicks).length
                                                }
                                            }
                                            Label { text: uid; Layout.preferredWidth: 70; Layout.fillWidth: false; font.family: "monospace"; color: theme.light ? Qt.darker(theme.accent, 1.3) : theme.accent }
                                            Label { text: modelData.title || ""; Layout.preferredWidth: 0; Layout.fillWidth: true; font.weight: Font.DemiBold; elide: Text.ElideRight; color: theme.foreground }
                                            Item {
                                                Layout.preferredWidth: 72; Layout.fillWidth: false; Layout.fillHeight: true
                                                GlassChip { anchors.verticalCenter: parent.verticalCenter; text: String(modelData.format || "").toUpperCase(); variant: "accent"; chipHeight: 20 }
                                            }
                                            Label { text: root.fmtBytes(modelData.bytes); Layout.preferredWidth: 90; Layout.fillWidth: false; horizontalAlignment: Text.AlignRight; color: theme.muted; font.pixelSize: 11 }
                                        }
                                    }
                                }
                                Label {
                                    visible: opsModel.pendingEbooks.length === 0
                                    Layout.alignment: Qt.AlignHCenter; Layout.topMargin: 52; Layout.bottomMargin: 52
                                    text: "当前没有待拆的电子书"
                                    color: theme.muted
                                }
                            }
                        }

                        // Batch lookup & review table
                        GlassCard {
                            Layout.fillWidth: true
                            implicitHeight: 96 + (opsModel.splitBooks.length > 0 ? Math.min(320, opsModel.splitBooks.length * 46) : 20)
                            cardRadius: 18

                            ColumnLayout {
                                anchors.fill: parent; spacing: 0
                                RowLayout {
                                    Layout.fillWidth: true
                                    Layout.leftMargin: 16; Layout.rightMargin: 12; Layout.topMargin: 12; Layout.bottomMargin: 10
                                    spacing: 9
                                    Label { text: "拆章历史记录"; font.weight: Font.Bold; color: theme.foreground }
                                    GlassInput {
                                        id: batchField
                                        Layout.preferredWidth: 240
                                        pill: true
                                        iconName: "search"
                                        placeholderText: "输入批次号查看…"
                                        text: opsModel.splitBatch
                                        onAccepted: opsModel.splitBatch = text.trim()
                                    }
                                    PillButton { text: "查看"; compact: true; variant: "soft"; onClicked: opsModel.splitBatch = batchField.text.trim() }
                                    Item { Layout.fillWidth: true }
                                }
                                ListView {
                                    visible: opsModel.splitBooks.length > 0
                                    Layout.fillWidth: true; Layout.fillHeight: true; clip: true
                                    model: opsModel.splitBooks
                                    ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
                                    delegate: Rectangle {
                                        required property var modelData
                                        width: ListView.view.width; height: 46; color: "transparent"
                                        Rectangle { anchors.top: parent.top; anchors.left: parent.left; anchors.right: parent.right; height: 1; color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.07) }
                                        RowLayout {
                                            anchors.fill: parent; anchors.leftMargin: 16; anchors.rightMargin: 14; spacing: 10
                                            Label { text: modelData.uid || ""; Layout.preferredWidth: 70; Layout.fillWidth: false; font.family: "monospace"; color: theme.light ? Qt.darker(theme.accent, 1.3) : theme.accent }
                                            Label { text: modelData.title || ""; Layout.preferredWidth: 0; Layout.fillWidth: true; elide: Text.ElideRight; color: theme.foreground }
                                            GlassChip { text: root.splitStatusLabel(modelData.status); variant: modelData.status === "landed" || modelData.status === "accepted" ? "ok" : "warn"; chipHeight: 20 }
                                            PillButton { text: "查问题"; compact: true; implicitHeight: 25; variant: "ghost"; onClicked: opsModel.inspectSplit(opsModel.splitBatch, modelData.uid || "") }
                                            PillButton { text: "重查"; compact: true; implicitHeight: 25; variant: "soft"; onClicked: opsModel.recheckSplit(opsModel.splitBatch, modelData.uid || "") }
                                            PillButton {
                                                text: "确认通过"; compact: true; implicitHeight: 25; variant: "teal"
                                                onClicked: {
                                                    root.acceptUid = modelData.uid || ""
                                                    root.acceptBatch = opsModel.splitBatch
                                                    root.acceptIsPdf = false
                                                    acceptReasonInput.text = ""
                                                    acceptDialog.open()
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

            // 1: 文档转正文
            Item {
                Flickable {
                    anchors.fill: parent
                    contentWidth: width
                    contentHeight: dcCol.implicitHeight + 28
                    clip: true
                    ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                    ColumnLayout {
                        id: dcCol
                        width: Math.min(parent.width, 1140)
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.top: parent.top
                        spacing: 14

                        GlassCard {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 52
                            cardRadius: 16
                            RowLayout {
                                anchors.fill: parent; anchors.leftMargin: 16; anchors.rightMargin: 12; spacing: 9
                                Label { text: "待转文档（" + opsModel.pendingDocs.length + "）"; font.weight: Font.Bold; color: theme.foreground }
                                Item { Layout.fillWidth: true }
                                PillButton {
                                    text: root.docPickCount > 0 ? ("转换选中 (" + root.docPickCount + ")") : "全部转换"
                                    compact: true; variant: "primary"
                                    enabled: !opsModel.busy
                                    onClicked: {
                                        opsModel.runDocs(Object.keys(root.docPicks))
                                        root.docPicks = ({}); root.docPickCount = 0
                                    }
                                }
                            }
                        }

                        GlassCard {
                            Layout.fillWidth: true
                            implicitHeight: opsModel.pendingDocs.length > 0 ? Math.min(320, 42 + opsModel.pendingDocs.length * 46) : 130
                            cardRadius: 18
                            ColumnLayout {
                                anchors.fill: parent; spacing: 0
                                ListView {
                                    visible: opsModel.pendingDocs.length > 0
                                    Layout.fillWidth: true; Layout.fillHeight: true; clip: true
                                    model: opsModel.pendingDocs
                                    ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
                                    delegate: Rectangle {
                                        required property var modelData
                                        readonly property string uid: String(modelData.uid || "")
                                        width: ListView.view.width; height: 45; color: "transparent"
                                        Rectangle { anchors.top: parent.top; anchors.left: parent.left; anchors.right: parent.right; height: 1; color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.07) }
                                        RowLayout {
                                            anchors.fill: parent; anchors.leftMargin: 14; anchors.rightMargin: 16; spacing: 10
                                            GlassCheckBox {
                                                Layout.preferredWidth: 28; Layout.fillWidth: false
                                                checked: Boolean(root.docPicks[uid])
                                                onToggled: {
                                                    root.docPicks = root.toggleMap(root.docPicks, uid)
                                                    root.docPickCount = Object.keys(root.docPicks).length
                                                }
                                            }
                                            Label { text: uid; Layout.preferredWidth: 70; Layout.fillWidth: false; font.family: "monospace"; color: theme.light ? Qt.darker(theme.accent, 1.3) : theme.accent }
                                            Label { text: modelData.title || ""; Layout.preferredWidth: 0; Layout.fillWidth: true; font.weight: Font.DemiBold; elide: Text.ElideRight; color: theme.foreground }
                                            GlassChip { text: String(modelData.format || "").toUpperCase(); variant: "accent"; chipHeight: 20 }
                                            Label { text: root.fmtBytes(modelData.bytes); Layout.preferredWidth: 90; Layout.fillWidth: false; horizontalAlignment: Text.AlignRight; color: theme.muted }
                                        }
                                    }
                                }
                                Label {
                                    visible: opsModel.pendingDocs.length === 0
                                    Layout.alignment: Qt.AlignHCenter; Layout.topMargin: 52; Layout.bottomMargin: 52
                                    text: "当前没有待转文档"
                                    color: theme.muted
                                }
                            }
                        }

                        // Latest docs conversion report
                        GlassCard {
                            id: docsReportCard
                            readonly property var rep: (opsModel.docsReport && opsModel.docsReport.report) || null
                            readonly property var sum: (rep && rep.summary) || ({})
                            readonly property var items: (rep && rep.items && rep.items.length !== undefined) ? rep.items : []
                            readonly property int doneCount: Number(sum.done !== undefined ? sum.done : (sum.ok || 0))
                            Layout.fillWidth: true
                            Layout.preferredHeight: rep ? Math.min(340, 68 + items.length * 42) : 96
                            cardRadius: 18

                            ColumnLayout {
                                anchors.fill: parent; spacing: 0
                                RowLayout {
                                    Layout.fillWidth: true; Layout.margins: 16; spacing: 10
                                    Label { text: "最近文档转换记录"; font.weight: Font.Bold; color: theme.foreground }
                                    GlassChip { visible: Boolean(docsReportCard.rep); text: "共 " + (docsReportCard.sum.total || 0); variant: "neutral"; chipHeight: 20 }
                                    GlassChip { visible: docsReportCard.doneCount > 0; text: "完成 " + docsReportCard.doneCount; variant: "ok"; chipHeight: 20 }
                                    GlassChip { visible: Number(docsReportCard.sum.skipped || 0) > 0; text: "跳过 " + (docsReportCard.sum.skipped || 0); variant: "warn"; chipHeight: 20 }
                                    GlassChip { visible: Number(docsReportCard.sum.failed || 0) > 0; text: "失败 " + (docsReportCard.sum.failed || 0); variant: "danger"; chipHeight: 20 }
                                    Item { Layout.fillWidth: true }
                                }
                                ListView {
                                    visible: docsReportCard.items.length > 0
                                    Layout.fillWidth: true; Layout.fillHeight: true; clip: true
                                    model: docsReportCard.items
                                    ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
                                    delegate: Rectangle {
                                        required property var modelData
                                        readonly property bool isDone: modelData.status === "done" || Boolean(modelData.ok)
                                        readonly property bool isSkipped: modelData.status === "skipped"
                                        width: ListView.view.width; height: 42; color: "transparent"
                                        Rectangle { anchors.top: parent.top; anchors.left: parent.left; anchors.right: parent.right; height: 1; color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.07) }
                                        RowLayout {
                                            anchors.fill: parent; anchors.leftMargin: 16; anchors.rightMargin: 16; spacing: 10
                                            Label { text: modelData.uid || ""; Layout.preferredWidth: 70; Layout.fillWidth: false; font.family: "monospace"; color: theme.light ? Qt.darker(theme.accent, 1.3) : theme.accent }
                                            Label { text: modelData.title || modelData.file || ""; Layout.preferredWidth: 0; Layout.fillWidth: true; elide: Text.ElideRight; color: theme.foreground }
                                            GlassChip {
                                                visible: Boolean(modelData.format)
                                                text: String(modelData.format || "").toUpperCase()
                                                variant: "neutral"; chipHeight: 20
                                            }
                                            GlassChip {
                                                text: isDone ? "完成" : (isSkipped ? "跳过" : "失败")
                                                variant: isDone ? "ok" : (isSkipped ? "warn" : "danger")
                                                chipHeight: 20
                                            }
                                        }
                                    }
                                }
                                Label {
                                    visible: !docsReportCard.rep
                                    Layout.alignment: Qt.AlignHCenter; Layout.bottomMargin: 24
                                    text: "还没有文档转换记录"
                                    color: theme.muted
                                }
                            }
                        }
                    }
                }
            }

            // 2: PDF 分诊与清单（含存档·图册 / 存档·非中英文，存档页 #2）
            Item {
                ColumnLayout {
                    anchors.fill: parent
                    spacing: 12

                    // 4-card disposition strip + quota bar
                    GlassCard {
                        id: pdfStripCard
                        Layout.fillWidth: true
                        implicitHeight: pdfStripCol.implicitHeight + 28
                        cardRadius: 18

                        readonly property int used: Number((opsModel.pdfToday && opsModel.pdfToday.used) || 0)
                        readonly property int cap: Math.max(1, Number((opsModel.pdfToday && opsModel.pdfToday.cap) || 20000))

                        ColumnLayout {
                            id: pdfStripCol
                            anchors.left: parent.left; anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.leftMargin: 16; anchors.rightMargin: 16
                            spacing: 10

                            RowLayout {
                                Layout.fillWidth: true; spacing: 10
                                Label { text: "PDF 状态与存档筛选"; font.weight: Font.Bold; color: theme.foreground }
                                Item { Layout.fillWidth: true }
                                Label {
                                    text: "今日额度 " + pdfStripCard.used + " / " + pdfStripCard.cap + " 页"
                                    font.pixelSize: Math.max(10, theme.fontSize - 2)
                                    color: theme.muted
                                }
                                PillButton {
                                    text: "批量检测待检测"
                                    compact: true; variant: "soft"
                                    enabled: root.pdfCount("untriaged") > 0 && !opsModel.busy
                                    onClicked: opsModel.triagePdfBatch()
                                }
                            }

                            GridLayout {
                                Layout.fillWidth: true
                                columns: 4
                                columnSpacing: 10
                                rowSpacing: 10

                                Repeater {
                                    model: [
                                        { key: "convert", label: "可转", variant: "ok" },
                                        { key: "untriaged", label: "待检测", variant: "warn" },
                                        { key: "gallery", label: "存档·图册", variant: "neutral" },
                                        { key: "ja", label: "存档·非中英文", variant: "neutral" }
                                    ]
                                    delegate: Rectangle {
                                        required property var modelData
                                        readonly property bool active: opsModel.pdfFilterTag === modelData.key
                                        Layout.fillWidth: true
                                        implicitHeight: 58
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
                                                font.pixelSize: theme.fontSize + 5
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

                            Rectangle {
                                Layout.fillWidth: true; Layout.preferredHeight: 6; radius: 3
                                color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.09)
                                Rectangle {
                                    anchors.left: parent.left; anchors.top: parent.top; anchors.bottom: parent.bottom
                                    width: parent.width * Math.min(1, pdfStripCard.used / pdfStripCard.cap)
                                    radius: 3
                                    color: theme.accent
                                }
                            }
                        }
                    }

                    // Filter & batch action bar
                    GlassCard {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 50
                        cardRadius: 16

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 12; anchors.rightMargin: 12; spacing: 8

                            GlassInput {
                                Layout.preferredWidth: 232
                                pill: true
                                fieldHeight: 32
                                iconName: "search"
                                placeholderText: "搜编号或书名…"
                                text: opsModel.pdfQuery
                                onTextEdited: function(v) { opsModel.pdfQuery = v }
                            }

                            GlassComboBox {
                                implicitWidth: 128
                                model: ["all", "convert", "untriaged", "gallery", "ja"]
                                labelFunc: function(v) { return v === "all" ? "全部状态" : root.dispLabel(v) }
                                displayText: currentText === "all" ? "全部状态" : root.dispLabel(currentText)
                                currentIndex: Math.max(0, model.indexOf(opsModel.pdfFilterTag))
                                onActivated: opsModel.pdfFilterTag = currentText
                            }

                            GlassComboBox {
                                implicitWidth: 120
                                model: ["all", "todo", "running", "failed", "staged", "deferred"]
                                labelFunc: function(v) { return v === "all" ? "全部进度" : root.progLabel(v) }
                                displayText: currentText === "all" ? "全部进度" : root.progLabel(currentText)
                                currentIndex: Math.max(0, model.indexOf(opsModel.pdfFilterProgress))
                                onActivated: opsModel.pdfFilterProgress = currentText
                            }

                            GlassComboBox {
                                implicitWidth: 132
                                model: ["pages", "pages-asc", "uid"]
                                labelFunc: function(v) { return v === "pages" ? "页数多到少" : (v === "pages-asc" ? "页数少到多" : "按编号") }
                                displayText: currentText === "pages" ? "页数多到少" : (currentText === "pages-asc" ? "页数少到多" : "按编号")
                                currentIndex: Math.max(0, model.indexOf(opsModel.pdfSort))
                                onActivated: opsModel.pdfSort = currentText
                            }

                            Label { text: opsModel.filteredPdfBooks.length + " 本"; font.pixelSize: Math.max(10, theme.fontSize - 2); color: theme.muted }
                            Item { Layout.fillWidth: true }

                            PillButton {
                                text: "开始转写选中 (" + root.pdfPickCount + ")"
                                compact: true; variant: "primary"
                                enabled: root.pdfPickCount > 0 && !opsModel.busy
                                onClicked: {
                                    opsModel.runPdf(Object.keys(root.pdfPicks))
                                    root.pdfPicks = ({}); root.pdfPickCount = 0
                                }
                            }
                        }
                    }

                    // PDF list table
                    GlassCard {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        cardRadius: 18

                        ColumnLayout {
                            anchors.fill: parent; spacing: 0

                            Rectangle {
                                Layout.fillWidth: true; Layout.preferredHeight: 36
                                color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.045 : 0.08)
                                RowLayout {
                                    anchors.fill: parent; anchors.leftMargin: 12; anchors.rightMargin: 14; spacing: 8
                                    Item { Layout.preferredWidth: 28; Layout.fillWidth: false }
                                    Label { text: "编号"; Layout.preferredWidth: 66; Layout.fillWidth: false; font.pixelSize: 10; color: theme.muted }
                                    Label { text: "书名"; Layout.preferredWidth: 0; Layout.fillWidth: true; font.pixelSize: 10; color: theme.muted }
                                    Label { text: "页数"; Layout.preferredWidth: 56; Layout.fillWidth: false; font.pixelSize: 10; color: theme.muted }
                                    Label { text: "处置"; Layout.preferredWidth: 104; Layout.fillWidth: false; font.pixelSize: 10; color: theme.muted }
                                    Label { text: "进度"; Layout.preferredWidth: 72; Layout.fillWidth: false; font.pixelSize: 10; color: theme.muted }
                                    Label { text: "操作"; Layout.preferredWidth: 128; Layout.fillWidth: false; horizontalAlignment: Text.AlignRight; font.pixelSize: 10; color: theme.muted }
                                }
                            }

                            ListView {
                                visible: opsModel.filteredPdfBooks.length > 0
                                Layout.fillWidth: true; Layout.fillHeight: true; clip: true
                                model: opsModel.filteredPdfBooks
                                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                                delegate: Rectangle {
                                    required property var modelData
                                    readonly property string uid: String(modelData.uid || "")
                                    readonly property bool picked: Boolean(root.pdfPicks[uid])
                                    width: ListView.view.width; height: 48
                                    color: picked ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.11) : "transparent"
                                    Rectangle { anchors.top: parent.top; anchors.left: parent.left; anchors.right: parent.right; height: 1; color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.07) }
                                    RowLayout {
                                        anchors.fill: parent; anchors.leftMargin: 12; anchors.rightMargin: 14; spacing: 8
                                        GlassCheckBox {
                                            Layout.preferredWidth: 28; Layout.fillWidth: false
                                            checked: picked
                                            onToggled: {
                                                root.pdfPicks = root.toggleMap(root.pdfPicks, uid)
                                                root.pdfPickCount = Object.keys(root.pdfPicks).length
                                            }
                                        }
                                        Label { text: uid; Layout.preferredWidth: 66; Layout.fillWidth: false; font.family: "monospace"; font.pixelSize: 11; color: theme.light ? Qt.darker(theme.accent, 1.3) : theme.accent }
                                        Label {
                                            text: (modelData.title || uid) + (modelData.why ? (" · " + modelData.why) : "")
                                            Layout.preferredWidth: 0; Layout.fillWidth: true
                                            font.weight: Font.DemiBold; elide: Text.ElideRight; color: theme.foreground
                                        }
                                        Label { text: modelData.pages ? String(modelData.pages) : "—"; Layout.preferredWidth: 56; Layout.fillWidth: false; color: theme.muted; font.pixelSize: 11 }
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
                                            Layout.preferredWidth: 72; Layout.fillWidth: false; Layout.fillHeight: true
                                            GlassChip {
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: root.progLabel(modelData.progress)
                                                variant: root.progVariant(modelData.progress)
                                                chipHeight: 20
                                            }
                                        }
                                        Row {
                                            Layout.preferredWidth: 128; Layout.fillWidth: false; layoutDirection: Qt.RightToLeft; spacing: 5
                                            PillButton {
                                                text: "改处置"; compact: true; implicitHeight: 25; horizontalPadding: 9; fontSize: 10; variant: "teal"
                                                onClicked: {
                                                    root.settleUid = uid
                                                    root.settleRoute = modelData.route || (modelData.disposition === "gallery" ? "不转-记图册" : (modelData.disposition === "ja" ? "日文暂缓" : "OCR"))
                                                    settleDialog.open()
                                                }
                                            }
                                            PillButton {
                                                text: "检测类型"; compact: true; implicitHeight: 25; horizontalPadding: 9; fontSize: 10; variant: "soft"
                                                onClicked: {
                                                    opsModel.fetchPdfTriageInfo(uid)
                                                    triageDialog.open()
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            Label {
                                visible: opsModel.filteredPdfBooks.length === 0
                                Layout.alignment: Qt.AlignHCenter; Layout.topMargin: 60
                                text: "当前筛选下没有 PDF"
                                color: theme.muted
                            }
                            Item { visible: opsModel.filteredPdfBooks.length === 0; Layout.fillHeight: true }
                        }
                    }
                }
            }

            // 3: 手工格式
            Item {
                ColumnLayout {
                    anchors.fill: parent; spacing: 12
                    GlassCard {
                        Layout.fillWidth: true; Layout.preferredHeight: 52; cardRadius: 16
                        RowLayout {
                            anchors.fill: parent; anchors.leftMargin: 16; anchors.rightMargin: 12; spacing: 10
                            Label { text: "手工格式书目（" + opsModel.pendingManual.length + "）"; font.weight: Font.Bold; color: theme.foreground }
                            Item { Layout.fillWidth: true }
                            PillButton { text: "重新检查文件"; compact: true; variant: "primary"; enabled: !opsModel.busy; onClicked: opsModel.rescanManual() }
                        }
                    }
                    GlassCard {
                        Layout.fillWidth: true; Layout.fillHeight: true; cardRadius: 18
                        ColumnLayout {
                            anchors.fill: parent; spacing: 0
                            ListView {
                                visible: opsModel.pendingManual.length > 0
                                Layout.fillWidth: true; Layout.fillHeight: true; clip: true
                                model: opsModel.pendingManual
                                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
                                delegate: Rectangle {
                                    required property var modelData
                                    width: ListView.view.width; height: 46; color: "transparent"
                                    Rectangle { anchors.top: parent.top; anchors.left: parent.left; anchors.right: parent.right; height: 1; color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.07) }
                                    RowLayout {
                                        anchors.fill: parent; anchors.leftMargin: 16; anchors.rightMargin: 16; spacing: 10
                                        Label { text: modelData.uid || ""; Layout.preferredWidth: 70; Layout.fillWidth: false; font.family: "monospace"; color: theme.light ? Qt.darker(theme.accent, 1.3) : theme.accent }
                                        Label { text: modelData.title || ""; Layout.preferredWidth: 0; Layout.fillWidth: true; font.weight: Font.DemiBold; elide: Text.ElideRight; color: theme.foreground }
                                        GlassChip { text: String(modelData.format || "未知").toUpperCase(); variant: "neutral"; chipHeight: 20 }
                                        Label { text: "待放回章节正文"; color: theme.muted; font.pixelSize: 11 }
                                    }
                                }
                            }
                            Label {
                                visible: opsModel.pendingManual.length === 0
                                Layout.alignment: Qt.AlignHCenter; Layout.topMargin: 80
                                text: "没有需要手工处理的书目"
                                color: theme.muted
                            }
                            Item { visible: opsModel.pendingManual.length === 0; Layout.fillHeight: true }
                        }
                    }
                }
            }
        }
    }

    // Settle PDF route dialog
    GlassDialog {
        id: settleDialog
        width: 420
        dialogTitle: "修改处理方式"
        badgeText: root.settleUid
        badgeVariant: "accent"

        bodyContent: ColumnLayout {
            anchors.left: parent.left; anchors.right: parent.right
            anchors.leftMargin: 22; anchors.rightMargin: 22
            anchors.topMargin: 4; anchors.bottomMargin: 18
            spacing: 10
            Label { text: "处理方式"; font.pixelSize: Math.max(10, theme.fontSize - 2); font.weight: Font.Medium; color: theme.muted; Layout.leftMargin: 2 }
            GlassComboBox {
                id: settleCombo
                Layout.fillWidth: true
                pill: false
                model: ["OCR", "本地抽文本", "不转-记图册", "日文暂缓"]
                labelFunc: function(v) { return root.routeLabel(v) }
                displayText: root.routeLabel(currentText)
                currentIndex: Math.max(0, model.indexOf(root.settleRoute))
            }
            Item { Layout.preferredHeight: 6 }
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

    // Triage info dialog
    GlassDialog {
        id: triageDialog
        width: 460
        dialogTitle: "PDF 检测结果"
        badgeText: String(opsModel.pdfTriageInfo.uid || "")
        badgeVariant: "accent"

        bodyContent: ColumnLayout {
            anchors.left: parent.left; anchors.right: parent.right
            anchors.leftMargin: 22; anchors.rightMargin: 22
            anchors.topMargin: 4; anchors.bottomMargin: 18
            spacing: 10
            Label {
                readonly property var res: opsModel.pdfTriageInfo.result || null
                text: res ? ("建议：" + root.routeLabel(res.route || "") + (res.reason ? ("\n说明：" + res.reason) : ""))
                          : "还没有检测结果"
                wrapMode: Text.Wrap; color: theme.foreground; Layout.fillWidth: true
            }
            Item { Layout.preferredHeight: 4 }
        }

        footerContent: [
            Item { Layout.fillWidth: true },
            PillButton {
                text: "重新检测"; variant: "soft"
                enabled: Boolean(opsModel.pdfTriageInfo.uid)
                onClicked: { opsModel.triagePdf(String(opsModel.pdfTriageInfo.uid || "")); triageDialog.close() }
            },
            PillButton { text: "关闭"; variant: "primary"; onClicked: triageDialog.close() }
        ]
    }

    // Accept staged book dialog
    GlassDialog {
        id: acceptDialog
        width: 440
        dialogTitle: "确认入库"
        badgeText: root.acceptUid
        badgeVariant: "accent"

        bodyContent: ColumnLayout {
            anchors.left: parent.left; anchors.right: parent.right
            anchors.leftMargin: 22; anchors.rightMargin: 22
            anchors.topMargin: 4; anchors.bottomMargin: 18
            spacing: 12
            GlassInput {
                id: acceptReasonInput
                Layout.fillWidth: true
                label: "通过原因"
                placeholderText: "填写通过原因…"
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
                    if (root.acceptIsPdf) opsModel.acceptPdf(root.acceptBatch, root.acceptUid, acceptReasonInput.text.trim())
                    else opsModel.acceptSplit(root.acceptBatch, root.acceptUid, acceptReasonInput.text.trim())
                    acceptDialog.close()
                }
            }
        ]
    }
}
