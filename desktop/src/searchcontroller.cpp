#include "searchcontroller.h"

#include "backend.h"

#include <QClipboard>
#include <QGuiApplication>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QNetworkRequest>
#include <QRegularExpression>
#include <QSet>
#include <algorithm>
#include <QUrl>
#include <QUuid>

namespace {

int parseChapterNumber(const QString &path) {
    static const QRegularExpression numRe(QStringLiteral("(?:^|/)(\\d{1,4})_"));
    const auto m = numRe.match(path);
    return m.hasMatch() ? m.captured(1).toInt() : 0;
}

static QString markdownFromSections(const QVariantList &sections, const QString &headingPrefix) {
    QStringList buf;
    for (const QVariant &sv : sections) {
        const QVariantMap sec = sv.toMap();
        const QString heading = sec.value(QStringLiteral("heading")).toString().trimmed();
        const QString body = sec.value(QStringLiteral("body")).toString().trimmed();
        if (!heading.isEmpty() && !body.isEmpty())
            buf << (headingPrefix + heading + QStringLiteral("\n\n") + body);
        else if (!heading.isEmpty())
            buf << (headingPrefix + heading);
        else if (!body.isEmpty())
            buf << body;
    }
    return buf.join(QStringLiteral("\n\n"));
}

QString extractAnswerTextFromTurn(const QVariantMap &turn) {
    const QVariant ansVar = turn.value(QStringLiteral("answer"));
    if (ansVar.typeId() == QMetaType::QVariantMap) {
        const QVariantMap ans = ansVar.toMap();
        const QVariantList parts = ans.value(QStringLiteral("parts")).toList();
        if (!parts.isEmpty()) {
            QStringList buf;
            for (const QVariant &pv : parts) {
                const QVariantMap p = pv.toMap();
                if (const QString t = p.value(QStringLiteral("title")).toString().trimmed(); !t.isEmpty())
                    buf << QStringLiteral("## ") + t;
                if (const QString lead = p.value(QStringLiteral("lead")).toString().trimmed(); !lead.isEmpty())
                    buf << lead;
                const QVariantList pSecs = p.value(QStringLiteral("sections")).toList();
                if (!pSecs.isEmpty()) {
                    const QString secMd = markdownFromSections(pSecs, QStringLiteral("### "));
                    if (!secMd.isEmpty())
                        buf << secMd;
                } else {
                    if (const QString body = p.value(QStringLiteral("text")).toString().trimmed(); !body.isEmpty())
                        buf << body;
                    if (const QString body2 = p.value(QStringLiteral("answer")).toString().trimmed(); !body2.isEmpty())
                        buf << body2;
                }
            }
            if (!buf.isEmpty())
                return buf.join(QStringLiteral("\n\n"));
        }

        const QVariantList sections = ans.value(QStringLiteral("sections")).toList();
        const QVariantList dissent = ans.value(QStringLiteral("dissent")).toList();
        const QVariantList gap = ans.value(QStringLiteral("gap")).toList();
        if (!sections.isEmpty() || !dissent.isEmpty() || !gap.isEmpty()) {
            QStringList buf;
            if (const QString lead = ans.value(QStringLiteral("lead")).toString().trimmed(); !lead.isEmpty())
                buf << lead;
            if (!sections.isEmpty()) {
                const QString md = markdownFromSections(sections, QStringLiteral("### "));
                if (!md.isEmpty())
                    buf << md;
            }
            if (!dissent.isEmpty()) {
                const QString md = markdownFromSections(dissent, QStringLiteral("### "));
                if (!md.isEmpty())
                    buf << md;
            }
            if (!gap.isEmpty()) {
                const QString md = markdownFromSections(gap, QStringLiteral("### "));
                if (!md.isEmpty())
                    buf << md;
            }
            if (!buf.isEmpty())
                return buf.join(QStringLiteral("\n\n"));
        }

        if (const QString direct = ans.value(QStringLiteral("answer")).toString(); !direct.isEmpty())
            return direct;
        if (const QString summary = ans.value(QStringLiteral("summary")).toString(); !summary.isEmpty())
            return summary;
    }
    return turn.value(QStringLiteral("answer_partial")).toString();
}

} // namespace

SearchController::SearchController(Backend *backend, QObject *parent) : QObject(parent), m_backend(backend) {
    connect(m_backend, &Backend::workspaceChanged, this, &SearchController::resetState);
}

SearchController::~SearchController() {
    abortActiveStream();
}

void SearchController::resetState() {
    abortActiveStream();
    m_baseUrl.clear();
    m_sessions.clear();
    m_filteredSessions.clear();
    m_currentSessionId.clear();
    m_turns.clear();
    m_selectedTurnIndex = -1;
    m_streamAnswer.clear();
    m_streamStatus.clear();
    m_streamThinking.clear();
    m_lastError.clear();
    const bool hadScope = !m_scopedBookUid.isEmpty() || !m_scopedBookTitle.isEmpty();
    m_scopedBookUid.clear();
    m_scopedBookTitle.clear();
    emit sessionsChanged();
    emit sessionChanged();
    emit streamChanged();
    if (hadScope)
        emit bookScopeChanged();
    emit stateChanged();
}

void SearchController::abortActiveStream() {
    if (m_streamReply) {
        m_streamReply->abort();
        m_streamReply->deleteLater();
        m_streamReply = nullptr;
    }
    m_streaming = false;
    m_sseBuffer.clear();
}

QString SearchController::normalizeThinkingLevel(const QString &level) {
    const QString cleaned = level.trimmed().toLower();
    if (cleaned == QLatin1String("off") || cleaned == QLatin1String("none"))
        return QStringLiteral("none");
    if (cleaned == QLatin1String("low") || cleaned == QLatin1String("medium")
        || cleaned == QLatin1String("high") || cleaned == QLatin1String("xhigh")
        || cleaned == QLatin1String("max"))
        return cleaned;
    return QStringLiteral("low");
}

QString SearchController::backendThinkingLevel(const QString &level) {
    const QString normalized = normalizeThinkingLevel(level);
    return normalized == QLatin1String("none") ? QStringLiteral("off") : normalized;
}

void SearchController::setThinkingLevel(const QString &level) {
    const QString normalized = normalizeThinkingLevel(level);
    if (m_thinkingLevel == normalized)
        return;
    m_thinkingLevel = normalized;
    emit stateChanged();
}

void SearchController::setSessionQuery(const QString &query) {
    if (m_sessionQuery == query)
        return;
    m_sessionQuery = query;
    rebuildFilteredSessions();
}

void SearchController::setSelectedTurnIndex(int index) {
    if (index < -1 || index >= m_turns.size() || index == m_selectedTurnIndex)
        return;
    m_selectedTurnIndex = index;
    m_streamAnswer.clear();
    emit sessionChanged();
    emit streamChanged();
}

void SearchController::rebuildFilteredSessions() {
    const QString q = m_sessionQuery.trimmed().toLower();
    m_filteredSessions.clear();
    for (const QVariant &item : m_sessions) {
        const QVariantMap s = item.toMap();
        if (q.isEmpty()) {
            m_filteredSessions.append(s);
            continue;
        }
        const QString hay = (s.value(QStringLiteral("question")).toString() + QLatin1Char(' ')
                             + s.value(QStringLiteral("last_question")).toString() + QLatin1Char(' ')
                             + s.value(QStringLiteral("books")).toStringList().join(QLatin1Char(' ')))
                                .toLower();
        if (hay.contains(q))
            m_filteredSessions.append(s);
    }
    emit sessionsChanged();
}

QVariantMap SearchController::activeTurn() const {
    if (m_selectedTurnIndex >= 0 && m_selectedTurnIndex < m_turns.size())
        return m_turns.at(m_selectedTurnIndex).toMap();
    return {};
}

