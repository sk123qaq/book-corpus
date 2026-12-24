import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

Item {
    id: root

    property bool shelfListMode: false
    property string companionState: "during"

    readonly property var compDoc: readingModel.companionDoc || ({})
    readonly property var compPre: compDoc.pre || ({})
    readonly property var compNote0: ((compDoc.during || ({})).notes || [])[0] || ({})
    readonly property var compPost: compDoc.post || ({})
    readonly property bool hasCompanion: Object.keys(compDoc).length > 0
    readonly property var heroRecent: readingModel.shelfRecent.length > 0 ? readingModel.shelfRecent[0] : ({})
    readonly property var heroBook: bookByUid(heroRecent.uid || "")

    Component.onCompleted: if (backend.gatewayReady && backend.hasValidWorkspace) readingModel.activate()

    Connections {
        target: backend
        function onStateChanged() {
            if (backend.activeTab === "reading" && backend.gatewayReady)
                readingModel.activate()
        }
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

    // 正文术语高亮：读中 terms[key] 原位虚线下划（每块每词首次出现）
    function richText(t) {
        let out = escapeHtml(t)
        const accentCss = String(theme.accent)
        const terms = readingModel.chapterTerms || []
        for (let i = 0; i < terms.length; i++) {
            const raw = String(terms[i] || "")
            if (raw.length < 2) continue
            const esc = escapeHtml(raw)
            const idx = out.indexOf(esc)
            if (idx >= 0)
                out = out.slice(0, idx)
                      + '<font color="' + accentCss + '"><u>'
                      + esc + '</u></font>' + out.slice(idx + esc.length)
        }
        return out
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

    // 伴读三态文案（来自后端 companion 稿：pre/during/post）
    function stateTitle() {
        if (companionState === "before") return "读前 · 本章导读"
        if (companionState === "after") return "读后 · 复盘与练习"
        return "读中 · 术语与旁批"
    }
    function stateQuote() {
        if (!hasCompanion) return "尚未生成本章伴读稿"
        if (companionState === "before") return compPre.opening || ""
        if (companionState === "after") {
            const hooks = compPost.hooks || []
            return (hooks[0] && hooks[0].headline) || compPost.core_thesis || ""
        }
        const quotes = compNote0.quotes || []
        if (quotes[0] && quotes[0].text) return quotes[0].text
        const terms = compNote0.terms || []
        return terms[0] && terms[0].key ? ("术语：" + terms[0].key) : (compNote0.move || "")
    }
    function stateBody() {
        if (!hasCompanion) return "三态伴读基于本章原文生成，含读前导读、读中旁批与读后复盘。"
        if (companionState === "before") return compPre.scope_note || ""
        if (companionState === "after") {
            const hooks = compPost.hooks || []
            return (hooks[0] && hooks[0].quote) || compPost.scope_note || ""
        }
        return compNote0.move || ""
    }
    function stateQ() {
        if (!hasCompanion) return ""
        if (companionState === "before") {
            const qs = compPre.questions || []
            return qs[0] ? (qs[0].q || "") : ""
        }
        if (companionState === "after") return compPost.scope_note || ""
        return compNote0.next_tip || ""
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        // Native reading mode bar (不变的子标签框架)
        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 42
            color: theme.surface

            Rectangle {
                anchors.bottom: parent.bottom
                anchors.left: parent.left
                anchors.right: parent.right
                height: 1
                color: theme.border
            }

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 16
                anchors.rightMargin: 12
                spacing: 6

                Repeater {
                    model: [
                        { key: "shelf", label: "书架" },
                        { key: "catalog", label: "书目" },
                        { key: "reader", label: "阅读" },
                        { key: "records", label: "操作日志" }
                    ]
                    delegate: Rectangle {
                        required property var modelData
                        readonly property bool active: readingModel.viewMode === modelData.key
                        Layout.preferredHeight: 30
                        Layout.preferredWidth: rtLbl.implicitWidth + 28
                        radius: Math.min(15, Math.max(theme.radius, 8))
                        color: active ? theme.colors.selection
                                      : (rtMa.containsMouse ? theme.surfaceAlt : "transparent")
                        Label {
                            id: rtLbl
                            anchors.centerIn: parent
                            text: modelData.label
                            font.pixelSize: theme.fontSize - 1
                            font.weight: active ? Font.DemiBold : Font.Normal
                            color: active ? theme.accent : theme.foreground
                        }
                        MouseArea {
                            id: rtMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: readingModel.viewMode = modelData.key
                        }
                    }
                }

                Item { Layout.fillWidth: true }

                Label {
                    visible: readingModel.viewMode === "reader" && readingModel.selectedUid.length > 0
                    text: "《" + (readingModel.currentBook.title || readingModel.selectedUid) + "》"
                          + " · 第 " + readingModel.selectedChapterNum + " 章"
                    color: theme.muted
                    elide: Text.ElideRight
                    Layout.maximumWidth: 320
                }

                ToolButton {
                    visible: readingModel.viewMode === "reader"
                    text: "章节轨"
                    font.pixelSize: Math.max(11, theme.fontSize - 2)
                    onClicked: readingModel.chapterPanelOpen = !readingModel.chapterPanelOpen
                }

                ToolButton {
                    visible: readingModel.viewMode === "reader"
                    text: "伴读坞"
                    font.pixelSize: Math.max(11, theme.fontSize - 2)
                    onClicked: readingModel.companionPanelOpen = !readingModel.companionPanelOpen
                }

                ToolButton {
                    text: "↻"
                    onClicked: {
                        if (readingModel.viewMode === "shelf") readingModel.refreshShelf()
                        else if (readingModel.viewMode === "catalog") readingModel.refreshCatalog()
                        else if (readingModel.viewMode === "records") readingModel.refreshRecords()
                    }
                }
            }
        }

        StackLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            currentIndex: readingModel.viewMode === "shelf" ? 0
                        : (readingModel.viewMode === "catalog" ? 1
                        : (readingModel.viewMode === "reader" ? 2 : 3))

            // 0: 书架（继续读英雄区 + 封面墙 / 列表）
            Item {
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 20
                    spacing: 14

                    // 继续读英雄区（最近阅读条目）
                    Rectangle {
                        visible: readingModel.shelfRecent.length > 0
                                 && readingModel.shelfQuery.trim().length === 0
                                 && Object.keys(root.bookByUid(readingModel.shelfRecent.length > 0 ? readingModel.shelfRecent[0].uid : "")).length > 0
                        Layout.fillWidth: true
                        Layout.preferredHeight: 142
                        radius: 14
                        clip: true
                        color: theme.surface
                        border.color: theme.border
                        border.width: 1

                        readonly property var recent0: readingModel.shelfRecent.length > 0 ? readingModel.shelfRecent[0] : ({})
                        readonly property var heroBook: root.bookByUid(recent0.uid || "")

                        Rectangle {
                            anchors.fill: parent
                            opacity: 0.10
                            gradient: Gradient {
                                orientation: Gradient.Horizontal
                                GradientStop { position: 0.0; color: root.coverPair(root.heroBook.uid || root.heroRecent.uid || "")[0] }
                                GradientStop { position: 1.0; color: "transparent" }
                            }
                        }

                        RowLayout {
                            anchors.fill: parent
                            anchors.margins: 16
                            spacing: 18

                            // 英雄封面
                            Rectangle {
                                Layout.preferredWidth: 74
                                Layout.preferredHeight: 102
                                radius: 5
                                clip: true
                                gradient: Gradient {
                                    orientation: Gradient.Vertical
                                    GradientStop { position: 0.0; color: root.coverPair(root.heroBook.uid || root.heroRecent.uid || "")[0] }
                                    GradientStop { position: 1.0; color: root.coverPair(root.heroBook.uid || root.heroRecent.uid || "")[1] }
                                }
                                Rectangle { anchors.left: parent.left; anchors.top: parent.top; anchors.bottom: parent.bottom; width: 3; color: Qt.rgba(1, 1, 1, 0.20) }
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
                                        font.pixelSize: 13
                                        font.weight: Font.DemiBold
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
                                    color: theme.accent
                                }
                                Label {
                                    text: "《" + (root.heroBook.title || "") + "》"
                                    font.pixelSize: theme.fontSize + 6
                                    font.weight: Font.DemiBold
                                    color: theme.foreground
                                    elide: Text.ElideRight
                                    Layout.fillWidth: true
                                }
                                Label {
                                    text: "第 " + (root.heroRecent.n || "") + " 章「" + (root.heroRecent.title || "") + "」"
                                          + (root.heroBook.author ? (" · " + root.heroBook.author) : "")
                                    font.pixelSize: Math.max(11, theme.fontSize - 2)
                                    color: theme.muted
                                    elide: Text.ElideRight
                                    Layout.fillWidth: true
                                }
                                Rectangle {
                                    Layout.preferredWidth: 230
                                    Layout.preferredHeight: 5
                                    radius: 3
                                    color: theme.border
                                    Rectangle {
                                        anchors.left: parent.left
                                        anchors.top: parent.top
                                        anchors.bottom: parent.bottom
                                        width: parent.width * Math.min(1, Math.max(0.05,
                                            Number(root.heroRecent.n || 0)
                                            / Math.max(1, Number(root.heroBook.chapters || root.heroBook.chapter_count || 1))))
                                        radius: 3
                                        color: theme.accent
                                    }
                                }
                                Label {
                                    text: "全书第 " + (root.heroRecent.n || "") + " 章 / 共 "
                                          + (root.heroBook.chapters || root.heroBook.chapter_count || "?") + " 章"
                                    font.pixelSize: Math.max(9, theme.fontSize - 3)
                                    color: theme.muted
                                }
                            }

                            Button {
                                id: heroOpenBtn
                                text: "翻开续读"
                                leftPadding: 20
                                rightPadding: 20
                                topPadding: 10
                                bottomPadding: 10
                                background: Rectangle { radius: 22; color: theme.accent }
                                contentItem: Label {
                                    text: heroOpenBtn.text
                                    color: theme.accentForeground
                                    font.weight: Font.DemiBold
                                    horizontalAlignment: Text.AlignHCenter
                                    verticalAlignment: Text.AlignVCenter
                                }
                                onClicked: readingModel.openBook(root.heroRecent.uid || "",
                                                                   Number(root.heroRecent.n || 0))
                            }
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 12
                        TextField {
                            Layout.preferredWidth: 380
                            placeholderText: "搜书架（书名、作者、分类、UID）…"
                            text: readingModel.shelfQuery
                            onTextChanged: readingModel.shelfQuery = text
                        }
                        Label {
                            text: (readingModel.busy && readingModel.shelfBooks.length === 0)
                                  ? "正在读取书架…"
                                  : (readingModel.filteredShelfBooks.length + " 本可读")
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
                        Rectangle {
                            Layout.preferredHeight: 30
                            Layout.preferredWidth: vtRow.implicitWidth + 8
                            radius: 15
                            color: theme.surface
                            border.color: theme.border
                            border.width: 1
                            RowLayout {
                                id: vtRow
                                anchors.centerIn: parent
                                spacing: 2
                                Repeater {
                                    model: [{ v: false, t: "封面墙" }, { v: true, t: "列表" }]
                                    delegate: Rectangle {
                                        required property var modelData
                                        readonly property bool active: root.shelfListMode === modelData.v
                                        Layout.preferredWidth: vtLbl.implicitWidth + 24
                                        Layout.preferredHeight: 24
                                        radius: 12
                                        color: active ? theme.accent : "transparent"
                                        Label {
                                            id: vtLbl
                                            anchors.centerIn: parent
                                            text: modelData.t
                                            font.pixelSize: Math.max(10, theme.fontSize - 2)
                                            font.weight: active ? Font.DemiBold : Font.Normal
                                            color: active ? theme.accentForeground : theme.muted
                                        }
                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: root.shelfListMode = modelData.v
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // 封面墙
                    GridView {
                        visible: !root.shelfListMode
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        cellWidth: Math.max(170, Math.floor(width / Math.max(2, Math.floor(width / 205))))
                        cellHeight: 224
                        model: readingModel.filteredShelfBooks
                        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                        delegate: Item {
                            required property var modelData
                            width: GridView.view.cellWidth
                            height: GridView.view.cellHeight

                            ColumnLayout {
                                anchors.fill: parent
                                anchors.margins: 8
                                spacing: 0

                                Rectangle {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 128
                                    radius: 8
                                    clip: true
                                    gradient: Gradient {
                                        orientation: Gradient.Vertical
                                        GradientStop { position: 0.0; color: root.coverPair(modelData.uid || modelData.title || "")[0] }
                                        GradientStop { position: 1.0; color: root.coverPair(modelData.uid || modelData.title || "")[1] }
                                    }
                                    Rectangle { anchors.left: parent.left; anchors.top: parent.top; anchors.bottom: parent.bottom; width: 4; color: Qt.rgba(1, 1, 1, 0.18) }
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
                                            font.pixelSize: theme.fontSize + 1
                                            font.weight: Font.DemiBold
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
                                            color: Qt.rgba(1, 1, 1, 0.75)
                                            visible: (modelData.subject || "").length > 0
                                        }
                                    }
                                    MouseArea {
                                        id: covMa
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: readingModel.openBook(modelData.uid || "", 0)
                                    }
                                }

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    Layout.topMargin: 8
                                    spacing: 2
                                    Label {
                                        text: modelData.title || modelData.uid
                                        font.pixelSize: theme.fontSize
                                        font.weight: Font.DemiBold
                                        color: theme.foreground
                                        elide: Text.ElideRight
                                        Layout.fillWidth: true
                                    }
                                    RowLayout {
                                        Layout.fillWidth: true
                                        Label {
                                            text: root.shelfMeta(modelData)
                                            font.pixelSize: Math.max(10, theme.fontSize - 3)
                                            color: theme.accent
                                            Layout.fillWidth: true
                                        }
                                        Label {
                                            visible: readingModel.shelfRecent.length > 0
                                                     && readingModel.shelfRecent[0].uid === modelData.uid
                                            text: "读至第 " + (readingModel.shelfRecent.length > 0 ? readingModel.shelfRecent[0].n : "") + " 章"
                                            font.pixelSize: Math.max(9, theme.fontSize - 3)
                                            font.weight: Font.DemiBold
                                            color: theme.accent
                                        }
                                    }
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: readingModel.openBook(modelData.uid || "", 0)
                                }
                            }
                        }
                    }

                    // 列表
                    ListView {
                        visible: root.shelfListMode
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        model: readingModel.filteredShelfBooks
                        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                        delegate: Rectangle {
                            required property var modelData
                            width: ListView.view.width
                            height: 52
                            color: rowMa.containsMouse ? theme.surfaceAlt : "transparent"

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 14
                                anchors.rightMargin: 14
                                spacing: 12
                                Rectangle {
                                    Layout.preferredWidth: 5
                                    Layout.preferredHeight: 30
                                    radius: 2
                                    color: root.coverPair(modelData.uid || modelData.title || "")[0]
                                }
                                Label {
                                    text: modelData.title || modelData.uid || ""
                                    font.weight: Font.DemiBold
                                    color: theme.foreground
                                    elide: Text.ElideRight
                                    Layout.fillWidth: true
                                }
                                Label { text: modelData.author || "未知作者"; Layout.preferredWidth: 160; color: theme.muted; elide: Text.ElideRight }
                                Label { text: root.shelfMeta(modelData); Layout.preferredWidth: 150; color: theme.accent }
                                Label { text: modelData.subject || ""; Layout.preferredWidth: 100; color: theme.muted; elide: Text.ElideRight }
                            }
                            Rectangle { anchors.bottom: parent.bottom; anchors.left: parent.left; anchors.right: parent.right; height: 1; color: theme.border }
                            MouseArea {
                                id: rowMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: readingModel.openBook(modelData.uid || "", 0)
                            }
                        }
                    }

                    Label {
                        visible: !readingModel.busy && readingModel.filteredShelfBooks.length === 0
                        Layout.alignment: Qt.AlignHCenter
                        text: readingModel.shelfBooks.length === 0 ? "书架还是空的" : "没有匹配的书，换个关键词试试"
                        color: theme.muted
                    }
                }
            }

            // 1: 书目（精修长表 + 分类筛选）
            Item {
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 20
                    spacing: 12

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 10
                        TextField {
                            id: catSearchField
                            Layout.preferredWidth: 400
                            placeholderText: "按书名、作者或分类搜索全库书目…"
                            text: readingModel.catalogQuery
                            onTextChanged: readingModel.catalogQuery = text
                            onAccepted: readingModel.refreshCatalog()
                        }
                        Button {
                            text: "查询"
                            flat: true
                            onClicked: readingModel.refreshCatalog()
                        }
                        Label {
                            text: "共 " + readingModel.catalogBooks.length + " 条"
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
                                color: active ? theme.colors.selection : (chipMa.containsMouse ? theme.surfaceAlt : theme.surface)
                                border.color: active ? theme.accent : theme.border
                                border.width: 1
                                Label {
                                    id: chipLbl
                                    anchors.centerIn: parent
                                    text: modelData === "__all__" ? "全部分类" : String(modelData)
                                    font.pixelSize: Math.max(10, theme.fontSize - 2)
                                    font.weight: active ? Font.DemiBold : Font.Normal
                                    color: active ? theme.accent : theme.muted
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

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        radius: 12
                        color: theme.surface
                        border.color: theme.border
                        border.width: 1
                        clip: true

                        ColumnLayout {
                            anchors.fill: parent
                            spacing: 0

                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 34
                                color: theme.surfaceAlt
                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 16
                                    anchors.rightMargin: 16
                                    spacing: 12
                                    Label { text: "编号"; Layout.preferredWidth: 84; font.pixelSize: Math.max(9, theme.fontSize - 3); color: theme.muted }
                                    Label { text: "书名"; Layout.fillWidth: true; font.pixelSize: Math.max(9, theme.fontSize - 3); color: theme.muted }
                                    Label { text: "作者"; Layout.preferredWidth: 170; font.pixelSize: Math.max(9, theme.fontSize - 3); color: theme.muted }
                                    Label { text: "章数"; Layout.preferredWidth: 68; font.pixelSize: Math.max(9, theme.fontSize - 3); color: theme.muted }
                                    Label { text: "字数"; Layout.preferredWidth: 96; font.pixelSize: Math.max(9, theme.fontSize - 3); color: theme.muted }
                                    Label { text: "分类"; Layout.preferredWidth: 110; font.pixelSize: Math.max(9, theme.fontSize - 3); color: theme.muted }
                                    Label { text: "操作"; Layout.preferredWidth: 76; horizontalAlignment: Text.AlignRight; font.pixelSize: Math.max(9, theme.fontSize - 3); color: theme.muted }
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
                                    color: cMa.containsMouse ? theme.colors.selection : "transparent"

                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: 16
                                        anchors.rightMargin: 16
                                        spacing: 12
                                        Label { text: modelData.uid || ""; Layout.preferredWidth: 84; color: theme.accent; font.pixelSize: Math.max(10, theme.fontSize - 2) }
                                        Label {
                                            text: modelData.title || ""
                                            Layout.fillWidth: true
                                            elide: Text.ElideRight
                                            color: theme.foreground
                                            font.weight: Font.DemiBold
                                        }
                                        Label { text: modelData.author || ""; Layout.preferredWidth: 170; color: theme.muted; elide: Text.ElideRight }
                                        Label { text: (modelData.chapters || modelData.chapter_count || 0) + " 章"; Layout.preferredWidth: 68; color: theme.muted }
                                        Label { text: root.formatChars(modelData.chars); Layout.preferredWidth: 96; color: theme.muted }
                                        Label { text: modelData.subject || modelData.category || ""; Layout.preferredWidth: 110; color: theme.muted; elide: Text.ElideRight }
                                        Rectangle {
                                            Layout.preferredWidth: 62
                                            Layout.preferredHeight: 26
                                            radius: 13
                                            color: cMa.containsMouse ? theme.accent : "transparent"
                                            border.color: cMa.containsMouse ? theme.accent : theme.border
                                            border.width: 1
                                            Label {
                                                anchors.centerIn: parent
                                                text: "翻开"
                                                font.pixelSize: Math.max(10, theme.fontSize - 2)
                                                font.weight: Font.DemiBold
                                                color: cMa.containsMouse ? theme.accentForeground : theme.foreground
                                            }
                                        }
                                    }
                                    Rectangle { anchors.bottom: parent.bottom; anchors.left: parent.left; anchors.right: parent.right; height: 1; color: theme.border }
                                    MouseArea {
                                        id: cMa
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: readingModel.openBook(modelData.uid || "", 0)
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // 2: 阅读（新框架：章节轨 + 纸面正文 + 伴读坞）
            Item {
                RowLayout {
                    anchors.fill: parent
                    anchors.margins: 14
                    spacing: 14

                    // 章节轨
                    Rectangle {
                        visible: readingModel.chapterPanelOpen
                        Layout.preferredWidth: 248
                        Layout.fillHeight: true
                        radius: 14
                        color: theme.surface
                        border.color: theme.border
                        border.width: 1
                        clip: true

                        ColumnLayout {
                            anchors.fill: parent
                            spacing: 0

                            RowLayout {
                                Layout.fillWidth: true
                                Layout.margins: 12
                                spacing: 10

                                Rectangle {
                                    Layout.preferredWidth: 38
                                    Layout.preferredHeight: 50
                                    radius: 4
                                    clip: true
                                    gradient: Gradient {
                                        orientation: Gradient.Vertical
                                        GradientStop { position: 0.0; color: root.coverPair(readingModel.selectedUid || readingModel.currentBook.title || "")[0] }
                                        GradientStop { position: 1.0; color: root.coverPair(readingModel.selectedUid || readingModel.currentBook.title || "")[1] }
                                    }
                                    Label {
                                        anchors.centerIn: parent
                                        width: parent.width - 8
                                        text: readingModel.currentBook.title || ""
                                        font.pixelSize: 8
                                        font.weight: Font.DemiBold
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

                            Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: theme.border }

                            ListView {
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                clip: true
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
                                    radius: 8
                                    color: sel ? theme.colors.selection : (chMa.containsMouse ? theme.surfaceAlt : "transparent")

                                    RowLayout {
                                        id: chCol
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.verticalCenter: parent.verticalCenter
                                        anchors.leftMargin: 12
                                        anchors.rightMargin: 10
                                        spacing: 9

                                        Rectangle {
                                            Layout.preferredWidth: 9
                                            Layout.preferredHeight: 9
                                            radius: 5
                                            color: (sel || done) ? theme.accent : "transparent"
                                            border.color: (sel || done) ? theme.accent : theme.muted
                                            border.width: 2
                                        }

                                        ColumnLayout {
                                            Layout.fillWidth: true
                                            spacing: 2
                                            Label {
                                                text: modelData.title || modelData.stem || ("第 " + chNum + " 章")
                                                font.weight: sel ? Font.DemiBold : Font.Normal
                                                color: sel ? theme.foreground : (done ? theme.foreground : theme.muted)
                                                elide: Text.ElideRight
                                                Layout.fillWidth: true
                                            }
                                            Label {
                                                text: (modelData.minutes || 1) + " 分钟"
                                                      + (modelData.has_map ? " · 含导图" : "")
                                                      + (modelData.note_count > 0 ? (" · " + modelData.note_count + " 批注") : "")
                                                font.pixelSize: Math.max(9, theme.fontSize - 3)
                                                color: sel ? theme.accent : theme.muted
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
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        radius: 16
                        color: theme.surfaceAlt
                        border.color: theme.border
                        border.width: 1
                        clip: true

                        Rectangle {
                            anchors.fill: parent
                            anchors.margins: 20
                            radius: 10
                            color: theme.surface
                            border.color: theme.border
                            border.width: 1
                            clip: true

                            ColumnLayout {
                                anchors.fill: parent
                                anchors.margins: 26
                                spacing: 0

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 8
                                    Label { text: readingModel.currentBook.title || ""; color: theme.muted; font.pixelSize: Math.max(10, theme.fontSize - 2) }
                                    Label { text: readingModel.currentBook.subject || readingModel.currentBook.category || ""; color: theme.muted; font.pixelSize: Math.max(10, theme.fontSize - 2) }
                                    Rectangle {
                                        visible: (readingModel.readingProfile.name || "").length > 0
                                        width: profLbl.implicitWidth + 18
                                        height: 22
                                        radius: 11
                                        color: theme.colors.selection
                                        Label {
                                            id: profLbl
                                            anchors.centerIn: parent
                                            text: readingModel.readingProfile.name || ""
                                            font.pixelSize: Math.max(9, theme.fontSize - 3)
                                            font.weight: Font.DemiBold
                                            color: theme.accent
                                        }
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
                                    font.pixelSize: theme.fontSize + 13
                                    font.weight: Font.DemiBold
                                    color: theme.foreground
                                    wrapMode: Text.Wrap
                                    Layout.fillWidth: true
                                    Layout.topMargin: 10
                                }

                                RowLayout {
                                    visible: readingModel.chapterBlocks.length > 0
                                    Layout.fillWidth: true
                                    Layout.topMargin: 8
                                    Layout.bottomMargin: 14
                                    spacing: 18
                                    Label { text: "<b>" + root.formatChars(readingModel.chapterInfo.chars) + "</b>"; textFormat: Text.RichText; color: theme.muted }
                                    Label { text: "<b>约 " + (readingModel.chapterInfo.minutes || 1) + " 分钟</b>"; textFormat: Text.RichText; color: theme.muted }
                                    Label { text: "<b>" + readingModel.chapterParas + " 段</b>"; textFormat: Text.RichText; color: theme.muted }
                                    Label {
                                        visible: readingModel.chapterTerms.length > 0
                                        text: "术语高亮已开启"
                                        color: theme.accent
                                        font.pixelSize: Math.max(10, theme.fontSize - 2)
                                    }
                                }

                                Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: theme.border; visible: readingModel.chapterBlocks.length > 0 }

                                Flickable {
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    Layout.topMargin: 14
                                    contentWidth: width
                                    contentHeight: blocksCol.implicitHeight + 12
                                    clip: true
                                    ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                                    ColumnLayout {
                                        id: blocksCol
                                        width: Math.min(parent.width, 640)
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        anchors.top: parent.top
                                        spacing: 14

                                        Repeater {
                                            model: readingModel.chapterBlocks
                                            delegate: Item {
                                                required property var modelData
                                                Layout.fillWidth: true
                                                implicitHeight: blkCol.implicitHeight
                                                readonly property string bk: String(modelData.kind || "paragraph")
                                                readonly property string btext: String(modelData.clean_text || modelData.text || "")

                                                ColumnLayout {
                                                    id: blkCol
                                                    anchors.left: parent.left
                                                    anchors.right: parent.right
                                                    spacing: 2

                                                    Label {
                                                        visible: parent.parent.bk === "heading" && parent.parent.btext.length > 0
                                                        Layout.fillWidth: true
                                                        text: parent.parent.btext
                                                        textFormat: Text.PlainText
                                                        font.pixelSize: theme.fontSize + 3
                                                        font.weight: Font.DemiBold
                                                        color: theme.foreground
                                                        wrapMode: Text.Wrap
                                                    }
                                                    Label {
                                                        visible: parent.parent.bk === "paragraph" || parent.parent.bk === "list"
                                                        Layout.fillWidth: true
                                                        text: root.richText(parent.parent.btext)
                                                        textFormat: Text.RichText
                                                        font.pixelSize: theme.fontSize + 2
                                                        lineHeight: 1.55
                                                        color: theme.foreground
                                                        wrapMode: Text.Wrap
                                                    }
                                                    RowLayout {
                                                        visible: parent.parent.bk === "quote"
                                                        Layout.fillWidth: true
                                                        spacing: 10
                                                        Rectangle { Layout.preferredWidth: 3; Layout.fillHeight: true; color: theme.accent }
                                                        Label {
                                                            Layout.fillWidth: true
                                                            text: root.richText(parent.parent.btext)
                                                            textFormat: Text.RichText
                                                            font.pixelSize: theme.fontSize + 1
                                                            font.italic: true
                                                            lineHeight: 1.5
                                                            color: theme.muted
                                                            wrapMode: Text.Wrap
                                                        }
                                                    }
                                                    Label {
                                                        visible: parent.parent.bk === "footnote" && parent.parent.btext.length > 0
                                                        Layout.fillWidth: true
                                                        text: parent.parent.btext
                                                        font.pixelSize: Math.max(10, theme.fontSize - 2)
                                                        lineHeight: 1.4
                                                        color: theme.muted
                                                        wrapMode: Text.Wrap
                                                    }
                                                    Label {
                                                        visible: (parent.parent.bk === "code" || parent.parent.bk === "table") && parent.parent.btext.length > 0
                                                        Layout.fillWidth: true
                                                        text: parent.parent.btext
                                                        font.pixelSize: Math.max(10, theme.fontSize - 2)
                                                        color: theme.muted
                                                        wrapMode: Text.Wrap
                                                    }
                                                    Label {
                                                        visible: parent.parent.bk === "image" && parent.parent.btext.length > 0
                                                        Layout.fillWidth: true
                                                        text: parent.parent.btext
                                                        font.pixelSize: Math.max(9, theme.fontSize - 3)
                                                        font.italic: true
                                                        color: theme.muted
                                                        wrapMode: Text.Wrap
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }

                                Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: theme.border; visible: readingModel.chapterBlocks.length > 0 }

                                RowLayout {
                                    visible: readingModel.chapterBlocks.length > 0
                                    Layout.fillWidth: true
                                    Layout.topMargin: 10
                                    spacing: 12

                                    ToolButton {
                                        text: "上一章"
                                        enabled: root.chapterIndex() > 0
                                        onClicked: { const n = root.neighborChapter(-1); if (n > 0) readingModel.selectChapter(n) }
                                    }
                                    Rectangle {
                                        Layout.fillWidth: true
                                        Layout.preferredHeight: 5
                                        radius: 3
                                        color: theme.border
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
                                    ToolButton {
                                        text: "下一章"
                                        enabled: root.chapterIndex() >= 0 && root.chapterIndex() < readingModel.chapters.length - 1
                                        onClicked: { const n = root.neighborChapter(1); if (n > 0) readingModel.selectChapter(n) }
                                    }
                                }
                            }
                        }
                    }

                    // 伴读坞（默认全开：三态与后置工具无设置开关区）
                    Rectangle {
                        visible: readingModel.companionPanelOpen && readingModel.selectedUid.length > 0
                        Layout.preferredWidth: 330
                        Layout.fillHeight: true
                        radius: 14
                        color: theme.surface
                        border.color: theme.border
                        border.width: 1
                        clip: true

                        Flickable {
                            anchors.fill: parent
                            contentWidth: width
                            contentHeight: dockCol.implicitHeight + 28
                            clip: true
                            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                            ColumnLayout {
                                id: dockCol
                                width: parent.width - 32
                                anchors.horizontalCenter: parent.horizontalCenter
                                anchors.top: parent.top
                                anchors.topMargin: 14
                                spacing: 11

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 9
                                    Rectangle {
                                        Layout.preferredWidth: 30
                                        Layout.preferredHeight: 30
                                        radius: 15
                                        color: theme.accent
                                        Label {
                                            anchors.centerIn: parent
                                            text: "伴"
                                            font.pixelSize: theme.fontSize
                                            font.weight: Font.DemiBold
                                            color: theme.accentForeground
                                        }
                                    }
                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 1
                                        Label { text: "伴读坞"; font.weight: Font.DemiBold; color: theme.foreground }
                                        Label {
                                            text: (readingModel.readingProfile.name || "本章") + " · 本章三态"
                                            font.pixelSize: Math.max(9, theme.fontSize - 3)
                                            color: theme.muted
                                        }
                                    }
                                    ToolButton {
                                        text: "收起"
                                        font.pixelSize: Math.max(10, theme.fontSize - 2)
                                        onClicked: readingModel.companionPanelOpen = false
                                    }
                                }

                                // 三态分段
                                Rectangle {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 34
                                    radius: 17
                                    color: theme.surfaceAlt
                                    border.color: theme.border
                                    border.width: 1
                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.margins: 3
                                        spacing: 2
                                        Repeater {
                                            model: [
                                                { key: "before", t: "读前导读" },
                                                { key: "during", t: "读中旁批" },
                                                { key: "after", t: "读后复盘" }
                                            ]
                                            delegate: Rectangle {
                                                required property var modelData
                                                readonly property bool active: root.companionState === modelData.key
                                                Layout.fillWidth: true
                                                Layout.fillHeight: true
                                                radius: 13
                                                color: active ? theme.accent : "transparent"
                                                Label {
                                                    anchors.centerIn: parent
                                                    text: modelData.t
                                                    font.pixelSize: Math.max(10, theme.fontSize - 2)
                                                    font.weight: active ? Font.DemiBold : Font.Normal
                                                    color: active ? theme.accentForeground : theme.muted
                                                }
                                                MouseArea {
                                                    anchors.fill: parent
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: root.companionState = modelData.key
                                                }
                                            }
                                        }
                                    }
                                }

                                // 状态卡
                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 7
                                    Label {
                                        text: root.stateTitle()
                                        font.pixelSize: Math.max(11, theme.fontSize - 2)
                                        font.weight: Font.DemiBold
                                        color: theme.accent
                                    }
                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 9
                                        Rectangle { Layout.preferredWidth: 3; Layout.fillHeight: true; color: theme.accent }
                                        Label {
                                            Layout.fillWidth: true
                                            text: root.stateQuote()
                                            font.pixelSize: theme.fontSize + 1
                                            lineHeight: 1.5
                                            color: theme.foreground
                                            wrapMode: Text.Wrap
                                        }
                                    }
                                    Label {
                                        visible: root.stateBody().length > 0
                                        Layout.fillWidth: true
                                        text: root.stateBody()
                                        font.pixelSize: Math.max(11, theme.fontSize - 2)
                                        lineHeight: 1.55
                                        color: theme.muted
                                        wrapMode: Text.Wrap
                                    }
                                    Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: theme.border; visible: root.stateQ().length > 0 }
                                    Label {
                                        visible: root.stateQ().length > 0
                                        Layout.fillWidth: true
                                        text: "想一想　" + root.stateQ()
                                        font.pixelSize: Math.max(11, theme.fontSize - 2)
                                        lineHeight: 1.55
                                        color: theme.foreground
                                        wrapMode: Text.Wrap
                                    }
                                }

                                // 后置工具签（默认全开，可点击切换）
                                Flow {
                                    visible: readingModel.postTools.length > 0
                                    Layout.fillWidth: true
                                    spacing: 7
                                    Repeater {
                                        model: readingModel.postTools
                                        delegate: Rectangle {
                                            required property var modelData
                                            readonly property bool on: readingModel.toolEnabled(modelData.key || "")
                                            width: toolLbl.implicitWidth + 22
                                            height: 27
                                            radius: 13
                                            color: on ? theme.colors.selection : "transparent"
                                            border.color: on ? theme.accent : theme.border
                                            border.width: 1
                                            Label {
                                                id: toolLbl
                                                anchors.centerIn: parent
                                                text: (modelData.label || modelData.title || modelData.key || "") + " " + (parent.on ? "已开" : "已关")
                                                font.pixelSize: Math.max(9, theme.fontSize - 3)
                                                font.weight: parent.on ? Font.DemiBold : Font.Normal
                                                color: parent.on ? theme.accent : theme.muted
                                            }
                                            MouseArea {
                                                anchors.fill: parent
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: readingModel.toggleTool(modelData.key || "")
                                            }
                                        }
                                    }
                                }

                                Button {
                                    id: genCompBtn
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 38
                                    enabled: !readingModel.generatingCompanion
                                    text: readingModel.generatingCompanion ? "正在生成…" : "生成本章三态伴读稿"
                                    background: Rectangle { radius: 10; color: theme.accent }
                                    contentItem: Label {
                                        text: genCompBtn.text
                                        color: theme.accentForeground
                                        font.weight: Font.DemiBold
                                        horizontalAlignment: Text.AlignHCenter
                                        verticalAlignment: Text.AlignVCenter
                                    }
                                    onClicked: readingModel.generateCompanion()
                                }
                                Button {
                                    id: genMapBtn
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 38
                                    enabled: !readingModel.generatingCompanion
                                    text: "生成章节导图"
                                    background: Rectangle {
                                        radius: 10
                                        color: genMapBtn.hovered ? theme.colors.selection : theme.surfaceAlt
                                        border.color: theme.border
                                        border.width: 1
                                    }
                                    contentItem: Label {
                                        text: genMapBtn.text
                                        color: theme.foreground
                                        horizontalAlignment: Text.AlignHCenter
                                        verticalAlignment: Text.AlignVCenter
                                    }
                                    onClicked: readingModel.generateChapterMap()
                                }

                                Label {
                                    Layout.fillWidth: true
                                    text: readingModel.readingProfile.goal || ""
                                    font.pixelSize: Math.max(9, theme.fontSize - 3)
                                    lineHeight: 1.45
                                    color: theme.muted
                                    wrapMode: Text.Wrap
                                    maximumLineCount: 3
                                    elide: Text.ElideRight
                                }
                            }
                        }
                    }
                }
            }

            // 3: Native Records log
            Item {
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 20
                    spacing: 12

                    Label {
                        text: "伴读操作日志（" + readingModel.recordsLogs.length + "）"
                        font.pixelSize: theme.fontSize + 2
                        font.bold: true
                        color: theme.foreground
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        radius: 12
                        color: theme.surface
                        border.color: theme.border
                        border.width: 1
                        clip: true

                        ListView {
                            anchors.fill: parent
                            clip: true
                            model: readingModel.recordsLogs
                            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                            delegate: Rectangle {
                                required property var modelData
                                width: ListView.view.width
                                height: 42
                                color: "transparent"
                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 12
                                    anchors.rightMargin: 12
                                    spacing: 10
                                    Label { text: modelData.at || modelData.ts || ""; Layout.preferredWidth: 160; color: theme.muted; font.pixelSize: Math.max(10, theme.fontSize - 2) }
                                    Label { text: modelData.kind || modelData.action || ""; Layout.preferredWidth: 120; color: theme.accent }
                                    Label { text: modelData.detail || modelData.message || modelData.uid || ""; Layout.fillWidth: true; elide: Text.ElideRight; color: theme.foreground }
                                }
                                Rectangle { anchors.bottom: parent.bottom; anchors.left: parent.left; anchors.right: parent.right; height: 1; color: theme.border }
                            }
                        }

                        Label {
                            anchors.centerIn: parent
                            visible: readingModel.recordsLogs.length === 0
                            text: "暂无操作日志"
                            color: theme.muted
                        }
                    }
                }
            }
        }
    }
}
