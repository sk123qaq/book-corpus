#include "shelflistmodel.h"

#include <QVariantMap>

#include <algorithm>

namespace {

struct CoverColorPair {
    QColor top;
    QColor bottom;
};

const CoverColorPair &coverColorsFor(const QString &seed) {
    static const CoverColorPair pairs[10] = {
        {QColor(QStringLiteral("#5d1f26")), QColor(QStringLiteral("#2c1013"))},
        {QColor(QStringLiteral("#274156")), QColor(QStringLiteral("#101d29"))},
        {QColor(QStringLiteral("#7a5a22")), QColor(QStringLiteral("#3d2c0e"))},
        {QColor(QStringLiteral("#2e4a3e")), QColor(QStringLiteral("#14231c"))},
        {QColor(QStringLiteral("#4a3556")), QColor(QStringLiteral("#211629"))},
        {QColor(QStringLiteral("#6d3a2a")), QColor(QStringLiteral("#331a12"))},
        {QColor(QStringLiteral("#334155")), QColor(QStringLiteral("#171f2a"))},
        {QColor(QStringLiteral("#5c4632")), QColor(QStringLiteral("#2b1f14"))},
        {QColor(QStringLiteral("#2f4a44")), QColor(QStringLiteral("#14231f"))},
        {QColor(QStringLiteral("#71313d")), QColor(QStringLiteral("#341219"))},
    };
    quint32 h = 0;
    for (const QChar ch : seed)
        h = h * 31u + ch.unicode();
    return pairs[h % 10u];
}

QString formatCharsCount(qint64 chars) {
    if (chars >= 10000) {
        QString s = QString::number(static_cast<double>(chars) / 10000.0, 'f', 1);
        if (s.endsWith(QLatin1String(".0")))
            s.chop(2);
        return s + QStringLiteral(" 万字");
    }
    return QString::number(chars) + QStringLiteral(" 字");
}

QString formatZhBadge(const QVariantMap &book) {
    const QVariantMap summary = book.value(QStringLiteral("zh_hans_summary")).toMap();
    const int done = summary.value(QStringLiteral("done_chapters")).toInt();
    const int total = summary.value(QStringLiteral("total_chapters")).toInt();
    if (done <= 0)
        return {};
    if (total > 0 && done >= total)
        return QStringLiteral("简");
    return total > 0 ? QStringLiteral("简 %1/%2").arg(done).arg(total) : QStringLiteral("简");
}

} // namespace

ShelfListModel::ShelfListModel(QObject *parent)
    : QAbstractListModel(parent) {}

int ShelfListModel::rowCount(const QModelIndex &parent) const {
    if (parent.isValid())
        return 0;
    return m_filtered.size();
}

QVariant ShelfListModel::data(const QModelIndex &index, int role) const {
    if (!index.isValid())
        return {};
    const int row = index.row();
    if (row < 0 || row >= m_filtered.size())
        return {};
    const Entry &e = m_all.at(m_filtered.at(row));
    switch (role) {
    case UidRole:
        return e.uid;
    case DisplayTitleRole:
        return e.displayTitle;
    case AuthorRole:
        return e.author;
    case SubjectRole:
        return e.subject;
    case MetaTextRole:
        return e.metaText;
    case CoverTopRole:
        return e.coverTop;
    case CoverBottomRole:
        return e.coverBottom;
    case ZhBadgeRole:
        return e.zhBadge;
    case RecentLabelRole:
        return e.recentLabel;
    case ReadingStatusRole:
        return e.readingStatus;
    case LastChapterRole:
        return e.lastChapter;
    case TotalChaptersRole:
        return e.totalChapters;
    case ProgressRatioRole:
        return e.progressRatio;
    case StatusBadgeRole:
        return e.statusBadge;
    default:
        return {};
    }
}

QHash<int, QByteArray> ShelfListModel::roleNames() const {
    return {
        {UidRole, "uid"},
        {DisplayTitleRole, "displayTitle"},
        {AuthorRole, "author"},
        {SubjectRole, "subject"},
        {MetaTextRole, "metaText"},
        {CoverTopRole, "coverTop"},
        {CoverBottomRole, "coverBottom"},
        {ZhBadgeRole, "zhBadge"},
        {RecentLabelRole, "recentLabel"},
        {ReadingStatusRole, "readingStatus"},
        {LastChapterRole, "lastChapter"},
        {TotalChaptersRole, "totalChapters"},
        {ProgressRatioRole, "progressRatio"},
        {StatusBadgeRole, "statusBadge"},
    };
}

QString ShelfListModel::normalizeStatusFilter(const QString &filter) {
    const QString f = filter.trimmed().toLower();
    if (f == QLatin1String("reading") || f == QLatin1String("finished") || f == QLatin1String("notes"))
        return f;
    return QStringLiteral("all");
}