QVariantList SearchController::extractCardsFromTurn(const QVariantMap &turn) {
    const QVariantMap trace = turn.value(QStringLiteral("trace")).toMap();
    const QVariant cardsVar = trace.value(QStringLiteral("cards"));
    if (cardsVar.typeId() == QMetaType::QVariantList)
        return cardsVar.toList();
    if (cardsVar.typeId() == QMetaType::QVariantMap) {
        const QVariantMap cm = cardsVar.toMap();
        const QVariantList inner = cm.value(QStringLiteral("cards")).toList();
        return inner.isEmpty() ? cm.value(QStringLiteral("items")).toList() : inner;
    }
    return {};
}

QVariantMap SearchController::extractAnswerFromDoneEvent(const QVariantMap &event) {
    const QVariantMap data = event.value(QStringLiteral("data")).toMap();
    const QVariant ansVar = data.value(QStringLiteral("answer"));
    if (ansVar.typeId() == QMetaType::QVariantMap)
        return ansVar.toMap();
    if (!data.isEmpty()
        && (ansVar.typeId() == QMetaType::QString || data.contains(QStringLiteral("citations"))
            || data.contains(QStringLiteral("lead")))) {
        return data;
    }
    return {};
}

QVariantMap SearchController::buildTurnFromRunResponse(const QVariantMap &data) {
    QVariantMap trace = data;
    trace.remove(QStringLiteral("session"));
    trace.remove(QStringLiteral("session_id"));
    trace.remove(QStringLiteral("turn"));
    // related 顶层是本轮的跨书标记（server _write_turn 的 rel），保留；
    // trace.related_search 是候选与阈值元信息，同样保留给跨书面板。
    QVariantMap turn{
        {QStringLiteral("n"), data.value(QStringLiteral("turn")).toInt() > 0 ? data.value(QStringLiteral("turn")).toInt() : 1},
        {QStringLiteral("question"), data.value(QStringLiteral("question")).toString()},
        {QStringLiteral("trace"), trace},
        {QStringLiteral("related"), data.value(QStringLiteral("related")).toMap()},
        {QStringLiteral("answer_state"), QStringLiteral("pending")},
    };
    if (data.contains(QStringLiteral("relatedExcludeTitle")))
        turn.insert(QStringLiteral("relatedExcludeTitle"),
                    data.value(QStringLiteral("relatedExcludeTitle")).toString());
    return normalizeTurnSources(turn);
}

QString SearchController::sourceKeyOf(const QVariantMap &src) {
    return src.value(QStringLiteral("path")).toString() + QLatin1Char('|')
           + QString::number(src.value(QStringLiteral("line")).toInt());
}

namespace {

QVariantMap sourceMap(const QString &book, const QString &title, const QString &chapter,
                     const QString &path, int line) {
    return {
        {QStringLiteral("book"), book},
        {QStringLiteral("title"), title},
        {QStringLiteral("chapter"), chapter},
        {QStringLiteral("path"), path},
        {QStringLiteral("line"), line > 0 ? line : 1},
    };
}

bool sameSourceKeys(const QVariantList &a, const QVariantList &b) {
    if (a.size() != b.size())
        return false;
    for (const QVariant &v : a) {
        const QString k = SearchController::sourceKeyOf(v.toMap());
        bool found = false;
        for (const QVariant &w : b) {
            if (SearchController::sourceKeyOf(w.toMap()) == k) {
                found = true;
                break;
            }
        }
        if (!found)
            return false;
    }
    return true;
}

double turnRelatedThreshold(const QVariantMap &turn) {
    if (turn.contains(QStringLiteral("relatedThreshold")))
        return qBound(0.0, turn.value(QStringLiteral("relatedThreshold")).toDouble(), 0.95);
    const QVariantMap rel = turn.value(QStringLiteral("trace")).toMap().value(QStringLiteral("related_search")).toMap();
    if (rel.contains(QStringLiteral("threshold")))
        return qBound(0.0, rel.value(QStringLiteral("threshold")).toDouble(), 0.95);
    return 0.45;
}

bool turnIsRelated(const QVariantMap &turn) {
    if (turn.value(QStringLiteral("relatedMode")).toBool())
        return true;
    const QVariantMap rel = turn.value(QStringLiteral("trace")).toMap().value(QStringLiteral("related_search")).toMap();
    return rel.value(QStringLiteral("active")).toBool();
}

QVariantList relatedEffectiveSources(const QVariantMap &turn) {
    const double thr = turnRelatedThreshold(turn);
    const QStringList picks = turn.value(QStringLiteral("relatedPicks")).toStringList();
    QVariantList out;
    for (const QVariant &cv : SearchController::relatedCandidatesForTrace(turn.value(QStringLiteral("trace")).toMap())) {
        const QVariantMap c = cv.toMap();
        if (c.value(QStringLiteral("relevance")).toDouble() >= thr
            && picks.contains(c.value(QStringLiteral("book")).toString()))
            out.append(sourceMap(c.value(QStringLiteral("book")).toString(), c.value(QStringLiteral("title")).toString(),
                                 c.value(QStringLiteral("chapter")).toString(), c.value(QStringLiteral("path")).toString(),
                                 c.value(QStringLiteral("line")).toInt()));
        if (out.size() >= 10)
            break;
    }
    return out;
}

} // namespace

QVariantList SearchController::sourcesFromFocus(const QVariantMap &trace) {
    const QVariantMap focus = trace.value(QStringLiteral("focus")).toMap();
    QString path = focus.value(QStringLiteral("path")).toString();
    int line = focus.value(QStringLiteral("line")).toInt();
    if (path.isEmpty() && !focus.value(QStringLiteral("book")).toString().isEmpty()) {
        // focus exact 时常只有 book/title 无 path：落点在 result（同书时借其 path/line）
        const QVariantMap result = trace.value(QStringLiteral("result")).toMap();
        const QString rbook = result.value(QStringLiteral("book")).toString().isEmpty()
                                  ? result.value(QStringLiteral("uid")).toString()
                                  : result.value(QStringLiteral("book")).toString();
        if (rbook == focus.value(QStringLiteral("book")).toString()) {
            path = result.value(QStringLiteral("path")).toString();
            line = result.value(QStringLiteral("line")).toInt();
        }
    }
    if (path.isEmpty())
        return {};
    return {sourceMap(focus.value(QStringLiteral("book")).toString(), focus.value(QStringLiteral("title")).toString(),
                      focus.value(QStringLiteral("chapter")).toString(), path, line)};
}

QVariantList SearchController::sourcesFromResult(const QVariantMap &trace) {
    const QVariantMap result = trace.value(QStringLiteral("result")).toMap();
    const QString path = result.value(QStringLiteral("path")).toString();
    if (path.isEmpty())
        return {};
    QString book = result.value(QStringLiteral("book")).toString();
    if (book.isEmpty())
        book = result.value(QStringLiteral("uid")).toString();
    return {sourceMap(book, result.value(QStringLiteral("book_title")).toString()
                                   .isEmpty()
                               ? result.value(QStringLiteral("title")).toString()
                               : result.value(QStringLiteral("book_title")).toString(),
                      result.value(QStringLiteral("chapter")).toString(), path,
                      result.value(QStringLiteral("line")).toInt())};
}

QVariantList SearchController::cardSourcesFromTrace(const QVariantMap &trace) {
    QVariantList out;
    for (const QVariant &cv : extractCardsFromTurn({ {QStringLiteral("trace"), trace} })) {
        const QVariantMap c = cv.toMap();
        const QString path = c.value(QStringLiteral("path")).toString();
        if (path.isEmpty())
            continue;
        QString book = c.value(QStringLiteral("book")).toString();
        if (book.isEmpty())
            book = c.value(QStringLiteral("uid")).toString();
        out.append(sourceMap(book, c.value(QStringLiteral("title")).toString(),
                             c.value(QStringLiteral("chapter")).toString(), path,
                             c.value(QStringLiteral("line")).toInt()));
    }
    return out;
}

