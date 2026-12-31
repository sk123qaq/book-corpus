import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Item {
    id: root
    implicitWidth: triggerBtn.implicitWidth
    implicitHeight: triggerBtn.implicitHeight

    Rectangle {
        id: triggerBtn
        implicitWidth: triggerLbl.implicitWidth + 24
        implicitHeight: 30
        radius: 15
        color: pop.opened
               ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.16 : 0.24)
               : (trMa.containsMouse
                  ? (theme.light ? "#fffdfa" : theme.surfaceAlt)
                  : (theme.light ? Qt.rgba(1, 0.992, 0.980, 0.78) : Qt.rgba(theme.surface.r, theme.surface.g, theme.surface.b, 0.72)))
        border.width: 1
        border.color: pop.opened
                      ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.48)
                      : Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.10 : 0.18)

        Label {
            id: triggerLbl
            anchors.centerIn: parent
            text: "Aa"
            font.family: backend.readerFontFamily
            font.pixelSize: Math.max(12, theme.fontSize)
            font.weight: Font.Bold
            color: pop.opened
                   ? (theme.light ? Qt.darker(theme.accent, 1.32) : theme.accent)
                   : theme.foreground
        }

        ToolTip.visible: trMa.containsMouse && !pop.opened
        ToolTip.text: "排版设置（字体 · 字号 · 行距）"

        MouseArea {
            id: trMa
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                if (pop.opened) pop.close()
                else pop.open()
            }
        }
    }

    Popup {
        id: pop
        x: Math.round(root.width - width)
        y: root.height + 8
        width: 300
        padding: 16
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutsideParent

        background: Rectangle {
            radius: 18
            color: theme.light ? Qt.rgba(1, 0.994, 0.985, 0.96) : Qt.rgba(theme.surface.r, theme.surface.g, theme.surface.b, 0.97)
            border.width: 1
            border.color: theme.light ? Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.12)
                                      : Qt.rgba(1, 1, 1, 0.16)

            Rectangle {
                anchors.fill: parent
                anchors.margins: 1
                radius: 17
                color: "transparent"
                border.width: 1
                border.color: theme.light ? Qt.rgba(1, 1, 1, 0.90) : Qt.rgba(1, 1, 1, 0.06)
            }
        }

        contentItem: ColumnLayout {
            spacing: 13

            // Row 1: 字体
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 7

                RowLayout {
                    Layout.fillWidth: true
                    Label {
                        text: "字体"
                        font.pixelSize: Math.max(11, theme.fontSize - 1)
                        font.weight: Font.DemiBold
                        color: theme.foreground
                    }
                    Item { Layout.fillWidth: true }
                    PillButton {
                        text: "重置"
                        compact: true
                        variant: "ghost"
                        implicitHeight: 24
                        horizontalPadding: 9
                        onClicked: backend.resetReaderPrefs()
                    }
                }

                Flow {
                    Layout.fillWidth: true
                    spacing: 7
                    Repeater {
                        model: backend.readerFontOptions
                        delegate: PillButton {
                            required property var modelData
                            readonly property string fam: String(modelData.family || "")
                            readonly property bool active: backend.readerFontFamily.toLowerCase() === fam.toLowerCase()
                            text: String(modelData.label || "默认")
                            compact: true
                            implicitHeight: 30
                            horizontalPadding: 13
                            variant: active ? "primary" : "soft"
                            onClicked: backend.readerFontFamily = fam
                        }
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 1
                color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.08 : 0.14)
            }

            // Row 2: 字号
            RowLayout {
                Layout.fillWidth: true
                spacing: 10

                Label {
                    text: "字号"
                    font.pixelSize: Math.max(11, theme.fontSize - 1)
                    font.weight: Font.DemiBold
                    color: theme.foreground
                }
                Item { Layout.fillWidth: true }

                PillButton {
                    text: "A-"
                    compact: true
                    implicitWidth: 44
                    implicitHeight: 30
                    horizontalPadding: 8
                    variant: "soft"
                    enabled: backend.readerFontSize > 13
                    onClicked: backend.stepReaderFontSize(-1)
                }

                Label {
                    Layout.preferredWidth: 48
                    horizontalAlignment: Text.AlignHCenter
                    text: backend.readerFontSize + " px"
                    font.pixelSize: Math.max(12, theme.fontSize - 1)
                    font.weight: Font.DemiBold
                    color: theme.foreground
                }

                PillButton {
                    text: "A+"
                    compact: true
                    implicitWidth: 44
                    implicitHeight: 30
                    horizontalPadding: 8
                    variant: "soft"
                    enabled: backend.readerFontSize < 24
                    onClicked: backend.stepReaderFontSize(1)
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 1
                color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.08 : 0.14)
            }

            // Row 3: 行距
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 7

                Label {
                    text: "行距"
                    font.pixelSize: Math.max(11, theme.fontSize - 1)
                    font.weight: Font.DemiBold
                    color: theme.foreground
                }

                SegmentedBar {
                    Layout.fillWidth: true
                    stretch: true
                    itemHeight: 30
                    currentKey: backend.readerLineHeightMode
                    items: [
                        { key: "compact", label: "紧凑" },
                        { key: "normal", label: "适中" },
                        { key: "relaxed", label: "宽松" }
                    ]
                    onSelected: function(key) { backend.readerLineHeightMode = key }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 1
                color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.08 : 0.14)
            }

            // Row 4: 阅读版宽
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 7

                Label {
                    text: "阅读版宽"
                    font.pixelSize: Math.max(11, theme.fontSize - 1)
                    font.weight: Font.DemiBold
                    color: theme.foreground
                }

                SegmentedBar {
                    Layout.fillWidth: true
                    stretch: true
                    itemHeight: 30
                    currentKey: String(backend.readerMeasure)
                    items: [
                        { key: "600", label: "窄" },
                        { key: "680", label: "适中" },
                        { key: "780", label: "宽" }
                    ]
                    onSelected: function(key) { backend.readerMeasure = Number(key) }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 1
                color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.08 : 0.14)
            }

            PillButton {
                Layout.fillWidth: true
                compact: true
                implicitHeight: 32
                variant: readingModel.focusMode ? "teal" : "soft"
                text: readingModel.focusMode ? "退出专注模式" : "专注阅读（隐藏左右栏）"
                onClicked: {
                    readingModel.toggleFocusMode()
                    pop.close()
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 1
                color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.08 : 0.14)
            }

            // Row 5: 简体转换（手动兜底）
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 7

                Label {
                    text: "简体转换"
                    font.pixelSize: Math.max(11, theme.fontSize - 1)
                    font.weight: Font.DemiBold
                    color: theme.foreground
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    PillButton {
                        Layout.fillWidth: true
                        compact: true
                        implicitHeight: 30
                        variant: "soft"
                        text: "繁转简"
                        enabled: readingModel.selectedUid.length > 0 && readingModel.selectedChapterNum > 0
                        onClicked: {
                            pop.close()
                            readingModel.convertChapterZhHans("opencc", true)
                        }
                    }

                    PillButton {
                        Layout.fillWidth: true
                        compact: true
                        implicitHeight: 30
                        variant: "soft"
                        text: "AI 译本章"
                        enabled: readingModel.selectedUid.length > 0 && readingModel.selectedChapterNum > 0
                        onClicked: {
                            pop.close()
                            readingModel.convertChapterZhHans("llm", true)
                        }
                    }
                }
            }
        }
    }
}
