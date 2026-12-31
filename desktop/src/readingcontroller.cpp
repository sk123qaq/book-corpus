#include "readingcontroller.h"

#include "backend.h"
#include "multiblockselector.h"
#include "shelflistmodel.h"

#include <QDateTime>
#include <QJsonDocument>
#include <QJsonObject>
#include <QNetworkRequest>
#include <QRegularExpression>
#include <QSet>
#include <QUrl>
#include <QUrlQuery>

#include <algorithm>
#include <cmath>

namespace {

QString normalizeTermKey(const QString &s) {
    static const QRegularExpression re(QStringLiteral("[\\s·、，。；：“”\"'`（）()]"));
    QString out = s;
    out.remove(re);
    return out.toLower();
}

bool containsInlinePunctuation(const QString &s) {
    static const QRegularExpression re(QStringLiteral("[，。；！？、：:,.!?]"));
    return re.match(s).hasMatch();
}

QString cleanQuoteSnippet(const QString &text, int maxLen = 32) {
    static const QRegularExpression wsRe(QStringLiteral("\\s+"));
    static const QRegularExpression sepRe(QStringLiteral("[。！？；]"));
    QString raw = text;
    raw.replace(wsRe, QStringLiteral(" "));
    raw = raw.trimmed();
    if (raw.isEmpty())
        return {};
    const QStringList parts = raw.split(sepRe, Qt::SkipEmptyParts);
    for (const QString &rawPart : parts) {
        const QString p = rawPart.trimmed();
        if (p.size() >= 8 && p.size() <= maxLen)
            return p;
    }
    const QString base = parts.isEmpty() ? raw : parts.first().trimmed();
    return base.size() > maxLen ? (base.left(maxLen) + QStringLiteral("…")) : base;
}

QStringList orderedProfileKeys() {
    return {
        QStringLiteral("practical"),
        QStringLiteral("literature"),
        QStringLiteral("history"),
        QStringLiteral("science"),
        QStringLiteral("philosophy"),
        QStringLiteral("social"),
        QStringLiteral("visual"),
    };
}

QVariantMap makeProfile(const QString &rt, const QString &name, const QString &adler, const QString &goal,
                        const QVariantList &blueprints, const QVariantList &extensions,
                        const QVariantList &postTools, const QString &debunkedLabel,
                        const QString &debunkedBadge, const QString &uncertainLabel,
                        const QString &tensionsLabel, const QString &peopleLabel,
                        const QString &termBadge, const QString &questionsBadge,
                        bool showCoreThesis, bool showEvidenceNote,
                        const QString &coreThesisLabel = {}, const QString &evidenceNoteLabel = {},
                        const QString &evidenceMethodLabel = {}, const QString &evidenceLimitsLabel = {}) {
    QVariantMap m{
        {QStringLiteral("read_type"), rt},
        {QStringLiteral("name"), name},
        {QStringLiteral("adler_category"), adler},
        {QStringLiteral("goal"), goal},
        {QStringLiteral("blueprints"), blueprints},
        {QStringLiteral("extensions"), extensions},
        {QStringLiteral("post_tools"), postTools},
        {QStringLiteral("debunked_label"), debunkedLabel},
        {QStringLiteral("debunked_badge"), debunkedBadge},
        {QStringLiteral("uncertain_label"), uncertainLabel},
        {QStringLiteral("tensions_label"), tensionsLabel},
        {QStringLiteral("people_label"), peopleLabel},
        {QStringLiteral("term_badge"), termBadge},
        {QStringLiteral("questions_badge"), questionsBadge},
        {QStringLiteral("show_core_thesis"), showCoreThesis},
        {QStringLiteral("show_evidence_note"), showEvidenceNote},
    };
    if (!coreThesisLabel.isEmpty())
        m.insert(QStringLiteral("core_thesis_label"), coreThesisLabel);
    if (!evidenceNoteLabel.isEmpty())
        m.insert(QStringLiteral("evidence_note_label"), evidenceNoteLabel);
    if (!evidenceMethodLabel.isEmpty())
        m.insert(QStringLiteral("evidence_method_label"), evidenceMethodLabel);
    if (!evidenceLimitsLabel.isEmpty())
        m.insert(QStringLiteral("evidence_limits_label"), evidenceLimitsLabel);
    return m;
}

QVariantMap bpItem(const QString &bp, const QString &label) {
    return {{QStringLiteral("blueprint"), bp}, {QStringLiteral("label"), label}};
}

QVariantMap extItem(const QString &action, const QString &label, bool crossSearch) {
    return {{QStringLiteral("action"), action}, {QStringLiteral("label"), label},
            {QStringLiteral("cross_search"), crossSearch}};
}

QVariantMap postToolItem(const QString &kind, const QString &key, const QString &label) {
    return {{QStringLiteral("kind"), kind}, {QStringLiteral("key"), key}, {QStringLiteral("label"), label}};
}

int elapsedSince(qint64 startedAtMs) {
    if (startedAtMs <= 0)
        return 0;
    return qMax(0, static_cast<int>((QDateTime::currentMSecsSinceEpoch() - startedAtMs) / 1000));
}

QStringList parseCachedToolsList(const QVariant &raw) {
    QStringList cached;
    for (const QVariant &v : raw.toList()) {
        const QString s = v.toString();
        if (!s.isEmpty() && !cached.contains(s))
            cached.append(s);
    }
    return cached;
}

QNetworkRequest makeJsonPostRequest(const QString &url, int timeoutMs, bool acceptSse = false) {
    QNetworkRequest req{QUrl(url)};
    req.setHeader(QNetworkRequest::ContentTypeHeader, QStringLiteral("application/json"));
    if (acceptSse)
        req.setRawHeader("Accept", "text/event-stream");
    req.setTransferTimeout(timeoutMs);
    return req;
}

QString chapterStatusFromBookJob(const QVariantMap &bookStatus, int ch) {
    const QVariant raw = bookStatus.value(QStringLiteral("chapters"));
    const QString chStr = QString::number(ch);
    if (raw.typeId() == QMetaType::QVariantMap) {
        const QVariantMap m = raw.toMap();
        const QVariant entry = m.value(chStr);
        if (entry.typeId() == QMetaType::QVariantMap)
            return entry.toMap().value(QStringLiteral("status")).toString().trimmed().toLower();
        return entry.toString().trimmed().toLower();
    }
    if (raw.typeId() == QMetaType::QVariantList) {
        for (const QVariant &v : raw.toList()) {
            const QVariantMap entry = v.toMap();
            if (entry.value(QStringLiteral("n")).toInt() == ch)
                return entry.value(QStringLiteral("status")).toString().trimmed().toLower();
        }
    }
    return {};
}

} // namespace

QVariantMap ReadingController::fallbackProfileMap() {
    static const QVariantMap map = {
        {QStringLiteral("practical"),
         makeProfile(QStringLiteral("practical"), QStringLiteral("实用型书"), QStringLiteral("实用型书"),
                     QStringLiteral("锁定「目的 → 手段 → 成立条件 → 避坑边界」，提炼可执行 SOP、条件决策与失效复盘"),
                     {bpItem(QStringLiteral("flow_swimlane"), QStringLiteral("执行步骤")),
                      bpItem(QStringLiteral("decision_tree"), QStringLiteral("决策树")),
                      bpItem(QStringLiteral("quadrant_matrix"), QStringLiteral("优先级四象限"))},
                     {extItem(QStringLiteral("checklist"), QStringLiteral("自检清单"), false),
                      extItem(QStringLiteral("failure_postmortem"), QStringLiteral("反例与失效复盘"), false)},
                     {postToolItem(QStringLiteral("extension"), QStringLiteral("checklist"), QStringLiteral("自检清单")),
                      postToolItem(QStringLiteral("diagram"), QStringLiteral("decision_tree"), QStringLiteral("决策树"))},
                     QStringLiteral("常见误区"), QStringLiteral("反例警示"),
                     QStringLiteral("适用边界与待验证处"), QString(),
                     QStringLiteral("核心主体 / 角色"), QStringLiteral("术语与工具"),
                     QStringLiteral("先想再读"), false, false)},
        {QStringLiteral("literature"),
         makeProfile(QStringLiteral("literature"), QStringLiteral("想象文学"), QStringLiteral("想象文学"),
                     QStringLiteral("重沉浸与体验：把握叙事张力、人物阵营、舞台/空间动线、伏笔视角与细读意象"),
                     {bpItem(QStringLiteral("tension_curve"), QStringLiteral("叙事张力曲线")),
                      bpItem(QStringLiteral("relation_graph"), QStringLiteral("人物与阵营图谱")),
                      bpItem(QStringLiteral("spatial_route"), QStringLiteral("空间与舞台动线"))},
                     {extItem(QStringLiteral("narrative_clues"), QStringLiteral("叙事视角与伏笔线索"), false),
                      extItem(QStringLiteral("imagery"), QStringLiteral("意象、潜台词与细读"), false)},
                     {postToolItem(QStringLiteral("diagram"), QStringLiteral("relation_graph"), QStringLiteral("人物关系")),
                      postToolItem(QStringLiteral("extension"), QStringLiteral("imagery"), QStringLiteral("意象与细读"))},
                     QStringLiteral("误读提醒"), QStringLiteral("文本依据"),
                     QStringLiteral("留白与未解处"), QStringLiteral("核心冲突"),
                     QStringLiteral("出场人物"), QStringLiteral("背景与典故"),
                     QStringLiteral("默认不剧透"), false, false)},
        {QStringLiteral("history"),
         makeProfile(QStringLiteral("history"), QStringLiteral("历史书"), QStringLiteral("历史书"),
                     QStringLiteral("多线并行时空对照、权力阵营拆解、历史因果演进与跨史家视角比对"),
                     {bpItem(QStringLiteral("parallel_timeline"), QStringLiteral("时间轴")),
                      bpItem(QStringLiteral("power_hierarchy"), QStringLiteral("权力与阵营结构")),
                      bpItem(QStringLiteral("spatial_route"), QStringLiteral("地理与空间态势")),
                      bpItem(QStringLiteral("historical_causality"), QStringLiteral("历史因果演进图"))},
                     {extItem(QStringLiteral("historical_dossier"), QStringLiteral("人物与名物档案"), false),
                      extItem(QStringLiteral("compare_context"), QStringLiteral("他书对照"), true)},
                     {postToolItem(QStringLiteral("diagram"), QStringLiteral("parallel_timeline"), QStringLiteral("时间轴")),
                      postToolItem(QStringLiteral("extension"), QStringLiteral("compare_context"), QStringLiteral("他书对照"))},
                     QStringLiteral("史料辨伪"), QStringLiteral("作者实证"),
                     QStringLiteral("作者没下死话的地方"), QStringLiteral("核心张力对决"),
                     QStringLiteral("出场人物"), QStringLiteral("背景与典故"),
                     QStringLiteral("默认不剧透"), false, false)},
        {QStringLiteral("science"),
         makeProfile(QStringLiteral("science"), QStringLiteral("科学与数学"), QStringLiteral("科学与数学"),
                     QStringLiteral("理清公理/观测推导、临界相变与真实参数响应、物理/演化机制、核心词典与适用边界"),
                     {bpItem(QStringLiteral("derivation_dag"), QStringLiteral("公理-定理推导图")),
                      bpItem(QStringLiteral("sensitivity_chart"), QStringLiteral("临界条件与参数响应图")),
                      bpItem(QStringLiteral("system_flow"), QStringLiteral("机制与装置流图"))},
                     {extItem(QStringLiteral("concept_glossary"), QStringLiteral("核心概念与公式词典"), false),
                      extItem(QStringLiteral("boundary_check"), QStringLiteral("演进与适用边界"), false)},
                     {postToolItem(QStringLiteral("diagram"), QStringLiteral("derivation_dag"), QStringLiteral("推导链")),
                      postToolItem(QStringLiteral("diagram"), QStringLiteral("sensitivity_chart"), QStringLiteral("临界与参数"))},
                     QStringLiteral("旧说澄清"), QStringLiteral("科学依据"),
                     QStringLiteral("适用边界与未解处"), QString(),
                     QStringLiteral("涉及学者 / 团队"), QStringLiteral("术语与符号"),
                     QStringLiteral("先想再读"), true, true,
                     QStringLiteral("核心结论 / 规律"), QStringLiteral("理想化前提与检验依据"),
                     QStringLiteral("关键前提与检验方式"), QStringLiteral("成立条件与失效边界"))},
        {QStringLiteral("philosophy"),
         makeProfile(QStringLiteral("philosophy"), QStringLiteral("哲学书"), QStringLiteral("哲学书"),
                     QStringLiteral("抠紧作者专属词义边界，剥离前提 → 推论 → 结论、批判谱系、论战交锋与反例边界"),
                     {bpItem(QStringLiteral("argument_map"), QStringLiteral("论证逻辑树")),
                      bpItem(QStringLiteral("term_contrast"), QStringLiteral("词义辨析双栏表")),
                      bpItem(QStringLiteral("lineage_dag"), QStringLiteral("批判谱系图"))},
                     {extItem(QStringLiteral("sparring_dossier"), QStringLiteral("学术交锋档案"), false),
                      extItem(QStringLiteral("counterexample_lab"), QStringLiteral("反例与现实检验"), false)},
                     {postToolItem(QStringLiteral("diagram"), QStringLiteral("argument_map"), QStringLiteral("论证树")),
                      postToolItem(QStringLiteral("diagram"), QStringLiteral("lineage_dag"), QStringLiteral("思想谱系")),
                      postToolItem(QStringLiteral("diagram"), QStringLiteral("term_contrast"), QStringLiteral("词义辨析"))},
                     QStringLiteral("常见误读"), QStringLiteral("论证辨析"),
                     QStringLiteral("作者未定论与留白"), QStringLiteral("核心论辩"),
                     QStringLiteral("涉及思想家 / 学派"), QStringLiteral("原词与背景"),
                     QStringLiteral("先想再读"), true, true,
                     QStringLiteral("核心命题 / 立场"), QStringLiteral("论证路径与隐含前提"),
                     QStringLiteral("主要论证方式 / 思想实验"), QStringLiteral("隐含前提与潜在反驳"))},
        {QStringLiteral("social"),
         makeProfile(QStringLiteral("social"), QStringLiteral("社会科学"), QStringLiteral("社会科学"),
                     QStringLiteral("以议题为中心：厘清混杂术语、多变量因果反馈与跨作者对照"),
                     {bpItem(QStringLiteral("causal_loop"), QStringLiteral("因果回路")),
                      bpItem(QStringLiteral("concept_matrix"), QStringLiteral("跨学派概念矩阵")),
                      bpItem(QStringLiteral("metric_chart"), QStringLiteral("实证数据"))},
                     {extItem(QStringLiteral("method_audit"), QStringLiteral("方法与样本局限"), true),
                      extItem(QStringLiteral("actor_incentives"), QStringLiteral("行动者激励与博弈"), false)},
                     {postToolItem(QStringLiteral("diagram"), QStringLiteral("causal_loop"), QStringLiteral("因果回路")),
                      postToolItem(QStringLiteral("diagram"), QStringLiteral("metric_chart"), QStringLiteral("实证数据")),
                      postToolItem(QStringLiteral("extension"), QStringLiteral("compare_context"), QStringLiteral("他书对照"))},
                     QStringLiteral("误区澄清"), QStringLiteral("作者辨析"),
                     QStringLiteral("作者没下死话的地方"), QStringLiteral("核心张力"),
                     QStringLiteral("关键行动者 / 学者"), QStringLiteral("制度与背景"),
                     QStringLiteral("先想再读"), true, true)},
        {QStringLiteral("visual"),
         makeProfile(QStringLiteral("visual"), QStringLiteral("图册与视觉"), QStringLiteral("图册与设定集"),
                     QStringLiteral("建立构图元素、工艺原型与时代流派索引"),
                     {bpItem(QStringLiteral("element_matrix"), QStringLiteral("构图元素索引表"))},
                     {extItem(QStringLiteral("craft_notes"), QStringLiteral("工艺流派考据"), false)},
                     {},
                     QStringLiteral("常见误读"), QStringLiteral("图注依据"),
                     QStringLiteral("图注缺失与待考处"), QString(),
                     QStringLiteral("画师 / 工艺与题材"), QStringLiteral("技法与名词"),
                     QStringLiteral("先想再读"), false, false)},
    };
    return map;
}

ReadingController::ReadingController(Backend *backend, QObject *parent)
    : QObject(parent), m_backend(backend), m_multiSelector(new MultiBlockSelector(this)),
      m_shelfModel(new ShelfListModel(this)) {
    loadDefaultSwitches();
    loadDefaultToolbar();
    rebuildEffectiveProfile();

    m_mapTimer.setInterval(1000);
    connect(&m_mapTimer, &QTimer::timeout, this, [this] {
        if (!m_mapLoading) {
            m_mapTimer.stop();
            return;
        }
        const int sec = elapsedSince(m_mapStartedAtMs);
        if (sec != m_mapElapsedSec) {
            m_mapElapsedSec = sec;
            emit chapterChanged();
        }
    });

    m_companionTimer.setInterval(1000);
    connect(&m_companionTimer, &QTimer::timeout, this, [this] {
        if (!m_generatingCompanion) {
            m_companionTimer.stop();
            return;
        }
        const int sec = elapsedSince(m_companionStartedAtMs);
        if (sec != m_companionElapsedSec) {
            m_companionElapsedSec = sec;
            emit chapterChanged();
        }
    });

    m_toolTimer.setInterval(1000);
    connect(&m_toolTimer, &QTimer::timeout, this, [this] {
        if (!m_toolRunning) {
            m_toolTimer.stop();
            return;
        }
        qint64 started = 0;
        for (const auto &entry : std::as_const(m_inFlight)) {
            if (entry && entry->token == m_activeRequestToken) {
                started = entry->startedAtMs;
                break;
            }
        }
        const int sec = elapsedSince(started);
        if (sec != m_toolElapsedSec) {
            m_toolElapsedSec = sec;
            emit toolResultChanged();
        }
    });

    connect(m_backend, &Backend::workspaceChanged, this, &ReadingController::resetState);
    connect(m_backend, &Backend::openBookRequested, this, &ReadingController::openBook);
    connect(m_backend, &Backend::readerZhViewChanged, this, [this] {
        if (m_shelfModel)
            m_shelfModel->setPreferZhTitle(zhViewMode() != QLatin1String("orig"));
        emit zhViewModeChanged();
    });
    connect(m_backend, &Backend::libraryDataChanged, this, [this] {
        m_shelfDirty = true;
        m_catalogDirty = true;
        if (m_backend->activeTab() == QLatin1String("reading") && m_backend->gatewayReady()
            && m_backend->hasValidWorkspace()) {
            if (m_viewMode == QLatin1String("catalog"))
                refreshCatalog();
            else
                refreshShelf();
        }
    });

    m_zhHansBookTimer.setInterval(1500);
    connect(&m_zhHansBookTimer, &QTimer::timeout, this, &ReadingController::pollBookZhHansStatus);
}

ReadingController::~ReadingController() {
    m_zhHansBookTimer.stop();
    abortAllInFlight();
}

QObject *ReadingController::multiSelector() const {
    return m_multiSelector;
}

QObject *ReadingController::shelfModel() const {
    return m_shelfModel;
}

void ReadingController::loadDefaultSwitches() {
    m_toolSwitches = {
        {QStringLiteral("companion_before"), true},
        {QStringLiteral("companion_during"), true},
        {QStringLiteral("companion_after"), true},
        {QStringLiteral("blueprints"), true},
        {QStringLiteral("inline_terms"), true},
        {QStringLiteral("footnotes"), true},
    };
}

