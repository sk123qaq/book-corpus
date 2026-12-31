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

    readonly property int pageIndex: backend.activeTab === "home" ? 0
                                   : (backend.activeTab === "search" ? 1
                                   : (backend.activeTab === "reading" ? 2
                                   : (backend.activeTab === "daily" ? 3
                                   : (backend.activeTab === "ops" ? 4 : 5))))
    readonly property string pageTitle: {
        if (backend.activeTab === "home") return "今日概览"
        if (backend.activeTab === "search") return "找一段"
        if (backend.activeTab === "reading") return "翻开书"
        if (backend.activeTab === "daily") return "往期日课"
        if (backend.activeTab === "ops") return "操作台"
        if (backend.activeTab === "mobile") return "手机同步"
        return "书库"
    }
    readonly property bool dialogOpen: wizardDialog.opened || settingsDialog.opened
                                       || commandPalette.opened || shortcutsOverlay.opened

    function refreshCurrentView() {
        backend.refreshAll()
        if (backend.activeTab === "ops") {
            opsModel.refreshAll()
        } else if (backend.activeTab === "mobile") {
            opsModel.refreshMobile(true)
        } else if (backend.activeTab === "search") {
            searchModel.refreshSessions()
        } else if (backend.activeTab === "reading") {
            if (readingModel.viewMode === "shelf") readingModel.refreshShelf()
            else if (readingModel.viewMode === "catalog") readingModel.refreshCatalog()
            else if (readingModel.viewMode === "records") readingModel.refreshRecords()
            else if (readingModel.selectedUid.length > 0 && readingModel.selectedChapterNum > 0)
                readingModel.selectChapter(readingModel.selectedChapterNum)
        }
    }

    // Global keyboard shortcuts
    Shortcut { sequence: "Ctrl+1"; onActivated: backend.switchTab("home") }
    Shortcut { sequence: "Ctrl+2"; onActivated: backend.switchTab("search") }
    Shortcut { sequence: "Ctrl+3"; onActivated: backend.switchTab("reading") }
    Shortcut { sequence: "Ctrl+4"; onActivated: backend.switchTab("daily") }
    Shortcut { sequence: "Ctrl+5"; onActivated: backend.switchTab("ops") }
    Shortcut { sequence: "Ctrl+6"; onActivated: backend.switchTab("mobile") }
    Shortcut { sequence: "Ctrl+K"; onActivated: commandPalette.open() }
    Shortcut { sequence: "Ctrl+O"; onActivated: backend.pickAndImportBooks() }
    Shortcut { sequence: "Ctrl+,"; onActivated: settingsDialog.open() }
    Shortcut { sequence: "Ctrl+B"; onActivated: backend.sidebarCollapsed = !backend.sidebarCollapsed }
    Shortcut { sequence: "F1"; onActivated: shortcutsOverlay.open() }
    Shortcut { sequence: "Ctrl+?"; onActivated: shortcutsOverlay.open() }
    Shortcut { sequence: "Ctrl+Q"; onActivated: Qt.quit() }
    Shortcut {
        sequence: "Ctrl+="
        enabled: backend.activeTab === "search" || backend.activeTab === "reading"
        onActivated: backend.stepReaderFontSize(1)
    }
    Shortcut {
        sequence: "Ctrl++"
        enabled: backend.activeTab === "search" || backend.activeTab === "reading"
        onActivated: backend.stepReaderFontSize(1)
    }
    Shortcut {
        sequence: "Ctrl+-"
        enabled: backend.activeTab === "search" || backend.activeTab === "reading"
        onActivated: backend.stepReaderFontSize(-1)
    }
    Shortcut {
        sequence: "Ctrl+0"
        enabled: backend.activeTab === "search" || backend.activeTab === "reading"
        onActivated: backend.resetReaderPrefs()
    }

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

    // Ambient soft-glow backdrop (05 柔光)
    Canvas {
        id: ambientBackdrop
        anchors.fill: parent
        property color bgCol: theme.background
        property color acCol: theme.accent
        property color roseCol: theme.colors.cyan || "#d7827e"
        property bool isLight: theme.light

        onBgColChanged: requestPaint()
        onAcColChanged: requestPaint()
        onRoseColChanged: requestPaint()
        onIsLightChanged: requestPaint()
        onWidthChanged: requestPaint()
        onHeightChanged: requestPaint()

        onPaint: {
            const ctx = getContext("2d")
            ctx.reset()
            ctx.fillStyle = String(bgCol)
            ctx.fillRect(0, 0, width, height)

            const g1 = ctx.createRadialGradient(width * 0.84, -height * 0.08, 0, width * 0.84, -height * 0.08, Math.max(width * 0.56, 520))
            g1.addColorStop(0.0, Qt.rgba(acCol.r, acCol.g, acCol.b, isLight ? 0.13 : 0.18).toString())
            g1.addColorStop(0.65, "rgba(0,0,0,0)")
            ctx.fillStyle = g1
            ctx.fillRect(0, 0, width, height)

            const g2 = ctx.createRadialGradient(width * 0.16, height * 1.08, 0, width * 0.16, height * 1.08, Math.max(width * 0.48, 460))
            g2.addColorStop(0.0, Qt.rgba(roseCol.r, roseCol.g, roseCol.b, isLight ? 0.11 : 0.12).toString())
            g2.addColorStop(0.68, "rgba(0,0,0,0)")
            ctx.fillStyle = g2
            ctx.fillRect(0, 0, width, height)
        }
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

            // Frosted topbar
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 48
                color: Qt.rgba(theme.background.r, theme.background.g, theme.background.b, theme.light ? 0.78 : 0.72)

                Rectangle {
                    anchors.bottom: parent.bottom
                    anchors.left: parent.left
                    anchors.right: parent.right
                    height: 1
                    color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.07 : 0.14)
                }

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 24
                    anchors.rightMargin: 20
                    spacing: 10

                    Label {
                        text: win.pageTitle
                        font.pixelSize: theme.fontSize + 2
                        font.weight: Font.Bold
                        color: theme.foreground
                    }

                    Rectangle {
                        visible: backend.currentWorkspace.length > 0
                        implicitWidth: wsBadgeText.implicitWidth + 18
                        implicitHeight: 22
                        radius: 11
                        color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.06 : 0.12)
                        Label {
                            id: wsBadgeText
                            anchors.centerIn: parent
                            text: backend.overview.workspace_name || backend.currentWorkspace.split("/").pop() || ""
                            font.pixelSize: Math.max(10, theme.fontSize - 3)
                            color: theme.muted
                        }
                    }

                    Item { Layout.fillWidth: true }

                    // Pill command palette trigger
                    Rectangle {
                        Layout.preferredWidth: 214
                        Layout.preferredHeight: 32
                        radius: 16
                        color: theme.light
                               ? (cmdBtnMa.containsMouse ? "#fffdfa" : Qt.rgba(1, 0.992, 0.980, 0.80))
                               : Qt.rgba(theme.surface.r, theme.surface.g, theme.surface.b, cmdBtnMa.containsMouse ? 0.92 : 0.74)
                        border.color: cmdBtnMa.containsMouse
                                      ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.40)
                                      : (theme.light ? Qt.rgba(1, 1, 1, 0.92) : Qt.rgba(1, 1, 1, 0.14))
                        border.width: 1

                        Rectangle {
                            visible: theme.light
                            anchors.fill: parent
                            anchors.margins: -1
                            radius: parent.radius + 1
                            color: "transparent"
                            border.width: 1
                            border.color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.08)
                            z: -1
                        }

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 13
                            anchors.rightMargin: 7
                            spacing: 8
                            Label {
                                text: "跳转或执行命令…"
                                font.pixelSize: Math.max(10, theme.fontSize - 2)
                                color: theme.muted
                                Layout.fillWidth: true
                            }
                            Rectangle {
                                implicitWidth: kbdLbl.implicitWidth + 12
                                implicitHeight: 20
                                radius: 6
                                color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.06 : 0.14)
                                Label {
                                    id: kbdLbl
                                    anchors.centerIn: parent
                                    text: "Ctrl+K"
                                    font.family: "monospace"
                                    font.pixelSize: Math.max(9, theme.fontSize - 4)
                                    color: theme.muted
                                }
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

                    // Single contextual refresh button across all pages
                    Rectangle {
                        width: 32
                        height: 32
                        radius: 16
                        color: rfMa.containsMouse
                               ? Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.07)
                               : "transparent"

                        AppIcon {
                            anchors.centerIn: parent
                            name: "refresh"
                            iconSize: 15
                            iconColor: rfMa.containsMouse ? theme.foreground : theme.muted
                        }

                        ToolTip.visible: rfMa.containsMouse
                        ToolTip.text: "刷新数据"

                        MouseArea {
                            id: rfMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: win.refreshCurrentView()
                        }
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
                    anchors.leftMargin: 20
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

            // Main content stack (6 native soft-glass views)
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

                Item {
                    OpsMobileView {
                        anchors.fill: parent
                        anchors.leftMargin: 24
                        anchors.rightMargin: 22
                        anchors.topMargin: 12
                        anchors.bottomMargin: 14
                    }
                }
            }

            // Slim frosted bottom status bar
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 26
                color: Qt.rgba(theme.surfaceAlt.r, theme.surfaceAlt.g, theme.surfaceAlt.b, theme.light ? 0.56 : 0.65)

                Rectangle {
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.right: parent.right
                    height: 1
                    color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, theme.light ? 0.06 : 0.12)
                }

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 16
                    anchors.rightMargin: 16
                    spacing: 9

                    Rectangle {
                        Layout.preferredWidth: 7
                        Layout.preferredHeight: 7
                        radius: 4
                        color: backend.gatewayReady ? (theme.light ? "#2f9d7e" : theme.success) : theme.warning
                    }
                    Label {
                        text: backend.statusMessage
                        font.pixelSize: Math.max(10, theme.fontSize - 3)
                        color: theme.muted
                    }

                    // Active background job pill
                    Rectangle {
                        visible: opsModel.activeJobCount > 0 && opsModel.activeJobSummary.length > 0
                        implicitWidth: actJobRow.implicitWidth + 18
                        implicitHeight: 19
                        radius: 10
                        color: actJobMa.containsMouse
                               ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.18 : 0.28)
                               : Qt.rgba(theme.warning.r, theme.warning.g, theme.warning.b, theme.light ? 0.14 : 0.22)
                        border.width: 1
                        border.color: actJobMa.containsMouse
                                      ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.36)
                                      : Qt.rgba(theme.warning.r, theme.warning.g, theme.warning.b, 0.32)

                        RowLayout {
                            id: actJobRow
                            anchors.centerIn: parent
                            spacing: 6
                            Rectangle {
                                Layout.preferredWidth: 6
                                Layout.preferredHeight: 6
                                radius: 3
                                color: theme.warning
                            }
                            Label {
                                text: opsModel.activeJobSummary
                                font.pixelSize: Math.max(9, theme.fontSize - 4)
                                font.weight: Font.DemiBold
                                color: theme.foreground
                            }
                        }

                        ToolTip.visible: actJobMa.containsMouse
                        ToolTip.text: "查看后台任务与日志"

                        MouseArea {
                            id: actJobMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                backend.switchTab("ops")
                                opsModel.openSection("logs")
                            }
                        }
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
        anchors.bottomMargin: 42
        implicitWidth: toastLabel.implicitWidth + 36
        implicitHeight: toastLabel.implicitHeight + 18
        radius: 999
        color: isError ? theme.danger : theme.foreground
        z: 100

        Label {
            id: toastLabel
            anchors.centerIn: parent
            text: toastBanner.text
            color: toastBanner.isError ? "#FFFFFF" : theme.background
            font.pixelSize: Math.max(11, theme.fontSize - 1)
            font.weight: Font.Medium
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
