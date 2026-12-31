#include "backend.h"

#include "filepicker.h"
#include "portalfilepicker.h"
#include "secretstore.h"

#include <QClipboard>
#include <QCoreApplication>
#include <QDesktopServices>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QFontDatabase>
#include <QGuiApplication>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QProcessEnvironment>
#include <QSaveFile>
#include <QStandardPaths>
#include <QUrl>
#include <QUuid>
#include <functional>

namespace {

bool s_webEngineAvailable = false;

QString defaultConfigPath() {
    const QString cfgBase = QStandardPaths::writableLocation(QStandardPaths::ConfigLocation);
    return cfgBase + QStringLiteral("/book-corpus/desktop.json");
}

QString normalizeLocalPath(const QString &raw) {
    QString s = raw.trimmed();
    if (s.startsWith(QLatin1String("file://")))
        s = QUrl(s).toLocalFile();
    if (s.startsWith(QLatin1String("~/")))
        s = QDir::homePath() + s.mid(1);
    return QDir::cleanPath(QFileInfo(s).absoluteFilePath());
}

bool isValidWorkspace(const QString &path) {
    return !path.isEmpty() && QFileInfo::exists(path + QStringLiteral("/books.toml"));
}

QString findRepoRoot() {
    // Development runs sit at <repo>/desktop/build/book-corpus-desktop.
    const QString appDir = QCoreApplication::applicationDirPath();
    QDir dir(appDir);
    for (int i = 0; i < 4; ++i) {
        if (QFileInfo::exists(dir.filePath(QStringLiteral("pyproject.toml")))
            && QFileInfo::exists(dir.filePath(QStringLiteral("src/bookcorpus/desktop_gateway.py")))) {
            return dir.absolutePath();
        }
        if (!dir.cdUp())
            break;
    }
    return {};
}

QString findInstalledAppBase() {
    const QString prefixBase =
        QDir::cleanPath(QCoreApplication::applicationDirPath() + QStringLiteral("/../lib/book-corpus"));
    for (const QString &base : {prefixBase, QStringLiteral("/usr/lib/book-corpus"),
                                QStringLiteral("/opt/book-corpus")}) {
        if (QFileInfo::exists(base + QStringLiteral("/apps"))
            && QFileInfo::exists(base + QStringLiteral("/src/bookcorpus"))) {
            return base;
        }
    }
    return {};
}

QString firstInstalledFont(const QStringList &candidates, const QStringList &installed) {
    for (const QString &cand : candidates) {
        if (installed.contains(cand, Qt::CaseInsensitive))
            return cand;
    }
    return {};
}

QVariantList detectChineseFontOptions() {
    const QStringList installed = QFontDatabase::families();
    QVariantList out;
    struct FontSpec {
        const char *label;
        QStringList candidates;
    };
    const QList<FontSpec> specs{
        {"宋体", {QStringLiteral("Noto Serif CJK SC"), QStringLiteral("Source Han Serif SC"),
                  QStringLiteral("Songti SC"), QStringLiteral("AR PL UMing CN")}},
        {"黑体", {QStringLiteral("Noto Sans CJK SC"), QStringLiteral("Source Han Sans SC"),
                  QStringLiteral("WenQuanYi Micro Hei"), QStringLiteral("PingFang SC")}},
        {"楷体", {QStringLiteral("LXGW WenKai"), QStringLiteral("LXGW WenKai Screen"),
                  QStringLiteral("Kaiti SC"), QStringLiteral("AR PL UKai CN"),
                  QStringLiteral("FZKai-Z03")}},
        {"等宽", {QStringLiteral("Noto Sans Mono CJK SC"), QStringLiteral("Sarasa Mono SC"),
                  QStringLiteral("WenQuanYi Zen Hei Mono")}},
    };
    for (const auto &spec : specs) {
        const QString hit = firstInstalledFont(spec.candidates, installed);
        if (!hit.isEmpty()) {
            out.append(QVariantMap{
                {QStringLiteral("label"), QString::fromUtf8(spec.label)},
                {QStringLiteral("family"), hit},
            });
        }
    }
    if (out.isEmpty()) {
        out.append(QVariantMap{
            {QStringLiteral("label"), QStringLiteral("默认")},
            {QStringLiteral("family"), QString()},
        });
    }
    return out;
}

QString normalizeLineHeightMode(const QString &raw) {
    const QString m = raw.trimmed().toLower();
    if (m == QLatin1String("compact") || m == QLatin1String("relaxed"))
        return m;
    return QStringLiteral("normal");
}

int normalizeReaderMeasure(int raw) {
    if (raw <= 620)
        return 600;
    if (raw >= 740)
        return 780;
    return 680;
}

QString normalizePaperTheme(const QString &raw) {
    const QString t = raw.trimmed().toLower();
    if (t == QLatin1String("warm") || t == QLatin1String("cold") || t == QLatin1String("night"))
        return t;
    return QStringLiteral("auto");
}

QString normalizeEffort(const QString &raw) {
    const QString e = raw.trimmed().toLower();
    if (e == QLatin1String("medium") || e == QLatin1String("high"))
        return e;
    return QStringLiteral("low");
}

QString normalizeReaderZhView(const QString &raw) {
    const QString v = raw.trimmed().toLower();
    if (v == QLatin1String("bilingual") || v == QLatin1String("orig"))
        return v;
    return QStringLiteral("zh");
}

} // namespace