void ReadingController::loadDefaultToolbar() {
    m_chapterToolbar = {
        QVariantMap{{QStringLiteral("action"), QStringLiteral("explain")}, {QStringLiteral("label"), QStringLiteral("说透这句")}},
        QVariantMap{{QStringLiteral("action"), QStringLiteral("translate")}, {QStringLiteral("label"), QStringLiteral("词义/译注")}},
        QVariantMap{{QStringLiteral("action"), QStringLiteral("critique")}, {QStringLiteral("label"), QStringLiteral("拆解前提")}},
        QVariantMap{{QStringLiteral("action"), QStringLiteral("ask")}, {QStringLiteral("label"), QStringLiteral("问这段")}},
    };
}

QString ReadingController::activeReadType() const {
    return m_effectiveProfile.value(QStringLiteral("read_type")).toString();
}

bool ReadingController::hasCuratedCompanion() const {
    return !m_companionDoc.isEmpty() && !m_companionDoc.value(QStringLiteral("stale")).toBool();
}

bool ReadingController::companionStale() const {
    return !m_companionDoc.isEmpty() && m_companionDoc.value(QStringLiteral("stale")).toBool();
}

bool ReadingController::arrivalActive() const {
    return !m_arrival.isEmpty() && !m_arrival.value(QStringLiteral("dismissed")).toBool()
           && (!m_arrival.value(QStringLiteral("from")).toString().isEmpty()
               || !m_arrival.value(QStringLiteral("hl")).toString().isEmpty()
               || !m_arrival.value(QStringLiteral("blockIds")).toStringList().isEmpty());
}

QStringList ReadingController::loadingToolKeys() const {
    QStringList out;
    for (const auto &entry : std::as_const(m_inFlight)) {
        if (entry && !entry->toolKey.isEmpty() && !out.contains(entry->toolKey))
            out.append(entry->toolKey);
    }
    return out;
}

bool ReadingController::isToolLoading(const QString &kind, const QString &key) const {
    const QString cleanKind = kind.trimmed();
    const QString cleanKey = key.trimmed();
    const QString toolKey = (cleanKind == QLatin1String("diagram"))
                                ? (QStringLiteral("diagram:") + cleanKey)
                                : (QStringLiteral("ext:") + cleanKey);
    const QString altKey = cleanKind + QLatin1Char(':') + cleanKey;
    for (const auto &entry : std::as_const(m_inFlight)) {
        if (entry && (entry->toolKey == toolKey || entry->toolKey == altKey))
            return true;
    }
    return false;
}

bool ReadingController::canPinResult() const {
    return !m_toolRunning && m_toolError.isEmpty() && !m_toolResult.isEmpty();
}

void ReadingController::openCompanionIfNeeded() {
    if (!m_companionPanelOpen) {
        m_companionPanelOpen = true;
        emit stateChanged();
    }
}

void ReadingController::abortAllInFlight() {
    m_mapTimer.stop();
    if (m_mapReply) {
        m_mapReply->abort();
        m_mapReply = nullptr;
    }
    m_mapLoading = false;
    m_mapStartedAtMs = 0;
    m_mapElapsedSec = 0;

    m_companionTimer.stop();
    if (m_companionReply) {
        m_companionReply->abort();
        m_companionReply = nullptr;
    }
    m_generatingCompanion = false;
    m_companionStartedAtMs = 0;
    m_companionElapsedSec = 0;

    m_toolTimer.stop();
    const auto snapshot = m_inFlight.values();
    m_inFlight.clear();
    for (const auto &entry : snapshot) {
        if (entry && entry->reply) {
            entry->reply->abort();
            entry->reply = nullptr;
        }
    }
    m_activeRequestToken = 0;
    m_toolRunning = false;
    m_toolElapsedSec = 0;
    m_streamingText.clear();

    abortZhHansReply();
    if (m_arrivalHlReply) {
        m_arrivalHlReply->abort();
        m_arrivalHlReply = nullptr;
    }
}

void ReadingController::abortZhHansReply() {
    if (m_zhHansReply) {
        QNetworkReply *r = m_zhHansReply;
        m_zhHansReply = nullptr;
        r->abort();
    }
    m_zhHansRunning = false;
    m_zhHansDoneReceived = false;
    m_zhHansSseBuffer.clear();
}

void ReadingController::resetState() {
    abortAllInFlight();
    if (m_multiSelector)
        m_multiSelector->clearSelection();

    m_baseUrl.clear();
    m_viewMode = QStringLiteral("shelf");
    m_shelfDirty = false;
    m_catalogDirty = false;
    m_spineTab = QStringLiteral("toc");
    m_focusMode = false;
    m_shelfBooks.clear();
    m_shelfRecent.clear();
    m_filteredShelf.clear();
    m_heroBook.clear();
    if (m_shelfModel)
        m_shelfModel->clear();
    m_shelfStats.clear();
    m_catalogBooks.clear();
    m_subjects.clear();
    m_selectedUid.clear();
    m_currentBook.clear();
    m_currentBookProgress.clear();
    m_chapters.clear();
    m_selectedChapterNum = 0;
    m_selectedChapterUrl.clear();
    m_pendingResumeBlockId.clear();
    m_keepPendingResumeOnce = false;
    m_readingProfile.clear();
    rebuildEffectiveProfile();
    m_companionDoc.clear();
    m_effectiveCompanionDoc.clear();
    m_chapterInfo.clear();
    m_chapterMap.clear();
    m_chapterPreflight.clear();
    m_chapterFootnotes.clear();
    m_chapterBlocks.clear();
    loadDefaultToolbar();
    m_unifiedGlossary.clear();
    m_inlineMarksByBlock.clear();
    m_assistNotes.clear();
    m_activeSelectionBlockIds.clear();
    m_activeSelectionText.clear();
    m_activeToolScope = QStringLiteral("chapter");
    m_activeToolQuestion.clear();
    m_pinning = false;
    m_chapterMapTerms.clear();
    m_chapterTerms.clear();
    m_chapterTermDefs.clear();
    m_chapterParas = 0;
    m_cachedTools.clear();
    m_arrival.clear();
    m_mapError.clear();
    m_companionError.clear();
    m_activeToolKey.clear();
    m_activeToolLabel.clear();
    m_toolResult.clear();
    m_toolError.clear();
    m_recordsLogs.clear();
    m_recordsSummary.clear();
    m_readingHistory.clear();
    m_readingHistorySummary.clear();
    if (m_shelfModel)
        m_shelfModel->setStatusFilter(QStringLiteral("all"));

    m_zhHansBookTimer.stop();
    m_zhHansBookRunning = false;
    m_zhHansBookStatus.clear();
    m_zhHansEstimate.clear();
    m_zhHansEstimateLoading = false;
    m_chapterLanguage = QStringLiteral("zh-Hans");
    m_zhHans.clear();
    m_zhHansRunning = false;
    m_zhHansError.clear();
    m_zhHansChunkDone = 0;
    m_zhHansChunkTotal = 0;
    m_zhHansChunkCount = 0;
    m_zhHansSawZeroChunk = false;
    m_zhHansDoneReceived = false;
    m_zhHansSseBuffer.clear();
    m_arrivalHlZh.clear();
    m_arrivalHlZhSource.clear();

    emit shelfChanged();
    emit catalogChanged();
    emit bookChanged();
    emit chapterChanged();
    emit arrivalChanged();
    emit assistNotesChanged();
    emit selectionChanged();
    emit toolResultChanged();
    emit recordsChanged();
    emit readingHistoryChanged();
    emit zhHansChanged();
    emit zhHansBookChanged();
    emit zhHansEstimateChanged();
    emit zhViewModeChanged();
    emit arrivalHlZhChanged();
    emit stateChanged();
}

void ReadingController::setViewMode(const QString &mode) {
    if (m_viewMode == mode)
        return;
    m_viewMode = mode;
    emit stateChanged();
    if (mode == QLatin1String("shelf") && (m_shelfBooks.isEmpty() || m_shelfDirty))
        refreshShelf();
    else if (mode == QLatin1String("catalog") && (m_catalogBooks.isEmpty() || m_catalogDirty))
        refreshCatalog();
    else if (mode == QLatin1String("records")) {
        refreshReadingHistory();
        refreshRecords();
    }
}

void ReadingController::setChapterPanelOpen(bool open) {
    if (m_chapterPanelOpen == open)
        return;
    m_chapterPanelOpen = open;
    emit stateChanged();
}

void ReadingController::setCompanionPanelOpen(bool open) {
    if (m_companionPanelOpen == open)
        return;
    m_companionPanelOpen = open;
    emit stateChanged();
}

void ReadingController::setSpineTab(const QString &tab) {
    const QString norm = (tab == QLatin1String("map") || tab == QLatin1String("terms") || tab == QLatin1String("toc"))
                             ? tab
                             : QStringLiteral("toc");
    if (m_spineTab == norm)
        return;
    m_spineTab = norm;
    emit stateChanged();
}

void ReadingController::setFocusMode(bool enabled) {
    if (m_focusMode == enabled)
        return;
    m_focusMode = enabled;
    if (m_focusMode) {
        m_preFocusChapterOpen = m_chapterPanelOpen;
        m_preFocusCompanionOpen = m_companionPanelOpen;
        m_preFocusSidebarCollapsed = m_backend->sidebarCollapsed();
        m_chapterPanelOpen = false;
        m_companionPanelOpen = false;
        m_backend->setSidebarCollapsed(true);
    } else {
        m_chapterPanelOpen = m_preFocusChapterOpen;
        m_companionPanelOpen = m_preFocusCompanionOpen;
        m_backend->setSidebarCollapsed(m_preFocusSidebarCollapsed);
    }
    emit stateChanged();
}

void ReadingController::toggleFocusMode() {
    setFocusMode(!m_focusMode);
}

void ReadingController::setShelfQuery(const QString &query) {
    if (m_shelfQuery == query)
        return;
    m_shelfQuery = query;
    rebuildFilteredShelf();
}

QString ReadingController::shelfStatusFilter() const {
    return m_shelfModel ? m_shelfModel->statusFilter() : QStringLiteral("all");
}

void ReadingController::setShelfStatusFilter(const QString &filter) {
    if (!m_shelfModel)
        return;
    const QString prev = m_shelfModel->statusFilter();
    m_shelfModel->setStatusFilter(filter);
    if (m_shelfModel->statusFilter() != prev)
        emit shelfChanged();
}

QString ReadingController::currentBookStatus() const {
    const QString st = m_currentBookProgress.value(QStringLiteral("status")).toString().trimmed().toLower();
    if (st == QLatin1String("reading") || st == QLatin1String("finished"))
        return st;
    return QStringLiteral("unread");
}

void ReadingController::clearPendingResumeBlock() {
    if (m_pendingResumeBlockId.isEmpty())
        return;
    m_pendingResumeBlockId.clear();
    emit chapterChanged();
}

void ReadingController::setCatalogQuery(const QString &query) {
    if (m_catalogQuery == query)
        return;
    m_catalogQuery = query;
    emit catalogChanged();
}

void ReadingController::setCatalogSubject(const QString &subject) {
    if (m_catalogSubject == subject)
        return;
    m_catalogSubject = subject;
    emit catalogChanged();
    refreshCatalog();
}

void ReadingController::setShowPins(bool show) {
    if (m_showPins == show)
        return;
    m_showPins = show;
    emit assistNotesChanged();
}

void ReadingController::setArrival(const QVariantMap &arrival) {
    if (arrival.isEmpty()) {
        if (m_arrival.isEmpty())
            return;
        m_arrival.clear();
        maybeConvertArrivalHl();
        emit arrivalChanged();
        return;
    }
    QVariantMap norm = arrival;
    if (!norm.contains(QStringLiteral("dismissed")))
        norm.insert(QStringLiteral("dismissed"), false);
    if (norm.contains(QStringLiteral("blockIds"))) {
        QStringList bids;
        const QVariant rawBids = norm.value(QStringLiteral("blockIds"));
        if (rawBids.typeId() == QMetaType::QStringList) {
            bids = rawBids.toStringList();
        } else if (rawBids.typeId() == QMetaType::QVariantList) {
            for (const QVariant &v : rawBids.toList()) {
                const QString s = v.toString().trimmed();
                if (!s.isEmpty() && !bids.contains(s))
                    bids.append(s);
            }
        } else if (rawBids.typeId() == QMetaType::QString) {
            for (const QString &s : rawBids.toString().split(QLatin1Char(','), Qt::SkipEmptyParts)) {
                const QString t = s.trimmed();
                if (!t.isEmpty() && !bids.contains(t))
                    bids.append(t);
            }
        }
        norm.insert(QStringLiteral("blockIds"), bids);
    }
    m_arrival = norm;
    maybeConvertArrivalHl();
    emit arrivalChanged();
}

void ReadingController::dismissArrival() {
    if (m_arrival.isEmpty() || m_arrival.value(QStringLiteral("dismissed")).toBool())
        return;
    m_arrival.insert(QStringLiteral("dismissed"), true);
    maybeConvertArrivalHl();
    emit arrivalChanged();
}

void ReadingController::setSelection(const QStringList &blockIds, const QString &text) {
    QStringList cleanIds;
    for (const QString &id : blockIds) {
        const QString t = id.trimmed();
        if (!t.isEmpty() && !cleanIds.contains(t))
            cleanIds.append(t);
    }
    const QString cleanText = text.trimmed();
    if (m_activeSelectionBlockIds == cleanIds && m_activeSelectionText == cleanText)
        return;
    m_activeSelectionBlockIds = cleanIds;
    m_activeSelectionText = cleanText;
    emit selectionChanged();
}

void ReadingController::clearSelection() {
    if (m_multiSelector && m_multiSelector->active())
        m_multiSelector->clearSelection();
    if (m_activeSelectionBlockIds.isEmpty() && m_activeSelectionText.isEmpty())
        return;
    m_activeSelectionBlockIds.clear();
    m_activeSelectionText.clear();
    emit selectionChanged();
}

void ReadingController::rebuildFilteredShelf() {
    const QString q = m_shelfQuery.trimmed().toLower();
    m_filteredShelf.clear();
    for (const QVariant &item : m_shelfBooks) {
        const QVariantMap b = item.toMap();
        if (q.isEmpty()) {
            m_filteredShelf.append(b);
            continue;
        }
        const QString hay = (b.value(QStringLiteral("title")).toString() + QLatin1Char(' ')
                             + b.value(QStringLiteral("zh_title")).toString() + QLatin1Char(' ')
                             + b.value(QStringLiteral("author")).toString() + QLatin1Char(' ')
                             + b.value(QStringLiteral("subject")).toString() + QLatin1Char(' ')
                             + b.value(QStringLiteral("uid")).toString())
                                .toLower();
        if (hay.contains(q))
            m_filteredShelf.append(b);
    }
    if (m_shelfModel)
        m_shelfModel->setQuery(m_shelfQuery);
    emit shelfChanged();
}

