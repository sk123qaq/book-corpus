import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

ApplicationWindow {
    id: win
    width: 1320
    height: 860
    minimumWidth: 920
    minimumHeight: 620
    visible: true
    title: "书库 · Book Corpus"
    color: theme.background

    Material.theme: theme.light ? Material.Light : Material.Dark
    Material.accent: theme.accent
    Material.background: theme.background
    Material.foreground: theme.foreground

    readonly property bool isWebTab: backend.activeTab === "search"
                                     || backend.activeTab === "reading"
                                     || backend.activeTab === "ops"
    readonly property int pageIndex: backend.activeTab === "home" ? 0
                                   : (backend.activeTab === "search" ? 1
                                   : (backend.activeTab === "reading" ? 2
                                   : (backend.activeTab === "daily" ? 3 : 4)))
    readonly property string pageTitle: {
        if (backend.activeTab === "home") return "今日概览"
        if (backend.activeTab === "search") return "找一段"
        if (backend.activeTab === "reading") return "翻开书"
        if (backend.activeTab === "daily") return "往期日课"
        if (backend.activeTab === "ops") return "统一操作台"
        return "书库"
    }
    readonly property bool dialogOpen: wizardDialog.opened || settingsDialog.opened
                                       || commandPalette.opened || shortcutsOverlay.opened

    // Global keyboard shortcuts
    Shortcut { sequence: "Ctrl+1"; onActivated: backend.switchTab("home") }
    Shortcut { sequence: "Ctrl+2"; onActivated: backend.switchTab("search") }
    Shortcut { sequence: "Ctrl+3"; onActivated: backend.switchTab("reading") }
    Shortcut { sequence: "Ctrl+4"; onActivated: backend.switchTab("daily") }
    Shortcut { sequence: "Ctrl+5"; onActivated: backend.switchTab("ops") }
    Shortcut { sequence: "Ctrl+K"; onActivated: commandPalette.open() }
    Shortcut { sequence: "Ctrl+O"; onActivated: backend.pickAndImportBooks() }
    Shortcut { sequence: "Ctrl+,"; onActivated: settingsDialog.open() }
    Shortcut { sequence: "Ctrl+B"; onActivated: backend.sidebarCollapsed = !backend.sidebarCollapsed }
    Shortcut { sequence: "F1"; onActivated: shortcutsOverlay.open() }
    Shortcut { sequence: "Ctrl+?"; onActivated: shortcutsOverlay.open() }
    Shortcut { sequence: "Ctrl+Q"; onActivated: Qt.quit() }

    Connections {
        target: backend
        function onStateChanged() {
            if (backend.gatewayReady && backend.needsWizard && !wizardDialog.opened)
                wizardDialog.open()
        }
        function onToastRaised(msg, isError) {
            toastBanner.text = msg
            toastBanner.isError = isError
            toastBanner.visible = true
            toastTimer.restart()
        }
    }

    Timer {
        id: toastTimer
        interval: 3800
        onTriggered: toastBanner.visible = false
    }

    RowLayout {
        anchors.fill: parent
        spacing: 0

        SidebarNav {
            id: sidebar
            Layout.preferredWidth: sidebar.navWidth
            Layout.fillHeight: true
            onOpenImport: backend.pickAndImportBooks()
            onOpenSettings: settingsDialog.open()
            onOpenPalette: commandPalette.open()
        }

        ColumnLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 0

            // Unified native toolbar
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 46
                color: theme.surface

                Rectangle {
                    anchors.bottom: parent.bottom
                    anchors.left: parent.left
                    anchors.right: parent.right
                    height: 1
                    color: theme.border
                }

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 18
                    anchors.rightMargin: 12
                    spacing: 10

                    Label {
                        text: win.pageTitle
                        font.pixelSize: theme.fontSize + 2
                        font.bold: true
                        color: theme.foreground
                    }

                    Rectangle {
                        visible: backend.currentWorkspace.length > 0
                        implicitWidth: wsBadgeText.implicitWidth + 16
                        implicitHeight: 22
                        radius: 11
                        color: theme.surfaceAlt
                        border.color: theme.border
                        border.width: 1
                        Label {
                            id: wsBadgeText
                            anchors.centerIn: parent
                            text: backend.overview.workspace_name || backend.currentWorkspace.split("/").pop() || ""
                            font.pixelSize: Math.max(10, theme.fontSize - 3)
                            color: theme.muted
                        }
                    }

                    Item { Layout.fillWidth: true }

                    // Native command palette trigger
                    Rectangle {
                        Layout.preferredWidth: 220
                        Layout.preferredHeight: 30
                        radius: Math.min(8, Math.max(theme.radius, 4))
                        color: cmdBtnMa.containsMouse ? theme.colors.selection : theme.surfaceAlt
                        border.color: theme.border
                        border.width: 1

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 8
                            Label {
                                text: "跳转或执行命令…"
                                font.pixelSize: Math.max(11, theme.fontSize - 2)
                                color: theme.muted
                                Layout.fillWidth: true
                            }
                            Label {
                                text: "Ctrl+K"
                                font.pixelSize: Math.max(9, theme.fontSize - 3)
                                color: theme.muted
                            }
                        }

                        MouseArea {
                            id: cmdBtnMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: commandPalette.open()
                        }
                    }

                    ToolButton {
                        text: "↻"
                        implicitWidth: 32
                        implicitHeight: 32
                        padding: 0
                        font.pixelSize: theme.fontSize + 2
                        ToolTip.visible: hovered
                        ToolTip.text: "刷新数据"
                        onClicked: backend.refreshAll()
                    }
                }
            }

            // Inline error bar (if any)
            Rectangle {
                visible: backend.errorMessage.length > 0
                Layout.fillWidth: true
                implicitHeight: errRow.implicitHeight + 14
                color: Qt.rgba(theme.danger.r, theme.danger.g, theme.danger.b, 0.14)

                RowLayout {
                    id: errRow
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.leftMargin: 16
                    anchors.rightMargin: 12
                    Label {
                        text: backend.errorMessage
                        color: theme.danger
                        wrapMode: Text.Wrap
                        Layout.fillWidth: true
                    }
                    ToolButton {
                        text: "×"
                        onClicked: backend.clearError()
                    }
                }
            }

            // Main content stack (all 5 top-level views are now native QML shells)
            StackLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                currentIndex: win.pageIndex

                HomePage {
                    onOpenImport: backend.pickAndImportBooks()
                    onOpenSettings: settingsDialog.open()
                }

                SearchPage {}

                ReadingPage {}

                DailyPage {}

                OpsPage {}
            }

            // Native bottom status bar
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 26
                color: theme.surfaceAlt

                Rectangle {
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.right: parent.right
                    height: 1
                    color: theme.border
                }

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 12
                    anchors.rightMargin: 12
                    spacing: 10

                    Rectangle {
                        Layout.preferredWidth: 7
                        Layout.preferredHeight: 7
                        radius: 4
                        color: backend.gatewayReady ? theme.success : theme.warning
                    }
                    Label {
                        text: backend.statusMessage
                        font.pixelSize: Math.max(10, theme.fontSize - 3)
                        color: theme.muted
                    }
                    Item { Layout.fillWidth: true }
                    Label {
                        text: theme.source === "omarchy" ? "Omarchy 主题"
                            : (theme.source === "portal" ? "系统主题" : "默认纸色")
                        font.pixelSize: Math.max(10, theme.fontSize - 3)
                        color: theme.muted
                    }
                    Label {
                        text: "· F1 快捷键"
                        font.pixelSize: Math.max(10, theme.fontSize - 3)
                        color: theme.muted
                    }
                }
            }
        }
    }

    // Global drag-and-drop import target
    DropArea {
        anchors.fill: parent
        onDropped: function(drop) {
            if (drop.hasUrls) {
                const files = []
                for (let i = 0; i < drop.urls.length; ++i)
                    files.push(drop.urls[i].toString())
                backend.importFiles(files)
                drop.acceptProposedAction()
            }
        }

        Rectangle {
            anchors.fill: parent
            visible: parent.containsDrag
            color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.14)
            border.color: theme.accent
            border.width: 2

            Label {
                anchors.centerIn: parent
                text: "松开即可投递电子书到收件箱"
                font.pixelSize: theme.fontSize + 8
                font.bold: true
                color: theme.accent
            }
        }
    }

    // Floating toast notification
    Rectangle {
        id: toastBanner
        visible: false
        property string text: ""
        property bool isError: false
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 40
        implicitWidth: toastLabel.implicitWidth + 32
        implicitHeight: toastLabel.implicitHeight + 18
        radius: Math.min(8, Math.max(theme.radius, 4))
        color: isError ? theme.danger : theme.foreground
        z: 100

        Label {
            id: toastLabel
            anchors.centerIn: parent
            text: toastBanner.text
            color: toastBanner.isError ? "#FFFFFF" : theme.background
            font.pixelSize: theme.fontSize - 1
        }
    }

    WizardDialog { id: wizardDialog }
    SettingsDialog { id: settingsDialog }
    CommandPalette {
        id: commandPalette
        onOpenImport: backend.pickAndImportBooks()
        onOpenSettings: settingsDialog.open()
        onOpenShortcuts: shortcutsOverlay.open()
    }
    ShortcutsOverlay { id: shortcutsOverlay }
}
