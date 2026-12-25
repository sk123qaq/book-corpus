import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Item {
    id: root

    function stateLabel(st) {
        switch (String(st || "")) {
        case "queued": return "排队"
        case "running": return "在跑"
        case "cancelling": return "停止中"
        case "awaiting_review": return "待确认"
        case "succeeded": return "完成"
        case "failed": return "失败"
        case "cancelled": return "已取消"
        case "orphaned": return "失联"
        default: return String(st || "—")
        }
    }

    function stateVariant(st) {
        if (st === "succeeded") return "ok"
        if (st === "failed" || st === "orphaned" || st === "cancelled") return "danger"
        if (st === "awaiting_review" || st === "running" || st === "queued" || st === "cancelling") return "warn"
        return "neutral"
    }

    function stateDotColor(st) {
        if (st === "succeeded") return theme.light ? "#3aa388" : theme.success
        if (st === "failed" || st === "orphaned" || st === "cancelled") return theme.danger
        if (st === "awaiting_review" || st === "running" || st === "queued" || st === "cancelling") return theme.warning
        return theme.muted
    }

    function kindLabel(k) {
        const m = {
            "import.scan": "识别新书",
            "import.apply": "入库",
            "split.run": "拆章",
            "split.inspect": "查看问题",
            "pdf.triage": "PDF 检测类型",
            "pdf.confirm": "确认处理方式",
            "pdf.run": "PDF 转写",
            "docs.run": "文档转正文",
            "maintain": "系统维护",
            "sync.fts": "全文增量同步",
            "sync.embed": "语义增量同步",
            "sync.reconcile": "偏差增量同步",
            "sync.expand": "主题扩展",
            "embed.compact": "清理无用缓存",
            "manual.rescan": "扫描手工正文",
            "delete.dry-run": "退库预览",
            "delete.apply": "退库"
        }
        return m[String(k || "")] || String(k || "")
    }

    function stepLabel(st) {
        if (st === "ok") return "通过"
        if (st === "fail") return "失败"
        if (st === "running") return "在跑"
        if (st === "pending") return "等待"
        return String(st || "—")
    }

    function fmtTime(raw) {
        if (!raw) return ""
        const s = String(raw).replace("T", " ").replace(/\.\d+/, "").replace(/[+-]\d{2}:\d{2}$/, "").replace(/Z$/, "")
        return s.length > 16 ? s.slice(5, 16) : s
    }

    function friendlyStepName(raw) {
        const s = String(raw || "")
        const m = {
            "sync embed": "同步语义搜索",
            "sync fts": "同步全文搜索",
            "sync meta": "对齐书目与视图",
            "sync expand": "生成章节主题词",
            "audit": "检查书库",
            "verify": "结构检查",
            "catalog": "更新书目总表",
            "db": "更新书目数据库",
            "awards": "刷新奖项入口",
            "doc": "刷新阅读版索引",
            "index": "更新搜索索引"
        }
        return m[s.toLowerCase()] || s
    }

    function friendlyStepDetail(raw) {
        const s = String(raw || "").trim()
        if (!s) return ""
        const rc = /^rc=(-?\d+)$/.exec(s)
        if (rc) return rc[1] === "0" ? "成功" : ("出错（代码 " + rc[1] + "）")
        return s.replace(/\brc=0\b/g, "成功").replace(/\brc=(-?\d+)\b/g, "出错（代码 $1）")
    }

    function jumpToReviewTarget(job) {
        const k = String((job && job.kind) || "")
        if (k.indexOf("pdf") === 0) opsModel.openSection("split", "pdf")
        else if (k.indexOf("docs") === 0) opsModel.openSection("split", "docs")
        else if (k.indexOf("split") === 0) opsModel.openSection("split", "split")
        else if (k.indexOf("import") === 0) opsModel.openSection("import")
        else if (k.indexOf("delete") === 0) opsModel.openSection("ledger", "retire")
        else opsModel.openSection("maintain")
    }

    readonly property var detailJob: (opsModel.selectedJobDetail && opsModel.selectedJobDetail.id) ? opsModel.selectedJobDetail : null
    readonly property string curState: detailJob ? String(detailJob.state || "") : ""
    readonly property bool isActive: curState === "running" || curState === "queued" || curState === "cancelling"

    RowLayout {
        anchors.fill: parent
        spacing: 12

        // Left pane: filters + job list
        GlassCard {
            Layout.preferredWidth: 360
            Layout.fillHeight: true
            cardRadius: 18

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 12
                spacing: 10

                RowLayout {
                    Layout.fillWidth: true; spacing: 8
                    Label {
                        text: "任务与日志"
                        font.pixelSize: theme.fontSize + 1
                        font.weight: Font.Bold
                        color: theme.foreground
                    }
                    GlassChip {
                        text: String(opsModel.filteredJobs.length)
                        variant: "neutral"
                        chipHeight: 20
                    }
                    Item { Layout.fillWidth: true }
                    PillButton {
                        text: "清理"
                        variant: "ghost"
                        compact: true
                        onClicked: opsModel.cleanJobs()
                    }
                }

                Flow {
                    Layout.fillWidth: true
                    spacing: 5
                    Repeater {
                        model: [
                            { key: "", label: "全部" },
                            { key: "running", label: "在跑" },
                            { key: "awaiting_review", label: "待确认" },
                            { key: "succeeded", label: "完成" },
                            { key: "failed", label: "失败" }
                        ]
                        delegate: Rectangle {
                            required property var modelData
                            readonly property bool active: opsModel.jobStateFilter === modelData.key
                            implicitWidth: fLbl.implicitWidth + 18
                            implicitHeight: 26
                            radius: 13
                            color: active
                                   ? theme.accent
                                   : Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.06 : 0.12)
                            Label {
                                id: fLbl
                                anchors.centerIn: parent
                                text: modelData.label
                                font.pixelSize: 11
                                font.weight: active ? Font.DemiBold : Font.Normal
                                color: active ? "#ffffff" : theme.foreground
                            }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: opsModel.jobStateFilter = modelData.key
                            }
                        }
                    }
                }

                ListView {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true
                    spacing: 6
                    model: opsModel.filteredJobs
                    ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                    delegate: Rectangle {
                        required property var modelData
                        readonly property bool selected: opsModel.selectedJobId === String(modelData.id || "")
                        width: ListView.view.width
                        implicitHeight: jCol.implicitHeight + 18
                        radius: 13
                        color: selected
                               ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.15 : 0.24)
                               : (jMa.containsMouse
                                  ? (theme.light ? Qt.rgba(1, 0.992, 0.980, 0.85) : Qt.rgba(theme.surfaceAlt.r, theme.surfaceAlt.g, theme.surfaceAlt.b, 0.72))
                                  : (theme.light ? Qt.rgba(1, 0.992, 0.980, 0.55) : Qt.rgba(theme.surfaceAlt.r, theme.surfaceAlt.g, theme.surfaceAlt.b, 0.40)))
                        border.width: selected ? 1.5 : 1
                        border.color: selected
                                      ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.55)
                                      : Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.06 : 0.12)

                        ColumnLayout {
                            id: jCol
                            anchors.left: parent.left; anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.leftMargin: 12; anchors.rightMargin: 12
                            spacing: 4
                            RowLayout {
                                Layout.fillWidth: true; spacing: 6
                                Rectangle {
                                    width: 7; height: 7; radius: 4
                                    color: root.stateDotColor(modelData.state)
                                }
                                Label {
                                    text: modelData.title || root.kindLabel(modelData.kind)
                                    font.weight: Font.DemiBold
                                    color: theme.foreground
                                    elide: Text.ElideRight
                                    Layout.fillWidth: true
                                }
                            }
                            RowLayout {
                                Layout.fillWidth: true; spacing: 8
                                Label {
                                    text: root.kindLabel(modelData.kind) + " · " + root.stateLabel(modelData.state)
                                    font.pixelSize: 10
                                    color: theme.muted
                                    Layout.fillWidth: true
                                }
                                Label {
                                    text: root.fmtTime(modelData.created)
                                    font.family: "monospace"
                                    font.pixelSize: 10
                                    color: theme.muted
                                }
                            }
                        }

                        MouseArea {
                            id: jMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: opsModel.selectJob(String(modelData.id || ""))
                        }
                    }

                    Label {
                        anchors.centerIn: parent
                        visible: opsModel.filteredJobs.length === 0
                        text: "暂无匹配任务"
                        color: theme.muted
                    }
                }
            }
        }

        // Right pane: job detail, review actions, steps, log tail
        GlassCard {
            Layout.fillWidth: true
            Layout.fillHeight: true
            cardRadius: 18

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 16
                spacing: 12

                Label {
                    visible: !Boolean(root.detailJob)
                    Layout.alignment: Qt.AlignCenter
                    text: "在左侧选择一个任务查看步骤与日志"
                    color: theme.muted
                }

                // Header
                RowLayout {
                    visible: Boolean(root.detailJob)
                    Layout.fillWidth: true
                    spacing: 10
                    ColumnLayout {
                        Layout.fillWidth: true; spacing: 2
                        Label {
                            text: root.detailJob ? (root.detailJob.title || root.kindLabel(root.detailJob.kind)) : ""
                            font.pixelSize: theme.fontSize + 2
                            font.weight: Font.Bold
                            color: theme.foreground
                            elide: Text.ElideRight
                            Layout.fillWidth: true
                        }
                        Label {
                            text: root.detailJob ? (root.detailJob.id + " · " + root.fmtTime(root.detailJob.started)) : ""
                            font.family: "monospace"
                            font.pixelSize: 10
                            color: theme.muted
                        }
                    }
                    GlassChip {
                        text: root.stateLabel(root.curState)
                        variant: root.stateVariant(root.curState)
                        showDot: true
                        chipHeight: 24
                    }
                    PillButton {
                        visible: root.isActive
                        text: "取消"
                        variant: "danger"; compact: true
                        onClicked: opsModel.cancelJob(opsModel.selectedJobId)
                    }
                    PillButton {
                        text: "重跑"
                        variant: "soft"; compact: true
                        onClicked: opsModel.rerunJob(opsModel.selectedJobId)
                    }
                }

                // Awaiting review action strip
                Rectangle {
                    visible: root.curState === "awaiting_review"
                    Layout.fillWidth: true
                    implicitHeight: 46
                    radius: 13
                    color: Qt.rgba(theme.warning.r, theme.warning.g, theme.warning.b, 0.14)
                    border.width: 1
                    border.color: Qt.rgba(theme.warning.r, theme.warning.g, theme.warning.b, 0.40)

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 14; anchors.rightMargin: 12; spacing: 10
                        Label { text: "此任务等待人工确认"; font.weight: Font.DemiBold; color: theme.foreground }
                        Item { Layout.fillWidth: true }
                        PillButton {
                            text: "去复核"
                            variant: "primary"; compact: true
                            onClicked: root.jumpToReviewTarget(root.detailJob)
                        }
                        PillButton {
                            text: "标为已处理"
                            variant: "teal"; compact: true
                            onClicked: opsModel.resolveJob(opsModel.selectedJobId, "resolved", "桌面端已确认")
                        }
                    }
                }

                // Steps table
                Rectangle {
                    visible: Boolean(root.detailJob) && opsModel.selectedJobSteps.length > 0
                    Layout.fillWidth: true
                    Layout.preferredHeight: Math.min(200, 32 + opsModel.selectedJobSteps.length * 36)
                    radius: 13
                    color: "transparent"
                    border.width: 1
                    border.color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.08 : 0.14)
                    clip: true

                    ColumnLayout {
                        anchors.fill: parent; spacing: 0
                        Rectangle {
                            Layout.fillWidth: true; Layout.preferredHeight: 32
                            color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.045 : 0.08)
                            RowLayout {
                                anchors.fill: parent; anchors.leftMargin: 12; anchors.rightMargin: 12; spacing: 8
                                Label { text: "#"; Layout.preferredWidth: 28; Layout.fillWidth: false; font.pixelSize: 10; color: theme.muted }
                                Label { text: "步骤"; Layout.preferredWidth: 160; Layout.fillWidth: false; font.pixelSize: 10; color: theme.muted }
                                Label { text: "状态"; Layout.preferredWidth: 74; Layout.fillWidth: false; font.pixelSize: 10; color: theme.muted }
                                Label { text: "说明"; Layout.preferredWidth: 0; Layout.fillWidth: true; font.pixelSize: 10; color: theme.muted }
                                Label { text: "开始"; Layout.preferredWidth: 96; Layout.fillWidth: false; font.pixelSize: 10; color: theme.muted }
                            }
                        }
                        ListView {
                            Layout.fillWidth: true; Layout.fillHeight: true; clip: true
                            model: opsModel.selectedJobSteps
                            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
                            delegate: Rectangle {
                                required property var modelData
                                width: ListView.view.width; height: 36; color: "transparent"
                                Rectangle { anchors.top: parent.top; anchors.left: parent.left; anchors.right: parent.right; height: 1; color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.06) }
                                RowLayout {
                                    anchors.fill: parent; anchors.leftMargin: 12; anchors.rightMargin: 12; spacing: 8
                                    Label { text: String((Number(modelData.seq) || 0) + 1); Layout.preferredWidth: 28; Layout.fillWidth: false; font.family: "monospace"; font.pixelSize: 11; color: theme.muted }
                                    Label { text: root.friendlyStepName(modelData.name); Layout.preferredWidth: 160; Layout.fillWidth: false; elide: Text.ElideRight; font.weight: Font.Medium; color: theme.foreground }
                                    Item {
                                        Layout.preferredWidth: 74; Layout.fillWidth: false; Layout.fillHeight: true
                                        GlassChip {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: root.stepLabel(modelData.state)
                                            variant: modelData.state === "ok" ? "ok" : (modelData.state === "fail" ? "danger" : "warn")
                                            chipHeight: 19
                                        }
                                    }
                                    Label { text: root.friendlyStepDetail(modelData.detail); Layout.preferredWidth: 0; Layout.fillWidth: true; elide: Text.ElideRight; font.pixelSize: 11; color: theme.muted }
                                    Label { text: root.fmtTime(modelData.started); Layout.preferredWidth: 96; Layout.fillWidth: false; font.family: "monospace"; font.pixelSize: 10; color: theme.muted }
                                }
                            }
                        }
                    }
                }

                // Log tail
                Rectangle {
                    visible: Boolean(root.detailJob)
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    radius: 13
                    color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.04 : 0.10)
                    border.width: 1
                    border.color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.07 : 0.13)

                    ScrollView {
                        anchors.fill: parent
                        anchors.margins: 10
                        clip: true
                        TextArea {
                            readOnly: true
                            selectByMouse: true
                            font.family: "monospace"
                            font.pixelSize: Math.max(10, theme.fontSize - 2)
                            color: theme.foreground
                            text: opsModel.selectedJobLog || "暂无日志输出"
                            background: Item {}
                        }
                    }
                }
            }
        }
    }
}
