#include "opscontroller.h"

#include "backend.h"

#include <QClipboard>
#include <QDesktopServices>
#include <QGuiApplication>
#include <QRegularExpression>
#include <QSet>
#include <QTimer>
#include <QUrl>
#include <algorithm>
#include <cmath>

namespace {

constexpr int kLedgerPageSize = 100;

QVariantMap makeStage(const QString &key, const QString &stepNo, const QString &name, const QString &targetTab,
                      const QString &state, const QString &word, const QString &metric, const QString &unit) {
    return {
        {QStringLiteral("key"), key},
        {QStringLiteral("stepNo"), stepNo},
        {QStringLiteral("name"), name},
        {QStringLiteral("targetTab"), targetTab},
        {QStringLiteral("state"), state},
        {QStringLiteral("word"), word},
        {QStringLiteral("metric"), metric},
        {QStringLiteral("unit"), unit},
    };
}

bool isEbookFormat(const QString &fmt) {
    static const QRegularExpression re(QStringLiteral("^(epub|mobi|azw3|azw)$"),
                                       QRegularExpression::CaseInsensitiveOption);
    return re.match(fmt.trimmed()).hasMatch();
}

bool isDocFormat(const QString &fmt) {
    static const QRegularExpression re(QStringLiteral("^(txt|md|docx|xlsx|xls|pptx)$"),
                                       QRegularExpression::CaseInsensitiveOption);
    return re.match(fmt.trimmed()).hasMatch();
}

bool isPdfFormat(const QString &fmt) {
    return fmt.trimmed().compare(QLatin1String("pdf"), Qt::CaseInsensitive) == 0;
}

bool isActiveJobState(const QString &state) {
    return state == QLatin1String("queued") || state == QLatin1String("running")
           || state == QLatin1String("cancelling");
}

bool isWriteJobKind(const QString &kind) {
    return kind == QLatin1String("import.apply") || kind == QLatin1String("split.run")
           || kind == QLatin1String("docs.run") || kind == QLatin1String("pdf.run")
           || kind == QLatin1String("manual.rescan") || kind == QLatin1String("delete.apply")
           || kind == QLatin1String("sync.fts") || kind == QLatin1String("sync.reconcile")
           || kind == QLatin1String("maintain");
}

bool isLibraryMutatingJobKind(const QString &kind) {
    return kind == QLatin1String("import.apply") || kind == QLatin1String("split.run")
           || kind == QLatin1String("docs.run") || kind == QLatin1String("pdf.run")
           || kind == QLatin1String("manual.rescan") || kind == QLatin1String("delete.apply")
           || kind == QLatin1String("sync.fts");
}

QString activeJobLabelFor(const QString &kind, const QString &title) {
    if (kind == QLatin1String("import.scan"))
        return QStringLiteral("正在识别收件箱");
    if (kind == QLatin1String("import.apply"))
        return QStringLiteral("正在入库");
    if (kind == QLatin1String("split.run"))
        return QStringLiteral("正在拆章");
    if (kind == QLatin1String("docs.run"))
        return QStringLiteral("正在转换文档");
    if (kind == QLatin1String("pdf.triage"))
        return QStringLiteral("正在预检 PDF");
    if (kind == QLatin1String("pdf.confirm"))
        return QStringLiteral("正在保存 PDF 处置");
    if (kind == QLatin1String("pdf.run"))
        return QStringLiteral("正在转换 PDF");
    if (kind == QLatin1String("sync.reconcile"))
        return QStringLiteral("正在同步索引");
    if (kind == QLatin1String("sync.expand"))
        return QStringLiteral("正在扩展索引");
    if (kind == QLatin1String("sync.fts"))
        return QStringLiteral("正在重建检索");
    if (kind == QLatin1String("manual.rescan"))
        return QStringLiteral("正在重扫格式");
    if (kind == QLatin1String("delete.apply"))
        return QStringLiteral("正在移出书籍");
    if (kind == QLatin1String("maintain"))
        return QStringLiteral("正在维护");
    if (!title.trimmed().isEmpty())
        return title.trimmed();
    return QStringLiteral("正在处理");
}

} // namespace

OpsController::OpsController(Backend *backend, QObject *parent) : QObject(parent), m_backend(backend) {
    connect(m_backend, &Backend::workspaceChanged, this, &OpsController::resetState);
    connect(m_backend, &Backend::booksImportedToInbox, this, [this](int) {
        m_subTab = QStringLiteral("pipeline");
        emit stateChanged();
        refreshInbox();
        scanInbox();
    });
    m_pollTimer.setInterval(1500);
    connect(&m_pollTimer, &QTimer::timeout, this, &OpsController::onPollTick);
}

void OpsController::resetState() {
    m_pollTimer.stop();
    m_pollInFlight = false;
    m_pollGraceTicks = 0;
    m_hasJobSnapshot = false;
    m_knownJobStates.clear();
    m_pendingAutoRunPdfJobId.clear();
    m_pendingAutoRunPdfUid.clear();
    m_activeJobCount = 0;
    m_activeJobSummary.clear();
    m_scanningInbox = false;
    m_importingBooks = false;
    m_baseUrl.clear();
    m_ensuringBase = false;
    m_baseWaiters.clear();
    m_statusLoading = false;
    m_statusFetchedAt.invalidate();
    m_mobileFetchedAt.invalidate();
    m_pdfSectionExpanded = false;
    m_pipelineRecent.clear();
    m_stagedSplit.clear();
    m_stagedPdf.clear();
    m_actionNeededCount = 0;
    m_statusData.clear();
    m_pipelineStages.clear();
    m_alerts.clear();
    m_summaryMetrics.clear();
    m_inboxItems.clear();
    m_inboxIgnored.clear();
    m_importPlan.clear();
    m_ledgerRows.clear();
    m_filteredLedger.clear();
    m_ledgerPageRows.clear();
    m_ledgerPage = 0;
    m_retireDrop.clear();
    m_retireSearchResults.clear();
    m_retireDryRun.clear();
    m_coldInfo.clear();
    m_coldBusy = false;
    m_pendingBooks.clear();
    m_pendingEbooks.clear();
    m_pendingDocs.clear();
    m_pendingManual.clear();
    m_splitBatch.clear();
    m_splitBooks.clear();
    m_docsReport.clear();
    m_pdfQueue.clear();
    m_pdfBooks.clear();
    m_filteredPdfBooks.clear();
    m_pdfCounts.clear();
    m_pdfToday.clear();
    m_pdfUntriaged.clear();
    m_pdfTriageInfo.clear();
    m_settings.clear();
    m_mobileStatus.clear();
    m_mobileCatalog.clear();
    m_mobileOutbox.clear();
    m_mobileProgress.clear();
    m_mobileInbox.clear();
    m_mobileLanPreview.clear();
    m_jobs.clear();
    m_filteredJobs.clear();
    m_jobCounts.clear();
    m_selectedJobId.clear();
    m_selectedJobDetail.clear();
    m_selectedJobSteps.clear();
    m_selectedJobLog.clear();
    emit statusChanged();
    emit pipelineChanged();
    emit inboxChanged();
    emit ledgerChanged();
    emit retireChanged();
    emit contentChanged();
    emit pdfChanged();
    emit jobsChanged();
    emit settingsChanged();
    emit maintainChanged();
    emit mobileChanged();
    emit stateChanged();
}

int OpsController::ledgerTotalPages() const {
    if (m_filteredLedger.isEmpty())
        return 1;
    return (m_filteredLedger.size() + kLedgerPageSize - 1) / kLedgerPageSize;
}

void OpsController::openSection(const QString &tab, const QString &sub) {
    QString normTab = tab.trimmed();
    if (normTab == QLatin1String("mobile")) {
        m_backend->switchTab(QStringLiteral("mobile"));
        if (m_backend->gatewayReady() || !m_baseUrl.isEmpty())
            refreshMobile(false);
        return;
    }

    if (normTab == QLatin1String("pipeline") || normTab == QLatin1String("overview")
        || normTab == QLatin1String("import") || normTab == QLatin1String("inbox")
        || normTab == QLatin1String("split") || normTab == QLatin1String("docs")
        || normTab == QLatin1String("pdf") || normTab == QLatin1String("pdf-list")
        || normTab == QLatin1String("manual")) {
        if (normTab == QLatin1String("split") || normTab == QLatin1String("docs")
            || normTab == QLatin1String("pdf") || normTab == QLatin1String("pdf-list")
            || normTab == QLatin1String("manual")) {
            m_contentSubTab = (normTab == QLatin1String("pdf-list")) ? QStringLiteral("pdf") : normTab;
        }
        if (!sub.isEmpty()) {
            if (sub == QLatin1String("split") || sub == QLatin1String("docs")
                || sub == QLatin1String("pdf") || sub == QLatin1String("pdf-list")
                || sub == QLatin1String("manual")) {
                m_contentSubTab = (sub == QLatin1String("pdf-list")) ? QStringLiteral("pdf") : sub;
            }
        }
        if (normTab == QLatin1String("pdf") || normTab == QLatin1String("pdf-list")
            || sub == QLatin1String("pdf") || sub == QLatin1String("pdf-list")) {
            if (!m_pdfSectionExpanded) {
                m_pdfSectionExpanded = true;
                emit pdfChanged();
            }
        }
        normTab = QStringLiteral("pipeline");
    } else if (normTab == QLatin1String("retire") || normTab == QLatin1String("cold")) {
        const QString target = normTab;
        normTab = QStringLiteral("ledger");
        m_ledgerSubTab = target;
    } else if (normTab == QLatin1String("jobs") || normTab == QLatin1String("logs")) {
        normTab = QStringLiteral("logs");
    }

    if (!sub.isEmpty() && normTab == QLatin1String("ledger"))
        m_ledgerSubTab = sub;

    m_subTab = normTab;
    emit stateChanged();

    if (!m_backend->gatewayReady() && m_baseUrl.isEmpty())
        return;

    if (m_subTab == QLatin1String("pipeline")) {
        refreshPipeline();
        refreshStatus(false);
        refreshJobs();
    } else if (m_subTab == QLatin1String("ledger")) {
        if (m_ledgerSubTab == QLatin1String("retire"))
            refreshRetire();
        else if (m_ledgerSubTab == QLatin1String("cold"))
            refreshCold();
        else if (m_ledgerRows.isEmpty())
            refreshLedger();
    } else if (m_subTab == QLatin1String("maintain")) {
        refreshStatus(false);
        if (m_settings.isEmpty())
            refreshSettings();
        refreshMaintain(false);
    } else if (m_subTab == QLatin1String("logs")) {
        refreshJobs();
    }
}

