#pragma once

#include <QByteArray>
#include <QHash>
#include <QNetworkReply>
#include <QObject>
#include <QPointer>
#include <QString>
#include <QStringList>
#include <QTimer>
#include <QVariantList>
#include <QVariantMap>

#include <functional>
#include <memory>

class Backend;
class MultiBlockSelector;
class ShelfListModel;

// Native Qt controller for Reading workbench (shelf, catalog, book/chapter
// spine, effective reading profiles & overrides, unified glossary & inline
// marks, fallback companion skeleton, arrival links, cancellable map/companion
// generation, SSE streaming assist with concurrent background chapter tools,
// selection assist, multi-block selection, pinned margin notes, records log).
class ReadingController : public QObject {
    Q_OBJECT
    Q_PROPERTY(QString viewMode READ viewMode WRITE setViewMode NOTIFY stateChanged)
    Q_PROPERTY(QString readingBaseUrl READ readingBaseUrl NOTIFY stateChanged)
    Q_PROPERTY(bool busy READ busy NOTIFY stateChanged)
    Q_PROPERTY(bool chapterPanelOpen READ chapterPanelOpen WRITE setChapterPanelOpen NOTIFY stateChanged)
    Q_PROPERTY(bool companionPanelOpen READ companionPanelOpen WRITE setCompanionPanelOpen NOTIFY stateChanged)
    Q_PROPERTY(QString spineTab READ spineTab WRITE setSpineTab NOTIFY stateChanged)
    Q_PROPERTY(bool focusMode READ focusMode WRITE setFocusMode NOTIFY stateChanged)
    Q_PROPERTY(QObject *multiSelector READ multiSelector CONSTANT)

    Q_PROPERTY(QString shelfQuery READ shelfQuery WRITE setShelfQuery NOTIFY shelfChanged)
    Q_PROPERTY(QString shelfStatusFilter READ shelfStatusFilter WRITE setShelfStatusFilter NOTIFY shelfChanged)
    Q_PROPERTY(QVariantList shelfBooks READ shelfBooks NOTIFY shelfChanged)
    Q_PROPERTY(QVariantList shelfRecent READ shelfRecent NOTIFY shelfChanged)
    Q_PROPERTY(QVariantList filteredShelfBooks READ filteredShelfBooks NOTIFY shelfChanged)
    Q_PROPERTY(QObject *shelfModel READ shelfModel CONSTANT)
    Q_PROPERTY(QVariantMap heroBook READ heroBook NOTIFY shelfChanged)
    Q_PROPERTY(QVariantMap shelfStats READ shelfStats NOTIFY shelfChanged)

    Q_PROPERTY(QString catalogQuery READ catalogQuery WRITE setCatalogQuery NOTIFY catalogChanged)
    Q_PROPERTY(QString catalogSubject READ catalogSubject WRITE setCatalogSubject NOTIFY catalogChanged)
    Q_PROPERTY(QVariantList catalogBooks READ catalogBooks NOTIFY catalogChanged)
    Q_PROPERTY(QStringList subjects READ subjects NOTIFY catalogChanged)

    Q_PROPERTY(QString selectedUid READ selectedUid NOTIFY bookChanged)
    Q_PROPERTY(QVariantMap currentBook READ currentBook NOTIFY bookChanged)
    Q_PROPERTY(QVariantMap currentBookProgress READ currentBookProgress NOTIFY bookChanged)
    Q_PROPERTY(QString currentBookStatus READ currentBookStatus NOTIFY bookChanged)
    Q_PROPERTY(QVariantList chapters READ chapters NOTIFY bookChanged)