QVariantList SearchController::defaultSourcesForTrace(const QVariantMap &trace) {
    const QVariantList focus = sourcesFromFocus(trace);
    if (!focus.isEmpty()) {
        QVariantList out = focus;
        const QString focusBook = focus.first().toMap().value(QStringLiteral("book")).toString();
        const QVariantList ranking = trace.value(QStringLiteral("plan")).toMap().value(QStringLiteral("ranking")).toList();
        for (const QVariant &rv : ranking) {
            const QVariantMap r = rv.toMap();
            const QString book = r.value(QStringLiteral("uid")).toString().isEmpty()
                                     ? r.value(QStringLiteral("book")).toString()
                                     : r.value(QStringLiteral("uid")).toString();
            const QString path = r.value(QStringLiteral("best_path")).toString();
            if (book == focusBook || path.isEmpty())
                continue;
            out.append(sourceMap(book, r.value(QStringLiteral("title")).toString(), QStringLiteral(""), path,
                                 r.value(QStringLiteral("best_line")).toInt()));
            if (out.size() >= 10)
                break;
        }
        return out;
    }
    const QVariantList top = sourcesFromResult(trace);
    if (!top.isEmpty())
        return top;
    const QVariantList cards = cardSourcesFromTrace(trace);
    return cards.isEmpty() ? QVariantList{} : QVariantList{cards.first()};
}

QVariantList SearchController::bookChoicesForTurn(const QVariantMap &turn) {
    const QVariantMap trace = turn.value(QStringLiteral("trace")).toMap();
    const QVariantList focus = sourcesFromFocus(trace);
    const QVariantList top = sourcesFromResult(trace);
    const QString focusKey = focus.isEmpty() ? QString() : sourceKeyOf(focus.first().toMap());
    const QString topKey = top.isEmpty() ? QString() : sourceKeyOf(top.first().toMap());
    const QVariantList chosen = turn.value(QStringLiteral("sources")).toList();

    QVariantList rows;
    QSet<QString> seen;
    auto push = [&](const QVariantMap &src, const QString &role, bool locked) {
        const QString key = sourceKeyOf(src);
        if (key == QLatin1String("|1") || seen.contains(key))
            return;
        seen.insert(key);
        bool selected = false;
        for (const QVariant &cv : chosen) {
            if (sourceKeyOf(cv.toMap()) == key) {
                selected = true;
                break;
            }
        }
        rows.append(QVariantMap{
            {QStringLiteral("source"), src},
            {QStringLiteral("role"), role},
            {QStringLiteral("locked"), locked},
            {QStringLiteral("selected"), selected},
        });
    };
    if (!focus.isEmpty())
        push(focus.first().toMap(), QStringLiteral("focus"), true);
    for (const QVariant &sv : chosen) {
        const QVariantMap s = sv.toMap();
        const QString key = sourceKeyOf(s);
        const QString role = key == focusKey ? QStringLiteral("focus") : (key == topKey ? QStringLiteral("top") : QStringLiteral("card"));
        push(s, role, role == QLatin1String("focus"));
    }
    if (!top.isEmpty())
        push(top.first().toMap(), QStringLiteral("top"), false);
    for (const QVariant &sv : cardSourcesFromTrace(trace))
        push(sv.toMap(), QStringLiteral("card"), false);
    return rows;
}

QVariantList SearchController::relatedCandidatesForTrace(const QVariantMap &trace) {
    const QVariantMap plan = trace.value(QStringLiteral("plan")).toMap();
    QHash<QString, QVariantMap> chByBook;
    for (const QVariant &cv : plan.value(QStringLiteral("chapters")).toList()) {
        const QVariantMap ch = cv.toMap();
        const QString book = ch.value(QStringLiteral("book")).toString().isEmpty()
                                 ? ch.value(QStringLiteral("uid")).toString()
                                 : ch.value(QStringLiteral("book")).toString();
        if (!book.isEmpty())
            chByBook.insert(book, ch);
    }
    QVariantList out;
    QSet<QString> seen;
    for (const QVariant &rv : plan.value(QStringLiteral("ranking")).toList()) {
        const QVariantMap r = rv.toMap();
        const QString book = r.value(QStringLiteral("uid")).toString().isEmpty()
                                 ? r.value(QStringLiteral("book")).toString()
                                 : r.value(QStringLiteral("uid")).toString();
        if (book.isEmpty() || seen.contains(book))
            continue;
        const QVariantMap chEntry = chByBook.value(book);
        const QVariantList selList = chEntry.value(QStringLiteral("selected")).toList();
        const QVariantMap sel = selList.isEmpty() ? QVariantMap{} : selList.first().toMap();
        QString path = sel.value(QStringLiteral("chapter_path")).toString();
        if (path.isEmpty())
            path = r.value(QStringLiteral("best_path")).toString();
        if (path.isEmpty())
            continue;
        seen.insert(book);
        int line = sel.value(QStringLiteral("line")).toInt();
        if (line <= 0)
            line = r.value(QStringLiteral("best_line")).toInt();
        double rel = r.value(QStringLiteral("relevance")).toDouble();
        out.append(QVariantMap{
            {QStringLiteral("book"), book},
            {QStringLiteral("title"), r.value(QStringLiteral("title")).toString().isEmpty() ? book : r.value(QStringLiteral("title")).toString()},
            {QStringLiteral("chapter"), sel.value(QStringLiteral("chapter_title")).toString()},
            {QStringLiteral("path"), path},
            {QStringLiteral("line"), line > 0 ? line : 1},
            {QStringLiteral("relevance"), qBound(0.0, rel, 1.0)},
            {QStringLiteral("score"), r.value(QStringLiteral("score")).toDouble()},
            {QStringLiteral("snippet"), sel.value(QStringLiteral("snippet")).toString().isEmpty()
                                            ? r.value(QStringLiteral("best_text")).toString()
                                            : sel.value(QStringLiteral("snippet")).toString()},
        });
    }
    std::sort(out.begin(), out.end(), [](const QVariant &a, const QVariant &b) {
        const QVariantMap ma = a.toMap(), mb = b.toMap();
        const double ra = ma.value(QStringLiteral("relevance")).toDouble();
        const double rb = mb.value(QStringLiteral("relevance")).toDouble();
        if (ra != rb)
            return ra > rb;
        return ma.value(QStringLiteral("score")).toDouble() > mb.value(QStringLiteral("score")).toDouble();
    });
    return out;
}

