import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Item {
    id: root

    property string qrMode: "pair"
    property bool includeCache: true
    property bool cacheOnly: false
    property bool includeLanBook: true
    property bool progressOpen: false
    property bool logOpen: false
    property var pickedUids: ({})
    property string selectedHost: ""

    readonly property var st: opsModel.mobileStatus || ({})
    readonly property bool isRunning: Boolean(st.running)
    readonly property bool hasConflict: Boolean(st.external_conflict)
    readonly property var candidates: (st.candidates && st.candidates.length !== undefined) ? st.candidates : []
    readonly property string activeQrSvg: qrMode === "web" ? String(st.web_qr_svg || "") : String(st.pair_qr_svg || "")
    readonly property string activeUri: qrMode === "web" ? String(st.web_drop_uri || "") : String(st.pair_uri || "")
    readonly property string maskedUri: {
        if (!st.base_url) return ""
        return qrMode === "web"
               ? (st.base_url + "/m#t=" + (st.token_masked || "••••"))
               : ("bc-pair://v1?base=" + st.base_url + "&token=" + (st.token_masked || "••••"))
    }
    readonly property var lanPreview: {
        const p = opsModel.mobileLanPreview
        if (!p || Object.keys(p).length === 0) return null
        return p.preview ? p.preview : p
    }
    readonly property var filteredCatalog: {
        const list = opsModel.mobileCatalog || []
        if (!cacheOnly) return list
        const out = []
        for (let i = 0; i < list.length; i++) {
            if (list[i].has_companion_cache) out.push(list[i])
        }
        return out
    }
    readonly property int pickedCount: {
        let n = 0
        for (const k in pickedUids) if (pickedUids[k]) n++
        return n
    }

    onStChanged: {
        if (!customHostField.inputItem.activeFocus)
            customHostField.text = String(st.custom_host || "")
        if (!portField.inputItem.activeFocus && st.port)
            portField.text = String(st.port)
        bindCombo.currentIndex = (st.bind === "127.0.0.1") ? 1 : 0
        uploadSwitch.checked = st.allow_upload !== false
        if (st.active_host)
            selectedHost = String(st.active_host)
    }

    function pickedList() {
        const out = []
        for (const k in pickedUids) if (pickedUids[k]) out.push(k)
        return out
    }

    function togglePick(uid, checked) {
        const copy = Object.assign({}, pickedUids)
        if (checked) copy[uid] = true
        else delete copy[uid]
        pickedUids = copy
    }

    function fmtTime(raw) {
        if (!raw) return ""
        const s = String(raw).replace("T", " ").replace(/\.\d+/, "").replace(/[+-]\d{2}:\d{2}$/, "").replace(/Z$/, "")
        return s.length > 16 ? s.slice(5, 16) : s
    }

    function fmtBytes(n) {
        const v = Number(n || 0)
        if (v >= 1024 * 1024) return (v / (1024 * 1024)).toFixed(1) + " MB"
        if (v >= 1024) return Math.round(v / 1024) + " KB"
        return v + " B"
    }

    function saveNetworkConfig() {
        const hostVal = hostCombo.currentIndex >= 0 && hostCombo.currentIndex < candidates.length
                        ? String(candidates[hostCombo.currentIndex].host || "")
                        : selectedHost
        const portVal = Number(portField.text) || 8780
        opsModel.mobileUpdateConfig({
            preferred_host: hostVal,
            custom_host: customHostField.text.trim(),
            bind: bindCombo.currentIndex === 1 ? "127.0.0.1" : "0.0.0.0",
            port: Math.min(65535, Math.max(1024, portVal)),
            allow_upload: uploadSwitch.checked
        })
    }

    Flickable {
        anchors.fill: parent
        contentWidth: width
        contentHeight: mobCol.implicitHeight + 28
        clip: true
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        ColumnLayout {
            id: mobCol
            width: Math.min(parent.width, 1140)
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: parent.top
            spacing: 14

            // Port conflict banner
            GlassCard {
                visible: root.hasConflict
                Layout.fillWidth: true
                implicitHeight: 46
                cardRadius: 14
                borderOverride: Qt.rgba(theme.danger.r, theme.danger.g, theme.danger.b, 0.45)
                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 16; anchors.rightMargin: 16
                    Label {
                        text: "端口 " + (root.st.port || "") + " 已被外部进程占用"
                        font.weight: Font.DemiBold
                        color: theme.danger
                    }
                }
            }

            // Hero grid: control & network config + QR card
            GridLayout {
                id: heroGrid
                readonly property bool stacked: mobCol.width < 820
                Layout.fillWidth: true
                columns: stacked ? 1 : 2
                columnSpacing: 14
                rowSpacing: 14

                // Left: Control & Network config
                GlassCard {
                    id: ctrlCard
                    Layout.fillWidth: true
                    Layout.preferredHeight: heroGrid.stacked
                                            ? (ctrlCol.implicitHeight + 36)
                                            : Math.max(ctrlCol.implicitHeight + 36, qrCol.implicitHeight + 36)
                    cardRadius: 18

                    ColumnLayout {
                        id: ctrlCol
                        anchors.left: parent.left; anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: 18
                        spacing: 12

                        RowLayout {
                            Layout.fillWidth: true; spacing: 10
                            Label {
                                text: "手机连接服务"
                                font.pixelSize: theme.fontSize + 1
                                font.weight: Font.Bold
                                color: theme.foreground
                            }
                            GlassChip {
                                text: root.isRunning ? "运行中" : (root.hasConflict ? "端口占用" : "未启动")
                                variant: root.isRunning ? "ok" : (root.hasConflict ? "danger" : "neutral")
                                showDot: true
                                chipHeight: 22
                            }
                            Item { Layout.fillWidth: true }
                            Label {
                                text: "连接码 " + (root.st.token_masked || "—")
                                font.family: "monospace"
                                font.pixelSize: Math.max(10, theme.fontSize - 2)
                                color: theme.muted
                            }
                        }

                        Flow {
                            Layout.fillWidth: true
                            spacing: 8
                            PillButton {
                                visible: !root.isRunning
                                text: "开启服务"
                                variant: "primary"; compact: true
                                onClicked: opsModel.mobileAction("start")
                            }
                            PillButton {
                                visible: root.isRunning
                                text: "重启服务"
                                variant: "soft"; compact: true
                                onClicked: opsModel.mobileAction("restart")
                            }
                            PillButton {
                                visible: root.isRunning
                                text: "停止服务"
                                variant: "danger"; compact: true
                                onClicked: opsModel.mobileAction("stop")
                            }
                            PillButton {
                                text: "重置连接码"
                                variant: "ghost"; compact: true
                                onClicked: rotateDialog.open()
                            }
                            PillButton {
                                visible: Boolean(root.st.port) && !Boolean(root.st.search_running)
                                text: "一键启动检索服务"
                                variant: "teal"; compact: true
                                onClicked: opsModel.mobileStartSearch()
                            }
                            GlassChip {
                                visible: Boolean(root.st.search_running)
                                text: "跨书检索已就绪"
                                variant: "ok"
                                chipHeight: 26
                            }
                        }

                        GridLayout {
                            Layout.fillWidth: true
                            columns: 2
                            columnSpacing: 12
                            rowSpacing: 12

                            ColumnLayout {
                                Layout.fillWidth: true; spacing: 5
                                Label { text: "配对访问地址"; font.pixelSize: Math.max(10, theme.fontSize - 2); font.weight: Font.Medium; color: theme.muted; Layout.leftMargin: 2 }
                                GlassComboBox {
                                    id: hostCombo
                                    Layout.fillWidth: true
                                    pill: false
                                    model: root.candidates.map(function(c) { return c.label || c.host || "" })
                                    currentIndex: {
                                        for (let i = 0; i < root.candidates.length; i++) {
                                            if (root.candidates[i].host === root.st.active_host && !root.st.custom_host)
                                                return i
                                        }
                                        return 0
                                    }
                                }
                            }
                            GlassInput {
                                id: customHostField
                                Layout.fillWidth: true
                                label: "手动填写地址（可选）"
                                placeholderText: "如 192.168.1.10"
                            }
                            ColumnLayout {
                                Layout.fillWidth: true; spacing: 5
                                Label { text: "连接范围"; font.pixelSize: Math.max(10, theme.fontSize - 2); font.weight: Font.Medium; color: theme.muted; Layout.leftMargin: 2 }
                                GlassComboBox {
                                    id: bindCombo
                                    Layout.fillWidth: true
                                    pill: false
                                    model: ["同一 Wi-Fi 可连", "仅本机连接"]
                                }
                            }
                            GlassInput {
                                id: portField
                                Layout.fillWidth: true
                                mono: true
                                label: "连接端口"
                                inputMethodHints: Qt.ImhDigitsOnly
                                text: String(root.st.port || 8780)
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true; spacing: 10
                            Label { text: "允许手机网页快传文件"; font.weight: Font.Medium; color: theme.foreground }
                            SoftSwitch { id: uploadSwitch; checked: root.st.allow_upload !== false }
                            Item { Layout.fillWidth: true }
                            PillButton {
                                text: "保存网络设置"
                                variant: "teal"; compact: true
                                onClicked: root.saveNetworkConfig()
                            }
                        }

                        // Collapsible gateway log
                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: gLogCol.implicitHeight + 14
                            radius: 12
                            color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.035 : 0.07)
                            ColumnLayout {
                                id: gLogCol
                                anchors.left: parent.left; anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.leftMargin: 12; anchors.rightMargin: 12
                                spacing: 6
                                Item {
                                    Layout.fillWidth: true
                                    implicitHeight: gLogHeaderRow.implicitHeight
                                    RowLayout {
                                        id: gLogHeaderRow
                                        anchors.fill: parent; spacing: 6
                                        AppIcon { name: root.logOpen ? "chevronDown" : "chevronRight"; iconSize: 13; iconColor: theme.muted }
                                        Label { text: "服务运行记录"; font.pixelSize: Math.max(10, theme.fontSize - 2); font.weight: Font.DemiBold; color: theme.foreground; Layout.fillWidth: true }
                                    }
                                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.logOpen = !root.logOpen }
                                }
                                TextArea {
                                    visible: root.logOpen
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 110
                                    readOnly: true
                                    font.family: "monospace"
                                    font.pixelSize: 11
                                    text: String(root.st.log_tail || "暂无运行日志")
                                    color: theme.foreground
                                    background: Rectangle { radius: 8; color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.06) }
                                }
                            }
                        }
                    }
                }

                // Right: QR Code & Pair
                GlassCard {
                    id: qrCard
                    Layout.fillWidth: heroGrid.stacked
                    Layout.preferredWidth: heroGrid.stacked ? -1 : 395
                    Layout.preferredHeight: heroGrid.stacked
                                            ? (qrCol.implicitHeight + 36)
                                            : Math.max(ctrlCol.implicitHeight + 36, qrCol.implicitHeight + 36)
                    cardRadius: 18

                    ColumnLayout {
                        id: qrCol
                        anchors.left: parent.left; anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.leftMargin: 18; anchors.rightMargin: 18
                        spacing: 12

                        RowLayout {
                            Layout.fillWidth: true
                            Label { text: "扫码配对与快传"; font.pixelSize: theme.fontSize + 1; font.weight: Font.Bold; color: theme.foreground; Layout.fillWidth: true }
                            SegmentedBar {
                                currentKey: root.qrMode
                                items: [
                                    { key: "pair", label: "客户端配对" },
                                    { key: "web", label: "网页投递" }
                                ]
                                onSelected: function(k) { root.qrMode = k }
                            }
                        }

                        Rectangle {
                            Layout.alignment: Qt.AlignHCenter
                            width: 196; height: 196; radius: 14
                            color: "#ffffff"
                            border.width: 1
                            border.color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.10)

                            Image {
                                anchors.fill: parent
                                anchors.margins: 10
                                visible: root.activeQrSvg.length > 0
                                sourceSize.width: 352
                                sourceSize.height: 352
                                fillMode: Image.PreserveAspectFit
                                smooth: false
                                source: root.activeQrSvg
                                        ? ("data:image/svg+xml;utf8," + encodeURIComponent(root.activeQrSvg))
                                        : ""
                            }

                            Label {
                                anchors.centerIn: parent
                                visible: root.activeQrSvg.length === 0
                                text: "暂未生成二维码"
                                font.pixelSize: Math.max(10, theme.fontSize - 2)
                                color: "#666"
                            }
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: uriLbl.implicitHeight + 14
                            radius: 10
                            color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.045 : 0.10)
                            Label {
                                id: uriLbl
                                anchors.fill: parent; anchors.margins: 7
                                text: root.maskedUri || "—"
                                font.family: "monospace"
                                font.pixelSize: 10
                                color: theme.muted
                                elide: Text.ElideMiddle
                                horizontalAlignment: Text.AlignHCenter
                            }
                        }

                        RowLayout {
                            Layout.alignment: Qt.AlignHCenter
                            PillButton {
                                text: root.qrMode === "web" ? "复制快传地址" : "复制配对链接"
                                variant: "primary"; compact: true
                                enabled: root.activeUri.length > 0
                                onClicked: opsModel.copyText(root.activeUri)
                            }
                        }
                    }
                }
            }

            // Outbox & Pushable catalog
            GlassCard {
                Layout.fillWidth: true
                implicitHeight: obCol.implicitHeight + 30
                cardRadius: 18

                ColumnLayout {
                    id: obCol
                    anchors.left: parent.left; anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.leftMargin: 18; anchors.rightMargin: 18
                    spacing: 12

                    RowLayout {
                        Layout.fillWidth: true; spacing: 10
                        Label { text: "推送队列与可读书目"; font.pixelSize: theme.fontSize + 1; font.weight: Font.Bold; color: theme.foreground }
                        GlassChip { text: "待拉取 " + opsModel.mobileOutbox.length + " 本"; variant: opsModel.mobileOutbox.length > 0 ? "warn" : "ok"; chipHeight: 22 }
                        Item { Layout.fillWidth: true }
                        PillButton {
                            text: "清空队列"
                            variant: "ghost"; compact: true
                            enabled: opsModel.mobileOutbox.length > 0
                            onClicked: opsModel.mobileClearOutbox()
                        }
                    }

                    Flow {
                        visible: opsModel.mobileOutbox.length > 0
                        Layout.fillWidth: true
                        spacing: 8
                        Repeater {
                            model: opsModel.mobileOutbox
                            delegate: Rectangle {
                                required property var modelData
                                implicitWidth: chipRow.implicitWidth + 16
                                implicitHeight: 28
                                radius: 14
                                color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.12 : 0.22)
                                RowLayout {
                                    id: chipRow
                                    anchors.centerIn: parent
                                    spacing: 6
                                    Label { text: modelData.title || modelData.uid || ""; font.pixelSize: 11; color: theme.foreground }
                                    GlassChip { text: modelData.include_cache ? "含缓存" : "仅正文"; variant: modelData.include_cache ? "ok" : "neutral"; chipHeight: 18 }
                                    AppIcon {
                                        name: "close"; iconSize: 12; iconColor: theme.muted
                                        MouseArea {
                                            anchors.fill: parent; anchors.margins: -4; cursorShape: Qt.PointingHandCursor
                                            onClicked: opsModel.mobileRemoveOutbox([String(modelData.ticket_id || "")])
                                        }
                                    }
                                }
                            }
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true; spacing: 10
                        GlassInput {
                            id: mobQInput
                            Layout.preferredWidth: 260
                            pill: true
                            iconName: "search"
                            placeholderText: "按书名 / 作者 / 编号筛选…"
                            onAccepted: opsModel.refreshMobileCatalog(text)
                            onTextEdited: function() { mobCatTimer.restart() }
                        }
                        Timer {
                            id: mobCatTimer; interval: 260; repeat: false
                            onTriggered: opsModel.refreshMobileCatalog(mobQInput.text)
                        }
                        GlassCheckBox { checked: root.cacheOnly; text: "仅已有缓存"; onToggled: function(c) { root.cacheOnly = c } }
                        GlassCheckBox { checked: root.includeCache; text: "附带伴读缓存"; onToggled: function(c) { root.includeCache = c } }
                        Item { Layout.fillWidth: true }
                        PillButton {
                            text: "推送选中 (" + root.pickedCount + ")"
                            variant: "primary"; compact: true
                            enabled: root.pickedCount > 0
                            onClicked: {
                                opsModel.mobileEnqueue(root.pickedList(), root.includeCache)
                                root.pickedUids = ({})
                            }
                        }
                    }

                    // Catalog list (capped clean viewport)
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: Math.min(280, Math.max(90, root.filteredCatalog.length * 42 + 34))
                        radius: 13
                        color: "transparent"
                        border.width: 1
                        border.color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.08 : 0.14)
                        clip: true

                        ColumnLayout {
                            anchors.fill: parent; spacing: 0
                            Rectangle {
                                Layout.fillWidth: true; Layout.preferredHeight: 34
                                color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.045 : 0.08)
                                RowLayout {
                                    anchors.fill: parent; anchors.leftMargin: 12; anchors.rightMargin: 12; spacing: 8
                                    Label { text: "选"; Layout.preferredWidth: 32; Layout.fillWidth: false; font.pixelSize: 10; color: theme.muted }
                                    Label { text: "编号"; Layout.preferredWidth: 68; Layout.fillWidth: false; font.pixelSize: 10; color: theme.muted }
                                    Label { text: "书名与作者"; Layout.preferredWidth: 0; Layout.fillWidth: true; font.pixelSize: 10; color: theme.muted }
                                    Label { text: "章节"; Layout.preferredWidth: 56; Layout.fillWidth: false; horizontalAlignment: Text.AlignRight; font.pixelSize: 10; color: theme.muted }
                                    Label { text: "缓存"; Layout.preferredWidth: 66; Layout.fillWidth: false; font.pixelSize: 10; color: theme.muted }
                                    Label { text: "操作"; Layout.preferredWidth: 136; Layout.fillWidth: false; horizontalAlignment: Text.AlignRight; font.pixelSize: 10; color: theme.muted }
                                }
                            }
                            ListView {
                                Layout.fillWidth: true; Layout.fillHeight: true; clip: true
                                model: root.filteredCatalog
                                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
                                delegate: Rectangle {
                                    required property var modelData
                                    readonly property string uid: String(modelData.uid || "")
                                    width: ListView.view.width; height: 42; color: "transparent"
                                    Rectangle { anchors.top: parent.top; anchors.left: parent.left; anchors.right: parent.right; height: 1; color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.06) }
                                    RowLayout {
                                        anchors.fill: parent; anchors.leftMargin: 12; anchors.rightMargin: 12; spacing: 8
                                        GlassCheckBox {
                                            Layout.preferredWidth: 32; Layout.fillWidth: false
                                            checked: Boolean(root.pickedUids[uid])
                                            onToggled: function(c) { root.togglePick(uid, c) }
                                        }
                                        Label { text: uid; Layout.preferredWidth: 68; Layout.fillWidth: false; font.family: "monospace"; font.pixelSize: 11; color: theme.light ? Qt.darker(theme.accent, 1.3) : theme.accent }
                                        Label {
                                            text: (modelData.title || uid) + (modelData.author ? (" · " + modelData.author) : "")
                                            Layout.preferredWidth: 0; Layout.fillWidth: true; elide: Text.ElideRight; color: theme.foreground
                                        }
                                        Label { text: String(modelData.logical_chapter_count || 0); Layout.preferredWidth: 56; Layout.fillWidth: false; horizontalAlignment: Text.AlignRight; color: theme.muted }
                                        Item {
                                            Layout.preferredWidth: 66; Layout.fillWidth: false; Layout.fillHeight: true
                                            GlassChip {
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: modelData.has_companion_cache ? "含缓存" : "无"
                                                variant: modelData.has_companion_cache ? "ok" : "neutral"
                                                chipHeight: 19
                                            }
                                        }
                                        Row {
                                            Layout.preferredWidth: 136; Layout.fillWidth: false; layoutDirection: Qt.RightToLeft; spacing: 5
                                            PillButton {
                                                text: "下载"
                                                compact: true; implicitHeight: 24; horizontalPadding: 8; fontSize: 10; variant: "ghost"
                                                onClicked: {
                                                    const ic = root.includeCache ? "1" : "0"
                                                    Qt.openUrlExternally(opsModel.opsBaseUrl + "/api/mobile/bundle?uid=" + encodeURIComponent(uid) + "&include_cache=" + ic)
                                                }
                                            }
                                            PillButton {
                                                text: "推送"
                                                compact: true; implicitHeight: 24; horizontalPadding: 8; fontSize: 10; variant: "teal"
                                                onClicked: opsModel.mobileEnqueue([uid], root.includeCache)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // Collapsible reading progress table
                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: progCol.implicitHeight + 14
                        radius: 12
                        color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.035 : 0.07)
                        ColumnLayout {
                            id: progCol
                            anchors.left: parent.left; anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.leftMargin: 12; anchors.rightMargin: 12
                            spacing: 6
                            Item {
                                Layout.fillWidth: true
                                implicitHeight: progHeaderRow.implicitHeight
                                RowLayout {
                                    id: progHeaderRow
                                    anchors.fill: parent; spacing: 6
                                    AppIcon { name: root.progressOpen ? "chevronDown" : "chevronRight"; iconSize: 13; iconColor: theme.muted }
                                    Label { text: "多端阅读进度（" + opsModel.mobileProgress.length + " 本已同步）"; font.weight: Font.DemiBold; color: theme.foreground; Layout.fillWidth: true }
                                }
                                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.progressOpen = !root.progressOpen }
                            }
                            ColumnLayout {
                                visible: root.progressOpen
                                Layout.fillWidth: true; spacing: 5
                                Repeater {
                                    model: opsModel.mobileProgress
                                    delegate: RowLayout {
                                        required property var modelData
                                        Layout.fillWidth: true; spacing: 8
                                        Label { text: modelData.uid || ""; font.family: "monospace"; Layout.preferredWidth: 68; color: theme.light ? Qt.darker(theme.accent, 1.3) : theme.accent }
                                        Label { text: modelData.title || modelData.uid || ""; Layout.fillWidth: true; elide: Text.ElideRight; color: theme.foreground }
                                        Label { text: ((modelData.shards || []).length) + " 台设备"; color: theme.muted; font.pixelSize: 11 }
                                    }
                                }
                                Label { visible: opsModel.mobileProgress.length === 0; text: "尚无同步进度"; color: theme.muted; font.pixelSize: 11 }
                            }
                        }
                    }
                }
            }

            // Mobile -> Desktop: LAN pull + Inbox
            GlassCard {
                Layout.fillWidth: true
                implicitHeight: recvCol.implicitHeight + 30
                cardRadius: 18

                ColumnLayout {
                    id: recvCol
                    anchors.left: parent.left; anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.leftMargin: 18; anchors.rightMargin: 18
                    spacing: 12

                    Label { text: "手机传回桌面接收"; font.pixelSize: theme.fontSize + 1; font.weight: Font.Bold; color: theme.foreground }

                    GridLayout {
                        Layout.fillWidth: true
                        columns: width < 700 ? 1 : 2
                        columnSpacing: 12; rowSpacing: 10
                        GlassInput {
                            id: lanUrlField
                            Layout.fillWidth: true
                            label: "手机分享链接"
                            mono: true
                            placeholderText: "http://192.168.1.x:9721/share/v1?code=..."
                        }
                        GlassInput {
                            id: lanCodeField
                            Layout.fillWidth: true
                            label: "6 位配对码（可选）"
                            mono: true
                            placeholderText: "如 123-456"
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true; spacing: 10
                        PillButton {
                            text: "预览"
                            variant: "soft"; compact: true
                            enabled: lanUrlField.text.trim().length > 0
                            onClicked: opsModel.mobileLanPull("preview", lanUrlField.text.trim(), lanCodeField.text.trim(), root.includeLanBook)
                        }
                        GlassCheckBox {
                            visible: Boolean(root.lanPreview)
                            checked: root.includeLanBook
                            text: "同时拉取原书"
                            onToggled: function(c) { root.includeLanBook = c }
                        }
                        PillButton {
                            visible: Boolean(root.lanPreview)
                            text: "拉取到桌面"
                            variant: "primary"; compact: true
                            onClicked: opsModel.mobileLanPull("fetch", lanUrlField.text.trim(), lanCodeField.text.trim(), root.includeLanBook)
                        }
                        Item { Layout.fillWidth: true }
                    }

                    Rectangle {
                        visible: Boolean(root.lanPreview)
                        Layout.fillWidth: true
                        implicitHeight: pvRow.implicitHeight + 16
                        radius: 12
                        color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.10)
                        RowLayout {
                            id: pvRow
                            anchors.left: parent.left; anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.leftMargin: 12; anchors.rightMargin: 12
                            spacing: 8
                            Label {
                                text: "《" + ((root.lanPreview && root.lanPreview.title) || "未命名") + "》"
                                font.weight: Font.Bold; color: theme.foreground
                            }
                            GlassChip { text: "导图 " + ((root.lanPreview && root.lanPreview.mapCount) || 0); variant: "neutral"; chipHeight: 19 }
                            GlassChip { text: "批注 " + ((root.lanPreview && root.lanPreview.noteCount) || 0); variant: "neutral"; chipHeight: 19 }
                            GlassChip { text: "问答 " + ((root.lanPreview && root.lanPreview.qaCount) || 0); variant: "neutral"; chipHeight: 19 }
                            GlassChip {
                                visible: Boolean(root.lanPreview && root.lanPreview.includeBookFile)
                                text: "含原书 " + root.fmtBytes(root.lanPreview ? root.lanPreview.bookSizeBytes : 0)
                                variant: "ok"; chipHeight: 19
                            }
                            Item { Layout.fillWidth: true }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 1
                        color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.07 : 0.12)
                    }

                    Label {
                        visible: opsModel.mobileInbox.length === 0
                        text: "尚未收到手机伴读资料包"
                        color: theme.muted
                    }

                    Repeater {
                        model: opsModel.mobileInbox
                        delegate: RowLayout {
                            required property var modelData
                            Layout.fillWidth: true; spacing: 10
                            Label {
                                text: (modelData.title || modelData.item_id || "") + (modelData.author ? (" · " + modelData.author) : "")
                                font.weight: Font.DemiBold; color: theme.foreground
                                Layout.fillWidth: true; elide: Text.ElideRight
                            }
                            GlassChip {
                                text: modelData.source === "lan_pull" ? "Wi-Fi 直传" : "手机网页上传"
                                variant: "neutral"; chipHeight: 20
                            }
                            Label {
                                text: "导图 " + (modelData.map_count || 0) + " · 批注 " + (modelData.note_count || 0) + " · 问答 " + (modelData.qa_count || 0)
                                font.pixelSize: 11; color: theme.muted
                            }
                            Label { text: root.fmtTime(modelData.received_at); font.pixelSize: 11; color: theme.muted }
                            PillButton {
                                visible: !Boolean(modelData.imported_to_inbox) && Boolean(modelData.has_book)
                                text: "转入收件箱"
                                variant: "teal"; compact: true
                                onClicked: opsModel.mobileInboxToImport(String(modelData.item_id || ""))
                            }
                            GlassChip {
                                visible: Boolean(modelData.imported_to_inbox)
                                text: "已投递"
                                variant: "ok"; chipHeight: 20
                            }
                        }
                    }
                }
            }
        }
    }

    GlassDialog {
        id: rotateDialog
        width: 400
        dangerTone: true
        dialogTitle: "重置连接码"

        bodyContent: ColumnLayout {
            anchors.left: parent.left; anchors.right: parent.right
            anchors.leftMargin: 22; anchors.rightMargin: 22
            anchors.topMargin: 4; anchors.bottomMargin: 18
            Label {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                text: "重置后旧配对链接将立即失效，手机需要重新扫码配对。"
                color: theme.foreground
            }
            Item { Layout.preferredHeight: 4 }
        }

        footerContent: [
            Item { Layout.fillWidth: true },
            PillButton { text: "取消"; variant: "ghost"; onClicked: rotateDialog.close() },
            PillButton { text: "确认重置"; variant: "danger"; onClicked: { opsModel.mobileAction("rotate"); rotateDialog.close() } }
        ]
    }
}