void ReadingController::withBase(std::function<void(const QString &)> fn) {
    if (!m_baseUrl.isEmpty()) {
        fn(m_baseUrl);
        return;
    }
    m_backend->ensureAppUrl(QStringLiteral("reading"),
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

void ReadingController::activate() {
    withBase([this](const QString &) {
        if (m_shelfBooks.isEmpty() || m_shelfDirty)
            refreshShelf();
        if (m_viewMode == QLatin1String("catalog") && (m_catalogBooks.isEmpty() || m_catalogDirty))
            refreshCatalog();
        if (m_viewMode == QLatin1String("records")) {
            refreshReadingHistory();
            refreshRecords();
        }
    });
}

void ReadingController::refreshShelf() {
    withBase([this](const QString &base) {
        m_busy = true;
        emit stateChanged();
        m_backend->httpJson(QStringLiteral("GET"), base + QStringLiteral("/api/shelf"), {}, 20000,
                            [this](bool ok, int, const QVariantMap &data) {
                                m_busy = false;
                                if (!ok) {
                                    m_backend->showToast(data.value(QStringLiteral("error")).toString(), true);
                                    emit stateChanged();
                                    return;
                                }
                                m_shelfBooks = data.value(QStringLiteral("books")).toList();
                                m_shelfStats = data.value(QStringLiteral("stats")).toMap();
                                m_shelfRecent = data.value(QStringLiteral("recent")).toList();
                                m_heroBook.clear();
                                QString recentUid;
                                QString recentCh;
                                if (!m_shelfRecent.isEmpty()) {
                                    const QVariantMap first = m_shelfRecent.first().toMap();
                                    recentUid = first.value(QStringLiteral("uid")).toString();
                                    recentCh = first.value(QStringLiteral("n")).toString();
                                    for (const QVariant &bv : std::as_const(m_shelfBooks)) {
                                        const QVariantMap bm = bv.toMap();
                                        if (bm.value(QStringLiteral("uid")).toString() == recentUid) {
                                            m_heroBook = bm;
                                            break;
                                        }
                                    }
                                }
                                if (m_shelfModel) {
                                    m_shelfModel->setBooks(m_shelfBooks, recentUid, recentCh,
                                                           zhViewMode() != QLatin1String("orig"));
                                }
                                m_shelfDirty = false;
                                rebuildFilteredShelf();
                                emit stateChanged();
                            });
    });
}

void ReadingController::refreshCatalog() {
    withBase([this](const QString &base) {
        QString url = base + QStringLiteral("/api/catalog");
        QStringList params;
        if (!m_catalogQuery.trimmed().isEmpty())
            params << QStringLiteral("q=") + QString::fromUtf8(QUrl::toPercentEncoding(m_catalogQuery.trimmed()));
        if (!m_catalogSubject.trimmed().isEmpty())
            params << QStringLiteral("subject=")
                          + QString::fromUtf8(QUrl::toPercentEncoding(m_catalogSubject.trimmed()));
        if (!params.isEmpty())
            url += QLatin1Char('?') + params.join(QLatin1Char('&'));

        m_backend->httpJson(QStringLiteral("GET"), url, {}, 20000,
                            [this](bool ok, int, const QVariantMap &data) {
                                if (!ok)
                                    return;
                                m_catalogBooks = data.value(QStringLiteral("books")).toList();
                                QStringList subs;
                                for (const QVariant &v : data.value(QStringLiteral("subjects")).toList()) {
                                    if (v.typeId() == QMetaType::QVariantMap)
                                        subs.append(v.toMap().value(QStringLiteral("name")).toString());
                                    else
                                        subs.append(v.toString());
                                }
                                if (subs.isEmpty() && m_catalogSubject.isEmpty()) {
                                    QHash<QString, int> counts;
                                    for (const QVariant &bv : m_catalogBooks) {
                                        const QString s = bv.toMap().value(QStringLiteral("subject")).toString();
                                        if (!s.isEmpty())
                                            counts[s]++;
                                    }
                                    QList<QPair<QString, int>> pairs;
                                    for (auto it = counts.constBegin(); it != counts.constEnd(); ++it)
                                        pairs.append({it.key(), it.value()});
                                    std::sort(pairs.begin(), pairs.end(),
                                              [](const QPair<QString, int> &a, const QPair<QString, int> &b) {
                                                  return a.second != b.second ? a.second > b.second : a.first < b.first;
                                              });
                                    for (const auto &pr : pairs)
                                        subs.append(pr.first);
                                }
                                if (!subs.isEmpty())
                                    m_subjects = subs;
                                m_catalogDirty = false;
                                emit catalogChanged();
                            });
    });
}

void ReadingController::refreshRecords() {
    withBase([this](const QString &base) {
        m_backend->httpJson(QStringLiteral("GET"), base + QStringLiteral("/api/records"), {}, 15000,
                            [this](bool ok, int, const QVariantMap &data) {
                                if (!ok)
                                    return;
                                m_recordsLogs = data.value(QStringLiteral("logs")).toList();
                                m_recordsSummary = data.value(QStringLiteral("summary")).toMap();
                                emit recordsChanged();
                            });
    });
}

void ReadingController::refreshReadingHistory() {
    withBase([this](const QString &base) {
        m_backend->httpJson(QStringLiteral("GET"), base + QStringLiteral("/api/reading-history"), {}, 15000,
                            [this](bool ok, int, const QVariantMap &data) {
                                if (!ok)
                                    return;
                                m_readingHistory = data.value(QStringLiteral("items")).toList();
                                m_readingHistorySummary = data.value(QStringLiteral("summary")).toMap();
                                emit readingHistoryChanged();
                            });
    });
}

void ReadingController::applyProgressUpdate(const QString &uid, const QVariantMap &progress, int optimisticChapter) {
    const QString cleanUid = uid.trimmed();
    if (cleanUid.isEmpty())
        return;

    const QString status = progress.value(QStringLiteral("status")).toString().trimmed().toLower();
    QSet<int> readSet;
    for (const QVariant &v : progress.value(QStringLiteral("read_chapters")).toList()) {
        const int n = v.toInt();
        if (n > 0)
            readSet.insert(n);
    }
    if (optimisticChapter > 0)
        readSet.insert(optimisticChapter);

    bool bookDirty = false;
    if (cleanUid == m_selectedUid) {
        if (!progress.isEmpty()) {
            m_currentBookProgress = progress;
            m_currentBook.insert(QStringLiteral("reading_progress"), progress);
            bookDirty = true;
        }
        if (status == QLatin1String("unread")) {
            for (int i = 0; i < m_chapters.size(); ++i) {
                QVariantMap ch = m_chapters.at(i).toMap();
                if (ch.value(QStringLiteral("is_read")).toBool()) {
                    ch.insert(QStringLiteral("is_read"), false);
                    m_chapters[i] = ch;
                    bookDirty = true;
                }
            }
        } else if (!readSet.isEmpty()) {
            for (int i = 0; i < m_chapters.size(); ++i) {
                QVariantMap ch = m_chapters.at(i).toMap();
                const int n = ch.value(QStringLiteral("n")).toInt();
                if (readSet.contains(n) && !ch.value(QStringLiteral("is_read")).toBool()) {
                    ch.insert(QStringLiteral("is_read"), true);
                    m_chapters[i] = ch;
                    bookDirty = true;
                }
            }
        }
    }

    if (!progress.isEmpty()) {
        for (int i = 0; i < m_shelfBooks.size(); ++i) {
            QVariantMap b = m_shelfBooks.at(i).toMap();
            if (b.value(QStringLiteral("uid")).toString() != cleanUid)
                continue;
            if (progress.contains(QStringLiteral("status")))
                b.insert(QStringLiteral("reading_status"), progress.value(QStringLiteral("status")));
            if (progress.contains(QStringLiteral("last_chapter")))
                b.insert(QStringLiteral("last_chapter"), progress.value(QStringLiteral("last_chapter")));
            if (progress.contains(QStringLiteral("last_block_id")))
                b.insert(QStringLiteral("last_block_id"), progress.value(QStringLiteral("last_block_id")));
            if (progress.contains(QStringLiteral("read_chapters")))
                b.insert(QStringLiteral("read_chapters_count"), progress.value(QStringLiteral("read_chapters")).toList().size());
            if (progress.contains(QStringLiteral("last_read_at")))
                b.insert(QStringLiteral("last_read_at"), progress.value(QStringLiteral("last_read_at")));
            if (progress.contains(QStringLiteral("finished_at")))
                b.insert(QStringLiteral("finished_at"), progress.value(QStringLiteral("finished_at")));
            else if (status != QLatin1String("finished"))
                b.insert(QStringLiteral("finished_at"), QString());
            m_shelfBooks[i] = b;
            if (m_heroBook.value(QStringLiteral("uid")).toString() == cleanUid)
                m_heroBook = b;
            break;
        }
        if (m_shelfModel)
            m_shelfModel->updateBookProgress(cleanUid, progress);
        m_shelfDirty = true;
    }

    if (bookDirty)
        emit bookChanged();
}

void ReadingController::recordChapterProgress(const QString &uid, int chapterNum, const QString &blockId) {
    const QString cleanUid = uid.trimmed();
    if (cleanUid.isEmpty() || chapterNum <= 0)
        return;

    // Optimistically mark the chapter as read in the spine TOC.
    if (cleanUid == m_selectedUid) {
        bool tocChanged = false;
        for (int i = 0; i < m_chapters.size(); ++i) {
            QVariantMap ch = m_chapters.at(i).toMap();
            if (ch.value(QStringLiteral("n")).toInt() == chapterNum && !ch.value(QStringLiteral("is_read")).toBool()) {
                ch.insert(QStringLiteral("is_read"), true);
                m_chapters[i] = ch;
                tocChanged = true;
                break;
            }
        }
        if (tocChanged)
            emit bookChanged();
    }

    const QVariantMap body{
        {QStringLiteral("action"), QStringLiteral("touch")},
        {QStringLiteral("chapter"), chapterNum},
        {QStringLiteral("block_id"), blockId.trimmed()},
    };

    withBase([this, cleanUid, chapterNum, body](const QString &base) {
        const QString url = base + QStringLiteral("/api/reading-progress/")
                            + QString::fromUtf8(QUrl::toPercentEncoding(cleanUid));
        m_backend->httpJson(QStringLiteral("POST"), url, body, 15000,
                            [this, cleanUid, chapterNum](bool ok, int, const QVariantMap &data) {
                                if (!ok)
                                    return;
                                const QVariantMap progress = data.value(QStringLiteral("progress")).toMap();
                                applyProgressUpdate(cleanUid, progress, chapterNum);
                            });
    });
}

void ReadingController::setBookReadingStatus(const QString &uid, const QString &status, int chapterNum) {
    const QString cleanUid = uid.trimmed();
    if (cleanUid.isEmpty())
        return;
    const QString norm = status.trimmed().toLower();
    if (norm != QLatin1String("reading") && norm != QLatin1String("finished") && norm != QLatin1String("unread"))
        return;

    QVariantMap body{
        {QStringLiteral("action"), QStringLiteral("status")},
        {QStringLiteral("status"), norm},
    };
    if (chapterNum > 0)
        body.insert(QStringLiteral("chapter"), chapterNum);

    withBase([this, cleanUid, norm, body](const QString &base) {
        const QString url = base + QStringLiteral("/api/reading-progress/")
                            + QString::fromUtf8(QUrl::toPercentEncoding(cleanUid));
        m_backend->httpJson(QStringLiteral("POST"), url, body, 15000,
                            [this, cleanUid, norm](bool ok, int, const QVariantMap &data) {
                                if (!ok) {
                                    const QString err = data.value(QStringLiteral("error")).toString().trimmed();
                                    m_backend->showToast(err.isEmpty() ? QStringLiteral("更新阅读状态失败") : err, true);
                                    return;
                                }
                                const QVariantMap progress = data.value(QStringLiteral("progress")).toMap();
                                applyProgressUpdate(cleanUid, progress);
                                if (m_viewMode == QLatin1String("shelf"))
                                    refreshShelf();
                                else
                                    m_shelfDirty = true;
                                if (m_viewMode == QLatin1String("records"))
                                    refreshReadingHistory();
                                if (norm == QLatin1String("finished"))
                                    m_backend->showToast(QStringLiteral("已标为已读完"));
                                else if (norm == QLatin1String("reading"))
                                    m_backend->showToast(QStringLiteral("已改回在读"));
                                else
                                    m_backend->showToast(QStringLiteral("已移出阅读记录"));
                            });
    });
}

void ReadingController::openBook(const QString &uid, int chapterNum, const QVariantMap &arrival) {
    const QString cleanUid = uid.trimmed();
    if (cleanUid.isEmpty())
        return;
    m_zhHansBookTimer.stop();
    m_zhHansBookRunning = false;
    m_zhHansBookStatus.clear();
    m_zhHansEstimate.clear();
    m_zhHansEstimateLoading = false;
    emit zhHansBookChanged();
    emit zhHansEstimateChanged();

    m_selectedUid = cleanUid;
    m_currentBookProgress.clear();
    m_pendingResumeBlockId.clear();
    m_keepPendingResumeOnce = false;
    m_viewMode = QStringLiteral("reader");
    setArrival(arrival);
    emit stateChanged();
    emit bookChanged();

    withBase([this, cleanUid, chapterNum, arrival](const QString &base) {
        m_busy = true;
        emit stateChanged();
        m_backend->httpJson(QStringLiteral("GET"),
                            base + QStringLiteral("/api/book/") + QString::fromUtf8(QUrl::toPercentEncoding(cleanUid)),
                            {}, 20000, [this, cleanUid, chapterNum, arrival](bool ok, int, const QVariantMap &data) {
                                m_busy = false;
                                if (!ok || m_selectedUid != cleanUid) {
                                    if (!ok)
                                        m_backend->showToast(data.value(QStringLiteral("error")).toString(), true);
                                    emit stateChanged();
                                    return;
                                }
                                m_currentBook = data.value(QStringLiteral("book")).toMap();
                                m_currentBookProgress = m_currentBook.value(QStringLiteral("reading_progress")).toMap();
                                m_chapters = data.value(QStringLiteral("chapters")).toList();
                                emit bookChanged();
                                const QString progStatus =
                                    m_currentBookProgress.value(QStringLiteral("status")).toString().trimmed().toLower();
                                const int lastCh = m_currentBookProgress.value(QStringLiteral("last_chapter")).toInt();
                                int target = chapterNum > 0 ? chapterNum : 1;
                                if (chapterNum <= 0) {
                                    if (progStatus == QLatin1String("reading") && lastCh > 0)
                                        target = lastCh;
                                    else if (!m_chapters.isEmpty())
                                        target = m_chapters.first().toMap().value(QStringLiteral("n")).toInt();
                                }
                                if (target <= 0)
                                    target = 1;
                                if (arrival.isEmpty() && lastCh > 0 && target == lastCh) {
                                    const QString resumeBid =
                                        m_currentBookProgress.value(QStringLiteral("last_block_id")).toString().trimmed();
                                    if (!resumeBid.isEmpty()) {
                                        m_pendingResumeBlockId = resumeBid;
                                        m_keepPendingResumeOnce = true;
                                    }
                                }
                                setArrival(arrival);
                                selectChapter(target);
                                pollBookZhHansStatus();
                                emit stateChanged();
                            });
    });
}

void ReadingController::openChapterLink(const QString &uid, int chapterNum, const QVariantMap &arrival) {
    const QString cleanUid = uid.trimmed();
    if (cleanUid.isEmpty())
        return;
    if (cleanUid == m_selectedUid && !m_currentBook.isEmpty() && chapterNum > 0) {
        m_viewMode = QStringLiteral("reader");
        setArrival(arrival);
        selectChapter(chapterNum);
        emit stateChanged();
        return;
    }
    openBook(cleanUid, chapterNum, arrival);
}

bool ReadingController::openHref(const QString &href) {
    const QString trimmed = href.trimmed();
    if (trimmed.isEmpty())
        return false;

    const QUrl url(trimmed);
    QString path = url.path();
    if (path.isEmpty() && trimmed.startsWith(QLatin1Char('/')))
        path = trimmed.section(QLatin1Char('?'), 0, 0).section(QLatin1Char('#'), 0, 0);

    const QUrlQuery q(url);
    static const QRegularExpression chapterRe(QStringLiteral("^/chapter/([^/]+)/(\\d+)$"));
    if (const auto m = chapterRe.match(path); m.hasMatch()) {
        const QString uid = QUrl::fromPercentEncoding(m.captured(1).toUtf8()).trimmed();
        const int ch = m.captured(2).toInt();
        if (uid.isEmpty() || ch <= 0)
            return false;

        QVariantMap arr;
        const QString from = q.queryItemValue(QStringLiteral("from")).trimmed();
        const QString query = q.queryItemValue(QStringLiteral("query")).trimmed();
        const QString hl = q.queryItemValue(QStringLiteral("hl")).trimmed();
        const QString fn = q.queryItemValue(QStringLiteral("fn")).trimmed();
        const QString srcN = q.queryItemValue(QStringLiteral("src_n")).trimmed();
        const QString blocksRaw = q.queryItemValue(QStringLiteral("blocks")).trimmed();
        const QString frag = url.fragment();

        QStringList blockIds;
        if (!blocksRaw.isEmpty()) {
            for (const QString &s : blocksRaw.split(QLatin1Char(','), Qt::SkipEmptyParts)) {
                const QString t = s.trimmed();
                if (!t.isEmpty() && !blockIds.contains(t))
                    blockIds.append(t);
            }
        } else if (frag.startsWith(QStringLiteral("blk-"))) {
            const QString bid = frag.mid(4).trimmed();
            if (!bid.isEmpty())
                blockIds.append(bid);
        }

        if (!from.isEmpty())
            arr.insert(QStringLiteral("from"), from);
        if (!query.isEmpty())
            arr.insert(QStringLiteral("query"), query);
        if (!hl.isEmpty())
            arr.insert(QStringLiteral("hl"), hl);
        if (!fn.isEmpty())
            arr.insert(QStringLiteral("fn"), fn);
        if (!srcN.isEmpty())
            arr.insert(QStringLiteral("srcN"), srcN);
        if (!blockIds.isEmpty())
            arr.insert(QStringLiteral("blockIds"), blockIds);
        if (!arr.isEmpty())
            arr.insert(QStringLiteral("dismissed"), false);

        openChapterLink(uid, ch, arr);
        return true;
    }

    if (path == QLatin1String("/open")) {
        const QString uid = q.queryItemValue(QStringLiteral("uid")).trimmed();
        if (uid.isEmpty())
            return false;
        const int ch = q.queryItemValue(QStringLiteral("n")).toInt();
        openChapterLink(uid, ch > 0 ? ch : 0, {});
        return true;
    }

    return false;
}

void ReadingController::selectChapter(int chapterNum) {
    if (m_selectedUid.isEmpty() || chapterNum <= 0)
        return;
    abortAllInFlight();
    if (m_multiSelector)
        m_multiSelector->clearSelection();

    m_selectedChapterNum = chapterNum;
    if (m_keepPendingResumeOnce) {
        m_keepPendingResumeOnce = false;
    } else {
        m_pendingResumeBlockId.clear();
    }
    m_chapterMap.clear();
    m_chapterPreflight.clear();
    m_chapterFootnotes.clear();
    m_chapterMapTerms.clear();
    m_chapterTerms.clear();
    m_chapterTermDefs.clear();
    m_unifiedGlossary.clear();
    m_inlineMarksByBlock.clear();
    m_companionDoc.clear();
    m_effectiveCompanionDoc.clear();
    m_assistNotes.clear();
    m_activeSelectionBlockIds.clear();
    m_activeSelectionText.clear();
    m_activeToolScope = QStringLiteral("chapter");
    m_activeToolQuestion.clear();
    m_pinning = false;
    m_cachedTools.clear();
    m_mapError.clear();
    m_companionError.clear();
    m_activeToolKey.clear();
    m_activeToolLabel.clear();
    m_toolResult.clear();
    m_toolError.clear();
    m_streamingText.clear();

    m_chapterLanguage = QStringLiteral("zh-Hans");
    m_zhHans.clear();
    m_zhHansError.clear();
    m_zhHansChunkDone = 0;
    m_zhHansChunkTotal = 0;
    m_zhHansChunkCount = 0;
    m_zhHansSawZeroChunk = false;
    m_arrivalHlZh.clear();
    m_arrivalHlZhSource.clear();

    updateChapterUrl();
    fetchChapterMeta(m_selectedUid, chapterNum);
    emit assistNotesChanged();
    emit selectionChanged();
    emit toolResultChanged();
    emit zhHansChanged();
    emit zhViewModeChanged();
    emit arrivalHlZhChanged();
    emit chapterChanged();
}

QString ReadingController::chapterUrlFor(const QString &baseUrl, const QString &uid, int chapterNum) {
    const QString cleanUid = uid.trimmed();
    if (baseUrl.isEmpty() || cleanUid.isEmpty() || chapterNum <= 0)
        return {};
    const QString cleanBase = baseUrl.endsWith(QLatin1Char('/')) ? baseUrl.chopped(1) : baseUrl;
    const QString ch = QString::number(chapterNum).rightJustified(2, QLatin1Char('0'));
    return QStringLiteral("%1/chapter/%2/%3?desktop=1")
        .arg(cleanBase, QString::fromUtf8(QUrl::toPercentEncoding(cleanUid)), ch);
}

void ReadingController::updateChapterUrl() {
    m_selectedChapterUrl = chapterUrlFor(m_baseUrl, m_selectedUid, m_selectedChapterNum);
}

void ReadingController::rebuildEffectiveProfile() {
    const QVariantMap fallbacks = fallbackProfileMap();
    const QVariantMap serverProf = m_readingProfile.isEmpty()
                                       ? fallbacks.value(QStringLiteral("social")).toMap()
                                       : m_readingProfile;
    const QString serverRt = serverProf.value(QStringLiteral("read_type")).toString();
    const QString overrideRt = m_selectedUid.isEmpty() ? QString() : m_backend->readerProfileOverride(m_selectedUid);

    QVariantMap merged = serverProf;
    if (!overrideRt.isEmpty() && overrideRt != serverRt && fallbacks.contains(overrideRt)) {
        const QVariantMap ov = fallbacks.value(overrideRt).toMap();
        for (auto it = ov.constBegin(); it != ov.constEnd(); ++it)
            merged.insert(it.key(), it.value());
        merged.insert(QStringLiteral("overridden"), true);
    } else {
        merged.insert(QStringLiteral("overridden"), false);
    }
    m_effectiveProfile = merged;
    m_blueprints = m_effectiveProfile.value(QStringLiteral("blueprints")).toList();
    m_postTools = m_effectiveProfile.value(QStringLiteral("post_tools")).toList();

    QVariantList avail = m_readingProfile.value(QStringLiteral("available_profiles")).toList();
    if (avail.isEmpty()) {
        for (const QString &key : orderedProfileKeys()) {
            const QVariantMap p = fallbacks.value(key).toMap();
            avail.append(QVariantMap{
                {QStringLiteral("read_type"), p.value(QStringLiteral("read_type"))},
                {QStringLiteral("name"), p.value(QStringLiteral("name"))},
                {QStringLiteral("adler_category"), p.value(QStringLiteral("adler_category"))},
            });
        }
    }
    m_availableProfiles = avail;
}

void ReadingController::setReadTypeOverride(const QString &readType) {
    if (m_selectedUid.isEmpty())
        return;
    const QString cleanRt = readType.trimmed();
    const QString serverRt = m_readingProfile.value(QStringLiteral("read_type")).toString();
    const QString stored = (cleanRt.isEmpty() || cleanRt == serverRt) ? QString() : cleanRt;
    m_backend->setReaderProfileOverride(m_selectedUid, stored);
    rebuildChapterDerived();
    for (const QVariant &pt : m_postTools) {
        const QString key = pt.toMap().value(QStringLiteral("key")).toString();
        if (!key.isEmpty() && !m_toolSwitches.contains(key))
            m_toolSwitches.insert(key, true);
    }
    emit switchesChanged();
    emit chapterChanged();
    if (stored.isEmpty()) {
        m_backend->showToast(QStringLiteral("已恢复默认阅读模式"));
    } else {
        const QString name = m_effectiveProfile.value(QStringLiteral("name")).toString();
        m_backend->showToast(QStringLiteral("已切换为「%1」阅读模式").arg(name.isEmpty() ? stored : name));
    }
}

void ReadingController::fetchChapterMeta(const QString &uid, int chapterNum) {
    withBase([this, uid, chapterNum](const QString &base) {
        const QString chUrl = QStringLiteral("%1/api/chapter/%2/%3")
                                  .arg(base, QString::fromUtf8(QUrl::toPercentEncoding(uid)))
                                  .arg(chapterNum);
        m_backend->httpJson(QStringLiteral("GET"), chUrl, {}, 20000,
                            [this, uid, chapterNum](bool ok, int, const QVariantMap &data) {
                                if (!ok || m_selectedUid != uid || m_selectedChapterNum != chapterNum)
                                    return;
                                m_chapterInfo = data.value(QStringLiteral("chapter")).toMap();
                                m_chapterBlocks = data.value(QStringLiteral("blocks")).toList();
                                const QVariantList rawToolbar = data.value(QStringLiteral("toolbar")).toList();
                                QVariantList toolbar;
                                for (const QVariant &tv : rawToolbar) {
                                    const QVariantMap item = tv.toMap();
                                    const QString action = item.value(QStringLiteral("action")).toString().trimmed();
                                    if (!action.isEmpty() && action != QLatin1String("diagram"))
                                        toolbar.append(item);
                                }
                                if (toolbar.isEmpty())
                                    loadDefaultToolbar();
                                else
                                    m_chapterToolbar = toolbar;
                                m_assistNotes = data.value(QStringLiteral("assist_notes")).toList();
                                m_chapterMap = data.value(QStringLiteral("chapter_map")).toMap();
                                m_chapterPreflight = data.value(QStringLiteral("preflight")).toMap();
                                m_chapterFootnotes = data.value(QStringLiteral("footnotes")).toMap();
                                m_chapterMapTerms = m_chapterMap.value(QStringLiteral("terms")).toList();
                                m_readingProfile = data.value(QStringLiteral("reading_profile")).toMap();
                                if (data.contains(QStringLiteral("reading_progress"))) {
                                    const QVariantMap prog = data.value(QStringLiteral("reading_progress")).toMap();
                                    if (!prog.isEmpty()) {
                                        m_currentBookProgress = prog;
                                        m_currentBook.insert(QStringLiteral("reading_progress"), prog);
                                        emit bookChanged();
                                    }
                                }

                                const QString lang = data.value(QStringLiteral("language")).toString().trimmed();
                                m_chapterLanguage = lang.isEmpty() ? QStringLiteral("zh-Hans") : lang;
                                if (!m_zhHansRunning) {
                                    m_zhHans = data.value(QStringLiteral("zh_hans")).toMap();
                                    m_zhHansError.clear();
                                }
                                maybeConvertArrivalHl();

                                rebuildChapterDerived();
                                for (const QVariant &pt : m_postTools) {
                                    const QString key = pt.toMap().value(QStringLiteral("key")).toString();
                                    if (!key.isEmpty() && !m_toolSwitches.contains(key))
                                        m_toolSwitches.insert(key, true);
                                }

                                const bool hasMapSections =
                                    !m_chapterMap.value(QStringLiteral("sections")).toList().isEmpty()
                                    && m_chapterMap.value(QStringLiteral("supported"), true).toBool();
                                const QString nextSpine = hasMapSections ? QStringLiteral("map") : QStringLiteral("toc");
                                if (m_spineTab != nextSpine) {
                                    m_spineTab = nextSpine;
                                    emit stateChanged();
                                }

                                emit assistNotesChanged();
                                emit switchesChanged();
                                emit zhHansChanged();
                                emit zhViewModeChanged();
                                emit chapterChanged();

                                if (!m_chapterBlocks.isEmpty())
                                    recordChapterProgress(uid, chapterNum, m_pendingResumeBlockId);
                            });

        const QString cpUrl = chUrl + QStringLiteral("/companion");
        m_backend->httpJson(QStringLiteral("GET"), cpUrl, {}, 15000,
                            [this, uid, chapterNum](bool ok, int, const QVariantMap &data) {
                                if (!ok || m_selectedUid != uid || m_selectedChapterNum != chapterNum)
                                    return;
                                m_companionDoc = data.value(QStringLiteral("companion")).toMap();
                                rebuildChapterDerived();
                                emit chapterChanged();
                            });

        refreshCachedTools(uid, chapterNum);
    });
}

void ReadingController::refreshCachedTools(const QString &uid, int chapterNum) {
    withBase([this, uid, chapterNum](const QString &base) {
        const QString cacheUrl = QStringLiteral("%1/api/chapter/%2/%3/cached-tools")
                                     .arg(base, QString::fromUtf8(QUrl::toPercentEncoding(uid)))
                                     .arg(chapterNum);
        m_backend->httpJson(QStringLiteral("GET"), cacheUrl, {}, 10000,
                            [this, uid, chapterNum](bool ok, int, const QVariantMap &data) {
                                if (!ok || m_selectedUid != uid || m_selectedChapterNum != chapterNum)
                                    return;
                                m_cachedTools = parseCachedToolsList(data.value(QStringLiteral("cached_tools")));
                                emit chapterChanged();
                            });
    });
}

void ReadingController::rebuildChapterDerived() {
    rebuildEffectiveProfile();

    int paras = 0;
    for (const QVariant &bv : m_chapterBlocks) {
        const QString kind = bv.toMap().value(QStringLiteral("kind")).toString();
        if (kind == QLatin1String("paragraph") || kind == QLatin1String("quote") || kind == QLatin1String("list"))
            ++paras;
    }
    m_chapterParas = paras;

    // Preserve legacy chapterTerms & chapterTermDefs population rules.
    const QString defaultBadge =
        m_effectiveProfile.value(QStringLiteral("term_badge")).toString().trimmed().isEmpty()
            ? QStringLiteral("背景与术语")
            : m_effectiveProfile.value(QStringLiteral("term_badge")).toString().trimmed();

    QSet<QString> conceptKeys;
    for (const QVariant &cv : m_companionDoc.value(QStringLiteral("concept_terms")).toList()) {
        const QString k = cv.toString().trimmed().toLower();
        if (!k.isEmpty())
            conceptKeys.insert(k);
    }

    QVariantMap defs;
    auto upsertDef = [&](const QString &rawKey, const QString &rawDef, const QString &rawLabel, int noteIdx) {
        const QString key = rawKey.trimmed();
        if (key.size() < 2)
            return;
        if (conceptKeys.contains(key.toLower()))
            return;
        const QString def = rawDef.trimmed();
        const QString label = rawLabel.trimmed().isEmpty() ? defaultBadge : rawLabel.trimmed();
        if (!defs.contains(key)) {
            defs.insert(key, QVariantMap{
                                 {QStringLiteral("key"), key},
                                 {QStringLiteral("def"), def},
                                 {QStringLiteral("label"), label},
                                 {QStringLiteral("noteIdx"), noteIdx},
                             });
        } else {
            QVariantMap cur = defs.value(key).toMap();
            if (cur.value(QStringLiteral("def")).toString().isEmpty() && !def.isEmpty())
                cur.insert(QStringLiteral("def"), def);
            if (cur.value(QStringLiteral("noteIdx"), -1).toInt() < 0 && noteIdx >= 0)
                cur.insert(QStringLiteral("noteIdx"), noteIdx);
            defs.insert(key, cur);
        }
    };

    const QVariantMap during = m_companionDoc.value(QStringLiteral("during")).toMap();
    const QVariantList notes = during.value(QStringLiteral("notes")).toList();
    for (int ni = 0; ni < notes.size(); ++ni) {
        for (const QVariant &tv : notes.at(ni).toMap().value(QStringLiteral("terms")).toList()) {
            const QVariantMap term = tv.toMap();
            if (term.contains(QStringLiteral("inline")) && !term.value(QStringLiteral("inline")).toBool())
                continue;
            upsertDef(term.value(QStringLiteral("key")).toString(), term.value(QStringLiteral("def")).toString(),
                      term.value(QStringLiteral("label")).toString(), ni);
        }
    }

    const QVariantMap pre = m_companionDoc.value(QStringLiteral("pre")).toMap();
    for (const QVariant &gv : pre.value(QStringLiteral("glossary")).toList()) {
        const QVariantMap g = gv.toMap();
        upsertDef(g.value(QStringLiteral("term")).toString(), g.value(QStringLiteral("def")).toString(),
                  defaultBadge, -1);
    }

    for (const QVariant &mv : m_chapterMapTerms) {
        const QVariantMap m = mv.toMap();
        upsertDef(m.value(QStringLiteral("term")).toString(), m.value(QStringLiteral("definition")).toString(),
                  defaultBadge, -1);
    }

    QStringList terms = defs.keys();
    std::sort(terms.begin(), terms.end(), [](const QString &a, const QString &b) { return a.size() > b.size(); });
    if (terms.size() > 64)
        terms = terms.mid(0, 64);
    m_chapterTerms = terms;
    m_chapterTermDefs = defs;

    rebuildUnifiedGlossaryAndMarks();
    rebuildEffectiveCompanion();
}

void ReadingController::rebuildUnifiedGlossaryAndMarks() {
    const QVariantMap curated = hasCuratedCompanion() ? m_companionDoc : QVariantMap{};
    const QString bgBadge = m_effectiveProfile.value(QStringLiteral("term_badge")).toString().trimmed().isEmpty()
                                ? QStringLiteral("背景与术语")
                                : m_effectiveProfile.value(QStringLiteral("term_badge")).toString().trimmed();

    QSet<QString> conceptSet;
    for (const QVariant &cv : curated.value(QStringLiteral("concept_terms")).toList()) {
        const QString norm = normalizeTermKey(cv.toString());
        if (!norm.isEmpty())
            conceptSet.insert(norm);
    }

    QStringList order;
    QHash<QString, QVariantMap> byKey;

    auto upsert = [&](const QString &rawTerm, const QString &rawDef, const QString &group,
                      const QStringList &incomingBlocks, int noteIdx, const QString &badgeText,
                      bool inlineAllowed, bool isCurated) {
        const QString name = rawTerm.trimmed();
        const QString norm = normalizeTermKey(name);
        if (norm.isEmpty())
            return;
        if (!byKey.contains(norm)) {
            QStringList dedupBlocks;
            for (const QString &b : incomingBlocks) {
                const QString tb = b.trimmed();
                if (!tb.isEmpty() && !dedupBlocks.contains(tb))
                    dedupBlocks.append(tb);
            }
            const QString finalGroup = (group == QLatin1String("concept")) ? QStringLiteral("concept")
                                                                            : QStringLiteral("background");
            order.append(norm);
            byKey.insert(norm, QVariantMap{
                                   {QStringLiteral("term"), name},
                                   {QStringLiteral("def"), rawDef.trimmed()},
                                   {QStringLiteral("group"), finalGroup},
                                   {QStringLiteral("blocks"), dedupBlocks},
                                   {QStringLiteral("noteIdx"), noteIdx},
                                   {QStringLiteral("badgeText"),
                                    badgeText.trimmed().isEmpty()
                                        ? (finalGroup == QLatin1String("concept") ? QStringLiteral("核心概念") : bgBadge)
                                        : badgeText.trimmed()},
                                   {QStringLiteral("inlineAllowed"), inlineAllowed},
                                   {QStringLiteral("preferCurated"), isCurated},
                               });
            return;
        }
        QVariantMap cur = byKey.value(norm);
        QStringList curBlocks = cur.value(QStringLiteral("blocks")).toStringList();
        for (const QString &b : incomingBlocks) {
            const QString tb = b.trimmed();
            if (!tb.isEmpty() && !curBlocks.contains(tb))
                curBlocks.append(tb);
        }
        cur.insert(QStringLiteral("blocks"), curBlocks);
        if (isCurated && !cur.value(QStringLiteral("preferCurated")).toBool()) {
            if (!rawDef.trimmed().isEmpty())
                cur.insert(QStringLiteral("def"), rawDef.trimmed());
            cur.insert(QStringLiteral("term"), name);
            cur.insert(QStringLiteral("preferCurated"), true);
            if (!badgeText.trimmed().isEmpty())
                cur.insert(QStringLiteral("badgeText"), badgeText.trimmed());
        } else if (cur.value(QStringLiteral("def")).toString().isEmpty() && !rawDef.trimmed().isEmpty()) {
            cur.insert(QStringLiteral("def"), rawDef.trimmed());
        }
        if (noteIdx >= 0 && cur.value(QStringLiteral("noteIdx"), -1).toInt() < 0)
            cur.insert(QStringLiteral("noteIdx"), noteIdx);
        if (group == QLatin1String("concept") || conceptSet.contains(norm))
            cur.insert(QStringLiteral("group"), QStringLiteral("concept"));
        if (!inlineAllowed)
            cur.insert(QStringLiteral("inlineAllowed"), false);
        byKey.insert(norm, cur);
    };

    // 1. Curated companion terms (preferred definitions & station links)
    const QVariantList notes = curated.value(QStringLiteral("during")).toMap().value(QStringLiteral("notes")).toList();
    for (int ni = 0; ni < notes.size(); ++ni) {
        const QVariantMap note = notes.at(ni).toMap();
        QStringList bids;
        for (const QVariant &bv : note.value(QStringLiteral("block_ids")).toList()) {
            const QString s = bv.toString().trimmed();
            if (!s.isEmpty())
                bids.append(s);
        }
        for (const QVariant &tv : note.value(QStringLiteral("terms")).toList()) {
            const QVariantMap t = tv.toMap();
            const QString key = t.value(QStringLiteral("key")).toString().trimmed();
            if (key.isEmpty())
                continue;
            const QString norm = normalizeTermKey(key);
            const bool inlineFlag = !t.contains(QStringLiteral("inline")) || t.value(QStringLiteral("inline")).toBool();
            const bool isConcept = (t.value(QStringLiteral("group")).toString() == QLatin1String("concept"))
                                   || conceptSet.contains(norm)
                                   || (t.value(QStringLiteral("kind")).toString() == QLatin1String("quote"))
                                   || !inlineFlag;
            const QString badge = t.value(QStringLiteral("label")).toString();
            upsert(key, t.value(QStringLiteral("def")).toString(),
                   isConcept ? QStringLiteral("concept") : QStringLiteral("background"),
                   bids, ni, badge, !isConcept && inlineFlag, true);
        }
    }

    // 2. Auto-extracted chapter_map terms
    if (m_chapterMap.value(QStringLiteral("supported"), true).toBool()) {
        for (const QVariant &tv : m_chapterMap.value(QStringLiteral("terms")).toList()) {
            const QVariantMap t = tv.toMap();
            const QString term = t.value(QStringLiteral("term")).toString().trimmed();
            if (term.isEmpty())
                continue;
            const QString norm = normalizeTermKey(term);
            const bool isConcept = (t.value(QStringLiteral("group")).toString() == QLatin1String("concept"))
                                   || conceptSet.contains(norm);
            const QString srcBlock = t.value(QStringLiteral("source_block")).toString().trimmed();
            QStringList bids;
            if (!srcBlock.isEmpty())
                bids.append(srcBlock);
            upsert(term, t.value(QStringLiteral("definition")).toString(),
                   isConcept ? QStringLiteral("concept") : QStringLiteral("background"),
                   bids, -1, isConcept ? QStringLiteral("核心概念") : bgBadge, !isConcept, false);
        }
    }

    m_unifiedGlossary.clear();
    for (const QString &norm : order)
        m_unifiedGlossary.append(byKey.value(norm));

    // Build first-occurrence inline marks map: blockId -> list of {term, def, label, noteIdx, group}
    QHash<QString, QString> blockTextById;
    QStringList allBlockIds;
    for (const QVariant &bv : m_chapterBlocks) {
        const QVariantMap b = bv.toMap();
        const QString bid = b.value(QStringLiteral("id")).toString().trimmed();
        if (bid.isEmpty())
            continue;
        allBlockIds.append(bid);
        const QString cleanText = b.value(QStringLiteral("clean_text")).toString();
        blockTextById.insert(bid, cleanText.isEmpty() ? b.value(QStringLiteral("text")).toString() : cleanText);
    }

    m_inlineMarksByBlock.clear();
    for (const QVariant &gv : m_unifiedGlossary) {
        const QVariantMap item = gv.toMap();
        if (item.value(QStringLiteral("group")).toString() != QLatin1String("background"))
            continue;
        if (!item.value(QStringLiteral("inlineAllowed"), true).toBool())
            continue;
        const QString term = item.value(QStringLiteral("term")).toString().trimmed();
        if (term.size() < 2 || term.size() > 10 || containsInlinePunctuation(term))
            continue;

        const QStringList preferredBlocks = item.value(QStringLiteral("blocks")).toStringList();
        const QStringList &candidates = preferredBlocks.isEmpty() ? allBlockIds : preferredBlocks;
        QString hitBlockId;
        for (const QString &bid : candidates) {
            const auto it = blockTextById.constFind(bid);
            if (it != blockTextById.constEnd() && it.value().contains(term)) {
                hitBlockId = bid;
                break;
            }
        }
        if (hitBlockId.isEmpty())
            continue;

        QVariantList arr = m_inlineMarksByBlock.value(hitBlockId).toList();
        arr.append(QVariantMap{
            {QStringLiteral("term"), term},
            {QStringLiteral("def"), item.value(QStringLiteral("def")).toString()},
            {QStringLiteral("label"), item.value(QStringLiteral("badgeText")).toString()},
            {QStringLiteral("noteIdx"), item.value(QStringLiteral("noteIdx"), -1).toInt()},
            {QStringLiteral("group"), QStringLiteral("background")},
        });
        m_inlineMarksByBlock.insert(hitBlockId, arr);
    }
}

QVariantList ReadingController::inlineMarksForBlock(const QString &blockId) const {
    return m_inlineMarksByBlock.value(blockId.trimmed()).toList();
}

void ReadingController::rebuildEffectiveCompanion() {
    if (hasCuratedCompanion()) {
        m_effectiveCompanionDoc = m_companionDoc;
        return;
    }

    const int total = qMax(1, static_cast<int>(m_chapterBlocks.size()));
    QHash<QString, int> blockPct;
    QHash<QString, QString> blockQuote;
    QStringList allBlockIds;
    for (int idx = 0; idx < m_chapterBlocks.size(); ++idx) {
        const QVariantMap blk = m_chapterBlocks.at(idx).toMap();
        const QString bid = blk.value(QStringLiteral("id")).toString().trimmed();
        if (bid.isEmpty())
            continue;
        allBlockIds.append(bid);
        const int pct = qBound(1, qRound((static_cast<double>(idx + 1) / total) * 100.0), 100);
        blockPct.insert(bid, pct);
        blockQuote.insert(bid, cleanQuoteSnippet(blk.value(QStringLiteral("text")).toString(), 34));
    }

    const bool mapSupported = m_chapterMap.value(QStringLiteral("supported"), true).toBool();
    const QVariantList sections = mapSupported ? m_chapterMap.value(QStringLiteral("sections")).toList()
                                               : QVariantList{};
    const QVariantList terms = m_chapterMap.value(QStringLiteral("terms")).toList();

    QVariantList preGlossary;
    for (int i = 0; i < qMin(3, static_cast<int>(terms.size())); ++i) {
        const QVariantMap t = terms.at(i).toMap();
        preGlossary.append(QVariantMap{
            {QStringLiteral("term"), t.value(QStringLiteral("term")).toString()},
            {QStringLiteral("def"), t.value(QStringLiteral("definition")).toString()},
            {QStringLiteral("kind"), QStringLiteral("context")},
        });
    }

    if (sections.isEmpty()) {
        m_effectiveCompanionDoc = QVariantMap{
            {QStringLiteral("isFallback"), true},
            {QStringLiteral("genre_label"), QStringLiteral("自动骨架（尚未精编）")},
            {QStringLiteral("read_minutes"), QStringLiteral("按章节长度估算")},
            {QStringLiteral("pre"),
             QVariantMap{
                 {QStringLiteral("opening"),
                  QStringLiteral("本章尚未生成章节地图或精编伴读稿。你仍可直接阅读正文，或在「选段精读」中划词追问。")},
                 {QStringLiteral("stops"), QVariantList{}},
                 {QStringLiteral("questions"), QVariantList{}},
                 {QStringLiteral("glossary"), preGlossary},
                 {QStringLiteral("scope_note"),
                  QStringLiteral("未生成精编导读前，不做无依据的全局概括，以免脑补。")},
             }},
            {QStringLiteral("during"),
             QVariantMap{
                 {QStringLiteral("notes"),
                  QVariantList{QVariantMap{
                      {QStringLiteral("block_ids"), allBlockIds},
                      {QStringLiteral("title"), QStringLiteral("随文阅读")},
                      {QStringLiteral("pct_label"), QStringLiteral("全章")},
                      {QStringLiteral("action"), QStringLiteral("安静阅读")},
                      {QStringLiteral("action_kind"), QStringLiteral("context")},
                      {QStringLiteral("move"),
                       QStringLiteral("划选任意句子即可说透这句、查词义/译注、拆解前提或追问；右侧保留安静留白不打断心流。")},
                      {QStringLiteral("terms"), QVariantList{}},
                      {QStringLiteral("quotes"), QVariantList{}},
                      {QStringLiteral("uncertain"), QString()},
                      {QStringLiteral("next_tip"),
                       QStringLiteral("左侧书脊可切换「本章小节」或「术语表」。")},
                  }}},
             }},
            {QStringLiteral("post"),
             QVariantMap{
                 {QStringLiteral("hooks"), QVariantList{}},
                 {QStringLiteral("tensions"), QVariantList{}},
                 {QStringLiteral("debunked"), QVariantList{}},
                 {QStringLiteral("uncertainties"), QVariantList{}},
             }},
        };
        return;
    }

    const int stopCount = qMin(4, static_cast<int>(sections.size()));
    const int chunkSize = static_cast<int>(std::ceil(static_cast<double>(sections.size()) / stopCount));
    QVariantList stops;
    for (int i = 0; i < sections.size(); i += chunkSize) {
        const int end = qMin(static_cast<int>(sections.size()), i + chunkSize);
        const QVariantMap firstSec = sections.at(i).toMap();
        const QVariantMap lastSec = sections.at(end - 1).toMap();
        const QVariantList firstBids = firstSec.value(QStringLiteral("block_ids")).toList();
        const QVariantList lastBids = lastSec.value(QStringLiteral("block_ids")).toList();
        const QString firstBid = firstBids.isEmpty() ? QString() : firstBids.first().toString();
        const QString lastBid = lastBids.isEmpty() ? firstBid : lastBids.last().toString();
        const int p1 = blockPct.contains(firstBid)
                           ? blockPct.value(firstBid)
                           : qRound((static_cast<double>(i) / sections.size()) * 100.0);
        const int p2 = blockPct.contains(lastBid)
                           ? blockPct.value(lastBid)
                           : qRound((static_cast<double>(end) / sections.size()) * 100.0);
        const int sliceLen = end - i;
        QString title = firstSec.value(QStringLiteral("title")).toString();
        if (sliceLen > 1)
            title = QStringLiteral("%1 等 %2 节").arg(title).arg(sliceLen);
        QString desc = firstSec.value(QStringLiteral("summary")).toString().trimmed();
        if (desc.isEmpty()) {
            QStringList titles;
            for (int j = i; j < end; ++j)
                titles.append(sections.at(j).toMap().value(QStringLiteral("title")).toString());
            desc = titles.join(QStringLiteral(" → "));
        }
        stops.append(QVariantMap{
            {QStringLiteral("title"), title},
            {QStringLiteral("pct_label"), QStringLiteral("%1–%2%").arg(p1).arg(p2)},
            {QStringLiteral("pct_span"), qMax(10, p2 - p1)},
            {QStringLiteral("desc"), desc},
            {QStringLiteral("block_id"), firstBid},
        });
    }

    QVariantList notes;
    for (const QVariant &sv : sections) {
        const QVariantMap sec = sv.toMap();
        QStringList bids;
        for (const QVariant &bv : sec.value(QStringLiteral("block_ids")).toList()) {
            const QString s = bv.toString().trimmed();
            if (!s.isEmpty())
                bids.append(s);
        }
        const QString first = bids.isEmpty() ? QString() : bids.first();
        const QString last = bids.isEmpty() ? first : bids.last();
        const int p1 = blockPct.value(first, 0);
        const int p2 = blockPct.value(last, p1);

        QVariantList secTerms;
        for (const QVariant &tv : terms) {
            const QVariantMap t = tv.toMap();
            const QString src = t.value(QStringLiteral("source_block")).toString();
            if (!src.isEmpty() && bids.contains(src)) {
                secTerms.append(QVariantMap{
                    {QStringLiteral("key"), t.value(QStringLiteral("term")).toString()},
                    {QStringLiteral("kind"), QStringLiteral("context")},
                    {QStringLiteral("label"), QStringLiteral("章节术语")},
                    {QStringLiteral("def"), t.value(QStringLiteral("definition")).toString()},
                });
                if (secTerms.size() >= 3)
                    break;
            }
        }

        const QVariantList nodes = sec.value(QStringLiteral("nodes")).toList();
        QVariantList coreNodes;
        for (const QVariant &nv : nodes) {
            const QVariantMap n = nv.toMap();
            if (n.value(QStringLiteral("importance")).toString() == QLatin1String("core")
                || n.value(QStringLiteral("hard_info")).toBool()) {
                coreNodes.append(n);
            }
        }
        const QVariantList &chosenNodes = coreNodes.isEmpty() ? nodes : coreNodes;
        QVariantList quotes;
        for (int qi = 0; qi < qMin(2, static_cast<int>(chosenNodes.size())); ++qi) {
            const QVariantMap n = chosenNodes.at(qi).toMap();
            const QVariantList nb = n.value(QStringLiteral("block_ids")).toList();
            const QString target = nb.isEmpty() ? first : nb.first().toString();
            const QString q = blockQuote.value(target);
            if (!q.isEmpty()) {
                quotes.append(QVariantMap{
                    {QStringLiteral("block_id"), target},
                    {QStringLiteral("text"), q},
                    {QStringLiteral("note"), n.value(QStringLiteral("summary")).toString()},
                });
            }
        }

        QString move = sec.value(QStringLiteral("summary")).toString().trimmed();
        if (move.isEmpty() && !nodes.isEmpty())
            move = nodes.first().toMap().value(QStringLiteral("summary")).toString().trimmed();
        if (move.isEmpty())
            move = QStringLiteral("按原文推进，卡住时可划选追问。");

        notes.append(QVariantMap{
            {QStringLiteral("block_ids"), bids},
            {QStringLiteral("title"),
             sec.value(QStringLiteral("title")).toString().isEmpty() ? QStringLiteral("本节")
                                                                     : sec.value(QStringLiteral("title")).toString()},
            {QStringLiteral("pct_label"),
             p1 == p2 ? QStringLiteral("%1%").arg(p1) : QStringLiteral("%1–%2%").arg(p1).arg(p2)},
            {QStringLiteral("action"), coreNodes.isEmpty() ? QStringLiteral("分节导览") : QStringLiteral("核心推进")},
            {QStringLiteral("action_kind"), coreNodes.isEmpty() ? QStringLiteral("context") : QStringLiteral("primary")},
            {QStringLiteral("move"), move},
            {QStringLiteral("terms"), secTerms},
            {QStringLiteral("quotes"), quotes},
            {QStringLiteral("uncertain"), QString()},
            {QStringLiteral("next_tip"), QString()},
        });
    }

    const int estMins = qMax(5, qRound((total * 320.0) / 500.0));
    m_effectiveCompanionDoc = QVariantMap{
        {QStringLiteral("isFallback"), true},
        {QStringLiteral("genre_label"), QStringLiteral("章节地图自动合成")},
        {QStringLiteral("read_minutes"), QStringLiteral("约 %1 分钟").arg(estMins)},
        {QStringLiteral("pre"),
         QVariantMap{
             {QStringLiteral("opening"),
              QStringLiteral("本章共 %1 节（由已有章节地图自动整理，尚未写入精编张力卡与辨伪）。先看清路标再开读。")
                  .arg(sections.size())},
             {QStringLiteral("stops"), stops},
             {QStringLiteral("questions"), QVariantList{}},
             {QStringLiteral("glossary"), preGlossary},
             {QStringLiteral("scope_note"),
              QStringLiteral("当前为自动骨架视图：只呈现章节地图已有信息，不做额外臆测。")},
         }},
        {QStringLiteral("during"), QVariantMap{{QStringLiteral("notes"), notes}}},
        {QStringLiteral("post"),
         QVariantMap{
             {QStringLiteral("hooks"), QVariantList{}},
             {QStringLiteral("tensions"), QVariantList{}},
             {QStringLiteral("debunked"), QVariantList{}},
             {QStringLiteral("uncertainties"), QVariantList{}},
         }},
    };
}

int ReadingController::noteIndexForBlock(const QString &blockId) const {
    const QString bid = blockId.trimmed();
    if (bid.isEmpty())
        return -1;
    const QVariantList notes =
        m_effectiveCompanionDoc.value(QStringLiteral("during")).toMap().value(QStringLiteral("notes")).toList();
    for (int i = 0; i < notes.size(); ++i) {
        const QVariantList bids = notes.at(i).toMap().value(QStringLiteral("block_ids")).toList();
        for (const QVariant &v : bids) {
            if (v.toString().trimmed() == bid)
                return i;
        }
    }
    return -1;
}

bool ReadingController::toolEnabled(const QString &key) const {
    return m_toolSwitches.value(key, true).toBool();
}

void ReadingController::toggleTool(const QString &key) {
    if (key.isEmpty())
        return;
    const bool next = !toolEnabled(key);
    m_toolSwitches.insert(key, next);
    emit switchesChanged();
}

QString ReadingController::postToolCacheKey(const QString &readType, const QString &kind, const QString &key) {
    const QString effectiveRt = readType.trimmed().isEmpty() ? QStringLiteral("social") : readType.trimmed();
    const QString action = (kind == QLatin1String("diagram")) ? QStringLiteral("diagram") : key;
    const QString keyPart = (kind == QLatin1String("diagram")) ? key : action;
    return effectiveRt + QLatin1Char('_') + action + QLatin1Char('_') + keyPart;
}

bool ReadingController::isPostToolCached(const QString &kind, const QString &key) const {
    const QString rt = activeReadType();
    return m_cachedTools.contains(postToolCacheKey(rt, kind, key));
}

bool ReadingController::isRedundantSummary(const QString &summary, const QString &readingNote) {
    static const QRegularExpression tagRe(QStringLiteral("\\[(原文|补充|举例)\\]"));
    static const QRegularExpression punctRe(QStringLiteral("[\\s，。、；：！？“”\"'‘’（）()·—\\-]"));
    auto clean = [](QString s) -> QString {
        s.remove(tagRe);
        s.remove(punctRe);
        return s.toLower();
    };
    const QString a = clean(summary);
    const QString b = clean(readingNote);
    if (a.isEmpty())
        return true;
    if (b.isEmpty())
        return false;
    if (a == b || b.contains(a))
        return true;
    if (a.contains(b) && a.size() <= b.size() * 1.45)
        return true;
    if (a.size() < 4 || b.size() < 4)
        return false;
    auto bigrams = [](const QString &str) -> QHash<QString, int> {
        QHash<QString, int> counts;
        for (int i = 0; i < str.size() - 1; ++i)
            counts[str.mid(i, 2)] += 1;
        return counts;
    };
    const QHash<QString, int> ma = bigrams(a);
    const QHash<QString, int> mb = bigrams(b);
    int hit = 0;
    for (auto it = ma.constBegin(); it != ma.constEnd(); ++it) {
        const auto mbIt = mb.constFind(it.key());
        if (mbIt != mb.constEnd())
            hit += qMin(it.value(), mbIt.value());
    }
    const double dice = (2.0 * hit) / ((a.size() - 1) + (b.size() - 1));
    return dice >= 0.68 && a.size() <= b.size() * 1.65;
}

QVariantList ReadingController::extractReadingSseEvents(QByteArray &buffer) {
    QVariantList events;
    buffer.replace("\r\n", "\n");
    while (true) {
        const int sep = buffer.indexOf("\n\n");
        if (sep < 0)
            break;
        const QByteArray frame = buffer.left(sep);
        buffer.remove(0, sep + 2);

        QString evName = QStringLiteral("message");
        QByteArray dataLines;
        for (const QByteArray &rawLine : frame.split('\n')) {
            if (rawLine.startsWith("event:")) {
                evName = QString::fromUtf8(rawLine.mid(6).trimmed());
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
        events.append(QVariantMap{
            {QStringLiteral("event"), evName},
            {QStringLiteral("data"), doc.object().toVariantMap()},
        });
    }
    return events;
}

QString ReadingController::firstValidAnchorForResult(const QVariantMap &result, const QVariantList &blocks) {
    QSet<QString> valid;
    QString firstBlockId;
    for (const QVariant &bv : blocks) {
        const QString id = bv.toMap().value(QStringLiteral("id")).toString().trimmed();
        if (!id.isEmpty()) {
            if (firstBlockId.isEmpty())
                firstBlockId = id;
            valid.insert(id);
        }
    }
    auto pick = [&](const QVariantList &arr) -> QString {
        for (const QVariant &v : arr) {
            const QString id = v.toString().trimmed();
            if (!id.isEmpty() && valid.contains(id))
                return id;
        }
        return {};
    };
    const QVariantList directIds = result.value(QStringLiteral("block_ids")).toList();
    if (const QString hit = pick(directIds); !hit.isEmpty())
        return hit;

    const QVariantMap fig = result.value(QStringLiteral("figure")).toMap();
    const QVariantMap data = fig.value(QStringLiteral("data")).toMap();
    for (const QString &key : {QStringLiteral("nodes"), QStringLiteral("regimes"), QStringLiteral("highlights"),
                               QStringLiteral("points"), QStringLiteral("rows"), QStringLiteral("aftermath")}) {
        for (const QVariant &item : data.value(key).toList()) {
            const QVariantMap m = item.toMap();
            if (const QString hit = pick(m.value(QStringLiteral("blocks")).toList()); !hit.isEmpty())
                return hit;
            if (key == QLatin1String("rows")) {
                for (const QVariant &cv : m.value(QStringLiteral("cells")).toList()) {
                    if (const QString hit = pick(cv.toMap().value(QStringLiteral("blocks")).toList()); !hit.isEmpty())
                        return hit;
                }
            }
        }
    }
    for (const QVariant &qv : data.value(QStringLiteral("quadrants")).toList()) {
        for (const QVariant &it : qv.toMap().value(QStringLiteral("items")).toList()) {
            if (const QString hit = pick(it.toMap().value(QStringLiteral("blocks")).toList()); !hit.isEmpty())
                return hit;
        }
    }
    for (const QVariant &sec : fig.value(QStringLiteral("sections")).toList()) {
        for (const QVariant &it : sec.toMap().value(QStringLiteral("items")).toList()) {
            if (const QString hit = pick(it.toMap().value(QStringLiteral("blocks")).toList()); !hit.isEmpty())
                return hit;
        }
    }
    for (const QVariant &it : fig.value(QStringLiteral("items")).toList()) {
        if (const QString hit = pick(it.toMap().value(QStringLiteral("blocks")).toList()); !hit.isEmpty())
            return hit;
    }
    return firstBlockId.isEmpty() ? QStringLiteral("B01") : firstBlockId;
}

void ReadingController::clearToolResult() {
    m_activeRequestToken = 0;
    m_toolRunning = false;
    m_toolTimer.stop();
    m_toolElapsedSec = 0;
    m_activeToolKey.clear();
    m_activeToolLabel.clear();
    m_activeToolScope = QStringLiteral("chapter");
    m_activeToolQuestion.clear();
    m_pinning = false;
    m_toolResult.clear();
    m_toolError.clear();
    m_streamingText.clear();
    emit toolResultChanged();
}

void ReadingController::cancelActiveTool() {
    std::shared_ptr<InFlightAssist> target;
    for (const auto &entry : std::as_const(m_inFlight)) {
        if (entry && entry->token == m_activeRequestToken) {
            target = entry;
            break;
        }
    }
    m_toolTimer.stop();
    m_toolRunning = false;
    m_toolElapsedSec = 0;
    if (target) {
        releaseInFlight(target);
        if (target->reply) {
            target->reply->abort();
            target->reply = nullptr;
        }
        refreshCachedTools(target->uid, target->ch);
    }
    m_activeRequestToken = 0;
    emit toolResultChanged();
}

void ReadingController::releaseInFlight(const std::shared_ptr<InFlightAssist> &entry) {
    if (!entry)
        return;
    const auto it = m_inFlight.constFind(entry->reqKey);
    if (it != m_inFlight.constEnd() && it.value() == entry)
        m_inFlight.erase(it);
}

void ReadingController::reconcileCachedTools(const std::shared_ptr<InFlightAssist> &entry, const QVariantMap &payload) {
    bool changed = false;
    const QString requestedCacheKey = entry ? entry->requestedCacheKey : QString();
    if (payload.contains(QStringLiteral("cached_tools"))) {
        const QStringList next = parseCachedToolsList(payload.value(QStringLiteral("cached_tools")));
        if (next != m_cachedTools) {
            m_cachedTools = next;
            changed = true;
        }
    } else {
        const bool isChapterPayload = payload.contains(QStringLiteral("scope"))
                                          ? (payload.value(QStringLiteral("scope")).toString() == QLatin1String("chapter"))
                                          : (entry && entry->scope == QLatin1String("chapter"));
        const bool hasQuestion = payload.contains(QStringLiteral("question"))
                                     ? !payload.value(QStringLiteral("question")).toString().trimmed().isEmpty()
                                     : (entry && !entry->question.trimmed().isEmpty());
        const bool hasPayload = !payload.value(QStringLiteral("figure")).toMap().isEmpty()
                                || !payload.value(QStringLiteral("diagram_html")).toString().isEmpty()
                                || payload.value(QStringLiteral("cached")).toBool()
                                || !payload.value(QStringLiteral("content")).toString().isEmpty();
        if (isChapterPayload && !hasQuestion && hasPayload) {
            if (!requestedCacheKey.isEmpty() && !m_cachedTools.contains(requestedCacheKey)) {
                m_cachedTools.append(requestedCacheKey);
                changed = true;
            }
            const QString respAction = payload.value(QStringLiteral("action")).toString().trimmed();
            if (!respAction.isEmpty()) {
                const QString derived = postToolCacheKey(
                    activeReadType(),
                    respAction == QLatin1String("diagram") ? QStringLiteral("diagram") : QStringLiteral("extension"),
                    respAction == QLatin1String("diagram")
                        ? payload.value(QStringLiteral("blueprint")).toString()
                        : respAction);
                if (!derived.isEmpty() && !m_cachedTools.contains(derived)) {
                    m_cachedTools.append(derived);
                    changed = true;
                }
            }
        }
    }
    if (changed)
        emit chapterChanged();
}

void ReadingController::handleAssistDone(const std::shared_ptr<InFlightAssist> &entry, const QVariantMap &payload) {
    entry->doneReceived = true;
    releaseInFlight(entry);

    if (m_selectedUid == entry->uid && m_selectedChapterNum == entry->ch)
        reconcileCachedTools(entry, payload);

    if (m_activeRequestToken != entry->token) {
        if (payload.value(QStringLiteral("scope")).toString() == QLatin1String("chapter")
            && payload.value(QStringLiteral("question")).toString().trimmed().isEmpty()
            && (!payload.value(QStringLiteral("figure")).toMap().isEmpty()
                || payload.value(QStringLiteral("cached")).toBool())) {
            m_backend->showToast(QStringLiteral("「%1」已生成并缓存").arg(entry->label));
        }
        emit toolResultChanged();
        return;
    }

    m_toolRunning = false;
    m_toolTimer.stop();
    m_streamingText.clear();
    m_toolResult = payload;
    m_toolError.clear();
    emit toolResultChanged();
}

void ReadingController::handleAssistEvent(const std::shared_ptr<InFlightAssist> &entry, const QString &evName,
                                          const QVariantMap &payload) {
    if (evName == QLatin1String("delta")) {
        const QString chunk = payload.value(QStringLiteral("text")).toString();
        if (!chunk.isEmpty()) {
            entry->streamBuf += chunk;
            if (m_activeRequestToken == entry->token) {
                m_streamingText = entry->streamBuf;
                emit toolResultChanged();
            }
        }
        return;
    }
    if (evName == QLatin1String("diagram")) {
        entry->figure = payload.value(QStringLiteral("figure")).toMap();
        entry->diagramHtml = payload.value(QStringLiteral("html")).toString();
        if (m_activeRequestToken == entry->token) {
            if (!entry->figure.isEmpty())
                m_toolResult.insert(QStringLiteral("figure"), entry->figure);
            if (!entry->diagramHtml.isEmpty())
                m_toolResult.insert(QStringLiteral("diagram_html"), entry->diagramHtml);
            emit toolResultChanged();
        }
        return;
    }
    if (evName == QLatin1String("done")) {
        handleAssistDone(entry, payload);
        return;
    }
    if (evName == QLatin1String("error")) {
        const QString err = payload.value(QStringLiteral("error")).toString().trimmed();
        entry->doneReceived = true;
        releaseInFlight(entry);
        if (m_activeRequestToken == entry->token) {
            m_toolRunning = false;
            m_toolTimer.stop();
            m_toolError = err.isEmpty() ? QStringLiteral("伴读调用失败") : err;
            m_backend->showToast(m_toolError, true);
            emit toolResultChanged();
        }
        refreshCachedTools(entry->uid, entry->ch);
    }
}

void ReadingController::submitAssistRequest(const QString &uid, int ch, const QVariantMap &rawBody,
                                            const QString &rt, const QString &cleanKind, const QString &cleanKey,
                                            const QString &titleBase, const QString &scope,
                                            const QString &question, bool force) {
    const QString action = rawBody.value(QStringLiteral("action")).toString();
    const QString blueprint = rawBody.value(QStringLiteral("blueprint")).toString();
    const QString toolKey = (cleanKind == QLatin1String("diagram") || (action == QLatin1String("diagram") && !blueprint.isEmpty()))
                                ? (QStringLiteral("diagram:") + (blueprint.isEmpty() ? cleanKey : blueprint))
                                : (cleanKind == QLatin1String("selection")
                                       ? (QStringLiteral("selection:") + action)
                                       : (QStringLiteral("ext:") + action));
    const bool isChapterTool = (scope == QLatin1String("chapter")) && question.trimmed().isEmpty();
    const QString reqKey = isChapterTool ? (QStringLiteral("chapter:") + toolKey) : QStringLiteral("selection");
    const QString requestedCacheKey = postToolCacheKey(rt, cleanKind, cleanKey);

    // Reattach to existing in-flight chapter tool if not forcing regeneration.
    if (isChapterTool && !force && m_inFlight.contains(reqKey)) {
        const auto existing = m_inFlight.value(reqKey);
        if (existing && existing->uid == uid && existing->ch == ch) {
            openCompanionIfNeeded();
            m_activeRequestToken = existing->token;
            m_activeToolKey = existing->toolKey;
            m_activeToolLabel = existing->label;
            m_activeToolScope = scope;
            m_activeToolQuestion = question;
            m_toolRunning = true;
            m_toolError.clear();
            m_streamingText = existing->streamBuf;
            m_toolResult.clear();
            if (!existing->figure.isEmpty())
                m_toolResult.insert(QStringLiteral("figure"), existing->figure);
            if (!existing->diagramHtml.isEmpty())
                m_toolResult.insert(QStringLiteral("diagram_html"), existing->diagramHtml);
            m_toolElapsedSec = elapsedSince(existing->startedAtMs);
            if (!m_toolTimer.isActive())
                m_toolTimer.start();
            emit toolResultChanged();
            return;
        }
    }

    // Abort conflicting in-flight request.
    if (m_inFlight.contains(reqKey)) {
        const auto old = m_inFlight.take(reqKey);
        if (old && old->reply) {
            old->reply->abort();
            old->reply = nullptr;
        }
    }

    const int token = ++m_nextRequestToken;
    auto entry = std::make_shared<InFlightAssist>();
    entry->reqKey = reqKey;
    entry->toolKey = toolKey;
    entry->label = titleBase;
    entry->action = action;
    entry->blueprint = blueprint;
    entry->scope = scope;
    entry->question = question;
    entry->requestedCacheKey = requestedCacheKey;
    entry->uid = uid;
    entry->ch = ch;
    entry->token = token;
    entry->startedAtMs = QDateTime::currentMSecsSinceEpoch();
    m_inFlight.insert(reqKey, entry);

    openCompanionIfNeeded();
    m_activeRequestToken = token;
    m_toolRunning = true;
    m_pinning = false;
    m_activeToolKey = cleanKind == QLatin1String("diagram")
                          ? (QStringLiteral("diagram:") + cleanKey)
                          : (cleanKind == QLatin1String("selection")
                                 ? (QStringLiteral("selection:") + cleanKey)
                                 : (QStringLiteral("ext:") + cleanKey));
    m_activeToolLabel = titleBase;
    m_activeToolScope = scope;
    m_activeToolQuestion = question;
    m_toolError.clear();
    m_toolResult.clear();
    m_streamingText.clear();
    m_toolElapsedSec = 0;
    if (!m_toolTimer.isActive())
        m_toolTimer.start();
    emit toolResultChanged();

    QVariantMap body = rawBody;
    body.insert(QStringLiteral("stream"), true);
    body.insert(QStringLiteral("effort"), m_backend->readerEffort());
    const QString model = m_backend->readerModel().trimmed();
    if (!model.isEmpty())
        body.insert(QStringLiteral("model"), model);

    withBase([this, entry, body](const QString &base) {
        if (m_inFlight.value(entry->reqKey) != entry || m_selectedUid != entry->uid || m_selectedChapterNum != entry->ch)
            return;

        QNetworkRequest req = makeJsonPostRequest(base + QStringLiteral("/api/assist"), 180000, true);
        QNetworkReply *reply = m_backend->networkManager()->post(
            req, QJsonDocument::fromVariant(body).toJson(QJsonDocument::Compact));
        entry->reply = reply;

        connect(reply, &QNetworkReply::readyRead, this, [this, entry, reply] {
            if (entry->reply != reply || entry->doneReceived)
                return;
            const QString ctype = reply->header(QNetworkRequest::ContentTypeHeader).toString().toLower();
            if (!ctype.contains(QStringLiteral("text/event-stream")))
                return; // Wait for full JSON body on finished().
            if (reply->isOpen())
                entry->sseBuffer.append(reply->readAll());
            const QVariantList events = extractReadingSseEvents(entry->sseBuffer);
            for (const QVariant &ev : events) {
                const QVariantMap em = ev.toMap();
                handleAssistEvent(entry, em.value(QStringLiteral("event")).toString(),
                                  em.value(QStringLiteral("data")).toMap());
                if (entry->doneReceived)
                    break;
            }
        });

        connect(reply, &QNetworkReply::finished, this, [this, entry, reply] {
            const bool isCurrentReply = (entry->reply == reply);
            if (isCurrentReply)
                entry->reply = nullptr;
            const QNetworkReply::NetworkError netErr = reply->error();
            const QString errStr = reply->errorString();
            const QString ctype = reply->header(QNetworkRequest::ContentTypeHeader).toString().toLower();
            const QByteArray tail = reply->isOpen() ? reply->readAll() : QByteArray{};
            const int status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
            reply->deleteLater();

            if (!isCurrentReply || entry->doneReceived)
                return;
            if (netErr == QNetworkReply::OperationCanceledError) {
                releaseInFlight(entry);
                if (m_activeRequestToken == entry->token) {
                    m_toolRunning = false;
                    m_toolTimer.stop();
                    emit toolResultChanged();
                }
                return;
            }

            if (ctype.contains(QStringLiteral("text/event-stream"))) {
                entry->sseBuffer.append(tail);
                const QVariantList events = extractReadingSseEvents(entry->sseBuffer);
                for (const QVariant &ev : events) {
                    const QVariantMap em = ev.toMap();
                    handleAssistEvent(entry, em.value(QStringLiteral("event")).toString(),
                                      em.value(QStringLiteral("data")).toMap());
                    if (entry->doneReceived)
                        return;
                }
                releaseInFlight(entry);
                if (m_activeRequestToken == entry->token) {
                    m_toolRunning = false;
                    m_toolTimer.stop();
                    if (netErr != QNetworkReply::NoError || status >= 400) {
                        m_toolError = errStr.isEmpty() ? QStringLiteral("生成失败，请稍后重试") : errStr;
                        m_backend->showToast(m_toolError, true);
                    }
                    emit toolResultChanged();
                }
                refreshCachedTools(entry->uid, entry->ch);
                return;
            }

            // JSON fallback (backward compatible with JSON-only endpoints & unit tests)
            const QJsonDocument doc = QJsonDocument::fromJson(tail);
            const QVariantMap data = doc.isObject() ? doc.object().toVariantMap() : QVariantMap{};
            if (netErr != QNetworkReply::NoError || status >= 400) {
                releaseInFlight(entry);
                if (m_activeRequestToken == entry->token) {
                    m_toolRunning = false;
                    m_toolTimer.stop();
                    const QString msg = data.value(QStringLiteral("error")).toString().trimmed();
                    m_toolError = msg.isEmpty() ? (errStr.isEmpty() ? QStringLiteral("生成失败，请稍后重试") : errStr) : msg;
                    m_backend->showToast(m_toolError, true);
                    emit toolResultChanged();
                }
                return;
            }
            handleAssistDone(entry, data);
        });
    });
}

void ReadingController::runPostTool(const QString &kind, const QString &key, const QString &label, bool force) {
    if (m_selectedUid.isEmpty() || m_selectedChapterNum <= 0 || key.trimmed().isEmpty())
        return;
    const QString uid = m_selectedUid;
    const int ch = m_selectedChapterNum;
    const QString cleanKind = kind.trimmed();
    const QString cleanKey = key.trimmed();
    const QString rt = activeReadType();
    const QString subKind = m_effectiveProfile.value(QStringLiteral("sub_kind")).toString();
    const QString action = (cleanKind == QLatin1String("diagram")) ? QStringLiteral("diagram") : cleanKey;
    const QString blueprint = (cleanKind == QLatin1String("diagram")) ? cleanKey : QString();
    const QString titleBase = label.trimmed().isEmpty() ? cleanKey : label.trimmed();

    const QVariantMap body{
        {QStringLiteral("uid"), uid},
        {QStringLiteral("n"), ch},
        {QStringLiteral("action"), action},
        {QStringLiteral("blueprint"), blueprint},
        {QStringLiteral("scope"), QStringLiteral("chapter")},
        {QStringLiteral("read_type"), rt},
        {QStringLiteral("sub_kind"), subKind},
        {QStringLiteral("force"), force},
    };
    submitAssistRequest(uid, ch, body, rt, cleanKind, cleanKey, titleBase,
                        QStringLiteral("chapter"), {}, force);
}

void ReadingController::runSelectionAssist(const QString &action, const QString &label, const QStringList &blockIds,
                                           const QString &selectedText, const QString &question, bool force) {
    if (m_selectedUid.isEmpty() || m_selectedChapterNum <= 0)
        return;
    const QString cleanAction = action.trimmed();
    if (cleanAction.isEmpty())
        return;
    setSelection(blockIds, selectedText);
    const QString uid = m_selectedUid;
    const int ch = m_selectedChapterNum;
    const QString rt = activeReadType();
    const QString subKind = m_effectiveProfile.value(QStringLiteral("sub_kind")).toString();
    const QString cleanQ = question.trimmed();
    const QString titleBase = label.trimmed().isEmpty() ? cleanAction : label.trimmed();

    const QVariantMap body{
        {QStringLiteral("uid"), uid},
        {QStringLiteral("n"), ch},
        {QStringLiteral("action"), cleanAction},
        {QStringLiteral("blueprint"), QString()},
        {QStringLiteral("scope"), QStringLiteral("selection")},
        {QStringLiteral("block_ids"), m_activeSelectionBlockIds},
        {QStringLiteral("selected_text"), m_activeSelectionText},
        {QStringLiteral("question"), cleanQ},
        {QStringLiteral("read_type"), rt},
        {QStringLiteral("sub_kind"), subKind},
        {QStringLiteral("force"), force},
    };
    submitAssistRequest(uid, ch, body, rt, QStringLiteral("selection"), cleanAction, titleBase,
                        QStringLiteral("selection"), cleanQ, force);
}

void ReadingController::askCompanion(const QString &question, bool useSelection) {
    const QString q = question.trimmed();
    if (q.isEmpty() || m_selectedUid.isEmpty() || m_selectedChapterNum <= 0)
        return;
    if (useSelection && !m_activeSelectionBlockIds.isEmpty()) {
        runSelectionAssist(QStringLiteral("ask"), QStringLiteral("追问"), m_activeSelectionBlockIds,
                           m_activeSelectionText, q, false);
        return;
    }
    const QString uid = m_selectedUid;
    const int ch = m_selectedChapterNum;
    const QString rt = activeReadType();
    const QString subKind = m_effectiveProfile.value(QStringLiteral("sub_kind")).toString();

    const QVariantMap body{
        {QStringLiteral("uid"), uid},
        {QStringLiteral("n"), ch},
        {QStringLiteral("action"), QStringLiteral("ask")},
        {QStringLiteral("blueprint"), QString()},
        {QStringLiteral("scope"), QStringLiteral("chapter")},
        {QStringLiteral("question"), q},
        {QStringLiteral("read_type"), rt},
        {QStringLiteral("sub_kind"), subKind},
        {QStringLiteral("force"), false},
    };
    submitAssistRequest(uid, ch, body, rt, QStringLiteral("ext"), QStringLiteral("ask"),
                        QStringLiteral("全章追问"), QStringLiteral("chapter"), q, false);
}

void ReadingController::switchActiveToolToChapter() {
    if (m_selectedUid.isEmpty() || m_selectedChapterNum <= 0)
        return;
    QString action = m_toolResult.value(QStringLiteral("action")).toString().trimmed();
    if (action.isEmpty()) {
        const int idx = m_activeToolKey.indexOf(QLatin1Char(':'));
        action = idx >= 0 ? m_activeToolKey.mid(idx + 1) : m_activeToolKey;
    }
    if (action.isEmpty())
        return;
    const QString label = m_activeToolLabel.isEmpty() ? action : m_activeToolLabel;
    const QString q = m_activeToolQuestion;
    clearSelection();
    if (action == QLatin1String("ask") && !q.isEmpty()) {
        askCompanion(q, false);
        return;
    }
    const QString uid = m_selectedUid;
    const int ch = m_selectedChapterNum;
    const QString rt = activeReadType();
    const QString subKind = m_effectiveProfile.value(QStringLiteral("sub_kind")).toString();

    const QVariantMap body{
        {QStringLiteral("uid"), uid},
        {QStringLiteral("n"), ch},
        {QStringLiteral("action"), action},
        {QStringLiteral("blueprint"), QString()},
        {QStringLiteral("scope"), QStringLiteral("chapter")},
        {QStringLiteral("question"), q},
        {QStringLiteral("read_type"), rt},
        {QStringLiteral("sub_kind"), subKind},
        {QStringLiteral("force"), false},
    };
    submitAssistRequest(uid, ch, body, rt, QStringLiteral("ext"), action, label,
                        QStringLiteral("chapter"), q, false);
}

void ReadingController::pinCurrentResult() {
    if (!canPinResult() || m_pinning || m_selectedUid.isEmpty() || m_selectedChapterNum <= 0)
        return;
    const QString uid = m_selectedUid;
    const int ch = m_selectedChapterNum;
    const QVariantMap fig = m_toolResult.value(QStringLiteral("figure")).toMap();
    const QString rawTitle = fig.value(QStringLiteral("caption")).toString().trimmed();
    const bool isChapter = (m_toolResult.value(QStringLiteral("scope")).toString() == QLatin1String("chapter"))
                           || (m_activeToolScope == QLatin1String("chapter"));
    QString title = rawTitle;
    if (isChapter && !rawTitle.isEmpty() && !rawTitle.startsWith(QStringLiteral("全章")))
        title = QStringLiteral("全章 · ") + rawTitle;

    QStringList pinBlocks;
    for (const QVariant &bv : m_toolResult.value(QStringLiteral("block_ids")).toList()) {
        const QString s = bv.toString().trimmed();
        if (!s.isEmpty() && !pinBlocks.contains(s))
            pinBlocks.append(s);
    }
    if (pinBlocks.isEmpty()) {
        if (isChapter)
            pinBlocks.append(firstValidAnchorForResult(m_toolResult, m_chapterBlocks));
        else
            pinBlocks = m_activeSelectionBlockIds;
    }
    if (pinBlocks.isEmpty())
        pinBlocks.append(firstValidAnchorForResult(m_toolResult, m_chapterBlocks));

    const QString action = m_toolResult.value(QStringLiteral("action")).toString().trimmed().isEmpty()
                               ? QStringLiteral("explain")
                               : m_toolResult.value(QStringLiteral("action")).toString().trimmed();
    const QString selectedText = m_toolResult.value(QStringLiteral("selected_text")).toString().trimmed().isEmpty()
                                     ? (isChapter ? QStringLiteral("全章范围生成") : m_activeSelectionText)
                                     : m_toolResult.value(QStringLiteral("selected_text")).toString().trimmed();
    const QString question = m_toolResult.value(QStringLiteral("question")).toString().trimmed().isEmpty()
                                 ? m_activeToolQuestion
                                 : m_toolResult.value(QStringLiteral("question")).toString().trimmed();

    QVariantMap payload{
        {QStringLiteral("uid"), uid},
        {QStringLiteral("n"), ch},
        {QStringLiteral("action"), action},
        {QStringLiteral("title"), title},
        {QStringLiteral("block_ids"), pinBlocks},
        {QStringLiteral("selected_text"), selectedText},
        {QStringLiteral("question"), question},
        {QStringLiteral("content"), m_toolResult.value(QStringLiteral("content")).toString()},
        {QStringLiteral("diagram_html"), m_toolResult.value(QStringLiteral("diagram_html")).toString()},
        {QStringLiteral("figure"), fig.isEmpty() ? QVariant(QMetaType(QMetaType::Nullptr), nullptr) : QVariant(fig)},
    };

    m_pinning = true;
    emit toolResultChanged();
    withBase([this, uid, ch, payload, pinBlocks](const QString &base) {
        m_backend->httpJson(
            QStringLiteral("POST"), base + QStringLiteral("/api/assist/pin"), payload, 15000,
            [this, uid, ch, pinBlocks](bool ok, int, const QVariantMap &data) {
                if (m_selectedUid != uid || m_selectedChapterNum != ch)
                    return;
                m_pinning = false;
                if (!ok) {
                    const QString err = data.value(QStringLiteral("error")).toString();
                    m_backend->showToast(err.isEmpty() ? QStringLiteral("钉住失败，请稍后重试") : err, true);
                    emit toolResultChanged();
                    return;
                }
                m_assistNotes.append(data);
                QStringList savedIds;
                for (const QVariant &v : data.value(QStringLiteral("block_ids")).toList())
                    savedIds.append(v.toString());
                const QString anchor = !savedIds.isEmpty() ? savedIds.last() : (!pinBlocks.isEmpty() ? pinBlocks.last() : QString());
                m_backend->showToast(QStringLiteral("已钉住到正文旁"));
                emit assistNotesChanged();
                emit toolResultChanged();
                emit notePinned(data.value(QStringLiteral("id")).toString(), anchor);
            });
    });
}

void ReadingController::deleteAssistNote(const QString &noteId) {
    const QString cleanId = noteId.trimmed();
    if (cleanId.isEmpty() || m_selectedUid.isEmpty() || m_selectedChapterNum <= 0)
        return;
    const QString uid = m_selectedUid;
    const int ch = m_selectedChapterNum;
    withBase([this, uid, ch, cleanId](const QString &base) {
        const QString url = QStringLiteral("%1/api/assist/pin/%2/%3/%4")
                                .arg(base, QString::fromUtf8(QUrl::toPercentEncoding(uid)))
                                .arg(ch)
                                .arg(QString::fromUtf8(QUrl::toPercentEncoding(cleanId)));
        m_backend->httpJson(QStringLiteral("DELETE"), url, {}, 15000,
                            [this, uid, ch, cleanId](bool ok, int, const QVariantMap &data) {
                                if (m_selectedUid != uid || m_selectedChapterNum != ch)
                                    return;
                                if (!ok) {
                                    const QString err = data.value(QStringLiteral("error")).toString();
                                    m_backend->showToast(err.isEmpty() ? QStringLiteral("移除失败，请稍后重试") : err, true);
                                    return;
                                }
                                QVariantList kept;
                                for (const QVariant &nv : m_assistNotes) {
                                    if (nv.toMap().value(QStringLiteral("id")).toString() != cleanId)
                                        kept.append(nv);
                                }
                                m_assistNotes = kept;
                                m_backend->showToast(QStringLiteral("已移除旁批"));
                                emit assistNotesChanged();
                            });
    });
}

void ReadingController::generateCompanion(bool force) {
    if (m_selectedUid.isEmpty() || m_selectedChapterNum <= 0 || m_generatingCompanion)
        return;
    const QString uid = m_selectedUid;
    const int ch = m_selectedChapterNum;
    m_generatingCompanion = true;
    m_companionError.clear();
    m_companionStartedAtMs = QDateTime::currentMSecsSinceEpoch();
    m_companionElapsedSec = 0;
    m_companionTimer.start();
    emit chapterChanged();

    QVariantMap body{
        {QStringLiteral("read_type"), activeReadType()},
        {QStringLiteral("sub_kind"), m_effectiveProfile.value(QStringLiteral("sub_kind")).toString()},
        {QStringLiteral("force"), force},
        {QStringLiteral("effort"), m_backend->readerEffort()},
    };
    const QString model = m_backend->readerModel().trimmed();
    if (!model.isEmpty())
        body.insert(QStringLiteral("model"), model);

    withBase([this, uid, ch, body](const QString &base) {
        if (!m_generatingCompanion || m_selectedUid != uid || m_selectedChapterNum != ch)
            return;
        const QString url = QStringLiteral("%1/api/chapter-companion/%2/%3")
                                .arg(base, QString::fromUtf8(QUrl::toPercentEncoding(uid)))
                                .arg(ch);
        QNetworkReply *reply = m_backend->networkManager()->post(
            makeJsonPostRequest(url, 180000),
            QJsonDocument::fromVariant(body).toJson(QJsonDocument::Compact));
        m_companionReply = reply;

        connect(reply, &QNetworkReply::finished, this, [this, uid, ch, reply] {
            const bool active = (m_companionReply == reply);
            if (active)
                m_companionReply = nullptr;
            const QNetworkReply::NetworkError netErr = reply->error();
            const QString errStr = reply->errorString();
            const int status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
            const QByteArray raw = reply->isOpen() ? reply->readAll() : QByteArray{};
            reply->deleteLater();

            if (!active || m_selectedUid != uid || m_selectedChapterNum != ch)
                return;
            m_companionTimer.stop();
            m_generatingCompanion = false;
            m_companionStartedAtMs = 0;
            if (netErr == QNetworkReply::OperationCanceledError) {
                emit chapterChanged();
                return;
            }
            const QJsonDocument doc = QJsonDocument::fromJson(raw);
            const QVariantMap data = doc.isObject() ? doc.object().toVariantMap() : QVariantMap{};
            if (netErr != QNetworkReply::NoError || status >= 400) {
                const QString msg = data.value(QStringLiteral("error")).toString().trimmed();
                m_companionError = msg.isEmpty() ? (errStr.isEmpty() ? QStringLiteral("生成失败，请稍后重试") : errStr) : msg;
                m_backend->showToast(m_companionError, true);
            } else {
                QVariantMap cp = data.value(QStringLiteral("companion")).toMap();
                if (cp.isEmpty())
                    cp = data;
                m_companionDoc = cp;
                m_companionError.clear();
                rebuildChapterDerived();
                m_backend->showToast(data.value(QStringLiteral("cached")).toBool()
                                         ? QStringLiteral("已加载缓存的三态伴读")
                                         : QStringLiteral("三态伴读已生成"));
            }
            emit chapterChanged();
        });
    });
}

void ReadingController::cancelCompanion() {
    if (!m_generatingCompanion && !m_companionReply)
        return;
    m_companionTimer.stop();
    m_generatingCompanion = false;
    m_companionStartedAtMs = 0;
    m_companionElapsedSec = 0;
    m_companionError.clear();
    if (m_companionReply) {
        m_companionReply->abort();
        m_companionReply = nullptr;
    }
    m_backend->showToast(QStringLiteral("已取消生成三态伴读"));
    emit chapterChanged();
}

void ReadingController::generateChapterMap(bool force) {
    if (m_selectedUid.isEmpty() || m_selectedChapterNum <= 0 || m_mapLoading)
        return;
    const QString uid = m_selectedUid;
    const int ch = m_selectedChapterNum;
    m_mapLoading = true;
    m_mapError.clear();
    m_mapStartedAtMs = QDateTime::currentMSecsSinceEpoch();
    m_mapElapsedSec = 0;
    m_mapTimer.start();
    emit chapterChanged();

    QVariantMap body{
        {QStringLiteral("force"), force},
        {QStringLiteral("effort"), m_backend->readerEffort()},
    };
    const QString model = m_backend->readerModel().trimmed();
    if (!model.isEmpty())
        body.insert(QStringLiteral("model"), model);

    withBase([this, uid, ch, body](const QString &base) {
        if (!m_mapLoading || m_selectedUid != uid || m_selectedChapterNum != ch)
            return;
        const QString url = QStringLiteral("%1/api/chapter-map/%2/%3")
                                .arg(base, QString::fromUtf8(QUrl::toPercentEncoding(uid)))
                                .arg(ch);
        QNetworkReply *reply = m_backend->networkManager()->post(
            makeJsonPostRequest(url, 180000),
            QJsonDocument::fromVariant(body).toJson(QJsonDocument::Compact));
        m_mapReply = reply;

        connect(reply, &QNetworkReply::finished, this, [this, uid, ch, reply] {
            const bool active = (m_mapReply == reply);
            if (active)
                m_mapReply = nullptr;
            const QNetworkReply::NetworkError netErr = reply->error();
            const QString errStr = reply->errorString();
            const int status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
            const QByteArray raw = reply->isOpen() ? reply->readAll() : QByteArray{};
            reply->deleteLater();

            if (!active || m_selectedUid != uid || m_selectedChapterNum != ch)
                return;
            m_mapTimer.stop();
            m_mapLoading = false;
            m_mapStartedAtMs = 0;
            if (netErr == QNetworkReply::OperationCanceledError) {
                emit chapterChanged();
                return;
            }
            const QJsonDocument doc = QJsonDocument::fromJson(raw);
            const QVariantMap data = doc.isObject() ? doc.object().toVariantMap() : QVariantMap{};
            if (netErr != QNetworkReply::NoError || status >= 400) {
                const QString msg = data.value(QStringLiteral("error")).toString().trimmed();
                m_mapError = msg.isEmpty() ? (errStr.isEmpty() ? QStringLiteral("知识地图生成失败") : errStr) : msg;
                m_backend->showToast(m_mapError, true);
                emit chapterChanged();
                return;
            }

            m_chapterMap = data;
            m_chapterMapTerms = data.value(QStringLiteral("terms")).toList();
            m_mapError.clear();
            const bool supported = data.value(QStringLiteral("supported"), true).toBool();
            if (supported) {
                bool tocChanged = false;
                for (int i = 0; i < m_chapters.size(); ++i) {
                    QVariantMap entry = m_chapters.at(i).toMap();
                    if (entry.value(QStringLiteral("n")).toInt() == ch && !entry.value(QStringLiteral("has_map")).toBool()) {
                        entry.insert(QStringLiteral("has_map"), true);
                        m_chapters[i] = entry;
                        tocChanged = true;
                    }
                }
                if (tocChanged)
                    emit bookChanged();
            }
            rebuildChapterDerived();
            updateChapterUrl();
            if (!supported) {
                m_backend->showToast(data.value(QStringLiteral("reason")).toString().isEmpty()
                                         ? QStringLiteral("篇幅较短，建议直读原文")
                                         : data.value(QStringLiteral("reason")).toString());
            } else if (m_spineTab == QLatin1String("toc")) {
                m_backend->showToast(QStringLiteral("本章小节已就绪，点击左侧「本章小节」查看"));
            } else {
                m_backend->showToast(QStringLiteral("知识地图已就绪"));
            }
            emit chapterChanged();
        });
    });
}

void ReadingController::cancelChapterMap() {
    if (!m_mapLoading && !m_mapReply)
        return;
    m_mapTimer.stop();
    m_mapLoading = false;
    m_mapStartedAtMs = 0;
    m_mapElapsedSec = 0;
    m_mapError.clear();
    if (m_mapReply) {
        m_mapReply->abort();
        m_mapReply = nullptr;
    }
    m_backend->showToast(QStringLiteral("已取消生成知识地图"));
    emit chapterChanged();
}

QString ReadingController::zhHansStatus() const {
    if (m_zhHansRunning)
        return QStringLiteral("running");
    const QString st = m_zhHans.value(QStringLiteral("status")).toString().trimmed();
    return st.isEmpty() ? QStringLiteral("none") : st;
}

QString ReadingController::zhHansMethod() const {
    return m_zhHans.value(QStringLiteral("method")).toString().trimmed();
}

QString ReadingController::zhHansTitle() const {
    return m_zhHans.value(QStringLiteral("title")).toString().trimmed();
}

bool ReadingController::zhHansRunning() const {
    return m_zhHansRunning || m_zhHans.value(QStringLiteral("running")).toBool();
}

int ReadingController::zhHansDoneBlocks() const {
    if (m_zhHans.contains(QStringLiteral("done_blocks")))
        return m_zhHans.value(QStringLiteral("done_blocks")).toInt();
    return m_zhHans.value(QStringLiteral("blocks")).toMap().size();
}

int ReadingController::zhHansTotalBlocks() const {
    return m_zhHans.value(QStringLiteral("total_blocks")).toInt();
}

QString ReadingController::zhHansProgressText() const {
    if (m_zhHansRunning) {
        const int done = zhHansDoneBlocks();
        const int total = zhHansTotalBlocks();
        if (m_zhHansChunkTotal > 0 && total > 0) {
            return QStringLiteral("翻译中 %1/%2 批 · %3/%4 段")
                .arg(m_zhHansChunkDone)
                .arg(m_zhHansChunkTotal)
                .arg(done)
                .arg(total);
        }
        if (m_zhHansChunkTotal > 0)
            return QStringLiteral("翻译中 %1/%2 批").arg(m_zhHansChunkDone).arg(m_zhHansChunkTotal);
        if (total > 0)
            return QStringLiteral("翻译中 %1/%2 段").arg(done).arg(total);
        return QStringLiteral("正在准备翻译…");
    }
    if (m_zhHansBookRunning) {
        const int doneCh = m_zhHansBookStatus.value(QStringLiteral("done_chapters")).toInt();
        const int totalCh = m_zhHansBookStatus.value(QStringLiteral("total_chapters")).toInt();
        const int curCh = m_zhHansBookStatus.value(QStringLiteral("current_chapter")).toInt();
        const int curDone = m_zhHansBookStatus.value(QStringLiteral("current_done_blocks")).toInt();
        const int curTotal = m_zhHansBookStatus.value(QStringLiteral("current_total_blocks")).toInt();
        QString msg = totalCh > 0 ? QStringLiteral("全书翻译 %1/%2 章").arg(doneCh).arg(totalCh)
                                  : QStringLiteral("全书翻译中");
        if (curCh > 0)
            msg += QStringLiteral(" · 当前第 %1 章").arg(curCh);
        if (curTotal > 0)
            msg += QStringLiteral("（%1/%2 段）").arg(curDone).arg(curTotal);
        return msg;
    }
    return {};
}

QString ReadingController::zhViewMode() const {
    return m_backend ? m_backend->readerZhView() : QStringLiteral("zh");
}

bool ReadingController::hasUsableZhContent() const {
    if (!m_zhHans.value(QStringLiteral("blocks")).toMap().isEmpty())
        return true;
    const QString st = m_zhHans.value(QStringLiteral("status")).toString().trimmed();
    return st == QLatin1String("ready") || st == QLatin1String("partial");
}

QString ReadingController::effectiveZhViewMode() const {
    return hasUsableZhContent() ? zhViewMode() : QStringLiteral("orig");
}

void ReadingController::setZhViewMode(const QString &mode) {
    if (m_backend)
        m_backend->setReaderZhView(mode);
}

QVariantMap ReadingController::zhBlockFor(const QString &blockId) const {
    const QString id = blockId.trimmed();
    if (id.isEmpty())
        return {};
    return m_zhHans.value(QStringLiteral("blocks")).toMap().value(id).toMap();
}

bool ReadingController::hasZhBlock(const QString &blockId) const {
    const QVariantMap blk = zhBlockFor(blockId);
    if (blk.isEmpty())
        return false;
    const QString st = blk.value(QStringLiteral("status")).toString().trimmed();
    if (st == QLatin1String("refused") || st == QLatin1String("failed"))
        return false;
    if (!blk.value(QStringLiteral("text")).toString().isEmpty())
        return true;
    if (!blk.value(QStringLiteral("items")).toList().isEmpty())
        return true;
    return !blk.value(QStringLiteral("head")).toList().isEmpty()
           || !blk.value(QStringLiteral("rows")).toList().isEmpty();
}

void ReadingController::syncChapterZhHansSummaryToToc(int ch) {
    const QString st = zhHansStatus();
    const bool hasZh = hasUsableZhContent();
    const QString ztitle = zhHansTitle();
    bool changed = false;
    for (int i = 0; i < m_chapters.size(); ++i) {
        QVariantMap entry = m_chapters.at(i).toMap();
        if (entry.value(QStringLiteral("n")).toInt() == ch) {
            if (entry.value(QStringLiteral("has_zh_hans")).toBool() != hasZh) {
                entry.insert(QStringLiteral("has_zh_hans"), hasZh);
                changed = true;
            }
            if (entry.value(QStringLiteral("zh_hans_status")).toString() != st) {
                entry.insert(QStringLiteral("zh_hans_status"), st);
                changed = true;
            }
            if (!ztitle.isEmpty() && entry.value(QStringLiteral("zh_title")).toString() != ztitle) {
                entry.insert(QStringLiteral("zh_title"), ztitle);
                changed = true;
            }
            if (changed)
                m_chapters[i] = entry;
            break;
        }
    }
    if (changed)
        emit bookChanged();
}

void ReadingController::handleZhHansSseEvent(const QString &uid, int ch, const QString &evName,
                                             const QVariantMap &payload) {
    if (m_selectedUid != uid || m_selectedChapterNum != ch)
        return;

    if (evName == QLatin1String("start")) {
        const int tc = payload.contains(QStringLiteral("total_chunks"))
                           ? payload.value(QStringLiteral("total_chunks")).toInt()
                           : payload.value(QStringLiteral("total_batches")).toInt();
        if (tc > 0)
            m_zhHansChunkTotal = tc;
        if (payload.contains(QStringLiteral("total_blocks")))
            m_zhHans.insert(QStringLiteral("total_blocks"), payload.value(QStringLiteral("total_blocks")));
        m_zhHans.insert(QStringLiteral("status"), QStringLiteral("running"));
        m_zhHans.insert(QStringLiteral("running"), true);
        m_zhHans.insert(QStringLiteral("method"), QStringLiteral("llm"));
        emit zhHansChanged();
        return;
    }

    if (evName == QLatin1String("chunk_done")) {
        const int tc = payload.contains(QStringLiteral("total_chunks"))
                           ? payload.value(QStringLiteral("total_chunks")).toInt()
                           : payload.value(QStringLiteral("total_batches")).toInt();
        if (tc > 0)
            m_zhHansChunkTotal = tc;
        ++m_zhHansChunkCount;
        const bool hasIdx = payload.contains(QStringLiteral("chunk_index"))
                            || payload.contains(QStringLiteral("batch_index"));
        if (hasIdx) {
            const int ci = payload.contains(QStringLiteral("chunk_index"))
                               ? payload.value(QStringLiteral("chunk_index")).toInt()
                               : payload.value(QStringLiteral("batch_index")).toInt();
            if (ci == 0)
                m_zhHansSawZeroChunk = true;
            const int normalized = m_zhHansSawZeroChunk ? (ci + 1) : qMax(ci, m_zhHansChunkCount);
            m_zhHansChunkDone = m_zhHansChunkTotal > 0 ? qMin(m_zhHansChunkTotal, normalized) : normalized;
        } else {
            m_zhHansChunkDone = m_zhHansChunkTotal > 0 ? qMin(m_zhHansChunkTotal, m_zhHansChunkCount)
                                                       : m_zhHansChunkCount;
        }

        QVariantMap mergedBlocks = m_zhHans.value(QStringLiteral("blocks")).toMap();
        const QVariantMap deltaBlocks = payload.value(QStringLiteral("blocks")).toMap();
        for (auto it = deltaBlocks.constBegin(); it != deltaBlocks.constEnd(); ++it)
            mergedBlocks.insert(it.key(), it.value());
        m_zhHans.insert(QStringLiteral("blocks"), mergedBlocks);

        if (payload.contains(QStringLiteral("done_blocks")))
            m_zhHans.insert(QStringLiteral("done_blocks"), payload.value(QStringLiteral("done_blocks")));
        else
            m_zhHans.insert(QStringLiteral("done_blocks"), mergedBlocks.size());

        if (payload.contains(QStringLiteral("total_blocks")))
            m_zhHans.insert(QStringLiteral("total_blocks"), payload.value(QStringLiteral("total_blocks")));
        const QString title = payload.value(QStringLiteral("title")).toString().trimmed();
        if (!title.isEmpty())
            m_zhHans.insert(QStringLiteral("title"), title);
        if (payload.contains(QStringLiteral("refused_blocks")))
            m_zhHans.insert(QStringLiteral("refused_blocks"), payload.value(QStringLiteral("refused_blocks")));
        if (payload.contains(QStringLiteral("failed_blocks")))
            m_zhHans.insert(QStringLiteral("failed_blocks"), payload.value(QStringLiteral("failed_blocks")));
        m_zhHans.insert(QStringLiteral("running"), true);
        m_zhHans.insert(QStringLiteral("method"), QStringLiteral("llm"));
        emit zhHansChanged();
        emit zhViewModeChanged();
        return;
    }

    if (evName == QLatin1String("done")) {
        m_zhHansDoneReceived = true;
        m_zhHansRunning = false;
        m_zhHansError.clear();
        QVariantMap doc = payload.contains(QStringLiteral("zh_hans"))
                              ? payload.value(QStringLiteral("zh_hans")).toMap()
                              : payload;
        doc.insert(QStringLiteral("running"), false);
        if (!doc.contains(QStringLiteral("status")))
            doc.insert(QStringLiteral("status"), QStringLiteral("ready"));
        m_zhHans = doc;
        m_shelfDirty = true;
        m_catalogDirty = true;
        syncChapterZhHansSummaryToToc(ch);
        emit zhHansChanged();
        emit zhViewModeChanged();
        m_backend->showToast(QStringLiteral("本章简体翻译已完成"));
        return;
    }

    if (evName == QLatin1String("error")) {
        m_zhHansDoneReceived = true;
        m_zhHansRunning = false;
        const QString msg = payload.value(QStringLiteral("error")).toString().trimmed();
        m_zhHansError = msg.isEmpty() ? QStringLiteral("翻译失败，请稍后重试") : msg;
        m_zhHans.insert(QStringLiteral("running"), false);
        m_backend->showToast(m_zhHansError, true);
        emit zhHansChanged();
        emit zhViewModeChanged();
    }
}

void ReadingController::convertChapterZhHans(const QString &mode, bool force) {
    if (m_selectedUid.isEmpty() || m_selectedChapterNum <= 0)
        return;
    const QString m = mode.trimmed().toLower().isEmpty() ? QStringLiteral("auto") : mode.trimmed().toLower();
    if (m == QLatin1String("opencc") || (m == QLatin1String("auto") && m_chapterLanguage == QLatin1String("zh-Hant"))) {
        startBookZhHans(QStringLiteral("opencc"), force);
        return;
    }

    const QString uid = m_selectedUid;
    const int ch = m_selectedChapterNum;
    abortZhHansReply();

    m_zhHansRunning = true;
    m_zhHansError.clear();
    m_zhHansChunkDone = 0;
    m_zhHansChunkTotal = 0;
    m_zhHansChunkCount = 0;
    m_zhHansSawZeroChunk = false;
    m_zhHansDoneReceived = false;
    m_zhHansSseBuffer.clear();

    if (force) {
        m_zhHans = QVariantMap{
            {QStringLiteral("status"), QStringLiteral("running")},
            {QStringLiteral("method"), QStringLiteral("llm")},
            {QStringLiteral("running"), true},
            {QStringLiteral("blocks"), QVariantMap{}},
            {QStringLiteral("done_blocks"), 0},
        };
    } else {
        m_zhHans.insert(QStringLiteral("status"), QStringLiteral("running"));
        m_zhHans.insert(QStringLiteral("method"), QStringLiteral("llm"));
        m_zhHans.insert(QStringLiteral("running"), true);
    }
    emit zhHansChanged();
    emit zhViewModeChanged();

    QVariantMap body{
        {QStringLiteral("mode"), QStringLiteral("llm")},
        {QStringLiteral("force"), force},
        {QStringLiteral("stream"), true},
    };
    const QString model = m_backend->readerModel().trimmed();
    if (!model.isEmpty())
        body.insert(QStringLiteral("model"), model);

    withBase([this, uid, ch, body](const QString &base) {
        if (!m_zhHansRunning || m_selectedUid != uid || m_selectedChapterNum != ch)
            return;
        const QString url = QStringLiteral("%1/api/chapter/%2/%3/zh-hans")
                                .arg(base, QString::fromUtf8(QUrl::toPercentEncoding(uid)))
                                .arg(ch);
        QNetworkReply *reply = m_backend->networkManager()->post(
            makeJsonPostRequest(url, 300000, true),
            QJsonDocument::fromVariant(body).toJson(QJsonDocument::Compact));
        m_zhHansReply = reply;

        connect(reply, &QNetworkReply::readyRead, this, [this, uid, ch, reply] {
            if (m_zhHansReply != reply || m_zhHansDoneReceived || m_selectedUid != uid || m_selectedChapterNum != ch)
                return;
            const QString ctype = reply->header(QNetworkRequest::ContentTypeHeader).toString().toLower();
            if (!ctype.contains(QStringLiteral("text/event-stream")))
                return;
            if (reply->isOpen())
                m_zhHansSseBuffer.append(reply->readAll());
            const QVariantList events = extractReadingSseEvents(m_zhHansSseBuffer);
            for (const QVariant &ev : events) {
                const QVariantMap em = ev.toMap();
                handleZhHansSseEvent(uid, ch, em.value(QStringLiteral("event")).toString(),
                                     em.value(QStringLiteral("data")).toMap());
                if (m_zhHansDoneReceived)
                    break;
            }
        });

        connect(reply, &QNetworkReply::finished, this, [this, uid, ch, reply] {
            const bool active = (m_zhHansReply == reply);
            if (active)
                m_zhHansReply = nullptr;
            const QNetworkReply::NetworkError netErr = reply->error();
            const QString errStr = reply->errorString();
            const QString ctype = reply->header(QNetworkRequest::ContentTypeHeader).toString().toLower();
            const int status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
            const QByteArray tail = reply->isOpen() ? reply->readAll() : QByteArray{};
            reply->deleteLater();

            if (!active || m_selectedUid != uid || m_selectedChapterNum != ch || m_zhHansDoneReceived)
                return;

            if (netErr == QNetworkReply::OperationCanceledError) {
                m_zhHansRunning = false;
                m_zhHans.insert(QStringLiteral("running"), false);
                if (m_zhHans.value(QStringLiteral("status")).toString() == QLatin1String("running")) {
                    m_zhHans.insert(QStringLiteral("status"),
                                    m_zhHans.value(QStringLiteral("blocks")).toMap().isEmpty()
                                        ? QStringLiteral("none")
                                        : QStringLiteral("partial"));
                }
                emit zhHansChanged();
                emit zhViewModeChanged();
                return;
            }

            if (ctype.contains(QStringLiteral("text/event-stream"))) {
                m_zhHansSseBuffer.append(tail);
                const QVariantList events = extractReadingSseEvents(m_zhHansSseBuffer);
                for (const QVariant &ev : events) {
                    const QVariantMap em = ev.toMap();
                    handleZhHansSseEvent(uid, ch, em.value(QStringLiteral("event")).toString(),
                                         em.value(QStringLiteral("data")).toMap());
                    if (m_zhHansDoneReceived)
                        return;
                }
                m_zhHansRunning = false;
                m_zhHans.insert(QStringLiteral("running"), false);
                if (netErr != QNetworkReply::NoError || status >= 400) {
                    m_zhHansError = errStr.isEmpty() ? QStringLiteral("翻译失败，请稍后重试") : errStr;
                    m_backend->showToast(m_zhHansError, true);
                } else if (m_zhHans.value(QStringLiteral("status")).toString() == QLatin1String("running")) {
                    m_zhHans.insert(QStringLiteral("status"),
                                    m_zhHans.value(QStringLiteral("blocks")).toMap().isEmpty()
                                        ? QStringLiteral("none")
                                        : QStringLiteral("partial"));
                }
                emit zhHansChanged();
                emit zhViewModeChanged();
                return;
            }

            const QJsonDocument doc = QJsonDocument::fromJson(tail);
            const QVariantMap data = doc.isObject() ? doc.object().toVariantMap() : QVariantMap{};
            m_zhHansRunning = false;
            if (netErr != QNetworkReply::NoError || status >= 400) {
                const QString msg = data.value(QStringLiteral("error")).toString().trimmed();
                m_zhHansError = msg.isEmpty() ? (errStr.isEmpty() ? QStringLiteral("翻译失败，请稍后重试") : errStr) : msg;
                m_zhHans.insert(QStringLiteral("running"), false);
                if (m_zhHans.value(QStringLiteral("status")).toString() == QLatin1String("running")) {
                    m_zhHans.insert(QStringLiteral("status"),
                                    m_zhHans.value(QStringLiteral("blocks")).toMap().isEmpty()
                                        ? QStringLiteral("none")
                                        : QStringLiteral("partial"));
                }
                m_backend->showToast(m_zhHansError, true);
            } else {
                QVariantMap zhDoc = data.contains(QStringLiteral("zh_hans"))
                                        ? data.value(QStringLiteral("zh_hans")).toMap()
                                        : data;
                zhDoc.insert(QStringLiteral("running"), false);
                m_zhHans = zhDoc;
                m_zhHansError.clear();
                m_shelfDirty = true;
                m_catalogDirty = true;
                syncChapterZhHansSummaryToToc(ch);
            }
            emit zhHansChanged();
            emit zhViewModeChanged();
        });
    });
}

void ReadingController::cancelChapterZhHans() {
    if (m_selectedUid.isEmpty() || m_selectedChapterNum <= 0)
        return;
    const QString uid = m_selectedUid;
    const int ch = m_selectedChapterNum;
    abortZhHansReply();
    m_zhHans.insert(QStringLiteral("running"), false);
    if (m_zhHans.value(QStringLiteral("status")).toString() == QLatin1String("running")) {
        m_zhHans.insert(QStringLiteral("status"),
                        m_zhHans.value(QStringLiteral("blocks")).toMap().isEmpty()
                            ? QStringLiteral("none")
                            : QStringLiteral("partial"));
    }
    emit zhHansChanged();
    emit zhViewModeChanged();

    withBase([this, uid, ch](const QString &base) {
        const QString url = QStringLiteral("%1/api/chapter/%2/%3/zh-hans")
                                .arg(base, QString::fromUtf8(QUrl::toPercentEncoding(uid)))
                                .arg(ch);
        m_backend->httpJson(QStringLiteral("DELETE"), url, {}, 10000,
                            [this](bool ok, int, const QVariantMap &) {
                                if (ok)
                                    m_backend->showToast(QStringLiteral("已取消本章翻译"));
                            });
    });
}

void ReadingController::fetchBookZhHansEstimate() {
    if (m_selectedUid.isEmpty())
        return;
    const QString uid = m_selectedUid;
    m_zhHansEstimateLoading = true;
    emit zhHansEstimateChanged();

    withBase([this, uid](const QString &base) {
        const QString url = QStringLiteral("%1/api/book/%2/zh-hans/estimate")
                                .arg(base, QString::fromUtf8(QUrl::toPercentEncoding(uid)));
        m_backend->httpJson(QStringLiteral("GET"), url, {}, 15000,
                            [this, uid](bool ok, int, const QVariantMap &data) {
                                if (m_selectedUid != uid)
                                    return;
                                m_zhHansEstimateLoading = false;
                                if (!ok) {
                                    const QString msg = data.value(QStringLiteral("error")).toString().trimmed();
                                    m_backend->showToast(msg.isEmpty() ? QStringLiteral("预估翻译工作量失败") : msg, true);
                                    emit zhHansEstimateChanged();
                                    return;
                                }
                                m_zhHansEstimate = data;
                                emit zhHansEstimateChanged();
                                emit zhHansEstimateReady(data);
                            });
    });
}

void ReadingController::refreshBookMetaOnly(const QString &uid) {
    if (uid.isEmpty())
        return;
    withBase([this, uid](const QString &base) {
        const QString url = QStringLiteral("%1/api/book/%2").arg(base, QString::fromUtf8(QUrl::toPercentEncoding(uid)));
        m_backend->httpJson(QStringLiteral("GET"), url, {}, 20000,
                            [this, uid](bool ok, int, const QVariantMap &data) {
                                if (!ok || m_selectedUid != uid)
                                    return;
                                m_currentBook = data.value(QStringLiteral("book")).toMap();
                                m_chapters = data.value(QStringLiteral("chapters")).toList();
                                emit bookChanged();
                            });
    });
}

void ReadingController::startBookZhHans(const QString &mode, bool force) {
    if (m_selectedUid.isEmpty())
        return;
    const QString uid = m_selectedUid;
    const QString m = mode.trimmed().toLower().isEmpty() ? QStringLiteral("auto") : mode.trimmed().toLower();
    QVariantMap body{
        {QStringLiteral("mode"), m},
        {QStringLiteral("force"), force},
    };
    const QString model = m_backend->readerModel().trimmed();
    if (!model.isEmpty())
        body.insert(QStringLiteral("model"), model);

    withBase([this, uid, m, body](const QString &base) {
        const QString url = QStringLiteral("%1/api/book/%2/zh-hans")
                                .arg(base, QString::fromUtf8(QUrl::toPercentEncoding(uid)));
        m_backend->httpJson(QStringLiteral("POST"), url, body, 180000,
                            [this, uid, m](bool ok, int status, const QVariantMap &data) {
                                if (m_selectedUid != uid)
                                    return;
                                if (!ok) {
                                    const QString msg = data.value(QStringLiteral("error")).toString().trimmed();
                                    m_backend->showToast(msg.isEmpty() ? QStringLiteral("全书简体转换失败") : msg, true);
                                    return;
                                }
                                m_shelfDirty = true;
                                m_catalogDirty = true;
                                m_zhHansBookStatus = data;
                                const bool isAsync = (status == 202 || data.value(QStringLiteral("async")).toBool());
                                if (isAsync) {
                                    m_zhHansBookRunning = true;
                                    if (!m_zhHansBookTimer.isActive())
                                        m_zhHansBookTimer.start();
                                    emit zhHansBookChanged();
                                    emit zhHansChanged();
                                    m_backend->showToast(QStringLiteral("已启动全书后台翻译"));
                                } else {
                                    m_zhHansBookRunning = false;
                                    m_zhHansBookTimer.stop();
                                    emit zhHansBookChanged();
                                    refreshBookMetaOnly(uid);
                                    if (m_selectedChapterNum > 0)
                                        fetchChapterMeta(uid, m_selectedChapterNum);
                                    m_backend->showToast(m == QLatin1String("opencc")
                                                             ? QStringLiteral("全书繁转简已完成")
                                                             : QStringLiteral("全书简体转换已完成"));
                                }
                            });
    });
}

void ReadingController::pollBookZhHansStatus() {
    if (m_selectedUid.isEmpty()) {
        m_zhHansBookTimer.stop();
        return;
    }
    const QString uid = m_selectedUid;
    withBase([this, uid](const QString &base) {
        const QString url = QStringLiteral("%1/api/book/%2/zh-hans/status")
                                .arg(base, QString::fromUtf8(QUrl::toPercentEncoding(uid)));
        m_backend->httpJson(QStringLiteral("GET"), url, {}, 10000,
                            [this, uid](bool ok, int, const QVariantMap &data) {
                                if (!ok || m_selectedUid != uid)
                                    return;
                                const int prevDone = m_zhHansBookStatus.value(QStringLiteral("done_chapters")).toInt();
                                const int newDone = data.value(QStringLiteral("done_chapters")).toInt();
                                const QString prevChSt = chapterStatusFromBookJob(m_zhHansBookStatus, m_selectedChapterNum);
                                const QString newChSt = chapterStatusFromBookJob(data, m_selectedChapterNum);
                                const bool wasRunning = m_zhHansBookRunning;

                                m_zhHansBookStatus = data;
                                const QString st = data.value(QStringLiteral("status")).toString().trimmed().toLower();
                                const bool running = (st == QLatin1String("running")
                                                      || st == QLatin1String("queued")
                                                      || st == QLatin1String("pending")
                                                      || data.value(QStringLiteral("running")).toBool());

                                const bool chNewlyReady = (newChSt != prevChSt
                                                           && (newChSt == QLatin1String("ready")
                                                               || newChSt == QLatin1String("partial")));
                                if (newDone != prevDone || chNewlyReady) {
                                    m_shelfDirty = true;
                                    m_catalogDirty = true;
                                    refreshBookMetaOnly(uid);
                                    if (m_selectedChapterNum > 0 && (chNewlyReady || !m_zhHansRunning))
                                        fetchChapterMeta(uid, m_selectedChapterNum);
                                }

                                if (running) {
                                    m_zhHansBookRunning = true;
                                    if (!m_zhHansBookTimer.isActive())
                                        m_zhHansBookTimer.start();
                                } else {
                                    m_zhHansBookRunning = false;
                                    m_zhHansBookTimer.stop();
                                    if (wasRunning) {
                                        m_shelfDirty = true;
                                        m_catalogDirty = true;
                                        refreshBookMetaOnly(uid);
                                        if (m_selectedChapterNum > 0 && !m_zhHansRunning)
                                            fetchChapterMeta(uid, m_selectedChapterNum);
                                    }
                                }
                                emit zhHansBookChanged();
                                emit zhHansChanged();
                            });
    });
}

void ReadingController::cancelBookZhHans() {
    if (m_selectedUid.isEmpty())
        return;
    const QString uid = m_selectedUid;
    m_zhHansBookTimer.stop();
    m_zhHansBookRunning = false;
    emit zhHansBookChanged();
    emit zhHansChanged();

    withBase([this, uid](const QString &base) {
        const QString url = QStringLiteral("%1/api/book/%2/zh-hans")
                                .arg(base, QString::fromUtf8(QUrl::toPercentEncoding(uid)));
        m_backend->httpJson(QStringLiteral("DELETE"), url, {}, 10000,
                            [this, uid](bool ok, int, const QVariantMap &) {
                                if (ok && m_selectedUid == uid)
                                    m_backend->showToast(QStringLiteral("已取消全书翻译"));
                            });
    });
}

void ReadingController::maybeConvertArrivalHl() {
    const bool dismissed = m_arrival.value(QStringLiteral("dismissed")).toBool();
    const QString hl = m_arrival.value(QStringLiteral("hl")).toString().trimmed();
    if (dismissed || hl.isEmpty() || m_chapterLanguage != QLatin1String("zh-Hant")) {
        if (m_arrivalHlReply) {
            QNetworkReply *r = m_arrivalHlReply;
            m_arrivalHlReply = nullptr;
            r->abort();
        }
        if (!m_arrivalHlZh.isEmpty() || !m_arrivalHlZhSource.isEmpty()) {
            m_arrivalHlZh.clear();
            m_arrivalHlZhSource.clear();
            emit arrivalHlZhChanged();
        }
        return;
    }
    if (m_arrivalHlZhSource == hl)
        return;

    if (m_arrivalHlReply) {
        QNetworkReply *r = m_arrivalHlReply;
        m_arrivalHlReply = nullptr;
        r->abort();
    }
    m_arrivalHlZhSource = hl;
    m_arrivalHlZh.clear();
    emit arrivalHlZhChanged();

    withBase([this, hl](const QString &base) {
        if (m_arrivalHlZhSource != hl)
            return;
        const QString url = base + QStringLiteral("/api/zh-hans/text");
        const QVariantMap body{{QStringLiteral("text"), hl}};
        QNetworkReply *reply = m_backend->networkManager()->post(
            makeJsonPostRequest(url, 10000),
            QJsonDocument::fromVariant(body).toJson(QJsonDocument::Compact));
        m_arrivalHlReply = reply;

        connect(reply, &QNetworkReply::finished, this, [this, hl, reply] {
            const bool active = (m_arrivalHlReply == reply);
            if (active)
                m_arrivalHlReply = nullptr;
            const QNetworkReply::NetworkError netErr = reply->error();
            const int status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
            const QByteArray raw = reply->isOpen() ? reply->readAll() : QByteArray{};
            reply->deleteLater();

            if (!active || netErr != QNetworkReply::NoError || status < 200 || status >= 300)
                return;
            if (m_arrivalHlZhSource != hl)
                return;
            const QJsonDocument doc = QJsonDocument::fromJson(raw);
            if (!doc.isObject())
                return;
            const QString converted = doc.object().value(QStringLiteral("text")).toString().trimmed();
            if (m_arrivalHlZh != converted) {
                m_arrivalHlZh = converted;
                emit arrivalHlZhChanged();
            }
        });
    });
}
