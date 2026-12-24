#pragma once

#include <QObject>
#include <QString>
#include <QVariantList>
#include <QVariantMap>

class Backend;

// Native Qt controller for all 65 ops HTTP JSON APIs:
//   - Overview & 6-stage pipeline (PR #74)
//   - Inbox & import scan/plan/apply
//   - Ledger search/filter/pagination/edit/confirm/delete
//   - Jobs list, live log tail, cancel/rerun/clean
//   - Maintenance, cold-storage reconcile, docs report, settings, mobile gateway
class OpsController : public QObject {
    Q_OBJECT
    Q_PROPERTY(QString subTab READ subTab WRITE setSubTab NOTIFY stateChanged)
    Q_PROPERTY(bool webFallback READ webFallback WRITE setWebFallback NOTIFY stateChanged)
    Q_PROPERTY(QString opsBaseUrl READ opsBaseUrl NOTIFY stateChanged)
    Q_PROPERTY(bool busy READ busy NOTIFY stateChanged)
    Q_PROPERTY(bool statusLoading READ statusLoading NOTIFY statusChanged)
    Q_PROPERTY(QVariantMap statusData READ statusData NOTIFY statusChanged)
    Q_PROPERTY(QVariantList pipelineStages READ pipelineStages NOTIFY statusChanged)
    Q_PROPERTY(QVariantList alerts READ alerts NOTIFY statusChanged)
    Q_PROPERTY(QVariantMap summaryMetrics READ summaryMetrics NOTIFY statusChanged)
    Q_PROPERTY(QVariantList inboxItems READ inboxItems NOTIFY inboxChanged)
    Q_PROPERTY(QVariantList inboxIgnored READ inboxIgnored NOTIFY inboxChanged)
    Q_PROPERTY(QVariantMap importPlan READ importPlan NOTIFY inboxChanged)
    Q_PROPERTY(QString ledgerQuery READ ledgerQuery WRITE setLedgerQuery NOTIFY ledgerChanged)
    Q_PROPERTY(int ledgerPage READ ledgerPage WRITE setLedgerPage NOTIFY ledgerChanged)
    Q_PROPERTY(int ledgerTotalCount READ ledgerTotalCount NOTIFY ledgerChanged)
    Q_PROPERTY(int ledgerFilteredCount READ ledgerFilteredCount NOTIFY ledgerChanged)
    Q_PROPERTY(int ledgerTotalPages READ ledgerTotalPages NOTIFY ledgerChanged)
    Q_PROPERTY(QVariantList ledgerPageRows READ ledgerPageRows NOTIFY ledgerChanged)
    Q_PROPERTY(QVariantList jobs READ jobs NOTIFY jobsChanged)
    Q_PROPERTY(QString selectedJobId READ selectedJobId NOTIFY jobsChanged)
    Q_PROPERTY(QString selectedJobLog READ selectedJobLog NOTIFY jobsChanged)
    Q_PROPERTY(QVariantMap settings READ settings NOTIFY settingsChanged)
    Q_PROPERTY(QVariantMap coldInfo READ coldInfo NOTIFY maintainChanged)
    Q_PROPERTY(QVariantMap docsReport READ docsReport NOTIFY maintainChanged)
    Q_PROPERTY(QVariantMap mobileStatus READ mobileStatus NOTIFY mobileChanged)
    Q_PROPERTY(QVariantList pendingBooks READ pendingBooks NOTIFY maintainChanged)
    Q_PROPERTY(QString lastActionMessage READ lastActionMessage NOTIFY stateChanged)

public:
    explicit OpsController(Backend *backend, QObject *parent = nullptr);