void OpsController::setPdfSectionExpanded(bool expanded) {
    if (m_pdfSectionExpanded == expanded)
        return;
    m_pdfSectionExpanded = expanded;
    emit pdfChanged();
}

void OpsController::setSubTab(const QString &tab) {
    openSection(tab);
}

void OpsController::setLedgerSubTab(const QString &sub) {
    if (m_ledgerSubTab == sub)
        return;
    m_ledgerSubTab = sub;
    emit stateChanged();
    if (sub == QLatin1String("retire"))
        refreshRetire();
    else if (sub == QLatin1String("cold"))
        refreshCold();
    else if (m_ledgerRows.isEmpty())
        refreshLedger();
}

void OpsController::setContentSubTab(const QString &sub) {
    if (m_contentSubTab == sub)
        return;
    m_contentSubTab = sub;
    emit stateChanged();
    if (sub == QLatin1String("pdf"))
        refreshPdf();
    else if (sub == QLatin1String("docs"))
        refreshDocsReport();
    else if (m_pendingBooks.isEmpty())
        refreshContent();
}

void OpsController::setLedgerQuery(const QString &query) {
    if (m_ledgerQuery == query)
        return;
    m_ledgerQuery = query;
    m_ledgerPage = 0;
    rebuildLedgerSlice();
}

void OpsController::setLedgerPendingOnly(bool pendingOnly) {
    if (m_ledgerPendingOnly == pendingOnly)
        return;
    m_ledgerPendingOnly = pendingOnly;
    m_ledgerPage = 0;
    rebuildLedgerSlice();
}

void OpsController::setLedgerPage(int page) {
    const int clamped = std::clamp(page, 0, std::max(0, ledgerTotalPages() - 1));
    if (clamped == m_ledgerPage)
        return;
    m_ledgerPage = clamped;
    rebuildLedgerSlice();
}

void OpsController::setRetireSearchQuery(const QString &query) {
    if (m_retireSearchQuery == query)
        return;
    m_retireSearchQuery = query;
    emit retireChanged();
}

void OpsController::setSplitBatch(const QString &batch) {
    if (m_splitBatch == batch)
        return;
    m_splitBatch = batch;
    emit contentChanged();
    if (!batch.isEmpty())
        refreshSplitBooks(batch);
}

void OpsController::setPdfFilterTag(const QString &tag) {
    if (m_pdfFilterTag == tag)
        return;
    m_pdfFilterTag = tag;
    rebuildFilteredPdf();
}

void OpsController::setPdfFilterProgress(const QString &progress) {
    if (m_pdfFilterProgress == progress)
        return;
    m_pdfFilterProgress = progress;
    rebuildFilteredPdf();
}

void OpsController::setPdfQuery(const QString &query) {
    if (m_pdfQuery == query)
        return;
    m_pdfQuery = query;
    rebuildFilteredPdf();
}

void OpsController::setPdfSort(const QString &sort) {
    if (m_pdfSort == sort)
        return;
    m_pdfSort = sort;
    rebuildFilteredPdf();
}

void OpsController::setMobileQuery(const QString &query) {
    if (m_mobileQuery == query)
        return;
    m_mobileQuery = query;
    emit mobileChanged();
}

void OpsController::setJobStateFilter(const QString &state) {
    if (m_jobStateFilter == state)
        return;
    m_jobStateFilter = state;
    rebuildFilteredJobs();
}

void OpsController::rebuildLedgerSlice() {
    const QString q = m_ledgerQuery.trimmed().toLower();
    m_filteredLedger.clear();
    for (const QVariant &item : m_ledgerRows) {
        const QVariantMap row = item.toMap();
        if (m_ledgerPendingOnly) {
            const QString note = row.value(QStringLiteral("备注")).toString();
            const QString l1 = row.value(QStringLiteral("一级")).toString().trimmed();
            if (!note.contains(QStringLiteral("待复核")) && !l1.isEmpty())
                continue;
        }
        if (!q.isEmpty()) {
            const QString hay = (row.value(QStringLiteral("uid")).toString() + QLatin1Char(' ')
                                 + row.value(QStringLiteral("正式书名")).toString() + QLatin1Char(' ')
                                 + row.value(QStringLiteral("一级")).toString() + QLatin1Char(' ')
                                 + row.value(QStringLiteral("二级")).toString() + QLatin1Char(' ')
                                 + row.value(QStringLiteral("备注")).toString())
                                    .toLower();
            if (!hay.contains(q))
                continue;
        }
        m_filteredLedger.append(row);
    }
    const int pages = ledgerTotalPages();
    if (m_ledgerPage >= pages)
        m_ledgerPage = pages - 1;
    m_ledgerPageRows.clear();
    const int start = m_ledgerPage * kLedgerPageSize;
    const int end = std::min(start + kLedgerPageSize, static_cast<int>(m_filteredLedger.size()));
    for (int i = start; i < end; ++i)
        m_ledgerPageRows.append(m_filteredLedger.at(i));
    emit ledgerChanged();
}

QVariantMap OpsController::partitionPendingBooks(const QVariantList &pending) {
    QVariantList ebooks, docs, manual, pdfs;
    for (const QVariant &item : pending) {
        const QVariantMap row = item.toMap();
        const QString fmt = row.value(QStringLiteral("format")).toString();
        if (isEbookFormat(fmt))
            ebooks.append(row);
        else if (isDocFormat(fmt))
            docs.append(row);
        else if (isPdfFormat(fmt))
            pdfs.append(row);
        else
            manual.append(row);
    }
    return {
        {QStringLiteral("ebooks"), ebooks},
        {QStringLiteral("docs"), docs},
        {QStringLiteral("pdfs"), pdfs},
        {QStringLiteral("manual"), manual},
    };
}

int OpsController::computeActionNeededCount(const QVariantList &stagedSplit, const QVariantList &stagedPdf,
                                            const QVariantMap &pdfCounts, const QVariantList &pendingManual) {
    return static_cast<int>(stagedSplit.size()) + static_cast<int>(stagedPdf.size())
           + pdfCounts.value(QStringLiteral("untriaged")).toInt() + static_cast<int>(pendingManual.size());
}

void OpsController::recomputeActionNeeded() {
    const int next = computeActionNeededCount(m_stagedSplit, m_stagedPdf, m_pdfCounts, m_pendingManual);
    if (next != m_actionNeededCount) {
        m_actionNeededCount = next;
        emit pipelineChanged();
    }
}

void OpsController::rebuildPendingPartitions() {
    const QVariantMap parts = partitionPendingBooks(m_pendingBooks);
    m_pendingEbooks = parts.value(QStringLiteral("ebooks")).toList();
    m_pendingDocs = parts.value(QStringLiteral("docs")).toList();
    m_pendingManual = parts.value(QStringLiteral("manual")).toList();
    emit contentChanged();
    recomputeActionNeeded();
}

QVariantList OpsController::filterPdfList(const QVariantList &books, const QString &tag, const QString &progress,
                                          const QString &query, const QString &sortKey) {
    const QString q = query.trimmed().toLower();
    QVariantList out;
    for (const QVariant &item : books) {
        const QVariantMap row = item.toMap();
        if (!tag.isEmpty() && tag != QLatin1String("all")
            && row.value(QStringLiteral("disposition")).toString() != tag)
            continue;
        if (!progress.isEmpty() && progress != QLatin1String("all")
            && row.value(QStringLiteral("progress")).toString() != progress)
            continue;
        if (!q.isEmpty()) {
            const QString hay = (row.value(QStringLiteral("uid")).toString() + QLatin1Char(' ')
                                 + row.value(QStringLiteral("title")).toString() + QLatin1Char(' ')
                                 + row.value(QStringLiteral("subject1")).toString() + QLatin1Char(' ')
                                 + row.value(QStringLiteral("subject2")).toString())
                                    .toLower();
            if (!hay.contains(q))
                continue;
        }
        out.append(row);
    }
    std::sort(out.begin(), out.end(), [&sortKey](const QVariant &a, const QVariant &b) {
        const QVariantMap ma = a.toMap();
        const QVariantMap mb = b.toMap();
        if (sortKey == QLatin1String("uid"))
            return ma.value(QStringLiteral("uid")).toString() < mb.value(QStringLiteral("uid")).toString();
        const int pa = ma.value(QStringLiteral("pages")).toInt();
        const int pb = mb.value(QStringLiteral("pages")).toInt();
        if (pa != pb)
            return sortKey == QLatin1String("pages-asc") ? (pa < pb) : (pa > pb);
        return ma.value(QStringLiteral("uid")).toString() < mb.value(QStringLiteral("uid")).toString();
    });
    return out;
}

void OpsController::rebuildFilteredPdf() {
    m_filteredPdfBooks = filterPdfList(m_pdfBooks, m_pdfFilterTag, m_pdfFilterProgress, m_pdfQuery, m_pdfSort);
    emit pdfChanged();
}

void OpsController::updateJobDerivedState() {
    int active = 0;
    bool scanning = false;
    bool importing = false;
    QVariantMap firstRunning;
    QVariantMap firstActive;
    for (const QVariant &item : m_jobs) {
        const QVariantMap j = item.toMap();
        const QString st = j.value(QStringLiteral("state")).toString();
        if (!isActiveJobState(st))
            continue;
        ++active;
        if (firstActive.isEmpty())
            firstActive = j;
        if (st == QLatin1String("running") && firstRunning.isEmpty())
            firstRunning = j;
        const QString kind = j.value(QStringLiteral("kind")).toString();
        if ((st == QLatin1String("queued") || st == QLatin1String("running"))
            && kind == QLatin1String("import.scan")) {
            scanning = true;
        }
        if ((st == QLatin1String("queued") || st == QLatin1String("running"))
            && kind == QLatin1String("import.apply")) {
            importing = true;
        }
    }
    m_activeJobCount = active;
    m_scanningInbox = scanning;
    m_importingBooks = importing;
    if (active == 0) {
        m_activeJobSummary.clear();
    } else {
        const QVariantMap lead = firstRunning.isEmpty() ? firstActive : firstRunning;
        const QString label = activeJobLabelFor(lead.value(QStringLiteral("kind")).toString(),
                                                lead.value(QStringLiteral("title")).toString());
        m_activeJobSummary = QStringLiteral("%1 · %2 个任务运行中").arg(label).arg(active);
    }
}