    Q_PROPERTY(int selectedChapterNum READ selectedChapterNum NOTIFY chapterChanged)
    Q_PROPERTY(QString pendingResumeBlockId READ pendingResumeBlockId NOTIFY chapterChanged)
    Q_PROPERTY(QString selectedChapterUrl READ selectedChapterUrl NOTIFY chapterChanged)
    Q_PROPERTY(QVariantMap readingProfile READ readingProfile NOTIFY chapterChanged)
    Q_PROPERTY(QVariantMap effectiveProfile READ effectiveProfile NOTIFY chapterChanged)
    Q_PROPERTY(QVariantList availableProfiles READ availableProfiles NOTIFY chapterChanged)
    Q_PROPERTY(QString activeReadType READ activeReadType NOTIFY chapterChanged)
    Q_PROPERTY(QVariantMap companionDoc READ companionDoc NOTIFY chapterChanged)
    Q_PROPERTY(bool hasCuratedCompanion READ hasCuratedCompanion NOTIFY chapterChanged)
    Q_PROPERTY(bool companionStale READ companionStale NOTIFY chapterChanged)
    Q_PROPERTY(QVariantMap effectiveCompanionDoc READ effectiveCompanionDoc NOTIFY chapterChanged)
    Q_PROPERTY(QVariantMap chapterInfo READ chapterInfo NOTIFY chapterChanged)
    Q_PROPERTY(QVariantMap chapterMap READ chapterMap NOTIFY chapterChanged)
    Q_PROPERTY(QVariantMap chapterPreflight READ chapterPreflight NOTIFY chapterChanged)
    Q_PROPERTY(QVariantMap chapterFootnotes READ chapterFootnotes NOTIFY chapterChanged)
    Q_PROPERTY(QVariantList chapterBlocks READ chapterBlocks NOTIFY chapterChanged)
    Q_PROPERTY(QVariantList chapterToolbar READ chapterToolbar NOTIFY chapterChanged)
    Q_PROPERTY(QVariantList unifiedGlossary READ unifiedGlossary NOTIFY chapterChanged)
    Q_PROPERTY(QVariantMap inlineMarksByBlock READ inlineMarksByBlock NOTIFY chapterChanged)
    Q_PROPERTY(QStringList chapterTerms READ chapterTerms NOTIFY chapterChanged)
    Q_PROPERTY(QVariantMap chapterTermDefs READ chapterTermDefs NOTIFY chapterChanged)
    Q_PROPERTY(int chapterParas READ chapterParas NOTIFY chapterChanged)
    Q_PROPERTY(QVariantList postTools READ postTools NOTIFY chapterChanged)
    Q_PROPERTY(QVariantList blueprints READ blueprints NOTIFY chapterChanged)
    Q_PROPERTY(QStringList cachedTools READ cachedTools NOTIFY chapterChanged)

    Q_PROPERTY(QVariantMap arrival READ arrival NOTIFY arrivalChanged)
    Q_PROPERTY(bool arrivalActive READ arrivalActive NOTIFY arrivalChanged)

    Q_PROPERTY(QVariantList assistNotes READ assistNotes NOTIFY assistNotesChanged)
    Q_PROPERTY(bool showPins READ showPins WRITE setShowPins NOTIFY assistNotesChanged)
    Q_PROPERTY(QStringList activeSelectionBlockIds READ activeSelectionBlockIds NOTIFY selectionChanged)
    Q_PROPERTY(QString activeSelectionText READ activeSelectionText NOTIFY selectionChanged)

    Q_PROPERTY(QVariantMap toolSwitches READ toolSwitches NOTIFY switchesChanged)

    Q_PROPERTY(bool mapLoading READ mapLoading NOTIFY chapterChanged)
    Q_PROPERTY(int mapElapsedSec READ mapElapsedSec NOTIFY chapterChanged)
    Q_PROPERTY(QString mapError READ mapError NOTIFY chapterChanged)

    Q_PROPERTY(bool generatingCompanion READ generatingCompanion NOTIFY chapterChanged)
    Q_PROPERTY(int companionElapsedSec READ companionElapsedSec NOTIFY chapterChanged)
    Q_PROPERTY(QString companionError READ companionError NOTIFY chapterChanged)

