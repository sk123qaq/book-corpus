#include "searchcontroller.h"

#include "backend.h"

#include <QClipboard>
#include <QGuiApplication>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QNetworkRequest>
#include <QRegularExpression>
#include <QUrl>
#include <QUuid>

namespace {

int parseChapterNumber(const QString &path) {
    static const QRegularExpression numRe(QStringLiteral("(?:^|/)(\\d{1,4})_"));
    const auto m = numRe.match(path);
    return m.hasMatch() ? m.captured(1).toInt() : 0;
}

QString extractAnswerTextFromTurn(const QVariantMap &turn) {
    const QVariant ansVar = turn.value(QStringLiteral("answer"));
    if (ansVar.typeId() == QMetaType::QVariantMap) {
        const QVariantMap ans = ansVar.toMap();
        if (const QString direct = ans.value(QStringLiteral("answer")).toString(); !direct.isEmpty())
            return direct;
        if (const QString summary = ans.value(QStringLiteral("summary")).toString(); !summary.isEmpty())
            return summary;
        const QVariantList parts = ans.value(QStringLiteral("parts")).toList();
        QStringList buf;
        for (const QVariant &pv : parts) {
            const QVariantMap p = pv.toMap();
            if (const QString t = p.value(QStringLiteral("title")).toString(); !t.isEmpty())
                buf << QStringLiteral("## ") + t;
            if (const QString body = p.value(QStringLiteral("text")).toString(); !body.isEmpty())
                buf << body;
            if (const QString body2 = p.value(QStringLiteral("answer")).toString(); !body2.isEmpty())
                buf << body2;
        }
        if (!buf.isEmpty())
            return buf.join(QStringLiteral("\n\n"));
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
    emit sessionsChanged();
    emit sessionChanged();
    emit streamChanged();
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

void SearchController::setWebFallback(bool fallback) {
    if (m_webFallback == fallback)
        return;
    m_webFallback = fallback;
    emit stateChanged();
}

void SearchController::setThinkingLevel(const QString &level) {
    if (m_thinkingLevel == level)
        return;
    m_thinkingLevel = level;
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
    trace.remove(QStringLiteral("related"));
    const int turnNo = data.value(QStringLiteral("turn")).toInt();
    return {
        {QStringLiteral("n"), turnNo > 0 ? turnNo : 1},
        {QStringLiteral("question"), data.value(QStringLiteral("question")).toString()},
        {QStringLiteral("trace"), trace},
        {QStringLiteral("answer_state"), QStringLiteral("pending")},
    };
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

    withBase([this, q](const QString &base) {
        QVariantMap body{
            {QStringLiteral("question"), q},
            {QStringLiteral("thinking"), m_thinkingLevel},
        };
        if (!m_currentSessionId.isEmpty())
            body.insert(QStringLiteral("session_id"), m_currentSessionId);

        m_backend->httpJson(QStringLiteral("POST"), base + QStringLiteral("/api/run"), body, 120000,
                            [this](bool ok, int, const QVariantMap &data) {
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
                                const QVariantMap sess = data.value(QStringLiteral("session")).toMap();
                                QString sid = data.value(QStringLiteral("session_id")).toString();
                                if (sid.isEmpty())
                                    sid = sess.value(QStringLiteral("id")).toString();
                                const QVariantMap fallbackTurn = buildTurnFromRunResponse(data);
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
    startAnswerStream(turn, fresh, resume);
}

void SearchController::startAnswerStream(const QVariantMap &turn, bool fresh, bool resume) {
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
    if (!path.isEmpty()) {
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
        });
    }
    if (sources.isEmpty() && path.isEmpty()) {
        m_streamStatus = QStringLiteral("本轮未找到可供引证的段落，请换一种问法。");
        emit streamChanged();
        return;
    }

    abortActiveStream();
    m_streaming = true;
    m_streamId = QUuid::createUuid().toString(QUuid::Id128);
    if (!resume)
        m_streamAnswer.clear();
    m_streamStatus = QStringLiteral("正在连接模型生成带引证回答…");
    m_streamThinking.clear();
    emit stateChanged();
    emit streamChanged();

    withBase([this, turn, trace, focus, sources, book, path, line, fresh, resume](const QString &base) {
        QVariantMap body{
            {QStringLiteral("question"), turn.value(QStringLiteral("question")).toString()},
            {QStringLiteral("book"), book},
            {QStringLiteral("path"), path},
            {QStringLiteral("line"), line},
            {QStringLiteral("terms"), trace.value(QStringLiteral("extract")).toMap().value(QStringLiteral("terms")).toList()},
            {QStringLiteral("groups"), trace.value(QStringLiteral("plan")).toMap().value(QStringLiteral("groups")).toList()},
            {QStringLiteral("sources"), sources},
            {QStringLiteral("focus"), focus},
            {QStringLiteral("thinking"), m_thinkingLevel},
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
    if (!uid.isEmpty())
        m_backend->openBookInReader(uid, ch);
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
