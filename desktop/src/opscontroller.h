#pragma once

#include <QElapsedTimer>
#include <QHash>
#include <QObject>
#include <QString>
#include <QStringList>
#include <QTimer>
#include <QVariantList>
#include <QVariantMap>

class Backend;

// Native Qt controller covering the full web ops console:
//   - overview: 6-stage pipeline + alerts
//   - import: inbox files + plan review/edit/apply
//   - ledger: catalog/ledger (pending filter + batch confirm/delete), retire (search/drop/dry-run/apply), cold archive
//   - split: ebooks, docs, pdf triage/list/archive (gallery & ja), manual formats
//   - maintain: sync health delta, reconcile, expand, exports, advanced ops, traditional steps
//   - mobile: status + QR SVGs + config + catalog + outbox + progress + inbox + LAN pull
//   - logs: jobs filter + steps + log tail + resolve/cancel/rerun/clean
class OpsController : public QObject {
    Q_OBJECT
    Q_PROPERTY(QString subTab READ subTab WRITE setSubTab NOTIFY stateChanged)
    Q_PROPERTY(QString ledgerSubTab READ ledgerSubTab WRITE setLedgerSubTab NOTIFY stateChanged)
    Q_PROPERTY(QString contentSubTab READ contentSubTab WRITE setContentSubTab NOTIFY stateChanged)
    Q_PROPERTY(QString opsBaseUrl READ opsBaseUrl NOTIFY stateChanged)
    Q_PROPERTY(bool busy READ busy NOTIFY stateChanged)
    Q_PROPERTY(bool statusLoading READ statusLoading NOTIFY statusChanged)
    Q_PROPERTY(QVariantMap statusData READ statusData NOTIFY statusChanged)
    Q_PROPERTY(QVariantList pipelineStages READ pipelineStages NOTIFY statusChanged)
    Q_PROPERTY(QVariantList alerts READ alerts NOTIFY statusChanged)
    Q_PROPERTY(QVariantMap summaryMetrics READ summaryMetrics NOTIFY statusChanged)
    Q_PROPERTY(QString lastActionMessage READ lastActionMessage NOTIFY stateChanged)

    // Pipeline & exception inbox
    Q_PROPERTY(QVariantList pipelineRecent READ pipelineRecent NOTIFY pipelineChanged)
    Q_PROPERTY(QVariantList stagedSplit READ stagedSplit NOTIFY pipelineChanged)
    Q_PROPERTY(QVariantList stagedPdf READ stagedPdf NOTIFY pipelineChanged)
    Q_PROPERTY(int actionNeededCount READ actionNeededCount NOTIFY pipelineChanged)
    Q_PROPERTY(bool pdfSectionExpanded READ pdfSectionExpanded WRITE setPdfSectionExpanded NOTIFY pdfChanged)

    // Import & Inbox
    Q_PROPERTY(QVariantList inboxItems READ inboxItems NOTIFY inboxChanged)
    Q_PROPERTY(QVariantList inboxIgnored READ inboxIgnored NOTIFY inboxChanged)
    Q_PROPERTY(QVariantMap importPlan READ importPlan NOTIFY inboxChanged)

    // Ledger, Retire & Cold archive
    Q_PROPERTY(QString ledgerQuery READ ledgerQuery WRITE setLedgerQuery NOTIFY ledgerChanged)
    Q_PROPERTY(bool ledgerPendingOnly READ ledgerPendingOnly WRITE setLedgerPendingOnly NOTIFY ledgerChanged)
    Q_PROPERTY(int ledgerPage READ ledgerPage WRITE setLedgerPage NOTIFY ledgerChanged)
    Q_PROPERTY(int ledgerTotalCount READ ledgerTotalCount NOTIFY ledgerChanged)
    Q_PROPERTY(int ledgerFilteredCount READ ledgerFilteredCount NOTIFY ledgerChanged)
    Q_PROPERTY(int ledgerTotalPages READ ledgerTotalPages NOTIFY ledgerChanged)
    Q_PROPERTY(QVariantList ledgerPageRows READ ledgerPageRows NOTIFY ledgerChanged)
    Q_PROPERTY(QVariantList retireDrop READ retireDrop NOTIFY retireChanged)
    Q_PROPERTY(QVariantList retireSearchResults READ retireSearchResults NOTIFY retireChanged)
    Q_PROPERTY(QString retireSearchQuery READ retireSearchQuery WRITE setRetireSearchQuery NOTIFY retireChanged)
    Q_PROPERTY(QVariantMap retireDryRun READ retireDryRun NOTIFY retireChanged)
    Q_PROPERTY(QVariantMap coldInfo READ coldInfo NOTIFY maintainChanged)
    Q_PROPERTY(bool coldBusy READ coldBusy NOTIFY maintainChanged)