    Q_PROPERTY(bool toolRunning READ toolRunning NOTIFY toolResultChanged)
    Q_PROPERTY(QString activeToolKey READ activeToolKey NOTIFY toolResultChanged)
    Q_PROPERTY(QString activeToolLabel READ activeToolLabel NOTIFY toolResultChanged)
    Q_PROPERTY(QString activeToolScope READ activeToolScope NOTIFY toolResultChanged)
    Q_PROPERTY(QString activeToolQuestion READ activeToolQuestion NOTIFY toolResultChanged)
    Q_PROPERTY(bool pinning READ pinning NOTIFY toolResultChanged)
    Q_PROPERTY(bool canPinResult READ canPinResult NOTIFY toolResultChanged)
    Q_PROPERTY(QVariantMap toolResult READ toolResult NOTIFY toolResultChanged)
    Q_PROPERTY(QString toolError READ toolError NOTIFY toolResultChanged)
    Q_PROPERTY(QString streamingText READ streamingText NOTIFY toolResultChanged)
    Q_PROPERTY(int toolElapsedSec READ toolElapsedSec NOTIFY toolResultChanged)
    Q_PROPERTY(QStringList loadingToolKeys READ loadingToolKeys NOTIFY toolResultChanged)

    Q_PROPERTY(QVariantList recordsLogs READ recordsLogs NOTIFY recordsChanged)
    Q_PROPERTY(QVariantMap recordsSummary READ recordsSummary NOTIFY recordsChanged)
    Q_PROPERTY(QVariantList readingHistory READ readingHistory NOTIFY readingHistoryChanged)
    Q_PROPERTY(QVariantMap readingHistorySummary READ readingHistorySummary NOTIFY readingHistoryChanged)

    Q_PROPERTY(QString chapterLanguage READ chapterLanguage NOTIFY zhHansChanged)
    Q_PROPERTY(QVariantMap zhHans READ zhHans NOTIFY zhHansChanged)
    Q_PROPERTY(QString zhHansStatus READ zhHansStatus NOTIFY zhHansChanged)
    Q_PROPERTY(QString zhHansMethod READ zhHansMethod NOTIFY zhHansChanged)
    Q_PROPERTY(QString zhHansTitle READ zhHansTitle NOTIFY zhHansChanged)
    Q_PROPERTY(bool zhHansRunning READ zhHansRunning NOTIFY zhHansChanged)
    Q_PROPERTY(QString zhHansProgressText READ zhHansProgressText NOTIFY zhHansChanged)
    Q_PROPERTY(int zhHansDoneBlocks READ zhHansDoneBlocks NOTIFY zhHansChanged)
    Q_PROPERTY(int zhHansTotalBlocks READ zhHansTotalBlocks NOTIFY zhHansChanged)
    Q_PROPERTY(QString zhHansError READ zhHansError NOTIFY zhHansChanged)
    Q_PROPERTY(bool zhHansBookRunning READ zhHansBookRunning NOTIFY zhHansBookChanged)
    Q_PROPERTY(QVariantMap zhHansBookStatus READ zhHansBookStatus NOTIFY zhHansBookChanged)
    Q_PROPERTY(QVariantMap zhHansEstimate READ zhHansEstimate NOTIFY zhHansEstimateChanged)
    Q_PROPERTY(bool zhHansEstimateLoading READ zhHansEstimateLoading NOTIFY zhHansEstimateChanged)
    Q_PROPERTY(QString zhViewMode READ zhViewMode WRITE setZhViewMode NOTIFY zhViewModeChanged)
    Q_PROPERTY(QString effectiveZhViewMode READ effectiveZhViewMode NOTIFY zhViewModeChanged)
    Q_PROPERTY(QString arrivalHlZh READ arrivalHlZh NOTIFY arrivalHlZhChanged)

public:
    explicit ReadingController(Backend *backend, QObject *parent = nullptr);
    ~ReadingController() override;

    QString viewMode() const { return m_viewMode; }
    QString readingBaseUrl() const { return m_baseUrl; }
    bool busy() const { return m_busy; }
    bool chapterPanelOpen() const { return m_chapterPanelOpen; }
    bool companionPanelOpen() const { return m_companionPanelOpen; }
    QString spineTab() const { return m_spineTab; }
    bool focusMode() const { return m_focusMode; }
    QObject *multiSelector() const;

    QString shelfQuery() const { return m_shelfQuery; }
    QString shelfStatusFilter() const;
    QVariantList shelfBooks() const { return m_shelfBooks; }
    QVariantList shelfRecent() const { return m_shelfRecent; }
    QVariantList filteredShelfBooks() const { return m_filteredShelf; }
    QObject *shelfModel() const;
    QVariantMap heroBook() const { return m_heroBook; }
    QVariantMap shelfStats() const { return m_shelfStats; }

