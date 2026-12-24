#include <QDir>
#include <QFile>
#include <QLocalServer>
#include <QLocalSocket>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QQmlError>
#include <QQuickStyle>
#include <QQuickWindow>
#include <QSignalSpy>
#include <QTemporaryDir>
#include <QTest>
#include <QUrl>

#include "backend.h"
#include "filepicker.h"
#include "opscontroller.h"
#include "readingcontroller.h"
#include "searchcontroller.h"
#include "theme.h"

class FakeFilePicker : public FilePicker {
    Q_OBJECT

public:
    explicit FakeFilePicker(QObject *parent = nullptr) : FilePicker(parent) {}
    void pickDirectory(const QString &, const QString &requestId) override {
        emit filesChosen(requestId, {nextPath});
    }
    void pickBooks(const QString &, const QStringList &, const QString &requestId) override {
        emit filesChosen(requestId, nextBooks);
    }
    QString nextPath;
    QStringList nextBooks;
};

class DesktopTests : public QObject {
    Q_OBJECT

private slots:
    void themeReadsOmarchyLightAndDark() {
        QTemporaryDir dir;
        QVERIFY(dir.isValid());
        QDir().mkpath(dir.path() + QStringLiteral("/theme"));
        QFile f(dir.path() + QStringLiteral("/theme/colors.toml"));
        QVERIFY(f.open(QIODevice::WriteOnly));
        f.write("mode = \"light\"\naccent = \"#1E5B47\"\nbg = \"#F4F2EC\"\nfg = '#1C1B18' # comment\ncolor1 = \"#C0272D\"\n");
        f.close();

        Theme t(dir.path(), nullptr, {}, {}, false);
        QCOMPARE(t.source(), QStringLiteral("omarchy"));
        QVERIFY(t.light());
        QCOMPARE(t.accent(), QColor("#1E5B47"));
        QCOMPARE(t.background(), QColor("#F4F2EC"));
        QCOMPARE(t.foreground(), QColor("#1C1B18"));
        QCOMPARE(t.danger(), QColor("#C0272D"));

        // Switch to dark theme and confirm webThemeJson updates.
        QVERIFY(f.open(QIODevice::WriteOnly | QIODevice::Truncate));
        f.write("accent = \"#7AA2F7\"\nbackground = \"#111216\"\nforeground = \"#E8E9EC\"\n");
        f.close();
        QTest::qWait(220);
        QVERIFY(!t.light());
        QCOMPARE(t.accent(), QColor("#7AA2F7"));
        QVERIFY(t.webThemeJson().contains(QStringLiteral("#7aa2f7")));
    }

    void themeFollowsFallbackWhenMissing() {
        QTemporaryDir dir;
        QVERIFY(dir.isValid());
        Theme t(dir.path() + QStringLiteral("/missing"), nullptr, {}, {}, false);
        QCOMPARE(t.source(), QStringLiteral("fallback"));
        QVERIFY(t.light());
        QVERIFY(t.accent().isValid());
        QVERIFY(t.surface().isValid());
    }

    void themeFollowsHyprlandRoundingEvent() {
        QTemporaryDir dir;
        QVERIFY(dir.isValid());
        const QString fakeHyprctl = dir.path() + QStringLiteral("/hyprctl");
        QFile script(fakeHyprctl);
        QVERIFY(script.open(QIODevice::WriteOnly));
        script.write("#!/bin/sh\necho '{\"int\": 10}'\n");
        script.close();
        QVERIFY(script.setPermissions(QFileDevice::ReadOwner | QFileDevice::WriteOwner | QFileDevice::ExeOwner));

        const QString sockPath = dir.path() + QStringLiteral("/events.sock");
        QLocalServer server;
        QVERIFY(server.listen(sockPath));

        Theme t(dir.path(), nullptr, fakeHyprctl, sockPath, false);
        QTRY_COMPARE_WITH_TIMEOUT(t.radius(), 10, 1500);
    }

    void backendPersistsConfigAndRejectsInvalidWorkspace() {
        QTemporaryDir dir;
        QVERIFY(dir.isValid());
        const QString cfgPath = dir.path() + QStringLiteral("/desktop.json");
        auto *picker = new FakeFilePicker();
        picker->nextPath = dir.path() + QStringLiteral("/ws");

        Backend b(cfgPath, picker);
        QVERIFY(b.needsWizard());
        b.setSidebarCollapsed(true);
        QVERIFY(b.sidebarCollapsed());

        Backend b2(cfgPath, new FakeFilePicker());
        QVERIFY(b2.sidebarCollapsed());

        QSignalSpy toastSpy(&b2, &Backend::toastRaised);
        b2.activateWorkspace(dir.path());
        QVERIFY(toastSpy.count() >= 1);
        QVERIFY(b2.needsWizard());
    }

