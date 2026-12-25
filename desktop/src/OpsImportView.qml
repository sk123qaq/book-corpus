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
    property bool draftDirty: false

    onPlanItemsChanged: {
        draftItems = JSON.parse(JSON.stringify(planItems || []))
        draftDirty = false
    }

    function fmtBytes(n) {
        const v = Number(n || 0)
        if (v >= 1048576) return (v / 1048576).toFixed(1) + " MB"
        if (v >= 1024) return (v / 1024).toFixed(0) + " KB"
        return v > 0 ? (v + " B") : "—"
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
        draftDirty = true
    }

    function reviewCount() {
        let n = 0
        for (let i = 0; i < draftItems.length; i++)
            if (draftItems[i].action === "review") n++
        return n
    }

    Flickable {
        anchors.fill: parent
        contentWidth: width
        contentHeight: impCol.implicitHeight + 28
        clip: true
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        ColumnLayout {
            id: impCol
            width: Math.min(parent.width, 1140)
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: parent.top
            spacing: 14

            // Top action bar
            GlassCard {
                Layout.fillWidth: true
                Layout.preferredHeight: 50
                cardRadius: 16

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 16
                    anchors.rightMargin: 10
                    spacing: 9

                    Label {
                        text: "收件箱待入库（" + opsModel.inboxItems.length + "）"
                        font.pixelSize: theme.fontSize
                        font.weight: Font.DemiBold
                        color: theme.foreground
                    }
                    GlassChip {
                        visible: opsModel.importPlan.next_uid ? true : false
                        text: "下一编号 " + (opsModel.importPlan.next_uid || "")
                        variant: "neutral"
                        chipHeight: 22
                    }
                    Item { Layout.fillWidth: true }
                    PillButton {
                        text: "扫描收件箱"
                        variant: "soft"
                        compact: true
                        onClicked: opsModel.scanInbox()
                    }
                    PillButton {
                        text: "去正文生产"
                        variant: "ghost"
                        compact: true
                        onClicked: opsModel.openSection("split", "split")
                    }
                    PillButton {
                        text: "选择文件投递…"
                        variant: "primary"
                        onClicked: backend.pickAndImportBooks()
                    }
                }
            }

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
                    Label {
                        text: "检测到旧版清单，请重新点击「扫描收件箱」。"
                        color: theme.foreground
                        font.weight: Font.Medium
                        Layout.fillWidth: true
                    }
                }
            }

            // Empty dropzone (no bottom tip cards)
            GlassCard {
                visible: opsModel.inboxItems.length === 0 && root.draftItems.length === 0
                Layout.fillWidth: true
                implicitHeight: 340
                cardRadius: 20

                Rectangle {
                    anchors.fill: parent
                    anchors.margins: 22
                    radius: 14
                    color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.045 : 0.08)
                    border.width: 1
                    border.color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.30)

                    ColumnLayout {
                        anchors.centerIn: parent
                        width: Math.min(parent.width - 48, 440)
                        spacing: 10

                        Rectangle {
                            Layout.alignment: Qt.AlignHCenter
                            width: 54
                            height: 54
                            radius: 27
                            color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.16)
                            AppIcon {
                                anchors.centerIn: parent
                                name: "upload"
                                iconSize: 24
                                iconColor: theme.light ? Qt.darker(theme.accent, 1.30) : theme.accent
                            }
                        }

                        Label {
                            Layout.alignment: Qt.AlignHCenter
                            text: "收件箱为空"
                            font.family: root.serif
                            font.pixelSize: theme.fontSize + 6
                            font.weight: Font.Bold
                            color: theme.foreground
                        }

                        Label {
                            Layout.fillWidth: true
                            horizontalAlignment: Text.AlignHCenter
                            text: "拖入电子书到窗口任意位置，或点击右上角「选择文件投递…」"
                            font.pixelSize: Math.max(11, theme.fontSize - 1)
                            color: theme.muted
                            wrapMode: Text.Wrap
                        }

                        RowLayout {
                            Layout.alignment: Qt.AlignHCenter
                            Layout.topMargin: 4
                            spacing: 6
                            Repeater {
                                model: ["EPUB", "PDF", "MOBI", "AZW3", "TXT", "DOCX"]
                                delegate: GlassChip {
                                    required property string modelData
                                    text: modelData
                                    variant: "neutral"
                                    chipHeight: 22
                                }
                            }
                        }
                    }
                }
            }

            // Pending inbox files table
            GlassCard {
                visible: opsModel.inboxItems.length > 0
                Layout.fillWidth: true
                implicitHeight: Math.min(300, 40 + opsModel.inboxItems.length * 46)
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
                            anchors.leftMargin: 16
                            anchors.rightMargin: 16
                            spacing: 12
                            Label { text: "文件名"; Layout.preferredWidth: 0; Layout.fillWidth: true; font.pixelSize: Math.max(10, theme.fontSize - 3); color: theme.muted }
                            Label { text: "格式"; Layout.preferredWidth: 72; Layout.fillWidth: false; font.pixelSize: Math.max(10, theme.fontSize - 3); color: theme.muted }
                            Label { text: "大小"; Layout.preferredWidth: 90; Layout.fillWidth: false; font.pixelSize: Math.max(10, theme.fontSize - 3); color: theme.muted }
                            Label { text: "放入时间"; Layout.preferredWidth: 150; Layout.fillWidth: false; horizontalAlignment: Text.AlignRight; font.pixelSize: Math.max(10, theme.fontSize - 3); color: theme.muted }
                        }
                    }

                    ListView {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        model: opsModel.inboxItems
                        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
                        delegate: Rectangle {
                            required property var modelData
                            width: ListView.view.width
                            height: 45
                            color: "transparent"
                            Rectangle {
                                anchors.top: parent.top; anchors.left: parent.left; anchors.right: parent.right; height: 1
                                color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.065 : 0.10)
                            }
                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 16
                                anchors.rightMargin: 16
                                spacing: 12
                                Label {
                                    text: modelData.name || modelData.file || ""
                                    Layout.preferredWidth: 0
                                    Layout.fillWidth: true
                                    font.weight: Font.Medium
                                    color: theme.foreground
                                    elide: Text.ElideMiddle
                                }
                                Item {
                                    Layout.preferredWidth: 72
                                    Layout.fillWidth: false
                                    Layout.fillHeight: true
                                    GlassChip {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: String(modelData.format || modelData.ext || "").toUpperCase()
                                        variant: "accent"
                                        chipHeight: 20
                                    }
                                }
                                Label {
                                    text: root.fmtBytes(modelData.bytes || modelData.size)
                                    Layout.preferredWidth: 90
                                    Layout.fillWidth: false
                                    font.pixelSize: Math.max(10, theme.fontSize - 2)
                                    color: theme.muted
                                }
                                Label {
                                    text: String(modelData.mtime || "").replace("T", " ").slice(0, 16)
                                    Layout.preferredWidth: 150
                                    Layout.fillWidth: false
                                    horizontalAlignment: Text.AlignRight
                                    font.family: "monospace"
                                    font.pixelSize: Math.max(10, theme.fontSize - 3)
                                    color: theme.muted
                                }
                            }
                        }
                    }
                }
            }

            // Plan review & edit table
            GlassCard {
                visible: root.draftItems.length > 0
                Layout.fillWidth: true
                implicitHeight: planHeaderBar.implicitHeight + 48 + Math.min(420, root.draftItems.length * 56) + 20
                cardRadius: 18

                ColumnLayout {
                    anchors.fill: parent
                    spacing: 0

                    RowLayout {
                        id: planHeaderBar
                        Layout.fillWidth: true
                        Layout.leftMargin: 16
                        Layout.rightMargin: 14
                        Layout.topMargin: 12
                        Layout.bottomMargin: 12
                        spacing: 9

                        Label {
                            text: "入库核对清单（" + root.draftItems.length + "）"
                            font.pixelSize: theme.fontSize
                            font.weight: Font.Bold
                            color: theme.foreground
                        }
                        GlassChip {
                            visible: root.reviewCount() > 0
                            text: "待核 " + root.reviewCount() + " 行"
                            variant: "warn"
                            chipHeight: 21
                        }
                        GlassChip {
                            visible: root.draftDirty
                            text: "有未保存改动"
                            variant: "accent"
                            chipHeight: 21
                        }
                        Item { Layout.fillWidth: true }
                        PillButton {
                            text: "保存清单"
                            compact: true
                            variant: "soft"
                            enabled: root.draftDirty && root.planJobId.length > 0
                            onClicked: opsModel.saveImportPlan(root.planJobId, root.draftItems)
                        }
                        PillButton {
                            text: "执行入库"
                            compact: true
                            variant: "primary"
                            enabled: root.reviewCount() === 0 && !root.draftDirty && root.planJobId.length > 0
                            onClicked: opsModel.applyLatestImport()
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 36
                        color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.045 : 0.08)
                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 16
                            anchors.rightMargin: 16
                            spacing: 10
                            Label { text: "文件"; Layout.preferredWidth: 180; Layout.fillWidth: false; font.pixelSize: Math.max(10, theme.fontSize - 3); color: theme.muted }
                            Label { text: "识别结果"; Layout.preferredWidth: 92; Layout.fillWidth: false; font.pixelSize: Math.max(10, theme.fontSize - 3); color: theme.muted }
                            Label { text: "书名"; Layout.preferredWidth: 0; Layout.fillWidth: true; font.pixelSize: Math.max(10, theme.fontSize - 3); color: theme.muted }
                            Label { text: "处理方式"; Layout.preferredWidth: 96; Layout.fillWidth: false; font.pixelSize: Math.max(10, theme.fontSize - 3); color: theme.muted }
                            Label { text: "保留"; Layout.preferredWidth: 84; Layout.fillWidth: false; font.pixelSize: Math.max(10, theme.fontSize - 3); color: theme.muted }
                            Label { text: "书号"; Layout.preferredWidth: 84; Layout.fillWidth: false; font.pixelSize: Math.max(10, theme.fontSize - 3); color: theme.muted }
                        }
                    }

                    ListView {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        model: root.draftItems
                        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                        delegate: Rectangle {
                            required property int index
                            required property var modelData
                            width: ListView.view.width
                            height: 55
                            color: "transparent"
                            Rectangle {
                                anchors.top: parent.top; anchors.left: parent.left; anchors.right: parent.right; height: 1
                                color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.065 : 0.10)
                            }
                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 16
                                anchors.rightMargin: 16
                                spacing: 10

                                Label {
                                    text: modelData.file || ""
                                    Layout.preferredWidth: 180
                                    Layout.fillWidth: false
                                    elide: Text.ElideMiddle
                                    font.pixelSize: Math.max(10, theme.fontSize - 2)
                                    color: theme.muted
                                }
                                Item {
                                    Layout.preferredWidth: 92
                                    Layout.fillWidth: false
                                    Layout.fillHeight: true
                                    GlassChip {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: root.statusLabel(modelData.status)
                                        variant: root.statusVariant(modelData.status)
                                        chipHeight: 20
                                    }
                                }
                                GlassInput {
                                    Layout.preferredWidth: 0
                                    Layout.fillWidth: true
                                    fieldHeight: 30
                                    text: modelData.title || ""
                                    onEditingFinished: if (text !== (modelData.title || "")) root.updateDraft(index, "title", text.trim())
                                }
                                GlassComboBox {
                                    Layout.preferredWidth: 96
                                    Layout.fillWidth: false
                                    pill: true
                                    model: ["add", "replace", "delete", "review"]
                                    labelFunc: function(v) { return root.actionLabel(v) }
                                    displayText: root.actionLabel(currentText)
                                    currentIndex: Math.max(0, model.indexOf(modelData.action || "review"))
                                    onActivated: root.updateDraft(index, "action", currentText)
                                }
                                GlassComboBox {
                                    Layout.preferredWidth: 84
                                    Layout.fillWidth: false
                                    pill: true
                                    model: ["keep", "review", "drop"]
                                    labelFunc: function(v) { return v === "keep" ? "保留" : (v === "drop" ? "不留" : "待定") }
                                    displayText: currentText === "keep" ? "保留" : (currentText === "drop" ? "不留" : "待定")
                                    currentIndex: Math.max(0, model.indexOf(modelData.retention || "keep"))
                                    onActivated: root.updateDraft(index, "retention", currentText)
                                }
                                GlassInput {
                                    Layout.preferredWidth: 86
                                    Layout.fillWidth: false
                                    fieldHeight: 30
                                    mono: true
                                    text: modelData.uid || ""
                                    placeholderText: "B1234"
                                    onEditingFinished: if (text !== (modelData.uid || "")) root.updateDraft(index, "uid", text.trim())
                                }
                            }
                        }
                    }
                }
            }

            // Ignored files (if any)
            GlassCard {
                visible: opsModel.inboxIgnored.length > 0
                Layout.fillWidth: true
                implicitHeight: igCol.implicitHeight + 28
                cardRadius: 16

                ColumnLayout {
                    id: igCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 16
                    spacing: 6
                    Label {
                        text: "已忽略文件（" + opsModel.inboxIgnored.length + "）"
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
        }
    }
}