void OpsController::rebuildFilteredJobs() {
    m_filteredJobs.clear();
    QVariantMap counts;
    for (const QVariant &item : m_jobs) {
        const QVariantMap j = item.toMap();
        const QString st = j.value(QStringLiteral("state")).toString();
        counts.insert(st, counts.value(st).toInt() + 1);
        if (m_jobStateFilter.isEmpty() || m_jobStateFilter == QLatin1String("all") || st == m_jobStateFilter)
            m_filteredJobs.append(j);
    }
    m_jobCounts = counts;
    updateJobDerivedState();
    emit jobsChanged();
}

void OpsController::withBase(std::function<void(const QString &)> fn) {
    if (!m_baseUrl.isEmpty()) {
        fn(m_baseUrl);
        return;
    }
    if (fn)
        m_baseWaiters.append(std::move(fn));
    if (m_ensuringBase)
        return;
    m_ensuringBase = true;
    m_backend->ensureAppUrl(QStringLiteral("ops"),
                            [this](bool ok, const QString &url, const QString &err) {
                                m_ensuringBase = false;
                                const auto waiters = std::move(m_baseWaiters);
                                m_baseWaiters.clear();
                                if (!ok) {
                                    m_backend->showToast(err, true);
                                    return;
                                }
                                m_baseUrl = url;
                                emit stateChanged();
                                for (const auto &w : waiters) {
                                    if (w)
                                        w(url);
                                }
                            });
}

void OpsController::activate() {
    withBase([this](const QString &) {
        if (m_statusData.isEmpty())
            refreshStatus(false);
        if (m_subTab == QLatin1String("pipeline")) {
            refreshPipeline();
            refreshJobs();
        } else if (m_subTab == QLatin1String("ledger")) {
            if (m_ledgerSubTab == QLatin1String("cold"))
                refreshCold();
            else if (m_ledgerSubTab == QLatin1String("retire"))
                refreshRetire();
            else if (m_ledgerRows.isEmpty())
                refreshLedger();
        } else if (m_subTab == QLatin1String("maintain")) {
            if (m_settings.isEmpty())
                refreshSettings();
            refreshMaintain(false);
        } else if (m_subTab == QLatin1String("logs"))
            refreshJobs();
    });
}

void OpsController::refreshAll() {
    refreshStatus(true);
    if (m_subTab == QLatin1String("pipeline")) {
        refreshPipeline();
        refreshJobs();
    } else if (m_subTab == QLatin1String("ledger")) {
        refreshLedger();
        refreshRetire();
        refreshCold();
    } else if (m_subTab == QLatin1String("maintain")) {
        refreshSettings();
        refreshMaintain(true);
    } else if (m_subTab == QLatin1String("logs"))
        refreshJobs();
}

QVariantMap OpsController::buildPipelineFromStatus(const QVariantMap &payload) {
    const QVariantMap st = payload.contains(QStringLiteral("status"))
                               ? payload.value(QStringLiteral("status")).toMap()
                               : payload;
    const QVariantMap lib = st.value(QStringLiteral("library")).toMap();
    const QVariantMap inbox = st.value(QStringLiteral("inbox")).toMap();
    const QVariantMap ledger = st.value(QStringLiteral("ledger")).toMap();
    const QVariantMap views = st.value(QStringLiteral("views")).toMap();
    const QVariantMap idx = st.value(QStringLiteral("index")).toMap();
    const QVariantMap audit = st.value(QStringLiteral("audit")).toMap();
    const QVariantMap arch = st.value(QStringLiteral("archive")).toMap();

    const auto snapInt = [&](const char *topKey, const char *legacyTopKey, const char *libKey) {
        const QString tk = QString::fromLatin1(topKey);
        if (st.contains(tk))
            return st.value(tk).isNull() ? 0 : st.value(tk).toInt();
        if (legacyTopKey != nullptr) {
            const QString ltk = QString::fromLatin1(legacyTopKey);
            if (st.contains(ltk))
                return st.value(ltk).isNull() ? 0 : st.value(ltk).toInt();
        }
        return lib.value(QString::fromLatin1(libKey)).toInt();
    };
    const bool booksNull = st.contains(QStringLiteral("books")) && st.value(QStringLiteral("books")).isNull();
    const bool libKnown = lib.value(QStringLiteral("ok"), true).toBool() && !booksNull;
    const bool idxKnown = idx.value(QStringLiteral("ok"), true).toBool();
    const bool viewsKnown = views.value(QStringLiteral("ok"), true).toBool();
    const int books = snapInt("books", nullptr, "books");
    const int readable = snapInt("books_readable", "md_indexable", "readable");
    const int chapters = snapInt("stats_chapters", "md_chapters", "chapters");
    const int toConvert = st.value(QStringLiteral("convertible")).toInt();
    const int archBooks = arch.value(QStringLiteral("books")).toInt();
    const int inboxFiles = inbox.value(QStringLiteral("files")).toInt();
    const int ledgerRows = ledger.value(QStringLiteral("rows")).toInt();
    const bool ledgerStale = ledger.value(QStringLiteral("stale")).toBool();
    const int ledgerGap = ledgerRows - books;
    const int awards = views.value(QStringLiteral("awards")).toInt();
    const int broken = views.value(QStringLiteral("broken")).toInt();
    const int lagRaw = idx.value(QStringLiteral("lag_books")).toInt();
    const int lagBooks = std::max(0, lagRaw);
    const int idxExtra = std::max(0, -lagRaw);
    const int idxCh = idx.value(QStringLiteral("chapters")).toInt();
    const int lagCh = std::max(0, idx.value(QStringLiteral("lag_chapters")).toInt());
    const bool auditRan = audit.value(QStringLiteral("ran"), !audit.value(QStringLiteral("at")).toString().isEmpty()).toBool();
    const bool auditStale = audit.value(QStringLiteral("stale")).toBool();
    const int failCnt = audit.value(QStringLiteral("fail")).toInt();
    const int warnCnt = audit.value(QStringLiteral("warn")).toInt();

    QVariantList stages;
    stages.append(makeStage(QStringLiteral("inbox"), QStringLiteral("01"), QStringLiteral("收书"),
                            QStringLiteral("import"), inboxFiles > 0 ? QStringLiteral("warn") : QStringLiteral("ok"),
                            inboxFiles > 0 ? QStringLiteral("待核对 %1").arg(inboxFiles) : QStringLiteral("正常"),
                            QString::number(inboxFiles), QStringLiteral("本")));

    const QString ledgerState = !libKnown ? QStringLiteral("miss")
                                          : (ledgerGap != 0 ? QStringLiteral("miss")
                                                            : (ledgerStale ? QStringLiteral("warn") : QStringLiteral("ok")));
    stages.append(makeStage(QStringLiteral("ledger"), QStringLiteral("02"), QStringLiteral("书目核对"),
                            QStringLiteral("ledger"), ledgerState,
                            !libKnown ? QStringLiteral("未知")
                                      : (ledgerGap != 0 ? QStringLiteral("需核对")
                                                        : (ledgerStale ? QStringLiteral("需同步") : QStringLiteral("正常"))),
                            !libKnown ? QStringLiteral("—") : QString::number(ledgerGap != 0 ? std::abs(ledgerGap) : books),
                            ledgerGap != 0 ? QStringLiteral("行差异") : QStringLiteral("本")));

    stages.append(makeStage(QStringLiteral("views"), QStringLiteral("03"), QStringLiteral("分类入口"),
                            QStringLiteral("maintain"),
                            !viewsKnown ? QStringLiteral("miss") : (broken > 0 ? QStringLiteral("miss") : QStringLiteral("ok")),
                            !viewsKnown ? QStringLiteral("未知") : (broken > 0 ? QStringLiteral("需处理") : QStringLiteral("正常")),
                            !viewsKnown ? QStringLiteral("—") : QString::number(broken > 0 ? broken : awards),
                            broken > 0 ? QStringLiteral("处失效") : QStringLiteral("个入口")));

    stages.append(makeStage(QStringLiteral("split"), QStringLiteral("04"), QStringLiteral("正文生产"),
                            QStringLiteral("split"),
                            !libKnown ? QStringLiteral("miss") : (toConvert > 0 ? QStringLiteral("warn") : QStringLiteral("ok")),
                            !libKnown ? QStringLiteral("未知")
                                      : (toConvert > 0 ? QStringLiteral("待转 %1").arg(toConvert) : QStringLiteral("正常")),
                            !libKnown ? QStringLiteral("—") : QString::number(toConvert), QStringLiteral("本待转")));

    stages.append(makeStage(QStringLiteral("index"), QStringLiteral("05"), QStringLiteral("可检索"),
                            QStringLiteral("maintain"),
                            !idxKnown ? QStringLiteral("miss")
                                      : ((lagBooks > 0 || lagCh > 0 || idxExtra > 0) ? QStringLiteral("warn")
                                                                                     : QStringLiteral("ok")),
                            !idxKnown ? QStringLiteral("未知")
                                      : ((lagBooks > 0 || lagCh > 0) ? QStringLiteral("待处理")
                                                                     : (idxExtra > 0 ? QStringLiteral("需重建")
                                                                                     : QStringLiteral("正常"))),
                            !idxKnown ? QStringLiteral("—")
                                      : QString::number(lagBooks > 0 ? lagBooks : (idxExtra > 0 ? idxExtra : idxCh)),
                            lagBooks > 0 ? QStringLiteral("本落后")
                                         : (idxExtra > 0 ? QStringLiteral("本多余") : QStringLiteral("章已索引"))));

    const QString auditState = !auditRan ? QStringLiteral("miss")
                                         : (auditStale ? QStringLiteral("warn")
                                                       : (failCnt > 0 ? QStringLiteral("miss")
                                                                      : (warnCnt > 0 ? QStringLiteral("warn")
                                                                                     : QStringLiteral("ok"))));
    stages.append(makeStage(QStringLiteral("audit"), QStringLiteral("06"), QStringLiteral("体检"),
                            QStringLiteral("maintain"), auditState,
                            !auditRan ? QStringLiteral("未运行")
                                      : (auditStale ? QStringLiteral("已过期")
                                                    : (failCnt > 0 ? QStringLiteral("需处理")
                                                                   : (warnCnt > 0 ? QStringLiteral("%1 条提醒").arg(warnCnt)
                                                                                  : QStringLiteral("正常")))),
                            !auditRan ? QStringLiteral("—")
                                      : (failCnt > 0 ? QString::number(failCnt)
                                                     : (warnCnt > 0 ? QString::number(warnCnt)
                                                                    : (auditStale ? QStringLiteral("—")
                                                                                  : QStringLiteral("0")))),
                            failCnt > 0 ? QStringLiteral("处失败") : QStringLiteral("条提醒")));

    const double pct = (libKnown && books > 0) ? std::clamp((double(readable) / double(books)) * 100.0, 0.0, 100.0) : 0.0;
    const QVariantMap cg = st.value(QStringLiteral("convertible_groups")).toMap();
    const QVariantMap metrics{
        {QStringLiteral("books"), books},
        {QStringLiteral("readable"), readable},
        {QStringLiteral("chapters"), chapters},
        {QStringLiteral("indexedChapters"), idxCh},
        {QStringLiteral("toConvert"), toConvert},
        {QStringLiteral("ebooksToConvert"), cg.value(QStringLiteral("ebook")).toInt()},
        {QStringLiteral("docsToConvert"), cg.value(QStringLiteral("doc")).toInt()},
        {QStringLiteral("pdfsToConvert"), cg.value(QStringLiteral("pdf")).toInt()},
        {QStringLiteral("otherToConvert"), cg.value(QStringLiteral("other")).toInt()},
        {QStringLiteral("archiveBooks"), archBooks},
        {QStringLiteral("archiveGallery"), arch.value(QStringLiteral("gallery")).toInt()},
        {QStringLiteral("archiveJa"), arch.value(QStringLiteral("ja")).toInt()},
        {QStringLiteral("coldCount"), st.value(QStringLiteral("sync_delta")).toMap().value(QStringLiteral("cold_count")).toInt()},
        {QStringLiteral("readyPct"), pct},
        {QStringLiteral("readyPctText"), (libKnown && books > 0) ? QString::number(pct, 'f', 1) + QLatin1Char('%')
                                                                 : QStringLiteral("—")},
        {QStringLiteral("libKnown"), libKnown},
    };
    return {
        {QStringLiteral("stages"), stages},
        {QStringLiteral("metrics"), metrics},
        {QStringLiteral("alerts"), payload.value(QStringLiteral("alerts")).toList()},
    };
}

