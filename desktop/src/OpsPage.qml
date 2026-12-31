import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Item {
    id: root

    property bool _wasOpsActive: false

    function syncOpsActive() {
        const active = backend.activeTab === "ops" && backend.gatewayReady && backend.hasValidWorkspace
        if (active && !_wasOpsActive)
            opsModel.activate()
        _wasOpsActive = active
    }

    Component.onCompleted: syncOpsActive()

    Connections {
        target: backend
        function onStateChanged() { syncOpsActive() }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.leftMargin: 24
        anchors.rightMargin: 22
        anchors.topMargin: 12
        anchors.bottomMargin: 14
        spacing: 12

        // Frosted 4-tab bar for Drop-and-Read ops console
        GlassCard {
            Layout.fillWidth: true
            Layout.preferredHeight: 48
            cardRadius: 16

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 9
                anchors.rightMargin: 10

                SegmentedBar {
                    currentKey: opsModel.subTab
                    items: [
                        { key: "pipeline", label: "导入与处理" + (opsModel.actionNeededCount > 0 ? (" (" + opsModel.actionNeededCount + ")") : "") },
                        { key: "ledger", label: "书目与治理" },
                        { key: "maintain", label: "索引与维护" },
                        { key: "logs", label: "任务与日志" + (opsModel.activeJobCount > 0 ? (" (" + opsModel.activeJobCount + ")") : "") }
                    ]
                    onSelected: function(key) { opsModel.openSection(key) }
                }

                Item { Layout.fillWidth: true }

                GlassChip {
                    visible: Boolean(opsModel.lastActionMessage)
                    text: opsModel.lastActionMessage
                    variant: "neutral"
                    chipHeight: 22
                    Layout.maximumWidth: 260
                }
            }
        }

        // Content stack: 4 modular native soft-glass views
        StackLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            currentIndex: opsModel.subTab === "pipeline" ? 0
                        : (opsModel.subTab === "ledger" ? 1
                        : (opsModel.subTab === "maintain" ? 2 : 3))

            OpsPipelineView {}
            OpsLedgerView {}
            OpsMaintainView {}
            OpsLogsView {}
        }
    }
}
