#include "readingcontroller.h"

#include "backend.h"

#include <QUrl>

#include <algorithm>

ReadingController::ReadingController(Backend *backend, QObject *parent) : QObject(parent), m_backend(backend) {
    loadDefaultSwitches();
    connect(m_backend, &Backend::workspaceChanged, this, &ReadingController::resetState);
    connect(m_backend, &Backend::openBookRequested, this, &ReadingController::openBook);
}

void ReadingController::loadDefaultSwitches() {
    m_toolSwitches = {
        {QStringLiteral("companion_before"), true},
        {QStringLiteral("companion_during"), true},
        {QStringLiteral("companion_after"), true},
        {QStringLiteral("blueprints"), true},
        {QStringLiteral("inline_terms"), true},
        {QStringLiteral("footnotes"), true},
    };
}

void ReadingController::resetState() {
    m_baseUrl.clear();
    m_viewMode = QStringLiteral("shelf");
    m_shelfBooks.clear();
    m_shelfRecent.clear();
    m_filteredShelf.clear();
    m_shelfStats.clear();
    m_catalogBooks.clear();
    m_subjects.clear();
    m_selectedUid.clear();
    m_currentBook.clear();
    m_chapters.clear();
    m_selectedChapterNum = 0;
    m_selectedChapterUrl.clear();
    m_readingProfile.clear();
    m_companionDoc.clear();
    m_chapterInfo.clear();
    m_chapterBlocks.clear();
    m_chapterTerms.clear();
    m_chapterParas = 0;
    m_postTools.clear();
    m_blueprints.clear();
    m_recordsLogs.clear();
    m_recordsSummary.clear();
    emit shelfChanged();
    emit catalogChanged();
    emit bookChanged();
    emit chapterChanged();
    emit recordsChanged();
    emit stateChanged();
}

void ReadingController::setViewMode(const QString &mode) {
    if (m_viewMode == mode)
        return;
    m_viewMode = mode;
    emit stateChanged();
    if (mode == QLatin1String("shelf") && m_shelfBooks.isEmpty())
        refreshShelf();
    else if (mode == QLatin1String("catalog") && m_catalogBooks.isEmpty())
        refreshCatalog();
    else if (mode == QLatin1String("records"))
        refreshRecords();
}

void ReadingController::setChapterPanelOpen(bool open) {
    if (m_chapterPanelOpen == open)
        return;
    m_chapterPanelOpen = open;
    emit stateChanged();
}

void ReadingController::setCompanionPanelOpen(bool open) {
    if (m_companionPanelOpen == open)
        return;
    m_companionPanelOpen = open;
    emit stateChanged();
}

void ReadingController::setShelfQuery(const QString &query) {
    if (m_shelfQuery == query)
        return;
    m_shelfQuery = query;
    rebuildFilteredShelf();
}

void ReadingController::setCatalogQuery(const QString &query) {
    if (m_catalogQuery == query)
        return;
    m_catalogQuery = query;
    emit catalogChanged();
}

void ReadingController::setCatalogSubject(const QString &subject) {
    if (m_catalogSubject == subject)
        return;
    m_catalogSubject = subject;
    emit catalogChanged();
    refreshCatalog();
}

void ReadingController::rebuildFilteredShelf() {
    const QString q = m_shelfQuery.trimmed().toLower();
    m_filteredShelf.clear();
    for (const QVariant &item : m_shelfBooks) {
        const QVariantMap b = item.toMap();
        if (q.isEmpty()) {
            m_filteredShelf.append(b);
            continue;
        }
        const QString hay = (b.value(QStringLiteral("title")).toString() + QLatin1Char(' ')
                             + b.value(QStringLiteral("author")).toString() + QLatin1Char(' ')
                             + b.value(QStringLiteral("subject")).toString() + QLatin1Char(' ')
                             + b.value(QStringLiteral("uid")).toString())
                                .toLower();
        if (hay.contains(q))
            m_filteredShelf.append(b);
    }
    emit shelfChanged();
}

