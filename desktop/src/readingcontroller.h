#pragma once

#include <QObject>
#include <QString>
#include <QStringList>
#include <QVariantList>
#include <QVariantMap>

class Backend;

// Native Qt controller for Reading outer chrome (shelf, catalog, book/chapter
// tree, per-type post_tools & companion switches, selection assist, pinned
// margin notes, records log). Blueprint diagrams use lazy WebEngine.
class ReadingController : public QObject {
    Q_OBJECT
    Q_PROPERTY(QString viewMode READ viewMode WRITE setViewMode NOTIFY stateChanged)
    Q_PROPERTY(QString readingBaseUrl READ readingBaseUrl NOTIFY stateChanged)
    Q_PROPERTY(bool busy READ busy NOTIFY stateChanged)
    Q_PROPERTY(bool chapterPanelOpen READ chapterPanelOpen WRITE setChapterPanelOpen NOTIFY stateChanged)
    Q_PROPERTY(bool companionPanelOpen READ companionPanelOpen WRITE setCompanionPanelOpen NOTIFY stateChanged)
    Q_PROPERTY(QString shelfQuery READ shelfQuery WRITE setShelfQuery NOTIFY shelfChanged)
    Q_PROPERTY(QVariantList shelfBooks READ shelfBooks NOTIFY shelfChanged)
    Q_PROPERTY(QVariantList shelfRecent READ shelfRecent NOTIFY shelfChanged)
    Q_PROPERTY(QVariantList filteredShelfBooks READ filteredShelfBooks NOTIFY shelfChanged)
    Q_PROPERTY(QVariantMap shelfStats READ shelfStats NOTIFY shelfChanged)
    Q_PROPERTY(QString catalogQuery READ catalogQuery WRITE setCatalogQuery NOTIFY catalogChanged)
    Q_PROPERTY(QString catalogSubject READ catalogSubject WRITE setCatalogSubject NOTIFY catalogChanged)
    Q_PROPERTY(QVariantList catalogBooks READ catalogBooks NOTIFY catalogChanged)
    Q_PROPERTY(QStringList subjects READ subjects NOTIFY catalogChanged)
    Q_PROPERTY(QString selectedUid READ selectedUid NOTIFY bookChanged)
    Q_PROPERTY(QVariantMap currentBook READ currentBook NOTIFY bookChanged)
    Q_PROPERTY(QVariantList chapters READ chapters NOTIFY bookChanged)
    Q_PROPERTY(int selectedChapterNum READ selectedChapterNum NOTIFY chapterChanged)
    Q_PROPERTY(QString selectedChapterUrl READ selectedChapterUrl NOTIFY chapterChanged)
    Q_PROPERTY(QVariantMap readingProfile READ readingProfile NOTIFY chapterChanged)
    Q_PROPERTY(QVariantMap companionDoc READ companionDoc NOTIFY chapterChanged)
    Q_PROPERTY(QVariantMap chapterInfo READ chapterInfo NOTIFY chapterChanged)
    Q_PROPERTY(QVariantList chapterBlocks READ chapterBlocks NOTIFY chapterChanged)
    Q_PROPERTY(QVariantList chapterToolbar READ chapterToolbar NOTIFY chapterChanged)
    Q_PROPERTY(QVariantList assistNotes READ assistNotes NOTIFY assistNotesChanged)
    Q_PROPERTY(bool showPins READ showPins WRITE setShowPins NOTIFY assistNotesChanged)
    Q_PROPERTY(QStringList activeSelectionBlockIds READ activeSelectionBlockIds NOTIFY selectionChanged)
    Q_PROPERTY(QString activeSelectionText READ activeSelectionText NOTIFY selectionChanged)
    Q_PROPERTY(QString activeToolScope READ activeToolScope NOTIFY toolResultChanged)
    Q_PROPERTY(QString activeToolQuestion READ activeToolQuestion NOTIFY toolResultChanged)
    Q_PROPERTY(bool pinning READ pinning NOTIFY toolResultChanged)
    Q_PROPERTY(bool canPinResult READ canPinResult NOTIFY toolResultChanged)
    Q_PROPERTY(QStringList chapterTerms READ chapterTerms NOTIFY chapterChanged)
    Q_PROPERTY(QVariantMap chapterTermDefs READ chapterTermDefs NOTIFY chapterChanged)
    Q_PROPERTY(int chapterParas READ chapterParas NOTIFY chapterChanged)
    Q_PROPERTY(QVariantList postTools READ postTools NOTIFY chapterChanged)
    Q_PROPERTY(QVariantList blueprints READ blueprints NOTIFY chapterChanged)
    Q_PROPERTY(QStringList cachedTools READ cachedTools NOTIFY chapterChanged)
    Q_PROPERTY(QVariantMap toolSwitches READ toolSwitches NOTIFY switchesChanged)
    Q_PROPERTY(bool generatingCompanion READ generatingCompanion NOTIFY chapterChanged)
    Q_PROPERTY(bool toolRunning READ toolRunning NOTIFY toolResultChanged)
    Q_PROPERTY(QString activeToolKey READ activeToolKey NOTIFY toolResultChanged)
    Q_PROPERTY(QString activeToolLabel READ activeToolLabel NOTIFY toolResultChanged)
    Q_PROPERTY(QVariantMap toolResult READ toolResult NOTIFY toolResultChanged)
    Q_PROPERTY(QString toolError READ toolError NOTIFY toolResultChanged)
    Q_PROPERTY(QVariantList recordsLogs READ recordsLogs NOTIFY recordsChanged)
    Q_PROPERTY(QVariantMap recordsSummary READ recordsSummary NOTIFY recordsChanged)

public:
    explicit ReadingController(Backend *backend, QObject *parent = nullptr);

