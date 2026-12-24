import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

Item {
    id: root
    signal openImport()
    signal openSettings()

    readonly property var ov: backend.overview
    readonly property var latest: ov.latest_issue || null
    readonly property var recentBooks: ov.recent_books || []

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
        if (!item) return "运行 book-corpus daily 后，每天会从书库挑出一章做成一页夹页。"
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

    Flickable {
        anchors.fill: parent
        contentWidth: width
        contentHeight: mainCol.implicitHeight + 64
        clip: true
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        ColumnLayout {
            id: mainCol
            width: Math.min(parent.width - 64, 1080)
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: parent.top
            anchors.topMargin: 32
            spacing: 24

            // Hero greeting row
            RowLayout {
                Layout.fillWidth: true
                spacing: 16

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 4

                    Label {
                        text: (ov.today ? (ov.today + " · " + (ov.weekday || "")) : "个人书库工作台")
                        font.pixelSize: Math.max(11, theme.fontSize - 2)
                        color: theme.accent
                        font.weight: Font.DemiBold
                    }
                    Label {
                        text: ov.workspace_name ? ("今天读哪一页，" + ov.workspace_name) : "欢迎使用书库"
                        font.pixelSize: theme.fontSize + 15
                        font.bold: true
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
                    spacing: 8
                    Button {
                        id: searchCta
                        text: "找一段"
                        implicitHeight: 36
                        leftPadding: 18
                        rightPadding: 18
                        background: Rectangle {
                            radius: Math.min(8, Math.max(theme.radius, 4))
                            color: searchCta.pressed ? Qt.darker(theme.accent, 1.15)
                                 : (searchCta.hovered ? Qt.lighter(theme.accent, 1.08) : theme.accent)
                        }
                        contentItem: Label {
                            text: searchCta.text
                            color: theme.accentForeground
                            font.pixelSize: theme.fontSize
                            font.weight: Font.DemiBold
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                        }
                        onClicked: backend.switchTab("search")
                    }
                    Button {
                        id: readCta
                        text: "翻开书"
                        implicitHeight: 36
                        leftPadding: 18
                        rightPadding: 18
                        background: Rectangle {
                            radius: Math.min(8, Math.max(theme.radius, 4))
                            color: readCta.hovered ? theme.surfaceAlt : theme.surface
                            border.color: theme.border
                            border.width: 1
                        }
                        contentItem: Label {
                            text: readCta.text
                            color: theme.foreground
                            font.pixelSize: theme.fontSize
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                        }
                        onClicked: backend.switchTab("reading")
                    }
                }
            }

            // Key stat tiles
            GridLayout {
                Layout.fillWidth: true
                columns: width < 680 ? 2 : 4
                columnSpacing: 14
                rowSpacing: 14

                Repeater {
                    model: [
                        { label: "可读藏书", value: root.formatNumber(ov.readable), unit: "本", hint: "已拆章可检索正文" },
                        { label: "累计章节", value: root.formatNumber(ov.chapters), unit: "章", hint: "Markdown 结构化章" },
                        { label: "正文体量", value: root.formatChars(ov.chars), unit: "字", hint: "全库可引证文本" },
                        { label: "往期日课", value: root.formatNumber(ov.issue_count), unit: "期", hint: ov.daily_is_today ? "今日已更新" : "点击浏览归档" }
                    ]

                    delegate: Rectangle {
                        required property var modelData
                        Layout.fillWidth: true
                        implicitHeight: statInner.implicitHeight + 32
                        radius: Math.min(10, Math.max(theme.radius, 6))
                        color: theme.surface
                        border.color: theme.border
                        border.width: 1

                        ColumnLayout {
                            id: statInner
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.margins: 18
                            spacing: 6

                            Label {
                                text: modelData.label
                                font.pixelSize: Math.max(11, theme.fontSize - 2)
                                color: theme.muted
                            }
                            RowLayout {
                                spacing: 4
                                Label {
                                    text: modelData.value
                                    font.pixelSize: theme.fontSize + 13
                                    font.bold: true
                                    color: theme.foreground
                                }
                                Label {
                                    text: modelData.unit
                                    font.pixelSize: theme.fontSize - 1
                                    color: theme.muted
                                    Layout.alignment: Qt.AlignBottom
                                    Layout.bottomMargin: 3
                                }
                            }
                            Label {
                                text: modelData.hint
                                font.pixelSize: Math.max(10, theme.fontSize - 3)
                                color: theme.muted
                                elide: Text.ElideRight
                                Layout.fillWidth: true
                            }
                        }
                    }
                }
            }

            // Today's daily card + Quick actions
            GridLayout {
                Layout.fillWidth: true
                columns: width < 780 ? 1 : 3
                columnSpacing: 16
                rowSpacing: 16

                Rectangle {
                    Layout.columnSpan: width < 780 ? 1 : 2
                    Layout.fillWidth: true
                    implicitHeight: dailyCol.implicitHeight + 44
                    radius: Math.min(12, Math.max(theme.radius, 6))
                    color: theme.surface
                    border.color: theme.border
                    border.width: 1

                    ColumnLayout {
                        id: dailyCol
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: 22
                        spacing: 10

                        RowLayout {
                            Layout.fillWidth: true
                            Label {
                                text: ov.daily_is_today ? "今日夹页 · 日课" : "最近一期 · 日课"
                                font.pixelSize: Math.max(11, theme.fontSize - 2)
                                font.weight: Font.DemiBold
                                color: theme.accent
                            }
                            Item { Layout.fillWidth: true }
                            Label {
                                visible: root.latest !== null
                                text: root.latest ? (root.latest.date || "") : ""
                                font.pixelSize: Math.max(11, theme.fontSize - 2)
                                color: theme.muted
                            }
                        }

                        Label {
                            text: root.issueTitle(root.latest)
                            font.pixelSize: theme.fontSize + 7
                            font.bold: true
                            color: theme.foreground
                            wrapMode: Text.Wrap
                            Layout.fillWidth: true
                        }

                        Label {
                            text: root.issueSummary(root.latest)
                            font.pixelSize: theme.fontSize
                            color: theme.muted
                            wrapMode: Text.Wrap
                            maximumLineCount: 3
                            elide: Text.ElideRight
                            Layout.fillWidth: true
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            Layout.topMargin: 6
                            spacing: 10

                            Label {
                                readonly property string bt: root.issueBookTitle(root.latest)
                                visible: bt.length > 0
                                text: "《" + bt + "》"
                                font.pixelSize: theme.fontSize - 1
                                color: theme.foreground
                                elide: Text.ElideRight
                                Layout.fillWidth: true
                            }
                            Item { visible: root.issueBookTitle(root.latest).length === 0; Layout.fillWidth: true }

                            Button {
                                text: "读这一期 →"
                                flat: true
                                enabled: root.latest !== null
                                Material.roundedScale: theme.radius
                                onClicked: backend.switchTab("daily")
                            }
                        }
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    implicitHeight: actCol.implicitHeight + 40
                    radius: Math.min(12, Math.max(theme.radius, 6))
                    color: theme.surface
                    border.color: theme.border
                    border.width: 1

                    ColumnLayout {
                        id: actCol
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: 20
                        spacing: 10

                        Label {
                            text: "快捷操作"
                            font.pixelSize: Math.max(11, theme.fontSize - 2)
                            font.weight: Font.DemiBold
                            color: theme.muted
                        }

                        Repeater {
                            model: [
                                { title: "导入电子书到收件箱", desc: "EPUB · PDF · MOBI · DOCX", action: "import" },
                                { title: "打开统一操作台", desc: "入库拆章、人账与移动同步", action: "ops" },
                                { title: "AI 端点与系统体检", desc: "OpenAI / Anthropic · libsecret", action: "settings" }
                            ]

                            delegate: Rectangle {
                                required property var modelData
                                Layout.fillWidth: true
                                implicitHeight: rowC.implicitHeight + 18
                                radius: Math.min(8, Math.max(theme.radius, 4))
                                color: qMa.containsMouse ? theme.surfaceAlt : "transparent"
                                border.color: theme.border
                                border.width: 1

                                ColumnLayout {
                                    id: rowC
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.margins: 10
                                    spacing: 1
                                    Label {
                                        text: modelData.title
                                        font.pixelSize: theme.fontSize - 1
                                        font.weight: Font.DemiBold
                                        color: theme.foreground
                                    }
                                    Label {
                                        text: modelData.desc
                                        font.pixelSize: Math.max(10, theme.fontSize - 3)
                                        color: theme.muted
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

            // Recent / sample readable books grid
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 12
                visible: root.recentBooks.length > 0

                RowLayout {
                    Layout.fillWidth: true
                    Label {
                        text: "书架速览"
                        font.pixelSize: theme.fontSize + 2
                        font.bold: true
                        color: theme.foreground
                    }
                    Item { Layout.fillWidth: true }
                    Button {
                        text: "进入完整书架 →"
                        flat: true
                        Material.roundedScale: theme.radius
                        onClicked: backend.switchTab("reading")
                    }
                }

                GridLayout {
                    Layout.fillWidth: true
                    columns: width < 680 ? 2 : 4
                    columnSpacing: 14
                    rowSpacing: 14

                    Repeater {
                        model: root.recentBooks

                        delegate: Rectangle {
                            required property var modelData
                            Layout.fillWidth: true
                            implicitHeight: bkCol.implicitHeight + 28
                            radius: Math.min(10, Math.max(theme.radius, 5))
                            color: bMa.containsMouse ? theme.surfaceAlt : theme.surface
                            border.color: theme.border
                            border.width: 1

                            ColumnLayout {
                                id: bkCol
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.margins: 14
                                spacing: 5

                                Label {
                                    text: modelData.title || modelData.uid
                                    font.pixelSize: theme.fontSize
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
                                    font.pixelSize: Math.max(10, theme.fontSize - 3)
                                    color: theme.accent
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
