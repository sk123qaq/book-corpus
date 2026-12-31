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
    Q_PROPERTY(QVariantList bookChoices READ bookChoices NOTIFY sessionChanged)
    Q_PROPERTY(int chosenBookCount READ chosenBookCount NOTIFY sessionChanged)
    Q_PROPERTY(int answerBookCount READ answerBookCount NOTIFY sessionChanged)
    Q_PROPERTY(bool booksStale READ booksStale NOTIFY sessionChanged)
    Q_PROPERTY(bool relatedMode READ relatedMode NOTIFY sessionChanged)
    Q_PROPERTY(double relatedThreshold READ relatedThreshold WRITE setRelatedThresholdValue NOTIFY sessionChanged)
    Q_PROPERTY(QVariantList relatedQualified READ relatedQualified NOTIFY sessionChanged)
    Q_PROPERTY(QVariantList relatedBelow READ relatedBelow NOTIFY sessionChanged)
    Q_PROPERTY(QString relatedSummary READ relatedSummary NOTIFY sessionChanged)
    Q_PROPERTY(QString relatedExcludeText READ relatedExcludeText NOTIFY sessionChanged)
    Q_PROPERTY(int relatedRecoveryPct READ relatedRecoveryPct NOTIFY sessionChanged)
    Q_PROPERTY(int relatedChosenCount READ relatedChosenCount NOTIFY sessionChanged)
    Q_PROPERTY(bool relatedBooksStale READ relatedBooksStale NOTIFY sessionChanged)
    Q_PROPERTY(QString streamStatus READ streamStatus NOTIFY streamChanged)
    Q_PROPERTY(QString streamThinking READ streamThinking NOTIFY streamChanged)
    Q_PROPERTY(QString lastError READ lastError NOTIFY stateChanged)
    Q_PROPERTY(QString scopedBookUid READ scopedBookUid NOTIFY bookScopeChanged)
    Q_PROPERTY(QString scopedBookTitle READ scopedBookTitle NOTIFY bookScopeChanged)

public:
    explicit SearchController(Backend *backend, QObject *parent = nullptr);
    ~SearchController() override;

    QString searchBaseUrl() const { return m_baseUrl; }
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
    QVariantList bookChoices() const;
    int chosenBookCount() const;
    int answerBookCount() const;
    bool booksStale() const;
    bool relatedMode() const;
    double relatedThreshold() const;
    QVariantList relatedQualified() const;
    QVariantList relatedBelow() const;
    QString relatedSummary() const;
    QString relatedExcludeText() const;
    int relatedRecoveryPct() const;
    int relatedChosenCount() const;
    bool relatedBooksStale() const;
    QString streamStatus() const { return m_streamStatus; }
    QString streamThinking() const { return m_streamThinking; }
    QString lastError() const { return m_lastError; }
    QString scopedBookUid() const { return m_scopedBookUid; }
    QString scopedBookTitle() const { return m_scopedBookTitle; }

    void setThinkingLevel(const QString &level);
    void setSessionQuery(const QString &query);
    void setSelectedTurnIndex(int index);
    void setRelatedThresholdValue(double value);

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
    Q_INVOKABLE void toggleBookChoice(const QString &sourceKey);
    Q_INVOKABLE void toggleAllBooks();
    Q_INVOKABLE void reanswerWithChosen();
    Q_INVOKABLE void setRelatedThreshold(int pct);
    Q_INVOKABLE void toggleRelatedPick(const QString &uid);
    Q_INVOKABLE void lowerRelatedThresholdToMax();
    Q_INVOKABLE void startRelated(const QVariantMap &citation);
    Q_INVOKABLE void searchInBook(const QString &uid, const QString &bookTitle = {}, const QString &question = {});
    Q_INVOKABLE void clearBookScope();

    // Pure helpers exposed for unit tests.
    static QString normalizeThinkingLevel(const QString &level);
    static QString backendThinkingLevel(const QString &level);
    static QVariantList extractSseEvents(QByteArray &buffer);
    static QVariantList extractCardsFromTurn(const QVariantMap &turn);
    static QVariantMap extractAnswerFromDoneEvent(const QVariantMap &event);
    static QVariantMap buildTurnFromRunResponse(const QVariantMap &data);
    static QString sourceKeyOf(const QVariantMap &src);
    static QVariantList sourcesFromFocus(const QVariantMap &trace);
    static QVariantList sourcesFromResult(const QVariantMap &trace);
    static QVariantList cardSourcesFromTrace(const QVariantMap &trace);
    static QVariantList defaultSourcesForTrace(const QVariantMap &trace);
    static QVariantList bookChoicesForTurn(const QVariantMap &turn);
    static QVariantList relatedCandidatesForTrace(const QVariantMap &trace);
    static QVariantMap normalizeTurnSources(QVariantMap turn);

signals:
    void stateChanged();
    void sessionsChanged();
    void sessionChanged();
    void streamChanged();
    void bookScopeChanged();

private:
    void resetState();
    void withBase(std::function<void(const QString &baseUrl)> fn);
    void rebuildFilteredSessions();
    void loadSessionInternal(const QString &sessionId, bool autoAnswer, const QVariantMap &fallbackTurn = {});
    void startAnswerStream(const QVariantMap &turn, bool fresh, bool resume,
                           const QVariantList &sourcesOverride = {}, const QString &questionOverride = {});
    void runQuery(const QString &question, const QVariantMap &extraBody, bool related);
    void handleSseEvent(const QVariantMap &event);
    void abortActiveStream();

    Backend *m_backend = nullptr;
    QString m_baseUrl;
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
    QString m_scopedBookUid;
    QString m_scopedBookTitle;
};