    // Content production: split / docs / pdf (including archive gallery & ja) / manual
    Q_PROPERTY(QVariantList pendingBooks READ pendingBooks NOTIFY contentChanged)
    Q_PROPERTY(QVariantList pendingEbooks READ pendingEbooks NOTIFY contentChanged)
    Q_PROPERTY(QVariantList pendingDocs READ pendingDocs NOTIFY contentChanged)
    Q_PROPERTY(QVariantList pendingManual READ pendingManual NOTIFY contentChanged)
    Q_PROPERTY(QString splitBatch READ splitBatch WRITE setSplitBatch NOTIFY contentChanged)
    Q_PROPERTY(QVariantList splitBooks READ splitBooks NOTIFY contentChanged)
    Q_PROPERTY(QVariantMap docsReport READ docsReport NOTIFY maintainChanged)
    Q_PROPERTY(QVariantMap pdfQueue READ pdfQueue NOTIFY pdfChanged)
    Q_PROPERTY(QVariantList pdfBooks READ pdfBooks NOTIFY pdfChanged)
    Q_PROPERTY(QVariantList filteredPdfBooks READ filteredPdfBooks NOTIFY pdfChanged)
    Q_PROPERTY(QVariantMap pdfCounts READ pdfCounts NOTIFY pdfChanged)
    Q_PROPERTY(QVariantMap pdfToday READ pdfToday NOTIFY pdfChanged)
    Q_PROPERTY(QVariantMap pdfUntriaged READ pdfUntriaged NOTIFY pdfChanged)
    Q_PROPERTY(QString pdfFilterTag READ pdfFilterTag WRITE setPdfFilterTag NOTIFY pdfChanged)
    Q_PROPERTY(QString pdfFilterProgress READ pdfFilterProgress WRITE setPdfFilterProgress NOTIFY pdfChanged)
    Q_PROPERTY(QString pdfQuery READ pdfQuery WRITE setPdfQuery NOTIFY pdfChanged)
    Q_PROPERTY(QString pdfSort READ pdfSort WRITE setPdfSort NOTIFY pdfChanged)
    Q_PROPERTY(QVariantMap pdfTriageInfo READ pdfTriageInfo NOTIFY pdfChanged)

    // Maintain & settings
    Q_PROPERTY(QVariantMap settings READ settings NOTIFY settingsChanged)

    // Mobile gateway full workspace
    Q_PROPERTY(QVariantMap mobileStatus READ mobileStatus NOTIFY mobileChanged)
    Q_PROPERTY(QVariantList mobileCatalog READ mobileCatalog NOTIFY mobileChanged)
    Q_PROPERTY(QVariantList mobileOutbox READ mobileOutbox NOTIFY mobileChanged)
    Q_PROPERTY(QVariantList mobileProgress READ mobileProgress NOTIFY mobileChanged)
    Q_PROPERTY(QVariantList mobileInbox READ mobileInbox NOTIFY mobileChanged)
    Q_PROPERTY(QVariantMap mobileLanPreview READ mobileLanPreview NOTIFY mobileChanged)
    Q_PROPERTY(QString mobileQuery READ mobileQuery WRITE setMobileQuery NOTIFY mobileChanged)

