import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import QtWebEngine

Item {
    id: root
    readonly property bool hideTopbar: backend.activeTab === "reading"
    readonly property string url: backend.activeTab === "reading" ? readingModel.selectedChapterUrl
                                : (backend.activeTab === "ops" ? opsModel.opsBaseUrl
                                : (backend.activeTab === "search" ? searchModel.searchBaseUrl : backend.activeWebUrl))

    readonly property string injectSource: "(function(){\n"
        + "  if (window.__bcDesktopInit) return;\n"
        + "  window.__bcDesktopInit = true;\n"
        + "  document.documentElement.setAttribute('data-bc-desktop', '1');\n"
        + (hideTopbar ? "  document.documentElement.setAttribute('data-bc-no-topbar', '1');\n" : "")
        + "  var style = document.createElement('style');\n"
        + "  style.id = 'bc-desktop-style';\n"
        + "  style.textContent = `\n"
        + "    html[data-bc-desktop='1'] header.masthead .brand,\n"
        + "    html[data-bc-desktop='1'] header.topbar .brand,\n"
        + "    html[data-bc-desktop='1'] aside.sidebar .brand,\n"
        + "    html[data-bc-desktop='1'] .brand-dot,\n"
        + "    html[data-bc-desktop='1'] a[href='/go/home'],\n"
        + "    html[data-bc-desktop='1'] a[href$=':8773'],\n"
        + "    html[data-bc-desktop='1'] a[href$=':8773/'],\n"
        + "    html[data-bc-no-topbar='1'] {\n"
        + "      --topbar-h: 0px !important;\n"
        + "      --desk-top: 0px !important;\n"
        + "    }\n"
        + "    html[data-bc-no-topbar='1'] header.topbar,\n"
        + "    html[data-bc-no-topbar='1'] #topbar {\n"
        + "      display: none !important;\n"
        + "    }\n"
        + "    html[data-bc-desktop='1'] header.topbar,\n"
        + "    html[data-bc-desktop='1'] header.masthead {\n"
        + "      min-height: 44px !important;\n"
        + "      padding-top: 6px !important;\n"
        + "      padding-bottom: 6px !important;\n"
        + "      box-shadow: none !important;\n"
        + "    }\n"
        + "    html[data-bc-desktop='1'] body {\n"
        + "      scrollbar-width: thin;\n"
        + "    }\n"
        + "    html[data-bc-desktop='1'] .app-shell > aside.sidebar {\n"
        + "      padding-top: 12px !important;\n"
        + "    }\n"
        + "  `;\n"
        + "  (document.head || document.documentElement).appendChild(style);\n"
        + "  window.__bcApplyTheme = function(t) {\n"
        + "    if (!t) return;\n"
        + "    var r = document.documentElement;\n"
        + "    r.style.setProperty('--bc-bg', t.bg);\n"
        + "    r.style.setProperty('--bc-surface', t.surface);\n"
        + "    r.style.setProperty('--bc-surface-alt', t.surfaceAlt);\n"
        + "    r.style.setProperty('--bc-fg', t.fg);\n"
        + "    r.style.setProperty('--bc-muted', t.muted);\n"
        + "    r.style.setProperty('--bc-accent', t.accent);\n"
        + "    r.style.setProperty('--bc-border', t.border);\n"
        + "  };\n"
        + "})();"

    function pushTheme() {
        if (!webView || webView.loading)
            return
        webView.runJavaScript(root.injectSource + "\nif (window.__bcApplyTheme) window.__bcApplyTheme(" + theme.webThemeJson + ");")
    }

    Connections {
        target: theme
        function onChanged() { root.pushTheme() }
    }

    WebEngineView {
        id: webView
        anchors.fill: parent
        url: root.url
        backgroundColor: theme.background
        settings.localContentCanAccessRemoteUrls: false
        settings.javascriptCanAccessClipboard: true
        settings.showScrollBars: true

        onLoadingChanged: function(info) {
            if (info.status === WebEngineView.LoadSucceededStatus) {
                root.pushTheme()
            }
        }

        onNavigationRequested: function(request) {
            const targetUrl = request.url.toString()
            if (request.navigationType === WebEngineNavigationRequest.LinkClickedNavigation
                || request.navigationType === WebEngineNavigationRequest.RedirectNavigation) {
                const parsedHost = request.url.host ? request.url.host.toLowerCase() : ""
                const currentPort = webView.url ? webView.url.port : -1
                if ((parsedHost === "127.0.0.1" || parsedHost === "localhost")
                    && request.url.port > 0 && request.url.port !== currentPort) {
                    request.reject()
                    backend.navigateToUrl(targetUrl)
                    return
                }
                if (parsedHost !== "" && parsedHost !== "127.0.0.1" && parsedHost !== "localhost"
                    && (targetUrl.startsWith("http://") || targetUrl.startsWith("https://"))) {
                    request.reject()
                    backend.openExternal(targetUrl)
                    return
                }
            }
            request.accept()
        }

        onNewWindowRequested: function(request) {
            backend.navigateToUrl(request.requestedUrl.toString())
        }
    }

    Rectangle {
        anchors.fill: parent
        visible: root.url.length === 0 || backend.busy
        color: theme.background

        ColumnLayout {
            anchors.centerIn: parent
            spacing: 12
            BusyIndicator {
                running: parent.visible
                Layout.alignment: Qt.AlignHCenter
                Material.accent: theme.accent
            }
            Label {
                text: backend.statusMessage || "正在加载工作区模块…"
                color: theme.muted
                font.pixelSize: theme.fontSize
                Layout.alignment: Qt.AlignHCenter
            }
        }
    }
}