Backend::Backend(const QString &configPath, FilePicker *picker, QObject *parent)
    : QObject(parent),
      m_configPath(configPath.isEmpty() ? defaultConfigPath() : configPath),
      m_picker(picker ? picker : new PortalFilePicker(this)),
      m_secrets(new SecretStore(this)) {
    connect(&m_gateway, &QProcess::readyReadStandardOutput, this, &Backend::onGatewayStdout);
    connect(&m_gateway, &QProcess::finished, this, &Backend::onGatewayFinished);
    connect(&m_gateway, &QProcess::errorOccurred, this, [this](QProcess::ProcessError err) {
        if (m_stopping)
            return;
        m_gatewayReady = false;
        m_busy = false;
        m_errorMessage = QStringLiteral("后端网关进程异常（错误码 %1）：%2").arg(int(err)).arg(m_gateway.errorString());
        m_statusMessage = QStringLiteral("后端不可用");
        emit stateChanged();
    });
    connect(m_picker, &FilePicker::filesChosen, this, &Backend::onFilesChosen);
    connect(m_picker, &FilePicker::failed, this, &Backend::onPickerFailed);
    m_readerFontOptions = detectChineseFontOptions();
    m_readerFontFamily = m_readerFontOptions.first().toMap().value(QStringLiteral("family")).toString();
    loadConfig();
    if (m_readerFontFamily.isEmpty())
        m_readerFontFamily = m_readerFontOptions.first().toMap().value(QStringLiteral("family")).toString();
    m_hasApiKey = m_secrets->hasSecret(secretSlot());
}

Backend::~Backend() {
    stopGateway();
}

QString Backend::appVersion() const {
    return QStringLiteral(BC_APP_VERSION);
}

QString Backend::defaultNewWorkspace() const {
    const QString docs = QStandardPaths::writableLocation(QStandardPaths::DocumentsLocation);
    return (docs.isEmpty() ? QDir::homePath() : docs) + QStringLiteral("/我的书库");
}

bool Backend::secretStoreAvailable() const {
    return m_secrets->available();
}

bool Backend::needsWizard() const {
    return !isValidWorkspace(m_currentWorkspace);
}

bool Backend::hasValidWorkspace() const {
    return isValidWorkspace(m_currentWorkspace);
}

void Backend::showToast(const QString &message, bool isError) {
    emitToast(message, isError);
}

void Backend::notifyLibraryDataChanged() {
    emit libraryDataChanged();
    if (m_gatewayReady && hasValidWorkspace())
        refreshOverview();
}

void Backend::setWebEngineAvailable(bool available) {
    s_webEngineAvailable = available;
}

bool Backend::webEngineAvailable() const {
    return s_webEngineAvailable;
}

double Backend::readerLineHeight() const {
    if (m_readerLineHeightMode == QLatin1String("compact"))
        return 1.60;
    if (m_readerLineHeightMode == QLatin1String("relaxed"))
        return 2.10;
    return 1.85;
}

void Backend::setReaderFontFamily(const QString &family) {
    const QString clean = family.trimmed();
    QString resolved;
    for (const QVariant &v : m_readerFontOptions) {
        const QString f = v.toMap().value(QStringLiteral("family")).toString();
        if (f.compare(clean, Qt::CaseInsensitive) == 0) {
            resolved = f;
            break;
        }
    }
    if (resolved.isEmpty() && !m_readerFontOptions.isEmpty())
        resolved = m_readerFontOptions.first().toMap().value(QStringLiteral("family")).toString();
    if (m_readerFontFamily == resolved)
        return;
    m_readerFontFamily = resolved;
    saveConfig();
    emit readerPrefsChanged();
}

void Backend::setReaderFontSize(int size) {
    const int clamped = qBound(13, size, 24);
    if (m_readerFontSize == clamped)
        return;
    m_readerFontSize = clamped;
    saveConfig();
    emit readerPrefsChanged();
}

void Backend::setReaderLineHeightMode(const QString &mode) {
    const QString norm = normalizeLineHeightMode(mode);
    if (m_readerLineHeightMode == norm)
        return;
    m_readerLineHeightMode = norm;
    saveConfig();
    emit readerPrefsChanged();
}

void Backend::setReaderMeasure(int measure) {
    const int norm = normalizeReaderMeasure(measure);
    if (m_readerMeasure == norm)
        return;
    m_readerMeasure = norm;
    saveConfig();
    emit readerPrefsChanged();
}

void Backend::setReaderPaperTheme(const QString &paperTheme) {
    const QString norm = normalizePaperTheme(paperTheme);
    if (m_readerPaperTheme == norm)
        return;
    m_readerPaperTheme = norm;
    saveConfig();
    emit readerPrefsChanged();
}

void Backend::setReaderInlineMarks(bool enabled) {
    if (m_readerInlineMarks == enabled)
        return;
    m_readerInlineMarks = enabled;
    saveConfig();
    emit readerPrefsChanged();
}

void Backend::setReaderEffort(const QString &effort) {
    const QString norm = normalizeEffort(effort);
    if (m_readerEffort == norm)
        return;
    m_readerEffort = norm;
    saveConfig();
    emit readerPrefsChanged();
}

void Backend::setReaderModel(const QString &model) {
    const QString clean = model.trimmed();
    if (m_readerModel == clean)
        return;
    m_readerModel = clean;
    saveConfig();
    emit readerPrefsChanged();
}

void Backend::setReaderZhView(const QString &mode) {
    const QString norm = normalizeReaderZhView(mode);
    if (m_readerZhView == norm)
        return;
    m_readerZhView = norm;
    saveConfig();
    emit readerZhViewChanged();
}

QString Backend::readerProfileOverride(const QString &uid) const {
    return m_readerProfileOverrides.value(uid.trimmed()).toString().trimmed();
}

