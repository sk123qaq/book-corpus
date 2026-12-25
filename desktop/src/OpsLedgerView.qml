import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Item {
    id: root

    property var editRow: ({})
    property var selectedUids: ({})
    property int selectedCount: 0
    property bool confirmDeleteChecked: false
    property string retireReason: "移出流程"

    function togglePick(uid) {
        const next = Object.assign({}, selectedUids)
        if (next[uid]) delete next[uid]
        else next[uid] = true
        selectedUids = next
        selectedCount = Object.keys(next).length
    }

    function clearPicks() {
        selectedUids = ({})
        selectedCount = 0
    }

    function pickedList() {
        return Object.keys(selectedUids)
    }

    function retentionLabel(v) {
        if (v === "drop") return "不留"
        if (v === "review") return "待定"
        return "保留"
    }

    function coldStateLabel(st) {
        if (st === "in_cold") return "在库"
        if (st === "missing") return "缺失"
        if (st === "unregistered") return "未登记"
        return st || "未知"
    }

    function coldStateVariant(st) {
        if (st === "in_cold") return "ok"
        if (st === "missing") return "danger"
        return "warn"
    }

    function fmtBytes(n) {
        const v = Number(n || 0)
        if (v >= 1048576) return (v / 1048576).toFixed(1) + " MB"
        if (v >= 1024) return (v / 1024).toFixed(0) + " KB"
        return v > 0 ? (v + " B") : "—"
    }

    Connections {
        target: opsModel
        function onRetireDryRunReady() {
            confirmDeleteChecked = false
            confirmUidInput.text = ""
            retireConfirmDialog.open()
        }
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 12

        // Sub-tab bar: 分类与全库台账 / 待退库与删书 / 退库台账与冷宫
        RowLayout {
            Layout.fillWidth: true
            spacing: 10
            SegmentedBar {
                currentKey: opsModel.ledgerSubTab
                itemHeight: 28
                items: [
                    { key: "ledger", label: "分类与全库台账" },
                    { key: "retire", label: "移出与删书" + (opsModel.retireDrop.length > 0 ? (" (" + opsModel.retireDrop.length + ")") : "") },
                    { key: "cold", label: "已移出与存档" }
                ]
                onSelected: function(key) { opsModel.ledgerSubTab = key }
            }
            Item { Layout.fillWidth: true }
        }

        StackLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            currentIndex: opsModel.ledgerSubTab === "ledger" ? 0
                        : (opsModel.ledgerSubTab === "retire" ? 1 : 2)

            // 0: 分类与全库台账
            Item {
                ColumnLayout {
                    anchors.fill: parent
                    spacing: 12

                    GlassCard {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 50
                        cardRadius: 16

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 12
                            anchors.rightMargin: 12
                            spacing: 10

                            Rectangle {
                                Layout.preferredWidth: 290
                                Layout.preferredHeight: 34
                                radius: 17
                                color: theme.light ? Qt.rgba(1, 0.992, 0.980, 0.74) : Qt.rgba(theme.surfaceAlt.r, theme.surfaceAlt.g, theme.surfaceAlt.b, 0.65)
                                border.width: 1
                                border.color: ledSearchInput.activeFocus
                                              ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.45)
                                              : Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.09 : 0.16)

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 12
                                    anchors.rightMargin: 10
                                    spacing: 8
                                    AppIcon { name: "search"; iconSize: 14; iconColor: theme.muted }
                                    TextInput {
                                        id: ledSearchInput
                                        Layout.fillWidth: true
                                        color: theme.foreground
                                        font.pixelSize: Math.max(10, theme.fontSize - 2)
                                        clip: true
                                        selectByMouse: true
                                        text: opsModel.ledgerQuery
                                        onTextChanged: opsModel.ledgerQuery = text
                                        Label {
                                            visible: !parent.text.length && !parent.activeFocus
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: "搜编号 / 书名 / 分类 / 备注…"
                                            color: theme.muted
                                            font.pixelSize: parent.font.pixelSize
                                        }
                                    }
                                }
                            }

                            PillButton {
                                compact: true
                                implicitHeight: 28
                                horizontalPadding: 11
                                text: opsModel.ledgerPendingOnly ? "✓ 仅待复核" : "仅待复核"
                                variant: opsModel.ledgerPendingOnly ? "teal" : "soft"
                                onClicked: opsModel.ledgerPendingOnly = !opsModel.ledgerPendingOnly
                            }

                            Label {
                                text: "匹配 " + opsModel.ledgerFilteredCount + " / " + opsModel.ledgerTotalCount + " 条"
                                font.pixelSize: Math.max(10, theme.fontSize - 2)
                                color: theme.muted
                            }

                            Item { Layout.fillWidth: true }

                            PillButton {
                                visible: root.selectedCount > 0
                                compact: true
                                text: "确认分类 (" + root.selectedCount + ")"
                                variant: "teal"
                                onClicked: {
                                    opsModel.confirmLedgerRows(root.pickedList())
                                    root.clearPicks()
                                }
                            }
                            PillButton {
                                visible: root.selectedCount > 0
                                compact: true
                                text: "删除记录 (" + root.selectedCount + ")"
                                variant: "danger"
                                onClicked: {
                                    opsModel.deleteLedgerRows(root.pickedList())
                                    root.clearPicks()
                                }
                            }

                            PillButton {
                                iconName: "chevronLeft"
                                compact: true
                                implicitHeight: 28
                                horizontalPadding: 8
                                variant: "ghost"
                                enabled: opsModel.ledgerPage > 0
                                onClicked: opsModel.ledgerPage -= 1
                            }
                            Label {
                                text: (opsModel.ledgerPage + 1) + " / " + opsModel.ledgerTotalPages
                                font.pixelSize: Math.max(10, theme.fontSize - 2)
                                color: theme.muted
                            }
                            PillButton {
                                iconName: "chevronRight"
                                compact: true
                                implicitHeight: 28
                                horizontalPadding: 8
                                variant: "ghost"
                                enabled: opsModel.ledgerPage + 1 < opsModel.ledgerTotalPages
                                onClicked: opsModel.ledgerPage += 1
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
                                    anchors.leftMargin: 14
                                    anchors.rightMargin: 16
                                    spacing: 10
                                    Item { Layout.preferredWidth: 28; Layout.fillWidth: false }
                                    Label { text: "编号"; Layout.preferredWidth: 70; Layout.fillWidth: false; font.pixelSize: Math.max(10, theme.fontSize - 3); color: theme.muted }
                                    Label { text: "正式书名"; Layout.preferredWidth: 0; Layout.fillWidth: true; font.pixelSize: Math.max(10, theme.fontSize - 3); color: theme.muted }
                                    Label { text: "一级 / 二级"; Layout.preferredWidth: 180; Layout.fillWidth: false; font.pixelSize: Math.max(10, theme.fontSize - 3); color: theme.muted }
                                    Label { text: "保留"; Layout.preferredWidth: 72; Layout.fillWidth: false; font.pixelSize: Math.max(10, theme.fontSize - 3); color: theme.muted }
                                    Label { text: "操作"; Layout.preferredWidth: 108; Layout.fillWidth: false; horizontalAlignment: Text.AlignRight; font.pixelSize: Math.max(10, theme.fontSize - 3); color: theme.muted }
                                }
                            }

                            ListView {
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                clip: true
                                model: opsModel.ledgerPageRows
                                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                                delegate: Rectangle {
                                    required property var modelData
                                    readonly property string uid: String(modelData.uid || "")
                                    readonly property bool picked: Boolean(root.selectedUids[uid])
                                    width: ListView.view.width
                                    height: 45
                                    color: picked
                                           ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.11)
                                           : (lMa.containsMouse
                                              ? (theme.light ? Qt.rgba(1, 0.992, 0.980, 0.72) : Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.08))
                                              : "transparent")

                                    Rectangle {
                                        anchors.top: parent.top; anchors.left: parent.left; anchors.right: parent.right; height: 1
                                        color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.065 : 0.10)
                                    }

                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: 14
                                        anchors.rightMargin: 16
                                        spacing: 10

                                        GlassCheckBox {
                                            Layout.preferredWidth: 28
                                            Layout.fillWidth: false
                                            checked: picked
                                            onToggled: root.togglePick(uid)
                                        }
                                        Label {
                                            text: uid
                                            Layout.preferredWidth: 70
                                            Layout.fillWidth: false
                                            font.family: "monospace"
                                            font.pixelSize: Math.max(10, theme.fontSize - 2)
                                            color: theme.light ? Qt.darker(theme.accent, 1.30) : theme.accent
                                        }
                                        Label {
                                            text: modelData["正式书名"] || ""
                                            Layout.preferredWidth: 0
                                            Layout.fillWidth: true
                                            font.weight: Font.DemiBold
                                            elide: Text.ElideRight
                                            color: theme.foreground
                                        }
                                        Label {
                                            text: (modelData["一级"] || "") + (modelData["二级"] ? (" / " + modelData["二级"]) : "")
                                            Layout.preferredWidth: 180
                                            Layout.fillWidth: false
                                            font.pixelSize: Math.max(11, theme.fontSize - 2)
                                            elide: Text.ElideRight
                                            color: theme.muted
                                        }
                                        Item {
                                            Layout.preferredWidth: 72
                                            Layout.fillWidth: false
                                            Layout.fillHeight: true
                                            GlassChip {
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: root.retentionLabel(modelData["保留"])
                                                variant: modelData["保留"] === "drop" ? "danger" : (modelData["保留"] === "review" ? "warn" : "accent")
                                                chipHeight: 20
                                            }
                                        }
                                        Row {
                                            Layout.preferredWidth: 108
                                            Layout.fillWidth: false
                                            layoutDirection: Qt.RightToLeft
                                            spacing: 6
                                            PillButton {
                                                text: "读"
                                                compact: true
                                                implicitHeight: 25
                                                horizontalPadding: 10
                                                fontSize: 10
                                                variant: "teal"
                                                onClicked: backend.openBookInReader(uid, 0)
                                            }
                                            PillButton {
                                                text: "编辑"
                                                compact: true
                                                implicitHeight: 25
                                                horizontalPadding: 10
                                                fontSize: 10
                                                variant: "soft"
                                                onClicked: {
                                                    root.editRow = modelData
                                                    ledgerEditDialog.open()
                                                }
                                            }
                                        }
                                    }

                                    MouseArea {
                                        id: lMa
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        acceptedButtons: Qt.NoButton
                                    }
                                }
                            }

                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 34
                                color: "transparent"
                                Rectangle {
                                    anchors.top: parent.top; anchors.left: parent.left; anchors.right: parent.right; height: 1
                                    color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.065 : 0.10)
                                }
                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 16
                                    anchors.rightMargin: 16
                                    Label {
                                        text: "当前显示 " + opsModel.ledgerPageRows.length + " 条"
                                        font.pixelSize: Math.max(10, theme.fontSize - 3)
                                        color: theme.muted
                                    }
                                    Item { Layout.fillWidth: true }
                                    Label {
                                        text: "每页 100 条 · 共匹配 " + opsModel.ledgerFilteredCount + " 条"
                                        font.pixelSize: Math.max(10, theme.fontSize - 3)
                                        color: theme.muted
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // 1: 待退库与删书
            Item {
                Flickable {
                    anchors.fill: parent
                    contentWidth: width
                    contentHeight: retCol.implicitHeight + 28
                    clip: true
                    ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                    ColumnLayout {
                        id: retCol
                        width: Math.min(parent.width, 1140)
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.top: parent.top
                        spacing: 14

                        GlassCard {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 54
                            cardRadius: 16

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 12
                                anchors.rightMargin: 12
                                spacing: 10

                                Rectangle {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 34
                                    radius: 17
                                    color: theme.light ? Qt.rgba(1, 0.992, 0.980, 0.78) : Qt.rgba(theme.surfaceAlt.r, theme.surfaceAlt.g, theme.surfaceAlt.b, 0.65)
                                    border.width: 1
                                    border.color: retSearchIn.activeFocus
                                                  ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.45)
                                                  : Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.09 : 0.16)
                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: 12
                                        anchors.rightMargin: 10
                                        spacing: 8
                                        AppIcon { name: "search"; iconSize: 14; iconColor: theme.muted }
                                        TextInput {
                                            id: retSearchIn
                                            Layout.fillWidth: true
                                            color: theme.foreground
                                            font.pixelSize: Math.max(10, theme.fontSize - 2)
                                            clip: true
                                            selectByMouse: true
                                            onAccepted: opsModel.searchRetire(text)
                                            Label {
                                                visible: !parent.text.length && !parent.activeFocus
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: "搜索要移出流程的书（编号、书名或作者）…"
                                                color: theme.muted
                                                font.pixelSize: parent.font.pixelSize
                                            }
                                        }
                                    }
                                }
                                PillButton {
                                    text: "搜书"
                                    variant: "primary"
                                    compact: true
                                    horizontalPadding: 18
                                    onClicked: opsModel.searchRetire(retSearchIn.text)
                                }
                            }
                        }

                        // Search results
                        GlassCard {
                            visible: opsModel.retireSearchResults.length > 0
                            Layout.fillWidth: true
                            implicitHeight: Math.min(300, 42 + opsModel.retireSearchResults.length * 46)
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
                                        anchors.leftMargin: 16; anchors.rightMargin: 16; spacing: 10
                                        Label { text: "编号"; Layout.preferredWidth: 72; Layout.fillWidth: false; font.pixelSize: 10; color: theme.muted }
                                        Label { text: "书名"; Layout.preferredWidth: 0; Layout.fillWidth: true; font.pixelSize: 10; color: theme.muted }
                                        Label { text: "作者"; Layout.preferredWidth: 140; Layout.fillWidth: false; font.pixelSize: 10; color: theme.muted }
                                        Label { text: "操作"; Layout.preferredWidth: 110; Layout.fillWidth: false; horizontalAlignment: Text.AlignRight; font.pixelSize: 10; color: theme.muted }
                                    }
                                }
                                ListView {
                                    Layout.fillWidth: true; Layout.fillHeight: true; clip: true
                                    model: opsModel.retireSearchResults
                                    ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
                                    delegate: Rectangle {
                                        required property var modelData
                                        width: ListView.view.width; height: 45; color: "transparent"
                                        Rectangle { anchors.top: parent.top; anchors.left: parent.left; anchors.right: parent.right; height: 1; color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.07) }
                                        RowLayout {
                                            anchors.fill: parent; anchors.leftMargin: 16; anchors.rightMargin: 16; spacing: 10
                                            Label { text: modelData.uid || ""; Layout.preferredWidth: 72; Layout.fillWidth: false; font.family: "monospace"; color: theme.light ? Qt.darker(theme.accent, 1.3) : theme.accent }
                                            Label { text: modelData.title || ""; Layout.preferredWidth: 0; Layout.fillWidth: true; font.weight: Font.DemiBold; elide: Text.ElideRight; color: theme.foreground }
                                            Label { text: modelData.author || "—"; Layout.preferredWidth: 140; Layout.fillWidth: false; elide: Text.ElideRight; color: theme.muted }
                                            PillButton {
                                                Layout.preferredWidth: 100; Layout.fillWidth: false
                                                text: "预览移出"
                                                compact: true; implicitHeight: 26; variant: "danger"
                                                enabled: !opsModel.busy
                                                onClicked: opsModel.runDeleteDry(modelData.uid || "", root.retireReason)
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        // Drop queue
                        GlassCard {
                            Layout.fillWidth: true
                            implicitHeight: opsModel.retireDrop.length > 0
                                            ? Math.min(360, 82 + opsModel.retireDrop.length * 46)
                                            : 180
                            cardRadius: 18

                            ColumnLayout {
                                anchors.fill: parent
                                spacing: 0

                                RowLayout {
                                    Layout.fillWidth: true
                                    Layout.leftMargin: 16; Layout.rightMargin: 16; Layout.topMargin: 12; Layout.bottomMargin: 10
                                    Label { text: "标记为「不留」的书目（" + opsModel.retireDrop.length + "）"; font.weight: Font.Bold; color: theme.foreground }
                                    Item { Layout.fillWidth: true }
                                }

                                ListView {
                                    visible: opsModel.retireDrop.length > 0
                                    Layout.fillWidth: true; Layout.fillHeight: true; clip: true
                                    model: opsModel.retireDrop
                                    ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
                                    delegate: Rectangle {
                                        required property var modelData
                                        width: ListView.view.width; height: 46; color: "transparent"
                                        Rectangle { anchors.top: parent.top; anchors.left: parent.left; anchors.right: parent.right; height: 1; color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.07) }
                                        RowLayout {
                                            anchors.fill: parent; anchors.leftMargin: 16; anchors.rightMargin: 16; spacing: 10
                                            Label { text: modelData.uid || ""; Layout.preferredWidth: 72; Layout.fillWidth: false; font.family: "monospace"; color: theme.light ? Qt.darker(theme.accent, 1.3) : theme.accent }
                                            Label { text: modelData.title || ""; Layout.preferredWidth: 0; Layout.fillWidth: true; font.weight: Font.DemiBold; elide: Text.ElideRight; color: theme.foreground }
                                            Label { text: modelData.author || "—"; Layout.preferredWidth: 140; Layout.fillWidth: false; elide: Text.ElideRight; color: theme.muted }
                                            PillButton {
                                                text: "预览移出"
                                                compact: true; implicitHeight: 26; variant: "danger"
                                                enabled: !opsModel.busy
                                                onClicked: opsModel.runDeleteDry(modelData.uid || "", root.retireReason)
                                            }
                                        }
                                    }
                                }

                                Label {
                                    visible: opsModel.retireDrop.length === 0
                                    Layout.alignment: Qt.AlignHCenter
                                    Layout.topMargin: 28
                                    Layout.bottomMargin: 28
                                    text: "当前没有标记为「不留」的书"
                                    color: theme.muted
                                }
                            }
                        }
                    }
                }
            }

            // 2: 退库台账与冷宫（存档页 #1）
            Item {
                ColumnLayout {
                    anchors.fill: parent
                    spacing: 12

                    GlassCard {
                        id: coldHeaderCard
                        Layout.fillWidth: true
                        Layout.preferredHeight: 54
                        cardRadius: 16

                        readonly property var cc: (opsModel.coldInfo && opsModel.coldInfo.counts) || ({})

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 16
                            anchors.rightMargin: 12
                            spacing: 10

                            Label {
                                text: "已移出与存档"
                                font.weight: Font.Bold
                                color: theme.foreground
                            }
                            GlassChip { text: "在库 " + (coldHeaderCard.cc.in_cold || 0); variant: "ok"; chipHeight: 22 }
                            GlassChip { text: "缺失 " + (coldHeaderCard.cc.missing || 0); variant: Number(coldHeaderCard.cc.missing || 0) > 0 ? "danger" : "neutral"; chipHeight: 22 }
                            GlassChip { text: "补登 " + (coldHeaderCard.cc.backfilled || 0); variant: "neutral"; chipHeight: 22 }
                            GlassChip { text: "未登记 " + (coldHeaderCard.cc.unregistered || 0); variant: Number(coldHeaderCard.cc.unregistered || 0) > 0 ? "warn" : "neutral"; chipHeight: 22 }
                            Item { Layout.fillWidth: true }
                            PillButton {
                                text: opsModel.coldBusy ? "核对中…" : "核对存档文件"
                                variant: "teal"
                                compact: true
                                enabled: !opsModel.coldBusy
                                onClicked: opsModel.reconcileCold()
                            }
                        }
                    }

                    // Cold directory notice banner
                    GlassCard {
                        visible: opsModel.coldInfo.cold_dir_exists === false || ((opsModel.coldInfo.errors || []).length > 0)
                        Layout.fillWidth: true
                        implicitHeight: 44
                        cardRadius: 14
                        borderOverride: Qt.rgba(theme.warning.r, theme.warning.g, theme.warning.b, 0.45)

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 16; anchors.rightMargin: 16
                            Label {
                                text: opsModel.coldInfo.cold_dir_exists === false
                                      ? ("未找到存档目录：" + (opsModel.coldInfo.cold_dir || ""))
                                      : ((opsModel.coldInfo.errors || []).join("；"))
                                color: theme.foreground
                                elide: Text.ElideRight
                                Layout.fillWidth: true
                            }
                        }
                    }

                    GlassCard {
                        id: coldListCard
                        readonly property var coldItems: (opsModel.coldInfo && opsModel.coldInfo.items) || []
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
                                    anchors.leftMargin: 16; anchors.rightMargin: 16; spacing: 10
                                    Label { text: "书名"; Layout.preferredWidth: 0; Layout.fillWidth: true; font.pixelSize: Math.max(10, theme.fontSize - 3); color: theme.muted }
                                    Label { text: "编号"; Layout.preferredWidth: 70; Layout.fillWidth: false; font.pixelSize: Math.max(10, theme.fontSize - 3); color: theme.muted }
                                    Label { text: "实物状态"; Layout.preferredWidth: 88; Layout.fillWidth: false; font.pixelSize: Math.max(10, theme.fontSize - 3); color: theme.muted }
                                    Label { text: "批次"; Layout.preferredWidth: 130; Layout.fillWidth: false; font.pixelSize: Math.max(10, theme.fontSize - 3); color: theme.muted }
                                    Label { text: "格式与体积"; Layout.preferredWidth: 120; Layout.fillWidth: false; font.pixelSize: Math.max(10, theme.fontSize - 3); color: theme.muted }
                                    Label { text: "移出原因"; Layout.preferredWidth: 150; Layout.fillWidth: false; font.pixelSize: Math.max(10, theme.fontSize - 3); color: theme.muted }
                                }
                            }

                            ListView {
                                visible: coldListCard.coldItems.length > 0
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                clip: true
                                model: coldListCard.coldItems
                                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                                delegate: Rectangle {
                                    required property var modelData
                                    width: ListView.view.width
                                    height: 46
                                    color: "transparent"
                                    Rectangle { anchors.top: parent.top; anchors.left: parent.left; anchors.right: parent.right; height: 1; color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.07) }
                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: 16; anchors.rightMargin: 16; spacing: 10
                                        Label { text: modelData.title || modelData.uid || "—"; Layout.preferredWidth: 0; Layout.fillWidth: true; font.weight: Font.DemiBold; elide: Text.ElideRight; color: theme.foreground }
                                        Label { text: modelData.uid || "—"; Layout.preferredWidth: 70; Layout.fillWidth: false; font.family: "monospace"; color: theme.light ? Qt.darker(theme.accent, 1.3) : theme.accent }
                                        Item {
                                            Layout.preferredWidth: 88; Layout.fillWidth: false; Layout.fillHeight: true
                                            GlassChip {
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: root.coldStateLabel(modelData.state)
                                                variant: root.coldStateVariant(modelData.state)
                                                chipHeight: 20
                                            }
                                        }
                                        Label { text: modelData.batch || "—"; Layout.preferredWidth: 130; Layout.fillWidth: false; elide: Text.ElideRight; font.pixelSize: Math.max(10, theme.fontSize - 3); color: theme.muted }
                                        Label {
                                            text: modelData.format ? (modelData.format + " · " + root.fmtBytes(modelData.bytes)) : "—"
                                            Layout.preferredWidth: 120; Layout.fillWidth: false
                                            font.family: "monospace"; font.pixelSize: Math.max(10, theme.fontSize - 3); color: theme.muted
                                        }
                                        Label { text: modelData.reason || "移出流程"; Layout.preferredWidth: 150; Layout.fillWidth: false; elide: Text.ElideRight; font.pixelSize: Math.max(10, theme.fontSize - 2); color: theme.muted }
                                    }
                                }
                            }

                            Label {
                                visible: coldListCard.coldItems.length === 0
                                Layout.alignment: Qt.AlignHCenter
                                Layout.topMargin: 80
                                text: "暂无已移出或存档的书"
                                color: theme.muted
                            }
                            Item { visible: coldListCard.coldItems.length === 0; Layout.fillHeight: true }
                        }
                    }
                }
            }
        }
    }

    // Edit ledger row dialog (unified soft-glass style)
    GlassDialog {
        id: ledgerEditDialog
        objectName: "ledgerEditDialog"
        width: 492
        dialogTitle: "编辑台账"
        badgeText: String(root.editRow.uid || "")
        badgeVariant: "accent"

        onOpened: {
            edTitle.text = root.editRow["正式书名"] || ""
            edL1.text = root.editRow["一级"] || ""
            edL2.text = root.editRow["二级"] || ""
            edRet.currentIndex = Math.max(0, edRet.model.indexOf(root.editRow["保留"] || "keep"))
            edNote.text = root.editRow["备注"] || ""
        }

        bodyContent: ColumnLayout {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.leftMargin: 22
            anchors.rightMargin: 22
            anchors.topMargin: 4
            anchors.bottomMargin: 18
            spacing: 14

            GlassInput {
                id: edTitle
                Layout.fillWidth: true
                label: "正式书名"
                placeholderText: "请输入正式书名"
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 12
                GlassInput {
                    id: edL1
                    Layout.fillWidth: true
                    label: "一级分类"
                    placeholderText: "例如：文学"
                }
                GlassInput {
                    id: edL2
                    Layout.fillWidth: true
                    label: "二级分类"
                    placeholderText: "例如：类型小说"
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 5
                Label {
                    text: "保留策略"
                    font.pixelSize: Math.max(10, theme.fontSize - 2)
                    font.weight: Font.Medium
                    color: theme.muted
                    Layout.leftMargin: 2
                }
                GlassComboBox {
                    id: edRet
                    Layout.fillWidth: true
                    pill: false
                    model: ["keep", "review", "drop"]
                    labelFunc: function(v) { return root.retentionLabel(v) }
                    displayText: root.retentionLabel(currentText)
                }
            }

            GlassInput {
                id: edNote
                Layout.fillWidth: true
                label: "备注"
                placeholderText: "可选备注"
            }

            Item { Layout.preferredHeight: 6 }
        }

        footerContent: [
            Item { Layout.fillWidth: true },
            PillButton { text: "取消"; variant: "ghost"; onClicked: ledgerEditDialog.close() },
            PillButton {
                text: "保存"
                variant: "primary"
                onClicked: {
                    opsModel.saveLedgerRow({
                        "uid": root.editRow.uid || "",
                        "正式书名": edTitle.text.trim(),
                        "一级": edL1.text.trim(),
                        "二级": edL2.text.trim(),
                        "保留": edRet.currentText,
                        "备注": edNote.text.trim()
                    })
                    ledgerEditDialog.close()
                }
            }
        ]
    }

    // Retire dry-run confirmation dialog (unified soft-glass danger style)
    GlassDialog {
        id: retireConfirmDialog
        width: 520
        dangerTone: true
        dialogTitle: "移出流程预览"
        badgeText: String(opsModel.retireDryRun.uid || "")
        badgeVariant: "danger"

        bodyContent: ColumnLayout {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.leftMargin: 22
            anchors.rightMargin: 22
            anchors.topMargin: 4
            anchors.bottomMargin: 18
            spacing: 13

            Label {
                text: String(opsModel.retireDryRun.title || opsModel.retireDryRun.uid || "")
                font.weight: Font.Bold
                color: theme.foreground
                wrapMode: Text.Wrap
                Layout.fillWidth: true
            }
            Label {
                text: "确认后原书将移入存档文件夹保留，并从书目与搜索中移出。"
                wrapMode: Text.Wrap
                color: theme.muted
                Layout.fillWidth: true
            }
            RowLayout {
                spacing: 8
                GlassChip { text: "源文件 " + ((opsModel.retireDryRun.sources || []).length); variant: "neutral"; chipHeight: 22 }
                GlassChip { text: "章节 " + ((opsModel.retireDryRun.md && opsModel.retireDryRun.md.chapters) || 0); variant: "neutral"; chipHeight: 22 }
            }
            GlassInput {
                id: confirmUidInput
                Layout.fillWidth: true
                mono: true
                label: "输入书号确认（" + (opsModel.retireDryRun.uid || "") + "）"
                placeholderText: "输入 " + (opsModel.retireDryRun.uid || "")
            }
            GlassCheckBox {
                checked: root.confirmDeleteChecked
                text: "我已核对并确认移出这本书"
                onToggled: function(c) { root.confirmDeleteChecked = c }
            }
            Item { Layout.preferredHeight: 4 }
        }

        footerContent: [
            Item { Layout.fillWidth: true },
            PillButton { text: "取消"; variant: "ghost"; onClicked: retireConfirmDialog.close() },
            PillButton {
                text: "确认移出"
                variant: "danger"
                enabled: root.confirmDeleteChecked && confirmUidInput.text.trim() === String(opsModel.retireDryRun.uid || "")
                onClicked: {
                    opsModel.runDeleteApply(
                        String(opsModel.retireDryRun.uid || ""),
                        root.retireReason,
                        String(opsModel.retireDryRun.plan_hash || ""),
                        confirmUidInput.text.trim(),
                        true
                    )
                    retireConfirmDialog.close()
                }
            }
        ]
    }
}