    void opsPipelineBuilderMapsAllSixStages() {
        QVariantMap payload{
            {QStringLiteral("library"), QVariantMap{{QStringLiteral("ok"), true}, {QStringLiteral("books"), 100}, {QStringLiteral("readable"), 92}, {QStringLiteral("chapters"), 5000}}},
            {QStringLiteral("inbox"), QVariantMap{{QStringLiteral("files"), 2}}},
            {QStringLiteral("ledger"), QVariantMap{{QStringLiteral("rows"), 100}, {QStringLiteral("stale"), false}}},
            {QStringLiteral("views"), QVariantMap{{QStringLiteral("ok"), true}, {QStringLiteral("awards"), 12}, {QStringLiteral("broken"), 0}}},
            {QStringLiteral("convertible"), 5},
            {QStringLiteral("index"), QVariantMap{{QStringLiteral("ok"), true}, {QStringLiteral("chapters"), 4800}, {QStringLiteral("lag_books"), 1}}},
            {QStringLiteral("audit"), QVariantMap{{QStringLiteral("ran"), true}, {QStringLiteral("stale"), false}, {QStringLiteral("fail"), 0}, {QStringLiteral("warn"), 3}}},
        };
        const QVariantMap built = OpsController::buildPipelineFromStatus(payload);
        const QVariantList stages = built.value(QStringLiteral("stages")).toList();
        QCOMPARE(stages.size(), 6);
        QCOMPARE(stages.at(0).toMap().value(QStringLiteral("key")).toString(), QStringLiteral("inbox"));
        QCOMPARE(stages.at(0).toMap().value(QStringLiteral("state")).toString(), QStringLiteral("warn"));
        QCOMPARE(stages.at(1).toMap().value(QStringLiteral("state")).toString(), QStringLiteral("ok"));
        QCOMPARE(stages.at(4).toMap().value(QStringLiteral("unit")).toString(), QStringLiteral("本落后"));
        QCOMPARE(built.value(QStringLiteral("metrics")).toMap().value(QStringLiteral("readyPctText")).toString(),
                 QStringLiteral("92.0%"));
    }

    void opsPipelineBuilderReadsTopLevelStatusSchema() {
        QVariantMap payload{
            {QStringLiteral("ok"), true},
            {QStringLiteral("status"),
             QVariantMap{
                 {QStringLiteral("books"), 1903},
                 {QStringLiteral("books_readable"), 1807},
                 {QStringLiteral("stats_chapters"), 107727},
                 {QStringLiteral("library"), QVariantMap{{QStringLiteral("ok"), true}, {QStringLiteral("db"), QStringLiteral("/x/library.db")}}},
                 {QStringLiteral("inbox"), QVariantMap{{QStringLiteral("files"), 0}}},
                 {QStringLiteral("ledger"), QVariantMap{{QStringLiteral("rows"), 1903}, {QStringLiteral("stale"), false}}},
                 {QStringLiteral("views"), QVariantMap{{QStringLiteral("ok"), true}, {QStringLiteral("awards"), 1006}, {QStringLiteral("broken"), 0}}},
                 {QStringLiteral("convertible"), 41},
                 {QStringLiteral("archive"), QVariantMap{{QStringLiteral("books"), 54}, {QStringLiteral("gallery"), 30}, {QStringLiteral("ja"), 24}}},
                 {QStringLiteral("index"), QVariantMap{{QStringLiteral("ok"), true}, {QStringLiteral("chapters"), 107727}, {QStringLiteral("lag_books"), 0}}},
                 {QStringLiteral("audit"), QVariantMap{{QStringLiteral("ran"), true}, {QStringLiteral("stale"), false}, {QStringLiteral("fail"), 0}, {QStringLiteral("warn"), 1}}},
             }},
        };
        const QVariantMap built = OpsController::buildPipelineFromStatus(payload);
        const QVariantMap metrics = built.value(QStringLiteral("metrics")).toMap();
        QCOMPARE(metrics.value(QStringLiteral("books")).toInt(), 1903);
        QCOMPARE(metrics.value(QStringLiteral("readable")).toInt(), 1807);
        QCOMPARE(metrics.value(QStringLiteral("chapters")).toInt(), 107727);
        QCOMPARE(metrics.value(QStringLiteral("readyPctText")).toString(), QStringLiteral("95.0%"));
        QVERIFY(metrics.value(QStringLiteral("libKnown")).toBool());

        const QVariantList stages = built.value(QStringLiteral("stages")).toList();
        const QVariantMap ledgerStage = stages.at(1).toMap();
        QCOMPARE(ledgerStage.value(QStringLiteral("state")).toString(), QStringLiteral("ok"));
        QCOMPARE(ledgerStage.value(QStringLiteral("metric")).toString(), QStringLiteral("1903"));
        QCOMPARE(ledgerStage.value(QStringLiteral("unit")).toString(), QStringLiteral("本"));
    }

