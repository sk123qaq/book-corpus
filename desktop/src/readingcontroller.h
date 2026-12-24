#pragma once

#include <QObject>
#include <QString>
#include <QStringList>
#include <QVariantList>
#include <QVariantMap>

class Backend;

// Native Qt controller for Reading outer chrome (shelf, catalog, book/chapter
// tree, per-type post_tools & companion switches, records log). Only the rich
// chapter body & diagram_renderer.js blueprint canvas use borderless WebEngine.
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
    Q_PROPERTY(QStringList chapterTerms READ chapterTerms NOTIFY chapterChanged)
    Q_PROPERTY(int chapterParas READ chapterParas NOTIFY chapterChanged)
    Q_PROPERTY(QVariantList postTools READ postTools NOTIFY chapterChanged)
    Q_PROPERTY(QVariantList blueprints READ blueprints NOTIFY chapterChanged)
    Q_PROPERTY(QVariantMap toolSwitches READ toolSwitches NOTIFY switchesChanged)
    Q_PROPERTY(bool generatingCompanion READ generatingCompanion NOTIFY chapterChanged)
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
    QStringList chapterTerms() const { return m_chapterTerms; }
    int chapterParas() const { return m_chapterParas; }
    QVariantList postTools() const { return m_postTools; }
    QVariantList blueprints() const { return m_blueprints; }
    QVariantMap toolSwitches() const { return m_toolSwitches; }
    bool generatingCompanion() const { return m_generatingCompanion; }
    QVariantList recordsLogs() const { return m_recordsLogs; }
    QVariantMap recordsSummary() const { return m_recordsSummary; }

    void setViewMode(const QString &mode);
    void setChapterPanelOpen(bool open);
    void setCompanionPanelOpen(bool open);
    void setShelfQuery(const QString &query);
    void setCatalogQuery(const QString &query);
    void setCatalogSubject(const QString &subject);

    Q_INVOKABLE void activate();
    Q_INVOKABLE void refreshShelf();
    Q_INVOKABLE void refreshCatalog();
    Q_INVOKABLE void refreshRecords();
    Q_INVOKABLE void openBook(const QString &uid, int chapterNum = 0);
    Q_INVOKABLE void selectChapter(int chapterNum);
    Q_INVOKABLE bool toolEnabled(const QString &key) const;
    Q_INVOKABLE void toggleTool(const QString &key);
    Q_INVOKABLE void generateCompanion();
    Q_INVOKABLE void generateChapterMap();

    static QString chapterUrlFor(const QString &baseUrl, const QString &uid, int chapterNum);

signals:
    void stateChanged();
    void shelfChanged();
    void catalogChanged();
    void bookChanged();
    void chapterChanged();
    void switchesChanged();
    void recordsChanged();

private:
    void resetState();
    void withBase(std::function<void(const QString &baseUrl)> fn);
    void rebuildFilteredShelf();
    void rebuildChapterDerived();
    void updateChapterUrl();
    void fetchChapterMeta(const QString &uid, int chapterNum);
    void loadDefaultSwitches();

    Backend *m_backend = nullptr;
    QString m_baseUrl;
    QString m_viewMode = QStringLiteral("shelf");
    bool m_busy = false;
    bool m_chapterPanelOpen = true;
    bool m_companionPanelOpen = true;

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
    QStringList m_chapterTerms;
    int m_chapterParas = 0;
    QVariantList m_postTools;
    QVariantList m_blueprints;
    QVariantMap m_toolSwitches;
    bool m_generatingCompanion = false;

    QVariantList m_recordsLogs;
    QVariantMap m_recordsSummary;
};
