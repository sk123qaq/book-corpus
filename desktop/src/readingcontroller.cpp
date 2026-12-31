#include "readingcontroller.h"

#include "backend.h"

#include <QSet>
#include <QUrl>

#include <algorithm>

ReadingController::ReadingController(Backend *backend, QObject *parent) : QObject(parent), m_backend(backend) {
    loadDefaultSwitches();
    loadDefaultToolbar();
    connect(m_backend, &Backend::workspaceChanged, this, &ReadingController::resetState);
    connect(m_backend, &Backend::openBookRequested, this, &ReadingController::openBook);
    connect(m_backend, &Backend::libraryDataChanged, this, [this] {
        m_shelfDirty = true;
        m_catalogDirty = true;
        if (m_backend->activeTab() == QLatin1String("reading") && m_backend->gatewayReady()
            && m_backend->hasValidWorkspace()) {
            if (m_viewMode == QLatin1String("catalog"))
                refreshCatalog();
            else
                refreshShelf();
        }
    });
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

void ReadingController::loadDefaultToolbar() {
    m_chapterToolbar = {
        QVariantMap{{QStringLiteral("action"), QStringLiteral("explain")}, {QStringLiteral("label"), QStringLiteral("说透这句")}},
        QVariantMap{{QStringLiteral("action"), QStringLiteral("translate")}, {QStringLiteral("label"), QStringLiteral("词义/译注")}},
        QVariantMap{{QStringLiteral("action"), QStringLiteral("critique")}, {QStringLiteral("label"), QStringLiteral("拆解前提")}},
        QVariantMap{{QStringLiteral("action"), QStringLiteral("ask")}, {QStringLiteral("label"), QStringLiteral("问这段")}},
    };
}

bool ReadingController::canPinResult() const {
    return !m_toolRunning && m_toolError.isEmpty() && !m_toolResult.isEmpty();
}

void ReadingController::openCompanionIfNeeded() {
    if (!m_companionPanelOpen) {
        m_companionPanelOpen = true;
        emit stateChanged();
    }
}

void ReadingController::resetState() {
    m_baseUrl.clear();
    m_viewMode = QStringLiteral("shelf");
    m_shelfDirty = false;
    m_catalogDirty = false;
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
    loadDefaultToolbar();
    m_assistNotes.clear();
    m_activeSelectionBlockIds.clear();
    m_activeSelectionText.clear();
    m_activeToolScope = QStringLiteral("chapter");
    m_activeToolQuestion.clear();
    m_pinning = false;
    m_chapterMapTerms.clear();
    m_chapterTerms.clear();
    m_chapterTermDefs.clear();
    m_chapterParas = 0;
    m_postTools.clear();
    m_blueprints.clear();
    m_cachedTools.clear();
    ++m_toolReqGen;
    m_toolRunning = false;
    m_activeToolKey.clear();
    m_activeToolLabel.clear();
    m_toolResult.clear();
    m_toolError.clear();
    m_recordsLogs.clear();
    m_recordsSummary.clear();
    emit shelfChanged();
    emit catalogChanged();
    emit bookChanged();
    emit chapterChanged();
    emit assistNotesChanged();
    emit selectionChanged();
    emit toolResultChanged();
    emit recordsChanged();
    emit stateChanged();
}

void ReadingController::setViewMode(const QString &mode) {
    if (m_viewMode == mode)
        return;
    m_viewMode = mode;
    emit stateChanged();
    if (mode == QLatin1String("shelf") && (m_shelfBooks.isEmpty() || m_shelfDirty))
        refreshShelf();
    else if (mode == QLatin1String("catalog") && (m_catalogBooks.isEmpty() || m_catalogDirty))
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

void ReadingController::setShowPins(bool show) {
    if (m_showPins == show)
        return;
    m_showPins = show;
    emit assistNotesChanged();
}

void ReadingController::setSelection(const QStringList &blockIds, const QString &text) {
    QStringList cleanIds;
    for (const QString &id : blockIds) {
        const QString t = id.trimmed();
        if (!t.isEmpty() && !cleanIds.contains(t))
            cleanIds.append(t);
    }
    const QString cleanText = text.trimmed();
    if (m_activeSelectionBlockIds == cleanIds && m_activeSelectionText == cleanText)
        return;
    m_activeSelectionBlockIds = cleanIds;
    m_activeSelectionText = cleanText;
    emit selectionChanged();
}

void ReadingController::clearSelection() {
    if (m_activeSelectionBlockIds.isEmpty() && m_activeSelectionText.isEmpty())
        return;
    m_activeSelectionBlockIds.clear();
    m_activeSelectionText.clear();
    emit selectionChanged();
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
        if (m_shelfBooks.isEmpty() || m_shelfDirty)
            refreshShelf();
        if (m_viewMode == QLatin1String("catalog") && (m_catalogBooks.isEmpty() || m_catalogDirty))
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
                                m_shelfDirty = false;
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
                                m_catalogDirty = false;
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
    m_chapterMapTerms.clear();
    m_chapterTerms.clear();
    m_chapterTermDefs.clear();
    m_assistNotes.clear();
    m_activeSelectionBlockIds.clear();
    m_activeSelectionText.clear();
    m_activeToolScope = QStringLiteral("chapter");
    m_activeToolQuestion.clear();
    m_pinning = false;
    m_cachedTools.clear();
    ++m_toolReqGen;
    m_toolRunning = false;
    m_activeToolKey.clear();
    m_activeToolLabel.clear();
    m_toolResult.clear();
    m_toolError.clear();
    updateChapterUrl();
    fetchChapterMeta(m_selectedUid, chapterNum);
    emit assistNotesChanged();
    emit selectionChanged();
    emit toolResultChanged();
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
                                const QVariantList rawToolbar = data.value(QStringLiteral("toolbar")).toList();
                                QVariantList toolbar;
                                for (const QVariant &tv : rawToolbar) {
                                    const QVariantMap item = tv.toMap();
                                    const QString action = item.value(QStringLiteral("action")).toString().trimmed();
                                    if (!action.isEmpty() && action != QLatin1String("diagram"))
                                        toolbar.append(item);
                                }
                                if (toolbar.isEmpty())
                                    loadDefaultToolbar();
                                else
                                    m_chapterToolbar = toolbar;
                                m_assistNotes = data.value(QStringLiteral("assist_notes")).toList();
                                const QVariantMap cmap = data.value(QStringLiteral("chapter_map")).toMap();
                                m_chapterMapTerms = cmap.value(QStringLiteral("terms")).toList();
                                m_readingProfile = data.value(QStringLiteral("reading_profile")).toMap();
                                m_blueprints = m_readingProfile.value(QStringLiteral("blueprints")).toList();
                                m_postTools = m_readingProfile.value(QStringLiteral("post_tools")).toList();
                                rebuildChapterDerived();
                                for (const QVariant &pt : m_postTools) {
                                    const QString key = pt.toMap().value(QStringLiteral("key")).toString();
                                    if (!key.isEmpty() && !m_toolSwitches.contains(key))
                                        m_toolSwitches.insert(key, true);
                                }
                                emit assistNotesChanged();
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

        const QString cacheUrl = chUrl + QStringLiteral("/cached-tools");
        m_backend->httpJson(QStringLiteral("GET"), cacheUrl, {}, 10000,
                            [this, uid, chapterNum](bool ok, int, const QVariantMap &data) {
                                if (!ok || m_selectedUid != uid || m_selectedChapterNum != chapterNum)
                                    return;
                                QStringList cached;
                                for (const QVariant &v : data.value(QStringLiteral("cached_tools")).toList()) {
                                    const QString s = v.toString();
                                    if (!s.isEmpty() && !cached.contains(s))
                                        cached.append(s);
                                }
                                m_cachedTools = cached;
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

    // 行内术语与释义：优先取读中伴读 inline terms，再补读前词表与 chapter_map.terms；排除 concept_terms。
    const QString defaultBadge =
        m_readingProfile.value(QStringLiteral("term_badge")).toString().trimmed().isEmpty()
            ? QStringLiteral("背景与术语")
            : m_readingProfile.value(QStringLiteral("term_badge")).toString().trimmed();

    QSet<QString> conceptKeys;
    for (const QVariant &cv : m_companionDoc.value(QStringLiteral("concept_terms")).toList()) {
        const QString k = cv.toString().trimmed().toLower();
        if (!k.isEmpty())
            conceptKeys.insert(k);
    }

    QVariantMap defs;
    auto upsertDef = [&](const QString &rawKey, const QString &rawDef, const QString &rawLabel, int noteIdx) {
        const QString key = rawKey.trimmed();
        if (key.size() < 2)
            return;
        if (conceptKeys.contains(key.toLower()))
            return;
        const QString def = rawDef.trimmed();
        const QString label = rawLabel.trimmed().isEmpty() ? defaultBadge : rawLabel.trimmed();
        if (!defs.contains(key)) {
            defs.insert(key, QVariantMap{
                                 {QStringLiteral("key"), key},
                                 {QStringLiteral("def"), def},
                                 {QStringLiteral("label"), label},
                                 {QStringLiteral("noteIdx"), noteIdx},
                             });
        } else {
            QVariantMap cur = defs.value(key).toMap();
            if (cur.value(QStringLiteral("def")).toString().isEmpty() && !def.isEmpty())
                cur.insert(QStringLiteral("def"), def);
            if (cur.value(QStringLiteral("noteIdx"), -1).toInt() < 0 && noteIdx >= 0)
                cur.insert(QStringLiteral("noteIdx"), noteIdx);
            defs.insert(key, cur);
        }
    };

    const QVariantMap during = m_companionDoc.value(QStringLiteral("during")).toMap();
    const QVariantList notes = during.value(QStringLiteral("notes")).toList();
    for (int ni = 0; ni < notes.size(); ++ni) {
        for (const QVariant &tv : notes.at(ni).toMap().value(QStringLiteral("terms")).toList()) {
            const QVariantMap term = tv.toMap();
            if (term.contains(QStringLiteral("inline")) && !term.value(QStringLiteral("inline")).toBool())
                continue;
            upsertDef(term.value(QStringLiteral("key")).toString(), term.value(QStringLiteral("def")).toString(),
                      term.value(QStringLiteral("label")).toString(), ni);
        }
    }

    const QVariantMap pre = m_companionDoc.value(QStringLiteral("pre")).toMap();
    for (const QVariant &gv : pre.value(QStringLiteral("glossary")).toList()) {
        const QVariantMap g = gv.toMap();
        upsertDef(g.value(QStringLiteral("term")).toString(), g.value(QStringLiteral("def")).toString(),
                  defaultBadge, -1);
    }

    for (const QVariant &mv : m_chapterMapTerms) {
        const QVariantMap m = mv.toMap();
        upsertDef(m.value(QStringLiteral("term")).toString(), m.value(QStringLiteral("definition")).toString(),
                  defaultBadge, -1);
    }

    QStringList terms = defs.keys();
    std::sort(terms.begin(), terms.end(), [](const QString &a, const QString &b) { return a.size() > b.size(); });
    if (terms.size() > 64)
        terms = terms.mid(0, 64);
    m_chapterTerms = terms;
    m_chapterTermDefs = defs;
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

QString ReadingController::postToolCacheKey(const QString &readType, const QString &kind, const QString &key) {
    const QString effectiveRt = readType.trimmed().isEmpty() ? QStringLiteral("social") : readType.trimmed();
    const QString action = (kind == QLatin1String("diagram")) ? QStringLiteral("diagram") : key;
    const QString keyPart = (kind == QLatin1String("diagram")) ? key : action;
    return effectiveRt + QLatin1Char('_') + action + QLatin1Char('_') + keyPart;
}

bool ReadingController::isPostToolCached(const QString &kind, const QString &key) const {
    const QString rt = m_readingProfile.value(QStringLiteral("read_type")).toString();
    return m_cachedTools.contains(postToolCacheKey(rt, kind, key));
}

QString ReadingController::firstValidAnchorForResult(const QVariantMap &result, const QVariantList &blocks) {
    QSet<QString> valid;
    QString firstBlockId;
    for (const QVariant &bv : blocks) {
        const QString id = bv.toMap().value(QStringLiteral("id")).toString().trimmed();
        if (!id.isEmpty()) {
            if (firstBlockId.isEmpty())
                firstBlockId = id;
            valid.insert(id);
        }
    }
    auto pick = [&](const QVariantList &arr) -> QString {
        for (const QVariant &v : arr) {
            const QString id = v.toString().trimmed();
            if (!id.isEmpty() && valid.contains(id))
                return id;
        }
        return {};
    };
    const QVariantList directIds = result.value(QStringLiteral("block_ids")).toList();
    if (const QString hit = pick(directIds); !hit.isEmpty())
        return hit;

    const QVariantMap fig = result.value(QStringLiteral("figure")).toMap();
    const QVariantMap data = fig.value(QStringLiteral("data")).toMap();
    for (const QString &key : {QStringLiteral("nodes"), QStringLiteral("regimes"), QStringLiteral("highlights"),
                               QStringLiteral("points"), QStringLiteral("rows"), QStringLiteral("aftermath")}) {
        for (const QVariant &item : data.value(key).toList()) {
            const QVariantMap m = item.toMap();
            if (const QString hit = pick(m.value(QStringLiteral("blocks")).toList()); !hit.isEmpty())
                return hit;
            if (key == QLatin1String("rows")) {
                for (const QVariant &cv : m.value(QStringLiteral("cells")).toList()) {
                    if (const QString hit = pick(cv.toMap().value(QStringLiteral("blocks")).toList()); !hit.isEmpty())
                        return hit;
                }
            }
        }
    }
    for (const QVariant &qv : data.value(QStringLiteral("quadrants")).toList()) {
        for (const QVariant &it : qv.toMap().value(QStringLiteral("items")).toList()) {
            if (const QString hit = pick(it.toMap().value(QStringLiteral("blocks")).toList()); !hit.isEmpty())
                return hit;
        }
    }
    for (const QVariant &sec : fig.value(QStringLiteral("sections")).toList()) {
        for (const QVariant &it : sec.toMap().value(QStringLiteral("items")).toList()) {
            if (const QString hit = pick(it.toMap().value(QStringLiteral("blocks")).toList()); !hit.isEmpty())
                return hit;
        }
    }
    for (const QVariant &it : fig.value(QStringLiteral("items")).toList()) {
        if (const QString hit = pick(it.toMap().value(QStringLiteral("blocks")).toList()); !hit.isEmpty())
            return hit;
    }
    return firstBlockId.isEmpty() ? QStringLiteral("B01") : firstBlockId;
}

void ReadingController::clearToolResult() {
    ++m_toolReqGen;
    m_toolRunning = false;
    m_activeToolKey.clear();
    m_activeToolLabel.clear();
    m_activeToolScope = QStringLiteral("chapter");
    m_activeToolQuestion.clear();
    m_pinning = false;
    m_toolResult.clear();
    m_toolError.clear();
    emit toolResultChanged();
}

void ReadingController::submitAssistRequest(const QString &uid, int ch, int reqGen, const QVariantMap &body,
                                            const QString &rt, const QString &cleanKind, const QString &cleanKey,
                                            bool updateCacheKey) {
    withBase([this, uid, ch, reqGen, body, rt, cleanKind, cleanKey, updateCacheKey](const QString &base) {
        if (reqGen != m_toolReqGen || m_selectedUid != uid || m_selectedChapterNum != ch)
            return;
        m_backend->httpJson(
            QStringLiteral("POST"), base + QStringLiteral("/api/assist"), body, 180000,
            [this, uid, ch, reqGen, rt, cleanKind, cleanKey, updateCacheKey](bool ok, int, const QVariantMap &data) {
                if (reqGen != m_toolReqGen || m_selectedUid != uid || m_selectedChapterNum != ch)
                    return;
                m_toolRunning = false;
                if (!ok) {
                    const QString err = data.value(QStringLiteral("error")).toString();
                    m_toolError = err.isEmpty() ? QStringLiteral("生成失败，请稍后重试") : err;
                    m_backend->showToast(m_toolError, true);
                    emit toolResultChanged();
                    return;
                }
                m_toolResult = data;
                if (updateCacheKey) {
                    if (data.contains(QStringLiteral("cached_tools"))) {
                        QStringList cached;
                        for (const QVariant &v : data.value(QStringLiteral("cached_tools")).toList()) {
                            const QString s = v.toString();
                            if (!s.isEmpty() && !cached.contains(s))
                                cached.append(s);
                        }
                        m_cachedTools = cached;
                    }
                    const QString ckey = postToolCacheKey(rt, cleanKind, cleanKey);
                    if (!m_cachedTools.contains(ckey))
                        m_cachedTools.append(ckey);
                    emit chapterChanged();
                }
                emit toolResultChanged();
            });
    });
}

void ReadingController::runPostTool(const QString &kind, const QString &key, const QString &label, bool force) {
    if (m_selectedUid.isEmpty() || m_selectedChapterNum <= 0 || key.trimmed().isEmpty())
        return;
    const QString uid = m_selectedUid;
    const int ch = m_selectedChapterNum;
    const QString cleanKind = kind.trimmed();
    const QString cleanKey = key.trimmed();
    const QString rt = m_readingProfile.value(QStringLiteral("read_type")).toString();
    const QString subKind = m_readingProfile.value(QStringLiteral("sub_kind")).toString();
    const QString action = (cleanKind == QLatin1String("diagram")) ? QStringLiteral("diagram") : cleanKey;
    const QString blueprint = (cleanKind == QLatin1String("diagram")) ? cleanKey : QString();
    const int reqGen = ++m_toolReqGen;

    openCompanionIfNeeded();
    m_toolRunning = true;
    m_pinning = false;
    m_activeToolKey = cleanKind + QLatin1Char(':') + cleanKey;
    m_activeToolLabel = label.trimmed().isEmpty() ? cleanKey : label.trimmed();
    m_activeToolScope = QStringLiteral("chapter");
    m_activeToolQuestion.clear();
    m_toolError.clear();
    m_toolResult.clear();
    emit toolResultChanged();

    const QVariantMap body{
        {QStringLiteral("uid"), uid},
        {QStringLiteral("n"), ch},
        {QStringLiteral("action"), action},
        {QStringLiteral("blueprint"), blueprint},
        {QStringLiteral("scope"), QStringLiteral("chapter")},
        {QStringLiteral("read_type"), rt},
        {QStringLiteral("sub_kind"), subKind},
        {QStringLiteral("force"), force},
        {QStringLiteral("stream"), false},
    };
    submitAssistRequest(uid, ch, reqGen, body, rt, cleanKind, cleanKey, true);
}

void ReadingController::runSelectionAssist(const QString &action, const QString &label, const QStringList &blockIds,
                                           const QString &selectedText, const QString &question, bool force) {
    if (m_selectedUid.isEmpty() || m_selectedChapterNum <= 0)
        return;
    const QString cleanAction = action.trimmed();
    if (cleanAction.isEmpty())
        return;
    setSelection(blockIds, selectedText);
    const QString uid = m_selectedUid;
    const int ch = m_selectedChapterNum;
    const QString rt = m_readingProfile.value(QStringLiteral("read_type")).toString();
    const QString subKind = m_readingProfile.value(QStringLiteral("sub_kind")).toString();
    const QString cleanQ = question.trimmed();
    const int reqGen = ++m_toolReqGen;

    openCompanionIfNeeded();
    m_toolRunning = true;
    m_pinning = false;
    m_activeToolKey = QStringLiteral("selection:") + cleanAction;
    m_activeToolLabel = label.trimmed().isEmpty() ? cleanAction : label.trimmed();
    m_activeToolScope = QStringLiteral("selection");
    m_activeToolQuestion = cleanQ;
    m_toolError.clear();
    m_toolResult.clear();
    emit toolResultChanged();

    const QVariantMap body{
        {QStringLiteral("uid"), uid},
        {QStringLiteral("n"), ch},
        {QStringLiteral("action"), cleanAction},
        {QStringLiteral("blueprint"), QString()},
        {QStringLiteral("scope"), QStringLiteral("selection")},
        {QStringLiteral("block_ids"), m_activeSelectionBlockIds},
        {QStringLiteral("selected_text"), m_activeSelectionText},
        {QStringLiteral("question"), cleanQ},
        {QStringLiteral("read_type"), rt},
        {QStringLiteral("sub_kind"), subKind},
        {QStringLiteral("force"), force},
        {QStringLiteral("stream"), false},
    };
    submitAssistRequest(uid, ch, reqGen, body, rt, QStringLiteral("selection"), cleanAction, false);
}

void ReadingController::askCompanion(const QString &question, bool useSelection) {
    const QString q = question.trimmed();
    if (q.isEmpty() || m_selectedUid.isEmpty() || m_selectedChapterNum <= 0)
        return;
    if (useSelection && !m_activeSelectionBlockIds.isEmpty()) {
        runSelectionAssist(QStringLiteral("ask"), QStringLiteral("追问"), m_activeSelectionBlockIds,
                           m_activeSelectionText, q, false);
        return;
    }
    const QString uid = m_selectedUid;
    const int ch = m_selectedChapterNum;
    const QString rt = m_readingProfile.value(QStringLiteral("read_type")).toString();
    const QString subKind = m_readingProfile.value(QStringLiteral("sub_kind")).toString();
    const int reqGen = ++m_toolReqGen;

    openCompanionIfNeeded();
    m_toolRunning = true;
    m_pinning = false;
    m_activeToolKey = QStringLiteral("ext:ask");
    m_activeToolLabel = QStringLiteral("全章追问");
    m_activeToolScope = QStringLiteral("chapter");
    m_activeToolQuestion = q;
    m_toolError.clear();
    m_toolResult.clear();
    emit toolResultChanged();

    const QVariantMap body{
        {QStringLiteral("uid"), uid},
        {QStringLiteral("n"), ch},
        {QStringLiteral("action"), QStringLiteral("ask")},
        {QStringLiteral("blueprint"), QString()},
        {QStringLiteral("scope"), QStringLiteral("chapter")},
        {QStringLiteral("question"), q},
        {QStringLiteral("read_type"), rt},
        {QStringLiteral("sub_kind"), subKind},
        {QStringLiteral("force"), false},
        {QStringLiteral("stream"), false},
    };
    submitAssistRequest(uid, ch, reqGen, body, rt, QStringLiteral("ext"), QStringLiteral("ask"), false);
}

void ReadingController::switchActiveToolToChapter() {
    if (m_selectedUid.isEmpty() || m_selectedChapterNum <= 0)
        return;
    QString action = m_toolResult.value(QStringLiteral("action")).toString().trimmed();
    if (action.isEmpty()) {
        const int idx = m_activeToolKey.indexOf(QLatin1Char(':'));
        action = idx >= 0 ? m_activeToolKey.mid(idx + 1) : m_activeToolKey;
    }
    if (action.isEmpty())
        return;
    const QString label = m_activeToolLabel.isEmpty() ? action : m_activeToolLabel;
    const QString q = m_activeToolQuestion;
    clearSelection();
    if (action == QLatin1String("ask") && !q.isEmpty()) {
        askCompanion(q, false);
        return;
    }
    const QString uid = m_selectedUid;
    const int ch = m_selectedChapterNum;
    const QString rt = m_readingProfile.value(QStringLiteral("read_type")).toString();
    const QString subKind = m_readingProfile.value(QStringLiteral("sub_kind")).toString();
    const int reqGen = ++m_toolReqGen;

    openCompanionIfNeeded();
    m_toolRunning = true;
    m_pinning = false;
    m_activeToolKey = QStringLiteral("ext:") + action;
    m_activeToolLabel = label;
    m_activeToolScope = QStringLiteral("chapter");
    m_activeToolQuestion = q;
    m_toolError.clear();
    m_toolResult.clear();
    emit toolResultChanged();

    const QVariantMap body{
        {QStringLiteral("uid"), uid},
        {QStringLiteral("n"), ch},
        {QStringLiteral("action"), action},
        {QStringLiteral("blueprint"), QString()},
        {QStringLiteral("scope"), QStringLiteral("chapter")},
        {QStringLiteral("question"), q},
        {QStringLiteral("read_type"), rt},
        {QStringLiteral("sub_kind"), subKind},
        {QStringLiteral("force"), false},
        {QStringLiteral("stream"), false},
    };
    submitAssistRequest(uid, ch, reqGen, body, rt, QStringLiteral("ext"), action, q.isEmpty());
}

void ReadingController::pinCurrentResult() {
    if (!canPinResult() || m_pinning || m_selectedUid.isEmpty() || m_selectedChapterNum <= 0)
        return;
    const QString uid = m_selectedUid;
    const int ch = m_selectedChapterNum;
    const QVariantMap fig = m_toolResult.value(QStringLiteral("figure")).toMap();
    const QString rawTitle = fig.value(QStringLiteral("caption")).toString().trimmed();
    const bool isChapter = (m_toolResult.value(QStringLiteral("scope")).toString() == QLatin1String("chapter"))
                           || (m_activeToolScope == QLatin1String("chapter"));
    QString title = rawTitle;
    if (isChapter && !rawTitle.isEmpty() && !rawTitle.startsWith(QStringLiteral("全章")))
        title = QStringLiteral("全章 · ") + rawTitle;

    QStringList pinBlocks;
    for (const QVariant &bv : m_toolResult.value(QStringLiteral("block_ids")).toList()) {
        const QString s = bv.toString().trimmed();
        if (!s.isEmpty() && !pinBlocks.contains(s))
            pinBlocks.append(s);
    }
    if (pinBlocks.isEmpty()) {
        if (isChapter)
            pinBlocks.append(firstValidAnchorForResult(m_toolResult, m_chapterBlocks));
        else
            pinBlocks = m_activeSelectionBlockIds;
    }
    if (pinBlocks.isEmpty())
        pinBlocks.append(firstValidAnchorForResult(m_toolResult, m_chapterBlocks));

    const QString action = m_toolResult.value(QStringLiteral("action")).toString().trimmed().isEmpty()
                               ? QStringLiteral("explain")
                               : m_toolResult.value(QStringLiteral("action")).toString().trimmed();
    const QString selectedText = m_toolResult.value(QStringLiteral("selected_text")).toString().trimmed().isEmpty()
                                     ? (isChapter ? QStringLiteral("全章范围生成") : m_activeSelectionText)
                                     : m_toolResult.value(QStringLiteral("selected_text")).toString().trimmed();
    const QString question = m_toolResult.value(QStringLiteral("question")).toString().trimmed().isEmpty()
                                 ? m_activeToolQuestion
                                 : m_toolResult.value(QStringLiteral("question")).toString().trimmed();

    QVariantMap payload{
        {QStringLiteral("uid"), uid},
        {QStringLiteral("n"), ch},
        {QStringLiteral("action"), action},
        {QStringLiteral("title"), title},
        {QStringLiteral("block_ids"), pinBlocks},
        {QStringLiteral("selected_text"), selectedText},
        {QStringLiteral("question"), question},
        {QStringLiteral("content"), m_toolResult.value(QStringLiteral("content")).toString()},
        {QStringLiteral("diagram_html"), m_toolResult.value(QStringLiteral("diagram_html")).toString()},
        {QStringLiteral("figure"), fig.isEmpty() ? QVariant(QMetaType(QMetaType::Nullptr), nullptr) : QVariant(fig)},
    };

    m_pinning = true;
    emit toolResultChanged();
    withBase([this, uid, ch, payload, pinBlocks](const QString &base) {
        m_backend->httpJson(
            QStringLiteral("POST"), base + QStringLiteral("/api/assist/pin"), payload, 15000,
            [this, uid, ch, pinBlocks](bool ok, int, const QVariantMap &data) {
                if (m_selectedUid != uid || m_selectedChapterNum != ch)
                    return;
                m_pinning = false;
                if (!ok) {
                    const QString err = data.value(QStringLiteral("error")).toString();
                    m_backend->showToast(err.isEmpty() ? QStringLiteral("钉住失败，请稍后重试") : err, true);
                    emit toolResultChanged();
                    return;
                }
                m_assistNotes.append(data);
                QStringList savedIds;
                for (const QVariant &v : data.value(QStringLiteral("block_ids")).toList())
                    savedIds.append(v.toString());
                const QString anchor = !savedIds.isEmpty() ? savedIds.last() : (!pinBlocks.isEmpty() ? pinBlocks.last() : QString());
                m_backend->showToast(QStringLiteral("已钉住到正文旁"));
                emit assistNotesChanged();
                emit toolResultChanged();
                emit notePinned(data.value(QStringLiteral("id")).toString(), anchor);
            });
    });
}

void ReadingController::deleteAssistNote(const QString &noteId) {
    const QString cleanId = noteId.trimmed();
    if (cleanId.isEmpty() || m_selectedUid.isEmpty() || m_selectedChapterNum <= 0)
        return;
    const QString uid = m_selectedUid;
    const int ch = m_selectedChapterNum;
    withBase([this, uid, ch, cleanId](const QString &base) {
        const QString url = QStringLiteral("%1/api/assist/pin/%2/%3/%4")
                                .arg(base, QString::fromUtf8(QUrl::toPercentEncoding(uid)))
                                .arg(ch)
                                .arg(QString::fromUtf8(QUrl::toPercentEncoding(cleanId)));
        m_backend->httpJson(QStringLiteral("DELETE"), url, {}, 15000,
                            [this, uid, ch, cleanId](bool ok, int, const QVariantMap &data) {
                                if (m_selectedUid != uid || m_selectedChapterNum != ch)
                                    return;
                                if (!ok) {
                                    const QString err = data.value(QStringLiteral("error")).toString();
                                    m_backend->showToast(err.isEmpty() ? QStringLiteral("移除失败，请稍后重试") : err, true);
                                    return;
                                }
                                QVariantList kept;
                                for (const QVariant &nv : m_assistNotes) {
                                    if (nv.toMap().value(QStringLiteral("id")).toString() != cleanId)
                                        kept.append(nv);
                                }
                                m_assistNotes = kept;
                                m_backend->showToast(QStringLiteral("已移除旁批"));
                                emit assistNotesChanged();
                            });
    });
}

void ReadingController::generateCompanion(bool force) {
    if (m_selectedUid.isEmpty() || m_selectedChapterNum <= 0)
        return;
    m_generatingCompanion = true;
    emit chapterChanged();
    withBase([this, force](const QString &base) {
        const QString url = QStringLiteral("%1/api/chapter-companion/%2/%3")
                                .arg(base, QString::fromUtf8(QUrl::toPercentEncoding(m_selectedUid)))
                                .arg(m_selectedChapterNum);
        m_backend->httpJson(QStringLiteral("POST"), url,
                            {{QStringLiteral("read_type"), m_readingProfile.value(QStringLiteral("read_type")).toString()},
                             {QStringLiteral("sub_kind"), m_readingProfile.value(QStringLiteral("sub_kind")).toString()},
                             {QStringLiteral("force"), force}},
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
