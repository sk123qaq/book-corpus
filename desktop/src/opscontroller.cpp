#include "opscontroller.h"

#include "backend.h"

#include <QClipboard>
#include <QGuiApplication>
#include <QUrl>
#include <algorithm>
#include <cmath>

namespace {

constexpr int kLedgerPageSize = 50;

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

} // namespace

OpsController::OpsController(Backend *backend, QObject *parent) : QObject(parent), m_backend(backend) {
    connect(m_backend, &Backend::workspaceChanged, this, &OpsController::resetState);
}

void OpsController::resetState() {
    m_baseUrl.clear();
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
    m_jobs.clear();
    m_selectedJobId.clear();
    m_selectedJobLog.clear();
    m_settings.clear();
    m_coldInfo.clear();
    m_docsReport.clear();
    m_mobileStatus.clear();
    m_pendingBooks.clear();
    emit statusChanged();
    emit inboxChanged();
    emit ledgerChanged();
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

void OpsController::setSubTab(const QString &tab) {
    if (m_subTab == tab)
        return;
    m_subTab = tab;
    m_webFallback = false;
    emit stateChanged();
    if (tab == QLatin1String("overview"))
        refreshStatus();
    else if (tab == QLatin1String("inbox"))
        refreshInbox();
    else if (tab == QLatin1String("ledger") && m_ledgerRows.isEmpty())
        refreshLedger();
    else if (tab == QLatin1String("jobs"))
        refreshJobs();
    else if (tab == QLatin1String("maintain")) {
        refreshSettings();
        refreshMaintain();
        refreshMobile();
    }
}

void OpsController::setWebFallback(bool fallback) {
    if (m_webFallback == fallback)
        return;
    m_webFallback = fallback;
    emit stateChanged();
}

void OpsController::setLedgerQuery(const QString &query) {
    if (m_ledgerQuery == query)
        return;
    m_ledgerQuery = query;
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

void OpsController::rebuildLedgerSlice() {
    const QString q = m_ledgerQuery.trimmed().toLower();
    m_filteredLedger.clear();
    for (const QVariant &item : m_ledgerRows) {
        const QVariantMap row = item.toMap();
        if (q.isEmpty()) {
            m_filteredLedger.append(row);
            continue;
        }
        const QString hay = (row.value(QStringLiteral("uid")).toString() + QLatin1Char(' ')
                             + row.value(QStringLiteral("正式书名")).toString() + QLatin1Char(' ')
                             + row.value(QStringLiteral("一级")).toString() + QLatin1Char(' ')
                             + row.value(QStringLiteral("二级")).toString() + QLatin1Char(' ')
                             + row.value(QStringLiteral("备注")).toString())
                                .toLower();
        if (hay.contains(q))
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

void OpsController::withBase(std::function<void(const QString &)> fn) {
    if (!m_baseUrl.isEmpty()) {
        fn(m_baseUrl);
        return;
    }
    m_backend->ensureAppUrl(QStringLiteral("ops"),
                            [this, fn = std::move(fn)](bool ok, const QString &url, const QString &err) {
                                if (!ok) {
                                    m_backend->showToast(err, true);
                                    return;
                                }
                                m_baseUrl = url;
                                emit stateChanged();
                                fn(url);
                            });
}

void OpsController::activate() {
    withBase([this](const QString &) {
        refreshJobs();
        refreshInbox();
        refreshSettings();
        refreshMobile();
        if (m_statusData.isEmpty())
            refreshStatus();
        if (m_ledgerRows.isEmpty() && m_subTab == QLatin1String("ledger"))
            refreshLedger();
    });
}

void OpsController::refreshAll() {
    refreshStatus();
    refreshInbox();
    refreshJobs();
    refreshSettings();
    refreshMaintain();
    refreshMobile();
    if (m_subTab == QLatin1String("ledger") || !m_ledgerRows.isEmpty())
        refreshLedger();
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
                            QStringLiteral("inbox"), inboxFiles > 0 ? QStringLiteral("warn") : QStringLiteral("ok"),
                            inboxFiles > 0 ? QStringLiteral("待核对 %1").arg(inboxFiles) : QStringLiteral("正常"),
                            QString::number(inboxFiles), QStringLiteral("本")));

    const QString ledgerState = !libKnown ? QStringLiteral("miss")
                                          : (ledgerGap != 0 ? QStringLiteral("miss")
                                                            : (ledgerStale ? QStringLiteral("warn") : QStringLiteral("ok")));
    stages.append(makeStage(QStringLiteral("ledger"), QStringLiteral("02"), QStringLiteral("入账"),
                            QStringLiteral("ledger"), ledgerState,
                            !libKnown ? QStringLiteral("未知")
                                      : (ledgerGap != 0 ? QStringLiteral("需核对")
                                                        : (ledgerStale ? QStringLiteral("需同步") : QStringLiteral("正常"))),
                            !libKnown ? QStringLiteral("—") : QString::number(ledgerGap != 0 ? std::abs(ledgerGap) : books),
                            ledgerGap != 0 ? QStringLiteral("行差额") : QStringLiteral("本")));

    stages.append(makeStage(QStringLiteral("views"), QStringLiteral("03"), QStringLiteral("上架"),
                            QStringLiteral("maintain"),
                            !viewsKnown ? QStringLiteral("miss") : (broken > 0 ? QStringLiteral("miss") : QStringLiteral("ok")),
                            !viewsKnown ? QStringLiteral("未知") : (broken > 0 ? QStringLiteral("需处理") : QStringLiteral("正常")),
                            !viewsKnown ? QStringLiteral("—") : QString::number(broken > 0 ? broken : awards),
                            broken > 0 ? QStringLiteral("处断链") : QStringLiteral("个入口")));

    stages.append(makeStage(QStringLiteral("split"), QStringLiteral("04"), QStringLiteral("正文生产"),
                            QStringLiteral("maintain"),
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
    const QVariantMap metrics{
        {QStringLiteral("books"), books},
        {QStringLiteral("readable"), readable},
        {QStringLiteral("chapters"), chapters},
        {QStringLiteral("indexedChapters"), idxCh},
        {QStringLiteral("toConvert"), toConvert},
        {QStringLiteral("archiveBooks"), archBooks},
        {QStringLiteral("archiveGallery"), arch.value(QStringLiteral("gallery")).toInt()},
        {QStringLiteral("archiveJa"), arch.value(QStringLiteral("ja")).toInt()},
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

void OpsController::refreshStatus() {
    withBase([this](const QString &base) {
        m_statusLoading = true;
        emit statusChanged();
        m_backend->httpJson(QStringLiteral("GET"), base + QStringLiteral("/api/status"), {}, 60000,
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
                                const QVariantMap built = buildPipelineFromStatus(data);
                                m_pipelineStages = built.value(QStringLiteral("stages")).toList();
                                m_summaryMetrics = built.value(QStringLiteral("metrics")).toMap();
                                m_alerts = built.value(QStringLiteral("alerts")).toList();
                                emit statusChanged();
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
                                    m_backend->showToast(QStringLiteral("读取人账失败：")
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

void OpsController::refreshJobs() {
    withBase([this](const QString &base) {
        m_backend->httpJson(QStringLiteral("GET"), base + QStringLiteral("/api/jobs"), {}, 15000,
                            [this](bool ok, int, const QVariantMap &data) {
                                if (!ok)
                                    return;
                                m_jobs = data.value(QStringLiteral("jobs")).toList();
                                emit jobsChanged();
                                if (m_selectedJobId.isEmpty() && !m_jobs.isEmpty()) {
                                    const QString firstId = m_jobs.first().toMap().value(QStringLiteral("id")).toString();
                                    if (!firstId.isEmpty())
                                        selectJob(firstId);
                                }
                            });
    });
}

void OpsController::selectJob(const QString &jobId) {
    if (jobId.isEmpty())
        return;
    m_selectedJobId = jobId;
    m_selectedJobLog = QStringLiteral("正在读取日志…");
    emit jobsChanged();
    withBase([this, jobId](const QString &base) {
        const QString enc = QString::fromUtf8(QUrl::toPercentEncoding(jobId));
        m_backend->httpJson(QStringLiteral("GET"), base + QStringLiteral("/api/jobs/") + enc + QStringLiteral("/log"),
                            {}, 15000, [this, jobId](bool ok, int, const QVariantMap &data) {
                                if (m_selectedJobId != jobId)
                                    return;
                                if (!ok) {
                                    m_selectedJobLog = data.value(QStringLiteral("error")).toString();
                                } else {
                                    m_selectedJobLog = data.value(QStringLiteral("text")).toString();
                                    if (m_selectedJobLog.isEmpty())
                                        m_selectedJobLog = data.value(QStringLiteral("log")).toString();
                                    if (m_selectedJobLog.isEmpty())
                                        m_selectedJobLog = data.value(QStringLiteral("tail")).toString();
                                    if (m_selectedJobLog.isEmpty())
                                        m_selectedJobLog = QStringLiteral("（暂无日志输出）");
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

void OpsController::cleanJobs() {
    callApi(QStringLiteral("POST"), QStringLiteral("/api/jobs/clean"), {});
}

void OpsController::scanInbox() {
    callApi(QStringLiteral("POST"), QStringLiteral("/api/import/scan"), {});
}

void OpsController::applyLatestImport() {
    callApi(QStringLiteral("POST"), QStringLiteral("/api/import/apply"), m_importPlan);
}

void OpsController::saveLedgerRow(const QVariantMap &row) {
    withBase([this, row](const QString &base) {
        m_backend->httpJson(QStringLiteral("POST"), base + QStringLiteral("/api/ledger/row"), row, 15000,
                            [this](bool ok, int, const QVariantMap &data) {
                                if (!ok) {
                                    m_backend->showToast(data.value(QStringLiteral("error")).toString(), true);
                                    return;
                                }
                                m_backend->showToast(QStringLiteral("已保存人账记录"));
                                refreshLedger();
                            });
    });
}

void OpsController::confirmLedgerRows(const QStringList &uids) {
    callApi(QStringLiteral("POST"), QStringLiteral("/api/ledger/rows/confirm"),
            {{QStringLiteral("uids"), uids}});
}

void OpsController::deleteLedgerRows(const QStringList &uids) {
    callApi(QStringLiteral("POST"), QStringLiteral("/api/ledger/rows/delete"),
            {{QStringLiteral("uids"), uids}});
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
                                m_backend->showToast(QStringLiteral("运维偏好已更新"));
                            });
    });
}

void OpsController::refreshMaintain() {
    withBase([this](const QString &base) {
        m_backend->httpJson(QStringLiteral("GET"), base + QStringLiteral("/api/cold"), {}, 15000,
                            [this](bool ok, int, const QVariantMap &data) {
                                if (ok) {
                                    m_coldInfo = data;
                                    emit maintainChanged();
                                }
                            });
        m_backend->httpJson(QStringLiteral("GET"), base + QStringLiteral("/api/docs/report"), {}, 15000,
                            [this](bool ok, int, const QVariantMap &data) {
                                if (ok) {
                                    m_docsReport = data;
                                    emit maintainChanged();
                                }
                            });
        m_backend->httpJson(QStringLiteral("GET"), base + QStringLiteral("/api/pending"), {}, 15000,
                            [this](bool ok, int, const QVariantMap &data) {
                                if (ok) {
                                    m_pendingBooks = data.value(QStringLiteral("items")).toList();
                                    emit maintainChanged();
                                }
                            });
    });
}

void OpsController::runMaintain(const QString &action) {
    if (action == QLatin1String("reconcile"))
        callApi(QStringLiteral("POST"), QStringLiteral("/api/sync/reconcile"), {});
    else if (action == QLatin1String("expand"))
        callApi(QStringLiteral("POST"), QStringLiteral("/api/sync/expand"), {});
    else if (action == QLatin1String("split"))
        callApi(QStringLiteral("POST"), QStringLiteral("/api/split/run"), {});
    else
        callApi(QStringLiteral("POST"), QStringLiteral("/api/maintain"), {{QStringLiteral("action"), action}});
}

void OpsController::runDocsCheck() {
    callApi(QStringLiteral("POST"), QStringLiteral("/api/docs/run"), {});
}

void OpsController::reconcileCold() {
    callApi(QStringLiteral("POST"), QStringLiteral("/api/cold/reconcile"), {});
}

void OpsController::refreshMobile() {
    withBase([this](const QString &base) {
        m_backend->httpJson(QStringLiteral("GET"), base + QStringLiteral("/api/mobile/status"), {}, 15000,
                            [this](bool ok, int, const QVariantMap &data) {
                                if (ok) {
                                    m_mobileStatus = data;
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
                            [this, cleanRoute](bool ok, int, const QVariantMap &data) {
                                m_busy = false;
                                if (!ok) {
                                    const QString err = data.value(QStringLiteral("error")).toString();
                                    m_lastActionMessage = err;
                                    m_backend->showToast(err.isEmpty() ? QStringLiteral("操作失败") : err, true);
                                } else {
                                    const QString jid = data.value(QStringLiteral("job_id")).toString();
                                    m_lastActionMessage = jid.isEmpty() ? QStringLiteral("操作已提交")
                                                                        : QStringLiteral("已创建任务 %1").arg(jid);
                                    m_backend->showToast(m_lastActionMessage);
                                }
                                emit stateChanged();
                                emit apiResponded(cleanRoute, ok, data);
                                if (cleanRoute.contains(QLatin1String("/jobs")) || !data.value(QStringLiteral("job_id")).toString().isEmpty())
                                    refreshJobs();
                                if (cleanRoute.contains(QLatin1String("/import")))
                                    refreshInbox();
                                if (cleanRoute.contains(QLatin1String("/ledger")))
                                    refreshLedger();
                                if (cleanRoute.contains(QLatin1String("/cold")) || cleanRoute.contains(QLatin1String("/docs")))
                                    refreshMaintain();
                            });
    });
}