void OpsController::refreshStatus(bool force) {
    if (m_statusLoading)
        return;
    if (!force && !m_statusData.isEmpty() && m_statusFetchedAt.isValid() && m_statusFetchedAt.elapsed() < 20000)
        return;
    withBase([this, force](const QString &base) {
        if (m_statusLoading)
            return;
        m_statusLoading = true;
        emit statusChanged();
        const QString url = base + (force ? QStringLiteral("/api/status?refresh=1") : QStringLiteral("/api/status"));
        m_backend->httpJson(QStringLiteral("GET"), url, {}, 60000,
                            [this](bool ok, int, const QVariantMap &data) {
                                m_statusLoading = false;
                                if (!ok) {
                                    m_backend->showToast(QStringLiteral("读取操作台总览失败：")
                                                             + data.value(QStringLiteral("error")).toString(),
                                                         true);
                                    emit statusChanged();
                                    return;
                                }
                                m_statusData = data;
                                m_statusFetchedAt.start();
                                const QVariantMap built = buildPipelineFromStatus(data);
                                m_pipelineStages = built.value(QStringLiteral("stages")).toList();
                                m_summaryMetrics = built.value(QStringLiteral("metrics")).toMap();
                                m_alerts = built.value(QStringLiteral("alerts")).toList();
                                emit statusChanged();
                            });
    });
}

void OpsController::refreshPipeline() {
    withBase([this](const QString &base) {
        m_backend->httpJson(QStringLiteral("GET"), base + QStringLiteral("/api/pipeline/recent"), {}, 15000,
                            [this](bool ok, int, const QVariantMap &data) {
                                if (!ok)
                                    return;
                                m_pipelineRecent = data.value(QStringLiteral("items")).toList();
                                emit pipelineChanged();
                            });
        m_backend->httpJson(QStringLiteral("GET"), base + QStringLiteral("/api/staged"), {}, 15000,
                            [this](bool ok, int, const QVariantMap &data) {
                                if (!ok)
                                    return;
                                m_stagedSplit = data.value(QStringLiteral("split")).toList();
                                m_stagedPdf = data.value(QStringLiteral("pdf")).toList();
                                m_actionNeededCount = computeActionNeededCount(
                                    m_stagedSplit, m_stagedPdf, m_pdfCounts, m_pendingManual);
                                emit pipelineChanged();
                            });
        m_backend->httpJson(QStringLiteral("GET"), base + QStringLiteral("/api/inbox"), {}, 15000,
                            [this](bool ok, int, const QVariantMap &data) {
                                if (!ok)
                                    return;
                                m_inboxItems = data.value(QStringLiteral("items")).toList();
                                m_inboxIgnored = data.value(QStringLiteral("ignored")).toList();
                                emit inboxChanged();
                            });
        m_backend->httpJson(QStringLiteral("GET"), base + QStringLiteral("/api/import/latest"), {}, 15000,
                            [this](bool ok, int, const QVariantMap &data) {
                                if (!ok)
                                    return;
                                m_importPlan = data;
                                emit inboxChanged();
                            });
        m_backend->httpJson(QStringLiteral("GET"), base + QStringLiteral("/api/pending"), {}, 20000,
                            [this](bool ok, int, const QVariantMap &data) {
                                if (!ok)
                                    return;
                                m_pendingBooks = data.value(QStringLiteral("items")).toList();
                                rebuildPendingPartitions();
                            });
        m_backend->httpJson(QStringLiteral("GET"), base + QStringLiteral("/api/pdf/books"), {}, 30000,
                            [this](bool ok, int, const QVariantMap &data) {
                                if (!ok)
                                    return;
                                m_pdfBooks = data.value(QStringLiteral("books")).toList();
                                m_pdfCounts = data.value(QStringLiteral("counts")).toMap();
                                m_pdfToday = data.value(QStringLiteral("today")).toMap();
                                m_pdfUntriaged = data.value(QStringLiteral("untriaged")).toMap();
                                rebuildFilteredPdf();
                                recomputeActionNeeded();
                            });
    });
}

void OpsController::refreshStaged() {
    withBase([this](const QString &base) {
        m_backend->httpJson(QStringLiteral("GET"), base + QStringLiteral("/api/staged"), {}, 15000,
                            [this](bool ok, int, const QVariantMap &data) {
                                if (!ok)
                                    return;
                                m_stagedSplit = data.value(QStringLiteral("split")).toList();
                                m_stagedPdf = data.value(QStringLiteral("pdf")).toList();
                                m_actionNeededCount = computeActionNeededCount(
                                    m_stagedSplit, m_stagedPdf, m_pdfCounts, m_pendingManual);
                                emit pipelineChanged();
                            });
    });
}

void OpsController::refreshInbox() {
    withBase([this](const QString &base) {
        m_backend->httpJson(QStringLiteral("GET"), base + QStringLiteral("/api/inbox"), {}, 15000,
                            [this](bool ok, int, const QVariantMap &data) {
                                if (!ok)
                                    return;
                                m_inboxItems = data.value(QStringLiteral("items")).toList();
                                m_inboxIgnored = data.value(QStringLiteral("ignored")).toList();
                                emit inboxChanged();
                            });
        m_backend->httpJson(QStringLiteral("GET"), base + QStringLiteral("/api/import/latest"), {}, 15000,
                            [this](bool ok, int, const QVariantMap &data) {
                                if (ok) {
                                    m_importPlan = data;
                                    emit inboxChanged();
                                }
                            });
    });
}

void OpsController::refreshLedger() {
    withBase([this](const QString &base) {
        m_busy = true;
        emit stateChanged();
        m_backend->httpJson(QStringLiteral("GET"), base + QStringLiteral("/api/ledger"), {}, 20000,
                            [this](bool ok, int, const QVariantMap &data) {
                                m_busy = false;
                                if (!ok) {
                                    m_backend->showToast(QStringLiteral("读取台账失败：")
                                                             + data.value(QStringLiteral("error")).toString(),
                                                         true);
                                    emit stateChanged();
                                    return;
                                }
                                m_ledgerRows = data.value(QStringLiteral("ledger")).toList();
                                rebuildLedgerSlice();
                                emit stateChanged();
                            });
    });
}

void OpsController::refreshRetire() {
    withBase([this](const QString &base) {
        m_backend->httpJson(QStringLiteral("GET"), base + QStringLiteral("/api/retire/drop"), {}, 15000,
                            [this](bool ok, int, const QVariantMap &data) {
                                if (!ok)
                                    return;
                                m_retireDrop = data.value(QStringLiteral("books")).toList();
                                emit retireChanged();
                            });
    });
}

void OpsController::refreshCold() {
    withBase([this](const QString &base) {
        m_coldBusy = true;
        emit maintainChanged();
        m_backend->httpJson(QStringLiteral("GET"), base + QStringLiteral("/api/cold"), {}, 20000,
                            [this](bool ok, int, const QVariantMap &data) {
                                m_coldBusy = false;
                                if (ok)
                                    m_coldInfo = data;
                                else
                                    m_backend->showToast(data.value(QStringLiteral("error")).toString(), true);
                                emit maintainChanged();
                            });
    });
}

void OpsController::refreshContent() {
    withBase([this](const QString &base) {
        m_backend->httpJson(QStringLiteral("GET"), base + QStringLiteral("/api/pending"), {}, 20000,
                            [this](bool ok, int, const QVariantMap &data) {
                                if (ok) {
                                    m_pendingBooks = data.value(QStringLiteral("items")).toList();
                                    rebuildPendingPartitions();
                                }
                            });
    });
    if (m_contentSubTab == QLatin1String("pdf"))
        refreshPdf();
    else if (m_contentSubTab == QLatin1String("docs"))
        refreshDocsReport();
}

void OpsController::refreshSplitBooks(const QString &batch) {
    const QString b = batch.isEmpty() ? m_splitBatch : batch;
    if (b.isEmpty())
        return;
    withBase([this, b](const QString &base) {
        const QString enc = QString::fromUtf8(QUrl::toPercentEncoding(b));
        m_backend->httpJson(QStringLiteral("GET"), base + QStringLiteral("/api/split/books?batch=") + enc, {}, 15000,
                            [this](bool ok, int, const QVariantMap &data) {
                                if (ok) {
                                    m_splitBooks = data.value(QStringLiteral("books")).toList();
                                    emit contentChanged();
                                }
                            });
    });
}