    QString catalogQuery() const { return m_catalogQuery; }
    QString catalogSubject() const { return m_catalogSubject; }
    QVariantList catalogBooks() const { return m_catalogBooks; }
    QStringList subjects() const { return m_subjects; }

    QString selectedUid() const { return m_selectedUid; }
    QVariantMap currentBook() const { return m_currentBook; }
    QVariantMap currentBookProgress() const { return m_currentBookProgress; }
    QString currentBookStatus() const;
    QVariantList chapters() const { return m_chapters; }

    int selectedChapterNum() const { return m_selectedChapterNum; }
    QString pendingResumeBlockId() const { return m_pendingResumeBlockId; }
    QString selectedChapterUrl() const { return m_selectedChapterUrl; }
    QVariantMap readingProfile() const { return m_effectiveProfile; }
    QVariantMap effectiveProfile() const { return m_effectiveProfile; }
    QVariantList availableProfiles() const { return m_availableProfiles; }
    QString activeReadType() const;
    QVariantMap companionDoc() const { return m_companionDoc; }
    bool hasCuratedCompanion() const;
    bool companionStale() const;
    QVariantMap effectiveCompanionDoc() const { return m_effectiveCompanionDoc; }
    QVariantMap chapterInfo() const { return m_chapterInfo; }
    QVariantMap chapterMap() const { return m_chapterMap; }
    QVariantMap chapterPreflight() const { return m_chapterPreflight; }
    QVariantMap chapterFootnotes() const { return m_chapterFootnotes; }
    QVariantList chapterBlocks() const { return m_chapterBlocks; }
    QVariantList chapterToolbar() const { return m_chapterToolbar; }
    QVariantList unifiedGlossary() const { return m_unifiedGlossary; }
    QVariantMap inlineMarksByBlock() const { return m_inlineMarksByBlock; }
    QStringList chapterTerms() const { return m_chapterTerms; }
    QVariantMap chapterTermDefs() const { return m_chapterTermDefs; }
    int chapterParas() const { return m_chapterParas; }
    QVariantList postTools() const { return m_postTools; }
    QVariantList blueprints() const { return m_blueprints; }
    QStringList cachedTools() const { return m_cachedTools; }

    QVariantMap arrival() const { return m_arrival; }
    bool arrivalActive() const;

    QVariantList assistNotes() const { return m_assistNotes; }
    bool showPins() const { return m_showPins; }
    QStringList activeSelectionBlockIds() const { return m_activeSelectionBlockIds; }
    QString activeSelectionText() const { return m_activeSelectionText; }

    QVariantMap toolSwitches() const { return m_toolSwitches; }

    bool mapLoading() const { return m_mapLoading; }
    int mapElapsedSec() const { return m_mapElapsedSec; }
    QString mapError() const { return m_mapError; }

    bool generatingCompanion() const { return m_generatingCompanion; }
    int companionElapsedSec() const { return m_companionElapsedSec; }
    QString companionError() const { return m_companionError; }

    bool toolRunning() const { return m_toolRunning; }
    QString activeToolKey() const { return m_activeToolKey; }
    QString activeToolLabel() const { return m_activeToolLabel; }
    QString activeToolScope() const { return m_activeToolScope; }
    QString activeToolQuestion() const { return m_activeToolQuestion; }
    bool pinning() const { return m_pinning; }
    bool canPinResult() const;
    QVariantMap toolResult() const { return m_toolResult; }
    QString toolError() const { return m_toolError; }
    QString streamingText() const { return m_streamingText; }
    int toolElapsedSec() const { return m_toolElapsedSec; }
    QStringList loadingToolKeys() const;

    QVariantList recordsLogs() const { return m_recordsLogs; }
    QVariantMap recordsSummary() const { return m_recordsSummary; }
    QVariantList readingHistory() const { return m_readingHistory; }
    QVariantMap readingHistorySummary() const { return m_readingHistorySummary; }