    void searchSseParserHandlesIncrementalFrames() {
        QByteArray buf = "event: stage\ndata: {\"message\":\"检索中\"}\n\ndata: {\"type\":\"answer_delta\",\"text\":\"阿Q\"}\n\ndata: {\"type\":\"answer_delta\",\"text\":\"在未庄";
        const QVariantList first = SearchController::extractSseEvents(buf);
        QCOMPARE(first.size(), 2);
        QCOMPARE(first.at(0).toMap().value(QStringLiteral("type")).toString(), QStringLiteral("stage"));
        QCOMPARE(first.at(1).toMap().value(QStringLiteral("text")).toString(), QStringLiteral("阿Q"));

        buf.append("\"}\n\n");
        const QVariantList second = SearchController::extractSseEvents(buf);
        QCOMPARE(second.size(), 1);
        QCOMPARE(second.at(0).toMap().value(QStringLiteral("text")).toString(), QStringLiteral("在未庄"));
        QVERIFY(buf.isEmpty());
    }

    void searchControllerHandlesRealRunCardsAndDoneSchemas() {
        const QVariantMap runResp{
            {QStringLiteral("question"), QStringLiteral("介绍下黑洞")},
            {QStringLiteral("session_id"), QStringLiteral("2bd74cf7942f")},
            {QStringLiteral("turn"), 1},
            {QStringLiteral("session"),
             QVariantMap{{QStringLiteral("id"), QStringLiteral("2bd74cf7942f")},
                         {QStringLiteral("turns"), QVariantList{QVariantMap{{QStringLiteral("n"), 1}, {QStringLiteral("question"), QStringLiteral("介绍下黑洞")}}}}}},
            {QStringLiteral("result"),
             QVariantMap{{QStringLiteral("book"), QStringLiteral("B0210")},
                         {QStringLiteral("path"), QStringLiteral("books/B0210/md/23_名词.md")},
                         {QStringLiteral("line"), 72}}},
            {QStringLiteral("cards"),
             QVariantMap{{QStringLiteral("trigger"), true},
                         {QStringLiteral("cards"), QVariantList{QVariantMap{{QStringLiteral("uid"), QStringLiteral("B0210")}, {QStringLiteral("title"), QStringLiteral("黑洞与时间弯曲")}}}}}},
        };
        const QVariantMap turn = SearchController::buildTurnFromRunResponse(runResp);
        QCOMPARE(turn.value(QStringLiteral("n")).toInt(), 1);
        QVERIFY(!turn.value(QStringLiteral("trace")).toMap().value(QStringLiteral("result")).toMap().value(QStringLiteral("path")).toString().isEmpty());
        QVERIFY(!turn.value(QStringLiteral("trace")).toMap().contains(QStringLiteral("session")));

        const QVariantList cards = SearchController::extractCardsFromTurn(turn);
        QCOMPARE(cards.size(), 1);
        QCOMPARE(cards.first().toMap().value(QStringLiteral("title")).toString(), QStringLiteral("黑洞与时间弯曲"));

        const QVariantMap doneEv{
            {QStringLiteral("type"), QStringLiteral("done")},
            {QStringLiteral("data"),
             QVariantMap{{QStringLiteral("ok"), true},
                         {QStringLiteral("answer"), QStringLiteral("黑洞是引力极强的天体。")},
                         {QStringLiteral("citations"), QVariantList{QVariantMap{{QStringLiteral("book"), QStringLiteral("B0210")}}}}}},
        };
        const QVariantMap ans = SearchController::extractAnswerFromDoneEvent(doneEv);
        QCOMPARE(ans.value(QStringLiteral("answer")).toString(), QStringLiteral("黑洞是引力极强的天体。"));
        QCOMPARE(ans.value(QStringLiteral("citations")).toList().size(), 1);
    }

