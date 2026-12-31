#pragma once

#include <QAbstractListModel>
#include <QColor>
#include <QString>
#include <QVariantList>
#include <QVector>

// Lightweight C++ list model backing the Reading Shelf GridView.
// Precomputes display title, cover colors, meta text, badges, and search
// haystack once per load so scrolling 1,800+ books with reuseItems: true does
// zero QVariantMap marshaling and zero JS evaluation per delegate.
class ShelfListModel : public QAbstractListModel {
    Q_OBJECT
    Q_PROPERTY(int count READ count NOTIFY countChanged)
    Q_PROPERTY(QString statusFilter READ statusFilter WRITE setStatusFilter NOTIFY statusFilterChanged)
    Q_PROPERTY(int totalCount READ totalCount NOTIFY countsChanged)
    Q_PROPERTY(int readingCount READ readingCount NOTIFY countsChanged)
    Q_PROPERTY(int finishedCount READ finishedCount NOTIFY countsChanged)
    Q_PROPERTY(int notesCount READ notesCount NOTIFY countsChanged)

public:
    enum Role {
        UidRole = Qt::UserRole + 1,
        DisplayTitleRole,
        AuthorRole,
        SubjectRole,
        MetaTextRole,
        CoverTopRole,
        CoverBottomRole,
        ZhBadgeRole,
        RecentLabelRole,
        ReadingStatusRole,
        LastChapterRole,
        TotalChaptersRole,
        ProgressRatioRole,
        StatusBadgeRole,
    };

    explicit ShelfListModel(QObject *parent = nullptr);

    int rowCount(const QModelIndex &parent = QModelIndex()) const override;
    QVariant data(const QModelIndex &index, int role = Qt::DisplayRole) const override;
    QHash<int, QByteArray> roleNames() const override;

    int count() const { return m_filtered.size(); }
    QString statusFilter() const { return m_statusFilter; }
    int totalCount() const { return m_totalCount; }
    int readingCount() const { return m_readingCount; }
    int finishedCount() const { return m_finishedCount; }
    int notesCount() const { return m_notesCount; }

    void setBooks(const QVariantList &books, const QString &recentUid, const QString &recentChapter,
                  bool preferZhTitle);
    void setQuery(const QString &query);
    void setStatusFilter(const QString &filter);
    void setPreferZhTitle(bool preferZhTitle);
    void updateBookProgress(const QString &uid, const QVariantMap &progress);
    void clear();

signals:
    void countChanged();
    void statusFilterChanged();
    void countsChanged();

private:
    struct Entry {
        QString uid;
        QString title;
        QString zhTitle;
        QString displayTitle;
        QString author;
        QString subject;
        QString metaText;
        QColor coverTop;
        QColor coverBottom;
        QString zhBadge;
        QString recentLabel;
        QString readingStatus;
        int lastChapter = 0;
        int totalChapters = 0;
        int readChaptersCount = 0;
        int packs = 0;
        QString lastReadAt;
        QString finishedAt;
        double progressRatio = 0.0;
        QString statusBadge;
        QString searchHaystack;
    };

    static QString normalizeStatusFilter(const QString &filter);
    static QString normalizeReadingStatus(const QString &status);
    static void recomputeProgressDerived(Entry &e);
    void recomputeCounts();
    void applyFilter();

    QVector<Entry> m_all;
    QVector<int> m_filtered;
    QString m_query;
    QString m_statusFilter = QStringLiteral("all");
    int m_totalCount = 0;
    int m_readingCount = 0;
    int m_finishedCount = 0;
    int m_notesCount = 0;
    bool m_preferZhTitle = true;
};