    QString chapterLanguage() const { return m_chapterLanguage; }
    QVariantMap zhHans() const { return m_zhHans; }
    QString zhHansStatus() const;
    QString zhHansMethod() const;
    QString zhHansTitle() const;
    bool zhHansRunning() const;
    QString zhHansProgressText() const;
    int zhHansDoneBlocks() const;
    int zhHansTotalBlocks() const;
    QString zhHansError() const { return m_zhHansError; }
    bool zhHansBookRunning() const { return m_zhHansBookRunning; }
    QVariantMap zhHansBookStatus() const { return m_zhHansBookStatus; }
    QVariantMap zhHansEstimate() const { return m_zhHansEstimate; }
    bool zhHansEstimateLoading() const { return m_zhHansEstimateLoading; }
    QString zhViewMode() const;
    QString effectiveZhViewMode() const;
    QString arrivalHlZh() const { return m_arrivalHlZh; }

    void setViewMode(const QString &mode);
    void setChapterPanelOpen(bool open);
    void setCompanionPanelOpen(bool open);
    void setSpineTab(const QString &tab);
    void setFocusMode(bool enabled);
    void setShelfQuery(const QString &query);
    void setShelfStatusFilter(const QString &filter);
    void setCatalogQuery(const QString &query);
    void setCatalogSubject(const QString &subject);
    void setShowPins(bool show);

    Q_INVOKABLE void activate();
    Q_INVOKABLE void refreshShelf();
    Q_INVOKABLE void refreshCatalog();
    Q_INVOKABLE void refreshRecords();
    Q_INVOKABLE void refreshReadingHistory();
    Q_INVOKABLE void recordChapterProgress(const QString &uid, int chapterNum, const QString &blockId = {});
    Q_INVOKABLE void setBookReadingStatus(const QString &uid, const QString &status, int chapterNum = 0);
    Q_INVOKABLE void clearPendingResumeBlock();
    Q_INVOKABLE void openBook(const QString &uid, int chapterNum = 0, const QVariantMap &arrival = {});
    Q_INVOKABLE void openChapterLink(const QString &uid, int chapterNum, const QVariantMap &arrival = {});
    Q_INVOKABLE bool openHref(const QString &href);
    Q_INVOKABLE void dismissArrival();
    Q_INVOKABLE void selectChapter(int chapterNum);
    Q_INVOKABLE void toggleFocusMode();
    Q_INVOKABLE void setReadTypeOverride(const QString &readType);
    Q_INVOKABLE QVariantList inlineMarksForBlock(const QString &blockId) const;
    Q_INVOKABLE int noteIndexForBlock(const QString &blockId) const;
    Q_INVOKABLE bool toolEnabled(const QString &key) const;
    Q_INVOKABLE void toggleTool(const QString &key);
    Q_INVOKABLE bool isPostToolCached(const QString &kind, const QString &key) const;
    Q_INVOKABLE bool isToolLoading(const QString &kind, const QString &key) const;
    Q_INVOKABLE void setSelection(const QStringList &blockIds, const QString &text);
    Q_INVOKABLE void clearSelection();
    Q_INVOKABLE void runPostTool(const QString &kind, const QString &key, const QString &label, bool force = false);
    Q_INVOKABLE void runSelectionAssist(const QString &action, const QString &label, const QStringList &blockIds,
                                        const QString &selectedText, const QString &question = {}, bool force = false);
    Q_INVOKABLE void askCompanion(const QString &question, bool useSelection = true);
    Q_INVOKABLE void switchActiveToolToChapter();
    Q_INVOKABLE void cancelActiveTool();
    Q_INVOKABLE void pinCurrentResult();
    Q_INVOKABLE void deleteAssistNote(const QString &noteId);
    Q_INVOKABLE void clearToolResult();
    Q_INVOKABLE void generateCompanion(bool force = false);
    Q_INVOKABLE void cancelCompanion();
    Q_INVOKABLE void generateChapterMap(bool force = false);
    Q_INVOKABLE void cancelChapterMap();

    Q_INVOKABLE void setZhViewMode(const QString &mode);
    Q_INVOKABLE bool hasZhBlock(const QString &blockId) const;
    Q_INVOKABLE QVariantMap zhBlockFor(const QString &blockId) const;
    Q_INVOKABLE void convertChapterZhHans(const QString &mode = QStringLiteral("auto"), bool force = false);
    Q_INVOKABLE void cancelChapterZhHans();
    Q_INVOKABLE void fetchBookZhHansEstimate();
    Q_INVOKABLE void startBookZhHans(const QString &mode = QStringLiteral("auto"), bool force = false);
    Q_INVOKABLE void cancelBookZhHans();