    // Jobs & logs
    Q_PROPERTY(QVariantList jobs READ jobs NOTIFY jobsChanged)
    Q_PROPERTY(QVariantList filteredJobs READ filteredJobs NOTIFY jobsChanged)
    Q_PROPERTY(QVariantMap jobCounts READ jobCounts NOTIFY jobsChanged)
    Q_PROPERTY(QString jobStateFilter READ jobStateFilter WRITE setJobStateFilter NOTIFY jobsChanged)
    Q_PROPERTY(QString selectedJobId READ selectedJobId NOTIFY jobsChanged)
    Q_PROPERTY(QVariantMap selectedJobDetail READ selectedJobDetail NOTIFY jobsChanged)
    Q_PROPERTY(QVariantList selectedJobSteps READ selectedJobSteps NOTIFY jobsChanged)
    Q_PROPERTY(QString selectedJobLog READ selectedJobLog NOTIFY jobsChanged)
    Q_PROPERTY(int activeJobCount READ activeJobCount NOTIFY jobsChanged)
    Q_PROPERTY(QString activeJobSummary READ activeJobSummary NOTIFY jobsChanged)
    Q_PROPERTY(bool scanningInbox READ scanningInbox NOTIFY jobsChanged)
    Q_PROPERTY(bool importingBooks READ importingBooks NOTIFY jobsChanged)

public:
    explicit OpsController(Backend *backend, QObject *parent = nullptr);

    QString subTab() const { return m_subTab; }
    QString ledgerSubTab() const { return m_ledgerSubTab; }
    QString contentSubTab() const { return m_contentSubTab; }
    QString opsBaseUrl() const { return m_baseUrl; }
    bool busy() const { return m_busy; }
    bool statusLoading() const { return m_statusLoading; }
    QVariantMap statusData() const { return m_statusData; }
    QVariantList pipelineStages() const { return m_pipelineStages; }
    QVariantList alerts() const { return m_alerts; }
    QVariantMap summaryMetrics() const { return m_summaryMetrics; }
    QString lastActionMessage() const { return m_lastActionMessage; }

    QVariantList pipelineRecent() const { return m_pipelineRecent; }
    QVariantList stagedSplit() const { return m_stagedSplit; }
    QVariantList stagedPdf() const { return m_stagedPdf; }
    int actionNeededCount() const { return m_actionNeededCount; }
    bool pdfSectionExpanded() const { return m_pdfSectionExpanded; }

    QVariantList inboxItems() const { return m_inboxItems; }
    QVariantList inboxIgnored() const { return m_inboxIgnored; }
    QVariantMap importPlan() const { return m_importPlan; }

    QString ledgerQuery() const { return m_ledgerQuery; }
    bool ledgerPendingOnly() const { return m_ledgerPendingOnly; }
    int ledgerPage() const { return m_ledgerPage; }
    int ledgerTotalCount() const { return m_ledgerRows.size(); }
    int ledgerFilteredCount() const { return m_filteredLedger.size(); }
    int ledgerTotalPages() const;
    QVariantList ledgerPageRows() const { return m_ledgerPageRows; }
    QVariantList retireDrop() const { return m_retireDrop; }
    QVariantList retireSearchResults() const { return m_retireSearchResults; }
    QString retireSearchQuery() const { return m_retireSearchQuery; }
    QVariantMap retireDryRun() const { return m_retireDryRun; }
    QVariantMap coldInfo() const { return m_coldInfo; }
    bool coldBusy() const { return m_coldBusy; }

    QVariantList pendingBooks() const { return m_pendingBooks; }
    QVariantList pendingEbooks() const { return m_pendingEbooks; }
    QVariantList pendingDocs() const { return m_pendingDocs; }
    QVariantList pendingManual() const { return m_pendingManual; }
    QString splitBatch() const { return m_splitBatch; }
    QVariantList splitBooks() const { return m_splitBooks; }
    QVariantMap docsReport() const { return m_docsReport; }
    QVariantMap pdfQueue() const { return m_pdfQueue; }
    QVariantList pdfBooks() const { return m_pdfBooks; }
    QVariantList filteredPdfBooks() const { return m_filteredPdfBooks; }
    QVariantMap pdfCounts() const { return m_pdfCounts; }
    QVariantMap pdfToday() const { return m_pdfToday; }
    QVariantMap pdfUntriaged() const { return m_pdfUntriaged; }
    QString pdfFilterTag() const { return m_pdfFilterTag; }
    QString pdfFilterProgress() const { return m_pdfFilterProgress; }
    QString pdfQuery() const { return m_pdfQuery; }
    QString pdfSort() const { return m_pdfSort; }
    QVariantMap pdfTriageInfo() const { return m_pdfTriageInfo; }