void ReadingController::withBase(std::function<void(const QString &)> fn) {
    if (!m_baseUrl.isEmpty()) {
        fn(m_baseUrl);
        return;
    }
    m_backend->ensureAppUrl(QStringLiteral("reading"),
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

void ReadingController::activate() {
    withBase([this](const QString &) {
        if (m_shelfBooks.isEmpty())
            refreshShelf();
        if (m_viewMode == QLatin1String("catalog") && m_catalogBooks.isEmpty())
            refreshCatalog();
        if (m_viewMode == QLatin1String("records"))
            refreshRecords();
    });
}

void ReadingController::refreshShelf() {
    withBase([this](const QString &base) {
        m_busy = true;
        emit stateChanged();
        m_backend->httpJson(QStringLiteral("GET"), base + QStringLiteral("/api/shelf"), {}, 20000,
                            [this](bool ok, int, const QVariantMap &data) {
                                m_busy = false;
                                if (!ok) {
                                    m_backend->showToast(data.value(QStringLiteral("error")).toString(), true);
                                    emit stateChanged();
                                    return;
                                }
                                m_shelfBooks = data.value(QStringLiteral("books")).toList();
                                m_shelfStats = data.value(QStringLiteral("stats")).toMap();
                                m_shelfRecent = data.value(QStringLiteral("recent")).toList();
                                rebuildFilteredShelf();
                                emit stateChanged();
                            });
    });
}

void ReadingController::refreshCatalog() {
    withBase([this](const QString &base) {
        QString url = base + QStringLiteral("/api/catalog");
        QStringList params;
        if (!m_catalogQuery.trimmed().isEmpty())
            params << QStringLiteral("q=") + QString::fromUtf8(QUrl::toPercentEncoding(m_catalogQuery.trimmed()));
        if (!m_catalogSubject.trimmed().isEmpty())
            params << QStringLiteral("subject=")
                          + QString::fromUtf8(QUrl::toPercentEncoding(m_catalogSubject.trimmed()));
        if (!params.isEmpty())
            url += QLatin1Char('?') + params.join(QLatin1Char('&'));

        m_backend->httpJson(QStringLiteral("GET"), url, {}, 20000,
                            [this](bool ok, int, const QVariantMap &data) {
                                if (!ok)
                                    return;
                                m_catalogBooks = data.value(QStringLiteral("books")).toList();
                                QStringList subs;
                                for (const QVariant &v : data.value(QStringLiteral("subjects")).toList()) {
                                    if (v.typeId() == QMetaType::QVariantMap)
                                        subs.append(v.toMap().value(QStringLiteral("name")).toString());
                                    else
                                        subs.append(v.toString());
                                }
                                if (subs.isEmpty() && m_catalogSubject.isEmpty()) {
                                    // 服务端无查询时 subjects 为空：从当前书目兜底推导（按出现次数降序）
                                    QHash<QString, int> counts;
                                    for (const QVariant &bv : m_catalogBooks) {
                                        const QString s = bv.toMap().value(QStringLiteral("subject")).toString();
                                        if (!s.isEmpty())
                                            counts[s]++;
                                    }
                                    QList<QPair<QString, int>> pairs;
                                    for (auto it = counts.constBegin(); it != counts.constEnd(); ++it)
                                        pairs.append({it.key(), it.value()});
                                    std::sort(pairs.begin(), pairs.end(),
                                              [](const QPair<QString, int> &a, const QPair<QString, int> &b) {
                                                  return a.second != b.second ? a.second > b.second : a.first < b.first;
                                              });
                                    for (const auto &pr : pairs)
                                        subs.append(pr.first);
                                }
                                if (!subs.isEmpty())
                                    m_subjects = subs;
                                emit catalogChanged();
                            });
    });
}

void ReadingController::refreshRecords() {
    withBase([this](const QString &base) {
        m_backend->httpJson(QStringLiteral("GET"), base + QStringLiteral("/api/records"), {}, 15000,
                            [this](bool ok, int, const QVariantMap &data) {
                                if (!ok)
                                    return;
                                m_recordsLogs = data.value(QStringLiteral("logs")).toList();
                                m_recordsSummary = data.value(QStringLiteral("summary")).toMap();
                                emit recordsChanged();
                            });
    });
}

void ReadingController::openBook(const QString &uid, int chapterNum) {
    const QString cleanUid = uid.trimmed();
    if (cleanUid.isEmpty())
        return;
    m_selectedUid = cleanUid;
    m_viewMode = QStringLiteral("reader");
    emit stateChanged();
    emit bookChanged();

    withBase([this, cleanUid, chapterNum](const QString &base) {
        m_busy = true;
        emit stateChanged();
        m_backend->httpJson(QStringLiteral("GET"),
                            base + QStringLiteral("/api/book/") + QString::fromUtf8(QUrl::toPercentEncoding(cleanUid)),
                            {}, 20000, [this, cleanUid, chapterNum](bool ok, int, const QVariantMap &data) {
                                m_busy = false;
                                if (!ok) {
                                    m_backend->showToast(data.value(QStringLiteral("error")).toString(), true);
                                    emit stateChanged();
                                    return;
                                }
                                m_currentBook = data.value(QStringLiteral("book")).toMap();
                                m_chapters = data.value(QStringLiteral("chapters")).toList();
                                emit bookChanged();
                                int target = chapterNum > 0 ? chapterNum : 1;
                                if (chapterNum <= 0 && !m_chapters.isEmpty())
                                    target = m_chapters.first().toMap().value(QStringLiteral("n")).toInt();
                                if (target <= 0)
                                    target = 1;
                                selectChapter(target);
                                emit stateChanged();
                            });
    });
}

void ReadingController::selectChapter(int chapterNum) {
    if (m_selectedUid.isEmpty() || chapterNum <= 0)
        return;
    m_selectedChapterNum = chapterNum;
    updateChapterUrl();
    fetchChapterMeta(m_selectedUid, chapterNum);
    emit chapterChanged();
}

QString ReadingController::chapterUrlFor(const QString &baseUrl, const QString &uid, int chapterNum) {
    const QString cleanUid = uid.trimmed();
    if (baseUrl.isEmpty() || cleanUid.isEmpty() || chapterNum <= 0)
        return {};
    const QString cleanBase = baseUrl.endsWith(QLatin1Char('/')) ? baseUrl.chopped(1) : baseUrl;
    const QString ch = QString::number(chapterNum).rightJustified(2, QLatin1Char('0'));
    return QStringLiteral("%1/chapter/%2/%3?desktop=1")
        .arg(cleanBase, QString::fromUtf8(QUrl::toPercentEncoding(cleanUid)), ch);
}

void ReadingController::updateChapterUrl() {
    m_selectedChapterUrl = chapterUrlFor(m_baseUrl, m_selectedUid, m_selectedChapterNum);
}

void ReadingController::fetchChapterMeta(const QString &uid, int chapterNum) {
    withBase([this, uid, chapterNum](const QString &base) {
        const QString chUrl = QStringLiteral("%1/api/chapter/%2/%3")
                                  .arg(base, QString::fromUtf8(QUrl::toPercentEncoding(uid)))
                                  .arg(chapterNum);
        m_backend->httpJson(QStringLiteral("GET"), chUrl, {}, 20000,
                            [this, uid, chapterNum](bool ok, int, const QVariantMap &data) {
                                if (!ok || m_selectedUid != uid || m_selectedChapterNum != chapterNum)
                                    return;
                                m_chapterInfo = data.value(QStringLiteral("chapter")).toMap();
                                m_chapterBlocks = data.value(QStringLiteral("blocks")).toList();
                                rebuildChapterDerived();
                                m_readingProfile = data.value(QStringLiteral("reading_profile")).toMap();
                                m_blueprints = m_readingProfile.value(QStringLiteral("blueprints")).toList();
                                m_postTools = m_readingProfile.value(QStringLiteral("post_tools")).toList();
                                for (const QVariant &pt : m_postTools) {
                                    const QString key = pt.toMap().value(QStringLiteral("key")).toString();
                                    if (!key.isEmpty() && !m_toolSwitches.contains(key))
                                        m_toolSwitches.insert(key, true);
                                }
                                emit switchesChanged();
                                emit chapterChanged();
                            });

        const QString cpUrl = chUrl + QStringLiteral("/companion");
        m_backend->httpJson(QStringLiteral("GET"), cpUrl, {}, 15000,
                            [this, uid, chapterNum](bool ok, int, const QVariantMap &data) {
                                if (!ok || m_selectedUid != uid || m_selectedChapterNum != chapterNum)
                                    return;
                                m_companionDoc = data.value(QStringLiteral("companion")).toMap();
                                rebuildChapterDerived();
                                emit chapterChanged();
                            });
    });
}

void ReadingController::rebuildChapterDerived() {
    // 段落数：正文类块（段落/引文/列表）计数，供纸面页眉统计。
    int paras = 0;
    for (const QVariant &bv : m_chapterBlocks) {
        const QString kind = bv.toMap().value(QStringLiteral("kind")).toString();
        if (kind == QLatin1String("paragraph") || kind == QLatin1String("quote") || kind == QLatin1String("list"))
            ++paras;
    }
    m_chapterParas = paras;

    // 行内术语：只取读中伴读的 inline terms（concept_terms 按生成口径不划线）。
    QStringList terms;
    const QVariantMap during = m_companionDoc.value(QStringLiteral("during")).toMap();
    for (const QVariant &nv : during.value(QStringLiteral("notes")).toList()) {
        for (const QVariant &tv : nv.toMap().value(QStringLiteral("terms")).toList()) {
            const QVariantMap term = tv.toMap();
            if (term.contains(QStringLiteral("inline")) && !term.value(QStringLiteral("inline")).toBool())
                continue;
            const QString key = term.value(QStringLiteral("key")).toString().trimmed();
            if (key.size() >= 2 && !terms.contains(key))
                terms.append(key);
        }
    }
    std::sort(terms.begin(), terms.end(), [](const QString &a, const QString &b) { return a.size() > b.size(); });
    if (terms.size() > 48)
        terms = terms.mid(0, 48);
    m_chapterTerms = terms;
}

bool ReadingController::toolEnabled(const QString &key) const {
    return m_toolSwitches.value(key, true).toBool();
}

void ReadingController::toggleTool(const QString &key) {
    if (key.isEmpty())
        return;
    const bool next = !toolEnabled(key);
    m_toolSwitches.insert(key, next);
    emit switchesChanged();
}

void ReadingController::generateCompanion() {
    if (m_selectedUid.isEmpty() || m_selectedChapterNum <= 0)
        return;
    m_generatingCompanion = true;
    emit chapterChanged();
    withBase([this](const QString &base) {
        const QString url = QStringLiteral("%1/api/chapter-companion/%2/%3")
                                .arg(base, QString::fromUtf8(QUrl::toPercentEncoding(m_selectedUid)))
                                .arg(m_selectedChapterNum);
        m_backend->httpJson(QStringLiteral("POST"), url,
                            {{QStringLiteral("read_type"), m_readingProfile.value(QStringLiteral("read_type")).toString()},
                             {QStringLiteral("sub_kind"), m_readingProfile.value(QStringLiteral("sub_kind")).toString()}},
                            180000, [this](bool ok, int, const QVariantMap &data) {
                                m_generatingCompanion = false;
                                if (!ok) {
                                    m_backend->showToast(data.value(QStringLiteral("error")).toString(), true);
                                } else {
                                    m_companionDoc = data.value(QStringLiteral("companion")).toMap();
                                    if (m_companionDoc.isEmpty())
                                        m_companionDoc = data;
                                    rebuildChapterDerived();
                                    m_backend->showToast(QStringLiteral("本章伴读稿已生成"));
                                }
                                emit chapterChanged();
                            });
    });
}

void ReadingController::generateChapterMap() {
    if (m_selectedUid.isEmpty() || m_selectedChapterNum <= 0)
        return;
    m_generatingCompanion = true;
    emit chapterChanged();
    withBase([this](const QString &base) {
        const QString url = QStringLiteral("%1/api/chapter-map/%2/%3")
                                .arg(base, QString::fromUtf8(QUrl::toPercentEncoding(m_selectedUid)))
                                .arg(m_selectedChapterNum);
        m_backend->httpJson(QStringLiteral("POST"), url, {}, 180000, [this](bool ok, int, const QVariantMap &data) {
            m_generatingCompanion = false;
            if (!ok) {
                m_backend->showToast(data.value(QStringLiteral("error")).toString(), true);
            } else {
                m_backend->showToast(QStringLiteral("章节导图已生成"));
                updateChapterUrl();
            }
            emit chapterChanged();
        });
    });
}