void Backend::setReaderProfileOverride(const QString &uid, const QString &readType) {
    const QString k = uid.trimmed();
    if (k.isEmpty())
        return;
    const QString v = readType.trimmed();
    const QString cur = m_readerProfileOverrides.value(k).toString();
    if (v.isEmpty()) {
        if (!m_readerProfileOverrides.contains(k))
            return;
        m_readerProfileOverrides.remove(k);
    } else {
        if (cur == v)
            return;
        m_readerProfileOverrides.insert(k, v);
    }
    saveConfig();
    emit readerPrefsChanged();
}

void Backend::stepReaderFontSize(int delta) {
    setReaderFontSize(m_readerFontSize + delta);
}

void Backend::copyText(const QString &text) {
    if (text.isEmpty())
        return;
    if (auto *cb = QGuiApplication::clipboard()) {
        cb->setText(text);
        emitToast(QStringLiteral("已复制到剪贴板"));
    }
}

void Backend::resetReaderPrefs() {
    const QString defaultFamily = m_readerFontOptions.isEmpty()
                                      ? QString()
                                      : m_readerFontOptions.first().toMap().value(QStringLiteral("family")).toString();
    bool changed = false;
    if (m_readerFontFamily != defaultFamily) {
        m_readerFontFamily = defaultFamily;
        changed = true;
    }
    if (m_readerFontSize != 16) {
        m_readerFontSize = 16;
        changed = true;
    }
    if (m_readerLineHeightMode != QLatin1String("normal")) {
        m_readerLineHeightMode = QStringLiteral("normal");
        changed = true;
    }
    if (m_readerMeasure != 680) {
        m_readerMeasure = 680;
        changed = true;
    }
    if (changed) {
        saveConfig();
        emit readerPrefsChanged();
    }
}

void Backend::openBookInReader(const QString &uid, int chapterNum, const QVariantMap &arrival) {
    const QString cleanUid = uid.trimmed();
    if (cleanUid.isEmpty())
        return;
    m_activeTab = QStringLiteral("reading");
    emit stateChanged();
    emit openBookRequested(cleanUid, chapterNum, arrival);
}

void Backend::ensureAppUrl(const QString &key,
                           std::function<void(bool, const QString &, const QString &)> done) {
    if (!isValidWorkspace(m_currentWorkspace)) {
        if (done)
            done(false, {}, QStringLiteral("请先初始化或打开书库工作区"));
        return;
    }
    if (!m_gatewayReady) {
        if (done)
            done(false, {}, QStringLiteral("后端网关尚未就绪"));
        return;
    }
    const QString cached = m_appUrls.value(key).toString();
    if (m_startedApps.contains(key) && !cached.isEmpty()) {
        if (done)
            done(true, cached, {});
        return;
    }
    if (m_ensuringApps.contains(key)) {
        if (done)
            m_ensuringApps[key].append(std::move(done));
        return;
    }
    auto &waiters = m_ensuringApps[key];
    if (done)
        waiters.append(std::move(done));
    requestJson(QStringLiteral("POST"), QStringLiteral("/_desktop/ensure/") + key, {},
                [this, key](bool ok, int, const QVariantMap &data) {
                    const auto callbacks = m_ensuringApps.take(key);
                    if (!ok) {
                        const QString err = data.value(QStringLiteral("error")).toString();
                        const QString msg = err.isEmpty() ? QStringLiteral("启动模块失败") : err;
                        for (const auto &cb : callbacks) {
                            if (cb)
                                cb(false, {}, msg);
                        }
                        return;
                    }
                    const QString url = data.value(QStringLiteral("url")).toString();
                    m_startedApps.insert(key);
                    m_appUrls.insert(key, url);
                    emit appUrlReady(key, url);
                    for (const auto &cb : callbacks) {
                        if (cb)
                            cb(true, url, {});
                    }
                });
}

void Backend::httpJson(const QString &method, const QString &fullUrl, const QVariantMap &body, int timeoutMs,
                       std::function<void(bool, int, const QVariantMap &)> done) {
    QNetworkRequest req{QUrl(fullUrl)};
    req.setHeader(QNetworkRequest::ContentTypeHeader, QStringLiteral("application/json"));
    req.setRawHeader("Accept", "application/json");
    if (timeoutMs > 0)
        req.setTransferTimeout(timeoutMs);

    QNetworkReply *reply = nullptr;
    if (method == QLatin1String("GET")) {
        reply = m_net.get(req);
    } else if (method == QLatin1String("DELETE")) {
        reply = m_net.deleteResource(req);
    } else if (method == QLatin1String("PUT")) {
        reply = m_net.put(req, QJsonDocument::fromVariant(body).toJson(QJsonDocument::Compact));
    } else {
        reply = m_net.post(req, QJsonDocument::fromVariant(body).toJson(QJsonDocument::Compact));
    }
    connect(reply, &QNetworkReply::finished, this, [reply, done = std::move(done)] {
        reply->deleteLater();
        const int status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
        const QByteArray raw = reply->isOpen() ? reply->readAll() : QByteArray{};
        const QJsonDocument doc = QJsonDocument::fromJson(raw);
        QVariantMap map;
        if (doc.isObject()) {
            map = doc.object().toVariantMap();
        } else if (doc.isArray()) {
            map.insert(QStringLiteral("items"), doc.array().toVariantList());
        }
        const bool ok = (reply->error() == QNetworkReply::NoError && status >= 200 && status < 300);
        if (!ok && !map.contains(QStringLiteral("error")))
            map.insert(QStringLiteral("error"), reply->errorString());
        if (done)
            done(ok, status, map);
    });
}