    QVariantMap settings() const { return m_settings; }

    QVariantMap mobileStatus() const { return m_mobileStatus; }
    QVariantList mobileCatalog() const { return m_mobileCatalog; }
    QVariantList mobileOutbox() const { return m_mobileOutbox; }
    QVariantList mobileProgress() const { return m_mobileProgress; }
    QVariantList mobileInbox() const { return m_mobileInbox; }
    QVariantMap mobileLanPreview() const { return m_mobileLanPreview; }
    QString mobileQuery() const { return m_mobileQuery; }

    QVariantList jobs() const { return m_jobs; }
    QVariantList filteredJobs() const { return m_filteredJobs; }
    QVariantMap jobCounts() const { return m_jobCounts; }
    QString jobStateFilter() const { return m_jobStateFilter; }
    QString selectedJobId() const { return m_selectedJobId; }
    QVariantMap selectedJobDetail() const { return m_selectedJobDetail; }
    QVariantList selectedJobSteps() const { return m_selectedJobSteps; }
    QString selectedJobLog() const { return m_selectedJobLog; }
    int activeJobCount() const { return m_activeJobCount; }
    QString activeJobSummary() const { return m_activeJobSummary; }
    bool scanningInbox() const { return m_scanningInbox; }
    bool importingBooks() const { return m_importingBooks; }

    void setSubTab(const QString &tab);
    void setLedgerSubTab(const QString &sub);
    void setContentSubTab(const QString &sub);
    void setPdfSectionExpanded(bool expanded);
    void setLedgerQuery(const QString &query);
    void setLedgerPendingOnly(bool pendingOnly);
    void setLedgerPage(int page);
    void setRetireSearchQuery(const QString &query);
    void setSplitBatch(const QString &batch);
    void setPdfFilterTag(const QString &tag);
    void setPdfFilterProgress(const QString &progress);
    void setPdfQuery(const QString &query);
    void setPdfSort(const QString &sort);
    void setMobileQuery(const QString &query);
    void setJobStateFilter(const QString &state);

    Q_INVOKABLE void openSection(const QString &tab, const QString &sub = {});
    Q_INVOKABLE void activate();
    Q_INVOKABLE void refreshAll();
    Q_INVOKABLE void refreshStatus(bool force = false);
    Q_INVOKABLE void refreshPipeline();
    Q_INVOKABLE void refreshStaged();
    Q_INVOKABLE void refreshInbox();
    Q_INVOKABLE void refreshLedger();
    Q_INVOKABLE void refreshRetire();
    Q_INVOKABLE void refreshCold();
    Q_INVOKABLE void refreshContent();
    Q_INVOKABLE void refreshSplitBooks(const QString &batch = {});
    Q_INVOKABLE void refreshDocsReport(const QString &jobId = {});
    Q_INVOKABLE void refreshPdf();
    Q_INVOKABLE void refreshJobs();
    Q_INVOKABLE void refreshSettings();
    Q_INVOKABLE void refreshMaintain(bool force = false);
    Q_INVOKABLE void refreshMobile(bool force = false);
    Q_INVOKABLE void refreshMobileCatalog(const QString &query = {});

    // Import & plan
    Q_INVOKABLE void scanInbox();
    Q_INVOKABLE void saveImportPlan(const QString &jobId, const QVariantList &items);
    Q_INVOKABLE void applyImportDraft(const QString &jobId, const QVariantList &items);
    Q_INVOKABLE void applyLatestImport();
    Q_INVOKABLE void applyImportPlan(const QString &planPath);

