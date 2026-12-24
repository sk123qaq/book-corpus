#pragma once

#include <QByteArray>
#include <QNetworkReply>
#include <QObject>
#include <QPointer>
#include <QString>
#include <QStringList>
#include <QVariantList>
#include <QVariantMap>

class Backend;

// Native Qt controller for Search/Demo research desk:
//   - Sessions list / load / delete / export
//   - Question submission (POST /api/run)
//   - Real incremental SSE streaming answers (POST /api/answer)
//   - Pause / resume (POST /api/answer/pause)
//   - Book cards & clickable citations jumping straight into native ReadingPage
class SearchController : public QObject {
    Q_OBJECT
    Q_PROPERTY(QString searchBaseUrl READ searchBaseUrl NOTIFY stateChanged)
    Q_PROPERTY(bool webFallback READ webFallback WRITE setWebFallback NOTIFY stateChanged)
    Q_PROPERTY(bool running READ running NOTIFY stateChanged)
    Q_PROPERTY(bool streaming READ streaming NOTIFY stateChanged)
    Q_PROPERTY(QString thinkingLevel READ thinkingLevel WRITE setThinkingLevel NOTIFY stateChanged)
    Q_PROPERTY(QString sessionQuery READ sessionQuery WRITE setSessionQuery NOTIFY sessionsChanged)
    Q_PROPERTY(QVariantList sessions READ sessions NOTIFY sessionsChanged)
    Q_PROPERTY(QVariantList filteredSessions READ filteredSessions NOTIFY sessionsChanged)
    Q_PROPERTY(QString currentSessionId READ currentSessionId NOTIFY sessionChanged)
    Q_PROPERTY(QVariantList turns READ turns NOTIFY sessionChanged)
    Q_PROPERTY(int selectedTurnIndex READ selectedTurnIndex WRITE setSelectedTurnIndex NOTIFY sessionChanged)
    Q_PROPERTY(QVariantMap activeTurn READ activeTurn NOTIFY sessionChanged)
    Q_PROPERTY(QVariantList activeCards READ activeCards NOTIFY sessionChanged)
    Q_PROPERTY(QVariantList activeCitations READ activeCitations NOTIFY sessionChanged)
    Q_PROPERTY(QString activeAnswerText READ activeAnswerText NOTIFY streamChanged)
    Q_PROPERTY(QString streamStatus READ streamStatus NOTIFY streamChanged)
    Q_PROPERTY(QString streamThinking READ streamThinking NOTIFY streamChanged)
    Q_PROPERTY(QString lastError READ lastError NOTIFY stateChanged)

public:
    explicit SearchController(Backend *backend, QObject *parent = nullptr);
    ~SearchController() override;

    QString searchBaseUrl() const { return m_baseUrl; }
    bool webFallback() const { return m_webFallback; }
    bool running() const { return m_running; }
    bool streaming() const { return m_streaming; }
    QString thinkingLevel() const { return m_thinkingLevel; }
    QString sessionQuery() const { return m_sessionQuery; }
    QVariantList sessions() const { return m_sessions; }
    QVariantList filteredSessions() const { return m_filteredSessions; }
    QString currentSessionId() const { return m_currentSessionId; }
    QVariantList turns() const { return m_turns; }
    int selectedTurnIndex() const { return m_selectedTurnIndex; }
    QVariantMap activeTurn() const;
    QVariantList activeCards() const;
    QVariantList activeCitations() const;
    QString activeAnswerText() const;
    QString streamStatus() const { return m_streamStatus; }
    QString streamThinking() const { return m_streamThinking; }
    QString lastError() const { return m_lastError; }

    void setWebFallback(bool fallback);
    void setThinkingLevel(const QString &level);
    void setSessionQuery(const QString &query);
    void setSelectedTurnIndex(int index);

    Q_INVOKABLE void activate();
    Q_INVOKABLE void refreshSessions();
    Q_INVOKABLE void newSession();
    Q_INVOKABLE void loadSession(const QString &sessionId);
    Q_INVOKABLE void deleteSession(const QString &sessionId);
    Q_INVOKABLE void ask(const QString &question);
    Q_INVOKABLE void answerActiveTurn(bool fresh = false, bool resume = false);
    Q_INVOKABLE void pauseAnswer();
    Q_INVOKABLE void openCitation(const QVariantMap &citation);
    Q_INVOKABLE void openBookCard(const QVariantMap &card);
    Q_INVOKABLE void exportCurrentSession();

    // Pure helpers exposed for unit tests.
    static QVariantList extractSseEvents(QByteArray &buffer);
    static QVariantList extractCardsFromTurn(const QVariantMap &turn);
    static QVariantMap extractAnswerFromDoneEvent(const QVariantMap &event);
    static QVariantMap buildTurnFromRunResponse(const QVariantMap &data);

signals:
    void stateChanged();
    void sessionsChanged();
    void sessionChanged();
    void streamChanged();

private:
    void resetState();
    void withBase(std::function<void(const QString &baseUrl)> fn);
    void rebuildFilteredSessions();
    void loadSessionInternal(const QString &sessionId, bool autoAnswer, const QVariantMap &fallbackTurn = {});
    void startAnswerStream(const QVariantMap &turn, bool fresh, bool resume);
    void handleSseEvent(const QVariantMap &event);
    void abortActiveStream();

    Backend *m_backend = nullptr;
    QString m_baseUrl;
    bool m_webFallback = false;
    bool m_running = false;
    bool m_streaming = false;
    QString m_thinkingLevel = QStringLiteral("low");
    QString m_sessionQuery;
    QVariantList m_sessions;
    QVariantList m_filteredSessions;
    QString m_currentSessionId;
    QVariantList m_turns;
    int m_selectedTurnIndex = -1;

    QPointer<QNetworkReply> m_streamReply;
    QByteArray m_sseBuffer;
    QString m_streamId;
    QString m_streamAnswer;
    QString m_streamStatus;
    QString m_streamThinking;
    QString m_lastError;
};