void Backend::httpText(const QString &method, const QString &fullUrl, int timeoutMs,
                       std::function<void(bool, int, const QString &)> done) {
    QNetworkRequest req{QUrl(fullUrl)};
    if (timeoutMs > 0)
        req.setTransferTimeout(timeoutMs);
    QNetworkReply *reply = (method == QLatin1String("POST")) ? m_net.post(req, QByteArray{}) : m_net.get(req);
    connect(reply, &QNetworkReply::finished, this, [reply, done = std::move(done)] {
        reply->deleteLater();
        const int status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
        const QString text = reply->isOpen() ? QString::fromUtf8(reply->readAll()) : QString{};
        const bool ok = (reply->error() == QNetworkReply::NoError && status >= 200 && status < 300);
        if (done)
            done(ok, status, ok ? text : (text.isEmpty() ? reply->errorString() : text));
    });
}

QString Backend::secretSlot() const {
    return QStringLiteral("model_api_key");
}

QVariantMap Backend::selectedIssue() const {
    if (m_selectedIssueIndex >= 0 && m_selectedIssueIndex < m_dailyIssues.size())
        return m_dailyIssues.at(m_selectedIssueIndex).toMap();
    return {};
}

bool Backend::loadConfig() {
    QFile file(m_configPath);
    if (!file.open(QIODevice::ReadOnly))
        return false;
    const QJsonDocument doc = QJsonDocument::fromJson(file.readAll());
    if (!doc.isObject())
        return false;
    const QJsonObject obj = doc.object();
    m_currentWorkspace = obj.value(QStringLiteral("currentWorkspace")).toString();
    m_sidebarCollapsed = obj.value(QStringLiteral("sidebarCollapsed")).toBool(false);
    if (obj.contains(QStringLiteral("readerFontSize")))
        m_readerFontSize = qBound(13, obj.value(QStringLiteral("readerFontSize")).toInt(16), 24);
    if (obj.contains(QStringLiteral("readerLineHeightMode")))
        m_readerLineHeightMode = normalizeLineHeightMode(obj.value(QStringLiteral("readerLineHeightMode")).toString());
    if (obj.contains(QStringLiteral("readerMeasure")))
        m_readerMeasure = normalizeReaderMeasure(obj.value(QStringLiteral("readerMeasure")).toInt(680));
    if (obj.contains(QStringLiteral("readerPaperTheme")))
        m_readerPaperTheme = normalizePaperTheme(obj.value(QStringLiteral("readerPaperTheme")).toString());
    if (obj.contains(QStringLiteral("readerInlineMarks")))
        m_readerInlineMarks = obj.value(QStringLiteral("readerInlineMarks")).toBool(true);
    if (obj.contains(QStringLiteral("readerEffort")))
        m_readerEffort = normalizeEffort(obj.value(QStringLiteral("readerEffort")).toString());
    if (obj.contains(QStringLiteral("readerModel")))
        m_readerModel = obj.value(QStringLiteral("readerModel")).toString().trimmed();
    if (obj.contains(QStringLiteral("readerZhView")))
        m_readerZhView = normalizeReaderZhView(obj.value(QStringLiteral("readerZhView")).toString());
    if (obj.contains(QStringLiteral("readerProfileOverrides")))
        m_readerProfileOverrides = obj.value(QStringLiteral("readerProfileOverrides")).toObject().toVariantMap();
    if (obj.contains(QStringLiteral("readerFontFamily"))) {
        const QString savedFamily = obj.value(QStringLiteral("readerFontFamily")).toString().trimmed();
        for (const QVariant &v : m_readerFontOptions) {
            const QString f = v.toMap().value(QStringLiteral("family")).toString();
            if (!savedFamily.isEmpty() && f.compare(savedFamily, Qt::CaseInsensitive) == 0) {
                m_readerFontFamily = f;
                break;
            }
        }
    }
    m_recentWorkspaces.clear();
    for (const QJsonValue &v : obj.value(QStringLiteral("recentWorkspaces")).toArray()) {
        const QString p = v.toString();
        if (!p.isEmpty() && !m_recentWorkspaces.contains(p))
            m_recentWorkspaces.append(p);
    }
    return true;
}

bool Backend::saveConfig() const {
    const QFileInfo fi(m_configPath);
    QDir().mkpath(fi.absolutePath());
    QSaveFile out(m_configPath);
    out.setDirectWriteFallback(false);
    if (!out.open(QIODevice::WriteOnly | QIODevice::Truncate))
        return false;
    QJsonObject obj;
    obj.insert(QStringLiteral("currentWorkspace"), m_currentWorkspace);
    obj.insert(QStringLiteral("sidebarCollapsed"), m_sidebarCollapsed);
    obj.insert(QStringLiteral("readerFontFamily"), m_readerFontFamily);
    obj.insert(QStringLiteral("readerFontSize"), m_readerFontSize);
    obj.insert(QStringLiteral("readerLineHeightMode"), m_readerLineHeightMode);
    obj.insert(QStringLiteral("readerMeasure"), m_readerMeasure);
    obj.insert(QStringLiteral("readerPaperTheme"), m_readerPaperTheme);
    obj.insert(QStringLiteral("readerInlineMarks"), m_readerInlineMarks);
    obj.insert(QStringLiteral("readerEffort"), m_readerEffort);
    obj.insert(QStringLiteral("readerModel"), m_readerModel);
    obj.insert(QStringLiteral("readerZhView"), m_readerZhView);
    obj.insert(QStringLiteral("readerProfileOverrides"), QJsonObject::fromVariantMap(m_readerProfileOverrides));
    QJsonArray rec;
    for (int i = 0; i < m_recentWorkspaces.size() && i < 8; ++i)
        rec.append(m_recentWorkspaces.at(i));
    obj.insert(QStringLiteral("recentWorkspaces"), rec);
    out.write(QJsonDocument(obj).toJson(QJsonDocument::Indented));
    return out.commit();
}