QString ShelfListModel::normalizeReadingStatus(const QString &status) {
    const QString s = status.trimmed().toLower();
    if (s == QLatin1String("reading") || s == QLatin1String("finished"))
        return s;
    return QStringLiteral("unread");
}

void ShelfListModel::recomputeProgressDerived(Entry &e) {
    e.readingStatus = normalizeReadingStatus(e.readingStatus);
    if (e.readingStatus == QLatin1String("finished")) {
        e.progressRatio = 1.0;
        e.statusBadge = (e.finishedAt.size() >= 10)
                            ? QStringLiteral("已读完 · %1").arg(e.finishedAt.mid(5, 5))
                            : QStringLiteral("已读完");
    } else if (e.readingStatus == QLatin1String("reading")) {
        e.progressRatio = (e.lastChapter > 0)
                              ? qBound(0.0, static_cast<double>(e.lastChapter) / qMax(1, e.totalChapters), 1.0)
                              : 0.0;
        if (e.lastChapter > 0) {
            e.statusBadge = (e.totalChapters > 0)
                                ? QStringLiteral("读至 %1/%2 章").arg(e.lastChapter).arg(e.totalChapters)
                                : QStringLiteral("读至第 %1 章").arg(e.lastChapter);
        } else {
            e.statusBadge.clear();
        }
    } else {
        e.progressRatio = 0.0;
        e.statusBadge.clear();
    }
    if (!e.statusBadge.isEmpty())
        e.recentLabel = e.statusBadge;
    else if (e.readingStatus == QLatin1String("unread"))
        e.recentLabel.clear();
}

void ShelfListModel::recomputeCounts() {
    const int total = m_all.size();
    int reading = 0;
    int finished = 0;
    int notes = 0;
    for (const Entry &e : std::as_const(m_all)) {
        if (e.readingStatus == QLatin1String("reading"))
            ++reading;
        else if (e.readingStatus == QLatin1String("finished"))
            ++finished;
        if (e.packs > 0)
            ++notes;
    }
    if (total != m_totalCount || reading != m_readingCount || finished != m_finishedCount || notes != m_notesCount) {
        m_totalCount = total;
        m_readingCount = reading;
        m_finishedCount = finished;
        m_notesCount = notes;
        emit countsChanged();
    }
}

void ShelfListModel::setBooks(const QVariantList &books, const QString &recentUid, const QString &recentChapter,
                              bool preferZhTitle) {
    m_preferZhTitle = preferZhTitle;
    m_all.clear();
    m_all.reserve(books.size());

    const QString recentText = (!recentUid.isEmpty() && !recentChapter.isEmpty())
                                   ? QStringLiteral("读至第 %1 章").arg(recentChapter)
                                   : QString();

    for (const QVariant &item : books) {
        const QVariantMap b = item.toMap();
        Entry e;
        e.uid = b.value(QStringLiteral("uid")).toString();
        e.title = b.value(QStringLiteral("title")).toString();
        if (e.title.isEmpty())
            e.title = b.value(QStringLiteral("title_short")).toString();
        if (e.title.isEmpty())
            e.title = e.uid;
        e.zhTitle = b.value(QStringLiteral("zh_title")).toString();
        e.displayTitle = (m_preferZhTitle && !e.zhTitle.isEmpty()) ? e.zhTitle : e.title;

        e.author = b.value(QStringLiteral("author")).toString();
        if (e.author.isEmpty())
            e.author = QStringLiteral("未知作者");
        e.subject = b.value(QStringLiteral("subject")).toString();

        const int chapters = b.contains(QStringLiteral("chapter_count"))
                                 ? b.value(QStringLiteral("chapter_count")).toInt()
                                 : b.value(QStringLiteral("chapters")).toInt();
        const qint64 chars = b.value(QStringLiteral("chars")).toLongLong();
        e.totalChapters = chapters;
        e.metaText = QStringLiteral("%1 章 · %2").arg(chapters).arg(formatCharsCount(chars));

        const CoverColorPair &colors = coverColorsFor(e.uid.isEmpty() ? e.title : e.uid);
        e.coverTop = colors.top;
        e.coverBottom = colors.bottom;
        e.zhBadge = formatZhBadge(b);

        e.readingStatus = normalizeReadingStatus(b.value(QStringLiteral("reading_status")).toString());
        e.lastChapter = b.value(QStringLiteral("last_chapter")).toInt();
        e.readChaptersCount = b.value(QStringLiteral("read_chapters_count")).toInt();
        e.packs = b.value(QStringLiteral("packs")).toInt();
        e.lastReadAt = b.value(QStringLiteral("last_read_at")).toString();
        e.finishedAt = b.value(QStringLiteral("finished_at")).toString();
        recomputeProgressDerived(e);
        if (e.statusBadge.isEmpty() && !recentText.isEmpty() && e.uid == recentUid)
            e.recentLabel = recentText;

        e.searchHaystack = (e.title + QLatin1Char(' ') + e.zhTitle + QLatin1Char(' ') + e.author + QLatin1Char(' ')
                            + e.subject + QLatin1Char(' ') + e.uid)
                               .toLower();
        m_all.append(std::move(e));
    }

    recomputeCounts();
    applyFilter();
}

