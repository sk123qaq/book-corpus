#pragma once

#include <QNetworkAccessManager>
#include <QObject>
#include <QProcess>
#include <QString>
#include <QStringList>
#include <QVariantList>
#include <QVariantMap>

class FilePicker;
class SecretStore;

// Owns desktop state, persistent config (atomic QSaveFile), single-process
// Python gateway (`book-corpus serve`), async HTTP control calls, native file
// picker, and Secret Service integration.
class Backend : public QObject {
    Q_OBJECT
    Q_PROPERTY(QString currentWorkspace READ currentWorkspace NOTIFY stateChanged)
    Q_PROPERTY(QStringList recentWorkspaces READ recentWorkspaces NOTIFY stateChanged)
    Q_PROPERTY(QString activeTab READ activeTab WRITE setActiveTab NOTIFY stateChanged)
    Q_PROPERTY(bool sidebarCollapsed READ sidebarCollapsed WRITE setSidebarCollapsed NOTIFY stateChanged)
    Q_PROPERTY(bool gatewayReady READ gatewayReady NOTIFY stateChanged)
    Q_PROPERTY(bool busy READ busy NOTIFY stateChanged)
    Q_PROPERTY(QString statusMessage READ statusMessage NOTIFY stateChanged)
    Q_PROPERTY(QString errorMessage READ errorMessage NOTIFY stateChanged)
    Q_PROPERTY(QString activeWebUrl READ activeWebUrl NOTIFY stateChanged)
    Q_PROPERTY(QVariantMap appUrls READ appUrls NOTIFY stateChanged)
    Q_PROPERTY(QVariantMap overview READ overview NOTIFY overviewChanged)
    Q_PROPERTY(QVariantList dailyIssues READ dailyIssues NOTIFY dailyChanged)
    Q_PROPERTY(QVariantMap selectedIssue READ selectedIssue NOTIFY dailyChanged)
    Q_PROPERTY(int selectedIssueIndex READ selectedIssueIndex WRITE setSelectedIssueIndex NOTIFY dailyChanged)
    Q_PROPERTY(QVariantMap doctor READ doctor NOTIFY doctorChanged)
    Q_PROPERTY(QVariantMap modelSettings READ modelSettings NOTIFY modelChanged)
    Q_PROPERTY(bool hasApiKey READ hasApiKey NOTIFY modelChanged)
    Q_PROPERTY(bool secretStoreAvailable READ secretStoreAvailable CONSTANT)
    Q_PROPERTY(QString defaultNewWorkspace READ defaultNewWorkspace CONSTANT)
    Q_PROPERTY(QString appVersion READ appVersion CONSTANT)
    Q_PROPERTY(bool needsWizard READ needsWizard NOTIFY stateChanged)
    Q_PROPERTY(QString lastToast READ lastToast NOTIFY toastRaised)

public:
    explicit Backend(const QString &configPath = {}, FilePicker *picker = nullptr, QObject *parent = nullptr);
    ~Backend() override;

    void start(const QString &cliWorkspace = {});

    QString currentWorkspace() const { return m_currentWorkspace; }
    QStringList recentWorkspaces() const { return m_recentWorkspaces; }
    QString activeTab() const { return m_activeTab; }
    bool sidebarCollapsed() const { return m_sidebarCollapsed; }
    bool gatewayReady() const { return m_gatewayReady; }
    bool busy() const { return m_busy; }
    QString statusMessage() const { return m_statusMessage; }
    QString errorMessage() const { return m_errorMessage; }
    QString activeWebUrl() const { return m_activeWebUrl; }
    QVariantMap appUrls() const { return m_appUrls; }
    QVariantMap overview() const { return m_overview; }
    QVariantList dailyIssues() const { return m_dailyIssues; }
    QVariantMap selectedIssue() const;
    int selectedIssueIndex() const { return m_selectedIssueIndex; }
    QVariantMap doctor() const { return m_doctor; }
    QVariantMap modelSettings() const { return m_modelSettings; }
    bool hasApiKey() const { return m_hasApiKey; }
    bool secretStoreAvailable() const;
    QString defaultNewWorkspace() const;
    QString appVersion() const;
    bool needsWizard() const;
    QString lastToast() const { return m_lastToast; }

    void setActiveTab(const QString &tab);
    void setSidebarCollapsed(bool collapsed);
    void setSelectedIssueIndex(int index);