void Backend::recordWorkspace(const QString &path) {
    const QString clean = normalizeLocalPath(path);
    m_currentWorkspace = clean;
    m_recentWorkspaces.removeAll(clean);
    m_recentWorkspaces.prepend(clean);
    while (m_recentWorkspaces.size() > 8)
        m_recentWorkspaces.removeLast();
    saveConfig();
}

QString Backend::resolvePythonExecutable() {
    const QString overridePy = qEnvironmentVariable("BOOK_CORPUS_PYTHON").trimmed();
    if (!overridePy.isEmpty() && QFileInfo::exists(overridePy))
        return overridePy;
    const QString repo = findRepoRoot();
    if (!repo.isEmpty()) {
        const QString venvPy = repo + QStringLiteral("/.venv/bin/python");
        if (QFileInfo::exists(venvPy))
            return venvPy;
    }
    const QString installedBase = findInstalledAppBase();
    if (!installedBase.isEmpty()) {
        const QString baseVenvPy = installedBase + QStringLiteral("/venv/bin/python");
        if (QFileInfo::exists(baseVenvPy))
            return baseVenvPy;
    }
    for (const QString &cand : {
             QStringLiteral("/usr/lib/book-corpus/venv/bin/python"),
             QStringLiteral("/opt/book-corpus/venv/bin/python"),
         }) {
        if (QFileInfo::exists(cand))
            return cand;
    }
    const QString sysPy = QStandardPaths::findExecutable(QStringLiteral("python3"));
    return sysPy.isEmpty() ? QStringLiteral("python3") : sysPy;
}

void Backend::start(const QString &cliWorkspace) {
    if (!cliWorkspace.isEmpty()) {
        const QString clean = normalizeLocalPath(cliWorkspace);
        if (isValidWorkspace(clean))
            recordWorkspace(clean);
    } else if (m_currentWorkspace.isEmpty()) {
        // Convenience for existing local operators: auto-detect ~/书库 if valid.
        const QString homeLib = QDir::homePath() + QStringLiteral("/书库");
        if (isValidWorkspace(homeLib))
            recordWorkspace(homeLib);
    }
    launchGateway(isValidWorkspace(m_currentWorkspace) ? m_currentWorkspace : QString());
}

void Backend::launchGateway(const QString &workspace) {
    stopGateway();
    m_stopping = false;
    m_gatewayReady = false;
    m_controlUrl.clear();
    m_stdoutBuf.clear();
    m_appUrls.clear();
    m_startedApps.clear();
    m_ensuringApps.clear();
    m_activeWebUrl.clear();
    m_errorMessage.clear();
    m_controlToken = QUuid::createUuid().toString(QUuid::Id128);
    m_statusMessage = workspace.isEmpty() ? QStringLiteral("等待初始化工作区…") : QStringLiteral("正在连接书库…");
    emit stateChanged();

    QProcessEnvironment env = QProcessEnvironment::systemEnvironment();
    env.insert(QStringLiteral("PYTHONUNBUFFERED"), QStringLiteral("1"));
    env.insert(QStringLiteral("PYTHONUTF8"), QStringLiteral("1"));
    env.insert(QStringLiteral("BOOK_CORPUS_CONTROL_TOKEN"), m_controlToken);

    const QString repo = findRepoRoot();
    if (!repo.isEmpty()) {
        env.insert(QStringLiteral("PYTHONPATH"), repo + QStringLiteral("/src"));
        env.insert(QStringLiteral("BOOK_CORPUS_APP_DIR"), repo + QStringLiteral("/apps"));
    } else {
        const QString installedBase = findInstalledAppBase();
        if (!installedBase.isEmpty()) {
            env.insert(QStringLiteral("BOOK_CORPUS_APP_DIR"), installedBase + QStringLiteral("/apps"));
            env.insert(QStringLiteral("PYTHONPATH"), installedBase + QStringLiteral("/src"));
        }
    }

    const QString savedKey = m_secrets->loadSecret(secretSlot());
    m_hasApiKey = !savedKey.isEmpty();
    if (!savedKey.isEmpty()) {
        env.insert(QStringLiteral("BOOKS_MODEL_API_KEY"), savedKey);
        env.insert(QStringLiteral("READING_MODEL_API_KEY"), savedKey);
    }
    if (!workspace.isEmpty())
        env.insert(QStringLiteral("BOOKS_ROOT"), workspace);

    QStringList args{QStringLiteral("-m"), QStringLiteral("bookcorpus"), QStringLiteral("serve")};
    if (!workspace.isEmpty())
        args << QStringLiteral("--root") << workspace;

    m_gateway.setProcessEnvironment(env);
    m_gateway.setProcessChannelMode(QProcess::SeparateChannels);
    m_gateway.start(resolvePythonExecutable(), args);
    m_gateway.closeWriteChannel();
}

void Backend::stopGateway() {
    if (m_gateway.state() == QProcess::NotRunning)
        return;
    m_stopping = true;
    m_gateway.terminate();
    if (!m_gateway.waitForFinished(1800)) {
        m_gateway.kill();
        m_gateway.waitForFinished(800);
    }
}

void Backend::shutdown() {
    stopGateway();
}