QVariantMap SearchController::normalizeTurnSources(QVariantMap turn) {
    const QVariantMap trace = turn.value(QStringLiteral("trace")).toMap();
    const bool related = turnIsRelated(turn);
    turn.insert(QStringLiteral("relatedMode"), related);
    if (related) {
        const double thr = turnRelatedThreshold(turn);
        turn.insert(QStringLiteral("relatedThreshold"), thr);
        const QVariantList candidates = relatedCandidatesForTrace(trace);
        QStringList qualifiedUids;
        for (const QVariant &cv : candidates) {
            const QVariantMap c = cv.toMap();
            if (c.value(QStringLiteral("relevance")).toDouble() >= thr)
                qualifiedUids.append(c.value(QStringLiteral("book")).toString());
        }
        if (!turn.contains(QStringLiteral("relatedPicks")))
            turn.insert(QStringLiteral("relatedPicks"), qualifiedUids.mid(0, 10));
        if (!turn.contains(QStringLiteral("relatedAnswerUids"))) {
            const QVariantList eff = relatedEffectiveSources(turn);
            QStringList uids;
            for (const QVariant &sv : eff)
                uids.append(sv.toMap().value(QStringLiteral("book")).toString());
            turn.insert(QStringLiteral("relatedAnswerUids"), uids);
        }
        turn.insert(QStringLiteral("sources"), relatedEffectiveSources(turn));
        if (!turn.contains(QStringLiteral("answerSources")))
            turn.insert(QStringLiteral("answerSources"), relatedEffectiveSources(turn));
    } else {
        // 已保存回答的真实书单在 answer.sources（网页 savedSources 同口径），优先于重算默认书单
        QVariantList savedSources;
        for (const QVariant &sv : turn.value(QStringLiteral("answer")).toMap().value(QStringLiteral("sources")).toList()) {
            const QVariantMap s = sv.toMap();
            if (s.value(QStringLiteral("path")).toString().isEmpty())
                continue;
            QString book = s.value(QStringLiteral("book")).toString();
            if (book.isEmpty())
                book = s.value(QStringLiteral("uid")).toString();
            savedSources.append(sourceMap(book, s.value(QStringLiteral("title")).toString(),
                                          s.value(QStringLiteral("chapter")).toString(),
                                          s.value(QStringLiteral("path")).toString(),
                                          s.value(QStringLiteral("line")).toInt()));
        }
        if (!savedSources.isEmpty() && !turn.contains(QStringLiteral("sources")))
            turn.insert(QStringLiteral("sources"), savedSources);
        if (!turn.contains(QStringLiteral("sources")))
            turn.insert(QStringLiteral("sources"), defaultSourcesForTrace(trace));
        if (!turn.contains(QStringLiteral("answerSources")))
            turn.insert(QStringLiteral("answerSources"), turn.value(QStringLiteral("sources")).toList());
    }
    return turn;
}

QVariantList SearchController::activeCards() const {
    return extractCardsFromTurn(activeTurn());
}

QVariantList SearchController::activeCitations() const {
    const QVariantMap turn = activeTurn();
    const QVariantMap ans = turn.value(QStringLiteral("answer")).toMap();
    QVariantList out = ans.value(QStringLiteral("citations")).toList();
    if (out.isEmpty()) {
        for (const QVariant &pv : ans.value(QStringLiteral("parts")).toList()) {
            for (const QVariant &cv : pv.toMap().value(QStringLiteral("citations")).toList())
                out.append(cv);
        }
    }
    return out;
}

QString SearchController::activeAnswerText() const {
    if (!m_streamAnswer.isEmpty())
        return m_streamAnswer;
    return extractAnswerTextFromTurn(activeTurn());
}

QVariantList SearchController::bookChoices() const {
    return bookChoicesForTurn(activeTurn());
}

int SearchController::chosenBookCount() const {
    if (relatedMode())
        return relatedChosenCount();
    return activeTurn().value(QStringLiteral("sources")).toList().size();
}

int SearchController::answerBookCount() const {
    const QVariantMap turn = activeTurn();
    if (turnIsRelated(turn))
        return turn.value(QStringLiteral("relatedAnswerUids")).toStringList().size();
    const QVariantList used = turn.value(QStringLiteral("answerSources")).toList();
    if (!used.isEmpty())
        return used.size();
    return turn.value(QStringLiteral("answer")).toMap().value(QStringLiteral("sources")).toList().size();
}

bool SearchController::booksStale() const {
    if (relatedMode())
        return relatedBooksStale();
    if (m_streaming || activeAnswerText().isEmpty())
        return false;
    const QVariantMap turn = activeTurn();
    const QVariantList used = turn.value(QStringLiteral("answerSources")).toList();
    return !used.isEmpty() && !sameSourceKeys(turn.value(QStringLiteral("sources")).toList(), used);
}

bool SearchController::relatedMode() const {
    return turnIsRelated(activeTurn());
}

double SearchController::relatedThreshold() const {
    return turnRelatedThreshold(activeTurn());
}

QVariantList SearchController::relatedQualified() const {
    const double thr = turnRelatedThreshold(activeTurn());
    const QStringList picks = activeTurn().value(QStringLiteral("relatedPicks")).toStringList();
    QVariantList out;
    for (const QVariant &cv : relatedCandidatesForTrace(activeTurn().value(QStringLiteral("trace")).toMap())) {
        QVariantMap c = cv.toMap();
        if (c.value(QStringLiteral("relevance")).toDouble() >= thr) {
            c.insert(QStringLiteral("picked"), picks.contains(c.value(QStringLiteral("book")).toString()));
            out.append(c);
        }
    }
    return out;
}

QVariantList SearchController::relatedBelow() const {
    const double thr = turnRelatedThreshold(activeTurn());
    QVariantList out;
    for (const QVariant &cv : relatedCandidatesForTrace(activeTurn().value(QStringLiteral("trace")).toMap())) {
        if (cv.toMap().value(QStringLiteral("relevance")).toDouble() < thr)
            out.append(cv);
    }
    return out;
}

QString SearchController::relatedSummary() const {
    const QVariantMap turn = activeTurn();
    const QVariantList candidates = relatedCandidatesForTrace(turn.value(QStringLiteral("trace")).toMap());
    if (candidates.isEmpty())
        return QStringLiteral("全库其他书中没有命中相关内容");
    const int thrPct = qRound(turnRelatedThreshold(turn) * 100);
    const QVariantList qualified = relatedQualified();
    const int chosen = relatedChosenCount();
    if (qualified.isEmpty()) {
        const int topPct = qRound(candidates.first().toMap().value(QStringLiteral("relevance")).toDouble() * 100);
        return QStringLiteral("当前阈值 ≥ %1% 下筛出 0 本达标（候选共 %2 本，最高相关性 %3%）。")
            .arg(thrPct).arg(candidates.size()).arg(topPct);
    }
    if (qualified.size() > 10)
        return QStringLiteral("已按相关性从高到低降序排列，当前阈值 ≥ %1% 筛出 %2 本 · 已选前 %3 本参与回答（上限 10 本）。")
            .arg(thrPct).arg(qualified.size()).arg(chosen);
    if (qualified.size() == 1)
        return QStringLiteral("已按相关性降序排列，当前阈值 ≥ %1% 筛出 1 本 · 将从这 1 本书回答。").arg(thrPct);
    return QStringLiteral("已按相关性从高到低降序排列，当前阈值 ≥ %1% 筛出 %2 本 · 已选 %3 本参与回答。")
        .arg(thrPct).arg(qualified.size()).arg(chosen);
}

QString SearchController::relatedExcludeText() const {
    const QVariantMap turn = activeTurn();
    const QString title = turn.value(QStringLiteral("relatedExcludeTitle")).toString();
    if (!title.isEmpty())
        return QStringLiteral("已排除《%1》及原段落").arg(title);
    const QVariantMap rel = turn.value(QStringLiteral("trace")).toMap().value(QStringLiteral("related_search")).toMap();
    if (!rel.value(QStringLiteral("exclude_books")).toList().isEmpty())
        return QStringLiteral("已排除原书及原段落");
    return QStringLiteral("已排除原段落");
}

int SearchController::relatedRecoveryPct() const {
    const QVariantList candidates = relatedCandidatesForTrace(activeTurn().value(QStringLiteral("trace")).toMap());
    if (candidates.isEmpty())
        return 0;
    const int topPct = qRound(candidates.first().toMap().value(QStringLiteral("relevance")).toDouble() * 100);
    return (topPct / 5) * 5;
}

int SearchController::relatedChosenCount() const {
    return relatedEffectiveSources(activeTurn()).size();
}