void ShelfListModel::setQuery(const QString &query) {
    const QString norm = query.trimmed().toLower();
    if (m_query == norm)
        return;
    m_query = norm;
    applyFilter();
}

void ShelfListModel::setStatusFilter(const QString &filter) {
    const QString norm = normalizeStatusFilter(filter);
    if (m_statusFilter == norm)
        return;
    m_statusFilter = norm;
    emit statusFilterChanged();
    applyFilter();
}

void ShelfListModel::updateBookProgress(const QString &uid, const QVariantMap &progress) {
    const QString cleanUid = uid.trimmed();
    if (cleanUid.isEmpty())
        return;
    bool found = false;
    for (Entry &e : m_all) {
        if (e.uid != cleanUid)
            continue;
        if (progress.contains(QStringLiteral("status")))
            e.readingStatus = normalizeReadingStatus(progress.value(QStringLiteral("status")).toString());
        if (progress.contains(QStringLiteral("last_chapter")))
            e.lastChapter = progress.value(QStringLiteral("last_chapter")).toInt();
        if (progress.contains(QStringLiteral("read_chapters")))
            e.readChaptersCount = progress.value(QStringLiteral("read_chapters")).toList().size();
        else if (progress.contains(QStringLiteral("read_chapters_count")))
            e.readChaptersCount = progress.value(QStringLiteral("read_chapters_count")).toInt();
        if (progress.contains(QStringLiteral("last_read_at")))
            e.lastReadAt = progress.value(QStringLiteral("last_read_at")).toString();
        if (progress.contains(QStringLiteral("finished_at")))
            e.finishedAt = progress.value(QStringLiteral("finished_at")).toString();
        else if (e.readingStatus != QLatin1String("finished"))
            e.finishedAt.clear();
        recomputeProgressDerived(e);
        found = true;
        break;
    }
    if (!found)
        return;
    recomputeCounts();
    applyFilter();
}

void ShelfListModel::setPreferZhTitle(bool preferZhTitle) {
    if (m_preferZhTitle == preferZhTitle)
        return;
    m_preferZhTitle = preferZhTitle;
    bool anyChanged = false;
    for (Entry &e : m_all) {
        if (e.zhTitle.isEmpty())
            continue;
        const QString next = m_preferZhTitle ? e.zhTitle : e.title;
        if (e.displayTitle != next) {
            e.displayTitle = next;
            anyChanged = true;
        }
    }
    if (anyChanged && !m_filtered.isEmpty()) {
        emit dataChanged(index(0), index(m_filtered.size() - 1), {DisplayTitleRole});
    }
}

void ShelfListModel::clear() {
    const bool hadCounts = (m_totalCount != 0 || m_readingCount != 0 || m_finishedCount != 0 || m_notesCount != 0);
    if (m_all.isEmpty() && m_filtered.isEmpty() && !hadCounts)
        return;
    beginResetModel();
    m_all.clear();
    m_filtered.clear();
    endResetModel();
    recomputeCounts();
    emit countChanged();
}

void ShelfListModel::applyFilter() {
    beginResetModel();
    m_filtered.clear();
    m_filtered.reserve(m_all.size());
    for (int i = 0; i < m_all.size(); ++i) {
        const Entry &e = m_all.at(i);
        if (m_statusFilter == QLatin1String("reading") && e.readingStatus != QLatin1String("reading"))
            continue;
        if (m_statusFilter == QLatin1String("finished") && e.readingStatus != QLatin1String("finished"))
            continue;
        if (m_statusFilter == QLatin1String("notes") && e.packs <= 0)
            continue;
        if (!m_query.isEmpty() && !e.searchHaystack.contains(m_query))
            continue;
        m_filtered.append(i);
    }
    if (m_statusFilter == QLatin1String("reading") || m_statusFilter == QLatin1String("finished")) {
        const bool sortByFinished = (m_statusFilter == QLatin1String("finished"));
        std::sort(m_filtered.begin(), m_filtered.end(), [this, sortByFinished](int a, int b) {
            const Entry &ea = m_all.at(a);
            const Entry &eb = m_all.at(b);
            const QString &ta = sortByFinished ? (ea.finishedAt.isEmpty() ? ea.lastReadAt : ea.finishedAt)
                                               : (ea.lastReadAt.isEmpty() ? ea.finishedAt : ea.lastReadAt);
            const QString &tb = sortByFinished ? (eb.finishedAt.isEmpty() ? eb.lastReadAt : eb.finishedAt)
                                               : (eb.lastReadAt.isEmpty() ? eb.finishedAt : eb.lastReadAt);
            if (ta != tb)
                return ta > tb;
            return a < b;
        });
    }
    endResetModel();
    emit countChanged();
}