    QString subTab() const { return m_subTab; }
    bool webFallback() const { return m_webFallback; }
    QString opsBaseUrl() const { return m_baseUrl; }
    bool busy() const { return m_busy; }
    bool statusLoading() const { return m_statusLoading; }
    QVariantMap statusData() const { return m_statusData; }
    QVariantList pipelineStages() const { return m_pipelineStages; }
    QVariantList alerts() const { return m_alerts; }
    QVariantMap summaryMetrics() const { return m_summaryMetrics; }
    QVariantList inboxItems() const { return m_inboxItems; }
    QVariantList inboxIgnored() const { return m_inboxIgnored; }
    QVariantMap importPlan() const { return m_importPlan; }
    QString ledgerQuery() const { return m_ledgerQuery; }
    int ledgerPage() const { return m_ledgerPage; }
    int ledgerTotalCount() const { return m_ledgerRows.size(); }
    int ledgerFilteredCount() const { return m_filteredLedger.size(); }
    int ledgerTotalPages() const;
    QVariantList ledgerPageRows() const { return m_ledgerPageRows; }
    QVariantList jobs() const { return m_jobs; }
    QString selectedJobId() const { return m_selectedJobId; }
    QString selectedJobLog() const { return m_selectedJobLog; }
    QVariantMap settings() const { return m_settings; }
    QVariantMap coldInfo() const { return m_coldInfo; }
    QVariantMap docsReport() const { return m_docsReport; }
    QVariantMap mobileStatus() const { return m_mobileStatus; }
    QVariantList pendingBooks() const { return m_pendingBooks; }
    QString lastActionMessage() const { return m_lastActionMessage; }

    void setSubTab(const QString &tab);
    void setWebFallback(bool fallback);
    void setLedgerQuery(const QString &query);
    void setLedgerPage(int page);

    Q_INVOKABLE void activate();
    Q_INVOKABLE void refreshAll();
    Q_INVOKABLE void refreshStatus();
    Q_INVOKABLE void refreshInbox();
    Q_INVOKABLE void refreshLedger();
    Q_INVOKABLE void refreshJobs();
    Q_INVOKABLE void refreshSettings();
    Q_INVOKABLE void refreshMaintain();
    Q_INVOKABLE void refreshMobile();

    Q_INVOKABLE void selectJob(const QString &jobId);
    Q_INVOKABLE void cancelJob(const QString &jobId);
    Q_INVOKABLE void rerunJob(const QString &jobId);
    Q_INVOKABLE void cleanJobs();

    Q_INVOKABLE void scanInbox();
    Q_INVOKABLE void applyLatestImport();
    Q_INVOKABLE void saveLedgerRow(const QVariantMap &row);
    Q_INVOKABLE void confirmLedgerRows(const QStringList &uids);
    Q_INVOKABLE void deleteLedgerRows(const QStringList &uids);

    Q_INVOKABLE void saveSetting(const QString &key, bool value);
    Q_INVOKABLE void runMaintain(const QString &action);
    Q_INVOKABLE void runDocsCheck();
    Q_INVOKABLE void reconcileCold();
    Q_INVOKABLE void mobileAction(const QString &action);
    Q_INVOKABLE void copyText(const QString &text);

    // Exposes all 65 ops API routes uniformly.
    Q_INVOKABLE void callApi(const QString &method, const QString &route, const QVariantMap &body = {});

    // Pure pipeline builder exposed for unit tests.
    static QVariantMap buildPipelineFromStatus(const QVariantMap &payload);

signals:
    void stateChanged();
    void statusChanged();
    void inboxChanged();
    void ledgerChanged();
    void jobsChanged();
    void settingsChanged();
    void maintainChanged();
    void mobileChanged();
    void apiResponded(const QString &route, bool ok, const QVariantMap &data);

private:
    void resetState();
    void withBase(std::function<void(const QString &baseUrl)> fn);
    void rebuildLedgerSlice();

    Backend *m_backend = nullptr;
    QString m_baseUrl;
    QString m_subTab = QStringLiteral("overview");
    bool m_webFallback = false;
    bool m_busy = false;
    bool m_statusLoading = false;
    QString m_lastActionMessage;

    QVariantMap m_statusData;
    QVariantList m_pipelineStages;
    QVariantList m_alerts;
    QVariantMap m_summaryMetrics;

    QVariantList m_inboxItems;
    QVariantList m_inboxIgnored;
    QVariantMap m_importPlan;

    QVariantList m_ledgerRows;
    QVariantList m_filteredLedger;
    QVariantList m_ledgerPageRows;
    QString m_ledgerQuery;
    int m_ledgerPage = 0;

    QVariantList m_jobs;
    QString m_selectedJobId;
    QString m_selectedJobLog;

    QVariantMap m_settings;
    QVariantMap m_coldInfo;
    QVariantMap m_docsReport;
    QVariantMap m_mobileStatus;
    QVariantList m_pendingBooks;
};