bool SearchController::relatedBooksStale() const {
    if (!relatedMode() || m_streaming || activeAnswerText().isEmpty())
        return false;
    const QVariantMap turn = activeTurn();
    const QStringList answerUids = turn.value(QStringLiteral("relatedAnswerUids")).toStringList();
    if (answerUids.isEmpty())
        return false;
    QStringList eff;
    for (const QVariant &sv : relatedEffectiveSources(turn))
        eff.append(sv.toMap().value(QStringLiteral("book")).toString());
    if (eff.size() != answerUids.size())
        return true;
    for (const QString &u : eff) {
        if (!answerUids.contains(u))
            return true;
    }
    return false;
}

namespace {

QString relatedAnswerQuestion(const QVariantMap &turn) {
    return QStringLiteral("请结合选中的这几本书原文，对比、补充或阐释与下面选段相关的论述：「%1」")
               .arg(turn.value(QStringLiteral("question")).toString())
               .left(300);
}

} // namespace

void SearchController::setRelatedThresholdValue(double value) {
    if (m_selectedTurnIndex < 0 || m_selectedTurnIndex >= m_turns.size())
        return;
    QVariantMap turn = m_turns.at(m_selectedTurnIndex).toMap();
    if (!turnIsRelated(turn))
        return;
    turn.insert(QStringLiteral("relatedThreshold"), qBound(0.0, value, 0.95));
    turn.insert(QStringLiteral("sources"), relatedEffectiveSources(turn));
    m_turns[m_selectedTurnIndex] = turn;
    emit sessionChanged();
}

void SearchController::setRelatedThreshold(int pct) {
    setRelatedThresholdValue(pct / 100.0);
}

void SearchController::lowerRelatedThresholdToMax() {
    setRelatedThresholdValue(relatedRecoveryPct() / 100.0);
}

void SearchController::toggleBookChoice(const QString &sourceKey) {
    if (m_selectedTurnIndex < 0 || m_selectedTurnIndex >= m_turns.size())
        return;
    QVariantMap turn = m_turns.at(m_selectedTurnIndex).toMap();
    const QVariantList choices = bookChoicesForTurn(turn);
    QVariantMap found;
    for (const QVariant &cv : choices) {
        if (sourceKeyOf(cv.toMap().value(QStringLiteral("source")).toMap()) == sourceKey) {
            found = cv.toMap();
            break;
        }
    }
    if (found.isEmpty())
        return;
    if (found.value(QStringLiteral("locked")).toBool()) {
        m_backend->showToast(QStringLiteral("指定书固定入选"), true);
        return;
    }
    QVariantList sources = turn.value(QStringLiteral("sources")).toList();
    int at = -1;
    for (int i = 0; i < sources.size(); ++i) {
        if (sourceKeyOf(sources.at(i).toMap()) == sourceKey) {
            at = i;
            break;
        }
    }
    if (at >= 0) {
        if (sources.size() <= 1) {
            m_backend->showToast(QStringLiteral("至少留一本"), true);
            return;
        }
        sources.removeAt(at);
    } else {
        if (sources.size() >= 10) {
            m_backend->showToast(QStringLiteral("最多 10 本"), true);
            return;
        }
        sources.append(found.value(QStringLiteral("source")).toMap());
    }
    turn.insert(QStringLiteral("sources"), sources);
    m_turns[m_selectedTurnIndex] = turn;
    emit sessionChanged();
}

void SearchController::toggleAllBooks() {
    if (m_selectedTurnIndex < 0 || m_selectedTurnIndex >= m_turns.size())
        return;
    QVariantMap turn = m_turns.at(m_selectedTurnIndex).toMap();
    const QVariantList choices = bookChoicesForTurn(turn);
    const int selectable = qMin(choices.size(), 10);
    bool allOn = selectable > 0;
    for (int i = 0; i < selectable; ++i) {
        if (!choices.at(i).toMap().value(QStringLiteral("selected")).toBool())
            allOn = false;
    }
    QVariantList sources;
    if (allOn) {
        const QVariantList focus = sourcesFromFocus(turn.value(QStringLiteral("trace")).toMap());
        sources = !focus.isEmpty() ? focus : defaultSourcesForTrace(turn.value(QStringLiteral("trace")).toMap());
    } else {
        for (int i = 0; i < selectable; ++i)
            sources.append(choices.at(i).toMap().value(QStringLiteral("source")).toMap());
    }
    turn.insert(QStringLiteral("sources"), sources);
    m_turns[m_selectedTurnIndex] = turn;
    emit sessionChanged();
}

void SearchController::toggleRelatedPick(const QString &uid) {
    if (m_selectedTurnIndex < 0 || m_selectedTurnIndex >= m_turns.size() || uid.isEmpty())
        return;
    QVariantMap turn = m_turns.at(m_selectedTurnIndex).toMap();
    if (!turnIsRelated(turn))
        return;
    QStringList picks = turn.value(QStringLiteral("relatedPicks")).toStringList();
    if (picks.contains(uid)) {
        picks.removeAll(uid);
    } else {
        if (relatedEffectiveSources(turn).size() >= 10) {
            m_backend->showToast(QStringLiteral("最多 10 本"), true);
            return;
        }
        picks.append(uid);
    }
    turn.insert(QStringLiteral("relatedPicks"), picks);
    turn.insert(QStringLiteral("sources"), relatedEffectiveSources(turn));
    m_turns[m_selectedTurnIndex] = turn;
    emit sessionChanged();
}

void SearchController::reanswerWithChosen() {
    if (m_streaming || m_running)
        return;
    const QVariantMap turn = activeTurn();
    if (turn.isEmpty())
        return;
    if (turnIsRelated(turn)) {
        const QVariantList eff = relatedEffectiveSources(turn);
        if (eff.isEmpty()) {
            m_backend->showToast(QStringLiteral("当前阈值下没有达标书，无法重新回答"), true);
            return;
        }
        startAnswerStream(turn, false, false, eff, relatedAnswerQuestion(turn));
    } else {
        QVariantList sources;
        for (const QVariant &sv : turn.value(QStringLiteral("sources")).toList()) {
            if (!sv.toMap().value(QStringLiteral("path")).toString().isEmpty())
                sources.append(sv.toMap());
        }
        if (sources.isEmpty())
            return;
        startAnswerStream(turn, false, false, sources, {});
    }
}

void SearchController::startRelated(const QVariantMap &citation) {
    const QString uid = citation.value(QStringLiteral("uid")).toString().isEmpty()
                            ? citation.value(QStringLiteral("book")).toString()
                            : citation.value(QStringLiteral("uid")).toString();
    QString clean = citation.value(QStringLiteral("quote")).toString().simplified();
    if (uid.isEmpty() || clean.isEmpty()) {
        m_backend->showToast(QStringLiteral("请先选中一段有效正文"), true);
        return;
    }
    if (clean.size() > 120) {
        const QString cut = clean.left(120);
        const int punct = qMax(qMax(cut.lastIndexOf(QStringLiteral("。")), cut.lastIndexOf(QStringLiteral("，"))),
                                qMax(cut.lastIndexOf(QStringLiteral("；")), cut.lastIndexOf(QLatin1Char(' '))));
        clean = (punct >= 48 ? cut.left(punct) : cut).trimmed();
    }
    const QString title = citation.value(QStringLiteral("book_title")).toString().isEmpty()
                              ? citation.value(QStringLiteral("title")).toString()
                              : citation.value(QStringLiteral("book_title")).toString();
    QVariantMap spot{
        {QStringLiteral("path"), citation.value(QStringLiteral("path")).toString()},
        {QStringLiteral("line"), citation.value(QStringLiteral("line")).toInt() > 0 ? citation.value(QStringLiteral("line")).toInt() : 1},
    };
    runQuery(clean,
             {{QStringLiteral("mode"), QStringLiteral("related")},
              {QStringLiteral("threshold"), 0.45},
              {QStringLiteral("exclude_books"), QStringList{uid}},
              {QStringLiteral("exclude_spots"), QVariantList{spot}},
              {QStringLiteral("relatedExcludeTitle"), title.isEmpty() ? uid : title}},
             true);
}