void OpsController::refreshDocsReport(const QString &jobId) {
    withBase([this, jobId](const QString &base) {
        QString url = base + QStringLiteral("/api/docs/report");
        if (!jobId.isEmpty())
            url += QStringLiteral("?job_id=") + QString::fromUtf8(QUrl::toPercentEncoding(jobId));
        m_backend->httpJson(QStringLiteral("GET"), url, {}, 15000,
                            [this](bool ok, int, const QVariantMap &data) {
                                if (ok) {
                                    m_docsReport = data;
                                    emit maintainChanged();
                                }
                            });
    });
}

void OpsController::refreshPdf() {
    withBase([this](const QString &base) {
        m_backend->httpJson(QStringLiteral("GET"), base + QStringLiteral("/api/pdf/queue"), {}, 20000,
                            [this](bool ok, int, const QVariantMap &data) {
                                if (ok) {
                                    m_pdfQueue = data;
                                    emit pdfChanged();
                                }
                            });
        m_backend->httpJson(QStringLiteral("GET"), base + QStringLiteral("/api/pdf/books"), {}, 30000,
                            [this](bool ok, int, const QVariantMap &data) {
                                if (ok) {
                                    m_pdfBooks = data.value(QStringLiteral("books")).toList();
                                    m_pdfCounts = data.value(QStringLiteral("counts")).toMap();
                                    m_pdfToday = data.value(QStringLiteral("today")).toMap();
                                    m_pdfUntriaged = data.value(QStringLiteral("untriaged")).toMap();
                                    rebuildFilteredPdf();
                                    recomputeActionNeeded();
                                }
                            });
    });
}

void OpsController::ensurePolling(int graceTicks) {
    if (graceTicks > m_pollGraceTicks)
        m_pollGraceTicks = graceTicks;
    if (!m_pollTimer.isActive())
        m_pollTimer.start();
}

void OpsController::onPollTick() {
    if (m_pollInFlight)
        return;
    if (m_baseUrl.isEmpty() && !m_backend->gatewayReady())
        return;
    m_pollInFlight = true;
    withBase([this](const QString &base) {
        m_backend->httpJson(QStringLiteral("GET"), base + QStringLiteral("/api/jobs?limit=80"), {}, 15000,
                            [this](bool ok, int, const QVariantMap &data) {
                                m_pollInFlight = false;
                                if (!ok) {
                                    if (m_activeJobCount == 0) {
                                        if (m_pollGraceTicks > 0)
                                            --m_pollGraceTicks;
                                        if (m_pollGraceTicks <= 0)
                                            m_pollTimer.stop();
                                    }
                                    return;
                                }
                                processJobsSnapshot(data.value(QStringLiteral("jobs")).toList(), true);
                            });
    });
}

void OpsController::processJobsSnapshot(const QVariantList &jobsList, bool fromPoller) {
    bool needInbox = false;
    bool needPdf = false;
    bool needPipeline = false;
    bool needWriteRefresh = false;
    bool needLibraryNotify = false;
    QString autoRunPdfUid;

    if (m_hasJobSnapshot) {
        for (const QVariant &item : jobsList) {
            const QVariantMap j = item.toMap();
            const QString jid = j.value(QStringLiteral("id")).toString();
            const QString kind = j.value(QStringLiteral("kind")).toString();
            const QString state = j.value(QStringLiteral("state")).toString();
            if (jid.isEmpty())
                continue;
            const QString prev = m_knownJobStates.value(jid);
            if (prev == state || isActiveJobState(state))
                continue;

            const bool transitionedFromActive = !prev.isEmpty() && isActiveJobState(prev);
            const bool appearedTerminal = prev.isEmpty() && (fromPoller || jid == m_pendingAutoRunPdfJobId);
            if (!transitionedFromActive && !appearedTerminal)
                continue;

            if (kind == QLatin1String("import.scan")
                && (state == QLatin1String("succeeded") || state == QLatin1String("awaiting_review"))) {
                needInbox = true;
            }
            if (kind == QLatin1String("pdf.triage")
                && (state == QLatin1String("succeeded") || state == QLatin1String("awaiting_review"))) {
                needPdf = true;
                needPipeline = true;
            }
            if (kind == QLatin1String("pdf.confirm") && state == QLatin1String("succeeded")) {
                needPdf = true;
                needPipeline = true;
                if (!m_pendingAutoRunPdfJobId.isEmpty() && jid == m_pendingAutoRunPdfJobId) {
                    autoRunPdfUid = m_pendingAutoRunPdfUid;
                    m_pendingAutoRunPdfJobId.clear();
                    m_pendingAutoRunPdfUid.clear();
                }
            }
            if (isWriteJobKind(kind)
                && (state == QLatin1String("succeeded") || state == QLatin1String("awaiting_review")
                    || state == QLatin1String("failed"))) {
                needWriteRefresh = true;
                if (isLibraryMutatingJobKind(kind)
                    && (state == QLatin1String("succeeded") || state == QLatin1String("awaiting_review"))) {
                    needLibraryNotify = true;
                }
            }
        }
    }

    for (const QVariant &item : jobsList) {
        const QVariantMap j = item.toMap();
        const QString jid = j.value(QStringLiteral("id")).toString();
        if (!jid.isEmpty())
            m_knownJobStates.insert(jid, j.value(QStringLiteral("state")).toString());
    }
    m_hasJobSnapshot = true;

    if (fromPoller && m_jobs.size() > jobsList.size()) {
        QSet<QString> seen;
        QVariantList merged = jobsList;
        for (const QVariant &item : jobsList)
            seen.insert(item.toMap().value(QStringLiteral("id")).toString());
        for (const QVariant &item : m_jobs) {
            if (merged.size() >= 200)
                break;
            const QString id = item.toMap().value(QStringLiteral("id")).toString();
            if (!seen.contains(id))
                merged.append(item);
        }
        m_jobs = merged;
    } else {
        m_jobs = jobsList;
    }
    rebuildFilteredJobs();

    if (m_selectedJobId.isEmpty() && !m_jobs.isEmpty()) {
        const QString firstId = m_jobs.first().toMap().value(QStringLiteral("id")).toString();
        if (!firstId.isEmpty())
            selectJob(firstId);
    }

    if (needWriteRefresh) {
        m_statusFetchedAt.invalidate();
        refreshStatus(true);
        refreshPipeline();
        refreshStaged();
        refreshInbox();
        refreshPdf();
        refreshContent();
    } else {
        if (needInbox)
            refreshInbox();
        if (needPdf)
            refreshPdf();
        if (needPipeline)
            refreshPipeline();
    }

    if (needLibraryNotify)
        m_backend->notifyLibraryDataChanged();

    if (!autoRunPdfUid.isEmpty())
        runPdf({autoRunPdfUid});

    if (m_activeJobCount > 0) {
        ensurePolling(0);
        if (fromPoller && m_subTab == QLatin1String("pipeline")) {
            withBase([this](const QString &base) {
                m_backend->httpJson(QStringLiteral("GET"), base + QStringLiteral("/api/pipeline/recent"), {}, 15000,
                                    [this](bool ok, int, const QVariantMap &data) {
                                        if (!ok)
                                            return;
                                        m_pipelineRecent = data.value(QStringLiteral("items")).toList();
                                        emit pipelineChanged();
                                    });
            });
        }
        if (fromPoller && m_subTab == QLatin1String("logs") && !m_selectedJobId.isEmpty()) {
            for (const QVariant &item : m_jobs) {
                const QVariantMap j = item.toMap();
                if (j.value(QStringLiteral("id")).toString() == m_selectedJobId
                    && isActiveJobState(j.value(QStringLiteral("state")).toString())) {
                    selectJob(m_selectedJobId);
                    break;
                }
            }
        }
    } else if (fromPoller) {
        if (m_pollGraceTicks > 0)
            --m_pollGraceTicks;
        if (m_pollGraceTicks <= 0)
            m_pollTimer.stop();
    }
}

void OpsController::refreshJobs() {
    withBase([this](const QString &base) {
        m_backend->httpJson(QStringLiteral("GET"), base + QStringLiteral("/api/jobs?limit=200"), {}, 15000,
                            [this](bool ok, int, const QVariantMap &data) {
                                if (!ok)
                                    return;
                                processJobsSnapshot(data.value(QStringLiteral("jobs")).toList(), false);
                            });
    });
}

void OpsController::selectJob(const QString &jobId) {
    if (jobId.isEmpty())
        return;
    m_selectedJobId = jobId;
    m_selectedJobLog = QStringLiteral("正在读取日志…");
    m_selectedJobSteps.clear();
    emit jobsChanged();
    withBase([this, jobId](const QString &base) {
        const QString enc = QString::fromUtf8(QUrl::toPercentEncoding(jobId));
        m_backend->httpJson(QStringLiteral("GET"), base + QStringLiteral("/api/jobs/") + enc, {}, 15000,
                            [this, jobId](bool ok, int, const QVariantMap &data) {
                                if (m_selectedJobId != jobId)
                                    return;
                                if (!ok) {
                                    m_selectedJobLog = data.value(QStringLiteral("error")).toString();
                                } else {
                                    m_selectedJobDetail = data.value(QStringLiteral("job")).toMap();
                                    m_selectedJobSteps = data.value(QStringLiteral("steps")).toList();
                                    const QString tail = data.value(QStringLiteral("log_tail")).toString();
                                    m_selectedJobLog = tail.isEmpty() ? QStringLiteral("（暂无日志输出）") : tail;
                                }
                                emit jobsChanged();
                            });
    });
}

void OpsController::cancelJob(const QString &jobId) {
    callApi(QStringLiteral("POST"),
            QStringLiteral("/api/jobs/") + QString::fromUtf8(QUrl::toPercentEncoding(jobId)) + QStringLiteral("/cancel"),
            {});
}

void OpsController::rerunJob(const QString &jobId) {
    callApi(QStringLiteral("POST"),
            QStringLiteral("/api/jobs/") + QString::fromUtf8(QUrl::toPercentEncoding(jobId)) + QStringLiteral("/rerun"),
            {});
}

