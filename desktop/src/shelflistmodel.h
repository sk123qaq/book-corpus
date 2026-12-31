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
    };

    explicit ShelfListModel(QObject *parent = nullptr);

    int rowCount(const QModelIndex &parent = QModelIndex()) const override;
    QVariant data(const QModelIndex &index, int role = Qt::DisplayRole) const override;
    QHash<int, QByteArray> roleNames() const override;

    int count() const { return m_filtered.size(); }

    void setBooks(const QVariantList &books, const QString &recentUid, const QString &recentChapter,
                  bool preferZhTitle);
    void setQuery(const QString &query);
    void setPreferZhTitle(bool preferZhTitle);
    void clear();

signals:
    void countChanged();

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
        QString searchHaystack;
    };

    void applyFilter();

    QVector<Entry> m_all;
    QVector<int> m_filtered;
    QString m_query;
    bool m_preferZhTitle = true;
};
