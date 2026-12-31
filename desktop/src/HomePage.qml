import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Item {
    id: root
    signal openImport()
    signal openSettings()

    readonly property var ov: backend.overview
    readonly property var latest: ov.latest_issue || null
    readonly property var recentBooks: ov.recent_books || []
    readonly property string serif: "Noto Serif CJK SC"

    function issueTitle(item) {
        if (!item) return "还没有生成日课"
        return item.headline || item.title || "无标题日课"
    }

    function issueBookTitle(item) {
        if (!item) return ""
        if (item.book && typeof item.book === "object") return item.book.title || ""
        return item.book_title || (typeof item.book === "string" ? item.book : "")
    }

    function issueSummary(item) {
        if (!item) return "运行日课任务后，每天会从书库挑出一章做成一页夹页。"
        if (item.quote && typeof item.quote === "object" && item.quote.text) return "「" + item.quote.text + "」"
        if (Array.isArray(item.body) && item.body.length > 0) return String(item.body[0])
        return item.summary || item.excerpt || (typeof item.body === "string" ? item.body : "") || "打开往期日课查看全文与原文摘录。"
    }

    function formatNumber(n) {
        if (n === undefined || n === null) return "—"
        return Number(n).toLocaleString(Qt.locale(), 'f', 0)
    }

    function formatChars(n) {
        if (!n) return "0"
        const num = Number(n)
        if (num >= 100000000) return (num / 100000000).toFixed(2) + " 亿"
        if (num >= 10000) return (num / 10000).toFixed(1) + " 万"
        return String(num)
    }

    function tintBg(kind) {
        if (kind === "rose") return theme.light ? Qt.rgba(0.843, 0.510, 0.494, 0.17) : Qt.rgba(0.843, 0.510, 0.494, 0.24)
        if (kind === "gold") return theme.light ? Qt.rgba(0.918, 0.616, 0.204, 0.18) : Qt.rgba(0.918, 0.616, 0.204, 0.24)
        if (kind === "iris") return theme.light ? Qt.rgba(0.565, 0.478, 0.663, 0.18) : Qt.rgba(0.565, 0.478, 0.663, 0.24)
        return Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.15 : 0.24)
    }

    function tintFg(kind) {
        if (kind === "rose") return theme.light ? "#a85a56" : "#e5a3a0"
        if (kind === "gold") return theme.light ? "#8f5a10" : "#f2c179"
        if (kind === "iris") return theme.light ? "#6e558a" : "#c7b2e0"
        return theme.light ? Qt.darker(theme.accent, 1.30) : theme.accent
    }

    Flickable {
        anchors.fill: parent
        contentWidth: width
        contentHeight: mainCol.implicitHeight + 48
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        maximumFlickVelocity: 6000
        flickDeceleration: 2400
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        ColumnLayout {
            id: mainCol
            width: Math.min(parent.width - 56, 1120)
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: parent.top
            anchors.topMargin: 14
            spacing: 13

            // Hero greeting row
            RowLayout {
                Layout.fillWidth: true
                spacing: 24

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    GlassChip {
                        text: ov.today ? (ov.today.replace(/-/g, ".") + (ov.weekday ? (" · " + ov.weekday) : "")) : "个人书库工作台"
                        variant: "accent"
                        showDot: true
                        chipHeight: 24
                    }

                    Label {
                        text: ov.workspace_name ? ("今天读哪一页，" + ov.workspace_name) : "欢迎使用书库"
                        font.family: root.serif
                        font.pixelSize: theme.fontSize + 19
                        font.weight: Font.Bold
                        color: theme.foreground
                        wrapMode: Text.Wrap
                        Layout.fillWidth: true
                    }

                    Label {
                        text: backend.needsWizard
                              ? "先创建一个空书库或打开已有目录，拖入 EPUB / PDF / DOCX 即可开始。"
                              : "本地全文索引、分层伴读与原文引证问答都在这一扇原生窗口里。"
                        font.pixelSize: theme.fontSize
                        color: theme.muted
                        wrapMode: Text.Wrap
                        Layout.fillWidth: true
                    }
                }

                RowLayout {
                    Layout.alignment: Qt.AlignBottom
                    Layout.bottomMargin: 4
                    spacing: 10

                    PillButton {
                        text: "找一段"
                        variant: "primary"
                        horizontalPadding: 22
                        onClicked: backend.switchTab("search")
                    }
                    PillButton {
                        text: "翻开书"
                        variant: "ghost"
                        horizontalPadding: 22
                        onClicked: backend.switchTab("reading")
                    }
                }
            }

            // 4 glass stat tiles
            GridLayout {
                Layout.fillWidth: true
                columns: width < 720 ? 2 : 4
                columnSpacing: 15
                rowSpacing: 15

                Repeater {
                    model: [
                        { label: "可读藏书", value: root.formatNumber(ov.readable), unit: "本", hint: "已拆章可检索正文", icon: "bookOpen", tint: "teal" },
                        { label: "累计章节", value: root.formatNumber(ov.chapters), unit: "章", hint: "Markdown 结构化章", icon: "layers", tint: "rose" },
                        { label: "正文体量", value: root.formatChars(ov.chars), unit: "字", hint: "全库可引证文本", icon: "type", tint: "gold" },
                        { label: "往期日课", value: root.formatNumber(ov.issue_count), unit: "期", hint: ov.daily_is_today ? "今日已更新" : "点击浏览归档", icon: "calendar", tint: "iris" }
                    ]

                    delegate: GlassCard {
                        required property var modelData
                        Layout.fillWidth: true
                        implicitHeight: statInner.implicitHeight + 24
                        cardRadius: 18
                        hovered: stMa.containsMouse

                        ColumnLayout {
                            id: statInner
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.leftMargin: 18
                            anchors.rightMargin: 18
                            spacing: 6

                            RowLayout {
                                Layout.fillWidth: true
                                Label {
                                    text: modelData.label
                                    font.pixelSize: Math.max(11, theme.fontSize - 1)
                                    color: theme.muted
                                    Layout.fillWidth: true
                                }
                                Rectangle {
                                    width: 28
                                    height: 28
                                    radius: 14
                                    color: root.tintBg(modelData.tint)
                                    AppIcon {
                                        anchors.centerIn: parent
                                        name: modelData.icon
                                        iconSize: 14
                                        iconColor: root.tintFg(modelData.tint)
                                    }
                                }
                            }

                            RowLayout {
                                spacing: 5
                                Label {
                                    text: modelData.value
                                    font.pixelSize: theme.fontSize + 15
                                    font.weight: Font.Bold
                                    color: theme.foreground
                                }
                                Label {
                                    text: modelData.unit
                                    font.pixelSize: Math.max(11, theme.fontSize - 1)
                                    color: theme.muted
                                    Layout.alignment: Qt.AlignBottom
                                    Layout.bottomMargin: 3
                                }
                            }

                            Label {
                                text: modelData.hint
                                font.pixelSize: Math.max(10, theme.fontSize - 2)
                                color: theme.muted
                                elide: Text.ElideRight
                                Layout.fillWidth: true
                            }
                        }

                        MouseArea {
                            id: stMa
                            anchors.fill: parent
                            hoverEnabled: true
                            acceptedButtons: modelData.icon === "calendar" ? Qt.LeftButton : Qt.NoButton
                            cursorShape: modelData.icon === "calendar" ? Qt.PointingHandCursor : Qt.ArrowCursor
                            onClicked: if (modelData.icon === "calendar") backend.switchTab("daily")
                        }
                    }
                }
            }

            // Equal-height split: Daily card + Quick actions
            GridLayout {
                Layout.fillWidth: true
                columns: width < 820 ? 1 : 2
                columnSpacing: 16
                rowSpacing: 16

                GlassCard {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    implicitHeight: Math.max(dailyCol.implicitHeight + 36, 194)
                    cardRadius: 20

                    // Soft corner glow
                    SoftGlow {
                        anchors.fill: parent
                        glowColor: theme.accent
                        glowAlpha: theme.light ? 0.16 : 0.20
                        centerX: 0.92
                        centerY: -0.10
                        radiusPx: 230
                    }
                    SoftGlow {
                        anchors.fill: parent
                        glowColor: theme.colors.cyan || "#d7827e"
                        glowAlpha: theme.light ? 0.12 : 0.14
                        centerX: 0.08
                        centerY: 1.15
                        radiusPx: 200
                    }

                    ColumnLayout {
                        id: dailyCol
                        anchors.fill: parent
                        anchors.leftMargin: 24
                        anchors.rightMargin: 24
                        anchors.topMargin: 22
                        anchors.bottomMargin: 20
                        spacing: 10

                        RowLayout {
                            Layout.fillWidth: true
                            GlassChip {
                                text: ov.daily_is_today ? "今日夹页 · 日课" : "最近一期 · 日课"
                                variant: "accent"
                                chipHeight: 24
                            }
                            Item { Layout.fillWidth: true }
                            GlassChip {
                                visible: root.latest !== null
                                text: root.latest ? (root.latest.date || "") : ""
                                variant: "neutral"
                                chipHeight: 22
                            }
                        }

                        Label {
                            text: root.issueTitle(root.latest)
                            font.pixelSize: theme.fontSize + 12
                            font.weight: Font.Bold
                            color: theme.foreground
                            wrapMode: Text.Wrap
                            Layout.fillWidth: true
                            Layout.topMargin: 2
                        }

                        Label {
                            text: root.issueSummary(root.latest)
                            font.pixelSize: theme.fontSize
                            lineHeight: 1.65
                            color: theme.muted
                            wrapMode: Text.Wrap
                            maximumLineCount: 3
                            elide: Text.ElideRight
                            Layout.fillWidth: true
                        }

                        Item { Layout.fillHeight: true }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 10

                            Label {
                                readonly property string bt: root.issueBookTitle(root.latest)
                                visible: bt.length > 0
                                text: "《" + bt + "》"
                                font.pixelSize: Math.max(11, theme.fontSize - 1)
                                font.weight: Font.Medium
                                color: theme.muted
                                elide: Text.ElideRight
                                Layout.fillWidth: true
                            }
                            Item { visible: root.issueBookTitle(root.latest).length === 0; Layout.fillWidth: true }

                            PillButton {
                                text: "读这一期"
                                variant: "primary"
                                compact: true
                                trailingIcon: "arrowRight"
                                horizontalPadding: 15
                                enabled: root.latest !== null
                                onClicked: backend.switchTab("daily")
                            }
                        }
                    }
                }

                GlassCard {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    implicitHeight: Math.max(actCol.implicitHeight + 36, 210)
                    cardRadius: 20

                    ColumnLayout {
                        id: actCol
                        anchors.fill: parent
                        anchors.margins: 18
                        spacing: 9

                        Label {
                            text: "快捷操作"
                            font.pixelSize: Math.max(11, theme.fontSize - 2)
                            font.weight: Font.DemiBold
                            color: theme.muted
                            Layout.leftMargin: 2
                        }

                        Repeater {
                            model: [
                                { title: "导入电子书到收件箱", desc: "EPUB · PDF · MOBI · DOCX", icon: "upload", action: "import" },
                                { title: "打开统一操作台", desc: "新书入库、书目分类与维护", icon: "sliders", action: "ops" },
                                { title: "AI 端点与系统体检", desc: "OpenAI / Anthropic", icon: "sparkles", action: "settings" }
                            ]

                            delegate: Rectangle {
                                required property var modelData
                                Layout.fillWidth: true
                                implicitHeight: 54
                                radius: 13
                                color: theme.light
                                       ? (qMa.containsMouse ? "#fffdfa" : Qt.rgba(1, 0.992, 0.980, 0.72))
                                       : Qt.rgba(theme.surfaceAlt.r, theme.surfaceAlt.g, theme.surfaceAlt.b, qMa.containsMouse ? 0.90 : 0.62)
                                border.width: 1
                                border.color: qMa.containsMouse
                                              ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.34)
                                              : (theme.light ? Qt.rgba(1, 1, 1, 0.92) : Qt.rgba(1, 1, 1, 0.10))

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 12
                                    anchors.rightMargin: 12
                                    spacing: 11

                                    Rectangle {
                                        width: 30
                                        height: 30
                                        radius: 15
                                        color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.16 : 0.24)
                                        AppIcon {
                                            anchors.centerIn: parent
                                            name: modelData.icon
                                            iconSize: 14
                                            iconColor: theme.light ? Qt.darker(theme.accent, 1.30) : theme.accent
                                        }
                                    }

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 2
                                        Label {
                                            text: modelData.title
                                            font.pixelSize: theme.fontSize
                                            font.weight: Font.DemiBold
                                            color: theme.foreground
                                            elide: Text.ElideRight
                                            Layout.fillWidth: true
                                        }
                                        Label {
                                            text: modelData.desc
                                            font.pixelSize: Math.max(10, theme.fontSize - 2)
                                            color: theme.muted
                                            elide: Text.ElideRight
                                            Layout.fillWidth: true
                                        }
                                    }

                                    AppIcon {
                                        name: "chevronRight"
                                        iconSize: 15
                                        iconColor: qMa.containsMouse ? theme.accent : theme.muted
                                    }
                                }

                                MouseArea {
                                    id: qMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        if (modelData.action === "import") root.openImport()
                                        else if (modelData.action === "ops") backend.switchTab("ops")
                                        else root.openSettings()
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // Shelf preview grid
            ColumnLayout {
                Layout.fillWidth: true
                Layout.topMargin: 2
                spacing: 12
                visible: root.recentBooks.length > 0

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 9
                    Label {
                        text: "书架速览"
                        font.pixelSize: theme.fontSize + 4
                        font.weight: Font.Bold
                        color: theme.foreground
                    }
                    GlassChip {
                        text: root.recentBooks.length + " 本"
                        variant: "accent"
                        chipHeight: 22
                    }
                    Item { Layout.fillWidth: true }
                    PillButton {
                        text: "进入完整书架"
                        variant: "ghost"
                        compact: true
                        trailingIcon: "arrowRight"
                        horizontalPadding: 14
                        onClicked: backend.switchTab("reading")
                    }
                }

                GridLayout {
                    Layout.fillWidth: true
                    columns: width < 720 ? 2 : 4
                    columnSpacing: 13
                    rowSpacing: 13

                    Repeater {
                        model: root.recentBooks

                        delegate: GlassCard {
                            required property var modelData
                            Layout.fillWidth: true
                            implicitHeight: bkCol.implicitHeight + 22
                            cardRadius: 16
                            hovered: bMa.containsMouse

                            // Subtle top accent marker bar
                            Rectangle {
                                anchors.top: parent.top
                                anchors.left: parent.left
                                anchors.leftMargin: 16
                                width: bMa.containsMouse ? 56 : 28
                                height: 3
                                radius: 2
                                color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, bMa.containsMouse ? 0.95 : 0.55)
                                Behavior on width { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                            }

                            ColumnLayout {
                                id: bkCol
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.leftMargin: 16
                                anchors.rightMargin: 16
                                spacing: 4

                                Label {
                                    text: modelData.title || modelData.uid
                                    font.pixelSize: theme.fontSize + 1
                                    font.weight: Font.DemiBold
                                    color: theme.foreground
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
                                Label {
                                    text: (modelData.chapters || 0) + " 章 · " + root.formatChars(modelData.chars || 0) + " 字"
                                    font.pixelSize: Math.max(10, theme.fontSize - 2)
                                    color: theme.light ? Qt.darker(theme.accent, 1.15) : theme.accent
                                    Layout.topMargin: 4
                                }
                            }

                            MouseArea {
                                id: bMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: backend.openBookInReader(modelData.uid || "", 0)
                            }
                        }
                    }
                }
            }
        }
    }
}