void OpsController::resolveJob(const QString &jobId, const QString &resolution, const QString &note) {
    QVariantMap body{{QStringLiteral("resolution"), resolution}};
    if (!note.trimmed().isEmpty())
        body.insert(QStringLiteral("note"), note.trimmed());
    callApi(QStringLiteral("POST"),
            QStringLiteral("/api/jobs/") + QString::fromUtf8(QUrl::toPercentEncoding(jobId)) + QStringLiteral("/resolve"),
            body);
}

void OpsController::cleanJobs() {
    callApi(QStringLiteral("POST"), QStringLiteral("/api/jobs/clean"), {});
}

void OpsController::scanInbox() {
    callApi(QStringLiteral("POST"), QStringLiteral("/api/import/scan"), {});
}

void OpsController::saveImportPlan(const QString &jobId, const QVariantList &items) {
    withBase([this, jobId, items](const QString &base) {
        QVariantMap body{{QStringLiteral("job_id"), jobId}, {QStringLiteral("items"), items}};
        m_backend->httpJson(QStringLiteral("POST"), base + QStringLiteral("/api/import/plan"), body, 20000,
                            [this](bool ok, int, const QVariantMap &data) {
                                if (!ok) {
                                    m_backend->showToast(data.value(QStringLiteral("error")).toString(), true);
                                    return;
                                }
                                m_backend->showToast(QStringLiteral("已保存入库计划"));
                                refreshInbox();
                            });
    });
}

void OpsController::applyImportDraft(const QString &jobId, const QVariantList &items) {
    const QString jid = jobId.trimmed();
    if (jid.isEmpty()) {
        m_backend->showToast(QStringLiteral("缺少入库扫描任务编号，请先扫描收件箱"), true);
        return;
    }
    withBase([this, jid, items](const QString &base) {
        m_busy = true;
        emit stateChanged();
        const QVariantMap body{{QStringLiteral("job_id"), jid}, {QStringLiteral("items"), items}};
        m_backend->httpJson(
            QStringLiteral("POST"), base + QStringLiteral("/api/import/plan"), body, 20000,
            [this, base, jid](bool ok, int, const QVariantMap &data) {
                if (!ok) {
                    m_busy = false;
                    const QString err = data.value(QStringLiteral("error")).toString();
                    m_lastActionMessage = err.isEmpty() ? QStringLiteral("保存入库草稿失败") : err;
                    m_backend->showToast(m_lastActionMessage, true);
                    emit stateChanged();
                    return;
                }
                const QString planPath = QStringLiteral("工作区/运维/jobs/") + jid + QStringLiteral("/plan.json");
                m_backend->httpJson(
                    QStringLiteral("POST"), base + QStringLiteral("/api/import/apply"),
                    {{QStringLiteral("plan_path"), planPath}}, 30000,
                    [this](bool applyOk, int, const QVariantMap &applyData) {
                        m_busy = false;
                        if (!applyOk) {
                            const QString err = applyData.value(QStringLiteral("error")).toString();
                            m_lastActionMessage = err.isEmpty() ? QStringLiteral("提交入库失败") : err;
                            m_backend->showToast(m_lastActionMessage, true);
                            emit stateChanged();
                            return;
                        }
                        m_statusFetchedAt.invalidate();
                        m_lastActionMessage = QStringLiteral("已提交入库，正在自动处理…");
                        m_backend->showToast(m_lastActionMessage);
                        emit stateChanged();
                        ensurePolling(2);
                        refreshInbox();
                        refreshJobs();
                        refreshPipeline();
                    });
            });
    });
}

void OpsController::applyLatestImport() {
    const QString jid = m_importPlan.value(QStringLiteral("job_id")).toString();
    if (jid.isEmpty()) {
        m_backend->showToast(QStringLiteral("请先扫描收件箱生成入库计划"), true);
        return;
    }
    applyImportPlan(QStringLiteral("工作区/运维/jobs/") + jid + QStringLiteral("/plan.json"));
}

void OpsController::applyImportPlan(const QString &planPath) {
    callApi(QStringLiteral("POST"), QStringLiteral("/api/import/apply"),
            {{QStringLiteral("plan_path"), planPath}});
}

void OpsController::ensureLedgerLoaded() {
    if (m_ledgerRows.isEmpty())
        refreshLedger();
}

QVariantList OpsController::searchBooksForReplace(const QString &query) const {
    const QString q = query.trimmed().toLower();
    QVariantList out;
    for (const QVariant &item : m_ledgerRows) {
        if (out.size() >= 30)
            break;
        const QVariantMap row = item.toMap();
        const QString uid = row.value(QStringLiteral("uid")).toString();
        const QString title = row.value(QStringLiteral("正式书名")).toString();
        const QString l1 = row.value(QStringLiteral("一级")).toString().trimmed();
        const QString l2 = row.value(QStringLiteral("二级")).toString().trimmed();
        if (!q.isEmpty()) {
            const QString hay = (uid + QLatin1Char(' ') + title + QLatin1Char(' ')
                                 + l1 + QLatin1Char(' ') + l2)
                                    .toLower();
            if (!hay.contains(q))
                continue;
        }
        QString subject = l1;
        if (!l2.isEmpty())
            subject = subject.isEmpty() ? l2 : (subject + QStringLiteral(" / ") + l2);
        out.append(QVariantMap{
            {QStringLiteral("uid"), uid},
            {QStringLiteral("title"), title},
            {QStringLiteral("subject"), subject},
        });
    }
    return out;
}

void OpsController::saveLedgerRow(const QVariantMap &row) {
    withBase([this, row](const QString &base) {
        QVariantMap body{{QStringLiteral("row"), row}};
        m_backend->httpJson(QStringLiteral("POST"), base + QStringLiteral("/api/ledger/row"), body, 15000,
                            [this](bool ok, int, const QVariantMap &data) {
                                if (!ok) {
                                    m_backend->showToast(data.value(QStringLiteral("error")).toString(), true);
                                    return;
                                }
                                m_backend->showToast(QStringLiteral("已保存台账记录"));
                                refreshLedger();
                                refreshRetire();
                            });
    });
}

void OpsController::confirmLedgerRows(const QStringList &uids) {
    if (uids.isEmpty())
        return;
    callApi(QStringLiteral("POST"), QStringLiteral("/api/ledger/rows/confirm"),
            {{QStringLiteral("uids"), uids}});
}

void OpsController::searchRetire(const QString &query) {
    const QString q = query.trimmed();
    m_retireSearchQuery = q;
    if (q.isEmpty()) {
        m_retireSearchResults.clear();
        emit retireChanged();
        return;
    }
    withBase([this, q](const QString &base) {
        const QString enc = QString::fromUtf8(QUrl::toPercentEncoding(q));
        m_backend->httpJson(QStringLiteral("GET"), base + QStringLiteral("/api/retire/search?q=") + enc, {}, 15000,
                            [this](bool ok, int, const QVariantMap &data) {
                                if (!ok) {
                                    m_backend->showToast(data.value(QStringLiteral("error")).toString(), true);
                                    return;
                                }
                                m_retireSearchResults = data.value(QStringLiteral("books")).toList();
                                emit retireChanged();
                            });
    });
}

void OpsController::clearRetireDryRun() {
    m_retireDryRun.clear();
    emit retireChanged();
}

void OpsController::runDeleteDry(const QString &uid, const QString &reason) {
    withBase([this, uid, reason](const QString &base) {
        m_busy = true;
        emit stateChanged();
        QVariantMap body{{QStringLiteral("uid"), uid}, {QStringLiteral("reason"), reason}};
        m_backend->httpJson(QStringLiteral("POST"), base + QStringLiteral("/api/delete/dry-run"), body, 20000,
                            [this](bool ok, int, const QVariantMap &data) {
                                if (!ok) {
                                    m_busy = false;
                                    m_backend->showToast(data.value(QStringLiteral("error")).toString(), true);
                                    emit stateChanged();
                                    return;
                                }
                                const QString jid = data.value(QStringLiteral("job_id")).toString();
                                if (jid.isEmpty()) {
                                    m_busy = false;
                                    emit stateChanged();
                                    return;
                                }
                                pollDeleteDryJob(jid, 40);
                            });
    });
}

void OpsController::pollDeleteDryJob(const QString &jobId, int attemptsLeft) {
    if (attemptsLeft <= 0) {
        m_busy = false;
        m_backend->showToast(QStringLiteral("移出预览超时，请在任务与日志中查看"), true);
        emit stateChanged();
        return;
    }
    withBase([this, jobId, attemptsLeft](const QString &base) {
        const QString enc = QString::fromUtf8(QUrl::toPercentEncoding(jobId));
        m_backend->httpJson(QStringLiteral("GET"), base + QStringLiteral("/api/jobs/") + enc, {}, 15000,
                            [this, base, jobId, attemptsLeft](bool ok, int, const QVariantMap &data) {
                                if (!ok) {
                                    m_busy = false;
                                    emit stateChanged();
                                    return;
                                }
                                const QString st = data.value(QStringLiteral("job")).toMap().value(QStringLiteral("state")).toString();
                                if (st == QLatin1String("queued") || st == QLatin1String("running")) {
                                    QTimer::singleShot(500, this, [this, jobId, attemptsLeft] {
                                        pollDeleteDryJob(jobId, attemptsLeft - 1);
                                    });
                                    return;
                                }
                                m_busy = false;
                                emit stateChanged();
                                if (st != QLatin1String("succeeded")) {
                                    m_backend->showToast(QStringLiteral("移出预览失败，请在任务与日志中查看"), true);
                                    return;
                                }
                                const QString rel = QStringLiteral("工作区/运维/jobs/") + jobId + QStringLiteral("/dry-run.json");
                                const QString p = QString::fromUtf8(QUrl::toPercentEncoding(rel));
                                m_backend->httpJson(QStringLiteral("GET"), base + QStringLiteral("/api/file?path=") + p, {}, 15000,
                                                    [this](bool fok, int, const QVariantMap &fdata) {
                                                        if (!fok) {
                                                            m_backend->showToast(QStringLiteral("读取预览文件失败"), true);
                                                            return;
                                                        }
                                                        m_retireDryRun = fdata;
                                                        emit retireChanged();
                                                        emit retireDryRunReady();
                                                    });
                            });
    });
}

void OpsController::runDeleteApply(const QString &uid, const QString &reason, const QString &planHash,
                                   const QString &confirmUid, bool confirmed) {
    QVariantMap body{
        {QStringLiteral("uid"), uid},
        {QStringLiteral("reason"), reason},
        {QStringLiteral("plan_hash"), planHash},
        {QStringLiteral("confirm_uid"), confirmUid},
        {QStringLiteral("confirm"), confirmed},
    };
    callApi(QStringLiteral("POST"), QStringLiteral("/api/delete/apply"), body);
}