    void searchBookChoicesAndRelatedCandidates() {
        // focus exact 常只有 book/title 无 path：落点借同书 result
        const QVariantMap trace{
            {QStringLiteral("focus"),
             QVariantMap{{QStringLiteral("book"), QStringLiteral("B1")},
                         {QStringLiteral("title"), QStringLiteral("书一")},
                         {QStringLiteral("status"), QStringLiteral("exact")}}},
            {QStringLiteral("result"),
             QVariantMap{{QStringLiteral("book"), QStringLiteral("B1")},
                         {QStringLiteral("uid"), QStringLiteral("B1")},
                         {QStringLiteral("path"), QStringLiteral("books/B1/md/01_a.md")},
                         {QStringLiteral("line"), 15},
                         {QStringLiteral("book_title"), QStringLiteral("书一")}}},
            {QStringLiteral("plan"),
             QVariantMap{{QStringLiteral("ranking"),
                          QVariantList{
                              QVariantMap{{QStringLiteral("uid"), QStringLiteral("B1")},
                                          {QStringLiteral("title"), QStringLiteral("书一")},
                                          {QStringLiteral("best_path"), QStringLiteral("books/B1/md/01_a.md")},
                                          {QStringLiteral("best_line"), 15},
                                          {QStringLiteral("relevance"), 0.9}},
                              QVariantMap{{QStringLiteral("uid"), QStringLiteral("B2")},
                                          {QStringLiteral("title"), QStringLiteral("书二")},
                                          {QStringLiteral("best_path"), QStringLiteral("books/B2/md/01_b.md")},
                                          {QStringLiteral("best_line"), 3},
                                          {QStringLiteral("relevance"), 0.7}}}}}},
            {QStringLiteral("cards"),
             QVariantMap{{QStringLiteral("cards"),
                          QVariantList{QVariantMap{{QStringLiteral("uid"), QStringLiteral("B3")},
                                                     {QStringLiteral("title"), QStringLiteral("书三")},
                                                     {QStringLiteral("path"), QStringLiteral("books/B3/md/01_c.md")},
                                                     {QStringLiteral("line"), 9}}}}}},
        };
        const QVariantList focusSrc = SearchController::sourcesFromFocus(trace);
        QCOMPARE(focusSrc.size(), 1);
        QCOMPARE(focusSrc.first().toMap().value(QStringLiteral("path")).toString(),
                 QStringLiteral("books/B1/md/01_a.md"));

        const QVariantList defaults = SearchController::defaultSourcesForTrace(trace);
        QCOMPARE(defaults.size(), 2);
        QCOMPARE(defaults.first().toMap().value(QStringLiteral("book")).toString(), QStringLiteral("B1"));
        QCOMPARE(defaults.at(1).toMap().value(QStringLiteral("book")).toString(), QStringLiteral("B2"));

        const QVariantMap turn = SearchController::normalizeTurnSources(
            QVariantMap{{QStringLiteral("question"), QStringLiteral("问")}, {QStringLiteral("trace"), trace}});
        const QVariantList choices = SearchController::bookChoicesForTurn(turn);
        QCOMPARE(choices.size(), 3);
        QCOMPARE(choices.at(0).toMap().value(QStringLiteral("role")).toString(), QStringLiteral("focus"));
        QVERIFY(choices.at(0).toMap().value(QStringLiteral("locked")).toBool());
        QVERIFY(choices.at(0).toMap().value(QStringLiteral("selected")).toBool());
        QCOMPARE(choices.at(2).toMap().value(QStringLiteral("source")).toMap().value(QStringLiteral("book")).toString(),
                 QStringLiteral("B3"));
        QVERIFY(!choices.at(2).toMap().value(QStringLiteral("selected")).toBool());
        QCOMPARE(SearchController::sourceKeyOf(choices.at(0).toMap().value(QStringLiteral("source")).toMap()),
                 QStringLiteral("books/B1/md/01_a.md|15"));

        // 已保存回答的真实书单优先于默认重算
        const QVariantMap savedTurn = SearchController::normalizeTurnSources(QVariantMap{
            {QStringLiteral("question"), QStringLiteral("问")},
            {QStringLiteral("trace"), trace},
            {QStringLiteral("answer"),
             QVariantMap{{QStringLiteral("mode"), QStringLiteral("multi")},
                         {QStringLiteral("sources"),
                          QVariantList{
                              QVariantMap{{QStringLiteral("book"), QStringLiteral("B9")},
                                          {QStringLiteral("title"), QStringLiteral("书九")},
                                          {QStringLiteral("path"), QStringLiteral("books/B9/md/01_z.md")},
                                          {QStringLiteral("line"), 5}}}}}},
        });
        const QVariantList savedSources = savedTurn.value(QStringLiteral("sources")).toList();
        QCOMPARE(savedSources.size(), 1);
        QCOMPARE(savedSources.first().toMap().value(QStringLiteral("book")).toString(), QStringLiteral("B9"));

        // 跨书相关：降序排列、selected 章节优先取 path/line/snippet、默认阈值选书
        QVariantMap relTrace;
        {
            const QVariantList ranking{
                QVariantMap{{QStringLiteral("uid"), QStringLiteral("B2")},
                            {QStringLiteral("title"), QStringLiteral("乙")},
                            {QStringLiteral("best_path"), QStringLiteral("books/B2/md/01_b.md")},
                            {QStringLiteral("best_line"), 7},
                            {QStringLiteral("relevance"), 0.5},
                            {QStringLiteral("score"), 10.0},
                            {QStringLiteral("best_text"), QStringLiteral("乙文摘")}},
                QVariantMap{{QStringLiteral("uid"), QStringLiteral("B1")},
                            {QStringLiteral("title"), QStringLiteral("甲")},
                            {QStringLiteral("best_path"), QStringLiteral("books/B1/md/01_a.md")},
                            {QStringLiteral("best_line"), 3},
                            {QStringLiteral("relevance"), 0.9},
                            {QStringLiteral("score"), 20.0}},
            };
            const QVariantMap sel0{{QStringLiteral("chapter_path"), QStringLiteral("books/B2/md/02_b2.md")},
                                   {QStringLiteral("chapter_title"), QStringLiteral("第二章")},
                                   {QStringLiteral("line"), 8},
                                   {QStringLiteral("snippet"), QStringLiteral("乙片段")}};
            const QVariantList chapters{
                QVariantMap{{QStringLiteral("book"), QStringLiteral("B2")},
                            {QStringLiteral("selected"), QVariantList{sel0}}},
            };
            const QVariantMap plan{{QStringLiteral("ranking"), ranking},
                                   {QStringLiteral("chapters"), chapters}};
            relTrace.insert(QStringLiteral("plan"), plan);
            relTrace.insert(QStringLiteral("related_search"),
                            QVariantMap{{QStringLiteral("active"), true},
                                        {QStringLiteral("threshold"), 0.45},
                                        {QStringLiteral("exclude_books"), QVariantList{QStringLiteral("B9")}}});
        }
        const QVariantList candidates = SearchController::relatedCandidatesForTrace(relTrace);
        QCOMPARE(candidates.size(), 2);
        QCOMPARE(candidates.at(0).toMap().value(QStringLiteral("book")).toString(), QStringLiteral("B1"));
        QCOMPARE(candidates.at(1).toMap().value(QStringLiteral("path")).toString(),
                 QStringLiteral("books/B2/md/02_b2.md"));
        QCOMPARE(candidates.at(1).toMap().value(QStringLiteral("line")).toInt(), 8);
        QCOMPARE(candidates.at(1).toMap().value(QStringLiteral("snippet")).toString(), QStringLiteral("乙片段"));

        const QVariantMap relTurn = SearchController::normalizeTurnSources(
            QVariantMap{{QStringLiteral("question"), QStringLiteral("引文")}, {QStringLiteral("trace"), relTrace}});
        QVERIFY(relTurn.value(QStringLiteral("relatedMode")).toBool());
        QVERIFY(qAbs(relTurn.value(QStringLiteral("relatedThreshold")).toDouble() - 0.45) < 1e-9);
        QCOMPARE(relTurn.value(QStringLiteral("relatedPicks")).toStringList(),
                 (QStringList{QStringLiteral("B1"), QStringLiteral("B2")}));
        QCOMPARE(relTurn.value(QStringLiteral("sources")).toList().size(), 2);
    }