    Q_INVOKABLE static bool isRedundantSummary(const QString &summary, const QString &readingNote);
    static QString chapterUrlFor(const QString &baseUrl, const QString &uid, int chapterNum);
    static QString postToolCacheKey(const QString &readType, const QString &kind, const QString &key);
    static QString firstValidAnchorForResult(const QVariantMap &result, const QVariantList &blocks);
    static QVariantList extractReadingSseEvents(QByteArray &buffer);
    static QVariantMap fallbackProfileMap();

signals:
    void stateChanged();
    void shelfChanged();
    void catalogChanged();
    void bookChanged();
    void chapterChanged();
    void arrivalChanged();
    void assistNotesChanged();
    void selectionChanged();
    void notePinned(const QString &noteId, const QString &anchorBlockId);
    void switchesChanged();
    void toolResultChanged();
    void recordsChanged();
    void readingHistoryChanged();
    void zhHansChanged();
    void zhHansBookChanged();
    void zhHansEstimateChanged();
    void zhHansEstimateReady(const QVariantMap &estimate);
    void zhViewModeChanged();
    void arrivalHlZhChanged();

private:
    struct InFlightAssist {
        QString reqKey;
        QString toolKey;
        QString label;
        QString action;
        QString blueprint;
        QString scope;
        QString question;
        QString requestedCacheKey;
        QString uid;
        int ch = 0;
        int token = 0;
        qint64 startedAtMs = 0;
        QPointer<QNetworkReply> reply;
        QByteArray sseBuffer;
        QString streamBuf;
        QVariantMap figure;
        QString diagramHtml;
        bool doneReceived = false;
    };

    void resetState();
    void withBase(std::function<void(const QString &baseUrl)> fn);
    void rebuildFilteredShelf();
    void rebuildEffectiveProfile();
    void rebuildChapterDerived();
    void rebuildUnifiedGlossaryAndMarks();
    void rebuildEffectiveCompanion();
    void updateChapterUrl();
    void fetchChapterMeta(const QString &uid, int chapterNum);
    void refreshCachedTools(const QString &uid, int chapterNum);
    void loadDefaultSwitches();
    void loadDefaultToolbar();
    void openCompanionIfNeeded();
    void setArrival(const QVariantMap &arrival);
    void abortAllInFlight();
    void releaseInFlight(const std::shared_ptr<InFlightAssist> &entry);
    void reconcileCachedTools(const std::shared_ptr<InFlightAssist> &entry, const QVariantMap &payload);
    void handleAssistDone(const std::shared_ptr<InFlightAssist> &entry, const QVariantMap &payload);
    void handleAssistEvent(const std::shared_ptr<InFlightAssist> &entry, const QString &evName,
                           const QVariantMap &payload);
    void submitAssistRequest(const QString &uid, int ch, const QVariantMap &body, const QString &rt,
                             const QString &cleanKind, const QString &cleanKey, const QString &titleBase,
                             const QString &scope, const QString &question, bool force);
    void handleZhHansSseEvent(const QString &uid, int ch, const QString &evName, const QVariantMap &payload);
    void abortZhHansReply();
    void pollBookZhHansStatus();
    void refreshBookMetaOnly(const QString &uid);
    void syncChapterZhHansSummaryToToc(int ch);
    void maybeConvertArrivalHl();
    void applyProgressUpdate(const QString &uid, const QVariantMap &progress, int optimisticChapter = 0);
    bool hasUsableZhContent() const;

    Backend *m_backend = nullptr;
    MultiBlockSelector *m_multiSelector = nullptr;
    ShelfListModel *m_shelfModel = nullptr;
    QString m_baseUrl;
    QString m_viewMode = QStringLiteral("shelf");
    bool m_busy = false;
    bool m_shelfDirty = false;
    bool m_catalogDirty = false;
    bool m_chapterPanelOpen = true;
    bool m_companionPanelOpen = false;
    QString m_spineTab = QStringLiteral("toc");
    bool m_focusMode = false;
    bool m_preFocusChapterOpen = true;
    bool m_preFocusCompanionOpen = false;
    bool m_preFocusSidebarCollapsed = false;