void OpsController::reconcileCold() {
    withBase([this](const QString &base) {
        m_coldBusy = true;
        emit maintainChanged();
        m_backend->httpJson(QStringLiteral("POST"), base + QStringLiteral("/api/cold/reconcile"), {}, 30000,
                            [this](bool ok, int, const QVariantMap &data) {
                                m_coldBusy = false;
                                if (!ok) {
                                    m_backend->showToast(data.value(QStringLiteral("error")).toString(), true);
                                } else {
                                    if (data.contains(QStringLiteral("view")))
                                        m_coldInfo = data.value(QStringLiteral("view")).toMap();
                                    else
                                        m_coldInfo = data;
                                    const int changed = data.value(QStringLiteral("changed")).toInt();
                                    m_backend->showToast(changed > 0
                                                             ? QStringLiteral("冷宫核对完成，更新 %1 处").arg(changed)
                                                             : QStringLiteral("冷宫台账与实物一致"));
                                }
                                emit maintainChanged();
                            });
    });
}

void OpsController::runSplit(const QStringList &uids, bool replace, const QString &batch, const QString &only) {
    QVariantMap body{{QStringLiteral("uids"), uids}, {QStringLiteral("replace"), replace}};
    if (!batch.isEmpty())
        body.insert(QStringLiteral("batch"), batch);
    if (!only.isEmpty())
        body.insert(QStringLiteral("only"), only);
    callApi(QStringLiteral("POST"), QStringLiteral("/api/split/run"), body);
}

void OpsController::recheckSplit(const QString &batch, const QString &uid) {
    callApi(QStringLiteral("POST"), QStringLiteral("/api/split/recheck"),
            {{QStringLiteral("batch"), batch}, {QStringLiteral("uid"), uid}});
}

void OpsController::inspectSplit(const QString &batch, const QString &uid) {
    callApi(QStringLiteral("POST"), QStringLiteral("/api/split/inspect"),
            {{QStringLiteral("batch"), batch}, {QStringLiteral("uid"), uid}});
}

void OpsController::acceptSplit(const QString &batch, const QString &uid, const QString &reason) {
    callApi(QStringLiteral("POST"), QStringLiteral("/api/split/accept"),
            {{QStringLiteral("batch"), batch}, {QStringLiteral("uid"), uid}, {QStringLiteral("reason"), reason}});
}

void OpsController::runDocs(const QStringList &uids) {
    callApi(QStringLiteral("POST"), QStringLiteral("/api/docs/run"), {{QStringLiteral("uids"), uids}});
}

void OpsController::fetchPdfTriageInfo(const QString &uid) {
    withBase([this, uid](const QString &base) {
        const QString enc = QString::fromUtf8(QUrl::toPercentEncoding(uid));
        m_backend->httpJson(QStringLiteral("GET"), base + QStringLiteral("/api/pdf/triage-info?uid=") + enc, {}, 15000,
                            [this](bool ok, int, const QVariantMap &data) {
                                if (ok) {
                                    m_pdfTriageInfo = data;
                                    emit pdfChanged();
                                }
                            });
    });
}

void OpsController::triagePdf(const QString &uid) {
    callApi(QStringLiteral("POST"), QStringLiteral("/api/pdf/triage"), {{QStringLiteral("uid"), uid}});
}

void OpsController::triagePdfBatch(const QStringList &uids) {
    QVariantMap body;
    if (!uids.isEmpty())
        body.insert(QStringLiteral("uids"), uids);
    callApi(QStringLiteral("POST"), QStringLiteral("/api/pdf/triage-batch"), body);
}

void OpsController::settlePdf(const QVariantList &items) {
    callApi(QStringLiteral("POST"), QStringLiteral("/api/pdf/settle"), {{QStringLiteral("items"), items}});
}

void OpsController::settleAndRunPdf(const QString &uid, const QString &route) {
    const QString cleanUid = uid.trimmed();
    const QString cleanRoute = route.trimmed();
    if (cleanUid.isEmpty() || cleanRoute.isEmpty())
        return;
    withBase([this, cleanUid, cleanRoute](const QString &base) {
        m_busy = true;
        emit stateChanged();
        const QVariantList items{QVariantMap{
            {QStringLiteral("uid"), cleanUid},
            {QStringLiteral("route"), cleanRoute},
        }};
        m_backend->httpJson(
            QStringLiteral("POST"), base + QStringLiteral("/api/pdf/settle"),
            {{QStringLiteral("items"), items}}, 30000,
            [this, cleanUid, cleanRoute](bool ok, int, const QVariantMap &data) {
                m_busy = false;
                if (!ok) {
                    const QString err = data.value(QStringLiteral("error")).toString();
                    m_lastActionMessage = err.isEmpty() ? QStringLiteral("设置 PDF 处置失败") : err;
                    m_backend->showToast(m_lastActionMessage, true);
                    emit stateChanged();
                    return;
                }
                m_statusFetchedAt.invalidate();
                const QString jid = data.value(QStringLiteral("job_id")).toString();
                const bool shouldAutoRun = (cleanRoute == QStringLiteral("本地抽文本")
                                            || cleanRoute == QStringLiteral("OCR"));
                if (shouldAutoRun && !jid.isEmpty()) {
                    m_pendingAutoRunPdfJobId = jid;
                    m_pendingAutoRunPdfUid = cleanUid;
                    m_lastActionMessage =
                        QStringLiteral("已确认 %1 → %2，完成后将自动转换").arg(cleanUid, cleanRoute);
                } else {
                    m_lastActionMessage = jid.isEmpty() ? QStringLiteral("操作已提交")
                                                        : QStringLiteral("已创建任务 %1").arg(jid);
                }
                m_backend->showToast(m_lastActionMessage);
                emit stateChanged();
                ensurePolling(2);
                refreshJobs();
                refreshPdf();
            });
    });
}

void OpsController::confirmPdf(const QString &uid, const QString &route, const QString &reason) {
    callApi(QStringLiteral("POST"), QStringLiteral("/api/pdf/confirm"),
            {{QStringLiteral("uid"), uid}, {QStringLiteral("route"), route}, {QStringLiteral("reason"), reason}});
}

void OpsController::runPdf(const QStringList &uids, bool force, bool replace) {
    callApi(QStringLiteral("POST"), QStringLiteral("/api/pdf/run"),
            {{QStringLiteral("uids"), uids}, {QStringLiteral("force"), force}, {QStringLiteral("replace"), replace}});
}

void OpsController::acceptPdf(const QString &batch, const QString &uid, const QString &reason) {
    callApi(QStringLiteral("POST"), QStringLiteral("/api/pdf/accept"),
            {{QStringLiteral("batch"), batch}, {QStringLiteral("uid"), uid}, {QStringLiteral("reason"), reason}});
}

void OpsController::rescanManual() {
    callApi(QStringLiteral("POST"), QStringLiteral("/api/manual/rescan"), {});
}

void OpsController::refreshSettings() {
    withBase([this](const QString &base) {
        m_backend->httpJson(QStringLiteral("GET"), base + QStringLiteral("/api/settings"), {}, 15000,
                            [this](bool ok, int, const QVariantMap &data) {
                                if (ok) {
                                    m_settings = data;
                                    emit settingsChanged();
                                }
                            });
    });
}

void OpsController::saveSetting(const QString &key, bool value) {
    withBase([this, key, value](const QString &base) {
        QVariantMap body = m_settings;
        body.remove(QStringLiteral("ok"));
        body.insert(key, value);
        m_backend->httpJson(QStringLiteral("POST"), base + QStringLiteral("/api/settings"), body, 15000,
                            [this](bool ok, int, const QVariantMap &data) {
                                if (!ok) {
                                    m_backend->showToast(data.value(QStringLiteral("error")).toString(), true);
                                    return;
                                }
                                m_settings = data;
                                emit settingsChanged();
                                m_backend->showToast(QStringLiteral("设置已保存"));
                            });
    });
}

void OpsController::refreshMaintain(bool force) {
    if (force || m_coldInfo.isEmpty())
        refreshCold();
    if (force || m_docsReport.isEmpty())
        refreshDocsReport();
    if (force)
        refreshContent();
}

void OpsController::runMaintain(const QString &action) {
    if (action == QLatin1String("reconcile"))
        runSyncReconcile();
    else if (action == QLatin1String("expand"))
        runSyncExpand();
    else if (action == QLatin1String("split"))
        openSection(QStringLiteral("split"));
    else
        callApi(QStringLiteral("POST"), QStringLiteral("/api/maintain"), {{QStringLiteral("action"), action}});
}

void OpsController::runMaintainSteps(const QStringList &steps) {
    if (steps.isEmpty()) {
        m_backend->showToast(QStringLiteral("请先勾选至少一个步骤"), true);
        return;
    }
    callApi(QStringLiteral("POST"), QStringLiteral("/api/maintain"), {{QStringLiteral("steps"), steps}});
}

void OpsController::runSyncReconcile(const QStringList &steps) {
    QVariantMap body;
    if (!steps.isEmpty())
        body.insert(QStringLiteral("steps"), steps);
    callApi(QStringLiteral("POST"), QStringLiteral("/api/sync/reconcile"), body);
}

void OpsController::runSyncExpand(const QStringList &uids) {
    QVariantMap body;
    if (!uids.isEmpty())
        body.insert(QStringLiteral("uids"), uids);
    callApi(QStringLiteral("POST"), QStringLiteral("/api/sync/expand"), body);
}

void OpsController::runMaintainAdvanced(const QString &action) {
    callApi(QStringLiteral("POST"), QStringLiteral("/api/maintain/advanced"),
            {{QStringLiteral("action"), action}});
}

void OpsController::runDocsCheck() {
    runDocs();
}

void OpsController::openExportFile(const QString &relpath) {
    withBase([this, relpath](const QString &base) {
        const QString enc = QString::fromUtf8(QUrl::toPercentEncoding(relpath));
        QDesktopServices::openUrl(QUrl(base + QStringLiteral("/api/file?path=") + enc));
    });
}

QString OpsController::apiFileUrl(const QString &relpath) const {
    if (m_baseUrl.isEmpty() || relpath.trimmed().isEmpty())
        return {};
    const QString cleanBase = m_baseUrl.endsWith(QLatin1Char('/')) ? m_baseUrl.chopped(1) : m_baseUrl;
    return cleanBase + QStringLiteral("/api/file?path=")
           + QString::fromUtf8(QUrl::toPercentEncoding(relpath));
}