    void readingControllerTogglesSwitches() {
        QTemporaryDir dir;
        QVERIFY(dir.isValid());
        Backend backend(dir.path() + QStringLiteral("/desktop.json"), new FakeFilePicker());
        ReadingController reading(&backend);
        QVERIFY(reading.toolEnabled(QStringLiteral("companion_before")));
        reading.toggleTool(QStringLiteral("companion_before"));
        QVERIFY(!reading.toolEnabled(QStringLiteral("companion_before")));
        reading.toggleTool(QStringLiteral("post_custom_tool"));
        QVERIFY(!reading.toolEnabled(QStringLiteral("post_custom_tool")));
    }

    void readingControllerBuildsCanonicalChapterUrl() {
        QCOMPARE(ReadingController::chapterUrlFor(QStringLiteral("http://127.0.0.1:8771"), QStringLiteral("B0001"), 1),
                 QStringLiteral("http://127.0.0.1:8771/chapter/B0001/01?desktop=1"));
        QCOMPARE(ReadingController::chapterUrlFor(QStringLiteral("http://127.0.0.1:8771/"), QStringLiteral("B0001"), 12),
                 QStringLiteral("http://127.0.0.1:8771/chapter/B0001/12?desktop=1"));
        QCOMPARE(ReadingController::chapterUrlFor(QStringLiteral("http://127.0.0.1:8771"), QStringLiteral("B0001"), 105),
                 QStringLiteral("http://127.0.0.1:8771/chapter/B0001/105?desktop=1"));
        QCOMPARE(ReadingController::chapterUrlFor(QStringLiteral("http://127.0.0.1:8771"), QStringLiteral("B0001"), 0),
                 QString());
        QCOMPARE(ReadingController::chapterUrlFor(QString(), QStringLiteral("B0001"), 1), QString());
    }

