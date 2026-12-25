import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

// Lazy-loaded blueprint diagram host reusing the repo's diagram_renderer.js.
// Zero idle RAM: WebEngineView is only instantiated when visible with figure data
// and WebEngine is initialized (offscreen unit tests fall back cleanly).
Item {
    id: root

    property var figureData: null
    property string fallbackHtml: ""
    property bool compact: false
    property bool wide: false
    property bool fillViewport: false
    property string extraMarkdown: ""
    property string baseUrl: readingModel.readingBaseUrl
    property int measuredHeight: compact ? 260 : 420

    signal focusBlockRequested(string blockId)

    readonly property bool hasPayload: (figureData !== null && figureData !== undefined) || fallbackHtml.length > 0
    readonly property bool useWebEngine: backend.webEngineAvailable && visible && hasPayload && baseUrl.length > 0
    readonly property string rawSvg: extractSvg(fallbackHtml)
    readonly property string htmlPayload: buildHtml()

    implicitHeight: fillViewport
                    ? 420
                    : (useWebEngine
                       ? (compact ? Math.max(200, Math.min(520, measuredHeight)) : Math.max(360, measuredHeight))
                       : fallbackCol.implicitHeight)

    function extractSvg(html) {
        const s = String(html || "")
        const m = s.match(/<svg[\s\S]*?<\/svg>/i)
        return m ? m[0] : ""
    }

    function safeJson(obj) {
        return JSON.stringify(obj === undefined ? null : obj).replace(/<\/script/gi, "<\\/script")
    }

    function buildHtml() {
        const themeAttr = theme.light ? "warm" : "night"
        const bgCol = theme.light ? "#fffcf6" : String(theme.surface)
        const fgCol = String(theme.foreground)
        const mutedCol = String(theme.muted)
        const accentCol = String(theme.light ? Qt.darker(theme.accent, 1.25) : theme.accent)
        const lineCol = theme.light ? "rgba(60,50,40,0.12)" : "rgba(255,255,255,0.14)"
        const ff = String(backend.readerFontFamily || "Noto Serif CJK SC").replace(/"/g, "'")
        const fs = Math.max(12, Math.min(20, backend.readerFontSize - (compact ? 2 : 1)))
        const figJson = safeJson(figureData)
        const fbJson = safeJson(fallbackHtml)
        const extraMdJson = safeJson(fillViewport ? extraMarkdown : "")
        const isCompact = compact ? "true" : "false"
        const isWide = wide ? "true" : "false"
        const isFill = fillViewport ? "true" : "false"
        const bodyCss = fillViewport
            ? "html,body{height:100%;margin:0;padding:0;background:" + bgCol + ";color:" + fgCol + ";font-family:\"" + ff + "\",sans-serif;font-size:" + fs + "px;overflow:auto;box-sizing:border-box;scroll-behavior:smooth;}"
              + ".dw-shell{min-height:100%;padding:12px 18px 36px;box-sizing:border-box;position:relative;}"
              + ".dw-toolbar{position:sticky;top:0;z-index:40;display:flex;justify-content:flex-end;align-items:center;gap:6px;padding:6px 0 10px;background:linear-gradient(to bottom," + bgCol + " 78%,rgba(255,252,246,0));}"
              + ".dw-tool-group{display:inline-flex;align-items:center;gap:4px;padding:3px 6px;border-radius:999px;background:" + (theme.light ? "rgba(255,252,246,0.92)" : "rgba(40,42,48,0.92)") + ";border:1px solid " + lineCol + ";box-shadow:0 2px 8px rgba(0,0,0,0.06);}"
              + ".dw-btn{appearance:none;border:0;background:transparent;color:" + fgCol + ";font-size:12px;font-weight:600;padding:3px 9px;border-radius:999px;cursor:pointer;line-height:1.4;}"
              + ".dw-btn:hover{background:" + (theme.light ? "rgba(0,0,0,0.06)" : "rgba(255,255,255,0.10)") + ";}"
              + ".dw-btn.active{color:" + accentCol + ";}"
              + ".dw-pct{min-width:44px;text-align:center;font-variant-numeric:tabular-nums;}"
              + "#zoom-wrap{position:relative;overflow:visible;min-width:100%;}"
              + "#zoom-stage{transform-origin:0 0;}"
              + "#extra-md{margin-top:18px;padding:14px 18px;border-radius:12px;border:1px solid " + lineCol + ";background:" + (theme.light ? "rgba(255,255,255,0.65)" : "rgba(255,255,255,0.04)") + ";line-height:1.75;}"
              + "#extra-md h1,#extra-md h2,#extra-md h3,#extra-md h4{margin:14px 0 6px;font-weight:700;color:" + fgCol + ";}"
              + "#extra-md p{margin:0 0 10px;}"
              + "#extra-md ul,#extra-md ol{margin:4px 0 10px 20px;padding:0;}"
              + "#extra-md blockquote{margin:8px 0;padding:4px 12px;border-left:3px solid " + accentCol + ";color:" + mutedCol + ";}"
              + "#extra-md code{font-family:monospace;font-size:0.92em;padding:1px 4px;border-radius:4px;background:" + (theme.light ? "rgba(0,0,0,0.05)" : "rgba(255,255,255,0.08)") + ";}"
              + "#extra-md pre{padding:10px 12px;border-radius:8px;overflow-x:auto;background:" + (theme.light ? "rgba(0,0,0,0.045)" : "rgba(255,255,255,0.06)") + ";}"
            : "html,body{margin:0;padding:8px;background:" + bgCol + ";color:" + fgCol + ";font-family:\"" + ff + "\",sans-serif;font-size:" + fs + "px;overflow-x:auto;}"
        return "<!doctype html><html lang='zh-CN' data-theme='" + themeAttr + "'><head>"
            + "<meta charset='utf-8'>"
            + "<meta name='viewport' content='width=device-width,initial-scale=1'>"
            + "<link rel='stylesheet' href='/assets/tokens.css'>"
            + "<link rel='stylesheet' href='/assets/theme.css'>"
            + "<link rel='stylesheet' href='/assets/workbench.css'>"
            + "<style>"
            + bodyCss
            + ".bp-card{margin:0!important;box-shadow:none!important;}"
            + ".bp-zoom-btn,[data-bp-zoom],[data-bp-zoom-inline]{display:none!important;}"
            + (fillViewport ? "svg{height:auto;max-width:none;}" : "svg{max-width:100%;height:auto;}")
            + "</style>"
            + "</head><body>"
            + (fillViewport
               ? "<div class='dw-shell'>"
                 + "<div class='dw-toolbar'><div class='dw-tool-group'>"
                 + "<button type='button' class='dw-btn' id='dw-out' title='缩小'>−</button>"
                 + "<button type='button' class='dw-btn dw-pct' id='dw-reset' title='重置为 100%'>100%</button>"
                 + "<button type='button' class='dw-btn' id='dw-in' title='放大'>+</button>"
                 + "<button type='button' class='dw-btn' id='dw-fit' title='适应窗口宽度'>适应宽度</button>"
                 + "</div></div>"
                 + "<div id='zoom-wrap'><div id='zoom-stage'><div id='mount'></div><div id='extra-md' hidden></div></div></div>"
                 + "</div>"
               : "<div id='mount'></div>")
            + "<script>"
            + "window.RD = window.RD || {};"
            + "if(!window.RD.esc){window.RD.esc=function(s){return String(s==null?'':s).replace(/[&<>\"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','\"':'&quot;',\"'\":'&#39;'}[c];});};}"
            + "</script>"
            + "<script src='/assets/diagram_renderer.js'></script>"
            + "<script>"
            + "(function(){"
            + "  var FIG=" + figJson + ";"
            + "  var FB=" + fbJson + ";"
            + "  var EXTRA_MD=" + extraMdJson + ";"
            + "  var FILL=" + isFill + ";"
            + "  var mount=document.getElementById('mount');"
            + "  function emitFocus(bid){ if(bid){ console.log('__BC_FOCUS_BLOCK__:' + String(bid)); } }"
            + "  function normCmp(s){ return String(s||'').replace(/\\[(原文|补充|举例)\\]/g,'').replace(/[\\s，。、；：！？“”\"'‘’（）()·—\\-]/g,'').toLowerCase(); }"
            + "  function renderInline(s){"
            + "    var e=window.RD.esc(s);"
            + "    e=e.replace(/`([^`]+)`/g,'<code>$1</code>');"
            + "    e=e.replace(/\\*\\*([^*]+)\\*\\*/g,'<strong>$1</strong>');"
            + "    e=e.replace(/\\*([^*]+)\\*/g,'<em>$1</em>');"
            + "    return e;"
            + "  }"
            + "  function renderMd(md){"
            + "    var lines=String(md||'').replace(/\\r\\n/g,'\\n').split('\\n');"
            + "    var out=[],para=[],list=[],lt='',quote=[],inCode=false,code=[];"
            + "    function fPara(){ if(para.length){ out.push('<p>'+renderInline(para.join(' '))+'</p>'); para=[]; } }"
            + "    function fList(){ if(list.length){ out.push('<'+lt+'>'+list.map(function(x){return '<li>'+renderInline(x)+'</li>';}).join('')+'</'+lt+'>'); list=[]; lt=''; } }"
            + "    function fQuote(){ if(quote.length){ out.push('<blockquote>'+renderInline(quote.join('<br>'))+'</blockquote>'); quote=[]; } }"
            + "    function fAll(){ fPara(); fList(); fQuote(); }"
            + "    for(var i=0;i<lines.length;i++){"
            + "      var ln=lines[i];"
            + "      if(/^\\s*```/.test(ln)){ fAll(); if(inCode){ out.push('<pre><code>'+window.RD.esc(code.join('\\n'))+'</code></pre>'); code=[]; inCode=false; } else { inCode=true; } continue; }"
            + "      if(inCode){ code.push(ln); continue; }"
            + "      if(!ln.trim()){ fAll(); continue; }"
            + "      var hm=ln.match(/^\\s*(#{1,4})\\s+(.+?)\\s*$/);"
            + "      if(hm){ fAll(); var l=hm[1].length; out.push('<h'+l+'>'+renderInline(hm[2])+'</h'+l+'>'); continue; }"
            + "      var qm=ln.match(/^\\s*>\\s?(.*)$/);"
            + "      if(qm){ fPara(); fList(); quote.push(qm[1]); continue; }"
            + "      var um=ln.match(/^\\s*[-*•]\\s+(.+)$/);"
            + "      if(um){ fPara(); fQuote(); if(lt&&lt!=='ul') fList(); lt='ul'; list.push(um[1]); continue; }"
            + "      var om=ln.match(/^\\s*\\d+[.)、]\\s+(.+)$/);"
            + "      if(om){ fPara(); fQuote(); if(lt&&lt!=='ol') fList(); lt='ol'; list.push(om[1]); continue; }"
            + "      fQuote(); fList(); para.push(ln);"
            + "    }"
            + "    if(inCode&&code.length){ out.push('<pre><code>'+window.RD.esc(code.join('\\n'))+'</code></pre>'); }"
            + "    fAll(); return out.join('');"
            + "  }"
            + "  try{"
            + "    if(FIG && window.RD && window.RD.diagrams && window.RD.diagrams.renderBlueprintCard){"
            + "      window.RD.diagrams.renderBlueprintCard(mount, FIG, { compact: " + isCompact + ", wide: " + isWide + ", onFocusBlock: emitFocus });"
            + "    } else if(FB) { mount.innerHTML = FB; }"
            + "  }catch(e){ mount.innerHTML = FB || ('<p style=\"padding:12px;\">图表渲染出错：' + String(e) + '</p>'); }"
            + "  mount.addEventListener('click', function(e){"
            + "    var el=e.target.closest('[data-focus-block],[data-jump]');"
            + "    if(!el) return;"
            + "    var bid=el.getAttribute('data-focus-block') || el.getAttribute('data-jump');"
            + "    if(bid){ e.stopPropagation(); emitFocus(bid); }"
            + "  });"
            + "  if(FILL){"
            + "    var extraEl=document.getElementById('extra-md');"
            + "    if(extraEl && EXTRA_MD && EXTRA_MD.trim()){"
            + "      var rn=(FIG && FIG.reading_note) ? normCmp(FIG.reading_note) : '';"
            + "      var em=normCmp(EXTRA_MD);"
            + "      if(!rn || (em && em !== rn && rn.indexOf(em) < 0)){"
            + "        extraEl.innerHTML=renderMd(EXTRA_MD); extraEl.hidden=false;"
            + "      }"
            + "    }"
            + "    var wrap=document.getElementById('zoom-wrap');"
            + "    var stage=document.getElementById('zoom-stage');"
            + "    var outBtn=document.getElementById('dw-out');"
            + "    var inBtn=document.getElementById('dw-in');"
            + "    var resetBtn=document.getElementById('dw-reset');"
            + "    var fitBtn=document.getElementById('dw-fit');"
            + "    var scale=1;"
            + "    function updateSize(){"
            + "      if(!wrap||!stage) return;"
            + "      stage.style.transform='';"
            + "      stage.style.width='';"
            + "      var natW=Math.max(stage.scrollWidth, stage.getBoundingClientRect().width, 1);"
            + "      var natH=Math.max(stage.scrollHeight, 1);"
            + "      if(scale===1){"
            + "        wrap.style.width=''; wrap.style.height='';"
            + "      } else {"
            + "        stage.style.width=natW+'px';"
            + "        stage.style.transform='scale('+scale+')';"
            + "        wrap.style.width=Math.ceil(natW*scale)+'px';"
            + "        wrap.style.height=Math.ceil(natH*scale)+'px';"
            + "      }"
            + "      if(resetBtn) resetBtn.textContent=Math.round(scale*100)+'%';"
            + "    }"
            + "    function setScale(next){ scale=Math.max(0.4, Math.min(2.0, Math.round(next*20)/20)); updateSize(); }"
            + "    if(outBtn) outBtn.onclick=function(){ setScale(scale-0.15); };"
            + "    if(inBtn) inBtn.onclick=function(){ setScale(scale+0.15); };"
            + "    if(resetBtn) resetBtn.onclick=function(){ setScale(1); };"
            + "    if(fitBtn) fitBtn.onclick=function(){"
            + "      stage.style.transform=''; stage.style.width='';"
            + "      var natW=Math.max(stage.scrollWidth, 1);"
            + "      var availW=Math.max(320, document.documentElement.clientWidth - 40);"
            + "      setScale(Math.min(1, availW / natW));"
            + "    };"
            + "    window.addEventListener('resize', updateSize);"
            + "    if(document.fonts && document.fonts.ready){ document.fonts.ready.then(function(){ requestAnimationFrame(updateSize); }); }"
            + "    else { requestAnimationFrame(updateSize); }"
            + "  }"
            + "})();"
            + "</script>"
            + "</body></html>"
    }

    Loader {
        id: webLoader
        anchors.fill: parent
        active: root.useWebEngine
        sourceComponent: Component {
            Item {
                anchors.fill: parent
                Component.onCompleted: {
                    const qml = 'import QtQuick; import QtWebEngine; WebEngineView {'
                              + ' anchors.fill: parent;'
                              + ' backgroundColor: "' + (theme.light ? "#fffcf6" : String(theme.surface)) + '";'
                              + ' settings.localContentCanAccessRemoteUrls: false;'
                              + ' settings.pluginsEnabled: false;'
                              + ' onJavaScriptConsoleMessage: function(level, message) {'
                              + '   if (message && message.indexOf("__BC_FOCUS_BLOCK__:") === 0)'
                              + '     root.focusBlockRequested(message.slice(19));'
                              + ' }'
                              + ' onLoadingChanged: function(info) {'
                              + '   if (info.status === WebEngineView.LoadSucceededStatus && !root.fillViewport) {'
                              + '     runJavaScript("(document.fonts && document.fonts.ready ? document.fonts.ready : Promise.resolve()).then(function(){ return new Promise(function(r){ requestAnimationFrame(function(){ r(Math.max(document.documentElement.scrollHeight, document.body.scrollHeight)); }); }); })", function(h) {'
                              + '       if (h && h > 40) root.measuredHeight = Math.ceil(h) + 12;'
                              + '     });'
                              + '   }'
                              + ' }'
                              + '}'
                    const view = Qt.createQmlObject(qml, this, "DiagramWebViewInner")
                    view.loadHtml(root.htmlPayload, root.baseUrl + "/")
                    this.webViewInstance = view
                }
                property var webViewInstance: null
                property string currentHtml: root.htmlPayload
                onCurrentHtmlChanged: {
                    if (webViewInstance && root.baseUrl.length > 0 && currentHtml.length > 0) {
                        if (!root.fillViewport)
                            root.measuredHeight = root.compact ? 260 : 420
                        webViewInstance.backgroundColor = theme.light ? "#fffcf6" : String(theme.surface)
                        webViewInstance.loadHtml(currentHtml, root.baseUrl + "/")
                    }
                }
            }
        }
    }

    // Offscreen / non-WebEngine fallback (also used by unit tests)
    ColumnLayout {
        id: fallbackCol
        visible: !root.useWebEngine && root.hasPayload
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        spacing: 8

        Rectangle {
            visible: root.rawSvg.length > 0
            Layout.fillWidth: true
            implicitHeight: Math.max(160, Math.min(340, fbSvgImg.paintedHeight > 0 ? fbSvgImg.paintedHeight + 16 : 220))
            radius: 10
            color: "#fffcf5"
            border.width: 1
            border.color: Qt.rgba(theme.foreground.r, theme.foreground.g, theme.foreground.b, 0.10)

            Image {
                id: fbSvgImg
                anchors.fill: parent
                anchors.margins: 8
                source: root.rawSvg.length > 0 ? ("data:image/svg+xml;utf8," + encodeURIComponent(root.rawSvg)) : ""
                fillMode: Image.PreserveAspectFit
                smooth: true
            }
        }

        ColumnLayout {
            visible: root.rawSvg.length === 0 && root.figureData !== null
            Layout.fillWidth: true
            spacing: 6

            Label {
                visible: Boolean(root.figureData && root.figureData.caption)
                Layout.fillWidth: true
                text: String((root.figureData && root.figureData.caption) || "")
                font.family: backend.readerFontFamily
                font.pixelSize: Math.max(14, backend.readerFontSize - 1)
                font.weight: Font.Bold
                color: theme.foreground
                wrapMode: Text.Wrap
            }
            Label {
                visible: Boolean(root.figureData && root.figureData.reading_note)
                Layout.fillWidth: true
                text: String((root.figureData && root.figureData.reading_note) || "")
                font.family: backend.readerFontFamily
                font.pixelSize: Math.max(13, backend.readerFontSize - 2)
                lineHeight: 1.55
                color: theme.foreground
                wrapMode: Text.Wrap
            }
        }
    }
}