void OpsController::refreshMobile(bool force) {
    withBase([this, force](const QString &base) {
        m_backend->httpJson(QStringLiteral("GET"), base + QStringLiteral("/api/mobile/status"), {}, 15000,
                            [this](bool ok, int, const QVariantMap &data) {
                                if (ok) {
                                    m_mobileStatus = data;
                                    m_mobileFetchedAt.start();
                                    emit mobileChanged();
                                }
                            });
        m_backend->httpJson(QStringLiteral("GET"), base + QStringLiteral("/api/mobile/outbox"), {}, 15000,
                            [this](bool ok, int, const QVariantMap &data) {
                                if (ok) {
                                    m_mobileOutbox = data.value(QStringLiteral("tickets")).toList();
                                    emit mobileChanged();
                                }
                            });
        m_backend->httpJson(QStringLiteral("GET"), base + QStringLiteral("/api/mobile/progress"), {}, 15000,
                            [this](bool ok, int, const QVariantMap &data) {
                                if (ok) {
                                    m_mobileProgress = data.value(QStringLiteral("books")).toList();
                                    emit mobileChanged();
                                }
                            });
        m_backend->httpJson(QStringLiteral("GET"), base + QStringLiteral("/api/mobile/inbox"), {}, 15000,
                            [this](bool ok, int, const QVariantMap &data) {
                                if (ok) {
                                    m_mobileInbox = data.value(QStringLiteral("items")).toList();
                                    emit mobileChanged();
                                }
                            });
        if (force || m_mobileCatalog.isEmpty())
            refreshMobileCatalog(m_mobileQuery);
    });
}

void OpsController::refreshMobileCatalog(const QString &query) {
    m_mobileQuery = query;
    withBase([this, query](const QString &base) {
        QString url = base + QStringLiteral("/api/mobile/catalog");
        if (!query.trimmed().isEmpty())
            url += QStringLiteral("?q=") + QString::fromUtf8(QUrl::toPercentEncoding(query.trimmed()));
        m_backend->httpJson(QStringLiteral("GET"), url, {}, 20000,
                            [this](bool ok, int, const QVariantMap &data) {
                                if (ok) {
                                    m_mobileCatalog = data.value(QStringLiteral("books")).toList();
                                    emit mobileChanged();
                                }
                            });
    });
}

void OpsController::mobileAction(const QString &action) {
    QString route;
    if (action == QLatin1String("start"))
        route = QStringLiteral("/api/mobile/start");
    else if (action == QLatin1String("stop"))
        route = QStringLiteral("/api/mobile/stop");
    else if (action == QLatin1String("restart"))
        route = QStringLiteral("/api/mobile/restart");
    else if (action == QLatin1String("rotate"))
        route = QStringLiteral("/api/mobile/token/rotate");
    else
        return;
    withBase([this, route](const QString &base) {
        m_backend->httpJson(QStringLiteral("POST"), base + route, {}, 20000,
                            [this](bool ok, int, const QVariantMap &data) {
                                if (!ok) {
                                    m_backend->showToast(data.value(QStringLiteral("error")).toString(), true);
                                    return;
                                }
                                m_backend->showToast(QStringLiteral("移动网关操作已完成"));
                                refreshMobile();
                            });
    });
}

void OpsController::mobileUpdateConfig(const QVariantMap &cfg) {
    withBase([this, cfg](const QString &base) {
        m_backend->httpJson(QStringLiteral("POST"), base + QStringLiteral("/api/mobile/config"), cfg, 20000,
                            [this](bool ok, int, const QVariantMap &data) {
                                if (!ok) {
                                    m_backend->showToast(data.value(QStringLiteral("error")).toString(), true);
                                    return;
                                }
                                m_backend->showToast(data.value(QStringLiteral("restarted")).toBool()
                                                         ? QStringLiteral("网络设置已保存，网关已重启")
                                                         : QStringLiteral("网络设置已保存"));
                                refreshMobile();
                            });
    });
}

void OpsController::mobileStartSearch() {
    withBase([this](const QString &base) {
        m_backend->httpJson(QStringLiteral("POST"), base + QStringLiteral("/api/search/start"), {}, 20000,
                            [this](bool ok, int, const QVariantMap &data) {
                                if (!ok) {
                                    m_backend->showToast(data.value(QStringLiteral("error")).toString(), true);
                                    return;
                                }
                                m_backend->showToast(QStringLiteral("检索服务已启动"));
                                refreshMobile();
                            });
    });
}

void OpsController::mobileEnqueue(const QStringList &uids, bool includeCache) {
    if (uids.isEmpty())
        return;
    withBase([this, uids, includeCache](const QString &base) {
        QVariantMap body{{QStringLiteral("uids"), uids}, {QStringLiteral("include_cache"), includeCache}};
        m_backend->httpJson(QStringLiteral("POST"), base + QStringLiteral("/api/mobile/outbox/enqueue"), body, 20000,
                            [this](bool ok, int, const QVariantMap &data) {
                                if (!ok) {
                                    m_backend->showToast(data.value(QStringLiteral("error")).toString(), true);
                                    return;
                                }
                                m_mobileOutbox = data.value(QStringLiteral("tickets")).toList();
                                m_backend->showToast(QStringLiteral("已加入推送队列"));
                                emit mobileChanged();
                            });
    });
}

void OpsController::mobileRemoveOutbox(const QStringList &ticketIds) {
    if (ticketIds.isEmpty())
        return;
    withBase([this, ticketIds](const QString &base) {
        m_backend->httpJson(QStringLiteral("POST"), base + QStringLiteral("/api/mobile/outbox/remove"),
                            {{QStringLiteral("ticket_ids"), ticketIds}}, 15000,
                            [this](bool ok, int, const QVariantMap &data) {
                                if (ok) {
                                    m_mobileOutbox = data.value(QStringLiteral("tickets")).toList();
                                    emit mobileChanged();
                                }
                            });
    });
}

void OpsController::mobileClearOutbox() {
    withBase([this](const QString &base) {
        m_backend->httpJson(QStringLiteral("POST"), base + QStringLiteral("/api/mobile/outbox/clear"), {}, 15000,
                            [this](bool ok, int, const QVariantMap &) {
                                if (ok) {
                                    m_mobileOutbox.clear();
                                    m_backend->showToast(QStringLiteral("已清空推送队列"));
                                    emit mobileChanged();
                                }
                            });
    });
}

void OpsController::mobileLanPull(const QString &action, const QString &url, const QString &code, bool includeBook) {
    withBase([this, action, url, code, includeBook](const QString &base) {
        QVariantMap body{
            {QStringLiteral("action"), action},
            {QStringLiteral("url"), url},
            {QStringLiteral("code"), code},
            {QStringLiteral("include_book"), includeBook},
        };
        m_backend->httpJson(QStringLiteral("POST"), base + QStringLiteral("/api/mobile/lan-pull"), body, 30000,
                            [this, action](bool ok, int, const QVariantMap &data) {
                                if (!ok) {
                                    m_backend->showToast(data.value(QStringLiteral("error")).toString(), true);
                                    return;
                                }
                                if (action == QLatin1String("preview")) {
                                    m_mobileLanPreview = data;
                                    emit mobileChanged();
                                } else {
                                    m_backend->showToast(QStringLiteral("已从手机拉取资料"));
                                    refreshMobile();
                                }
                            });
    });
}

void OpsController::mobileInboxToImport(const QString &itemId) {
    withBase([this, itemId](const QString &base) {
        m_backend->httpJson(QStringLiteral("POST"), base + QStringLiteral("/api/mobile/inbox/to-import"),
                            {{QStringLiteral("item_id"), itemId}}, 20000,
                            [this](bool ok, int, const QVariantMap &data) {
                                if (!ok) {
                                    m_backend->showToast(data.value(QStringLiteral("error")).toString(), true);
                                    return;
                                }
                                m_backend->showToast(QStringLiteral("已转入收件箱，正在自动扫描…"));
                                refreshMobile();
                                m_backend->switchTab(QStringLiteral("ops"));
                                openSection(QStringLiteral("pipeline"));
                                scanInbox();
                            });
    });
}

void OpsController::copyText(const QString &text) {
    if (auto *cb = QGuiApplication::clipboard()) {
        cb->setText(text);
        m_backend->showToast(QStringLiteral("已复制到剪贴板"));
    }
}

void OpsController::callApi(const QString &method, const QString &route, const QVariantMap &body) {
    const QString cleanRoute = route.startsWith('/') ? route : QStringLiteral("/") + route;
    withBase([this, method, cleanRoute, body](const QString &base) {
        m_busy = true;
        emit stateChanged();
        m_backend->httpJson(method, base + cleanRoute, body, 30000,
                            [this, method, cleanRoute](bool ok, int, const QVariantMap &data) {
                                m_busy = false;
                                if (!ok) {
                                    const QString err = data.value(QStringLiteral("error")).toString();
                                    m_lastActionMessage = err;
                                    m_backend->showToast(err.isEmpty() ? QStringLiteral("操作失败") : err, true);
                                } else {
                                    if (method == QLatin1String("POST"))
                                        m_statusFetchedAt.invalidate();
                                    const QString jid = data.value(QStringLiteral("job_id")).toString();
                                    m_lastActionMessage = jid.isEmpty() ? QStringLiteral("操作已提交")
                                                                        : QStringLiteral("已创建任务 %1").arg(jid);
                                    m_backend->showToast(m_lastActionMessage);
                                    if (!jid.isEmpty())
                                        ensurePolling(2);
                                }
                                emit stateChanged();
                                emit apiResponded(cleanRoute, ok, data);
                                if (cleanRoute.contains(QLatin1String("/jobs"))
                                    || !data.value(QStringLiteral("job_id")).toString().isEmpty())
                                    refreshJobs();
                                if (cleanRoute.contains(QLatin1String("/import")))
                                    refreshInbox();
                                if (cleanRoute.contains(QLatin1String("/ledger")))
                                    refreshLedger();
                                if (cleanRoute.contains(QLatin1String("/delete"))) {
                                    refreshRetire();
                                    refreshCold();
                                }
                                if (cleanRoute.contains(QLatin1String("/pdf")))
                                    refreshPdf();
                                if (cleanRoute.contains(QLatin1String("/docs")))
                                    refreshDocsReport();
                            });
    });
}