    void mainWindowLoadsWithoutQmlWarnings() {
        QTemporaryDir dir;
        QVERIFY(dir.isValid());
        QQuickStyle::setStyle(QStringLiteral("Material"));

        Theme theme(dir.path() + QStringLiteral("/no-omarchy"), nullptr, {}, {}, false);
        Backend backend(dir.path() + QStringLiteral("/desktop.json"), new FakeFilePicker());
        OpsController opsModel(&backend);
        ReadingController readingModel(&backend);
        SearchController searchModel(&backend);

        QStringList warnings;
        QQmlApplicationEngine engine;
        QObject::connect(&engine, &QQmlEngine::warnings, &engine, [&warnings](const QList<QQmlError> &errs) {
            for (const auto &err : errs)
                warnings.append(err.toString());
        });

        engine.rootContext()->setContextProperty(QStringLiteral("theme"), &theme);
        engine.rootContext()->setContextProperty(QStringLiteral("backend"), &backend);
        engine.rootContext()->setContextProperty(QStringLiteral("opsModel"), &opsModel);
        engine.rootContext()->setContextProperty(QStringLiteral("readingModel"), &readingModel);
        engine.rootContext()->setContextProperty(QStringLiteral("searchModel"), &searchModel);
        engine.load(QUrl(QStringLiteral("qrc:/Main.qml")));

        QVERIFY(!engine.rootObjects().isEmpty());
        auto *win = qobject_cast<QQuickWindow *>(engine.rootObjects().constFirst());
        QVERIFY(win != nullptr);

        // Exercise all 5 native top-level tabs and ops/reading sub-views.
        for (const QString &tab : {QStringLiteral("search"), QStringLiteral("reading"),
                                   QStringLiteral("daily"), QStringLiteral("ops"), QStringLiteral("home")}) {
            backend.switchTab(tab);
            QCOMPARE(backend.activeTab(), tab);
        }
        opsModel.setSubTab(QStringLiteral("ledger"));
        opsModel.setSubTab(QStringLiteral("jobs"));
        opsModel.setSubTab(QStringLiteral("maintain"));
        opsModel.setSubTab(QStringLiteral("inbox"));
        opsModel.setSubTab(QStringLiteral("overview"));
        readingModel.setViewMode(QStringLiteral("catalog"));
        readingModel.setViewMode(QStringLiteral("records"));
        readingModel.setViewMode(QStringLiteral("reader"));
        readingModel.setViewMode(QStringLiteral("shelf"));

        if (QObject *palette = win->findChild<QObject *>(QStringLiteral("commandPalette"))) {
            QMetaObject::invokeMethod(palette, "open");
            QMetaObject::invokeMethod(palette, "close");
        } else {
            QFAIL("commandPalette not found");
        }
        if (QObject *settings = win->findChild<QObject *>(QStringLiteral("settingsDialog"))) {
            QMetaObject::invokeMethod(settings, "open");
            QMetaObject::invokeMethod(settings, "close");
        } else {
            QFAIL("settingsDialog not found");
        }

        QVERIFY2(warnings.isEmpty(), qPrintable(warnings.join(QLatin1Char('\n'))));
    }
};

QTEST_MAIN(DesktopTests)
#include "desktop_tests.moc"