    QString viewMode() const { return m_viewMode; }
    QString readingBaseUrl() const { return m_baseUrl; }
    bool busy() const { return m_busy; }
    bool chapterPanelOpen() const { return m_chapterPanelOpen; }
    bool companionPanelOpen() const { return m_companionPanelOpen; }
    QString shelfQuery() const { return m_shelfQuery; }
    QVariantList shelfBooks() const { return m_shelfBooks; }
    QVariantList shelfRecent() const { return m_shelfRecent; }
    QVariantList filteredShelfBooks() const { return m_filteredShelf; }
    QVariantMap shelfStats() const { return m_shelfStats; }
    QString catalogQuery() const { return m_catalogQuery; }
    QString catalogSubject() const { return m_catalogSubject; }
    QVariantList catalogBooks() const { return m_catalogBooks; }
    QStringList subjects() const { return m_subjects; }
    QString selectedUid() const { return m_selectedUid; }
    QVariantMap currentBook() const { return m_currentBook; }
    QVariantList chapters() const { return m_chapters; }
    int selectedChapterNum() const { return m_selectedChapterNum; }
    QString selectedChapterUrl() const { return m_selectedChapterUrl; }
    QVariantMap readingProfile() const { return m_readingProfile; }
    QVariantMap companionDoc() const { return m_companionDoc; }
    QVariantMap chapterInfo() const { return m_chapterInfo; }
    QVariantList chapterBlocks() const { return m_chapterBlocks; }
    QVariantList chapterToolbar() const { return m_chapterToolbar; }
    QVariantList assistNotes() const { return m_assistNotes; }
    bool showPins() const { return m_showPins; }
    QStringList activeSelectionBlockIds() const { return m_activeSelectionBlockIds; }
    QString activeSelectionText() const { return m_activeSelectionText; }
    QString activeToolScope() const { return m_activeToolScope; }
    QString activeToolQuestion() const { return m_activeToolQuestion; }
    bool pinning() const { return m_pinning; }
    bool canPinResult() const;
    QStringList chapterTerms() const { return m_chapterTerms; }
    QVariantMap chapterTermDefs() const { return m_chapterTermDefs; }
    int chapterParas() const { return m_chapterParas; }
    QVariantList postTools() const { return m_postTools; }
    QVariantList blueprints() const { return m_blueprints; }
    QStringList cachedTools() const { return m_cachedTools; }
    QVariantMap toolSwitches() const { return m_toolSwitches; }
    bool generatingCompanion() const { return m_generatingCompanion; }
    bool toolRunning() const { return m_toolRunning; }
    QString activeToolKey() const { return m_activeToolKey; }
    QString activeToolLabel() const { return m_activeToolLabel; }
    QVariantMap toolResult() const { return m_toolResult; }
    QString toolError() const { return m_toolError; }
    QVariantList recordsLogs() const { return m_recordsLogs; }
    QVariantMap recordsSummary() const { return m_recordsSummary; }