void Backend::onGatewayStdout() {
    m_stdoutBuf.append(m_gateway.readAllStandardOutput());
    while (true) {
        const int nl = m_stdoutBuf.indexOf('\n');
        if (nl < 0)
            break;
        const QByteArray line = m_stdoutBuf.left(nl).trimmed();
        m_stdoutBuf.remove(0, nl + 1);
        if (line.isEmpty())
            continue;
        const QJsonDocument doc = QJsonDocument::fromJson(line);
        if (!doc.isObject())
            continue;
        const QJsonObject obj = doc.object();
        if (obj.value(QStringLiteral("event")).toString() == QLatin1String("ready")) {
            m_controlUrl = obj.value(QStringLiteral("control_url")).toString();
            m_appUrls = obj.value(QStringLiteral("urls")).toObject().toVariantMap();
            m_startedApps.clear();
            for (const QJsonValue &v : obj.value(QStringLiteral("started")).toArray()) {
                const QString k = v.toString();
                if (!k.isEmpty())
                    m_startedApps.insert(k);
            }
            m_gatewayReady = true;
            m_statusMessage = isValidWorkspace(m_currentWorkspace) ? QStringLiteral("就绪")
                                                                   : QStringLiteral("请先创建或打开书库");
            emit stateChanged();
            if (isValidWorkspace(m_currentWorkspace)) {
                if (m_activeTab == QLatin1String("home"))
                    refreshOverview();
                else if (m_activeTab == QLatin1String("daily"))
                    refreshDaily();
                if (!m_pendingWebTab.isEmpty()) {
                    const QString t = m_pendingWebTab;
                    const QString p = m_pendingWebPath;
                    m_pendingWebTab.clear();
                    m_pendingWebPath.clear();
                    ensureWebApp(t, p);
                }
            } else {
                refreshDoctor();
            }
        }
    }
}

void Backend::onGatewayFinished(int exitCode, QProcess::ExitStatus status) {
    if (m_stopping)
        return;
    m_gatewayReady = false;
    m_busy = false;
    m_startedApps.clear();
    m_ensuringApps.clear();
    const QString stderrText = QString::fromUtf8(m_gateway.readAllStandardError()).trimmed();
    m_errorMessage = QStringLiteral("后端网关已退出（code=%1, status=%2）%3")
                         .arg(exitCode)
                         .arg(int(status))
                         .arg(stderrText.isEmpty() ? QString() : QStringLiteral("：") + stderrText.right(320));
    m_statusMessage = QStringLiteral("后端已停止");
    emit stateChanged();
}

void Backend::requestJson(const QString &method, const QString &path, const QVariantMap &body,
                          std::function<void(bool, int, const QVariantMap &)> done) {
    if (!m_gatewayReady || m_controlUrl.isEmpty()) {
        if (done)
            done(false, 0, {{QStringLiteral("error"), QStringLiteral("后端尚未就绪")}});
        return;
    }
    QNetworkRequest req(QUrl(m_controlUrl + path));
    req.setHeader(QNetworkRequest::ContentTypeHeader, QStringLiteral("application/json"));
    req.setRawHeader("Accept", "application/json");
    if (!m_controlToken.isEmpty())
        req.setRawHeader("X-BC-Token", m_controlToken.toUtf8());

    QNetworkReply *reply = nullptr;
    if (method == QLatin1String("GET")) {
        reply = m_net.get(req);
    } else {
        const QByteArray payload = QJsonDocument::fromVariant(body).toJson(QJsonDocument::Compact);
        reply = m_net.post(req, payload);
    }
    connect(reply, &QNetworkReply::finished, this, [reply, done = std::move(done)] {
        reply->deleteLater();
        const int status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
        const QByteArray raw = reply->isOpen() ? reply->readAll() : QByteArray{};
        const QJsonDocument doc = QJsonDocument::fromJson(raw);
        QVariantMap map = doc.isObject() ? doc.object().toVariantMap() : QVariantMap{};
        const bool ok = (reply->error() == QNetworkReply::NoError && status >= 200 && status < 300);
        if (!ok && !map.contains(QStringLiteral("error")))
            map.insert(QStringLiteral("error"), reply->errorString());
        if (done)
            done(ok, status, map);
    });
}

void Backend::setActiveTab(const QString &tab) {
    if (m_activeTab == tab)
        return;
    m_activeTab = tab;
    emit stateChanged();
}

void Backend::setSidebarCollapsed(bool collapsed) {
    if (m_sidebarCollapsed == collapsed)
        return;
    m_sidebarCollapsed = collapsed;
    saveConfig();
    emit stateChanged();
}

void Backend::setSelectedIssueIndex(int index) {
    if (index < 0 || index >= m_dailyIssues.size() || index == m_selectedIssueIndex)
        return;
    m_selectedIssueIndex = index;
    emit dailyChanged();
}

void Backend::switchTab(const QString &tab, const QString &relPath) {
    const QString cleanTab = tab.trimmed();
    m_activeTab = cleanTab;
    m_errorMessage.clear();
    emit stateChanged();

    if (cleanTab == QLatin1String("home")) {
        refreshOverview();
        return;
    }
    if (cleanTab == QLatin1String("daily")) {
        refreshDaily();
        return;
    }
    if (cleanTab == QLatin1String("search") || cleanTab == QLatin1String("reading")
        || cleanTab == QLatin1String("ops") || cleanTab == QLatin1String("mobile")) {
        if (!isValidWorkspace(m_currentWorkspace))
            return;
        if (!m_gatewayReady) {
            m_pendingWebTab = cleanTab;
            m_pendingWebPath = relPath;
            return;
        }
        // Native tabs lazily call Backend::ensureAppUrl() on activation; avoid duplicate ensureWebApp storms.
        return;
    }
}

void Backend::ensureWebApp(const QString &tab, const QString &relPath) {
    m_busy = true;
    m_statusMessage = QStringLiteral("正在准备 %1…").arg(tab);
    emit stateChanged();
    requestJson(QStringLiteral("POST"), QStringLiteral("/_desktop/ensure/") + tab, {},
                [this, tab, relPath](bool ok, int, const QVariantMap &data) {
                    m_busy = false;
                    if (!ok) {
                        m_errorMessage = data.value(QStringLiteral("error")).toString();
                        m_statusMessage = QStringLiteral("模块启动失败");
                        emitToast(m_errorMessage, true);
                        emit stateChanged();
                        return;
                    }
                    const QString base = data.value(QStringLiteral("url")).toString();
                    const QString rel = relPath.startsWith('/') ? relPath : QStringLiteral("/") + relPath;
                    if (m_activeTab == tab)
                        m_activeWebUrl = base + rel;
                    m_startedApps.insert(tab);
                    m_appUrls.insert(tab, base);
                    m_statusMessage = QStringLiteral("就绪");
                    emit stateChanged();
                });
}

