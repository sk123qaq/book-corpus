import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Item {
    id: root

    function stateColor(st) {
        if (st === "ok" || st === "succeeded") return theme.light ? "#3aa388" : theme.success
        if (st === "miss" || st === "failed" || st === "orphaned") return theme.danger
        if (st === "warn" || st === "running" || st === "queued" || st === "awaiting_review") return theme.warning
        return theme.muted
    }

    function openAlertTarget(a) {
        const href = String((a && a.href) || "")
        if (href.indexOf("pdf") >= 0) opsModel.openSection("split", "pdf")
        else if (href.indexOf("docs") >= 0) opsModel.openSection("split", "docs")
        else if (href.indexOf("manual") >= 0) opsModel.openSection("split", "manual")
        else if (href.indexOf("split") >= 0) opsModel.openSection("split", "split")
        else if (href.indexOf("import") >= 0) opsModel.openSection("import")
        else if (href.indexOf("cold") >= 0) opsModel.openSection("ledger", "cold")
        else if (href.indexOf("retire") >= 0) opsModel.openSection("ledger", "retire")
        else if (href.indexOf("ledger") >= 0) opsModel.openSection("ledger", "ledger")
        else if (href.indexOf("mobile") >= 0) opsModel.openSection("mobile")
        else if (href.indexOf("log") >= 0) opsModel.openSection("logs")
        else opsModel.openSection("maintain")
    }

    Flickable {
        anchors.fill: parent
        contentWidth: width
        contentHeight: ovCol.implicitHeight + 32
        clip: true
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        ColumnLayout {
            id: ovCol
            width: Math.min(parent.width, 1140)
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: parent.top
            spacing: 16

            // Hero readability meter
            GlassCard {
                Layout.fillWidth: true
                implicitHeight: meterCol.implicitHeight + 34
                cardRadius: 20

                SoftGlow {
                    anchors.fill: parent
                    glowColor: theme.accent
                    glowAlpha: theme.light ? 0.15 : 0.18
                    centerX: 0.92
                    centerY: -0.10
                    radiusPx: 260
                }

                ColumnLayout {
                    id: meterCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.leftMargin: 22
                    anchors.rightMargin: 22
                    spacing: 12

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 18

                        ColumnLayout {
                            spacing: 4
                            Label {
                                text: "正文可读率"
                                font.pixelSize: Math.max(10, theme.fontSize - 2)
                                font.weight: Font.DemiBold
                                color: theme.light ? Qt.darker(theme.accent, 1.30) : theme.accent
                            }
                            RowLayout {
                                spacing: 5
                                Label {
                                    text: (opsModel.statusLoading && !opsModel.summaryMetrics.libKnown) ? "…"
                                          : (opsModel.summaryMetrics.libKnown
                                             ? Number(opsModel.summaryMetrics.readyPct || 0).toFixed(1)
                                             : "—")
                                    font.pixelSize: theme.fontSize + 21
                                    font.weight: Font.Bold
                                    color: theme.light ? Qt.darker(theme.accent, 1.35) : theme.foreground
                                }
                                Label {
                                    visible: Boolean(opsModel.summaryMetrics.libKnown)
                                    text: "%"
                                    font.pixelSize: Math.max(11, theme.fontSize - 1)
                                    color: theme.muted
                                    Layout.alignment: Qt.AlignBottom
                                    Layout.bottomMargin: 4
                                }
                            }
                        }

                        Item { Layout.fillWidth: true }

                        RowLayout {
                            visible: Boolean(opsModel.summaryMetrics.libKnown)
                            Layout.alignment: Qt.AlignBottom
                            Layout.bottomMargin: 3
                            spacing: 10

                            Label {
                                text: "共 <b style='color:" + theme.foreground + "'>" + (opsModel.summaryMetrics.books || 0) + "</b> 本"
                                textFormat: Text.RichText
                                font.pixelSize: Math.max(10, theme.fontSize - 2)
                                color: theme.muted
                            }
                            Label {
                                text: "已可读 <b style='color:" + theme.foreground + "'>" + (opsModel.summaryMetrics.readable || 0) + "</b>"
                                textFormat: Text.RichText
                                font.pixelSize: Math.max(10, theme.fontSize - 2)
                                color: theme.muted
                            }
                            PillButton {
                                compact: true
                                implicitHeight: 24
                                horizontalPadding: 10
                                fontSize: 10
                                variant: "soft"
                                text: "待转 " + (opsModel.summaryMetrics.toConvert || 0)
                                onClicked: opsModel.openSection("split", "pdf")
                            }
                            PillButton {
                                compact: true
                                implicitHeight: 24
                                horizontalPadding: 10
                                fontSize: 10
                                variant: "soft"
                                text: "PDF 存档 " + (opsModel.summaryMetrics.archiveBooks || 0)
                                onClicked: {
                                    opsModel.pdfFilterTag = "gallery"
                                    opsModel.openSection("split", "pdf")
                                }
                            }
                            PillButton {
                                visible: Number(opsModel.summaryMetrics.coldCount || 0) > 0
                                compact: true
                                implicitHeight: 24
                                horizontalPadding: 10
                                fontSize: 10
                                variant: "soft"
                                text: "已移出 " + (opsModel.summaryMetrics.coldCount || 0)
                                onClicked: opsModel.openSection("ledger", "cold")
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 9
                        radius: 5
                        color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.09)
                        Rectangle {
                            anchors.left: parent.left
                            anchors.top: parent.top
                            anchors.bottom: parent.bottom
                            width: parent.width * Math.min(1, Math.max(0, (opsModel.summaryMetrics.readyPct || 0) / 100.0))
                            radius: 5
                            gradient: Gradient {
                                orientation: Gradient.Horizontal
                                GradientStop { position: 0.0; color: "#8ecabf" }
                                GradientStop { position: 1.0; color: "#4f9e8a" }
                            }
                        }
                    }
                }
            }

            Label {
                text: "流水线六环节"
                font.pixelSize: theme.fontSize + 2
                font.weight: Font.Bold
                color: theme.foreground
                Layout.leftMargin: 2
            }

            GridLayout {
                Layout.fillWidth: true
                columns: width < 760 ? 2 : 3
                columnSpacing: 14
                rowSpacing: 14

                Repeater {
                    model: opsModel.pipelineStages
                    delegate: GlassCard {
                        required property var modelData
                        readonly property color stCol: root.stateColor(modelData.state)
                        Layout.fillWidth: true
                        implicitHeight: stColLayout.implicitHeight + 28
                        cardRadius: 17
                        hovered: stMa.containsMouse

                        ColumnLayout {
                            id: stColLayout
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.leftMargin: 16
                            anchors.rightMargin: 16
                            spacing: 10

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8
                                Rectangle {
                                    implicitWidth: stepLbl.implicitWidth + 14
                                    implicitHeight: 20
                                    radius: 10
                                    color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.06 : 0.12)
                                    Label {
                                        id: stepLbl
                                        anchors.centerIn: parent
                                        text: modelData.stepNo || ""
                                        font.family: "monospace"
                                        font.pixelSize: 10
                                        font.weight: Font.DemiBold
                                        color: theme.muted
                                    }
                                }
                                Label {
                                    text: modelData.name || ""
                                    font.pixelSize: theme.fontSize
                                    font.weight: Font.DemiBold
                                    color: theme.foreground
                                    Layout.fillWidth: true
                                }
                                Rectangle {
                                    width: 8
                                    height: 8
                                    radius: 4
                                    color: stCol
                                }
                                Label {
                                    text: modelData.word || ""
                                    font.pixelSize: Math.max(10, theme.fontSize - 3)
                                    font.weight: Font.DemiBold
                                    color: stCol
                                }
                            }

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 5
                                Label {
                                    text: modelData.metric || "—"
                                    font.pixelSize: theme.fontSize + 14
                                    font.weight: Font.Bold
                                    color: theme.foreground
                                }
                                Label {
                                    text: modelData.unit || ""
                                    font.pixelSize: Math.max(10, theme.fontSize - 2)
                                    color: theme.muted
                                    Layout.alignment: Qt.AlignBottom
                                    Layout.bottomMargin: 3
                                }
                                Item { Layout.fillWidth: true }
                                AppIcon {
                                    name: "chevronRight"
                                    iconSize: 14
                                    iconColor: stMa.containsMouse ? theme.accent : theme.muted
                                }
                            }
                        }

                        MouseArea {
                            id: stMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: opsModel.openSection(modelData.targetTab || "maintain")
                        }
                    }
                }
            }

            // Alerts (titles only — no technical small text notes)
            ColumnLayout {
                Layout.fillWidth: true
                visible: opsModel.alerts.length > 0
                spacing: 9

                RowLayout {
                    spacing: 8
                    Layout.leftMargin: 2
                    Label {
                        text: "待处理提醒"
                        font.pixelSize: theme.fontSize + 2
                        font.weight: Font.Bold
                        color: theme.foreground
                    }
                    GlassChip {
                        text: String(opsModel.alerts.length)
                        variant: "accent"
                        chipHeight: 20
                    }
                }

                Repeater {
                    model: opsModel.alerts
                    delegate: GlassCard {
                        required property var modelData
                        readonly property color alCol: modelData.miss ? theme.danger : theme.warning
                        Layout.fillWidth: true
                        implicitHeight: alRow.implicitHeight + 22
                        cardRadius: 15

                        RowLayout {
                            id: alRow
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.leftMargin: 16
                            anchors.rightMargin: 14
                            spacing: 12

                            Rectangle {
                                width: 14
                                height: 14
                                radius: 7
                                color: Qt.rgba(alCol.r, alCol.g, alCol.b, 0.18)
                                Rectangle {
                                    anchors.centerIn: parent
                                    width: 7
                                    height: 7
                                    radius: 4
                                    color: alCol
                                }
                            }

                            Label {
                                text: modelData.title || ""
                                font.pixelSize: Math.max(11, theme.fontSize - 1)
                                font.weight: Font.DemiBold
                                color: theme.foreground
                                wrapMode: Text.Wrap
                                Layout.fillWidth: true
                            }

                            PillButton {
                                visible: Boolean(modelData.href)
                                compact: true
                                implicitHeight: 26
                                horizontalPadding: 11
                                fontSize: 10
                                variant: "teal"
                                text: modelData.label || "去处理"
                                trailingIcon: "arrowRight"
                                onClicked: root.openAlertTarget(modelData)
                            }
                        }
                    }
                }
            }
        }
    }
}