    // Ledger / Retire / Cold
    Q_INVOKABLE void ensureLedgerLoaded();
    Q_INVOKABLE QVariantList searchBooksForReplace(const QString &query) const;
    Q_INVOKABLE void saveLedgerRow(const QVariantMap &row);
    Q_INVOKABLE void confirmLedgerRows(const QStringList &uids);
    Q_INVOKABLE void searchRetire(const QString &query);
    Q_INVOKABLE void runDeleteDry(const QString &uid, const QString &reason = QStringLiteral("移出流程"));
    Q_INVOKABLE void runDeleteApply(const QString &uid, const QString &reason, const QString &planHash,
                                    const QString &confirmUid, bool confirmed);
    Q_INVOKABLE void clearRetireDryRun();
    Q_INVOKABLE void reconcileCold();

    // Content production
    Q_INVOKABLE void runSplit(const QStringList &uids, bool replace = false, const QString &batch = {},
                              const QString &only = {});
    Q_INVOKABLE void recheckSplit(const QString &batch, const QString &uid);
    Q_INVOKABLE void inspectSplit(const QString &batch, const QString &uid);
    Q_INVOKABLE void acceptSplit(const QString &batch, const QString &uid, const QString &reason);
    Q_INVOKABLE void runDocs(const QStringList &uids = {});
    Q_INVOKABLE void fetchPdfTriageInfo(const QString &uid);
    Q_INVOKABLE void triagePdf(const QString &uid);
    Q_INVOKABLE void triagePdfBatch(const QStringList &uids = {});
    Q_INVOKABLE void settlePdf(const QVariantList &items);
    Q_INVOKABLE void settleAndRunPdf(const QString &uid, const QString &route);
    Q_INVOKABLE void confirmPdf(const QString &uid, const QString &route, const QString &reason);
    Q_INVOKABLE void runPdf(const QStringList &uids, bool force = false, bool replace = false);
    Q_INVOKABLE void acceptPdf(const QString &batch, const QString &uid, const QString &reason);
    Q_INVOKABLE void rescanManual();

    // Maintain & exports
    Q_INVOKABLE void saveSetting(const QString &key, bool value);
    Q_INVOKABLE void runMaintain(const QString &action);
    Q_INVOKABLE void runMaintainSteps(const QStringList &steps);
    Q_INVOKABLE void runSyncReconcile(const QStringList &steps = {});
    Q_INVOKABLE void runSyncExpand(const QStringList &uids = {});
    Q_INVOKABLE void runMaintainAdvanced(const QString &action);
    Q_INVOKABLE void runDocsCheck();
    Q_INVOKABLE void openExportFile(const QString &relpath);
    Q_INVOKABLE QString apiFileUrl(const QString &relpath) const;

    // Mobile gateway
    Q_INVOKABLE void mobileAction(const QString &action);
    Q_INVOKABLE void mobileUpdateConfig(const QVariantMap &cfg);
    Q_INVOKABLE void mobileStartSearch();
    Q_INVOKABLE void mobileEnqueue(const QStringList &uids, bool includeCache = true);
    Q_INVOKABLE void mobileRemoveOutbox(const QStringList &ticketIds);
    Q_INVOKABLE void mobileClearOutbox();
    Q_INVOKABLE void mobileLanPull(const QString &action, const QString &url, const QString &code,
                                   bool includeBook = true);
    Q_INVOKABLE void mobileInboxToImport(const QString &itemId);
    Q_INVOKABLE void copyText(const QString &text);

    // Jobs
    Q_INVOKABLE void selectJob(const QString &jobId);
    Q_INVOKABLE void cancelJob(const QString &jobId);
    Q_INVOKABLE void rerunJob(const QString &jobId);
    Q_INVOKABLE void resolveJob(const QString &jobId, const QString &resolution, const QString &note = {});
    Q_INVOKABLE void cleanJobs();

    // Generic escape hatch
    Q_INVOKABLE void callApi(const QString &method, const QString &route, const QVariantMap &body = {});

    // Pure helpers exposed for unit tests
    static QVariantMap buildPipelineFromStatus(const QVariantMap &payload);
    static QVariantMap partitionPendingBooks(const QVariantList &pending);
    static QVariantList filterPdfList(const QVariantList &books, const QString &tag, const QString &progress,
                                      const QString &query, const QString &sortKey);
    static int computeActionNeededCount(const QVariantList &stagedSplit, const QVariantList &stagedPdf,
                                        const QVariantMap &pdfCounts, const QVariantList &pendingManual);