    void setViewMode(const QString &mode);
    void setChapterPanelOpen(bool open);
    void setCompanionPanelOpen(bool open);
    void setShelfQuery(const QString &query);
    void setCatalogQuery(const QString &query);
    void setCatalogSubject(const QString &subject);
    void setShowPins(bool show);

    Q_INVOKABLE void activate();
    Q_INVOKABLE void refreshShelf();
    Q_INVOKABLE void refreshCatalog();
    Q_INVOKABLE void refreshRecords();
    Q_INVOKABLE void openBook(const QString &uid, int chapterNum = 0);
    Q_INVOKABLE void selectChapter(int chapterNum);
    Q_INVOKABLE bool toolEnabled(const QString &key) const;
    Q_INVOKABLE void toggleTool(const QString &key);
    Q_INVOKABLE bool isPostToolCached(const QString &kind, const QString &key) const;
    Q_INVOKABLE void setSelection(const QStringList &blockIds, const QString &text);
    Q_INVOKABLE void clearSelection();
    Q_INVOKABLE void runPostTool(const QString &kind, const QString &key, const QString &label, bool force = false);
    Q_INVOKABLE void runSelectionAssist(const QString &action, const QString &label, const QStringList &blockIds,
                                        const QString &selectedText, const QString &question = {}, bool force = false);
    Q_INVOKABLE void askCompanion(const QString &question, bool useSelection = true);
    Q_INVOKABLE void switchActiveToolToChapter();
    Q_INVOKABLE void pinCurrentResult();
    Q_INVOKABLE void deleteAssistNote(const QString &noteId);
    Q_INVOKABLE void clearToolResult();
    Q_INVOKABLE void generateCompanion(bool force = false);
    Q_INVOKABLE void generateChapterMap();

    static QString chapterUrlFor(const QString &baseUrl, const QString &uid, int chapterNum);
    static QString postToolCacheKey(const QString &readType, const QString &kind, const QString &key);
    static QString firstValidAnchorForResult(const QVariantMap &result, const QVariantList &blocks);

signals:
    void stateChanged();
    void shelfChanged();
    void catalogChanged();
    void bookChanged();
    void chapterChanged();
    void assistNotesChanged();
    void selectionChanged();
    void notePinned(const QString &noteId, const QString &anchorBlockId);
    void switchesChanged();
    void toolResultChanged();
    void recordsChanged();

private:
    void resetState();
    void withBase(std::function<void(const QString &baseUrl)> fn);
    void rebuildFilteredShelf();
    void rebuildChapterDerived();
    void updateChapterUrl();
    void fetchChapterMeta(const QString &uid, int chapterNum);
    void loadDefaultSwitches();
    void loadDefaultToolbar();
    void openCompanionIfNeeded();
    void submitAssistRequest(const QString &uid, int ch, int reqGen, const QVariantMap &body,
                             const QString &rt, const QString &cleanKind, const QString &cleanKey,
                             bool updateCacheKey);

    Backend *m_backend = nullptr;
    QString m_baseUrl;
    QString m_viewMode = QStringLiteral("shelf");
    bool m_busy = false;
    bool m_shelfDirty = false;
    bool m_catalogDirty = false;
    bool m_chapterPanelOpen = true;
    bool m_companionPanelOpen = false;

    QString m_shelfQuery;
    QVariantList m_shelfBooks;
    QVariantList m_shelfRecent;
    QVariantList m_filteredShelf;
    QVariantMap m_shelfStats;

    QString m_catalogQuery;
    QString m_catalogSubject;
    QVariantList m_catalogBooks;
    QStringList m_subjects;

    QString m_selectedUid;
    QVariantMap m_currentBook;
    QVariantList m_chapters;
    int m_selectedChapterNum = 0;
    QString m_selectedChapterUrl;

    QVariantMap m_readingProfile;
    QVariantMap m_companionDoc;
    QVariantMap m_chapterInfo;
    QVariantList m_chapterBlocks;
    QVariantList m_chapterToolbar;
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
    bool m_generatingCompanion = false;
    bool m_toolRunning = false;
    QString m_activeToolKey;
    QString m_activeToolLabel;
    QVariantMap m_toolResult;
    QString m_toolError;
    int m_toolReqGen = 0;

    QVariantList m_recordsLogs;
    QVariantMap m_recordsSummary;
};
