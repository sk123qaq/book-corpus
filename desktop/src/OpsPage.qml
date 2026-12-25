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

        // Frosted 7-tab bar matching web Ops console (no web fallback, no duplicate refresh button)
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
                        { key: "overview", label: "总览" },
                        { key: "import", label: "新书入库" },
                        { key: "ledger", label: "书目与分类" },
                        { key: "split", label: "正文生产" },
                        { key: "maintain", label: "同步与维护" },
                        { key: "mobile", label: "移动互联" },
                        { key: "logs", label: "任务与日志" }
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

        // Content stack: 7 modular native soft-glass views
        StackLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            currentIndex: opsModel.subTab === "overview" ? 0
                        : (opsModel.subTab === "import" ? 1
                        : (opsModel.subTab === "ledger" ? 2
                        : (opsModel.subTab === "split" ? 3
                        : (opsModel.subTab === "maintain" ? 4
                        : (opsModel.subTab === "mobile" ? 5 : 6)))))

            OpsOverviewView {}
            OpsImportView {}
            OpsLedgerView {}
            OpsContentView {}
            OpsMaintainView {}
            OpsMobileView {}
            OpsLogsView {}
        }
    }
}
