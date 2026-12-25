import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Item {
    id: root

    property bool reconcileCatalog: false
    property bool reconcileDoc: false
    property bool issuesOpen: false
    property bool advOpen: false
    property bool stepsOpen: false
    property var selectedSteps: ({ db: true, index: true, awards: true, audit: true, verify: true, catalog: true, doc: false })
    property string pendingAdvOp: ""
    property string pendingAdvLabel: ""
    property string pendingAdvNote: ""

    readonly property var st: {
        const d = opsModel.statusData || ({})
        return d.status ? d.status : d
    }
    readonly property var delta: (st && st.sync_delta) ? st.sync_delta : null
    readonly property var fts: (delta && delta.fts) ? delta.fts : ({ added: [], modified: [], removed: [], drift_count: 0 })
    readonly property var emb: (delta && delta.embed) ? delta.embed : ({ initialized: false, engine_ready: false, added: [], modified: [], orphan: [], chunks: 0, garbage: 0, garbage_ratio: 0, compact_recommended: false })
    readonly property var exp: (delta && delta.expand) ? delta.expand : ({ covered_books: 0, uncovered_books: 0 })
    readonly property var meta: (delta && delta.meta) ? delta.meta : ({ ledger_stale: false, catalog_missing: false, views_missing: false })
    readonly property var lib: (st && st.library) ? st.library : ({})
    readonly property var idx: (st && st.index) ? st.index : ({})
    readonly property var views: (st && st.views) ? st.views : ({})
    readonly property var audit: (st && st.audit) ? st.audit : ({})
    readonly property var ledger: (st && st.ledger) ? st.ledger : ({})
    readonly property var catalog: (st && st.catalog) ? st.catalog : ({})

    readonly property var ftsUids: {
        const out = []
        const add = fts.added || [], mod = fts.modified || [], rem = fts.removed || []
        for (let i = 0; i < add.length; i++) out.push("+" + add[i])
        for (let i = 0; i < mod.length; i++) out.push("~" + mod[i])
        for (let i = 0; i < rem.length; i++) out.push("-" + rem[i])
        return out
    }
    readonly property var embUids: {
        const out = []
        const add = emb.added || [], mod = emb.modified || [], orp = emb.orphan || []
        for (let i = 0; i < add.length; i++) out.push("+" + add[i])
        for (let i = 0; i < mod.length; i++) out.push("~" + mod[i])
        for (let i = 0; i < orp.length; i++) out.push("-" + orp[i])
        return out
    }
    readonly property int embDrift: embUids.length
    readonly property bool hasDrift: delta ? Boolean(delta.has_drift) : (ftsUids.length > 0 || Boolean(ledger.stale))
    readonly property int garbagePct: Math.round((Number(emb.garbage_ratio) || 0) * 100)

    function friendlyAuditText(raw) {
        let s = String(raw || "").trim()
        if (!s) return ""
        // Hide internal repo-doc maintenance notices from desktop users
        if (s.indexOf("doc_numbers.py") >= 0 || s.indexOf("数字块") >= 0)
            return ""
        // expand 未覆盖 N 章（空正文章 A，待扩 B）；--deep 才区分
        let m = /expand\s*未覆盖\s*(\d+)\s*章(?:（空正文章\s*(\d+)，待扩\s*(\d+)）)?/.exec(s)
        if (m) {
            const total = Number(m[1])
            const stub = m[2] !== undefined ? Number(m[2]) : -1
            const pending = m[3] !== undefined ? Number(m[3]) : -1
            if (stub >= 0 && pending >= 0) {
                return stub > 0
                       ? ("还有 " + pending + " 章未生成主题词（另有 " + stub + " 章为空白或图片页，可忽略）")
                       : ("还有 " + pending + " 章未生成主题词")
            }
            return "还有 " + total + " 章未生成主题词"
        }
        m = /expand\s*指向不存在的章\s*(\d+)/.exec(s)
        if (m) return "有 " + m[1] + " 条主题词对应的章节已不存在，建议重新同步"
        if (s.indexOf("expand_fts") >= 0 && s.indexOf("不等") >= 0)
            return "主题词的搜索索引不一致，建议重新同步"
        if (s.indexOf("没有 build/检索/index.db") >= 0)
            return "还没有生成搜索索引"
        if (s.indexOf("index.db 落后库") >= 0)
            return "搜索索引比书库旧，建议点击「立即同步更新」"
        m = /book\.json\s*读不了/.exec(s)
        if (m) return "有书的信息文件无法读取"
        m = /分类表\s*uid\s*重复\s*(\d+)/.exec(s)
        if (m) return "分类表中有 " + m[1] + " 个重复书号"
        m = /uid\s*重复/.exec(s)
        if (m) return "有重复的书号"
        m = /主源文件缺失\s*(\d+)/.exec(s)
        if (m) return "缺少原始电子书文件 " + m[1] + " 本"
        m = /空\s*md（0\s*章）(\d+)\s*本/.exec(s)
        if (m) return "有 " + m[1] + " 本书还没有提取出正文"
        m = /缺\s*README\s*的\s*md\s*(\d+)\s*本/.exec(s)
        if (m) return "有 " + m[1] + " 本书缺少目录说明"
        if (s.indexOf("章节数不一致") >= 0)
            return "记录的章节数与本地文件不一致"
        m = /视图软链\s*\d+\s*条，断链\s*(\d+)/.exec(s)
        if (m) return "奖项或主题浏览入口有 " + m[1] + " 个已失效"
        return s.replace(/；?\s*--deep\s*才区分/g, "")
                .replace(/\bexpand_fts\b/g, "主题词索引")
                .replace(/\bexpand\b/g, "主题词")
                .replace(/\bindex\.db\b/g, "搜索索引")
                .replace(/\bbook\.json\b/g, "书目信息文件")
                .replace(/\bderived\b/g, "记录数据")
                .replace(/\buid\b/gi, "书号")
                .replace(/\bmd\b/g, "正文")
                .replace(/\bREADME\b/g, "目录说明")
                .replace(/软链/g, "入口")
    }

    readonly property var auditRows: {
        const out = []
        const probs = (st && st.problems && st.problems.length !== undefined) ? st.problems : []
        for (let i = 0; i < probs.length; i++) {
            const clean = friendlyAuditText(probs[i])
            if (clean) out.push({ level: "fail", text: clean })
        }
        const items = (audit && audit.items && audit.items.length !== undefined) ? audit.items : []
        for (let i = 0; i < items.length; i++) {
            const raw = String(items[i])
            if (raw.startsWith("…")) {
                out.push({ level: "note", text: raw })
                continue
            }
            const m = /^\s*(fail|warn)\s*[:：]?\s*(.*)$/i.exec(raw)
            const body = friendlyAuditText(m ? m[2] : raw)
            if (body) out.push({ level: m ? m[1].toLowerCase() : "warn", text: body })
        }
        return out
    }

    readonly property var stepDefs: [
        { key: "index", title: "更新检索索引" },
        { key: "awards", title: "刷新奖项入口" },
        { key: "audit", title: "体检" },
        { key: "verify", title: "结构验收" },
        { key: "catalog", title: "更新书目总表" },
        { key: "db", title: "重建书目数据库" },
        { key: "doc", title: "重出阅读版页面" }
    ]

    function fmtTime(raw) {
        if (!raw) return ""
        const s = String(raw).replace("T", " ").replace(/\.\d+/, "").replace(/[+-]\d{2}:\d{2}$/, "").replace(/Z$/, "")
        return s.length > 16 ? s.slice(5, 16) : s
    }

    function cellVariant(cls) {
        if (cls === "ok") return "ok"
        if (cls === "miss") return "danger"
        if (cls === "half") return "warn"
        return "neutral"
    }

    function snapNum(topKey, legacyKey, libKey) {
        if (st && st[topKey] !== undefined && st[topKey] !== null) return Number(st[topKey])
        if (legacyKey && st && st[legacyKey] !== undefined && st[legacyKey] !== null) return Number(st[legacyKey])
        return Number((lib && lib[libKey]) || 0)
    }

    function metaInfo() {
        const books = snapNum("books", "", "books")
        const awards = Number(views.awards || 0)
        const broken = Number(views.broken || 0)
        const unmatched = Number(catalog.unmatched || 0)
        if (!st || (!st.library && st.books === undefined)) return { cls: "miss", word: "未知", note: "缺少书目数据" }
        if (broken > 0) return { cls: "miss", word: "需处理", note: broken + " 条入口失效" }
        if (meta.ledger_stale || ledger.stale) return { cls: "half", word: "需注意", note: "台账有改动待对齐" }
        if (unmatched > 0) return { cls: "half", word: "需注意", note: unmatched + " 条对不上文件" }
        if (meta.views_missing) return { cls: "half", word: "需注意", note: "缺奖项入口" }
        return { cls: "ok", word: "已对齐", note: books + " 本 · " + awards + " 条奖项" }
    }

    function ftsInfo() {
        if (!st || !st.index) return { cls: "miss", word: "未知", note: "索引缺失或读不到" }
        const idxCh = Number(idx.chapters || 0)
        const hasLagRaw = idx.lag_books !== undefined && idx.lag_books !== null
        const lagRaw = hasLagRaw ? Number(idx.lag_books) : (snapNum("books_readable", "md_indexable", "readable") - Number(idx.books || 0))
        const lagBk = Math.max(0, lagRaw)
        const extraBk = Math.max(0, -lagRaw)
        const lagChRaw = (idx.lag_chapters !== undefined && idx.lag_chapters !== null)
                         ? Number(idx.lag_chapters)
                         : (snapNum("stats_chapters", "md_chapters", "chapters") - idxCh)
        const lagCh = Math.max(0, lagChRaw)
        const extraCh = Math.max(0, -lagChRaw)
        if (lagBk > 0 || lagCh > 0)
            return { cls: "half", word: "需注意", note: "落后 " + lagBk + " 本" + (lagCh ? " · " + lagCh + " 章" : "") }
        if (extraBk > 0 || extraCh > 0)
            return { cls: "half", word: "需重建", note: "多出 " + extraBk + " 本" + (extraCh ? " · " + extraCh + " 章" : "") }
        if (ftsUids.length > 0)
            return { cls: "half", word: "待增量 " + ftsUids.length + " 本", note: idxCh + " 章" }
        return { cls: "ok", word: "已同步", note: idxCh + " 章无滞后" }
    }

    function embInfo() {
        if (!emb.initialized) {
            if (emb.engine_ready)
                return { cls: "half", word: "未首次构建", note: "可展开下方启动" }
            return { cls: "out", word: "未启用", note: "未配置本地向量引擎" }
        }
        const chunks = Number(emb.chunks || 0)
        const garbage = Number(emb.garbage || 0)
        const note = !emb.engine_ready
                     ? (chunks + " 条（未连接本地引擎）")
                     : (chunks + " 条 · " + (garbage ? (garbage + " 条无用缓存（" + garbagePct + "%）") : "无需清理"))
        if (embDrift > 0) return { cls: "half", word: "待处理 " + embDrift + " 本", note: note }
        if (emb.compact_recommended) return { cls: "half", word: "建议压缩", note: note }
        return { cls: "ok", word: "已同步", note: note }
    }

    function auditInfo() {
        const ran = audit && audit.ran !== false && Boolean(audit.at)
        const stale = Boolean(audit && audit.stale)
        const fail = Number((audit && audit.fail) || 0)
        const warn = Number((audit && audit.warn) || 0)
        if (!ran) return { cls: "miss", word: "未运行", note: "还没有体检记录" }
        if (stale) return { cls: "half", word: "已过期", note: "库或索引比体检新" }
        if (fail > 0) return { cls: "miss", word: "需处理", note: fail + " 项失败" }
        if (warn > 0) return { cls: "half", word: warn + " 条提醒", note: "核心结构通过" }
        return { cls: "ok", word: "正常", note: "全部通过" }
    }

    function confirmAdv(op, label, note) {
        pendingAdvOp = op
        pendingAdvLabel = label
        pendingAdvNote = note
        advConfirmDialog.open()
    }

    function toggleStep(key, checked) {
        const copy = Object.assign({}, selectedSteps)
        copy[key] = checked
        selectedSteps = copy
    }

    function runSelectedSteps() {
        const out = []
        for (let i = 0; i < stepDefs.length; i++) {
            const k = stepDefs[i].key
            if (selectedSteps[k]) out.push(k)
        }
        opsModel.runMaintainSteps(out)
    }

    Flickable {
        anchors.fill: parent
        contentWidth: width
        contentHeight: mainCol.implicitHeight + 28
        clip: true
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        ColumnLayout {
            id: mainCol
            width: Math.min(parent.width, 1140)
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: parent.top
            spacing: 14

            // 1. 同步健康总览 + 4-cell strip
            GlassCard {
                Layout.fillWidth: true
                implicitHeight: healthCol.implicitHeight + 32
                cardRadius: 18

                ColumnLayout {
                    id: healthCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.leftMargin: 18
                    anchors.rightMargin: 18
                    spacing: 14

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 12

                        Label {
                            text: "同步健康总览"
                            font.pixelSize: theme.fontSize + 2
                            font.weight: Font.Bold
                            color: theme.foreground
                        }
                        Item { Layout.fillWidth: true }
                        PillButton {
                            text: root.hasDrift ? "立即同步更新" : "检查并同步"
                            variant: "primary"
                            compact: true
                            enabled: !opsModel.busy
                            onClicked: {
                                const steps = ["meta", "fts", "embed", "audit"]
                                if (root.reconcileCatalog) steps.push("catalog")
                                if (root.reconcileDoc) steps.push("doc")
                                opsModel.runSyncReconcile(steps)
                            }
                        }
                    }

                    GridLayout {
                        Layout.fillWidth: true
                        columns: width < 720 ? 2 : 4
                        columnSpacing: 10
                        rowSpacing: 10

                        Repeater {
                            model: [
                                { title: "书目与视图", info: root.metaInfo() },
                                { title: "全文检索", info: root.ftsInfo() },
                                { title: "语义检索", info: root.embInfo() },
                                { title: "体检状态", info: root.auditInfo() }
                            ]
                            delegate: Rectangle {
                                required property var modelData
                                readonly property var inf: modelData.info
                                Layout.fillWidth: true
                                implicitHeight: cellCol.implicitHeight + 22
                                radius: 14
                                color: theme.light ? Qt.rgba(1, 0.992, 0.980, 0.70) : Qt.rgba(theme.surfaceAlt.r, theme.surfaceAlt.g, theme.surfaceAlt.b, 0.52)
                                border.width: 1
                                border.color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.08 : 0.14)

                                ColumnLayout {
                                    id: cellCol
                                    anchors.left: parent.left; anchors.right: parent.right
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.leftMargin: 13; anchors.rightMargin: 13
                                    spacing: 5
                                    RowLayout {
                                        Layout.fillWidth: true
                                        Label {
                                            text: modelData.title
                                            font.pixelSize: Math.max(10, theme.fontSize - 2)
                                            color: theme.muted
                                            Layout.fillWidth: true
                                        }
                                        GlassChip {
                                            text: inf.word
                                            variant: root.cellVariant(inf.cls)
                                            chipHeight: 19
                                            showDot: true
                                        }
                                    }
                                    Label {
                                        text: inf.note
                                        font.pixelSize: Math.max(10, theme.fontSize - 2)
                                        font.weight: Font.Medium
                                        color: theme.foreground
                                        elide: Text.ElideRight
                                        Layout.fillWidth: true
                                    }
                                }
                            }
                        }
                    }

                    // Reconcile optional checkboxes
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 20

                        GlassCheckBox {
                            checked: root.reconcileCatalog
                            text: "对齐时同时更新书目总表"
                            onToggled: function(c) { root.reconcileCatalog = c }
                        }
                        GlassCheckBox {
                            checked: root.reconcileDoc
                            text: "同时刷新阅读版索引"
                            onToggled: function(c) { root.reconcileDoc = c }
                        }
                        Item { Layout.fillWidth: true }
                    }

                    // Collapsible audit issues & drift details
                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: issCol.implicitHeight + 16
                        radius: 13
                        color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.035 : 0.07)
                        border.width: 1
                        border.color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.07 : 0.12)

                        ColumnLayout {
                            id: issCol
                            anchors.left: parent.left; anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.leftMargin: 12; anchors.rightMargin: 12
                            spacing: 8

                            Item {
                                Layout.fillWidth: true
                                implicitHeight: issHeaderRow.implicitHeight
                                RowLayout {
                                    id: issHeaderRow
                                    anchors.fill: parent
                                    spacing: 8
                                    AppIcon {
                                        name: root.issuesOpen ? "chevronDown" : "chevronRight"
                                        iconSize: 14
                                        iconColor: theme.muted
                                    }
                                    Label {
                                        text: root.auditRows.length > 0
                                              ? ("体检提醒与待更新详情（" + root.auditRows.length + " 条）")
                                              : "体检提醒与待更新详情"
                                        font.pixelSize: Math.max(11, theme.fontSize - 1)
                                        font.weight: Font.DemiBold
                                        color: theme.foreground
                                        Layout.fillWidth: true
                                    }
                                    Label {
                                        visible: Boolean(root.audit && root.audit.at)
                                        text: "体检于 " + root.fmtTime(root.audit.at)
                                        font.pixelSize: Math.max(10, theme.fontSize - 3)
                                        color: theme.muted
                                    }
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.issuesOpen = !root.issuesOpen
                                }
                            }

                            ColumnLayout {
                                visible: root.issuesOpen
                                Layout.fillWidth: true
                                spacing: 5

                                Repeater {
                                    model: root.auditRows
                                    delegate: RowLayout {
                                        required property var modelData
                                        Layout.fillWidth: true
                                        spacing: 8
                                        GlassChip {
                                            text: modelData.level === "fail" ? "失败" : (modelData.level === "note" ? "提示" : "提醒")
                                            variant: modelData.level === "fail" ? "danger" : (modelData.level === "note" ? "neutral" : "warn")
                                            chipHeight: 18
                                        }
                                        Label {
                                            text: modelData.text
                                            font.pixelSize: Math.max(10, theme.fontSize - 2)
                                            color: theme.foreground
                                            wrapMode: Text.Wrap
                                            Layout.fillWidth: true
                                        }
                                    }
                                }

                                Label {
                                    visible: root.auditRows.length === 0
                                    text: "全部通过，当前无异常提醒"
                                    font.pixelSize: Math.max(10, theme.fontSize - 2)
                                    color: theme.muted
                                }
                                Label {
                                    visible: root.ftsUids.length > 0
                                    text: "待更新全文搜索的书：" + root.ftsUids.slice(0, 12).join(", ")
                                          + (root.ftsUids.length > 12 ? (" 等 " + root.ftsUids.length + " 本") : "")
                                    font.family: "monospace"
                                    font.pixelSize: Math.max(10, theme.fontSize - 3)
                                    color: theme.muted
                                    wrapMode: Text.Wrap
                                    Layout.fillWidth: true
                                }
                                Label {
                                    visible: Boolean(root.emb.initialized) && root.embUids.length > 0
                                    text: "待更新语义搜索的书：" + root.embUids.slice(0, 12).join(", ")
                                          + (root.embUids.length > 12 ? (" 等 " + root.embUids.length + " 本") : "")
                                    font.family: "monospace"
                                    font.pixelSize: Math.max(10, theme.fontSize - 3)
                                    color: theme.muted
                                    wrapMode: Text.Wrap
                                    Layout.fillWidth: true
                                }
                            }
                        }
                    }
                }
            }

            // 2. 自动化开关（纯中文标签，不含 auto_split / auto_embed 等术语）
            GlassCard {
                Layout.fillWidth: true
                implicitHeight: swCol.implicitHeight + 28
                cardRadius: 18

                ColumnLayout {
                    id: swCol
                    anchors.left: parent.left; anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.leftMargin: 18; anchors.rightMargin: 18
                    spacing: 10

                    Label {
                        text: "自动化开关"
                        font.pixelSize: theme.fontSize + 1
                        font.weight: Font.Bold
                        color: theme.foreground
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 12
                        Label {
                            text: "导入后自动拆分电子书"
                            font.weight: Font.DemiBold
                            color: theme.foreground
                            Layout.fillWidth: true
                        }
                        SoftSwitch {
                            checked: opsModel.settings.auto_split !== false
                            onToggled: function(v) { opsModel.saveSetting("auto_split", v) }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 1
                        color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.07 : 0.12)
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 12
                        Label {
                            text: "正文落地后自动同步语义索引"
                            font.weight: Font.DemiBold
                            color: theme.foreground
                            Layout.fillWidth: true
                        }
                        SoftSwitch {
                            checked: opsModel.settings.auto_embed !== false
                            onToggled: function(v) { opsModel.saveSetting("auto_embed", v) }
                        }
                    }
                }
            }

            // 3. 主题增强 & 导出书目总表
            GridLayout {
                Layout.fillWidth: true
                columns: width < 760 ? 1 : 2
                columnSpacing: 14
                rowSpacing: 14

                GlassCard {
                    Layout.fillWidth: true
                    implicitHeight: expCardCol.implicitHeight + 30
                    cardRadius: 18

                    ColumnLayout {
                        id: expCardCol
                        anchors.left: parent.left; anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.leftMargin: 18; anchors.rightMargin: 18
                        spacing: 12

                        RowLayout {
                            Layout.fillWidth: true
                            Label {
                                text: "章节主题词（可选）"
                                font.pixelSize: theme.fontSize + 1
                                font.weight: Font.Bold
                                color: theme.foreground
                                Layout.fillWidth: true
                            }
                            PillButton {
                                text: "为 " + Number(root.exp.uncovered_books || 0) + " 本书生成主题词"
                                variant: "soft"
                                compact: true
                                enabled: Number(root.exp.uncovered_books || 0) > 0 && !opsModel.busy
                                onClicked: opsModel.runSyncExpand()
                            }
                        }

                        RowLayout {
                            spacing: 10
                            GlassChip { text: "已覆盖 " + Number(root.exp.covered_books || 0) + " 本"; variant: "ok"; chipHeight: 22 }
                            GlassChip { text: "未覆盖 " + Number(root.exp.uncovered_books || 0) + " 本"; variant: Number(root.exp.uncovered_books || 0) > 0 ? "warn" : "neutral"; chipHeight: 22 }
                        }
                    }
                }

                GlassCard {
                    Layout.fillWidth: true
                    implicitHeight: exportCardCol.implicitHeight + 30
                    cardRadius: 18

                    ColumnLayout {
                        id: exportCardCol
                        anchors.left: parent.left; anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.leftMargin: 18; anchors.rightMargin: 18
                        spacing: 12

                        RowLayout {
                            Layout.fillWidth: true
                            Label {
                                text: "导出书目总表"
                                font.pixelSize: theme.fontSize + 1
                                font.weight: Font.Bold
                                color: theme.foreground
                                Layout.fillWidth: true
                            }
                            Label {
                                visible: Boolean(root.catalog && root.catalog.mtime)
                                text: "更新于 " + root.fmtTime(root.catalog.mtime)
                                font.pixelSize: Math.max(10, theme.fontSize - 3)
                                color: theme.muted
                            }
                        }

                        Flow {
                            Layout.fillWidth: true
                            spacing: 8
                            PillButton {
                                text: "导出表格（Excel）"
                                iconName: "export"
                                variant: "teal"
                                compact: true
                                onClicked: opsModel.openExportFile("build/书目总表.xlsx")
                            }
                            PillButton {
                                text: "导出表格（CSV）"
                                iconName: "export"
                                variant: "soft"
                                compact: true
                                onClicked: opsModel.openExportFile("build/书目总表.csv")
                            }
                            PillButton {
                                text: "待分类新书清单"
                                variant: "ghost"
                                compact: true
                                enabled: Boolean(root.st && root.st.prefill_ready)
                                onClicked: opsModel.openExportFile("tables/分类预填.csv")
                            }
                        }
                    }
                }
            }

            // 4. 高级运维与重建（折叠）
            GlassCard {
                Layout.fillWidth: true
                implicitHeight: advCol.implicitHeight + 28
                cardRadius: 18

                ColumnLayout {
                    id: advCol
                    anchors.left: parent.left; anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.leftMargin: 18; anchors.rightMargin: 18
                    spacing: 12

                    Item {
                        Layout.fillWidth: true
                        implicitHeight: advHeaderRow.implicitHeight
                        RowLayout {
                            id: advHeaderRow
                            anchors.fill: parent
                            spacing: 8
                            AppIcon {
                                name: root.advOpen ? "chevronDown" : "chevronRight"
                                iconSize: 15
                                iconColor: theme.muted
                            }
                            Label {
                                text: "高级运维与重建"
                                font.pixelSize: theme.fontSize + 1
                                font.weight: Font.Bold
                                color: theme.foreground
                                Layout.fillWidth: true
                            }
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.advOpen = !root.advOpen
                        }
                    }

                    ColumnLayout {
                        visible: root.advOpen
                        Layout.fillWidth: true
                        spacing: 10

                        // Optional first-time embed build
                        RowLayout {
                            visible: !Boolean(root.emb.initialized) && Boolean(root.emb.engine_ready)
                            Layout.fillWidth: true
                            spacing: 12
                            Label { text: "首次构建全库语义索引"; font.weight: Font.DemiBold; color: theme.foreground }
                            GlassChip { text: "支持断点续跑"; variant: "warn"; chipHeight: 20 }
                            Item { Layout.fillWidth: true }
                            PillButton {
                                text: "启动首次构建"
                                variant: "primary"; compact: true; enabled: !opsModel.busy
                                onClicked: root.confirmAdv("embed_init", "首次构建全库语义索引", "预计耗时较长，支持中途取消与断点续跑。")
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true; spacing: 12
                            Label { text: "清理无用缓存"; font.weight: Font.DemiBold; color: theme.foreground }
                            GlassChip { visible: Boolean(root.emb.compact_recommended); text: "建议运行"; variant: "warn"; chipHeight: 20 }
                            Label { text: Number(root.emb.garbage || 0) + " 块（" + root.garbagePct + "%）"; font.pixelSize: Math.max(10, theme.fontSize - 2); color: theme.muted }
                            Item { Layout.fillWidth: true }
                            PillButton {
                                text: "立即清理"
                                variant: "soft"; compact: true
                                enabled: Number(root.emb.garbage || 0) > 0 && !opsModel.busy
                                onClicked: root.confirmAdv("embed_compact", "清理无用缓存", "仅回收已失效的旧搜索数据，不会重新计算模型。")
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true; spacing: 12
                            Label { text: "重建全文搜索"; font.weight: Font.DemiBold; color: theme.foreground }
                            Item { Layout.fillWidth: true }
                            PillButton {
                                text: "重建"
                                variant: "ghost"; compact: true; enabled: !opsModel.busy
                                onClicked: root.confirmAdv("fts_rebuild", "重建全文搜索", "将重新扫描全部正文，耗时较长。")
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true; spacing: 12
                            Label { text: "重算语义搜索"; font.weight: Font.DemiBold; color: theme.foreground }
                            Item { Layout.fillWidth: true }
                            PillButton {
                                text: "重算"
                                variant: "ghost"; compact: true; enabled: !opsModel.busy
                                onClicked: root.confirmAdv("embed_rebuild", "重算语义搜索", "将重新计算全部章节的语义搜索数据，耗时较长。")
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true; spacing: 12
                            Label { text: "深度体检与结构核查"; font.weight: Font.DemiBold; color: theme.foreground }
                            Item { Layout.fillWidth: true }
                            PillButton {
                                text: "运行深度体检"
                                variant: "soft"; compact: true; enabled: !opsModel.busy
                                onClicked: opsModel.runMaintainAdvanced("deep_verify")
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true; spacing: 12
                            Label { text: "清理旧任务记录"; font.weight: Font.DemiBold; color: theme.foreground }
                            Item { Layout.fillWidth: true }
                            PillButton {
                                text: "清理旧记录"
                                variant: "ghost"; compact: true
                                onClicked: opsModel.cleanJobs()
                            }
                        }

                        // Nested collapsible traditional single-step checkboxes
                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: stCol.implicitHeight + 16
                            radius: 13
                            color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.035 : 0.07)
                            border.width: 1
                            border.color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.07 : 0.12)

                            ColumnLayout {
                                id: stCol
                                anchors.left: parent.left; anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.leftMargin: 12; anchors.rightMargin: 12
                                spacing: 8

                                Item {
                                    Layout.fillWidth: true
                                    implicitHeight: stHeaderRow.implicitHeight
                                    RowLayout {
                                        id: stHeaderRow
                                        anchors.fill: parent; spacing: 8
                                        AppIcon { name: root.stepsOpen ? "chevronDown" : "chevronRight"; iconSize: 14; iconColor: theme.muted }
                                        Label { text: "传统单步维护勾选"; font.weight: Font.DemiBold; color: theme.foreground; Layout.fillWidth: true }
                                    }
                                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.stepsOpen = !root.stepsOpen }
                                }

                                ColumnLayout {
                                    visible: root.stepsOpen
                                    Layout.fillWidth: true
                                    spacing: 4

                                    Repeater {
                                        model: root.stepDefs
                                        delegate: GlassCheckBox {
                                            required property var modelData
                                            checked: Boolean(root.selectedSteps[modelData.key])
                                            text: modelData.title
                                            onToggled: function(c) { root.toggleStep(modelData.key, c) }
                                        }
                                    }

                                    RowLayout {
                                        Layout.topMargin: 4
                                        PillButton {
                                            text: "跑选中的步骤"
                                            variant: "teal"; compact: true; enabled: !opsModel.busy
                                            onClicked: root.runSelectedSteps()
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

    GlassDialog {
        id: advConfirmDialog
        width: 420
        dialogTitle: "确认执行"

        bodyContent: ColumnLayout {
            anchors.left: parent.left; anchors.right: parent.right
            anchors.leftMargin: 22; anchors.rightMargin: 22
            anchors.topMargin: 4; anchors.bottomMargin: 18
            spacing: 8
            Label {
                text: root.pendingAdvLabel
                font.weight: Font.Bold
                color: theme.foreground
                wrapMode: Text.Wrap
                Layout.fillWidth: true
            }
            Label {
                text: root.pendingAdvNote
                color: theme.muted
                wrapMode: Text.Wrap
                Layout.fillWidth: true
            }
            Item { Layout.preferredHeight: 4 }
        }

        footerContent: [
            Item { Layout.fillWidth: true },
            PillButton { text: "取消"; variant: "ghost"; onClicked: advConfirmDialog.close() },
            PillButton {
                text: "确认执行"
                variant: "primary"
                onClicked: {
                    if (root.pendingAdvOp)
                        opsModel.runMaintainAdvanced(root.pendingAdvOp)
                    advConfirmDialog.close()
                }
            }
        ]
    }
}