QString Backend::keyForUrl(const QString &rawUrl) const {
    const QUrl target(rawUrl);
    if (!target.isValid())
        return {};
    const QString host = target.host().toLower();
    if (host != QLatin1String("127.0.0.1") && host != QLatin1String("localhost"))
        return {};
    for (auto it = m_appUrls.cbegin(); it != m_appUrls.cend(); ++it) {
        const QUrl base(it.value().toString());
        if (base.port() == target.port() && target.port() > 0)
            return it.key();
    }
    return {};
}

void Backend::navigateToUrl(const QString &rawUrl) {
    const QUrl target(rawUrl);
    if (!target.isValid())
        return;
    const QString key = keyForUrl(rawUrl);
    if (!key.isEmpty()) {
        QString rel = target.path().isEmpty() ? QStringLiteral("/") : target.path();
        if (target.hasQuery())
            rel += QStringLiteral("?") + target.query();
        if (target.hasFragment())
            rel += QStringLiteral("#") + target.fragment();
        switchTab(key, rel);
        return;
    }
    if (target.scheme() == QLatin1String("http") || target.scheme() == QLatin1String("https"))
        QDesktopServices::openUrl(target);
}

void Backend::refreshAll() {
    refreshOverview();
    refreshDaily();
    refreshModelSettings();
    refreshDoctor();
}

void Backend::refreshOverview() {
    if (!m_gatewayReady || !isValidWorkspace(m_currentWorkspace))
        return;
    requestJson(QStringLiteral("GET"), QStringLiteral("/_desktop/overview"), {},
                [this](bool ok, int, const QVariantMap &data) {
                    if (!ok) {
                        emitToast(data.value(QStringLiteral("error")).toString(), true);
                        return;
                    }
                    m_overview = data;
                    emit overviewChanged();
                });
}

void Backend::refreshDaily() {
    if (!m_gatewayReady || !isValidWorkspace(m_currentWorkspace))
        return;
    requestJson(QStringLiteral("GET"), QStringLiteral("/_desktop/daily"), {},
                [this](bool ok, int, const QVariantMap &data) {
                    if (!ok) {
                        emitToast(data.value(QStringLiteral("error")).toString(), true);
                        return;
                    }
                    m_dailyIssues = data.value(QStringLiteral("issues")).toList();
                    if (m_selectedIssueIndex >= m_dailyIssues.size())
                        m_selectedIssueIndex = 0;
                    emit dailyChanged();
                });
}

void Backend::refreshDoctor() {
    if (!m_gatewayReady)
        return;
    const QString query = m_currentWorkspace.isEmpty()
                              ? QString()
                              : QStringLiteral("?root=") + QString::fromUtf8(QUrl::toPercentEncoding(m_currentWorkspace));
    requestJson(QStringLiteral("GET"), QStringLiteral("/_desktop/doctor") + query, {},
                [this](bool ok, int, const QVariantMap &data) {
                    if (ok) {
                        m_doctor = data;
                        emit doctorChanged();
                    }
                });
}

void Backend::refreshModelSettings() {
    if (!m_gatewayReady || !isValidWorkspace(m_currentWorkspace))
        return;
    requestJson(QStringLiteral("GET"), QStringLiteral("/_desktop/model"), {},
                [this](bool ok, int, const QVariantMap &data) {
                    if (ok) {
                        m_modelSettings = data;
                        m_hasApiKey = m_secrets->hasSecret(secretSlot());
                        emit modelChanged();
                    }
                });
}

void Backend::initWorkspace(const QString &path, bool withSample) {
    const QString clean = normalizeLocalPath(path);
    if (clean.isEmpty()) {
        emitToast(QStringLiteral("请先选择有效的目录路径"), true);
        return;
    }
    m_busy = true;
    m_statusMessage = QStringLiteral("正在初始化书库…");
    emit stateChanged();
    requestJson(QStringLiteral("POST"), QStringLiteral("/_desktop/init"),
                {{QStringLiteral("root"), clean}, {QStringLiteral("with_sample"), withSample}},
                [this, clean](bool ok, int, const QVariantMap &data) {
                    m_busy = false;
                    if (!ok) {
                        m_errorMessage = data.value(QStringLiteral("error")).toString();
                        emitToast(m_errorMessage, true);
                        emit stateChanged();
                        return;
                    }
                    emitToast(QStringLiteral("书库初始化完成"));
                    activateWorkspace(clean);
                });
}

void Backend::activateWorkspace(const QString &path) {
    const QString clean = normalizeLocalPath(path);
    if (!isValidWorkspace(clean)) {
        emitToast(QStringLiteral("该目录缺少 books.toml，不是有效的书库工作区"), true);
        return;
    }
    recordWorkspace(clean);
    m_activeTab = QStringLiteral("home");
    emit workspaceChanged(clean);
    launchGateway(clean);
}

void Backend::pickWorkspaceDirectory(const QString &purpose) {
    m_picker->pickDirectory(QStringLiteral("选择书库工作区目录"), QStringLiteral("dir:") + purpose);
}

