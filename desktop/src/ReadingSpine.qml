import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

GlassCard {
    id: root
    cardRadius: 18

    property int activeSectionIdx: -1
    property string focusedGlossaryTerm: ""
    property bool frontBackExpanded: false
    property bool modelBoxOpen: false

    signal jumpToBlock(string blockId)

    readonly property string serif: "Noto Serif CJK SC"
    readonly property var cmap: (readingModel.chapterMap && typeof readingModel.chapterMap === "object")
                                ? readingModel.chapterMap : ({})
    readonly property bool hasMap: Object.keys(root.cmap).length > 0
    readonly property bool mapSupported: root.hasMap ? (root.cmap.supported !== false) : true
    readonly property var preflightMap: (readingModel.chapterPreflight && readingModel.chapterPreflight.chapter_map
                                         && typeof readingModel.chapterPreflight.chapter_map === "object")
                                        ? readingModel.chapterPreflight.chapter_map : ({})
    readonly property bool preflightUnsupported: root.preflightMap.supported === false
    readonly property var mapSections: listOf(root.cmap.sections)
    readonly property var fallbackHeadings: buildFallbackHeadings()
    readonly property var glossaryItems: listOf(readingModel.unifiedGlossary)
    readonly property var conceptTerms: filterGlossary(true)
    readonly property var bgTerms: filterGlossary(false)
    readonly property var mainChapters: filterChapters(false)
    readonly property var frontBackChapters: filterChapters(true)
    readonly property var profilesList: listOf(readingModel.availableProfiles)
    readonly property var effProfile: (readingModel.effectiveProfile && typeof readingModel.effectiveProfile === "object")
                                      ? readingModel.effectiveProfile : ({})
    readonly property color kickerColor: theme.light ? Qt.darker(theme.accent, 1.30) : theme.accent
    readonly property color subBg: theme.light ? Qt.rgba(1, 0.992, 0.980, 0.72)
                                               : Qt.rgba(theme.surfaceAlt.r, theme.surfaceAlt.g, theme.surfaceAlt.b, 0.62)
    readonly property color subBorder: theme.light ? Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.08)
                                                   : Qt.rgba(1, 1, 1, 0.12)

    function listOf(v) {
        return (v && v.length !== undefined && typeof v !== "string") ? v : []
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

    function chapterIndex() {
        const chs = listOf(readingModel.chapters)
        for (let i = 0; i < chs.length; i++)
            if (Number(chs[i].n || chs[i].ordinal || 0) === Number(readingModel.selectedChapterNum)) return i
        return -1
    }

    function buildFallbackHeadings() {
        const blocks = listOf(readingModel.chapterBlocks)
        const out = []
        for (let i = 0; i < blocks.length; i++) {
            const b = blocks[i]
            if (!b || String(b.kind || "") !== "heading") continue
            const bid = String(b.id || "")
            const txt = String(b.clean_text || b.text || "").trim()
            if (bid && txt)
                out.push({ id: bid, text: txt, level: Number(b.level || 2) })
        }
        return out
    }

    function filterGlossary(wantConcept) {
        const out = []
        for (let i = 0; i < glossaryItems.length; i++) {
            const it = glossaryItems[i]
            if (!it) continue
            const isC = String(it.group || "") === "concept"
            if (isC === wantConcept) out.push(it)
        }
        return out
    }

    function filterChapters(wantFrontBack) {
        const chs = listOf(readingModel.chapters)
        const out = []
        for (let i = 0; i < chs.length; i++) {
            const ch = chs[i]
            if (!ch) continue
            const isFb = String(ch.chapter_role || "") === "front_back"
            if (isFb === wantFrontBack) out.push(ch)
        }
        return out
    }

    function isSelectedInFrontBack() {
        const cur = Number(readingModel.selectedChapterNum)
        for (let i = 0; i < frontBackChapters.length; i++) {
            if (Number(frontBackChapters[i].n || frontBackChapters[i].ordinal || 0) === cur)
                return true
        }
        return false
    }

    function profileIndexFor(rt) {
        const target = String(rt || "")
        for (let i = 0; i < profilesList.length; i++) {
            if (String((profilesList[i] && profilesList[i].read_type) || "") === target)
                return i
        }
        return 0
    }

    function scrollToFocusedGlossaryTerm() {
        if (!focusedGlossaryTerm || readingModel.spineTab !== "terms") return
        Qt.callLater(function() {
            const tryList = [conceptRepeater, bgRepeater]
            for (let r = 0; r < tryList.length; r++) {
                const rep = tryList[r]
                for (let i = 0; i < rep.count; i++) {
                    const item = rep.itemAt(i)
                    if (item && item.termKey === root.focusedGlossaryTerm) {
                        const pt = item.mapToItem(termsCol, 0, 0)
                        const maxY = Math.max(0, termsFlick.contentHeight - termsFlick.height)
                        termsFlick.contentY = Math.max(0, Math.min(maxY, pt.y - 24))
                        return
                    }
                }
            }
        })
    }

    onFocusedGlossaryTermChanged: scrollToFocusedGlossaryTerm()

    Connections {
        target: readingModel
        function onChapterChanged() {
            if (root.isSelectedInFrontBack())
                root.frontBackExpanded = true
        }
        function onStateChanged() {
            if (readingModel.spineTab === "terms" && root.focusedGlossaryTerm.length > 0)
                root.scrollToFocusedGlossaryTerm()
        }
    }

    component TermCard: Rectangle {
        id: tCard
        required property var itemData
        property string termKey: String((itemData && itemData.term) || "")
        readonly property bool isConcept: String((itemData && itemData.group) || "") === "concept"
        readonly property bool isFocused: root.focusedGlossaryTerm.length > 0 && root.focusedGlossaryTerm === termKey
        readonly property var blockList: root.listOf(itemData ? itemData.blocks : [])
        readonly property string badgeLbl: String((itemData && itemData.badgeText) || (isConcept ? "核心概念" : "正文标线"))

        Layout.fillWidth: true
        implicitHeight: tInner.implicitHeight + 18
        radius: 11
        color: isFocused
               ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.14 : 0.24)
               : root.subBg
        border.width: 1
        border.color: isFocused
                      ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.56)
                      : root.subBorder

        ColumnLayout {
            id: tInner
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 9
            spacing: 4

            RowLayout {
                Layout.fillWidth: true
                spacing: 6
                Label {
                    Layout.fillWidth: true
                    text: tCard.termKey
                    font.pixelSize: Math.max(11, theme.fontSize - 1)
                    font.weight: Font.Bold
                    color: theme.foreground
                    wrapMode: Text.Wrap
                }
                GlassChip {
                    text: tCard.badgeLbl
                    variant: tCard.isConcept ? "accent" : "neutral"
                    chipHeight: 18
                    fontSize: 9
                }
            }

            Label {
                visible: Boolean(tCard.itemData && tCard.itemData.def)
                Layout.fillWidth: true
                text: String((tCard.itemData && tCard.itemData.def) || "")
                font.pixelSize: Math.max(10, theme.fontSize - 2)
                lineHeight: 1.52
                color: theme.muted
                wrapMode: Text.Wrap
            }

            RowLayout {
                visible: tCard.blockList.length > 0
                Layout.fillWidth: true
                spacing: 5
                Label {
                    text: "定位"
                    font.pixelSize: 9
                    color: theme.muted
                }
                Repeater {
                    model: tCard.blockList.slice(0, 3)
                    delegate: Rectangle {
                        required property var modelData
                        required property int index
                        implicitWidth: 20
                        implicitHeight: 18
                        radius: 9
                        color: pillMa.containsMouse
                               ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.24)
                               : Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.11)
                        border.width: 1
                        border.color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.28)
                        Label {
                            anchors.centerIn: parent
                            text: String(index + 1)
                            font.pixelSize: 9
                            font.weight: Font.DemiBold
                            color: root.kickerColor
                        }
                        MouseArea {
                            id: pillMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.jumpToBlock(String(modelData || ""))
                        }
                    }
                }
                Item { Layout.fillWidth: true }
            }
        }
    }

    component ChapterRow: Rectangle {
        id: chRow
        required property var chData
        readonly property int chNum: Number((chData && (chData.n || chData.ordinal)) || 0)
        readonly property bool sel: chNum === readingModel.selectedChapterNum
        readonly property bool done: Number((chData && chData.ops_count) || 0) > 0
        readonly property bool isRead: Boolean(chData && chData.is_read)

        Layout.fillWidth: true
        height: chCol.implicitHeight + 14
        radius: 10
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
            anchors.leftMargin: 9
            anchors.rightMargin: 9
            spacing: 8

            Rectangle {
                Layout.preferredWidth: 8
                Layout.preferredHeight: 8
                radius: 4
                color: chRow.sel ? theme.accent : ((chRow.isRead || chRow.done) ? (theme.light ? "#6ab5a2" : theme.success) : "transparent")
                border.color: chRow.sel ? theme.accent : ((chRow.isRead || chRow.done) ? (theme.light ? "#6ab5a2" : theme.success) : theme.muted)
                border.width: 1.6
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 1
                Label {
                    text: ((readingModel.zhViewMode !== "orig" && chRow.chData && chRow.chData.zh_title)
                           ? String(chRow.chData.zh_title)
                           : ((chRow.chData && (chRow.chData.title || chRow.chData.stem)) || ("第 " + chRow.chNum + " 章")))
                    font.pixelSize: Math.max(11, theme.fontSize - 1)
                    font.weight: chRow.sel ? Font.DemiBold : Font.Normal
                    color: chRow.sel ? (theme.light ? Qt.darker(theme.accent, 1.45) : theme.foreground)
                                     : ((chRow.isRead || chRow.done) ? theme.foreground : theme.muted)
                    elide: Text.ElideRight
                    Layout.fillWidth: true
                }
                Label {
                    text: ((chRow.chData && chRow.chData.minutes) || 1) + " 分钟"
                          + ((chRow.chData && chRow.chData.has_map) ? " · 含导图" : "")
                    font.pixelSize: Math.max(9, theme.fontSize - 3)
                    color: theme.muted
                }
            }

            Rectangle {
                visible: Boolean(chRow.chData && chRow.chData.has_zh_hans)
                implicitWidth: zhBadgeLbl.implicitWidth + 8
                implicitHeight: 15
                radius: 7
                color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.14 : 0.22)
                Label {
                    id: zhBadgeLbl
                    anchors.centerIn: parent
                    text: "简"
                    font.pixelSize: 9
                    font.weight: Font.DemiBold
                    color: theme.light ? Qt.darker(theme.accent, 1.35) : theme.accent
                }
            }

            Rectangle {
                visible: Number((chRow.chData && chRow.chData.note_count) || 0) > 0
                implicitWidth: ntLbl.implicitWidth + 9
                implicitHeight: 16
                radius: 8
                color: Qt.rgba(0.843, 0.510, 0.494, 0.17)
                Label {
                    id: ntLbl
                    anchors.centerIn: parent
                    text: chRow.chData.note_count + " 批注"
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
            onClicked: readingModel.selectChapter(chRow.chNum)
        }
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        // Book header card
        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 13
            Layout.rightMargin: 13
            Layout.topMargin: 13
            Layout.bottomMargin: 10
            spacing: 10

            Rectangle {
                Layout.preferredWidth: 38
                Layout.preferredHeight: 52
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
                    width: parent.width - 7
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
                    font.pixelSize: Math.max(12, theme.fontSize)
                    font.weight: Font.Bold
                    color: theme.foreground
                    elide: Text.ElideRight
                    Layout.fillWidth: true
                }
                Label {
                    text: readingModel.currentBook.author || ""
                    visible: text.length > 0
                    font.pixelSize: Math.max(10, theme.fontSize - 3)
                    color: theme.muted
                    elide: Text.ElideRight
                    Layout.fillWidth: true
                }
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 6
                    Label {
                        readonly property int curIdx: root.chapterIndex()
                        visible: readingModel.chapters.length > 0
                        text: "第 " + (curIdx >= 0 ? curIdx + 1 : 0) + " / " + readingModel.chapters.length + " 章"
                        font.pixelSize: Math.max(9, theme.fontSize - 3)
                        font.weight: Font.DemiBold
                        color: root.kickerColor
                        Layout.fillWidth: true
                        elide: Text.ElideRight
                    }
                    PillButton {
                        visible: readingModel.selectedUid.length > 0
                        readonly property bool isFin: readingModel.currentBookStatus === "finished"
                        text: isFin ? "已读 ✓" : "标为已读"
                        variant: isFin ? "teal" : "ghost"
                        compact: true
                        implicitHeight: 22
                        horizontalPadding: 8
                        fontSize: 10
                        toolTipText: isFin ? "点击改回在读" : "标记全书已读完"
                        onClicked: readingModel.setBookReadingStatus(
                            readingModel.selectedUid,
                            isFin ? "reading" : "finished",
                            readingModel.selectedChapterNum)
                    }
                }
            }
        }

        // 3-tab selector bound to readingModel.spineTab
        SegmentedBar {
            Layout.fillWidth: true
            Layout.leftMargin: 10
            Layout.rightMargin: 10
            Layout.bottomMargin: 9
            stretch: true
            itemHeight: 26
            currentKey: readingModel.spineTab
            items: [
                { key: "map", label: readingModel.mapLoading ? "小节…" : "本章小节" },
                { key: "terms", label: "术语表" },
                { key: "toc", label: "全书目录" }
            ]
            onSelected: function(key) { readingModel.spineTab = key }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 1
            color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.075 : 0.12)
        }

        // Main tab stack
        StackLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            currentIndex: readingModel.spineTab === "map" ? 0
                        : (readingModel.spineTab === "terms" ? 1 : 2)

            // Tab 0: 本章小节 (map)
            Flickable {
                clip: true
                contentWidth: width
                contentHeight: mapCol.implicitHeight + 20
                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                ColumnLayout {
                    id: mapCol
                    width: parent.width - 20
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.top: parent.top
                    anchors.topMargin: 10
                    spacing: 9

                    // Loading card
                    Rectangle {
                        visible: readingModel.mapLoading
                        Layout.fillWidth: true
                        implicitHeight: loadCol.implicitHeight + 20
                        radius: 12
                        color: root.subBg
                        border.width: 1
                        border.color: root.subBorder

                        ColumnLayout {
                            id: loadCol
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: 10
                            spacing: 8
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8
                                BusyIndicator {
                                    running: readingModel.mapLoading
                                    implicitWidth: 20
                                    implicitHeight: 20
                                    Material.accent: theme.accent
                                }
                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 1
                                    Label {
                                        text: "正在生成本章小节…"
                                        font.pixelSize: Math.max(11, theme.fontSize - 1)
                                        font.weight: Font.DemiBold
                                        color: theme.foreground
                                    }
                                    Label {
                                        text: readingModel.mapElapsedSec > 0
                                              ? ("已用时 " + readingModel.mapElapsedSec + " 秒")
                                              : "正在请求模型…"
                                        font.pixelSize: Math.max(9, theme.fontSize - 3)
                                        color: theme.muted
                                    }
                                }
                            }
                            PillButton {
                                Layout.fillWidth: true
                                text: "取消生成"
                                compact: true
                                implicitHeight: 26
                                variant: "ghost"
                                onClicked: readingModel.cancelChapterMap()
                            }
                        }
                    }

                    // Empty / unsupported CTA card
                    Rectangle {
                        visible: !readingModel.mapLoading && (!root.hasMap || !root.mapSupported)
                        Layout.fillWidth: true
                        implicitHeight: ctaCol.implicitHeight + 20
                        radius: 12
                        color: root.subBg
                        border.width: 1
                        border.color: root.subBorder

                        ColumnLayout {
                            id: ctaCol
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: 10
                            spacing: 7
                            Label {
                                Layout.fillWidth: true
                                text: (!root.mapSupported || root.preflightUnsupported)
                                      ? "本章建议直接通读"
                                      : "尚未生成本章小节"
                                font.pixelSize: Math.max(11, theme.fontSize - 1)
                                font.weight: Font.Bold
                                color: theme.foreground
                            }
                            Label {
                                Layout.fillWidth: true
                                text: {
                                    if (!root.mapSupported && root.cmap.reason)
                                        return String(root.cmap.reason)
                                    if (root.preflightUnsupported && root.preflightMap.reason)
                                        return String(root.preflightMap.reason)
                                    return "提炼本章推进结构与核心术语，方便随时跳读和对照。"
                                }
                                font.pixelSize: Math.max(10, theme.fontSize - 2)
                                lineHeight: 1.5
                                color: theme.muted
                                wrapMode: Text.Wrap
                            }
                            Label {
                                visible: readingModel.mapError.length > 0
                                Layout.fillWidth: true
                                text: readingModel.mapError
                                font.pixelSize: Math.max(10, theme.fontSize - 2)
                                color: theme.danger
                                wrapMode: Text.Wrap
                            }
                            PillButton {
                                Layout.fillWidth: true
                                text: (!root.mapSupported || root.preflightUnsupported)
                                      ? "仍要展开简图"
                                      : "生成本章小节 →"
                                compact: true
                                implicitHeight: 28
                                variant: (!root.mapSupported || root.preflightUnsupported) ? "soft" : "primary"
                                onClicked: readingModel.generateChapterMap(!root.mapSupported || root.preflightUnsupported)
                            }
                        }
                    }

                    // Active map stats bar
                    RowLayout {
                        visible: !readingModel.mapLoading && root.hasMap && root.mapSupported
                        Layout.fillWidth: true
                        spacing: 6
                        Label {
                            text: root.mapSections.length + " 节 · " + root.glossaryItems.length + " 术语"
                            font.pixelSize: Math.max(10, theme.fontSize - 3)
                            color: theme.muted
                            Layout.fillWidth: true
                        }
                        GlassChip {
                            visible: Boolean(root.cmap.stale)
                            text: "原文已变"
                            variant: "warn"
                            chipHeight: 18
                            fontSize: 9
                        }
                        PillButton {
                            text: "↻ 更新"
                            compact: true
                            implicitHeight: 22
                            horizontalPadding: 8
                            fontSize: 10
                            variant: "ghost"
                            onClicked: readingModel.generateChapterMap(true)
                        }
                    }

                    // Map sections list
                    Repeater {
                        model: (!readingModel.mapLoading && root.hasMap && root.mapSupported) ? root.mapSections : []
                        delegate: Rectangle {
                            id: secItem
                            required property var modelData
                            required property int index
                            readonly property bool isActive: index === root.activeSectionIdx
                            readonly property var bids: root.listOf(modelData ? modelData.block_ids : [])

                            Layout.fillWidth: true
                            implicitHeight: secRow.implicitHeight + 14
                            radius: 10
                            color: isActive
                                   ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.16 : 0.24)
                                   : (secMa.containsMouse
                                      ? (theme.light ? Qt.rgba(1, 0.992, 0.980, 0.65) : Qt.rgba(theme.surfaceAlt.r, theme.surfaceAlt.g, theme.surfaceAlt.b, 0.55))
                                      : "transparent")
                            border.width: isActive ? 1 : 0
                            border.color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.30)

                            RowLayout {
                                id: secRow
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.leftMargin: 9
                                anchors.rightMargin: 9
                                spacing: 8

                                Label {
                                    Layout.alignment: Qt.AlignTop
                                    Layout.topMargin: 1
                                    text: String(index + 1).padStart(2, "0")
                                    font.family: "monospace"
                                    font.pixelSize: 10
                                    font.weight: Font.Bold
                                    color: secItem.isActive ? root.kickerColor : theme.muted
                                }

                                Label {
                                    Layout.fillWidth: true
                                    text: String((secItem.modelData && secItem.modelData.title) || ("第 " + (index + 1) + " 节"))
                                    font.pixelSize: Math.max(11, theme.fontSize - 1)
                                    font.weight: secItem.isActive ? Font.DemiBold : Font.Normal
                                    color: secItem.isActive ? theme.foreground : (secMa.containsMouse ? theme.foreground : theme.muted)
                                    wrapMode: Text.Wrap
                                    lineHeight: 1.38
                                }
                            }

                            MouseArea {
                                id: secMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    if (secItem.bids.length > 0)
                                        root.jumpToBlock(String(secItem.bids[0]))
                                }
                            }
                        }
                    }

                    // Fallback headings when map is loading / absent / unsupported
                    ColumnLayout {
                        visible: (readingModel.mapLoading || !root.hasMap || !root.mapSupported) && root.fallbackHeadings.length > 0
                        Layout.fillWidth: true
                        spacing: 4
                        Label {
                            text: "正文小标题"
                            font.pixelSize: Math.max(9, theme.fontSize - 3)
                            font.weight: Font.DemiBold
                            color: theme.muted
                            Layout.topMargin: 4
                            Layout.leftMargin: 4
                        }
                        Repeater {
                            model: root.fallbackHeadings
                            delegate: Rectangle {
                                id: hdItem
                                required property var modelData
                                Layout.fillWidth: true
                                implicitHeight: hdLbl.implicitHeight + 12
                                radius: 9
                                color: hdMa.containsMouse
                                       ? Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.05)
                                       : "transparent"
                                Label {
                                    id: hdLbl
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.leftMargin: 8 + Math.max(0, Number(hdItem.modelData.level || 2) - 2) * 8
                                    anchors.rightMargin: 8
                                    text: String(hdItem.modelData.text || "")
                                    font.pixelSize: Math.max(10, theme.fontSize - 2)
                                    color: hdMa.containsMouse ? theme.foreground : theme.muted
                                    elide: Text.ElideRight
                                }
                                MouseArea {
                                    id: hdMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.jumpToBlock(String(hdItem.modelData.id || ""))
                                }
                            }
                        }
                    }
                }
            }

            // Tab 1: 术语表 (terms)
            Flickable {
                id: termsFlick
                clip: true
                contentWidth: width
                contentHeight: termsCol.implicitHeight + 20
                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                ColumnLayout {
                    id: termsCol
                    width: parent.width - 20
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.top: parent.top
                    anchors.topMargin: 10
                    spacing: 8

                    Label {
                        visible: root.glossaryItems.length === 0
                        Layout.fillWidth: true
                        Layout.topMargin: 18
                        horizontalAlignment: Text.AlignHCenter
                        text: "本章暂无术语条目\n可先生成本章小节或精编伴读稿"
                        font.pixelSize: Math.max(10, theme.fontSize - 2)
                        lineHeight: 1.6
                        color: theme.muted
                        wrapMode: Text.Wrap
                    }

                    // Group 1: 作者核心概念
                    Label {
                        visible: root.conceptTerms.length > 0
                        text: "作者核心概念（" + root.conceptTerms.length + "）"
                        font.pixelSize: Math.max(10, theme.fontSize - 2)
                        font.weight: Font.Bold
                        color: root.kickerColor
                        Layout.leftMargin: 2
                    }
                    Repeater {
                        id: conceptRepeater
                        model: root.conceptTerms
                        delegate: TermCard {
                            required property var modelData
                            itemData: modelData
                        }
                    }

                    // Group 2: 背景词与典故
                    Label {
                        visible: root.bgTerms.length > 0
                        text: "背景词与典故（" + root.bgTerms.length + "）"
                        font.pixelSize: Math.max(10, theme.fontSize - 2)
                        font.weight: Font.Bold
                        color: theme.muted
                        Layout.topMargin: root.conceptTerms.length > 0 ? 6 : 0
                        Layout.leftMargin: 2
                    }
                    Repeater {
                        id: bgRepeater
                        model: root.bgTerms
                        delegate: TermCard {
                            required property var modelData
                            itemData: modelData
                        }
                    }
                }
            }

            // Tab 2: 全书目录 (toc)
            Flickable {
                clip: true
                contentWidth: width
                contentHeight: tocCol.implicitHeight + 16
                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                ColumnLayout {
                    id: tocCol
                    width: parent.width - 16
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.top: parent.top
                    anchors.topMargin: 8
                    spacing: 2

                    Repeater {
                        model: root.mainChapters
                        delegate: ChapterRow {
                            required property var modelData
                            chData: modelData
                        }
                    }

                    // Collapsible front_back group
                    Rectangle {
                        visible: root.frontBackChapters.length > 0
                        Layout.fillWidth: true
                        Layout.topMargin: 6
                        implicitHeight: 30
                        radius: 9
                        color: fbMa.containsMouse
                               ? Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.06)
                               : Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.03)
                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 9
                            anchors.rightMargin: 9
                            spacing: 6
                            AppIcon {
                                name: root.frontBackExpanded ? "chevronDown" : "chevronRight"
                                iconSize: 12
                                iconColor: theme.muted
                            }
                            Label {
                                text: "前置 / 后置页 (" + root.frontBackChapters.length + ")"
                                font.pixelSize: Math.max(10, theme.fontSize - 2)
                                font.weight: Font.Medium
                                color: theme.muted
                                Layout.fillWidth: true
                            }
                        }
                        MouseArea {
                            id: fbMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.frontBackExpanded = !root.frontBackExpanded
                        }
                    }

                    Repeater {
                        model: root.frontBackExpanded ? root.frontBackChapters : []
                        delegate: ChapterRow {
                            required property var modelData
                            chData: modelData
                        }
                    }
                }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 1
            color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.075 : 0.12)
        }

        // Spine footer: perspective selector + collapsible model/effort + utilities
        ColumnLayout {
            Layout.fillWidth: true
            Layout.margins: 10
            spacing: 7

            // Perspective row
            RowLayout {
                Layout.fillWidth: true
                spacing: 6
                Label {
                    text: "视角"
                    font.pixelSize: Math.max(10, theme.fontSize - 3)
                    color: theme.muted
                }
                GlassComboBox {
                    id: profileCombo
                    Layout.fillWidth: true
                    implicitHeight: 26
                    model: root.profilesList
                    textRole: "name"
                    labelFunc: function(it) {
                        return (it && typeof it === "object") ? String(it.name || it.read_type || "") : String(it || "")
                    }
                    currentIndex: root.profileIndexFor(readingModel.activeReadType)
                    onActivated: function(idx) {
                        if (idx >= 0 && idx < root.profilesList.length) {
                            const rt = String((root.profilesList[idx] && root.profilesList[idx].read_type) || "")
                            if (rt) readingModel.setReadTypeOverride(rt)
                        }
                    }
                }
                GlassChip {
                    visible: Boolean(root.effProfile.overridden)
                    text: "已切换"
                    variant: "accent"
                    chipHeight: 18
                    fontSize: 9
                }
            }

            Label {
                visible: Boolean(root.effProfile.boundary_hint || root.effProfile.sub_kind_hint)
                Layout.fillWidth: true
                text: String(root.effProfile.boundary_hint || root.effProfile.sub_kind_hint || "")
                font.pixelSize: 9
                lineHeight: 1.4
                color: theme.muted
                wrapMode: Text.Wrap
            }

            // Collapsible Model & Effort panel
            ColumnLayout {
                visible: root.modelBoxOpen
                Layout.fillWidth: true
                spacing: 6

                SegmentedBar {
                    Layout.fillWidth: true
                    stretch: true
                    itemHeight: 24
                    currentKey: backend.readerEffort
                    items: [
                        { key: "low", label: "轻量" },
                        { key: "medium", label: "标准" },
                        { key: "high", label: "深度" }
                    ]
                    onSelected: function(key) { backend.readerEffort = key }
                }

                GlassInput {
                    Layout.fillWidth: true
                    fieldHeight: 28
                    pill: true
                    placeholderText: "默认模型（留空跟随全局设置）"
                    text: backend.readerModel
                    onEditingFinished: backend.readerModel = text.trim()
                    onAccepted: backend.readerModel = text.trim()
                }
            }

            // Utility row
            RowLayout {
                Layout.fillWidth: true
                spacing: 5
                PillButton {
                    text: "模型"
                    compact: true
                    implicitHeight: 25
                    horizontalPadding: 9
                    fontSize: 10
                    variant: root.modelBoxOpen ? "teal" : "ghost"
                    onClicked: root.modelBoxOpen = !root.modelBoxOpen
                }
                PillButton {
                    text: "本书内检索 ↗"
                    compact: true
                    implicitHeight: 25
                    horizontalPadding: 9
                    fontSize: 10
                    variant: "ghost"
                    Layout.fillWidth: true
                    onClicked: {
                        searchModel.searchInBook(readingModel.selectedUid,
                                                 readingModel.currentBook.title || "", "")
                        backend.switchTab("search")
                    }
                }
                PillButton {
                    text: "日志 →"
                    compact: true
                    implicitHeight: 25
                    horizontalPadding: 9
                    fontSize: 10
                    variant: "ghost"
                    onClicked: {
                        readingModel.viewMode = "records"
                        readingModel.refreshRecords()
                    }
                }
            }
        }
    }
}
