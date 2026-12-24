import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

Item {
    id: root

    Component.onCompleted: if (backend.gatewayReady && backend.hasValidWorkspace) opsModel.activate()

    Connections {
        target: backend
        function onStateChanged() {
            if (backend.activeTab === "ops" && backend.gatewayReady)
                opsModel.activate()
        }
    }

    property var editRow: ({})

    function stateColor(st) {
        if (st === "ok" || st === "succeeded") return theme.success
        if (st === "miss" || st === "failed" || st === "orphaned") return theme.danger
        if (st === "warn" || st === "running" || st === "queued" || st === "awaiting_review") return theme.warning
        return theme.muted
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        // Native sub-tab strip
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
                spacing: 4

                Repeater {
                    model: [
                        { key: "overview", label: "总览与流水线" },
                        { key: "inbox", label: "收件箱" },
                        { key: "ledger", label: "书目与人账" },
                        { key: "jobs", label: "任务队列" },
                        { key: "maintain", label: "运维与同步" }
                    ]
                    delegate: Rectangle {
                        required property var modelData
                        readonly property bool active: !opsModel.webFallback && opsModel.subTab === modelData.key
                        Layout.preferredHeight: 30
                        Layout.preferredWidth: tabLbl.implicitWidth + 24
                        radius: Math.min(6, Math.max(theme.radius, 3))
                        color: active ? theme.colors.selection
                                      : (tMa.containsMouse ? theme.surfaceAlt : "transparent")
                        Label {
                            id: tabLbl
                            anchors.centerIn: parent
                            text: modelData.label
                            font.pixelSize: theme.fontSize - 1
                            font.weight: active ? Font.DemiBold : Font.Normal
                            color: active ? theme.accent : theme.foreground
                        }
                        MouseArea {
                            id: tMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: opsModel.subTab = modelData.key
                        }
                    }
                }

                Item { Layout.fillWidth: true }

                ToolButton {
                    text: opsModel.webFallback ? "返回原生视图" : "完整网页视图"
                    font.pixelSize: Math.max(11, theme.fontSize - 2)
                    onClicked: opsModel.webFallback = !opsModel.webFallback
                }

                ToolButton {
                    text: "↻"
                    ToolTip.visible: hovered
                    ToolTip.text: "刷新当前页"
                    onClicked: opsModel.refreshAll()
                }
            }
        }

        // Content stack
        StackLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            currentIndex: opsModel.webFallback ? 5
                        : (opsModel.subTab === "overview" ? 0
                        : (opsModel.subTab === "inbox" ? 1
                        : (opsModel.subTab === "ledger" ? 2
                        : (opsModel.subTab === "jobs" ? 3 : 4))))

            // 0: Overview & 6-stage Pipeline
            Item {
                Flickable {
                    anchors.fill: parent
                    contentWidth: width
                    contentHeight: ovCol.implicitHeight + 48
                    clip: true
                    ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                    ColumnLayout {
                        id: ovCol
                        width: Math.min(parent.width - 48, 1120)
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.top: parent.top
                        anchors.topMargin: 24
                        spacing: 18

                        // Hero readability meter
                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: heroCol.implicitHeight + 36
                            radius: Math.min(12, Math.max(theme.radius, 6))
                            color: theme.surface
                            border.color: theme.border
                            border.width: 1

                            ColumnLayout {
                                id: heroCol
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.margins: 20
                                spacing: 10

                                RowLayout {
                                    Layout.fillWidth: true
                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 2
                                        Label {
                                            text: "正文可读率"
                                            font.pixelSize: Math.max(11, theme.fontSize - 2)
                                            color: theme.muted
                                        }
                                        Label {
                                            text: opsModel.statusLoading ? "正在盘点书库状态…"
                                                  : (opsModel.summaryMetrics.readyPctText || "—")
                                            font.pixelSize: theme.fontSize + 14
                                            font.bold: true
                                            color: theme.foreground
                                        }
                                    }
                                    Label {
                                        text: opsModel.summaryMetrics.libKnown
                                              ? ("共 " + (opsModel.summaryMetrics.books || 0) + " 本 · 已可读 "
                                                 + (opsModel.summaryMetrics.readable || 0) + " · 待转 "
                                                 + (opsModel.summaryMetrics.toConvert || 0) + " · 存档 "
                                                 + (opsModel.summaryMetrics.archiveBooks || 0))
                                              : "点击右上角刷新读取状态"
                                        color: theme.muted
                                        font.pixelSize: theme.fontSize - 1
                                    }
                                }

                                Rectangle {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 8
                                    radius: 4
                                    color: theme.surfaceAlt
                                    Rectangle {
                                        anchors.left: parent.left
                                        anchors.top: parent.top
                                        anchors.bottom: parent.bottom
                                        width: parent.width * Math.min(1, Math.max(0, (opsModel.summaryMetrics.readyPct || 0) / 100.0))
                                        radius: 4
                                        color: theme.success
                                    }
                                }
                            }
                        }

                        Label {
                            text: "流水线六环节"
                            font.pixelSize: theme.fontSize + 2
                            font.bold: true
                            color: theme.foreground
                        }

                        GridLayout {
                            Layout.fillWidth: true
                            columns: width < 780 ? 2 : 3
                            columnSpacing: 14
                            rowSpacing: 14

                            Repeater {
                                model: opsModel.pipelineStages
                                delegate: Rectangle {
                                    required property var modelData
                                    Layout.fillWidth: true
                                    implicitHeight: stCol.implicitHeight + 30
                                    radius: Math.min(10, Math.max(theme.radius, 5))
                                    color: stMa.containsMouse ? theme.surfaceAlt : theme.surface
                                    border.color: modelData.state === "miss" ? theme.danger
                                                : (modelData.state === "warn" ? theme.warning : theme.border)
                                    border.width: 1

                                    ColumnLayout {
                                        id: stCol
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.verticalCenter: parent.verticalCenter
                                        anchors.margins: 16
                                        spacing: 6

                                        RowLayout {
                                            Layout.fillWidth: true
                                            Label {
                                                text: modelData.stepNo + " · " + modelData.name
                                                font.weight: Font.DemiBold
                                                color: theme.foreground
                                                Layout.fillWidth: true
                                            }
                                            Rectangle {
                                                Layout.preferredWidth: 8
                                                Layout.preferredHeight: 8
                                                radius: 4
                                                color: root.stateColor(modelData.state)
                                            }
                                        }

                                        RowLayout {
                                            spacing: 4
                                            Label {
                                                text: modelData.metric || "—"
                                                font.pixelSize: theme.fontSize + 12
                                                font.bold: true
                                                color: theme.foreground
                                            }
                                            Label {
                                                text: modelData.unit || ""
                                                font.pixelSize: Math.max(10, theme.fontSize - 2)
                                                color: theme.muted
                                                Layout.alignment: Qt.AlignBottom
                                                Layout.bottomMargin: 2
                                            }
                                        }

                                        Label {
                                            text: modelData.word || ""
                                            font.pixelSize: Math.max(10, theme.fontSize - 2)
                                            color: root.stateColor(modelData.state)
                                        }
                                    }

                                    MouseArea {
                                        id: stMa
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: opsModel.subTab = modelData.targetTab || "maintain"
                                    }
                                }
                            }
                        }

                        // Tickets / alerts
                        ColumnLayout {
                            Layout.fillWidth: true
                            visible: opsModel.alerts.length > 0
                            spacing: 8
                            Label {
                                text: "待处理提醒（" + opsModel.alerts.length + "）"
                                font.pixelSize: theme.fontSize + 1
                                font.bold: true
                                color: theme.foreground
                            }
                            Repeater {
                                model: opsModel.alerts
                                delegate: Rectangle {
                                    required property var modelData
                                    Layout.fillWidth: true
                                    implicitHeight: alRow.implicitHeight + 18
                                    radius: Math.min(8, Math.max(theme.radius, 4))
                                    color: theme.surface
                                    border.color: theme.border
                                    border.width: 1
                                    RowLayout {
                                        id: alRow
                                        anchors.fill: parent
                                        anchors.margins: 12
                                        spacing: 10
                                        Rectangle {
                                            Layout.preferredWidth: 8
                                            Layout.preferredHeight: 8
                                            radius: 4
                                            color: modelData.miss ? theme.danger : theme.warning
                                        }
                                        ColumnLayout {
                                            Layout.fillWidth: true
                                            spacing: 1
                                            Label {
                                                text: modelData.title || ""
                                                font.weight: Font.DemiBold
                                                color: theme.foreground
                                                wrapMode: Text.Wrap
                                                Layout.fillWidth: true
                                            }
                                            Label {
                                                visible: (modelData.note || "").length > 0
                                                text: modelData.note || ""
                                                font.pixelSize: Math.max(10, theme.fontSize - 2)
                                                color: theme.muted
                                                wrapMode: Text.Wrap
                                                Layout.fillWidth: true
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // 1: Inbox & Import
            Item {
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 24
                    spacing: 14

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 10
                        Label {
                            text: "收件箱待入库（" + opsModel.inboxItems.length + "）"
                            font.pixelSize: theme.fontSize + 3
                            font.bold: true
                            color: theme.foreground
                            Layout.fillWidth: true
                        }
                        Button {
                            id: dropBtn
                            text: "选择文件投递…"
                            implicitHeight: 34
                            leftPadding: 14
                            rightPadding: 14
                            background: Rectangle {
                                radius: Math.min(8, Math.max(theme.radius, 4))
                                color: theme.accent
                            }
                            contentItem: Label {
                                text: dropBtn.text
                                color: theme.accentForeground
                                font.weight: Font.DemiBold
                                horizontalAlignment: Text.AlignHCenter
                                verticalAlignment: Text.AlignVCenter
                            }
                            onClicked: backend.pickAndImportBooks()
                        }
                        Button {
                            text: "扫描收件箱"
                            onClicked: opsModel.scanInbox()
                        }
                        Button {
                            text: "执行入库"
                            enabled: opsModel.inboxItems.length > 0
                            onClicked: opsModel.applyLatestImport()
                        }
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
                            anchors.margins: 8
                            clip: true
                            model: opsModel.inboxItems
                            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
                            delegate: Rectangle {
                                required property var modelData
                                width: ListView.view.width
                                height: 46
                                color: "transparent"
                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 12
                                    anchors.rightMargin: 12
                                    Label {
                                        text: modelData.name || modelData.file || modelData.relpath || String(modelData)
                                        color: theme.foreground
                                        elide: Text.ElideMiddle
                                        Layout.fillWidth: true
                                    }
                                    Label {
                                        text: modelData.ext || modelData.format || ""
                                        color: theme.muted
                                        font.pixelSize: Math.max(10, theme.fontSize - 2)
                                    }
                                }
                                Rectangle {
                                    anchors.bottom: parent.bottom
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    height: 1
                                    color: theme.border
                                }
                            }
                        }

                        Label {
                            anchors.centerIn: parent
                            visible: opsModel.inboxItems.length === 0
                            text: "收件箱为空。拖入电子书到窗口任意位置或点击右上角投递。"
                            color: theme.muted
                        }
                    }
                }
            }

            // 2: Ledger
            Item {
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 20
                    spacing: 12

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 10
                        TextField {
                            Layout.preferredWidth: 320
                            placeholderText: "搜 UID / 书名 / 分类 / 备注…"
                            text: opsModel.ledgerQuery
                            onTextChanged: opsModel.ledgerQuery = text
                        }
                        Label {
                            text: "匹配 " + opsModel.ledgerFilteredCount + " / " + opsModel.ledgerTotalCount + " 条"
                            color: theme.muted
                        }
                        Item { Layout.fillWidth: true }
                        Button {
                            text: "上一页"
                            enabled: opsModel.ledgerPage > 0
                            onClicked: opsModel.ledgerPage -= 1
                        }
                        Label {
                            text: (opsModel.ledgerPage + 1) + " / " + opsModel.ledgerTotalPages
                            color: theme.foreground
                        }
                        Button {
                            text: "下一页"
                            enabled: opsModel.ledgerPage + 1 < opsModel.ledgerTotalPages
                            onClicked: opsModel.ledgerPage += 1
                        }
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
                            model: opsModel.ledgerPageRows
                            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                            header: Rectangle {
                                width: ListView.view ? ListView.view.width : 800
                                height: 34
                                color: theme.surfaceAlt
                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 12
                                    anchors.rightMargin: 12
                                    spacing: 10
                                    Label { text: "UID"; Layout.preferredWidth: 70; font.weight: Font.DemiBold; color: theme.muted }
                                    Label { text: "正式书名"; Layout.fillWidth: true; font.weight: Font.DemiBold; color: theme.muted }
                                    Label { text: "一级 / 二级"; Layout.preferredWidth: 160; font.weight: Font.DemiBold; color: theme.muted }
                                    Label { text: "策略"; Layout.preferredWidth: 72; font.weight: Font.DemiBold; color: theme.muted }
                                    Label { text: "操作"; Layout.preferredWidth: 110; horizontalAlignment: Text.AlignHCenter; font.weight: Font.DemiBold; color: theme.muted }
                                }
                            }

                            delegate: Rectangle {
                                required property var modelData
                                width: ListView.view.width
                                height: 42
                                color: lMa.containsMouse ? theme.surfaceAlt : "transparent"

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 12
                                    anchors.rightMargin: 12
                                    spacing: 10
                                    Label { text: modelData.uid || ""; Layout.preferredWidth: 70; color: theme.accent }
                                    Label { text: modelData["正式书名"] || ""; Layout.fillWidth: true; elide: Text.ElideRight; color: theme.foreground }
                                    Label {
                                        text: (modelData["一级"] || "") + (modelData["二级"] ? (" / " + modelData["二级"]) : "")
                                        Layout.preferredWidth: 160
                                        elide: Text.ElideRight
                                        color: theme.muted
                                    }
                                    Label { text: modelData["保留"] || ""; Layout.preferredWidth: 72; color: theme.muted }
                                    RowLayout {
                                        Layout.preferredWidth: 110
                                        spacing: 4
                                        ToolButton {
                                            text: "编辑"
                                            font.pixelSize: Math.max(10, theme.fontSize - 2)
                                            onClicked: {
                                                root.editRow = modelData
                                                ledgerEditDialog.open()
                                            }
                                        }
                                        ToolButton {
                                            text: "读"
                                            font.pixelSize: Math.max(10, theme.fontSize - 2)
                                            onClicked: backend.openBookInReader(modelData.uid || "", 0)
                                        }
                                    }
                                }

                                Rectangle {
                                    anchors.bottom: parent.bottom
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    height: 1
                                    color: theme.border
                                }
                                MouseArea {
                                    id: lMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    acceptedButtons: Qt.NoButton
                                }
                            }
                        }
                    }
                }
            }

            // 3: Jobs & Log tail
            Item {
                RowLayout {
                    anchors.fill: parent
                    spacing: 0

                    Rectangle {
                        Layout.preferredWidth: 380
                        Layout.fillHeight: true
                        color: theme.surface

                        Rectangle {
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.bottom: parent.bottom
                            width: 1
                            color: theme.border
                        }

                        ColumnLayout {
                            anchors.fill: parent
                            spacing: 0

                            RowLayout {
                                Layout.fillWidth: true
                                Layout.margins: 12
                                Label {
                                    text: "任务队列（" + opsModel.jobs.length + "）"
                                    font.weight: Font.DemiBold
                                    color: theme.foreground
                                    Layout.fillWidth: true
                                }
                                ToolButton {
                                    text: "清理"
                                    onClicked: opsModel.cleanJobs()
                                }
                            }
                            Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: theme.border }

                            ListView {
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                clip: true
                                model: opsModel.jobs
                                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                                delegate: Rectangle {
                                    required property var modelData
                                    readonly property bool sel: modelData.id === opsModel.selectedJobId
                                    width: ListView.view.width
                                    height: jCol.implicitHeight + 20
                                    color: sel ? theme.colors.selection : (jMa.containsMouse ? theme.surfaceAlt : "transparent")
                                    ColumnLayout {
                                        id: jCol
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.verticalCenter: parent.verticalCenter
                                        anchors.margins: 12
                                        spacing: 2
                                        RowLayout {
                                            Layout.fillWidth: true
                                            spacing: 6
                                            Rectangle {
                                                Layout.preferredWidth: 7
                                                Layout.preferredHeight: 7
                                                radius: 4
                                                color: root.stateColor(modelData.state || "")
                                            }
                                            Label {
                                                text: modelData.title || modelData.kind || modelData.id
                                                font.weight: Font.DemiBold
                                                color: theme.foreground
                                                elide: Text.ElideRight
                                                Layout.fillWidth: true
                                            }
                                        }
                                        Label {
                                            text: (modelData.state || "") + " · " + (modelData.id || "")
                                            font.pixelSize: Math.max(10, theme.fontSize - 3)
                                            color: theme.muted
                                        }
                                    }
                                    Rectangle { anchors.bottom: parent.bottom; anchors.left: parent.left; anchors.right: parent.right; height: 1; color: theme.border }
                                    MouseArea {
                                        id: jMa
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: opsModel.selectJob(modelData.id || "")
                                    }
                                }
                            }
                        }
                    }

                    Item {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: 16
                            spacing: 10

                            RowLayout {
                                Layout.fillWidth: true
                                Label {
                                    text: opsModel.selectedJobId ? ("任务日志 · " + opsModel.selectedJobId) : "选择左侧任务查看日志"
                                    font.weight: Font.DemiBold
                                    color: theme.foreground
                                    Layout.fillWidth: true
                                }
                                Button {
                                    text: "重跑"
                                    enabled: opsModel.selectedJobId.length > 0
                                    onClicked: opsModel.rerunJob(opsModel.selectedJobId)
                                }
                                Button {
                                    text: "取消"
                                    enabled: opsModel.selectedJobId.length > 0
                                    onClicked: opsModel.cancelJob(opsModel.selectedJobId)
                                }
                            }

                            Rectangle {
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                radius: Math.min(8, Math.max(theme.radius, 4))
                                color: theme.surfaceAlt
                                border.color: theme.border
                                border.width: 1

                                ScrollView {
                                    anchors.fill: parent
                                    anchors.margins: 10
                                    TextArea {
                                        readOnly: true
                                        selectByMouse: true
                                        wrapMode: TextArea.WrapAnywhere
                                        font.family: "monospace"
                                        font.pixelSize: Math.max(11, theme.fontSize - 2)
                                        color: theme.foreground
                                        text: opsModel.selectedJobLog
                                        background: Item {}
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // 4: Maintenance, Cold, Docs & Mobile Sync
            Item {
                Flickable {
                    anchors.fill: parent
                    contentWidth: width
                    contentHeight: mtCol.implicitHeight + 48
                    clip: true
                    ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                    ColumnLayout {
                        id: mtCol
                        width: Math.min(parent.width - 48, 1020)
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.top: parent.top
                        anchors.topMargin: 24
                        spacing: 16

                        // Automation toggles
                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: autoCol.implicitHeight + 32
                            radius: Math.min(10, Math.max(theme.radius, 5))
                            color: theme.surface
                            border.color: theme.border
                            border.width: 1
                            ColumnLayout {
                                id: autoCol
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.margins: 16
                                spacing: 10
                                Label { text: "自动化开关"; font.weight: Font.DemiBold; color: theme.foreground }
                                CheckBox {
                                    text: "导入后自动拆分电子书（auto_split）"
                                    checked: Boolean(opsModel.settings.auto_split)
                                    onToggled: opsModel.saveSetting("auto_split", checked)
                                }
                                CheckBox {
                                    text: "正文章节变更后自动增量向量同步（auto_embed）"
                                    checked: Boolean(opsModel.settings.auto_embed)
                                    onToggled: opsModel.saveSetting("auto_embed", checked)
                                }
                            }
                        }

                        // One-click maintenance actions
                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: actMCol.implicitHeight + 32
                            radius: Math.min(10, Math.max(theme.radius, 5))
                            color: theme.surface
                            border.color: theme.border
                            border.width: 1
                            ColumnLayout {
                                id: actMCol
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.margins: 16
                                spacing: 12
                                Label { text: "维护动作"; font.weight: Font.DemiBold; color: theme.foreground }
                                Flow {
                                    Layout.fillWidth: true
                                    spacing: 10
                                    Repeater {
                                        model: [
                                            { label: "重建索引与视图", kind: "maintain", arg: "reconcile" },
                                            { label: "补齐章级扩展", kind: "maintain", arg: "expand" },
                                            { label: "批量拆分电子书", kind: "maintain", arg: "split" },
                                            { label: "文档一致性对账", kind: "docs", arg: "" },
                                            { label: "冷宫账本核对", kind: "cold", arg: "" }
                                        ]
                                        delegate: Button {
                                            id: mActBtn
                                            required property var modelData
                                            text: modelData.label
                                            implicitHeight: 34
                                            leftPadding: 14
                                            rightPadding: 14
                                            background: Rectangle {
                                                radius: Math.min(7, Math.max(theme.radius, 4))
                                                color: mActBtn.hovered ? theme.colors.selection : theme.surfaceAlt
                                                border.color: theme.border
                                                border.width: 1
                                            }
                                            contentItem: Label {
                                                text: mActBtn.text
                                                color: theme.foreground
                                                font.pixelSize: theme.fontSize - 1
                                                horizontalAlignment: Text.AlignHCenter
                                                verticalAlignment: Text.AlignVCenter
                                            }
                                            onClicked: {
                                                if (modelData.kind === "maintain") opsModel.runMaintain(modelData.arg)
                                                else if (modelData.kind === "docs") opsModel.runDocsCheck()
                                                else opsModel.reconcileCold()
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        // Mobile Gateway (BanRead)
                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: mbCol.implicitHeight + 32
                            radius: Math.min(10, Math.max(theme.radius, 5))
                            color: theme.surface
                            border.color: theme.border
                            border.width: 1
                            ColumnLayout {
                                id: mbCol
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.margins: 16
                                spacing: 10
                                RowLayout {
                                    Layout.fillWidth: true
                                    Rectangle {
                                        Layout.preferredWidth: 8
                                        Layout.preferredHeight: 8
                                        radius: 4
                                        color: opsModel.mobileStatus.running ? theme.success : theme.muted
                                    }
                                    Label {
                                        text: "移动互联（BanRead 网关）"
                                        font.weight: Font.DemiBold
                                        color: theme.foreground
                                        Layout.fillWidth: true
                                    }
                                    Label {
                                        text: opsModel.mobileStatus.running
                                              ? ("运行中 · " + (opsModel.mobileStatus.base_url || ""))
                                              : "未启动"
                                        color: theme.muted
                                    }
                                }
                                Flow {
                                    Layout.fillWidth: true
                                    spacing: 8
                                    Button {
                                        id: mbStartBtn
                                        text: opsModel.mobileStatus.running ? "重启网关" : "启动网关"
                                        implicitHeight: 34
                                        leftPadding: 14
                                        rightPadding: 14
                                        background: Rectangle {
                                            radius: Math.min(7, Math.max(theme.radius, 4))
                                            color: theme.accent
                                        }
                                        contentItem: Label {
                                            text: mbStartBtn.text
                                            color: theme.accentForeground
                                            font.weight: Font.DemiBold
                                            horizontalAlignment: Text.AlignHCenter
                                            verticalAlignment: Text.AlignVCenter
                                        }
                                        onClicked: opsModel.mobileAction(opsModel.mobileStatus.running ? "restart" : "start")
                                    }
                                    Button {
                                        id: mbStopBtn
                                        text: "停止"
                                        implicitHeight: 34
                                        leftPadding: 14
                                        rightPadding: 14
                                        enabled: Boolean(opsModel.mobileStatus.running)
                                        background: Rectangle {
                                            radius: Math.min(7, Math.max(theme.radius, 4))
                                            color: mbStopBtn.enabled ? theme.surfaceAlt : theme.background
                                            border.color: theme.border
                                            border.width: 1
                                        }
                                        contentItem: Label {
                                            text: mbStopBtn.text
                                            color: mbStopBtn.enabled ? theme.foreground : theme.muted
                                            horizontalAlignment: Text.AlignHCenter
                                            verticalAlignment: Text.AlignVCenter
                                        }
                                        onClicked: opsModel.mobileAction("stop")
                                    }
                                    Button {
                                        id: mbRotBtn
                                        text: "轮换配对令牌"
                                        implicitHeight: 34
                                        leftPadding: 14
                                        rightPadding: 14
                                        background: Rectangle {
                                            radius: Math.min(7, Math.max(theme.radius, 4))
                                            color: theme.surfaceAlt
                                            border.color: theme.border
                                            border.width: 1
                                        }
                                        contentItem: Label {
                                            text: mbRotBtn.text
                                            color: theme.foreground
                                            horizontalAlignment: Text.AlignHCenter
                                            verticalAlignment: Text.AlignVCenter
                                        }
                                        onClicked: opsModel.mobileAction("rotate")
                                    }
                                    Button {
                                        id: mbCopyBtn
                                        text: "复制配对地址"
                                        implicitHeight: 34
                                        leftPadding: 14
                                        rightPadding: 14
                                        enabled: (opsModel.mobileStatus.pair_uri || "").length > 0
                                        background: Rectangle {
                                            radius: Math.min(7, Math.max(theme.radius, 4))
                                            color: mbCopyBtn.enabled ? theme.surfaceAlt : theme.background
                                            border.color: theme.border
                                            border.width: 1
                                        }
                                        contentItem: Label {
                                            text: mbCopyBtn.text
                                            color: mbCopyBtn.enabled ? theme.foreground : theme.muted
                                            horizontalAlignment: Text.AlignHCenter
                                            verticalAlignment: Text.AlignVCenter
                                        }
                                        onClicked: opsModel.copyText(opsModel.mobileStatus.pair_uri || "")
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // 5: Optional Web fallback
            Item {
                Loader {
                    anchors.fill: parent
                    active: opsModel.webFallback && opsModel.opsBaseUrl.length > 0
                    source: active ? "qrc:/WebWorkspacePage.qml" : ""
                }
            }
        }
    }

    // Native ledger row edit dialog
    Dialog {
        id: ledgerEditDialog
        anchors.centerIn: Overlay.overlay
        width: 480
        padding: 20
        modal: true
        title: "编辑人账 · " + (root.editRow.uid || "")
        background: Rectangle {
            color: theme.surface
            border.color: theme.border
            border.width: 1
            radius: Math.min(12, Math.max(theme.radius, 6))
        }
        onOpened: {
            edTitle.text = root.editRow["正式书名"] || ""
            edL1.text = root.editRow["一级"] || ""
            edL2.text = root.editRow["二级"] || ""
            edRet.text = root.editRow["保留"] || "keep"
            edNote.text = root.editRow["备注"] || ""
        }
        ColumnLayout {
            anchors.left: parent.left
            anchors.right: parent.right
            spacing: 10
            TextField { id: edTitle; Layout.fillWidth: true; placeholderText: "正式书名" }
            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                TextField { id: edL1; Layout.fillWidth: true; placeholderText: "一级分类" }
                TextField { id: edL2; Layout.fillWidth: true; placeholderText: "二级分类" }
            }
            TextField { id: edRet; Layout.fillWidth: true; placeholderText: "保留策略（keep / archive）" }
            TextField { id: edNote; Layout.fillWidth: true; placeholderText: "备注" }
            RowLayout {
                Layout.fillWidth: true
                Item { Layout.fillWidth: true }
                Button { text: "取消"; flat: true; onClicked: ledgerEditDialog.close() }
                Button {
                    id: edSave
                    text: "保存"
                    background: Rectangle { radius: Math.min(8, Math.max(theme.radius, 4)); color: theme.accent }
                    contentItem: Label {
                        text: edSave.text
                        color: theme.accentForeground
                        font.weight: Font.DemiBold
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                    }
                    onClicked: {
                        opsModel.saveLedgerRow({
                            "uid": root.editRow.uid || "",
                            "正式书名": edTitle.text.trim(),
                            "一级": edL1.text.trim(),
                            "二级": edL2.text.trim(),
                            "保留": edRet.text.trim(),
                            "备注": edNote.text.trim()
                        })
                        ledgerEditDialog.close()
                    }
                }
            }
        }
    }
}