    Q_INVOKABLE void switchTab(const QString &tab, const QString &relPath = QStringLiteral("/"));
    Q_INVOKABLE void openBookInReader(const QString &uid, int chapterNum = 0);
    Q_INVOKABLE void navigateToUrl(const QString &rawUrl);
    Q_INVOKABLE void refreshAll();
    Q_INVOKABLE void refreshOverview();
    Q_INVOKABLE void refreshDaily();
    Q_INVOKABLE void refreshDoctor();
    Q_INVOKABLE void refreshModelSettings();
    Q_INVOKABLE void initWorkspace(const QString &path, bool withSample = true);
    Q_INVOKABLE void activateWorkspace(const QString &path);
    Q_INVOKABLE void pickWorkspaceDirectory(const QString &purpose = QStringLiteral("open"));
    Q_INVOKABLE void pickAndImportBooks();
    Q_INVOKABLE void importFiles(const QStringList &paths);
    Q_INVOKABLE void saveModelSettings(const QVariantMap &fields, const QString &apiKey);
    Q_INVOKABLE void probeModel(const QVariantMap &fields, const QString &apiKey);
    Q_INVOKABLE void clearError();
    Q_INVOKABLE void openExternal(const QString &rawUrl);
    Q_INVOKABLE void showToast(const QString &message, bool isError = false);
    Q_INVOKABLE void shutdown();

    // Shared app gateway helpers for domain controllers (Ops/Reading/Search).
    void ensureAppUrl(const QString &key,
                      std::function<void(bool ok, const QString &url, const QString &err)> done);
    void httpJson(const QString &method, const QString &fullUrl, const QVariantMap &body, int timeoutMs,
                  std::function<void(bool ok, int status, const QVariantMap &data)> done);
    void httpText(const QString &method, const QString &fullUrl, int timeoutMs,
                  std::function<void(bool ok, int status, const QString &text)> done);
    QNetworkAccessManager *networkManager() { return &m_net; }
    bool hasValidWorkspace() const;

    // Config helpers used by tests.
    bool loadConfig();
    bool saveConfig() const;
    static QString resolvePythonExecutable();

signals:
    void stateChanged();
    void overviewChanged();
    void dailyChanged();
    void doctorChanged();
    void modelChanged();
    void workspaceChanged(const QString &workspace);
    void openBookRequested(const QString &uid, int chapterNum);
    void appUrlReady(const QString &key, const QString &url);
    void directoryPicked(const QString &purpose, const QString &path);
    void modelProbeFinished(bool ok, const QString &summary);
    void toastRaised(const QString &message, bool isError);

private slots:
    void onGatewayStdout();
    void onGatewayFinished(int exitCode, QProcess::ExitStatus status);
    void onFilesChosen(const QString &requestId, const QStringList &paths);
    void onPickerFailed(const QString &requestId, const QString &message);

private:
    void launchGateway(const QString &workspace);
    void stopGateway();
    void requestJson(const QString &method, const QString &path, const QVariantMap &body,
                     std::function<void(bool ok, int status, const QVariantMap &data)> done);
    void ensureWebApp(const QString &tab, const QString &relPath);
    void pushSecretEnvToGateway();
    void recordWorkspace(const QString &path);
    void emitToast(const QString &msg, bool isError = false);
    QString keyForUrl(const QString &rawUrl) const;
    QString secretSlot() const;

    QString m_configPath;
    FilePicker *m_picker = nullptr;
    SecretStore *m_secrets = nullptr;
    QNetworkAccessManager m_net;
    QProcess m_gateway;
    QByteArray m_stdoutBuf;
    QString m_controlUrl;
    QString m_controlToken;

    QString m_currentWorkspace;
    QStringList m_recentWorkspaces;
    QString m_activeTab = QStringLiteral("home");
    bool m_sidebarCollapsed = false;
    bool m_gatewayReady = false;
    bool m_busy = false;
    bool m_stopping = false;
    QString m_statusMessage = QStringLiteral("正在启动…");
    QString m_errorMessage;
    QString m_activeWebUrl;
    QString m_pendingWebTab;
    QString m_pendingWebPath;
    QVariantMap m_appUrls;
    QVariantMap m_overview;
    QVariantList m_dailyIssues;
    int m_selectedIssueIndex = 0;
    QVariantMap m_doctor;
    QVariantMap m_modelSettings;
    bool m_hasApiKey = false;
    QString m_lastToast;
};