    QString m_shelfQuery;
    QVariantList m_shelfBooks;
    QVariantList m_shelfRecent;
    QVariantList m_filteredShelf;
    QVariantMap m_heroBook;
    QVariantMap m_shelfStats;

    QString m_catalogQuery;
    QString m_catalogSubject;
    QVariantList m_catalogBooks;
    QStringList m_subjects;

    QString m_selectedUid;
    QVariantMap m_currentBook;
    QVariantMap m_currentBookProgress;
    QVariantList m_chapters;
    int m_selectedChapterNum = 0;
    QString m_pendingResumeBlockId;
    bool m_keepPendingResumeOnce = false;
    QString m_selectedChapterUrl;

    QVariantMap m_readingProfile;
    QVariantMap m_effectiveProfile;
    QVariantList m_availableProfiles;
    QVariantMap m_companionDoc;
    QVariantMap m_effectiveCompanionDoc;
    QVariantMap m_chapterInfo;
    QVariantMap m_chapterMap;
    QVariantMap m_chapterPreflight;
    QVariantMap m_chapterFootnotes;
    QVariantList m_chapterBlocks;
    QVariantList m_chapterToolbar;
    QVariantList m_unifiedGlossary;
    QVariantMap m_inlineMarksByBlock;
    QVariantList m_assistNotes;
    bool m_showPins = true;
    QStringList m_activeSelectionBlockIds;
    QString m_activeSelectionText;
    QString m_activeToolScope = QStringLiteral("chapter");
    QString m_activeToolQuestion;
    bool m_pinning = false;
    QVariantList m_chapterMapTerms;
    QStringList m_chapterTerms;
    QVariantMap m_chapterTermDefs;
    int m_chapterParas = 0;
    QVariantList m_postTools;
    QVariantList m_blueprints;
    QStringList m_cachedTools;
    QVariantMap m_toolSwitches;

    QVariantMap m_arrival;

    bool m_mapLoading = false;
    qint64 m_mapStartedAtMs = 0;
    int m_mapElapsedSec = 0;
    QString m_mapError;
    QPointer<QNetworkReply> m_mapReply;
    QTimer m_mapTimer;

    bool m_generatingCompanion = false;
    qint64 m_companionStartedAtMs = 0;
    int m_companionElapsedSec = 0;
    QString m_companionError;
    QPointer<QNetworkReply> m_companionReply;
    QTimer m_companionTimer;

    bool m_toolRunning = false;
    QString m_activeToolKey;
    QString m_activeToolLabel;
    QVariantMap m_toolResult;
    QString m_toolError;
    QString m_streamingText;
    int m_toolElapsedSec = 0;
    QTimer m_toolTimer;
    int m_nextRequestToken = 0;
    int m_activeRequestToken = 0;
    QHash<QString, std::shared_ptr<InFlightAssist>> m_inFlight;

    QVariantList m_recordsLogs;
    QVariantMap m_recordsSummary;
    QVariantList m_readingHistory;
    QVariantMap m_readingHistorySummary;

    QString m_chapterLanguage = QStringLiteral("zh-Hans");
    QVariantMap m_zhHans;
    bool m_zhHansRunning = false;
    QString m_zhHansError;
    int m_zhHansChunkDone = 0;
    int m_zhHansChunkTotal = 0;
    int m_zhHansChunkCount = 0;
    bool m_zhHansSawZeroChunk = false;
    bool m_zhHansDoneReceived = false;
    QByteArray m_zhHansSseBuffer;
    QPointer<QNetworkReply> m_zhHansReply;

    bool m_zhHansBookRunning = false;
    QVariantMap m_zhHansBookStatus;
    QTimer m_zhHansBookTimer;
    QVariantMap m_zhHansEstimate;
    bool m_zhHansEstimateLoading = false;

    QString m_arrivalHlZh;
    QString m_arrivalHlZhSource;
    QPointer<QNetworkReply> m_arrivalHlReply;
};
