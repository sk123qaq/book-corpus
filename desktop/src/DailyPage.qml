import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

Item {
    id: root

    readonly property var issue: backend.selectedIssue || ({})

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

    function bodyParagraphs(item) {
        if (!item) return []
        if (Array.isArray(item.body)) return item.body
        const raw = String(item.body || item.content || item.summary || "").trim()
        return raw ? raw.split(/\n{2,}/) : []
    }

    RowLayout {
        anchors.fill: parent
        spacing: 0

        // Archive list pane
        Rectangle {
            Layout.preferredWidth: 300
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
                    Layout.margins: 14
                    Label {
                        text: "往期归档"
                        font.pixelSize: theme.fontSize + 1
                        font.bold: true
                        color: theme.foreground
                        Layout.fillWidth: true
                    }
                    Label {
                        text: backend.dailyIssues.length + " 期"
                        font.pixelSize: Math.max(10, theme.fontSize - 2)
                        color: theme.muted
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 1
                    color: theme.border
                }

                ListView {
                    id: archiveList
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true
                    model: backend.dailyIssues
                    currentIndex: backend.selectedIssueIndex
                    ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                    delegate: Rectangle {
                        required property int index
                        required property var modelData
                        readonly property bool isCurrent: index === backend.selectedIssueIndex
                        width: ListView.view.width
                        height: itemCol.implicitHeight + 22
                        color: isCurrent ? theme.colors.selection
                                         : (rowMa.containsMouse ? theme.surfaceAlt : "transparent")

                        Rectangle {
                            visible: isCurrent
                            anchors.left: parent.left
                            anchors.top: parent.top
                            anchors.bottom: parent.bottom
                            width: 3
                            color: theme.accent
                        }

                        ColumnLayout {
                            id: itemCol
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.leftMargin: 16
                            anchors.rightMargin: 14
                            spacing: 3

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 6
                                Label {
                                    text: modelData.date || ""
                                    font.pixelSize: Math.max(10, theme.fontSize - 3)
                                    color: isCurrent ? theme.accent : theme.muted
                                }
                                Label {
                                    visible: (modelData.kindLabel || "").length > 0
                                    text: modelData.kindLabel || ""
                                    font.pixelSize: Math.max(9, theme.fontSize - 4)
                                    color: theme.muted
                                }
                            }
                            Label {
                                text: root.issueTitle(modelData)
                                font.pixelSize: theme.fontSize
                                font.weight: isCurrent ? Font.DemiBold : Font.Normal
                                color: theme.foreground
                                elide: Text.ElideRight
                                Layout.fillWidth: true
                            }
                            Label {
                                readonly property string bt: root.bookTitle(modelData)
                                text: bt
                                visible: bt.length > 0
                                font.pixelSize: Math.max(10, theme.fontSize - 2)
                                color: theme.muted
                                elide: Text.ElideRight
                                Layout.fillWidth: true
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

        // Reading card pane
        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true

            Flickable {
                anchors.fill: parent
                visible: backend.dailyIssues.length > 0
                contentWidth: width
                contentHeight: card.implicitHeight + 64
                clip: true
                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                Rectangle {
                    id: card
                    width: Math.min(parent.width - 64, 760)
                    implicitHeight: cardCol.implicitHeight + 72
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.top: parent.top
                    anchors.topMargin: 32
                    radius: Math.min(12, Math.max(theme.radius, 6))
                    color: theme.surface
                    border.color: theme.border
                    border.width: 1

                    ColumnLayout {
                        id: cardCol
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: 36
                        spacing: 18

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8
                            Label {
                                text: "每日一章 · " + (root.issue.date || "")
                                font.pixelSize: Math.max(11, theme.fontSize - 2)
                                font.weight: Font.DemiBold
                                color: theme.accent
                            }
                            Rectangle {
                                visible: (root.issue.subject || root.issue.kindLabel || "").length > 0
                                implicitWidth: tagLbl.implicitWidth + 14
                                implicitHeight: 22
                                radius: 11
                                color: theme.surfaceAlt
                                border.color: theme.border
                                border.width: 1
                                Label {
                                    id: tagLbl
                                    anchors.centerIn: parent
                                    text: root.issue.subject || root.issue.kindLabel || ""
                                    font.pixelSize: Math.max(10, theme.fontSize - 3)
                                    color: theme.muted
                                }
                            }
                            Item { Layout.fillWidth: true }
                            Button {
                                text: "在伴读中打开 →"
                                flat: true
                                visible: root.bookUid(root.issue).length > 0
                                onClicked: {
                                    const uid = root.bookUid(root.issue)
                                    const ch = (root.issue.chapter && typeof root.issue.chapter === "object")
                                               ? Number(root.issue.chapter.index || 0) : 0
                                    backend.openBookInReader(uid, ch)
                                }
                            }
                        }

                        Label {
                            text: root.issueTitle(root.issue)
                            font.pixelSize: theme.fontSize + 13
                            font.bold: true
                            color: theme.foreground
                            wrapMode: Text.Wrap
                            Layout.fillWidth: true
                        }

                        Label {
                            readonly property string bt: root.bookTitle(root.issue)
                            readonly property string au: root.bookAuthor(root.issue)
                            readonly property string ch: root.chapterText(root.issue)
                            visible: bt.length > 0
                            text: "出自《" + bt + "》"
                                  + (au ? (" · " + au) : "")
                                  + (ch ? (" · " + ch) : "")
                            font.pixelSize: theme.fontSize
                            color: theme.muted
                            wrapMode: Text.Wrap
                            Layout.fillWidth: true
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 1
                            color: theme.border
                        }

                        // Body paragraphs
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 14
                            Repeater {
                                model: root.bodyParagraphs(root.issue)
                                delegate: Label {
                                    required property string modelData
                                    text: modelData
                                    font.pixelSize: theme.fontSize + 1
                                    lineHeight: 1.85
                                    color: theme.foreground
                                    wrapMode: Text.Wrap
                                    Layout.fillWidth: true
                                }
                            }
                        }

                        // Verbatim quote block
                        Rectangle {
                            readonly property string qt: root.quoteText(root.issue)
                            visible: qt.length > 0
                            Layout.fillWidth: true
                            implicitHeight: exLbl.implicitHeight + 28
                            radius: Math.min(8, Math.max(theme.radius, 4))
                            color: theme.surfaceAlt

                            Rectangle {
                                anchors.left: parent.left
                                anchors.top: parent.top
                                anchors.bottom: parent.bottom
                                width: 3
                                color: theme.accent
                            }

                            Label {
                                id: exLbl
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.leftMargin: 18
                                anchors.rightMargin: 16
                                text: "「" + parent.qt + "」"
                                font.pixelSize: theme.fontSize + 1
                                lineHeight: 1.75
                                color: theme.foreground
                                wrapMode: Text.Wrap
                            }
                        }

                        // Editorial note ("why")
                        ColumnLayout {
                            visible: (root.issue.why || "").length > 0
                            Layout.fillWidth: true
                            spacing: 4
                            Label {
                                text: "为什么读这一章"
                                font.pixelSize: Math.max(11, theme.fontSize - 2)
                                font.weight: Font.DemiBold
                                color: theme.accent
                            }
                            Label {
                                text: root.issue.why || ""
                                font.pixelSize: theme.fontSize
                                lineHeight: 1.7
                                color: theme.muted
                                wrapMode: Text.Wrap
                                Layout.fillWidth: true
                            }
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
                    font.pixelSize: theme.fontSize + 4
                    font.bold: true
                    color: theme.foreground
                    Layout.alignment: Qt.AlignHCenter
                }
                Label {
                    text: "在终端运行 book-corpus daily 后刷新即可在此阅读。"
                    color: theme.muted
                    Layout.alignment: Qt.AlignHCenter
                }
            }
        }
    }
}