void SearchController::withBase(std::function<void(const QString &)> fn) {
    if (!m_baseUrl.isEmpty()) {
        fn(m_baseUrl);
        return;
    }
    m_backend->ensureAppUrl(QStringLiteral("search"),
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

void SearchController::activate() {
    withBase([this](const QString &) {
        if (m_sessions.isEmpty())
            refreshSessions();
    });
}

void SearchController::refreshSessions() {
    withBase([this](const QString &base) {
        m_backend->httpJson(QStringLiteral("GET"), base + QStringLiteral("/api/sessions"), {}, 15000,
                            [this](bool ok, int, const QVariantMap &data) {
                                if (!ok)
                                    return;
                                m_sessions = data.value(QStringLiteral("sessions")).toList();
                                rebuildFilteredSessions();
                            });
    });
}

void SearchController::newSession() {
    abortActiveStream();
    m_currentSessionId.clear();
    m_turns.clear();
    m_selectedTurnIndex = -1;
    m_streamAnswer.clear();
    m_streamStatus.clear();
    m_streamThinking.clear();
    m_lastError.clear();
    emit sessionChanged();
    emit streamChanged();
    emit stateChanged();
}

void SearchController::loadSession(const QString &sessionId) {
    loadSessionInternal(sessionId, false);
}

void SearchController::loadSessionInternal(const QString &sessionId, bool autoAnswer, const QVariantMap &fallbackTurn) {
    const QString sid = sessionId.trimmed();
    if (sid.isEmpty())
        return;
    abortActiveStream();
    withBase([this, sid, autoAnswer, fallbackTurn](const QString &base) {
        m_backend->httpJson(QStringLiteral("GET"),
                            base + QStringLiteral("/api/session?id=")
                                + QString::fromUtf8(QUrl::toPercentEncoding(sid)),
                            {}, 15000, [this, sid, autoAnswer, fallbackTurn](bool ok, int, const QVariantMap &data) {
                                if (!ok) {
                                    if (autoAnswer && !fallbackTurn.isEmpty()) {
                                        m_currentSessionId = sid;
                                        m_turns.append(fallbackTurn);
                                        m_selectedTurnIndex = m_turns.size() - 1;
                                        emit sessionChanged();
                                        emit stateChanged();
                                        answerActiveTurn(false, false);
                                        return;
                                    }
                                    m_backend->showToast(data.value(QStringLiteral("error")).toString(), true);
                                    return;
                                }
                                const QVariantMap sess = data.value(QStringLiteral("session")).toMap();
                                m_currentSessionId = sess.value(QStringLiteral("id")).toString();
                                if (m_currentSessionId.isEmpty())
                                    m_currentSessionId = sid;
                                m_turns = sess.value(QStringLiteral("turns")).toList();
                                for (int i = 0; i < m_turns.size(); ++i)
                                    m_turns[i] = normalizeTurnSources(m_turns.at(i).toMap());
                                m_selectedTurnIndex = m_turns.isEmpty() ? -1 : m_turns.size() - 1;
                                m_streamAnswer.clear();
                                m_streamStatus.clear();
                                m_streamThinking.clear();
                                emit sessionChanged();
                                emit streamChanged();
                                emit stateChanged();
                                if (autoAnswer)
                                    answerActiveTurn(false, false);
                            });
    });
}

void SearchController::deleteSession(const QString &sessionId) {
    const QString sid = sessionId.trimmed();
    if (sid.isEmpty())
        return;
    withBase([this, sid](const QString &base) {
        m_backend->httpJson(QStringLiteral("POST"), base + QStringLiteral("/api/sessions/delete"),
                            {{QStringLiteral("ids"), QStringList{sid}}}, 15000,
                            [this, sid](bool ok, int, const QVariantMap &data) {
                                if (!ok) {
                                    m_backend->showToast(data.value(QStringLiteral("error")).toString(), true);
                                    return;
                                }
                                if (m_currentSessionId == sid)
                                    newSession();
                                refreshSessions();
                                m_backend->showToast(QStringLiteral("已删除会话"));
                            });
    });
}

void SearchController::ask(const QString &question) {
    QVariantMap extra;
    if (!m_scopedBookUid.isEmpty())
        extra.insert(QStringLiteral("books"), QStringList{m_scopedBookUid});
    runQuery(question, extra, false);
}

void SearchController::clearBookScope() {
    if (m_scopedBookUid.isEmpty() && m_scopedBookTitle.isEmpty())
        return;
    m_scopedBookUid.clear();
    m_scopedBookTitle.clear();
    emit bookScopeChanged();
}

void SearchController::searchInBook(const QString &uid, const QString &bookTitle, const QString &question) {
    const QString cleanUid = uid.trimmed();
    if (cleanUid.isEmpty())
        return;
    const QString cleanTitle = bookTitle.trimmed();
    const QString cleanQ = question.trimmed();
    m_scopedBookUid = cleanUid;
    m_scopedBookTitle = cleanTitle;
    emit bookScopeChanged();
    if (!cleanQ.isEmpty()) {
        runQuery(cleanQ, {{QStringLiteral("books"), QStringList{cleanUid}}}, false);
    } else {
        newSession();
    }
}

void SearchController::runQuery(const QString &question, const QVariantMap &extraBody, bool related) {
    const QString q = question.trimmed();
    if (q.isEmpty() || m_running)
        return;
    abortActiveStream();
    m_running = true;
    m_lastError.clear();
    m_streamStatus = QStringLiteral("正在检索书库与打分选书…");
    m_streamAnswer.clear();
    m_streamThinking.clear();
    emit stateChanged();
    emit streamChanged();

    withBase([this, q, extraBody, related](const QString &base) {
        QVariantMap body{
            {QStringLiteral("question"), q},
            {QStringLiteral("thinking"), backendThinkingLevel(m_thinkingLevel)},
        };
        if (!m_currentSessionId.isEmpty())
            body.insert(QStringLiteral("session_id"), m_currentSessionId);
        for (auto it = extraBody.constBegin(); it != extraBody.constEnd(); ++it) {
            if (it.key() != QLatin1String("relatedExcludeTitle"))
                body.insert(it.key(), it.value());
        }
        Q_UNUSED(related);

        m_backend->httpJson(QStringLiteral("POST"), base + QStringLiteral("/api/run"), body, 120000,
                            [this, extraBody](bool ok, int, const QVariantMap &data) {
                                m_running = false;
                                if (!ok) {
                                    m_lastError = data.value(QStringLiteral("error")).toString();
                                    m_streamStatus.clear();
                                    m_backend->showToast(m_lastError, true);
                                    emit stateChanged();
                                    emit streamChanged();
                                    return;
                                }
                                // POST /api/run returns the full trace at top level while `session`
                                // is session.public() (summary-only turns without trace/result/cards).
                                QVariantMap mutableData = data;
                                if (extraBody.contains(QStringLiteral("relatedExcludeTitle")))
                                    mutableData.insert(QStringLiteral("relatedExcludeTitle"),
                                                       extraBody.value(QStringLiteral("relatedExcludeTitle")));
                                const QVariantMap &dataRef = mutableData;
                                const QVariantMap sess = dataRef.value(QStringLiteral("session")).toMap();
                                QString sid = dataRef.value(QStringLiteral("session_id")).toString();
                                if (sid.isEmpty())
                                    sid = sess.value(QStringLiteral("id")).toString();
                                const QVariantMap fallbackTurn = buildTurnFromRunResponse(dataRef);
                                if (!sid.isEmpty()) {
                                    m_currentSessionId = sid;
                                    emit stateChanged();
                                    refreshSessions();
                                    loadSessionInternal(sid, true, fallbackTurn);
                                    return;
                                }
                                m_turns.append(fallbackTurn);
                                m_selectedTurnIndex = m_turns.size() - 1;
                                emit stateChanged();
                                emit sessionChanged();
                                refreshSessions();
                                answerActiveTurn(false, false);
                            });
    });
}

QVariantList SearchController::extractSseEvents(QByteArray &buffer) {
    QVariantList events;
    buffer.replace("\r\n", "\n");
    while (true) {
        const int sep = buffer.indexOf("\n\n");
        if (sep < 0)
            break;
        const QByteArray block = buffer.left(sep);
        buffer.remove(0, sep + 2);

        QString evType;
        QByteArray dataLines;
        for (const QByteArray &rawLine : block.split('\n')) {
            if (rawLine.startsWith("event:")) {
                evType = QString::fromUtf8(rawLine.mid(6).trimmed());
            } else if (rawLine.startsWith("data:")) {
                if (!dataLines.isEmpty())
                    dataLines.append('\n');
                dataLines.append(rawLine.mid(5).trimmed());
            }
        }
        if (dataLines.isEmpty())
            continue;
        const QJsonDocument doc = QJsonDocument::fromJson(dataLines);
        if (!doc.isObject())
            continue;
        QVariantMap map = doc.object().toVariantMap();
        if (!evType.isEmpty() && !map.contains(QStringLiteral("type")))
            map.insert(QStringLiteral("type"), evType);
        events.append(map);
    }
    return events;
}

void SearchController::answerActiveTurn(bool fresh, bool resume) {
    const QVariantMap turn = activeTurn();
    if (turn.isEmpty())
        return;
    if (turnIsRelated(turn)) {
        const QVariantList eff = relatedEffectiveSources(turn);
        if (eff.isEmpty()) {
            m_backend->showToast(QStringLiteral("当前阈值下没有达标书，无法回答"), true);
            return;
        }
        startAnswerStream(turn, fresh, resume, eff, relatedAnswerQuestion(turn));
        return;
    }
    QVariantList chosen;
    for (const QVariant &sv : turn.value(QStringLiteral("sources")).toList()) {
        if (!sv.toMap().value(QStringLiteral("path")).toString().isEmpty())
            chosen.append(sv.toMap());
    }
    if (!chosen.isEmpty())
        startAnswerStream(turn, fresh, resume, chosen, {});
    else
        startAnswerStream(turn, fresh, resume);
}

void SearchController::startAnswerStream(const QVariantMap &turn, bool fresh, bool resume,
                                         const QVariantList &sourcesOverride, const QString &questionOverride) {
    const QVariantMap trace = turn.value(QStringLiteral("trace")).toMap();
    const QVariantMap focus = trace.value(QStringLiteral("focus")).toMap();
    const QVariantMap result = trace.value(QStringLiteral("result")).toMap();
    QVariantList sources;
    QString path = result.value(QStringLiteral("path")).toString();
    int line = result.value(QStringLiteral("line")).toInt();
    QString book = focus.value(QStringLiteral("book")).toString();
    if (book.isEmpty())
        book = result.value(QStringLiteral("book")).toString();
    if (book.isEmpty())
        book = result.value(QStringLiteral("uid")).toString();

    if (path.isEmpty() && !focus.isEmpty()) {
        path = focus.value(QStringLiteral("path")).toString();
        line = focus.value(QStringLiteral("line")).toInt();
    }
    if (path.isEmpty()) {
        const QVariantList hits = result.value(QStringLiteral("hits")).toList();
        if (!hits.isEmpty()) {
            const QVariantMap h0 = hits.first().toMap();
            path = h0.value(QStringLiteral("path")).toString();
            line = h0.value(QStringLiteral("line")).toInt();
            if (book.isEmpty())
                book = h0.value(QStringLiteral("book")).toString();
        }
    }
    if (!sourcesOverride.isEmpty()) {
        for (const QVariant &sv : sourcesOverride) {
            const QVariantMap s = sv.toMap();
            if (!s.value(QStringLiteral("path")).toString().isEmpty())
                sources.append(s);
        }
        if (!sources.isEmpty()) {
            const QVariantMap s0 = sources.first().toMap();
            path = s0.value(QStringLiteral("path")).toString();
            line = s0.value(QStringLiteral("line")).toInt();
            if (line <= 0)
                line = 1;
            if (!s0.value(QStringLiteral("book")).toString().isEmpty())
                book = s0.value(QStringLiteral("book")).toString();
        }
    } else if (!path.isEmpty()) {
        QString title = focus.value(QStringLiteral("title")).toString();
        if (title.isEmpty())
            title = result.value(QStringLiteral("book_title")).toString();
        if (title.isEmpty())
            title = result.value(QStringLiteral("chapter")).toString();
        if (title.isEmpty())
            title = result.value(QStringLiteral("title")).toString();
        sources.append(QVariantMap{
            {QStringLiteral("path"), path},
            {QStringLiteral("line"), line},
            {QStringLiteral("title"), title},
            {QStringLiteral("book"), book},
        });
    }
    if (sources.isEmpty() && path.isEmpty()) {
        m_streamStatus = QStringLiteral("本轮未找到可供引证的段落，请换一种问法。");
        emit streamChanged();
        return;
    }

    // 记录本轮实际回答书单，供选书变更后的 stale 判断（与网页 answerSources 同口径）。
    if (m_selectedTurnIndex >= 0 && m_selectedTurnIndex < m_turns.size()) {
        QVariantMap stored = m_turns.at(m_selectedTurnIndex).toMap();
        stored.insert(QStringLiteral("answerSources"), sources);
        if (turnIsRelated(stored)) {
            QStringList uids;
            for (const QVariant &sv : sources)
                uids.append(sv.toMap().value(QStringLiteral("book")).toString());
            stored.insert(QStringLiteral("relatedAnswerUids"), uids);
        } else {
            stored.insert(QStringLiteral("sources"), sources);
        }
        m_turns[m_selectedTurnIndex] = stored;
    }

    // terms：extract.terms + plan.nouns 去重，上限 12（与网页 answer body 同口径）
    QStringList termList;
    const QVariantList rawTerms = trace.value(QStringLiteral("extract")).toMap().value(QStringLiteral("terms")).toList();
    const QVariantList rawNouns = trace.value(QStringLiteral("plan")).toMap().value(QStringLiteral("nouns")).toList();
    for (const QVariant &tv : rawTerms) {
        const QString t = tv.toString();
        if (!t.isEmpty() && !termList.contains(t))
            termList.append(t);
    }
    for (const QVariant &tv : rawNouns) {
        const QString t = tv.toString();
        if (!t.isEmpty() && !termList.contains(t))
            termList.append(t);
    }
    if (termList.size() > 12)
        termList = termList.mid(0, 12);
    const QString answerQuestion = questionOverride.isEmpty()
                                       ? turn.value(QStringLiteral("question")).toString()
                                       : questionOverride;

    abortActiveStream();
    m_streaming = true;
    m_streamId = QUuid::createUuid().toString(QUuid::Id128);
    if (!resume)
        m_streamAnswer.clear();
    m_streamStatus = QStringLiteral("正在连接模型生成带引证回答…");
    m_streamThinking.clear();
    emit stateChanged();
    emit streamChanged();

    withBase([this, turn, trace, focus, sources, book, path, line, fresh, resume, answerQuestion, termList](const QString &base) {
        QVariantMap body{
            {QStringLiteral("question"), answerQuestion},
            {QStringLiteral("book"), book},
            {QStringLiteral("path"), path},
            {QStringLiteral("line"), line},
            {QStringLiteral("terms"), termList},
            {QStringLiteral("groups"), trace.value(QStringLiteral("plan")).toMap().value(QStringLiteral("groups")).toList()},
            {QStringLiteral("sources"), sources},
            {QStringLiteral("focus"), focus},
            {QStringLiteral("thinking"), backendThinkingLevel(m_thinkingLevel)},
            {QStringLiteral("stream"), true},
            {QStringLiteral("stream_id"), m_streamId},
            {QStringLiteral("fresh"), fresh},
            {QStringLiteral("resume"), resume},
        };
        if (!m_currentSessionId.isEmpty()) {
            body.insert(QStringLiteral("session_id"), m_currentSessionId);
            body.insert(QStringLiteral("turn"), turn.value(QStringLiteral("n")).toInt());
        }

        QNetworkRequest req{QUrl(base + QStringLiteral("/api/answer"))};
        req.setHeader(QNetworkRequest::ContentTypeHeader, QStringLiteral("application/json"));
        req.setRawHeader("Accept", "text/event-stream");
        req.setTransferTimeout(240000);

        QNetworkReply *reply = m_backend->networkManager()->post(
            req, QJsonDocument::fromVariant(body).toJson(QJsonDocument::Compact));
        m_streamReply = reply;

        connect(reply, &QNetworkReply::readyRead, this, [this, reply] {
            if (reply != m_streamReply)
                return;
            m_sseBuffer.append(reply->readAll());
            const QVariantList events = extractSseEvents(m_sseBuffer);
            for (const QVariant &ev : events)
                handleSseEvent(ev.toMap());
        });

        connect(reply, &QNetworkReply::finished, this, [this, reply] {
            if (reply == m_streamReply) {
                m_sseBuffer.append(reply->readAll());
                const QVariantList events = extractSseEvents(m_sseBuffer);
                for (const QVariant &ev : events)
                    handleSseEvent(ev.toMap());
                m_streamReply = nullptr;
                m_streaming = false;
                if (reply->error() != QNetworkReply::NoError && reply->error() != QNetworkReply::OperationCanceledError
                    && m_streamStatus.isEmpty()) {
                    m_lastError = reply->errorString();
                }
                emit stateChanged();
                emit streamChanged();
            }
            reply->deleteLater();
        });
    });
}

void SearchController::handleSseEvent(const QVariantMap &event) {
    const QString type = event.value(QStringLiteral("type")).toString();
    if (type == QLatin1String("answer_delta")) {
        const QString txt = event.value(QStringLiteral("text")).toString();
        if (!txt.isEmpty()) {
            m_streamAnswer += txt;
            m_streamStatus = QStringLiteral("正在流式输出回答…");
            emit streamChanged();
        }
        return;
    }
    if (type == QLatin1String("stage") || type == QLatin1String("tool_start") || type == QLatin1String("thinking")) {
        const QString msg = event.value(QStringLiteral("message")).toString();
        if (!msg.isEmpty())
            m_streamStatus = msg;
        if (type == QLatin1String("thinking")) {
            const QString t = event.value(QStringLiteral("text")).toString();
            if (!t.isEmpty())
                m_streamThinking += t;
        }
        emit streamChanged();
        return;
    }
    if (type == QLatin1String("paused")) {
        m_streaming = false;
        m_streamStatus = QStringLiteral("已暂停（可点击续答）");
        emit stateChanged();
        emit streamChanged();
        return;
    }
    if (type == QLatin1String("error")) {
        const QVariantMap data = event.value(QStringLiteral("data")).toMap();
        m_lastError = data.value(QStringLiteral("error")).toString();
        if (m_lastError.isEmpty())
            m_lastError = event.value(QStringLiteral("error")).toString();
        m_streaming = false;
        m_streamStatus = QStringLiteral("回答失败");
        m_backend->showToast(m_lastError, true);
        emit stateChanged();
        emit streamChanged();
        return;
    }
    if (type == QLatin1String("done")) {
        const QVariantMap ans = extractAnswerFromDoneEvent(event);
        if (m_selectedTurnIndex >= 0 && m_selectedTurnIndex < m_turns.size() && !ans.isEmpty()) {
            QVariantMap t = m_turns.at(m_selectedTurnIndex).toMap();
            t.insert(QStringLiteral("answer"), ans);
            t.insert(QStringLiteral("answer_state"), QStringLiteral("ready"));
            m_turns[m_selectedTurnIndex] = t;
            emit sessionChanged();
        }
        m_streamAnswer.clear();
        m_streamStatus = QStringLiteral("完成");
        m_streaming = false;
        emit stateChanged();
        emit streamChanged();
    }
}

void SearchController::pauseAnswer() {
    if (!m_streaming)
        return;
    const QVariantMap turn = activeTurn();
    withBase([this, turn](const QString &base) {
        QVariantMap body{{QStringLiteral("stream_id"), m_streamId}};
        if (!m_currentSessionId.isEmpty()) {
            body.insert(QStringLiteral("session_id"), m_currentSessionId);
            body.insert(QStringLiteral("turn"), turn.value(QStringLiteral("n")).toInt());
        }
        m_backend->httpJson(QStringLiteral("POST"), base + QStringLiteral("/api/answer/pause"), body, 10000, {});
    });
}

void SearchController::openCitation(const QVariantMap &citation) {
    const QString uid = citation.value(QStringLiteral("uid")).toString().isEmpty()
                            ? citation.value(QStringLiteral("book")).toString()
                            : citation.value(QStringLiteral("uid")).toString();
    const QString path = citation.value(QStringLiteral("path")).toString();
    const int ch = citation.value(QStringLiteral("chapter")).toInt() > 0
                       ? citation.value(QStringLiteral("chapter")).toInt()
                       : parseChapterNumber(path);
    if (uid.isEmpty())
        return;

    QString hl;
    for (const QString &k : {QStringLiteral("quote"), QStringLiteral("snippet"),
                             QStringLiteral("excerpt"), QStringLiteral("text")}) {
        const QString val = citation.value(k).toString().trimmed();
        if (!val.isEmpty()) {
            hl = val;
            break;
        }
    }
    QStringList blockIds;
    for (const QVariant &v : citation.value(QStringLiteral("block_ids")).toList()) {
        const QString s = v.toString().trimmed();
        if (!s.isEmpty() && !blockIds.contains(s))
            blockIds.append(s);
    }
    const QString singleBid = citation.value(QStringLiteral("block_id")).toString().trimmed();
    if (!singleBid.isEmpty() && !blockIds.contains(singleBid))
        blockIds.append(singleBid);

    QVariantMap arrival{
        {QStringLiteral("from"), QStringLiteral("search")},
        {QStringLiteral("query"), activeTurn().value(QStringLiteral("question")).toString()},
        {QStringLiteral("hl"), hl},
        {QStringLiteral("dismissed"), false},
    };
    if (!blockIds.isEmpty())
        arrival.insert(QStringLiteral("blockIds"), blockIds);
    m_backend->openBookInReader(uid, ch, arrival);
}

void SearchController::openBookCard(const QVariantMap &card) {
    const QString uid = card.value(QStringLiteral("uid")).toString().isEmpty()
                            ? card.value(QStringLiteral("book")).toString()
                            : card.value(QStringLiteral("uid")).toString();
    if (!uid.isEmpty())
        m_backend->openBookInReader(uid, 0);
}

void SearchController::exportCurrentSession() {
    if (m_currentSessionId.isEmpty())
        return;
    withBase([this](const QString &base) {
        const QString url = base + QStringLiteral("/api/export?id=")
                            + QString::fromUtf8(QUrl::toPercentEncoding(m_currentSessionId));
        m_backend->httpText(QStringLiteral("GET"), url, 15000, [this](bool ok, int, const QString &text) {
            if (!ok) {
                m_backend->showToast(QStringLiteral("导出失败"), true);
                return;
            }
            if (auto *cb = QGuiApplication::clipboard()) {
                cb->setText(text);
                m_backend->showToast(QStringLiteral("已导出会话 Markdown 到剪贴板"));
            }
        });
    });
}