void Backend::pickAndImportBooks() {
    if (!isValidWorkspace(m_currentWorkspace)) {
        emitToast(QStringLiteral("请先初始化或打开书库工作区"), true);
        return;
    }
    m_picker->pickBooks(QStringLiteral("选择要导入的电子书或文档"),
                        {QStringLiteral("epub"), QStringLiteral("pdf"), QStringLiteral("mobi"), QStringLiteral("azw3"),
                         QStringLiteral("txt"), QStringLiteral("md"), QStringLiteral("docx"), QStringLiteral("xlsx"),
                         QStringLiteral("pptx")},
                        QStringLiteral("import"));
}

void Backend::onFilesChosen(const QString &requestId, const QStringList &paths) {
    if (paths.isEmpty())
        return;
    if (requestId.startsWith(QLatin1String("dir:"))) {
        emit directoryPicked(requestId.mid(4), paths.first());
        return;
    }
    if (requestId == QLatin1String("import"))
        importFiles(paths);
}

void Backend::onPickerFailed(const QString &, const QString &message) {
    emitToast(message, true);
}

void Backend::importFiles(const QStringList &paths) {
    if (paths.isEmpty() || !isValidWorkspace(m_currentWorkspace))
        return;
    QStringList cleanPaths;
    for (const QString &p : paths) {
        const QString n = normalizeLocalPath(p);
        if (!n.isEmpty())
            cleanPaths.append(n);
    }
    if (cleanPaths.isEmpty())
        return;
    m_busy = true;
    m_statusMessage = QStringLiteral("正在投递 %1 个文件到收件箱…").arg(cleanPaths.size());
    emit stateChanged();
    requestJson(QStringLiteral("POST"), QStringLiteral("/_desktop/drop-inbox"),
                {{QStringLiteral("files"), cleanPaths}}, [this](bool ok, int, const QVariantMap &data) {
                    m_busy = false;
                    m_statusMessage = QStringLiteral("就绪");
                    if (!ok) {
                        emitToast(data.value(QStringLiteral("error")).toString(), true);
                        emit stateChanged();
                        return;
                    }
                    const int accepted = data.value(QStringLiteral("accepted")).toList().size();
                    const int rejected = data.value(QStringLiteral("rejected")).toList().size();
                    if (accepted > 0) {
                        emitToast(rejected > 0
                                      ? QStringLiteral("已投递 %1 本并开始自动识别（跳过 %2 个）").arg(accepted).arg(rejected)
                                      : QStringLiteral("已投递 %1 本，正在自动识别书名与分类…").arg(accepted));
                        switchTab(QStringLiteral("ops"));
                        emit booksImportedToInbox(accepted);
                    } else {
                        emitToast(rejected > 0
                                      ? QStringLiteral("未导入新文件（跳过 %1 个）").arg(rejected)
                                      : QStringLiteral("未导入新文件"),
                                  true);
                        emit stateChanged();
                    }
                });
}

void Backend::pushSecretEnvToGateway() {
    const QString key = m_secrets->loadSecret(secretSlot());
    QVariantMap envMap;
    envMap.insert(QStringLiteral("BOOKS_MODEL_API_KEY"), key);
    envMap.insert(QStringLiteral("READING_MODEL_API_KEY"), key);
    requestJson(QStringLiteral("POST"), QStringLiteral("/_desktop/env"), {{QStringLiteral("env"), envMap}}, {});
}

void Backend::saveModelSettings(const QVariantMap &fields, const QString &apiKey) {
    if (!isValidWorkspace(m_currentWorkspace)) {
        emitToast(QStringLiteral("请先激活工作区"), true);
        return;
    }
    if (!apiKey.trimmed().isEmpty()) {
        QString err;
        if (!m_secrets->saveSecret(secretSlot(), apiKey.trimmed(), &err)) {
            emitToast(QStringLiteral("密钥未能写入系统密钥环：%1").arg(err), true);
            return;
        }
        m_hasApiKey = true;
        pushSecretEnvToGateway();
    }
    QVariantMap safeFields = fields;
    safeFields.remove(QStringLiteral("api_key"));
    requestJson(QStringLiteral("POST"), QStringLiteral("/_desktop/model"), safeFields,
                [this](bool ok, int, const QVariantMap &data) {
                    if (!ok) {
                        emitToast(data.value(QStringLiteral("error")).toString(), true);
                        return;
                    }
                    emitToast(QStringLiteral("模型设置已保存"));
                    refreshModelSettings();
                    refreshDoctor();
                });
}

void Backend::probeModel(const QVariantMap &fields, const QString &apiKey) {
    QVariantMap payload = fields;
    const QString key = apiKey.trimmed().isEmpty() ? m_secrets->loadSecret(secretSlot()) : apiKey.trimmed();
    if (!key.isEmpty())
        payload.insert(QStringLiteral("api_key"), key);
    requestJson(QStringLiteral("POST"), QStringLiteral("/_desktop/model/probe"), payload,
                [this](bool ok, int, const QVariantMap &data) {
                    const bool probeOk = ok && data.value(QStringLiteral("ok")).toBool();
                    const QString summary = probeOk ? QStringLiteral("连通成功（%1 ms）")
                                                          .arg(data.value(QStringLiteral("ms")).toInt())
                                                    : data.value(QStringLiteral("error")).toString();
                    emit modelProbeFinished(probeOk, summary.isEmpty() ? QStringLiteral("连接失败") : summary);
                });
}

void Backend::clearError() {
    m_errorMessage.clear();
    emit stateChanged();
}

void Backend::openExternal(const QString &rawUrl) {
    const QUrl u(rawUrl);
    if (u.isValid() && (u.scheme() == QLatin1String("http") || u.scheme() == QLatin1String("https")))
        QDesktopServices::openUrl(u);
}

void Backend::emitToast(const QString &msg, bool isError) {
    m_lastToast = msg;
    emit toastRaised(msg, isError);
}