    friend class DesktopTests;

signals:
    void stateChanged();
    void statusChanged();
    void pipelineChanged();
    void inboxChanged();
    void ledgerChanged();
    void retireChanged();
    void contentChanged();
    void pdfChanged();
    void jobsChanged();
    void settingsChanged();
    void maintainChanged();
    void mobileChanged();
    void retireDryRunReady();
    void apiResponded(const QString &route, bool ok, const QVariantMap &data);

private:
    void resetState();
    void withBase(std::function<void(const QString &baseUrl)> fn);
    void rebuildLedgerSlice();
    void rebuildPendingPartitions();
    void rebuildFilteredPdf();
    void rebuildFilteredJobs();
    void recomputeActionNeeded();
    void updateJobDerivedState();
    void ensurePolling(int graceTicks = 0);
    void onPollTick();
    void processJobsSnapshot(const QVariantList &jobsList, bool fromPoller);
    void pollDeleteDryJob(const QString &jobId, int attemptsLeft);

    Backend *m_backend = nullptr;
    QString m_baseUrl;
    bool m_ensuringBase = false;
    QList<std::function<void(const QString &baseUrl)>> m_baseWaiters;
    QElapsedTimer m_statusFetchedAt;
    QElapsedTimer m_mobileFetchedAt;
    QString m_subTab = QStringLiteral("pipeline");
    QString m_ledgerSubTab = QStringLiteral("ledger");
    QString m_contentSubTab = QStringLiteral("pdf");
    bool m_pdfSectionExpanded = false;
    bool m_busy = false;
    bool m_statusLoading = false;
    bool m_coldBusy = false;
    QString m_lastActionMessage;

    QVariantList m_pipelineRecent;
    QVariantList m_stagedSplit;
    QVariantList m_stagedPdf;
    int m_actionNeededCount = 0;

    QTimer m_pollTimer;
    bool m_pollInFlight = false;
    int m_pollGraceTicks = 0;
    bool m_hasJobSnapshot = false;
    QHash<QString, QString> m_knownJobStates;
    QString m_pendingAutoRunPdfJobId;
    QString m_pendingAutoRunPdfUid;

    int m_activeJobCount = 0;
    QString m_activeJobSummary;
    bool m_scanningInbox = false;
    bool m_importingBooks = false;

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
    bool m_ledgerPendingOnly = false;
    int m_ledgerPage = 0;

    QVariantList m_retireDrop;
    QVariantList m_retireSearchResults;
    QString m_retireSearchQuery;
    QVariantMap m_retireDryRun;
    QVariantMap m_coldInfo;

    QVariantList m_pendingBooks;
    QVariantList m_pendingEbooks;
    QVariantList m_pendingDocs;
    QVariantList m_pendingManual;
    QString m_splitBatch;
    QVariantList m_splitBooks;
    QVariantMap m_docsReport;

    QVariantMap m_pdfQueue;
    QVariantList m_pdfBooks;
    QVariantList m_filteredPdfBooks;
    QVariantMap m_pdfCounts;
    QVariantMap m_pdfToday;
    QVariantMap m_pdfUntriaged;
    QString m_pdfFilterTag = QStringLiteral("all");
    QString m_pdfFilterProgress = QStringLiteral("all");
    QString m_pdfQuery;
    QString m_pdfSort = QStringLiteral("pages");
    QVariantMap m_pdfTriageInfo;

    QVariantMap m_settings;

    QVariantMap m_mobileStatus;
    QVariantList m_mobileCatalog;
    QVariantList m_mobileOutbox;
    QVariantList m_mobileProgress;
    QVariantList m_mobileInbox;
    QVariantMap m_mobileLanPreview;
    QString m_mobileQuery;

    QVariantList m_jobs;
    QVariantList m_filteredJobs;
    QVariantMap m_jobCounts;
    QString m_jobStateFilter;
    QString m_selectedJobId;
    QVariantMap m_selectedJobDetail;
    QVariantList m_selectedJobSteps;
    QString m_selectedJobLog;
};
