import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

Item {
    id: root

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
        if (v >= 10000) return (v / 10000).toFixed(1) + " 万字"
        return v + " 字"
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        // Native reading mode bar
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
                        Layout.preferredWidth: rtLbl.implicitWidth + 24
                        radius: Math.min(6, Math.max(theme.radius, 3))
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
                    text: "目录"
                    font.pixelSize: Math.max(11, theme.fontSize - 2)
                    onClicked: readingModel.chapterPanelOpen = !readingModel.chapterPanelOpen
                }

                ToolButton {
                    visible: readingModel.viewMode === "reader"
                    text: "伴读"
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

            // 0: Native Shelf grid
            Item {
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 20
                    spacing: 14

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 12
                        TextField {
                            Layout.preferredWidth: 320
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
                    }

                    GridView {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        cellWidth: Math.max(210, Math.floor(width / Math.max(2, Math.floor(width / 230))))
                        cellHeight: 148
                        model: readingModel.filteredShelfBooks
                        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                        delegate: Item {
                            required property var modelData
                            width: GridView.view.cellWidth
                            height: GridView.view.cellHeight

                            Rectangle {
                                anchors.fill: parent
                                anchors.margins: 7
                                radius: Math.min(10, Math.max(theme.radius, 5))
                                color: bkMa.containsMouse ? theme.surfaceAlt : theme.surface
                                border.color: theme.border
                                border.width: 1

                                Rectangle {
                                    anchors.left: parent.left
                                    anchors.top: parent.top
                                    anchors.bottom: parent.bottom
                                    width: 5
                                    color: modelData.cloth || modelData.color || theme.accent
                                }

                                ColumnLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 16
                                    anchors.rightMargin: 12
                                    anchors.topMargin: 12
                                    anchors.bottomMargin: 12
                                    spacing: 5

                                    Label {
                                        text: modelData.title || modelData.uid
                                        font.pixelSize: theme.fontSize + 1
                                        font.weight: Font.DemiBold
                                        color: theme.foreground
                                        wrapMode: Text.Wrap
                                        maximumLineCount: 2
                                        elide: Text.ElideRight
                                        Layout.fillWidth: true
                                    }
                                    Label {
                                        text: modelData.author || "未知作者"
                                        font.pixelSize: Math.max(10, theme.fontSize - 2)
                                        color: theme.muted
                                        elide: Text.ElideRight
                                        Layout.fillWidth: true
                                    }
                                    Item { Layout.fillHeight: true }
                                    RowLayout {
                                        Layout.fillWidth: true
                                        Label {
                                            text: (modelData.chapter_count || modelData.chapters || 0) + " 章 · " + root.formatChars(modelData.chars)
                                            font.pixelSize: Math.max(10, theme.fontSize - 3)
                                            color: theme.accent
                                            Layout.fillWidth: true
                                        }
                                        Label {
                                            visible: (modelData.subject || "").length > 0
                                            text: modelData.subject || ""
                                            font.pixelSize: Math.max(9, theme.fontSize - 4)
                                            color: theme.muted
                                        }
                                    }
                                }

                                MouseArea {
                                    id: bkMa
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

            // 1: Native Catalog table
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
                            Layout.preferredWidth: 320
                            placeholderText: "按书名、作者或分类搜索全库书目…"
                            text: readingModel.catalogQuery
                            onTextChanged: readingModel.catalogQuery = text
                            onAccepted: readingModel.refreshCatalog()
                        }
                        Button {
                            text: "查询"
                            onClicked: readingModel.refreshCatalog()
                        }
                        Label {
                            text: "共 " + readingModel.catalogBooks.length + " 条"
                            color: theme.muted
                        }
                        Item { Layout.fillWidth: true }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        radius: Math.min(10, Math.max(theme.radius, 5))
                        color: theme.surface
                        border.color: theme.border
                        border.width: 1

                        ListView {
                            anchors.fill: parent
                            clip: true
                            model: readingModel.catalogBooks
                            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                            delegate: Rectangle {
                                required property var modelData
                                width: ListView.view.width
                                height: 44
                                color: cMa.containsMouse ? theme.surfaceAlt : "transparent"

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 14
                                    anchors.rightMargin: 14
                                    spacing: 12
                                    Label { text: modelData.uid || ""; Layout.preferredWidth: 68; color: theme.accent }
                                    Label { text: modelData.title || ""; Layout.fillWidth: true; elide: Text.ElideRight; color: theme.foreground }
                                    Label { text: modelData.author || ""; Layout.preferredWidth: 160; elide: Text.ElideRight; color: theme.muted }
                                    Label { text: (modelData.chapters || 0) + " 章"; Layout.preferredWidth: 72; color: theme.muted }
                                    Button {
                                        text: "翻开"
                                        flat: true
                                        onClicked: readingModel.openBook(modelData.uid || "", 0)
                                    }
                                }
                                Rectangle { anchors.bottom: parent.bottom; anchors.left: parent.left; anchors.right: parent.right; height: 1; color: theme.border }
                                MouseArea {
                                    id: cMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    acceptedButtons: Qt.NoButton
                                }
                            }
                        }
                    }
                }
            }

            // 2: Native 3-pane Reader Studio (Chapter Tree | Borderless WebEngine Canvas | Companion & Post-Tools)
            Item {
                RowLayout {
                    anchors.fill: parent
                    spacing: 0

                    // Left: Native Chapter Tree
                    Rectangle {
                        visible: readingModel.chapterPanelOpen
                        Layout.preferredWidth: 260
                        Layout.fillHeight: true
                        color: theme.surface

                        Rectangle { anchors.right: parent.right; anchors.top: parent.top; anchors.bottom: parent.bottom; width: 1; color: theme.border }

                        ColumnLayout {
                            anchors.fill: parent
                            spacing: 0
                            ColumnLayout {
                                Layout.fillWidth: true
                                Layout.margins: 12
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
                                    font.pixelSize: Math.max(10, theme.fontSize - 2)
                                    color: theme.muted
                                    elide: Text.ElideRight
                                    Layout.fillWidth: true
                                }
                            }
                            Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: theme.border }

                            ListView {
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                clip: true
                                model: readingModel.chapters
                                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                                delegate: Rectangle {
                                    required property var modelData
                                    readonly property int chNum: Number(modelData.n || modelData.ordinal || 0)
                                    readonly property bool sel: chNum === readingModel.selectedChapterNum
                                    width: ListView.view.width
                                    height: chCol.implicitHeight + 16
                                    color: sel ? theme.colors.selection : (chMa.containsMouse ? theme.surfaceAlt : "transparent")
                                    Rectangle {
                                        visible: sel
                                        anchors.left: parent.left
                                        anchors.top: parent.top
                                        anchors.bottom: parent.bottom
                                        width: 3
                                        color: theme.accent
                                    }
                                    ColumnLayout {
                                        id: chCol
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.verticalCenter: parent.verticalCenter
                                        anchors.leftMargin: 12
                                        anchors.rightMargin: 10
                                        spacing: 2
                                        Label {
                                            text: (modelData.title || modelData.stem || ("第 " + chNum + " 章"))
                                            font.weight: sel ? Font.DemiBold : Font.Normal
                                            color: theme.foreground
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

                    // Center: Borderless WebEngine canvas for chapter text & diagram_renderer.js blueprints
                    Item {
                        Layout.fillWidth: true
                        Layout.fillHeight: true

                        Loader {
                            id: readerCanvasLoader
                            anchors.fill: parent
                            active: readingModel.selectedChapterUrl.length > 0 && backend.activeTab === "reading"
                            source: active ? "qrc:/WebWorkspacePage.qml" : ""
                        }

                        Label {
                            anchors.centerIn: parent
                            visible: readingModel.selectedChapterUrl.length === 0
                            text: "从「书架」或「书目」选择一本书开始阅读"
                            color: theme.muted
                        }
                    }

                    // Right: Native Companion & Per-Type Post-Tools Inspector (PR #73)
                    Rectangle {
                        visible: readingModel.companionPanelOpen && readingModel.selectedUid.length > 0
                        Layout.preferredWidth: 290
                        Layout.fillHeight: true
                        color: theme.surface

                        Rectangle { anchors.left: parent.left; anchors.top: parent.top; anchors.bottom: parent.bottom; width: 1; color: theme.border }

                        Flickable {
                            anchors.fill: parent
                            contentWidth: width
                            contentHeight: cpCol.implicitHeight + 32
                            clip: true
                            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                            ColumnLayout {
                                id: cpCol
                                width: parent.width - 24
                                anchors.horizontalCenter: parent.horizontalCenter
                                anchors.top: parent.top
                                anchors.topMargin: 14
                                spacing: 14

                                // Book type badge
                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 4
                                    Label {
                                        text: "伴读与书型工具"
                                        font.weight: Font.DemiBold
                                        color: theme.foreground
                                    }
                                    Rectangle {
                                        visible: (readingModel.readingProfile.name || "").length > 0
                                        Layout.fillWidth: true
                                        implicitHeight: profCol.implicitHeight + 16
                                        radius: Math.min(8, Math.max(theme.radius, 4))
                                        color: theme.surfaceAlt
                                        border.color: theme.border
                                        border.width: 1
                                        ColumnLayout {
                                            id: profCol
                                            anchors.left: parent.left
                                            anchors.right: parent.right
                                            anchors.verticalCenter: parent.verticalCenter
                                            anchors.margins: 10
                                            spacing: 3
                                            Label {
                                                text: (readingModel.readingProfile.name || "")
                                                      + (readingModel.readingProfile.adler_category ? (" · " + readingModel.readingProfile.adler_category) : "")
                                                font.pixelSize: Math.max(10, theme.fontSize - 2)
                                                font.weight: Font.DemiBold
                                                color: theme.accent
                                                wrapMode: Text.Wrap
                                                Layout.fillWidth: true
                                            }
                                            Label {
                                                text: readingModel.readingProfile.goal || ""
                                                font.pixelSize: Math.max(10, theme.fontSize - 3)
                                                color: theme.muted
                                                wrapMode: Text.Wrap
                                                Layout.fillWidth: true
                                            }
                                        }
                                    }
                                }

                                // Companion switches
                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 4
                                    Label { text: "伴读开关"; font.pixelSize: Math.max(11, theme.fontSize - 2); font.weight: Font.DemiBold; color: theme.muted }
                                    Repeater {
                                        model: [
                                            { key: "companion_before", label: "读前导读（Before）" },
                                            { key: "companion_during", label: "读中术语与旁批（During）" },
                                            { key: "companion_after", label: "读后复盘与练习（After）" },
                                            { key: "blueprints", label: "结构蓝图画布（Blueprints）" },
                                            { key: "inline_terms", label: "正文术语高亮" }
                                        ]
                                        delegate: CheckBox {
                                            required property var modelData
                                            text: modelData.label
                                            checked: Boolean(readingModel.toolSwitches[modelData.key])
                                            onToggled: readingModel.toggleTool(modelData.key)
                                        }
                                    }
                                }

                                // Per-type post_tools (PR #73)
                                ColumnLayout {
                                    visible: readingModel.postTools.length > 0
                                    Layout.fillWidth: true
                                    spacing: 6
                                    Label { text: "本类书后置工具（post_tools）"; font.pixelSize: Math.max(11, theme.fontSize - 2); font.weight: Font.DemiBold; color: theme.muted }
                                    Repeater {
                                        model: readingModel.postTools
                                        delegate: Rectangle {
                                            required property var modelData
                                            Layout.fillWidth: true
                                            implicitHeight: ptRow.implicitHeight + 12
                                            radius: Math.min(6, Math.max(theme.radius, 3))
                                            color: theme.surfaceAlt
                                            RowLayout {
                                                id: ptRow
                                                anchors.fill: parent
                                                anchors.margins: 8
                                                spacing: 6
                                                CheckBox {
                                                    checked: readingModel.toolEnabled(modelData.key || "")
                                                    onToggled: readingModel.toggleTool(modelData.key || "")
                                                }
                                                ColumnLayout {
                                                    Layout.fillWidth: true
                                                    spacing: 1
                                                    Label {
                                                        text: modelData.label || modelData.title || modelData.key || ""
                                                        font.pixelSize: Math.max(10, theme.fontSize - 2)
                                                        font.weight: Font.DemiBold
                                                        color: theme.foreground
                                                        wrapMode: Text.Wrap
                                                        Layout.fillWidth: true
                                                    }
                                                    Label {
                                                        visible: (modelData.description || "").length > 0
                                                        text: modelData.description || ""
                                                        font.pixelSize: Math.max(9, theme.fontSize - 3)
                                                        color: theme.muted
                                                        wrapMode: Text.Wrap
                                                        Layout.fillWidth: true
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }

                                // Generation actions
                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 8
                                    Button {
                                        id: genCompBtn
                                        Layout.fillWidth: true
                                        enabled: !readingModel.generatingCompanion
                                        text: readingModel.generatingCompanion ? "正在生成…" : "生成本章三态伴读稿"
                                        background: Rectangle { radius: Math.min(8, Math.max(theme.radius, 4)); color: theme.accent }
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
                                        enabled: !readingModel.generatingCompanion
                                        text: "生成章节导图"
                                        background: Rectangle {
                                            radius: Math.min(8, Math.max(theme.radius, 4))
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
                        radius: Math.min(10, Math.max(theme.radius, 5))
                        color: theme.surface
                        border.color: theme.border
                        border.width: 1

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
