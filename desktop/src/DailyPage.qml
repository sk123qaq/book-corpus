import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Item {
    id: root

    readonly property var issue: backend.selectedIssue || ({})
    readonly property string serif: "Noto Serif CJK SC"

    function issueTitle(item) {
        if (!item) return "未命名日课"
        return item.headline || item.title || "未命名日课"
    }

    function bookTitle(item) {
        if (!item) return ""
        if (item.book && typeof item.book === "object") return item.book.title || ""
        return item.book_title || (typeof item.book === "string" ? item.book : "")
    }

    function bookAuthor(item) {
        if (!item) return ""
        if (item.book && typeof item.book === "object") return item.book.author || ""
        return ""
    }

    function bookUid(item) {
        if (!item) return ""
        if (item.book && typeof item.book === "object") return item.book.uid || ""
        return item.book_uid || item.uid || ""
    }

    function chapterText(item) {
        if (!item) return ""
        if (item.chapter && typeof item.chapter === "object") {
            const lbl = item.chapter.label || ""
            const t = item.chapter.title || ""
            if (lbl && t) return lbl + " · " + t
            return lbl || t
        }
        return item.chapter_title || (typeof item.chapter === "string" ? item.chapter : "")
    }

    function quoteText(item) {
        if (!item) return ""
        if (item.quote && typeof item.quote === "object") return item.quote.text || ""
        if (typeof item.quote === "string") return item.quote
        return item.excerpt || ""
    }

    function quoteLine(item) {
        if (!item || !item.quote || typeof item.quote !== "object") return ""
        const ch = chapterText(item)
        const ln = item.quote.line ? ("L" + item.quote.line) : ""
        if (ch && ln) return ch + " · " + ln
        return ch || ln
    }

    function bodyParagraphs(item) {
        if (!item) return []
        if (Array.isArray(item.body)) return item.body
        const raw = String(item.body || item.content || item.summary || "").trim()
        return raw ? raw.split(/\n{2,}/) : []
    }

    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: 24
        anchors.rightMargin: 22
        anchors.topMargin: 16
        anchors.bottomMargin: 16
        spacing: 16

        // Left: Archive list glass panel
        GlassCard {
            Layout.preferredWidth: 278
            Layout.fillHeight: true
            cardRadius: 20

            ColumnLayout {
                anchors.fill: parent
                spacing: 0

                RowLayout {
                    Layout.fillWidth: true
                    Layout.leftMargin: 16
                    Layout.rightMargin: 16
                    Layout.topMargin: 15
                    Layout.bottomMargin: 10
                    Label {
                        text: "往期归档"
                        font.pixelSize: theme.fontSize + 1
                        font.weight: Font.Bold
                        color: theme.foreground
                        Layout.fillWidth: true
                    }
                    Label {
                        text: backend.dailyIssues.length + " 期"
                        font.pixelSize: Math.max(10, theme.fontSize - 2)
                        color: theme.muted
                    }
                }

                ListView {
                    id: archiveList
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.leftMargin: 10
                    Layout.rightMargin: 10
                    Layout.bottomMargin: 12
                    clip: true
                    spacing: 4
                    model: backend.dailyIssues
                    currentIndex: backend.selectedIssueIndex
                    ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                    delegate: Rectangle {
                        required property int index
                        required property var modelData
                        readonly property bool isCurrent: index === backend.selectedIssueIndex
                        readonly property string kl: modelData.kindLabel || ""
                        readonly property bool isFiction: kl.indexOf("小说") >= 0
                        width: ListView.view.width
                        height: itemCol.implicitHeight + 20
                        radius: 13
                        border.width: 1
                        border.color: isCurrent
                                      ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.28)
                                      : (rowMa.containsMouse
                                         ? (theme.light ? Qt.rgba(1, 1, 1, 0.86) : Qt.rgba(1, 1, 1, 0.12))
                                         : "transparent")
                        gradient: isCurrent ? issueActiveGrad : null
                        color: isCurrent ? "transparent"
                                         : (rowMa.containsMouse
                                            ? (theme.light ? Qt.rgba(1, 0.992, 0.980, 0.65) : Qt.rgba(theme.surfaceAlt.r, theme.surfaceAlt.g, theme.surfaceAlt.b, 0.55))
                                            : "transparent")

                        Gradient {
                            id: issueActiveGrad
                            orientation: Gradient.Horizontal
                            GradientStop { position: 0.0; color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.17 : 0.24) }
                            GradientStop { position: 1.0; color: Qt.rgba(theme.surface.r, theme.surface.g, theme.surface.b, theme.light ? 0.78 : 0.55) }
                        }

                        Rectangle {
                            visible: isCurrent
                            anchors.left: parent.left
                            anchors.top: parent.top
                            anchors.bottom: parent.bottom
                            anchors.topMargin: 12
                            anchors.bottomMargin: 12
                            width: 3
                            radius: 2
                            color: theme.accent
                        }

                        ColumnLayout {
                            id: itemCol
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.leftMargin: 14
                            anchors.rightMargin: 12
                            spacing: 4

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 6
                                Label {
                                    text: modelData.date || ""
                                    font.pixelSize: Math.max(10, theme.fontSize - 3)
                                    font.weight: Font.DemiBold
                                    color: isCurrent ? (theme.light ? Qt.darker(theme.accent, 1.3) : theme.accent) : theme.muted
                                }
                                Rectangle {
                                    visible: kl.length > 0
                                    implicitWidth: klLbl.implicitWidth + 12
                                    implicitHeight: 16
                                    radius: 8
                                    color: isFiction
                                           ? Qt.rgba(0.843, 0.510, 0.494, 0.16)
                                           : Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.13)
                                    Label {
                                        id: klLbl
                                        anchors.centerIn: parent
                                        text: kl
                                        font.pixelSize: Math.max(9, theme.fontSize - 4)
                                        color: isFiction
                                               ? (theme.light ? "#a35652" : "#e5a3a0")
                                               : (theme.light ? Qt.darker(theme.accent, 1.3) : theme.accent)
                                    }
                                }
                            }

                            Label {
                                text: root.issueTitle(modelData)
                                font.pixelSize: Math.max(11, theme.fontSize - 1)
                                font.weight: Font.DemiBold
                                color: isCurrent ? (theme.light ? Qt.darker(theme.accent, 1.45) : theme.foreground) : theme.foreground
                                elide: Text.ElideRight
                                Layout.fillWidth: true
                            }

                            Label {
                                readonly property string bt: root.bookTitle(modelData)
                                text: bt ? ("《" + bt + "》") : ""
                                visible: bt.length > 0
                                font.pixelSize: Math.max(10, theme.fontSize - 2)
                                color: theme.muted
                                elide: Text.ElideRight
                                Layout.fillWidth: true
                            }
                        }

                        MouseArea {
                            id: rowMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: backend.selectedIssueIndex = index
                        }
                    }
                }
            }

            Label {
                anchors.centerIn: parent
                visible: backend.dailyIssues.length === 0
                text: "暂无日课记录"
                color: theme.muted
            }
        }

        // Right: Daily reader glass surface
        GlassCard {
            Layout.fillWidth: true
            Layout.fillHeight: true
            cardRadius: 20

            // Subtle corner glows
            SoftGlow {
                anchors.fill: parent
                glowColor: theme.accent
                glowAlpha: theme.light ? 0.14 : 0.16
                centerX: 0.90
                centerY: -0.05
                radiusPx: 260
            }
            SoftGlow {
                anchors.fill: parent
                glowColor: theme.colors.cyan || "#d7827e"
                glowAlpha: theme.light ? 0.10 : 0.12
                centerX: 0.08
                centerY: 1.05
                radiusPx: 220
            }

            // Editorial seal stamp
            Rectangle {
                visible: backend.dailyIssues.length > 0
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.rightMargin: 34
                anchors.topMargin: 74
                width: 34
                height: 34
                radius: 6
                rotation: -4
                color: "transparent"
                border.width: 1.5
                border.color: Qt.rgba(theme.danger.r, theme.danger.g, theme.danger.b, 0.36)
                Label {
                    anchors.centerIn: parent
                    text: "课"
                    font.family: root.serif
                    font.pixelSize: 16
                    font.weight: Font.DemiBold
                    color: Qt.rgba(theme.danger.r, theme.danger.g, theme.danger.b, 0.56)
                }
            }

            Flickable {
                anchors.fill: parent
                visible: backend.dailyIssues.length > 0
                contentWidth: width
                contentHeight: articleCol.implicitHeight + 60
                clip: true
                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                ColumnLayout {
                    id: articleCol
                    width: Math.min(parent.width - 68, 720)
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.top: parent.top
                    anchors.topMargin: 28
                    spacing: 14

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Label {
                            text: "每日一章 · " + (root.issue.date || "")
                            font.pixelSize: Math.max(11, theme.fontSize - 2)
                            font.weight: Font.DemiBold
                            color: theme.light ? Qt.darker(theme.accent, 1.30) : theme.accent
                        }
                        GlassChip {
                            visible: (root.issue.subject || "").length > 0
                            text: root.issue.subject || ""
                            variant: "accent"
                            chipHeight: 22
                        }
                        GlassChip {
                            visible: (root.issue.kindLabel || "").length > 0
                            text: root.issue.kindLabel || ""
                            variant: "neutral"
                            chipHeight: 22
                        }
                        Item { Layout.fillWidth: true }
                        PillButton {
                            visible: root.bookUid(root.issue).length > 0
                            text: "在伴读中打开"
                            variant: "ghost"
                            compact: true
                            trailingIcon: "arrowRight"
                            onClicked: {
                                const uid = root.bookUid(root.issue)
                                const ch = (root.issue.chapter && typeof root.issue.chapter === "object")
                                           ? Number(root.issue.chapter.index || 0) : 0
                                backend.openBookInReader(uid, ch, { from: "daily", query: root.issueTitle(root.issue) })
                            }
                        }
                    }

                    Label {
                        text: root.issueTitle(root.issue)
                        font.family: root.serif
                        font.pixelSize: theme.fontSize + 15
                        font.weight: Font.Bold
                        lineHeight: 1.32
                        color: theme.foreground
                        wrapMode: Text.Wrap
                        Layout.fillWidth: true
                        Layout.rightMargin: 44
                    }

                    Label {
                        readonly property string bt: root.bookTitle(root.issue)
                        readonly property string au: root.bookAuthor(root.issue)
                        readonly property string ch: root.chapterText(root.issue)
                        visible: bt.length > 0
                        text: "出自《" + bt + "》"
                              + (au ? (" · " + au) : "")
                              + (ch ? (" · " + ch) : "")
                        font.pixelSize: Math.max(11, theme.fontSize - 1)
                        color: theme.muted
                        wrapMode: Text.Wrap
                        Layout.fillWidth: true
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 1
                        Layout.topMargin: 2
                        Layout.bottomMargin: 2
                        color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.08 : 0.14)
                    }

                    // Body paragraphs
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 13
                        Repeater {
                            model: root.bodyParagraphs(root.issue)
                            delegate: Label {
                                required property string modelData
                                text: modelData
                                font.family: root.serif
                                font.pixelSize: theme.fontSize + 1
                                lineHeight: 1.95
                                color: theme.foreground
                                wrapMode: Text.Wrap
                                Layout.fillWidth: true
                            }
                        }
                    }

                    // Decorated verbatim quote block
                    Rectangle {
                        readonly property string qt: root.quoteText(root.issue)
                        readonly property string ql: root.quoteLine(root.issue)
                        visible: qt.length > 0
                        Layout.fillWidth: true
                        Layout.topMargin: 4
                        implicitHeight: qInner.implicitHeight + 30
                        radius: 14
                        clip: true
                        color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.09 : 0.16)
                        border.width: 1
                        border.color: theme.light ? Qt.rgba(1, 1, 1, 0.90) : Qt.rgba(1, 1, 1, 0.12)

                        Rectangle {
                            anchors.left: parent.left
                            anchors.top: parent.top
                            anchors.bottom: parent.bottom
                            anchors.topMargin: 12
                            anchors.bottomMargin: 12
                            width: 3
                            radius: 2
                            color: theme.accent
                        }

                        Label {
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.rightMargin: 12
                            anchors.topMargin: -12
                            text: "”"
                            font.family: root.serif
                            font.pixelSize: 82
                            color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.13)
                        }

                        ColumnLayout {
                            id: qInner
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.leftMargin: 22
                            anchors.rightMargin: 20
                            spacing: 6

                            Label {
                                text: "「" + parent.parent.qt + "」"
                                font.family: root.serif
                                font.pixelSize: theme.fontSize + 1
                                font.weight: Font.DemiBold
                                lineHeight: 1.85
                                color: theme.light ? Qt.darker(theme.accent, 1.48) : theme.foreground
                                wrapMode: Text.Wrap
                                Layout.fillWidth: true
                            }
                            Label {
                                visible: parent.parent.ql.length > 0
                                text: parent.parent.ql
                                font.pixelSize: Math.max(10, theme.fontSize - 3)
                                color: theme.muted
                            }
                        }
                    }

                    // Editorial note ("why")
                    ColumnLayout {
                        visible: (root.issue.why || "").length > 0
                        Layout.fillWidth: true
                        Layout.topMargin: 8
                        spacing: 6

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 1
                            Layout.bottomMargin: 6
                            color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.10 : 0.16)
                        }
                        Label {
                            text: "为什么读这一章"
                            font.pixelSize: Math.max(11, theme.fontSize - 2)
                            font.weight: Font.Bold
                            color: theme.light ? Qt.darker(theme.accent, 1.30) : theme.accent
                        }
                        Label {
                            text: root.issue.why || ""
                            font.pixelSize: Math.max(11, theme.fontSize - 1)
                            lineHeight: 1.8
                            color: theme.muted
                            wrapMode: Text.Wrap
                            Layout.fillWidth: true
                        }
                    }
                }
            }

            ColumnLayout {
                anchors.centerIn: parent
                visible: backend.dailyIssues.length === 0
                spacing: 8
                Label {
                    text: "还没有日课"
                    font.family: root.serif
                    font.pixelSize: theme.fontSize + 6
                    font.weight: Font.Bold
                    color: theme.foreground
                    Layout.alignment: Qt.AlignHCenter
                }
                Label {
                    text: "生成日课后刷新即可在此阅读。"
                    color: theme.muted
                    Layout.alignment: Qt.AlignHCenter
                }
            }
        }
    }
}
