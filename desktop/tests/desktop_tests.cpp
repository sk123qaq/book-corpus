#include <QCoreApplication>
#include <QDir>
#include <QFile>
#include <QLocalServer>
#include <QLocalSocket>
#include <QMouseEvent>
#include <QTcpServer>
#include <QTcpSocket>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QQmlApplicationEngine>
#include <QQmlComponent>
#include <QQmlContext>
#include <QQmlError>
#include <QQuickItem>
#include <QQuickStyle>
#include <QQuickWindow>
#include <QSignalSpy>
#include <QTemporaryDir>
#include <QTest>
#include <QUrl>

#include "backend.h"
#include "filepicker.h"
#include "multiblockselector.h"
#include "opscontroller.h"
#include "readingcontroller.h"
#include "searchcontroller.h"
#include "shelflistmodel.h"
#include "theme.h"
#include "wheelspeedfilter.h"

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

    void opsPartitionPendingBooksSplitsByFormat() {
        const QVariantList pending{
            QVariantMap{{QStringLiteral("uid"), QStringLiteral("B0001")}, {QStringLiteral("format"), QStringLiteral("epub")}},
            QVariantMap{{QStringLiteral("uid"), QStringLiteral("B0002")}, {QStringLiteral("format"), QStringLiteral("MOBI")}},
            QVariantMap{{QStringLiteral("uid"), QStringLiteral("B0003")}, {QStringLiteral("format"), QStringLiteral("txt")}},
            QVariantMap{{QStringLiteral("uid"), QStringLiteral("B0004")}, {QStringLiteral("format"), QStringLiteral("docx")}},
            QVariantMap{{QStringLiteral("uid"), QStringLiteral("B0005")}, {QStringLiteral("format"), QStringLiteral("pdf")}},
            QVariantMap{{QStringLiteral("uid"), QStringLiteral("B0006")}, {QStringLiteral("format"), QStringLiteral("djvu")}},
        };
        const QVariantMap parts = OpsController::partitionPendingBooks(pending);
        QCOMPARE(parts.value(QStringLiteral("ebooks")).toList().size(), 2);
        QCOMPARE(parts.value(QStringLiteral("docs")).toList().size(), 2);
        QCOMPARE(parts.value(QStringLiteral("pdfs")).toList().size(), 1);
        QCOMPARE(parts.value(QStringLiteral("manual")).toList().size(), 1);
    }

    void opsFilterPdfListSupportsArchiveTagsAndSort() {
        const QVariantList books{
            QVariantMap{{QStringLiteral("uid"), QStringLiteral("B0010")}, {QStringLiteral("title"), QStringLiteral("设定集")}, {QStringLiteral("disposition"), QStringLiteral("gallery")}, {QStringLiteral("progress"), QStringLiteral("deferred")}, {QStringLiteral("pages"), 120}},
            QVariantMap{{QStringLiteral("uid"), QStringLiteral("B0011")}, {QStringLiteral("title"), QStringLiteral("日文原版")}, {QStringLiteral("disposition"), QStringLiteral("ja")}, {QStringLiteral("progress"), QStringLiteral("deferred")}, {QStringLiteral("pages"), 200}},
            QVariantMap{{QStringLiteral("uid"), QStringLiteral("B0012")}, {QStringLiteral("title"), QStringLiteral("历史研究")}, {QStringLiteral("disposition"), QStringLiteral("convert")}, {QStringLiteral("progress"), QStringLiteral("todo")}, {QStringLiteral("pages"), 350}},
            QVariantMap{{QStringLiteral("uid"), QStringLiteral("B0013")}, {QStringLiteral("title"), QStringLiteral("未分诊PDF")}, {QStringLiteral("disposition"), QStringLiteral("untriaged")}, {QStringLiteral("progress"), QStringLiteral("todo")}, {QStringLiteral("pages"), 80}},
        };
        QCOMPARE(OpsController::filterPdfList(books, QStringLiteral("gallery"), QStringLiteral("all"), {}, QStringLiteral("pages")).size(), 1);
        QCOMPARE(OpsController::filterPdfList(books, QStringLiteral("ja"), QStringLiteral("all"), {}, QStringLiteral("pages")).size(), 1);
        const QVariantList allDesc = OpsController::filterPdfList(books, QStringLiteral("all"), QStringLiteral("all"), {}, QStringLiteral("pages"));
        QCOMPARE(allDesc.first().toMap().value(QStringLiteral("uid")).toString(), QStringLiteral("B0012"));
        const QVariantList allAsc = OpsController::filterPdfList(books, QStringLiteral("all"), QStringLiteral("all"), {}, QStringLiteral("pages-asc"));
        QCOMPARE(allAsc.first().toMap().value(QStringLiteral("uid")).toString(), QStringLiteral("B0013"));
        const QVariantList byUid = OpsController::filterPdfList(books, QStringLiteral("all"), QStringLiteral("deferred"), QStringLiteral("日文"), QStringLiteral("uid"));
        QCOMPARE(byUid.size(), 1);
        QCOMPARE(byUid.first().toMap().value(QStringLiteral("uid")).toString(), QStringLiteral("B0011"));
    }

    void opsOpenSectionResolvesWebAliases() {
        QTemporaryDir dir;
        QVERIFY(dir.isValid());
        Backend backend(dir.path() + QStringLiteral("/desktop.json"), new FakeFilePicker());
        OpsController ops(&backend);

        QCOMPARE(ops.subTab(), QStringLiteral("pipeline"));
        QVERIFY(!ops.pdfSectionExpanded());

        ops.openSection(QStringLiteral("inbox"));
        QCOMPARE(ops.subTab(), QStringLiteral("pipeline"));
        ops.openSection(QStringLiteral("overview"));
        QCOMPARE(ops.subTab(), QStringLiteral("pipeline"));
        ops.openSection(QStringLiteral("import"));
        QCOMPARE(ops.subTab(), QStringLiteral("pipeline"));
        ops.openSection(QStringLiteral("jobs"));
        QCOMPARE(ops.subTab(), QStringLiteral("logs"));
        ops.openSection(QStringLiteral("cold"));
        QCOMPARE(ops.subTab(), QStringLiteral("ledger"));
        QCOMPARE(ops.ledgerSubTab(), QStringLiteral("cold"));
        ops.openSection(QStringLiteral("retire"));
        QCOMPARE(ops.subTab(), QStringLiteral("ledger"));
        QCOMPARE(ops.ledgerSubTab(), QStringLiteral("retire"));
        ops.openSection(QStringLiteral("pdf-list"));
        QCOMPARE(ops.subTab(), QStringLiteral("pipeline"));
        QCOMPARE(ops.contentSubTab(), QStringLiteral("pdf"));
        QVERIFY(ops.pdfSectionExpanded());
        ops.openSection(QStringLiteral("docs"));
        QCOMPARE(ops.subTab(), QStringLiteral("pipeline"));
        QCOMPARE(ops.contentSubTab(), QStringLiteral("docs"));
        ops.openSection(QStringLiteral("manual"));
        QCOMPARE(ops.subTab(), QStringLiteral("pipeline"));
        QCOMPARE(ops.contentSubTab(), QStringLiteral("manual"));
        ops.openSection(QStringLiteral("split"));
        QCOMPARE(ops.subTab(), QStringLiteral("pipeline"));
        QCOMPARE(ops.contentSubTab(), QStringLiteral("split"));
        ops.openSection(QStringLiteral("mobile"));
        QCOMPARE(backend.activeTab(), QStringLiteral("mobile"));
        QCOMPARE(ops.subTab(), QStringLiteral("pipeline"));
    }

    void opsApplyImportDraftChainsSaveThenApply() {
        QTemporaryDir dir;
        QVERIFY(dir.isValid());
        QFile toml(dir.path() + QStringLiteral("/books.toml"));
        QVERIFY(toml.open(QIODevice::WriteOnly));
        toml.write("name = \"test\"\n");
        toml.close();

        QTcpServer srv;
        QVERIFY(srv.listen(QHostAddress::LocalHost, 0));
        const QString baseUrl = QStringLiteral("http://127.0.0.1:%1").arg(srv.serverPort());
        bool failPlan = false;
        int planCalls = 0;
        int applyCalls = 0;
        QString lastApplyPlanPath;

        QObject::connect(&srv, &QTcpServer::newConnection, &srv, [&]() {
            while (QTcpSocket *sock = srv.nextPendingConnection()) {
                auto buf = std::make_shared<QByteArray>();
                QObject::connect(sock, &QTcpSocket::readyRead, sock, [&, sock, buf]() {
                    buf->append(sock->readAll());
                    const int headerEnd = buf->indexOf("\r\n\r\n");
                    if (headerEnd < 0)
                        return;
                    const QByteArray head = buf->left(headerEnd);
                    int contentLen = 0;
                    for (const QByteArray &line : head.split('\n')) {
                        if (line.toLower().startsWith("content-length:"))
                            contentLen = line.mid(15).trimmed().toInt();
                    }
                    const QByteArray body = buf->mid(headerEnd + 4);
                    if (body.size() < contentLen)
                        return;
                    const QList<QByteArray> reqLine = head.split('\n').first().trimmed().split(' ');
                    const QByteArray path = reqLine.size() > 1 ? reqLine.at(1) : QByteArray("/");

                    int status = 200;
                    QByteArray respJson = R"({"ok":true})";
                    if (path == "/_desktop/ensure/ops") {
                        respJson = QJsonDocument(QJsonObject{{QStringLiteral("ok"), true},
                                                             {QStringLiteral("url"), baseUrl}})
                                       .toJson(QJsonDocument::Compact);
                    } else if (path == "/api/import/plan") {
                        ++planCalls;
                        if (failPlan) {
                            status = 400;
                            respJson = R"({"ok":false,"error":"草稿校验失败"})";
                        }
                    } else if (path == "/api/import/apply") {
                        ++applyCalls;
                        lastApplyPlanPath = QJsonDocument::fromJson(body)
                                                .object()
                                                .value(QStringLiteral("plan_path"))
                                                .toString();
                        respJson = R"({"ok":true,"job_id":"job_apply_1"})";
                    } else if (path.startsWith("/api/jobs")) {
                        respJson = R"({"ok":true,"jobs":[]})";
                    } else if (path == "/api/inbox" || path == "/api/import/latest" || path == "/api/pending") {
                        respJson = R"({"ok":true,"items":[],"ignored":[]})";
                    } else if (path == "/api/staged") {
                        respJson = R"({"ok":true,"split":[],"pdf":[]})";
                    } else if (path == "/api/pipeline/recent") {
                        respJson = R"({"ok":true,"items":[]})";
                    } else if (path == "/api/pdf/books") {
                        respJson = R"({"ok":true,"books":[],"counts":{},"today":{},"untriaged":{}})";
                    }

                    const QByteArray http = "HTTP/1.1 " + QByteArray::number(status)
                                            + (status == 200 ? " OK" : " Bad Request")
                                            + "\r\nContent-Type: application/json\r\nContent-Length: "
                                            + QByteArray::number(respJson.size())
                                            + "\r\nConnection: close\r\n\r\n" + respJson;
                    sock->write(http);
                    sock->flush();
                    sock->disconnectFromHost();
                });
            }
        });

        Backend backend(dir.path() + QStringLiteral("/desktop.json"), new FakeFilePicker());
        backend.m_currentWorkspace = dir.path();
        backend.m_controlUrl = baseUrl;
        backend.m_gatewayReady = true;

        OpsController ops(&backend);
        ops.m_pollTimer.setInterval(50);

        const QVariantList items{QVariantMap{{QStringLiteral("file"), QStringLiteral("a.epub")},
                                             {QStringLiteral("action"), QStringLiteral("add")}}};
        // Error on plan must stop before apply.
        failPlan = true;
        ops.applyImportDraft(QStringLiteral("scan_1"), items);
        QTRY_COMPARE_WITH_TIMEOUT(planCalls, 1, 2000);
        QTest::qWait(80);
        QCOMPARE(applyCalls, 0);
        QVERIFY(!ops.busy());

        // Success on plan immediately chains apply.
        failPlan = false;
        ops.applyImportDraft(QStringLiteral("scan_2"), items);
        QTRY_COMPARE_WITH_TIMEOUT(applyCalls, 1, 2000);
        QCOMPARE(planCalls, 2);
        QCOMPARE(lastApplyPlanPath, QStringLiteral("工作区/运维/jobs/scan_2/plan.json"));
        QTRY_COMPARE_WITH_TIMEOUT(ops.lastActionMessage(), QStringLiteral("已提交入库，正在自动处理…"), 2000);
        ops.m_pollTimer.stop();
    }

    void opsDropInboxAutoNavigatesAndScans() {
        QTemporaryDir dir;
        QVERIFY(dir.isValid());
        QFile toml(dir.path() + QStringLiteral("/books.toml"));
        QVERIFY(toml.open(QIODevice::WriteOnly));
        toml.write("name = \"test\"\n");
        toml.close();
        QFile sampleBook(dir.path() + QStringLiteral("/sample.epub"));
        QVERIFY(sampleBook.open(QIODevice::WriteOnly));
        sampleBook.write("epub");
        sampleBook.close();

        QTcpServer srv;
        QVERIFY(srv.listen(QHostAddress::LocalHost, 0));
        const QString baseUrl = QStringLiteral("http://127.0.0.1:%1").arg(srv.serverPort());
        int dropCalls = 0;
        int scanCalls = 0;

        QObject::connect(&srv, &QTcpServer::newConnection, &srv, [&]() {
            while (QTcpSocket *sock = srv.nextPendingConnection()) {
                auto buf = std::make_shared<QByteArray>();
                QObject::connect(sock, &QTcpSocket::readyRead, sock, [&, sock, buf]() {
                    buf->append(sock->readAll());
                    const int headerEnd = buf->indexOf("\r\n\r\n");
                    if (headerEnd < 0)
                        return;
                    const QByteArray head = buf->left(headerEnd);
                    int contentLen = 0;
                    for (const QByteArray &line : head.split('\n')) {
                        if (line.toLower().startsWith("content-length:"))
                            contentLen = line.mid(15).trimmed().toInt();
                    }
                    const QByteArray body = buf->mid(headerEnd + 4);
                    if (body.size() < contentLen)
                        return;
                    const QList<QByteArray> reqLine = head.split('\n').first().trimmed().split(' ');
                    const QByteArray path = reqLine.size() > 1 ? reqLine.at(1) : QByteArray("/");

                    QByteArray respJson = R"({"ok":true})";
                    if (path == "/_desktop/drop-inbox") {
                        ++dropCalls;
                        respJson = R"({"ok":true,"accepted":["sample.epub"],"rejected":[]})";
                    } else if (path == "/_desktop/ensure/ops") {
                        respJson = QJsonDocument(QJsonObject{{QStringLiteral("ok"), true},
                                                             {QStringLiteral("url"), baseUrl}})
                                       .toJson(QJsonDocument::Compact);
                    } else if (path == "/api/import/scan") {
                        ++scanCalls;
                        respJson = R"({"ok":true,"job_id":"scan_auto_1"})";
                    } else if (path == "/api/inbox" || path == "/api/import/latest") {
                        respJson = R"({"ok":true,"items":[],"ignored":[]})";
                    } else if (path.startsWith("/api/jobs")) {
                        respJson = R"({"ok":true,"jobs":[]})";
                    }
                    const QByteArray http = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: "
                                            + QByteArray::number(respJson.size())
                                            + "\r\nConnection: close\r\n\r\n" + respJson;
                    sock->write(http);
                    sock->flush();
                    sock->disconnectFromHost();
                });
            }
        });

        Backend backend(dir.path() + QStringLiteral("/desktop.json"), new FakeFilePicker());
        backend.m_currentWorkspace = dir.path();
        backend.m_controlUrl = baseUrl;
        backend.m_gatewayReady = true;
        OpsController ops(&backend);
        ops.m_pollTimer.setInterval(50);

        QSignalSpy importedSpy(&backend, &Backend::booksImportedToInbox);
        QSignalSpy toastSpy(&backend, &Backend::toastRaised);
        backend.importFiles({sampleBook.fileName()});

        QTRY_COMPARE_WITH_TIMEOUT(scanCalls, 1, 2000);
        QCOMPARE(dropCalls, 1);
        QCOMPARE(importedSpy.count(), 1);
        QCOMPARE(importedSpy.first().at(0).toInt(), 1);
        QCOMPARE(backend.activeTab(), QStringLiteral("ops"));
        QCOMPARE(ops.subTab(), QStringLiteral("pipeline"));
        bool sawAutoScanToast = false;
        for (const QList<QVariant> &args : toastSpy) {
            if (!args.isEmpty() && args.first().toString().contains(QStringLiteral("正在自动识别书名与分类"))) {
                sawAutoScanToast = true;
                break;
            }
        }
        QVERIFY(sawAutoScanToast);
        ops.m_pollTimer.stop();
    }

    void opsPollingRefreshesInboxAndNotifiesReadingShelf() {
        QTemporaryDir dir;
        QVERIFY(dir.isValid());
        QFile toml(dir.path() + QStringLiteral("/books.toml"));
        QVERIFY(toml.open(QIODevice::WriteOnly));
        toml.write("name = \"test\"\n");
        toml.close();

        QTcpServer srv;
        QVERIFY(srv.listen(QHostAddress::LocalHost, 0));
        const QString baseUrl = QStringLiteral("http://127.0.0.1:%1").arg(srv.serverPort());
        int inboxCalls = 0;
        int shelfCalls = 0;
        QString jobsState = QStringLiteral("running");
        bool includeSplitJob = false;

        QObject::connect(&srv, &QTcpServer::newConnection, &srv, [&]() {
            while (QTcpSocket *sock = srv.nextPendingConnection()) {
                QObject::connect(sock, &QTcpSocket::readyRead, sock, [&, sock]() {
                    const QByteArray raw = sock->readAll();
                    const int headerEnd = raw.indexOf("\r\n\r\n");
                    if (headerEnd < 0)
                        return;
                    const QList<QByteArray> reqLine = raw.left(headerEnd).split('\n').first().trimmed().split(' ');
                    const QByteArray path = reqLine.size() > 1 ? reqLine.at(1) : QByteArray("/");

                    QByteArray respJson = R"({"ok":true})";
                    if (path == "/_desktop/ensure/ops" || path == "/_desktop/ensure/reading") {
                        respJson = QJsonDocument(QJsonObject{{QStringLiteral("ok"), true},
                                                             {QStringLiteral("url"), baseUrl}})
                                       .toJson(QJsonDocument::Compact);
                    } else if (path.startsWith("/api/jobs")) {
                        QJsonArray jobs;
                        jobs.append(QJsonObject{{QStringLiteral("id"), QStringLiteral("j_scan")},
                                                {QStringLiteral("kind"), QStringLiteral("import.scan")},
                                                {QStringLiteral("state"), jobsState},
                                                {QStringLiteral("title"), QStringLiteral("扫描收件箱")}});
                        if (includeSplitJob) {
                            jobs.append(QJsonObject{{QStringLiteral("id"), QStringLiteral("j_split")},
                                                    {QStringLiteral("kind"), QStringLiteral("split.run")},
                                                    {QStringLiteral("state"), jobsState},
                                                    {QStringLiteral("title"), QStringLiteral("拆章 B0001")}});
                        }
                        respJson = QJsonDocument(QJsonObject{{QStringLiteral("ok"), true},
                                                             {QStringLiteral("jobs"), jobs}})
                                       .toJson(QJsonDocument::Compact);
                    } else if (path == "/api/inbox") {
                        ++inboxCalls;
                        respJson = R"({"ok":true,"items":[{"name":"a.epub"}],"ignored":[]})";
                    } else if (path == "/api/import/latest") {
                        respJson = R"({"ok":true})";
                    } else if (path == "/api/shelf") {
                        ++shelfCalls;
                        respJson = R"({"ok":true,"books":[{"uid":"B0001","title":"甲书"}],"stats":{},"recent":[]})";
                    } else if (path == "/api/staged") {
                        respJson = R"({"ok":true,"split":[],"pdf":[]})";
                    } else if (path == "/api/pipeline/recent") {
                        respJson = R"({"ok":true,"items":[]})";
                    } else if (path == "/api/pending") {
                        respJson = R"({"ok":true,"items":[]})";
                    } else if (path == "/api/pdf/books") {
                        respJson = R"({"ok":true,"books":[],"counts":{},"today":{},"untriaged":{}})";
                    } else if (path.startsWith("/api/status")) {
                        respJson = R"({"ok":true,"status":{"books":1,"books_readable":1,"stats_chapters":10,"library":{"ok":true},"inbox":{"files":0},"ledger":{"rows":1,"stale":false},"views":{"ok":true,"awards":0,"broken":0},"convertible":0,"index":{"ok":true,"chapters":10,"lag_books":0},"audit":{"ran":true,"stale":false,"fail":0,"warn":0}}})";
                    }
                    const QByteArray http = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: "
                                            + QByteArray::number(respJson.size())
                                            + "\r\nConnection: close\r\n\r\n" + respJson;
                    sock->write(http);
                    sock->flush();
                    sock->disconnectFromHost();
                });
            }
        });

        Backend backend(dir.path() + QStringLiteral("/desktop.json"), new FakeFilePicker());
        backend.m_currentWorkspace = dir.path();
        backend.m_controlUrl = baseUrl;
        backend.m_gatewayReady = true;

        ReadingController reading(&backend);
        reading.activate();
        QTRY_COMPARE_WITH_TIMEOUT(shelfCalls, 1, 2000);

        OpsController ops(&backend);
        ops.m_pollTimer.setInterval(40);
        QSignalSpy libChangedSpy(&backend, &Backend::libraryDataChanged);

        // Initial snapshot records j_scan running and starts poller.
        ops.refreshJobs();
        QTRY_VERIFY_WITH_TIMEOUT(ops.scanningInbox() && ops.activeJobCount() == 1, 2000);
        QCOMPARE(inboxCalls, 0);

        // j_scan finishes -> poller refreshes inbox.
        jobsState = QStringLiteral("succeeded");
        QTRY_VERIFY_WITH_TIMEOUT(inboxCalls >= 1 && !ops.scanningInbox() && ops.activeJobCount() == 0, 2000);

        // Start a split.run job then finish it -> emits libraryDataChanged, marks shelf dirty.
        includeSplitJob = true;
        jobsState = QStringLiteral("running");
        ops.refreshJobs();
        QTRY_VERIFY_WITH_TIMEOUT(ops.activeJobCount() == 2, 2000);

        jobsState = QStringLiteral("succeeded");
        ops.ensurePolling(1);
        QTRY_VERIFY_WITH_TIMEOUT(libChangedSpy.count() >= 1, 2000);

        // Because backend.activeTab() != "reading", shelf is marked dirty and refetched on next activate().
        QCOMPARE(shelfCalls, 1);
        reading.activate();
        QTRY_COMPARE_WITH_TIMEOUT(shelfCalls, 2, 2000);
        ops.m_pollTimer.stop();
    }

    void opsPipelineRecentStagedAndHelpers() {
        QCOMPARE(OpsController::computeActionNeededCount(
                     {QVariantMap{{QStringLiteral("uid"), QStringLiteral("B0001")}}},
                     {QVariantMap{{QStringLiteral("uid"), QStringLiteral("B0002")}}},
                     QVariantMap{{QStringLiteral("untriaged"), 3}},
                     {QVariantMap{{QStringLiteral("uid"), QStringLiteral("B0003")}},
                      QVariantMap{{QStringLiteral("uid"), QStringLiteral("B0004")}}}),
                 7);

        QTemporaryDir dir;
        QVERIFY(dir.isValid());
        QFile toml(dir.path() + QStringLiteral("/books.toml"));
        QVERIFY(toml.open(QIODevice::WriteOnly));
        toml.write("name = \"test\"\n");
        toml.close();

        QTcpServer srv;
        QVERIFY(srv.listen(QHostAddress::LocalHost, 0));
        const QString baseUrl = QStringLiteral("http://127.0.0.1:%1").arg(srv.serverPort());
        int settleCalls = 0;
        int pdfRunCalls = 0;
        QStringList lastPdfRunUids;
        QString confirmState = QStringLiteral("running");

        QObject::connect(&srv, &QTcpServer::newConnection, &srv, [&]() {
            while (QTcpSocket *sock = srv.nextPendingConnection()) {
                auto buf = std::make_shared<QByteArray>();
                QObject::connect(sock, &QTcpSocket::readyRead, sock, [&, sock, buf]() {
                    buf->append(sock->readAll());
                    const int headerEnd = buf->indexOf("\r\n\r\n");
                    if (headerEnd < 0)
                        return;
                    const QByteArray head = buf->left(headerEnd);
                    int contentLen = 0;
                    for (const QByteArray &line : head.split('\n')) {
                        if (line.toLower().startsWith("content-length:"))
                            contentLen = line.mid(15).trimmed().toInt();
                    }
                    const QByteArray body = buf->mid(headerEnd + 4);
                    if (body.size() < contentLen)
                        return;
                    const QList<QByteArray> reqLine = head.split('\n').first().trimmed().split(' ');
                    const QByteArray path = reqLine.size() > 1 ? reqLine.at(1) : QByteArray("/");

                    QByteArray respJson = R"({"ok":true})";
                    if (path == "/_desktop/ensure/ops") {
                        respJson = QJsonDocument(QJsonObject{{QStringLiteral("ok"), true},
                                                             {QStringLiteral("url"), baseUrl}})
                                       .toJson(QJsonDocument::Compact);
                    } else if (path == "/api/pipeline/recent") {
                        respJson = R"({"ok":true,"items":[{"uid":"B0001","title":"乡土中国","stage":"done"}]})";
                    } else if (path == "/api/staged") {
                        respJson = R"({"ok":true,"split":[{"uid":"B0002","title":"待放行书"}],"pdf":[{"uid":"B0003","title":"待放行PDF"}]})";
                    } else if (path == "/api/inbox") {
                        respJson = R"({"ok":true,"items":[],"ignored":[]})";
                    } else if (path == "/api/import/latest") {
                        respJson = R"({"ok":true})";
                    } else if (path == "/api/pending") {
                        respJson = R"({"ok":true,"items":[{"uid":"B0004","format":"djvu"}]})";
                    } else if (path == "/api/pdf/books") {
                        respJson = R"({"ok":true,"books":[],"counts":{"untriaged":2},"today":{},"untriaged":{}})";
                    } else if (path == "/api/pdf/queue") {
                        respJson = R"({"ok":true})";
                    } else if (path == "/api/ledger") {
                        respJson = R"({"ok":true,"ledger":[{"uid":"B0001","正式书名":"乡土中国","一级":"社会学","二级":"乡村"},{"uid":"B0002","正式书名":"万历十五年","一级":"历史","二级":"明史"}]})";
                    } else if (path == "/api/pdf/settle") {
                        ++settleCalls;
                        respJson = R"({"ok":true,"job_id":"j_confirm_1"})";
                    } else if (path == "/api/pdf/run") {
                        ++pdfRunCalls;
                        lastPdfRunUids.clear();
                        for (const QJsonValue &v :
                             QJsonDocument::fromJson(body).object().value(QStringLiteral("uids")).toArray()) {
                            lastPdfRunUids.append(v.toString());
                        }
                        respJson = R"({"ok":true,"job_id":"j_pdf_run_1"})";
                    } else if (path.startsWith("/api/jobs")) {
                        QJsonArray jobs;
                        if (settleCalls > 0) {
                            jobs.append(QJsonObject{{QStringLiteral("id"), QStringLiteral("j_confirm_1")},
                                                    {QStringLiteral("kind"), QStringLiteral("pdf.confirm")},
                                                    {QStringLiteral("state"), confirmState},
                                                    {QStringLiteral("title"), QStringLiteral("改处置 1 本")}});
                        }
                        respJson = QJsonDocument(QJsonObject{{QStringLiteral("ok"), true},
                                                             {QStringLiteral("jobs"), jobs}})
                                       .toJson(QJsonDocument::Compact);
                    }
                    const QByteArray http = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: "
                                            + QByteArray::number(respJson.size())
                                            + "\r\nConnection: close\r\n\r\n" + respJson;
                    sock->write(http);
                    sock->flush();
                    sock->disconnectFromHost();
                });
            }
        });

        Backend backend(dir.path() + QStringLiteral("/desktop.json"), new FakeFilePicker());
        backend.m_currentWorkspace = dir.path();
        backend.m_controlUrl = baseUrl;
        backend.m_gatewayReady = true;

        OpsController ops(&backend);
        ops.m_pollTimer.setInterval(40);
        ops.refreshPipeline();
        QTRY_VERIFY_WITH_TIMEOUT(ops.pipelineRecent().size() == 1 && ops.stagedSplit().size() == 1
                                     && ops.stagedPdf().size() == 1 && ops.actionNeededCount() == 5,
                                 2000);

        QCOMPARE(ops.apiFileUrl(QStringLiteral("工作区/a b.png")),
                 baseUrl + QStringLiteral("/api/file?path=")
                     + QString::fromUtf8(QUrl::toPercentEncoding(QStringLiteral("工作区/a b.png"))));

        ops.ensureLedgerLoaded();
        QTRY_COMPARE_WITH_TIMEOUT(ops.ledgerTotalCount(), 2, 2000);
        const QVariantList hits = ops.searchBooksForReplace(QStringLiteral("明史"));
        QCOMPARE(hits.size(), 1);
        QCOMPARE(hits.first().toMap().value(QStringLiteral("uid")).toString(), QStringLiteral("B0002"));
        QCOMPARE(hits.first().toMap().value(QStringLiteral("subject")).toString(), QStringLiteral("历史 / 明史"));

        ops.settleAndRunPdf(QStringLiteral("B0003"), QStringLiteral("OCR"));
        QTRY_COMPARE_WITH_TIMEOUT(settleCalls, 1, 2000);
        QTRY_VERIFY_WITH_TIMEOUT(ops.activeJobCount() == 1, 2000);
        QVERIFY(ops.activeJobSummary().contains(QStringLiteral("1 个任务运行中")));
        QCOMPARE(pdfRunCalls, 0);

        confirmState = QStringLiteral("succeeded");
        QTRY_COMPARE_WITH_TIMEOUT(pdfRunCalls, 1, 2000);
        QCOMPARE(lastPdfRunUids, QStringList{QStringLiteral("B0003")});
        ops.m_pollTimer.stop();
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
        QVERIFY(!reading.companionPanelOpen());
        reading.setCompanionPanelOpen(true);
        QVERIFY(reading.companionPanelOpen());
        QVERIFY(reading.toolEnabled(QStringLiteral("companion_before")));
        reading.toggleTool(QStringLiteral("companion_before"));
        QVERIFY(!reading.toolEnabled(QStringLiteral("companion_before")));
        reading.toggleTool(QStringLiteral("post_custom_tool"));
        QVERIFY(!reading.toolEnabled(QStringLiteral("post_custom_tool")));
    }

    void searchControllerMapsAllSixThinkingLevels() {
        for (const QString &lvl : {QStringLiteral("none"), QStringLiteral("low"), QStringLiteral("medium"),
                                   QStringLiteral("high"), QStringLiteral("xhigh"), QStringLiteral("max")}) {
            QCOMPARE(SearchController::normalizeThinkingLevel(lvl), lvl);
        }
        QCOMPARE(SearchController::normalizeThinkingLevel(QStringLiteral("off")), QStringLiteral("none"));
        QCOMPARE(SearchController::backendThinkingLevel(QStringLiteral("none")), QStringLiteral("off"));
        QCOMPARE(SearchController::backendThinkingLevel(QStringLiteral("xhigh")), QStringLiteral("xhigh"));
        QCOMPARE(SearchController::backendThinkingLevel(QStringLiteral("max")), QStringLiteral("max"));
        QCOMPARE(SearchController::normalizeThinkingLevel(QStringLiteral("bogus")), QStringLiteral("low"));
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

    void readingControllerPostToolCacheAndRun() {
        // Exact parity with web toolCacheKey(readType, action, blueprint)
        QCOMPARE(ReadingController::postToolCacheKey(QStringLiteral("history"), QStringLiteral("diagram"),
                                                     QStringLiteral("relations")),
                 QStringLiteral("history_diagram_relations"));
        QCOMPARE(ReadingController::postToolCacheKey(QStringLiteral("literature"), QStringLiteral("extension"),
                                                     QStringLiteral("imagery")),
                 QStringLiteral("literature_imagery_imagery"));
        QCOMPARE(ReadingController::postToolCacheKey(QString(), QStringLiteral("extension"),
                                                     QStringLiteral("timeline")),
                 QStringLiteral("social_timeline_timeline"));
        QCOMPARE(ReadingController::postToolCacheKey(QStringLiteral("  "), QStringLiteral("diagram"),
                                                     QStringLiteral("decision_tree")),
                 QStringLiteral("social_diagram_decision_tree"));

        QTemporaryDir dir;
        QVERIFY(dir.isValid());
        QFile toml(dir.path() + QStringLiteral("/books.toml"));
        QVERIFY(toml.open(QIODevice::WriteOnly));
        toml.write("name = \"test\"\n");
        toml.close();

        QTcpServer srv;
        QVERIFY(srv.listen(QHostAddress::LocalHost, 0));
        const QString baseUrl = QStringLiteral("http://127.0.0.1:%1").arg(srv.serverPort());
        int assistCalls = 0;
        QString lastAssistAction;
        QString lastAssistBlueprint;
        bool lastAssistForce = false;

        QObject::connect(&srv, &QTcpServer::newConnection, &srv, [&]() {
            while (QTcpSocket *sock = srv.nextPendingConnection()) {
                QObject::connect(sock, &QTcpSocket::readyRead, sock, [&, sock]() {
                    const QByteArray raw = sock->readAll();
                    const int headerEnd = raw.indexOf("\r\n\r\n");
                    if (headerEnd < 0)
                        return;
                    const QByteArray head = raw.left(headerEnd);
                    const QByteArray body = raw.mid(headerEnd + 4);
                    const QList<QByteArray> lines = head.split('\n');
                    const QList<QByteArray> reqLine = lines.first().trimmed().split(' ');
                    const QByteArray path = reqLine.size() > 1 ? reqLine.at(1) : QByteArray("/");

                    QByteArray respJson = "{}";
                    if (path == "/_desktop/ensure/reading") {
                        respJson = QJsonDocument(QJsonObject{{QStringLiteral("ok"), true},
                                                             {QStringLiteral("url"), baseUrl}})
                                       .toJson(QJsonDocument::Compact);
                    } else if (path == "/api/book/B0001") {
                        respJson = R"({"ok":true,"book":{"uid":"B0001","title":"甲书"},"chapters":[{"n":1,"title":"第一章"}]})";
                    } else if (path == "/api/chapter/B0001/1") {
                        respJson = R"({"ok":true,"chapter":{"n":1,"title":"第一章"},"blocks":[],"reading_profile":{"read_type":"history","name":"历史传记","post_tools":[{"kind":"diagram","key":"relations","label":"人物关系"},{"kind":"extension","key":"timeline","label":"时间轴"}]}})";
                    } else if (path == "/api/chapter/B0001/1/companion") {
                        respJson = R"({"ok":true,"companion":{}})";
                    } else if (path == "/api/chapter/B0001/1/cached-tools") {
                        respJson = R"({"ok":true,"cached_tools":["history_timeline_timeline"]})";
                    } else if (path == "/api/assist") {
                        ++assistCalls;
                        const QJsonObject obj = QJsonDocument::fromJson(body).object();
                        lastAssistAction = obj.value(QStringLiteral("action")).toString();
                        lastAssistBlueprint = obj.value(QStringLiteral("blueprint")).toString();
                        lastAssistForce = obj.value(QStringLiteral("force")).toBool();
                        respJson = R"({"ok":true,"cached":false,"content":"## 人物关系\n正文","diagram_html":"<div><svg viewBox='0 0 100 100'></svg></div>","sources":[{"book_title":"甲书","snippet":"原文"}]})";
                    }
                    const QByteArray http = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: "
                                            + QByteArray::number(respJson.size())
                                            + "\r\nConnection: close\r\n\r\n" + respJson;
                    sock->write(http);
                    sock->flush();
                    sock->disconnectFromHost();
                });
            }
        });

        Backend backend(dir.path() + QStringLiteral("/desktop.json"), new FakeFilePicker());
        backend.m_currentWorkspace = dir.path();
        backend.m_controlUrl = baseUrl;
        backend.m_gatewayReady = true;

        ReadingController reading(&backend);
        reading.openBook(QStringLiteral("B0001"), 1);
        QTRY_VERIFY_WITH_TIMEOUT(!reading.readingProfile().isEmpty()
                                     && reading.isPostToolCached(QStringLiteral("extension"), QStringLiteral("timeline")),
                                 2000);
        QVERIFY(!reading.isPostToolCached(QStringLiteral("diagram"), QStringLiteral("relations")));

        reading.runPostTool(QStringLiteral("diagram"), QStringLiteral("relations"), QStringLiteral("人物关系"), false);
        QVERIFY(reading.toolRunning());
        QCOMPARE(reading.activeToolKey(), QStringLiteral("diagram:relations"));
        QCOMPARE(reading.activeToolLabel(), QStringLiteral("人物关系"));

        QTRY_VERIFY_WITH_TIMEOUT(!reading.toolRunning(), 2000);
        QCOMPARE(assistCalls, 1);
        QCOMPARE(lastAssistAction, QStringLiteral("diagram"));
        QCOMPARE(lastAssistBlueprint, QStringLiteral("relations"));
        QVERIFY(!lastAssistForce);
        QVERIFY(reading.toolError().isEmpty());
        QVERIFY(reading.toolResult().value(QStringLiteral("content")).toString().contains(QStringLiteral("人物关系")));
        QVERIFY(reading.isPostToolCached(QStringLiteral("diagram"), QStringLiteral("relations")));

        reading.clearToolResult();
        QVERIFY(!reading.toolRunning());
        QVERIFY(reading.activeToolKey().isEmpty());
        QVERIFY(reading.activeToolLabel().isEmpty());
        QVERIFY(reading.toolResult().isEmpty());
        QVERIFY(reading.toolError().isEmpty());
    }

    void opsControllerCoalescesBaseAndSkipsFreshStatus() {
        QTemporaryDir dir;
        QVERIFY(dir.isValid());
        QFile toml(dir.path() + QStringLiteral("/books.toml"));
        QVERIFY(toml.open(QIODevice::WriteOnly));
        toml.write("name = \"test\"\n");
        toml.close();

        QTcpServer srv;
        QVERIFY(srv.listen(QHostAddress::LocalHost, 0));
        const QString baseUrl = QStringLiteral("http://127.0.0.1:%1").arg(srv.serverPort());
        int ensureCalls = 0;
        int statusCalls = 0;
        int refreshStatusCalls = 0;

        QObject::connect(&srv, &QTcpServer::newConnection, &srv, [&]() {
            while (QTcpSocket *sock = srv.nextPendingConnection()) {
                QObject::connect(sock, &QTcpSocket::readyRead, sock, [&, sock]() {
                    const QByteArray raw = sock->readAll();
                    const int headerEnd = raw.indexOf("\r\n\r\n");
                    if (headerEnd < 0)
                        return;
                    const QList<QByteArray> lines = raw.left(headerEnd).split('\n');
                    const QList<QByteArray> reqLine = lines.first().trimmed().split(' ');
                    const QByteArray path = reqLine.size() > 1 ? reqLine.at(1) : QByteArray("/");

                    QByteArray respJson = "{}";
                    if (path == "/_desktop/ensure/ops") {
                        ++ensureCalls;
                        respJson = QJsonDocument(QJsonObject{{QStringLiteral("ok"), true},
                                                             {QStringLiteral("url"), baseUrl}})
                                       .toJson(QJsonDocument::Compact);
                    } else if (path == "/api/status") {
                        ++statusCalls;
                        respJson = R"({"ok":true,"status":{"books":10,"books_readable":10,"stats_chapters":100,"library":{"ok":true},"inbox":{"files":0},"ledger":{"rows":10,"stale":false},"views":{"ok":true,"awards":1,"broken":0},"convertible":0,"index":{"ok":true,"chapters":100,"lag_books":0},"audit":{"ran":true,"stale":false,"fail":0,"warn":0}}})";
                    } else if (path == "/api/status?refresh=1") {
                        ++refreshStatusCalls;
                        respJson = R"({"ok":true,"status":{"books":11,"books_readable":11,"stats_chapters":110,"library":{"ok":true},"inbox":{"files":0},"ledger":{"rows":11,"stale":false},"views":{"ok":true,"awards":1,"broken":0},"convertible":0,"index":{"ok":true,"chapters":110,"lag_books":0},"audit":{"ran":true,"stale":false,"fail":0,"warn":0}}})";
                    }
                    const QByteArray http = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: "
                                            + QByteArray::number(respJson.size())
                                            + "\r\nConnection: close\r\n\r\n" + respJson;
                    sock->write(http);
                    sock->flush();
                    sock->disconnectFromHost();
                });
            }
        });

        Backend backend(dir.path() + QStringLiteral("/desktop.json"), new FakeFilePicker());
        backend.m_currentWorkspace = dir.path();
        backend.m_controlUrl = baseUrl;
        backend.m_gatewayReady = true;

        OpsController ops(&backend);
        ops.activate();
        ops.refreshStatus(false);
        QTRY_VERIFY_WITH_TIMEOUT(!ops.statusData().isEmpty(), 2000);
        QCOMPARE(ensureCalls, 1);
        QCOMPARE(statusCalls, 1);

        // Freshness window: re-entering overview within 20s must not re-fetch /api/status
        ops.openSection(QStringLiteral("overview"));
        QTest::qWait(80);
        QCOMPARE(statusCalls, 1);
        QCOMPARE(refreshStatusCalls, 0);

        // Explicit force refresh must hit /api/status?refresh=1
        ops.refreshStatus(true);
        QTRY_COMPARE_WITH_TIMEOUT(refreshStatusCalls, 1, 2000);
    }

    void backendEnsureAppUrlStartsLazyAppEvenWhenPreassignedUrlExists() {
        QTemporaryDir dir;
        QVERIFY(dir.isValid());
        QFile toml(dir.path() + QStringLiteral("/books.toml"));
        QVERIFY(toml.open(QIODevice::WriteOnly));
        toml.write("name = \"test\"\n");
        toml.close();

        QTcpServer srv;
        QVERIFY(srv.listen(QHostAddress::LocalHost, 0));
        const QString baseUrl = QStringLiteral("http://127.0.0.1:%1").arg(srv.serverPort());
        QHash<QByteArray, int> ensureCounts;

        QObject::connect(&srv, &QTcpServer::newConnection, &srv, [&]() {
            while (QTcpSocket *sock = srv.nextPendingConnection()) {
                QObject::connect(sock, &QTcpSocket::readyRead, sock, [&, sock]() {
                    const QByteArray raw = sock->readAll();
                    const int headerEnd = raw.indexOf("\r\n\r\n");
                    if (headerEnd < 0)
                        return;
                    const QList<QByteArray> lines = raw.left(headerEnd).split('\n');
                    const QList<QByteArray> reqLine = lines.first().trimmed().split(' ');
                    const QByteArray path = reqLine.size() > 1 ? reqLine.at(1) : QByteArray("/");

                    QByteArray respJson = "{}";
                    int status = 200;
                    if (path.startsWith("/_desktop/ensure/")) {
                        const QByteArray key = path.mid(QByteArray("/_desktop/ensure/").size());
                        ensureCounts[key] += 1;
                        respJson = QJsonDocument(QJsonObject{{QStringLiteral("ok"), true},
                                                             {QStringLiteral("url"), baseUrl}})
                                       .toJson(QJsonDocument::Compact);
                    } else if (path == "/api/settings" || path == "/api/sessions" || path == "/api/shelf") {
                        respJson = R"({"ok":true})";
                    } else {
                        status = 404;
                    }
                    const QByteArray http = "HTTP/1.1 " + QByteArray::number(status)
                                            + (status == 200 ? " OK" : " Not Found")
                                            + "\r\nContent-Type: application/json\r\nContent-Length: "
                                            + QByteArray::number(respJson.size())
                                            + "\r\nConnection: close\r\n\r\n" + respJson;
                    sock->write(http);
                    sock->flush();
                    sock->disconnectFromHost();
                });
            }
        });

        Backend backend(dir.path() + QStringLiteral("/desktop.json"), new FakeFilePicker());
        backend.m_currentWorkspace = dir.path();
        backend.m_controlUrl = baseUrl;
        backend.m_gatewayReady = true;
        // Simulate initial ready event: URLs pre-assigned, zero lazy apps started yet.
        backend.m_appUrls = {
            {QStringLiteral("ops"), baseUrl},
            {QStringLiteral("search"), baseUrl},
            {QStringLiteral("reading"), baseUrl},
        };

        auto checkApp = [&](const QString &key, const QString &probePath) {
            bool done1 = false, ok1 = false;
            QString url1;
            backend.ensureAppUrl(key, [&](bool ok, const QString &u, const QString &) {
                ok1 = ok;
                url1 = u;
                done1 = true;
            });
            QTRY_VERIFY_WITH_TIMEOUT(done1, 2000);
            QVERIFY(ok1);
            QCOMPARE(ensureCounts.value(key.toUtf8()), 1);

            bool probeDone = false, probeOk = false;
            int probeStatus = 0;
            backend.httpJson(QStringLiteral("GET"), url1 + probePath, {}, 2000,
                             [&](bool ok, int st, const QVariantMap &) {
                                 probeOk = ok;
                                 probeStatus = st;
                                 probeDone = true;
                             });
            QTRY_VERIFY_WITH_TIMEOUT(probeDone, 2000);
            QVERIFY(probeOk);
            QCOMPARE(probeStatus, 200);

            bool done2 = false, ok2 = false;
            backend.ensureAppUrl(key, [&](bool ok, const QString &, const QString &) {
                ok2 = ok;
                done2 = true;
            });
            QVERIFY(done2);
            QVERIFY(ok2);
            QCOMPARE(ensureCounts.value(key.toUtf8()), 1);
        };

        checkApp(QStringLiteral("ops"), QStringLiteral("/api/settings"));
        checkApp(QStringLiteral("search"), QStringLiteral("/api/sessions"));
        checkApp(QStringLiteral("reading"), QStringLiteral("/api/shelf"));
    }

    void backendPersistsSharedReaderTypography() {
        QTemporaryDir dir;
        QVERIFY(dir.isValid());
        const QString cfgPath = dir.path() + QStringLiteral("/desktop.json");
        {
            Backend b(cfgPath, new FakeFilePicker());
            QVERIFY(!b.readerFontOptions().isEmpty());
            QCOMPARE(b.readerFontSize(), 16);
            QCOMPARE(b.readerLineHeightMode(), QStringLiteral("normal"));
            QCOMPARE(b.readerLineHeight(), 1.85);

            b.setReaderFontSize(30);
            QCOMPARE(b.readerFontSize(), 24);
            b.stepReaderFontSize(-20);
            QCOMPARE(b.readerFontSize(), 13);
            b.setReaderFontSize(19);
            b.setReaderLineHeightMode(QStringLiteral("relaxed"));
            QCOMPARE(b.readerLineHeight(), 2.10);
            const QString altFam = b.readerFontOptions().last().toMap().value(QStringLiteral("family")).toString();
            b.setReaderFontFamily(altFam);
        }
        {
            Backend b2(cfgPath, new FakeFilePicker());
            QCOMPARE(b2.readerFontSize(), 19);
            QCOMPARE(b2.readerLineHeightMode(), QStringLiteral("relaxed"));
            const QString altFam = b2.readerFontOptions().last().toMap().value(QStringLiteral("family")).toString();
            QCOMPARE(b2.readerFontFamily(), altFam);
            b2.resetReaderPrefs();
            QCOMPARE(b2.readerFontSize(), 16);
            QCOMPARE(b2.readerLineHeightMode(), QStringLiteral("normal"));
        }
    }

    void searchControllerReconstructsMarkdownHeadings() {
        QTemporaryDir dir;
        QVERIFY(dir.isValid());
        QFile toml(dir.path() + QStringLiteral("/books.toml"));
        QVERIFY(toml.open(QIODevice::WriteOnly));
        toml.write("name = \"test\"\n");
        toml.close();

        QTcpServer srv;
        QVERIFY(srv.listen(QHostAddress::LocalHost, 0));
        const QString baseUrl = QStringLiteral("http://127.0.0.1:%1").arg(srv.serverPort());
        QObject::connect(&srv, &QTcpServer::newConnection, &srv, [&]() {
            while (QTcpSocket *sock = srv.nextPendingConnection()) {
                QObject::connect(sock, &QTcpSocket::readyRead, sock, [&, sock]() {
                    const QByteArray raw = sock->readAll();
                    const int headerEnd = raw.indexOf("\r\n\r\n");
                    if (headerEnd < 0)
                        return;
                    const QList<QByteArray> reqLine = raw.left(headerEnd).split('\n').first().trimmed().split(' ');
                    const QByteArray path = reqLine.size() > 1 ? reqLine.at(1) : QByteArray("/");
                    QByteArray respJson = "{}";
                    if (path == "/_desktop/ensure/search") {
                        respJson = QJsonDocument(QJsonObject{{QStringLiteral("ok"), true},
                                                             {QStringLiteral("url"), baseUrl}})
                                       .toJson(QJsonDocument::Compact);
                    } else if (path == "/api/session?id=s1") {
                        respJson = QJsonDocument(QJsonObject{
                            {QStringLiteral("session"), QJsonObject{
                                {QStringLiteral("id"), QStringLiteral("s1")},
                                {QStringLiteral("turns"), QJsonArray{QJsonObject{
                                    {QStringLiteral("question"), QStringLiteral("黑洞")},
                                    {QStringLiteral("answer"), QJsonObject{
                                        {QStringLiteral("lead"), QStringLiteral("引言段落。")},
                                        {QStringLiteral("sections"), QJsonArray{QJsonObject{
                                            {QStringLiteral("heading"), QStringLiteral("它是怎么形成的")},
                                            {QStringLiteral("body"), QStringLiteral("恒星坍缩形成。")},
                                        }}},
                                        {QStringLiteral("answer"), QStringLiteral("扁平文本不应覆盖结构化标题")},
                                    }},
                                }}},
                            }},
                        }).toJson(QJsonDocument::Compact);
                    }
                    const QByteArray http = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: "
                                            + QByteArray::number(respJson.size())
                                            + "\r\nConnection: close\r\n\r\n" + respJson;
                    sock->write(http);
                    sock->flush();
                    sock->disconnectFromHost();
                });
            }
        });

        Backend backend(dir.path() + QStringLiteral("/desktop.json"), new FakeFilePicker());
        backend.m_currentWorkspace = dir.path();
        backend.m_controlUrl = baseUrl;
        backend.m_gatewayReady = true;

        SearchController search(&backend);
        search.loadSession(QStringLiteral("s1"));
        QTRY_VERIFY_WITH_TIMEOUT(!search.activeAnswerText().isEmpty(), 2000);
        QVERIFY(search.activeAnswerText().contains(QStringLiteral("引言段落。")));
        QVERIFY(search.activeAnswerText().contains(QStringLiteral("### 它是怎么形成的")));
        QVERIFY(search.activeAnswerText().contains(QStringLiteral("恒星坍缩形成。")));
    }

    void readingControllerPopulatesTermDefs() {
        QTemporaryDir dir;
        QVERIFY(dir.isValid());
        QFile toml(dir.path() + QStringLiteral("/books.toml"));
        QVERIFY(toml.open(QIODevice::WriteOnly));
        toml.write("name = \"test\"\n");
        toml.close();

        QTcpServer srv;
        QVERIFY(srv.listen(QHostAddress::LocalHost, 0));
        const QString baseUrl = QStringLiteral("http://127.0.0.1:%1").arg(srv.serverPort());
        QObject::connect(&srv, &QTcpServer::newConnection, &srv, [&]() {
            while (QTcpSocket *sock = srv.nextPendingConnection()) {
                QObject::connect(sock, &QTcpSocket::readyRead, sock, [&, sock]() {
                    const QByteArray raw = sock->readAll();
                    const int headerEnd = raw.indexOf("\r\n\r\n");
                    if (headerEnd < 0)
                        return;
                    const QList<QByteArray> reqLine = raw.left(headerEnd).split('\n').first().trimmed().split(' ');
                    const QByteArray path = reqLine.size() > 1 ? reqLine.at(1) : QByteArray("/");
                    QByteArray respJson = "{}";
                    if (path == "/_desktop/ensure/reading") {
                        respJson = QJsonDocument(QJsonObject{{QStringLiteral("ok"), true},
                                                             {QStringLiteral("url"), baseUrl}})
                                       .toJson(QJsonDocument::Compact);
                    } else if (path == "/api/book/B0001") {
                        respJson = R"({"book":{"uid":"B0001","title":"万历十五年"},"chapters":[{"n":2,"title":"第二章"}]})";
                    } else if (path == "/api/chapter/B0001/2") {
                        respJson = R"({"chapter":{"n":2,"title":"第二章"},"blocks":[],"reading_profile":{"read_type":"history","term_badge":"背景与典故"},"chapter_map":{"terms":[{"term":"申时行","definition":"万历朝内阁首辅"}]}})";
                    } else if (path == "/api/chapter/B0001/2/companion") {
                        respJson = R"({"companion":{"concept_terms":["排除词"],"pre":{"glossary":[{"term":"内阁","def":"明代最高政务机构"}]},"during":{"notes":[{"terms":[{"key":"经筵","def":"御前讲学制度","label":"制度词"},{"key":"排除词","def":"不应高亮"}]}]}}})";
                    } else if (path == "/api/chapter/B0001/2/cached-tools") {
                        respJson = R"({"cached_tools":[]})";
                    }
                    const QByteArray http = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: "
                                            + QByteArray::number(respJson.size())
                                            + "\r\nConnection: close\r\n\r\n" + respJson;
                    sock->write(http);
                    sock->flush();
                    sock->disconnectFromHost();
                });
            }
        });

        Backend backend(dir.path() + QStringLiteral("/desktop.json"), new FakeFilePicker());
        backend.m_currentWorkspace = dir.path();
        backend.m_controlUrl = baseUrl;
        backend.m_gatewayReady = true;

        ReadingController reading(&backend);
        reading.openBook(QStringLiteral("B0001"), 2);
        QTRY_VERIFY_WITH_TIMEOUT(reading.chapterTermDefs().contains(QStringLiteral("经筵"))
                                     && reading.chapterTermDefs().contains(QStringLiteral("申时行")),
                                 2000);
        const QVariantMap jy = reading.chapterTermDefs().value(QStringLiteral("经筵")).toMap();
        QCOMPARE(jy.value(QStringLiteral("def")).toString(), QStringLiteral("御前讲学制度"));
        QCOMPARE(jy.value(QStringLiteral("noteIdx")).toInt(), 0);
        QVERIFY(reading.chapterTermDefs().contains(QStringLiteral("内阁")));
        QVERIFY(!reading.chapterTermDefs().contains(QStringLiteral("排除词")));
    }

    void readingControllerToolbarPinsAndSelectionAssist() {
        QTemporaryDir dir;
        QVERIFY(dir.isValid());
        QFile toml(dir.path() + QStringLiteral("/books.toml"));
        QVERIFY(toml.open(QIODevice::WriteOnly));
        toml.write("name = \"test\"\n");
        toml.close();

        QList<QPair<QByteArray, QByteArray>> requests;
        QByteArray lastAssistBody;
        QByteArray lastPinBody;
        QTcpServer srv;
        QVERIFY(srv.listen(QHostAddress::LocalHost, 0));
        const QString baseUrl = QStringLiteral("http://127.0.0.1:%1").arg(srv.serverPort());
        QObject::connect(&srv, &QTcpServer::newConnection, &srv, [&]() {
            while (QTcpSocket *sock = srv.nextPendingConnection()) {
                auto buf = std::make_shared<QByteArray>();
                QObject::connect(sock, &QTcpSocket::readyRead, sock, [&, sock, buf]() {
                    buf->append(sock->readAll());
                    const int headerEnd = buf->indexOf("\r\n\r\n");
                    if (headerEnd < 0)
                        return;
                    const QByteArray head = buf->left(headerEnd);
                    int contentLen = 0;
                    for (const QByteArray &line : head.split('\n')) {
                        if (line.toLower().startsWith("content-length:"))
                            contentLen = line.mid(15).trimmed().toInt();
                    }
                    const QByteArray body = buf->mid(headerEnd + 4);
                    if (body.size() < contentLen)
                        return;
                    const QList<QByteArray> reqLine = head.split('\n').first().trimmed().split(' ');
                    const QByteArray method = reqLine.size() > 0 ? reqLine.at(0) : QByteArray("GET");
                    const QByteArray path = reqLine.size() > 1 ? reqLine.at(1) : QByteArray("/");
                    requests.append({method, path});
                    QByteArray respJson = "{}";
                    if (path == "/_desktop/ensure/reading") {
                        respJson = QJsonDocument(QJsonObject{{QStringLiteral("ok"), true},
                                                             {QStringLiteral("url"), baseUrl}})
                                       .toJson(QJsonDocument::Compact);
                    } else if (path == "/api/book/B0001") {
                        respJson = R"({"book":{"uid":"B0001","title":"测试书"},"chapters":[{"n":1,"title":"第一章"}]})";
                    } else if (path == "/api/chapter/B0001/1") {
                        respJson = R"({"chapter":{"n":1,"title":"第一章"},"blocks":[{"id":"B01","kind":"paragraph","text":"第一段"},{"id":"B02","kind":"paragraph","text":"第二段"}],"toolbar":[{"action":"explain","label":"说透这句"},{"action":"diagram","label":"图解"},{"action":"ask","label":"问这段"}],"assist_notes":[{"id":"n0","action":"explain","block_ids":["B01"],"content":"已有批注"}],"reading_profile":{"read_type":"history"},"chapter_map":{}})";
                    } else if (path == "/api/chapter/B0001/1/companion") {
                        respJson = R"({"companion":{}})";
                    } else if (path == "/api/chapter/B0001/1/cached-tools") {
                        respJson = R"({"cached_tools":[]})";
                    } else if (method == "POST" && path == "/api/assist") {
                        lastAssistBody = body;
                        const QJsonObject reqObj = QJsonDocument::fromJson(body).object();
                        QJsonObject resp{
                            {QStringLiteral("action"), reqObj.value(QStringLiteral("action"))},
                            {QStringLiteral("scope"), reqObj.value(QStringLiteral("scope"))},
                            {QStringLiteral("block_ids"), reqObj.value(QStringLiteral("block_ids"))},
                            {QStringLiteral("selected_text"), reqObj.value(QStringLiteral("selected_text"))},
                            {QStringLiteral("question"), reqObj.value(QStringLiteral("question"))},
                            {QStringLiteral("content"), QStringLiteral("这是解读结果")},
                        };
                        respJson = QJsonDocument(resp).toJson(QJsonDocument::Compact);
                    } else if (method == "POST" && path == "/api/assist/pin") {
                        lastPinBody = body;
                        QJsonObject saved = QJsonDocument::fromJson(body).object();
                        saved.insert(QStringLiteral("id"), QStringLiteral("n1"));
                        respJson = QJsonDocument(saved).toJson(QJsonDocument::Compact);
                    } else if (method == "DELETE" && path == "/api/assist/pin/B0001/1/n1") {
                        respJson = R"({"ok":true,"deleted":"n1"})";
                    }
                    const QByteArray http = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: "
                                            + QByteArray::number(respJson.size())
                                            + "\r\nConnection: close\r\n\r\n" + respJson;
                    sock->write(http);
                    sock->flush();
                    sock->disconnectFromHost();
                });
            }
        });

        Backend backend(dir.path() + QStringLiteral("/desktop.json"), new FakeFilePicker());
        backend.m_currentWorkspace = dir.path();
        backend.m_controlUrl = baseUrl;
        backend.m_gatewayReady = true;

        ReadingController reading(&backend);
        QSignalSpy pinSpy(&reading, &ReadingController::notePinned);
        reading.openBook(QStringLiteral("B0001"), 1);
        QTRY_VERIFY_WITH_TIMEOUT(reading.assistNotes().size() == 1, 2000);
        // "diagram" must be filtered out of chapterToolbar
        QCOMPARE(reading.chapterToolbar().size(), 2);
        QCOMPARE(reading.chapterToolbar().at(0).toMap().value(QStringLiteral("action")).toString(),
                 QStringLiteral("explain"));

        // Selection assist sends scope=selection, block_ids, selected_text
        reading.runSelectionAssist(QStringLiteral("explain"), QStringLiteral("说透这句"),
                                   {QStringLiteral("B02")}, QStringLiteral("第二段"), {});
        QTRY_VERIFY_WITH_TIMEOUT(reading.canPinResult(), 2000);
        QVERIFY(reading.companionPanelOpen());
        QCOMPARE(reading.activeToolScope(), QStringLiteral("selection"));
        const QJsonObject assistObj = QJsonDocument::fromJson(lastAssistBody).object();
        QCOMPARE(assistObj.value(QStringLiteral("scope")).toString(), QStringLiteral("selection"));
        QCOMPARE(assistObj.value(QStringLiteral("selected_text")).toString(), QStringLiteral("第二段"));

        // Pin current result appends to assistNotes and emits notePinned
        reading.pinCurrentResult();
        QTRY_VERIFY_WITH_TIMEOUT(reading.assistNotes().size() == 2, 2000);
        QCOMPARE(pinSpy.count(), 1);
        QCOMPARE(pinSpy.first().at(0).toString(), QStringLiteral("n1"));
        QCOMPARE(pinSpy.first().at(1).toString(), QStringLiteral("B02"));

        // Delete pinned note removes it
        reading.deleteAssistNote(QStringLiteral("n1"));
        QTRY_VERIFY_WITH_TIMEOUT(reading.assistNotes().size() == 1, 2000);

        // Switch selection tool to chapter scope
        reading.switchActiveToolToChapter();
        QTRY_VERIFY_WITH_TIMEOUT(!reading.toolRunning() && reading.activeToolScope() == QStringLiteral("chapter"), 2000);
        QCOMPARE(QJsonDocument::fromJson(lastAssistBody).object().value(QStringLiteral("scope")).toString(),
                 QStringLiteral("chapter"));

        // firstValidAnchorForResult picks valid block inside figure data
        const QVariantMap figRes{{QStringLiteral("figure"), QVariantMap{
            {QStringLiteral("data"), QVariantMap{
                {QStringLiteral("rows"), QVariantList{QVariantMap{
                    {QStringLiteral("cells"), QVariantList{QVariantMap{
                        {QStringLiteral("blocks"), QVariantList{QStringLiteral("MISSING"), QStringLiteral("B02")}},
                    }}},
                }}},
            }},
        }}};
        QCOMPARE(ReadingController::firstValidAnchorForResult(figRes, reading.chapterBlocks()),
                 QStringLiteral("B02"));

        // askCompanion with active selection uses selection scope
        reading.setSelection({QStringLiteral("B01")}, QStringLiteral("第一段"));
        reading.askCompanion(QStringLiteral("什么意思"), true);
        QTRY_VERIFY_WITH_TIMEOUT(!reading.toolRunning() && reading.activeToolScope() == QStringLiteral("selection"), 2000);
        QCOMPARE(QJsonDocument::fromJson(lastAssistBody).object().value(QStringLiteral("question")).toString(),
                 QStringLiteral("什么意思"));
    }

    void backendPersistsExtendedReaderPrefs() {
        QTemporaryDir dir;
        QVERIFY(dir.isValid());
        const QString cfgPath = dir.path() + QStringLiteral("/desktop.json");
        {
            Backend b(cfgPath, new FakeFilePicker());
            QCOMPARE(b.readerMeasure(), 680);
            QCOMPARE(b.readerPaperTheme(), QStringLiteral("auto"));
            QVERIFY(b.readerInlineMarks());
            QCOMPARE(b.readerEffort(), QStringLiteral("low"));
            QVERIFY(b.readerModel().isEmpty());
            QVERIFY(b.readerProfileOverride(QStringLiteral("B0001")).isEmpty());

            // Measure normalization: <=620 -> 600, 621..739 -> 680, >=740 -> 780
            b.setReaderMeasure(500);
            QCOMPARE(b.readerMeasure(), 600);
            b.setReaderMeasure(700);
            QCOMPARE(b.readerMeasure(), 680);
            b.setReaderMeasure(900);
            QCOMPARE(b.readerMeasure(), 780);

            // Paper theme normalization
            b.setReaderPaperTheme(QStringLiteral("warm"));
            QCOMPARE(b.readerPaperTheme(), QStringLiteral("warm"));
            b.setReaderPaperTheme(QStringLiteral("cold"));
            QCOMPARE(b.readerPaperTheme(), QStringLiteral("cold"));
            b.setReaderPaperTheme(QStringLiteral("night"));
            QCOMPARE(b.readerPaperTheme(), QStringLiteral("night"));
            b.setReaderPaperTheme(QStringLiteral("invalid"));
            QCOMPARE(b.readerPaperTheme(), QStringLiteral("auto"));
            b.setReaderPaperTheme(QStringLiteral("night"));

            // Inline marks, effort, model, profile override
            b.setReaderInlineMarks(false);
            QVERIFY(!b.readerInlineMarks());
            b.setReaderEffort(QStringLiteral("bogus"));
            QCOMPARE(b.readerEffort(), QStringLiteral("low"));
            b.setReaderEffort(QStringLiteral("medium"));
            QCOMPARE(b.readerEffort(), QStringLiteral("medium"));
            b.setReaderEffort(QStringLiteral("high"));
            QCOMPARE(b.readerEffort(), QStringLiteral("high"));
            b.setReaderModel(QStringLiteral("  deepseek-chat  "));
            QCOMPARE(b.readerModel(), QStringLiteral("deepseek-chat"));
            b.setReaderProfileOverride(QStringLiteral("B0001"), QStringLiteral("philosophy"));
            QCOMPARE(b.readerProfileOverride(QStringLiteral("B0001")), QStringLiteral("philosophy"));
        }
        {
            Backend b2(cfgPath, new FakeFilePicker());
            QCOMPARE(b2.readerMeasure(), 780);
            QCOMPARE(b2.readerPaperTheme(), QStringLiteral("night"));
            QVERIFY(!b2.readerInlineMarks());
            QCOMPARE(b2.readerEffort(), QStringLiteral("high"));
            QCOMPARE(b2.readerModel(), QStringLiteral("deepseek-chat"));
            QCOMPARE(b2.readerProfileOverride(QStringLiteral("B0001")), QStringLiteral("philosophy"));

            // resetReaderPrefs() restores measure to 680
            b2.resetReaderPrefs();
            QCOMPARE(b2.readerMeasure(), 680);

            // Clearing profile override persists empty
            b2.setReaderProfileOverride(QStringLiteral("B0001"), QString());
            QVERIFY(b2.readerProfileOverride(QStringLiteral("B0001")).isEmpty());
        }
        {
            Backend b3(cfgPath, new FakeFilePicker());
            QCOMPARE(b3.readerMeasure(), 680);
            QVERIFY(b3.readerProfileOverride(QStringLiteral("B0001")).isEmpty());
        }
    }

    void readingControllerSseStreamingConcurrentAndCancel() {
        // 1. SSE frame parser: multi-event + partial buffer
        QByteArray sseBuf =
            "event: delta\ndata: {\"text\":\"第一\"}\n\n"
            "event: diagram\ndata: {\"figure\":{\"caption\":\"图\"},\"html\":\"<svg/>\"}\n\n"
            "event: done\ndata: {\"content\":\"完";
        const QVariantList part1 = ReadingController::extractReadingSseEvents(sseBuf);
        QCOMPARE(part1.size(), 2);
        QCOMPARE(part1.at(0).toMap().value(QStringLiteral("event")).toString(), QStringLiteral("delta"));
        QCOMPARE(part1.at(0).toMap().value(QStringLiteral("data")).toMap().value(QStringLiteral("text")).toString(),
                 QStringLiteral("第一"));
        QCOMPARE(part1.at(1).toMap().value(QStringLiteral("event")).toString(), QStringLiteral("diagram"));
        sseBuf.append("整\"}\n\n");
        const QVariantList part2 = ReadingController::extractReadingSseEvents(sseBuf);
        QCOMPARE(part2.size(), 1);
        QCOMPARE(part2.at(0).toMap().value(QStringLiteral("event")).toString(), QStringLiteral("done"));
        QCOMPARE(part2.at(0).toMap().value(QStringLiteral("data")).toMap().value(QStringLiteral("content")).toString(),
                 QStringLiteral("完整"));
        QVERIFY(sseBuf.isEmpty());

        // 2. isRedundantSummary checks
        QVERIFY(ReadingController::isRedundantSummary(
            QStringLiteral("万历十五年揭示了明代官僚体制的僵化与失灵。"),
            QStringLiteral("万历十五年揭示了明代官僚体制的僵化与失灵。")));
        QVERIFY(ReadingController::isRedundantSummary(
            QStringLiteral("明代官僚体制的僵化"),
            QStringLiteral("[原文] 万历十五年揭示了明代官僚体制的僵化与失灵。")));
        QVERIFY(ReadingController::isRedundantSummary(
            QStringLiteral("作者说明了明代文官体系在制度上的僵化与失灵问题"),
            QStringLiteral("作者说明了明代文官体系在制度上的僵化与失灵现象")));
        QVERIFY(!ReadingController::isRedundantSummary(
            QStringLiteral("这段引出了下文关于张居正改革失败的财政背景。"),
            QStringLiteral("万历十五年揭示了明代官僚体制的僵化与失灵。")));

        // 3. Live SSE streaming, concurrent background chapter tools, and cancelActiveTool()
        QTemporaryDir dir;
        QVERIFY(dir.isValid());
        QFile toml(dir.path() + QStringLiteral("/books.toml"));
        QVERIFY(toml.open(QIODevice::WriteOnly));
        toml.write("name = \"test\"\n");
        toml.close();

        QTcpServer srv;
        QVERIFY(srv.listen(QHostAddress::LocalHost, 0));
        const QString baseUrl = QStringLiteral("http://127.0.0.1:%1").arg(srv.serverPort());
        QHash<QString, QPointer<QTcpSocket>> heldAssistSockets;

        QObject::connect(&srv, &QTcpServer::newConnection, &srv, [&]() {
            while (QTcpSocket *sock = srv.nextPendingConnection()) {
                auto buf = std::make_shared<QByteArray>();
                QObject::connect(sock, &QTcpSocket::readyRead, sock, [&, sock, buf]() {
                    buf->append(sock->readAll());
                    const int headerEnd = buf->indexOf("\r\n\r\n");
                    if (headerEnd < 0)
                        return;
                    const QByteArray head = buf->left(headerEnd);
                    int contentLen = 0;
                    for (const QByteArray &line : head.split('\n')) {
                        if (line.toLower().startsWith("content-length:"))
                            contentLen = line.mid(15).trimmed().toInt();
                    }
                    const QByteArray body = buf->mid(headerEnd + 4);
                    if (body.size() < contentLen)
                        return;
                    const QList<QByteArray> reqLine = head.split('\n').first().trimmed().split(' ');
                    const QByteArray path = reqLine.size() > 1 ? reqLine.at(1) : QByteArray("/");

                    if (path == "/api/assist") {
                        const QJsonObject obj = QJsonDocument::fromJson(body).object();
                        const QString act = obj.value(QStringLiteral("action")).toString();
                        const QString bp = obj.value(QStringLiteral("blueprint")).toString();
                        const QString slot = bp.isEmpty() ? act : bp;
                        heldAssistSockets.insert(slot, sock);
                        const QByteArray sseHead =
                            "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nCache-Control: no-cache\r\n"
                            "Connection: close\r\n\r\n";
                        sock->write(sseHead);
                        sock->flush();
                        return;
                    }

                    QByteArray respJson = "{}";
                    if (path == "/_desktop/ensure/reading") {
                        respJson = QJsonDocument(QJsonObject{{QStringLiteral("ok"), true},
                                                             {QStringLiteral("url"), baseUrl}})
                                       .toJson(QJsonDocument::Compact);
                    } else if (path == "/api/book/B0001") {
                        respJson = R"({"book":{"uid":"B0001","title":"甲书"},"chapters":[{"n":1,"title":"第一章"}]})";
                    } else if (path == "/api/chapter/B0001/1") {
                        respJson = R"({"chapter":{"n":1,"title":"第一章"},"blocks":[{"id":"B01","kind":"paragraph","text":"测试段落"}],"reading_profile":{"read_type":"history","name":"历史书","post_tools":[{"kind":"diagram","key":"parallel_timeline","label":"时间轴"},{"kind":"extension","key":"compare_context","label":"他书对照"}]}})";
                    } else if (path == "/api/chapter/B0001/1/companion") {
                        respJson = R"({"companion":{}})";
                    } else if (path == "/api/chapter/B0001/1/cached-tools") {
                        respJson = R"({"cached_tools":[]})";
                    }
                    const QByteArray http = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: "
                                            + QByteArray::number(respJson.size())
                                            + "\r\nConnection: close\r\n\r\n" + respJson;
                    sock->write(http);
                    sock->flush();
                    sock->disconnectFromHost();
                });
            }
        });

        Backend backend(dir.path() + QStringLiteral("/desktop.json"), new FakeFilePicker());
        backend.m_currentWorkspace = dir.path();
        backend.m_controlUrl = baseUrl;
        backend.m_gatewayReady = true;

        ReadingController reading(&backend);
        reading.openBook(QStringLiteral("B0001"), 1);
        QTRY_VERIFY_WITH_TIMEOUT(!reading.chapterBlocks().isEmpty(), 2000);

        // First SSE request: incremental delta -> diagram -> done
        reading.runPostTool(QStringLiteral("diagram"), QStringLiteral("parallel_timeline"), QStringLiteral("时间轴"), false);
        QTRY_VERIFY_WITH_TIMEOUT(heldAssistSockets.contains(QStringLiteral("parallel_timeline"))
                                     && heldAssistSockets.value(QStringLiteral("parallel_timeline")) != nullptr,
                                 2000);
        QTcpSocket *s1 = heldAssistSockets.value(QStringLiteral("parallel_timeline"));
        s1->write("event: delta\ndata: {\"text\":\"第一段\"}\n\n");
        s1->flush();
        QTRY_COMPARE_WITH_TIMEOUT(reading.streamingText(), QStringLiteral("第一段"), 2000);

        s1->write("event: delta\ndata: {\"text\":\"补充\"}\n\n");
        s1->write("event: diagram\ndata: {\"figure\":{\"caption\":\"双线时间轴\",\"type\":\"timeline\"},\"html\":\"<div><svg></svg></div>\"}\n\n");
        s1->flush();
        QTRY_VERIFY_WITH_TIMEOUT(reading.streamingText() == QStringLiteral("第一段补充")
                                     && reading.toolResult().value(QStringLiteral("figure")).toMap().value(QStringLiteral("caption")).toString()
                                            == QStringLiteral("双线时间轴")
                                     && reading.toolResult().value(QStringLiteral("diagram_html")).toString()
                                            == QStringLiteral("<div><svg></svg></div>"),
                                 2000);

        const QByteArray donePayload = QJsonDocument(QJsonObject{
            {QStringLiteral("ok"), true},
            {QStringLiteral("content"), QStringLiteral("第一段补充\n最终结论")},
            {QStringLiteral("cached_tools"), QJsonArray{QStringLiteral("history_diagram_parallel_timeline")}},
            {QStringLiteral("sources"), QJsonArray{QJsonObject{
                {QStringLiteral("book_title"), QStringLiteral("甲书")},
                {QStringLiteral("excerpt"), QStringLiteral("原文摘录")},
                {QStringLiteral("href"), QStringLiteral("/chapter/B0001/01#blk-B01")},
            }}},
            {QStringLiteral("recall_meta"), QJsonObject{{QStringLiteral("hits"), 2}}},
            {QStringLiteral("tokens"), 321},
            {QStringLiteral("elapsed_ms"), 840},
        }).toJson(QJsonDocument::Compact);
        s1->write("event: done\ndata: " + donePayload + "\n\n");
        s1->flush();
        s1->disconnectFromHost();

        QTRY_VERIFY_WITH_TIMEOUT(!reading.toolRunning(), 2000);
        QVERIFY(reading.toolError().isEmpty());
        QVERIFY(reading.streamingText().isEmpty());
        QCOMPARE(reading.cachedTools(), QStringList{QStringLiteral("history_diagram_parallel_timeline")});
        QCOMPARE(reading.toolResult().value(QStringLiteral("tokens")).toInt(), 321);
        QCOMPARE(reading.toolResult().value(QStringLiteral("elapsed_ms")).toInt(), 840);
        QCOMPARE(reading.toolResult().value(QStringLiteral("recall_meta")).toMap().value(QStringLiteral("hits")).toInt(), 2);
        const QVariantMap src0 = reading.toolResult().value(QStringLiteral("sources")).toList().first().toMap();
        QCOMPARE(src0.value(QStringLiteral("excerpt")).toString(), QStringLiteral("原文摘录"));
        QCOMPARE(src0.value(QStringLiteral("href")).toString(), QStringLiteral("/chapter/B0001/01#blk-B01"));

        // Concurrent background chapter tool + cancelActiveTool()
        heldAssistSockets.clear();
        reading.runPostTool(QStringLiteral("diagram"), QStringLiteral("parallel_timeline"), QStringLiteral("时间轴"), true);
        QTRY_VERIFY_WITH_TIMEOUT(heldAssistSockets.contains(QStringLiteral("parallel_timeline")), 2000);
        reading.runPostTool(QStringLiteral("extension"), QStringLiteral("compare_context"), QStringLiteral("他书对照"), false);
        QTRY_VERIFY_WITH_TIMEOUT(heldAssistSockets.contains(QStringLiteral("compare_context")), 2000);
        QCOMPARE(reading.loadingToolKeys().size(), 2);
        QVERIFY(reading.isToolLoading(QStringLiteral("diagram"), QStringLiteral("parallel_timeline")));
        QVERIFY(reading.isToolLoading(QStringLiteral("extension"), QStringLiteral("compare_context")));

        // Finish first tool in background: active tool must stay compare_context.
        QTcpSocket *bgSock = heldAssistSockets.value(QStringLiteral("parallel_timeline"));
        bgSock->write("event: done\ndata: {\"ok\":true,\"scope\":\"chapter\",\"content\":\"后台完成\"}\n\n");
        bgSock->flush();
        bgSock->disconnectFromHost();
        QTRY_VERIFY_WITH_TIMEOUT(!reading.isToolLoading(QStringLiteral("diagram"), QStringLiteral("parallel_timeline")), 2000);
        QVERIFY(reading.toolRunning());
        QCOMPARE(reading.activeToolKey(), QStringLiteral("ext:compare_context"));

        // Cancel active slow request cleanly.
        reading.cancelActiveTool();
        QVERIFY(!reading.toolRunning());
        QVERIFY(reading.toolError().isEmpty());
        QVERIFY(reading.loadingToolKeys().isEmpty());
    }

    void readingControllerGlossaryFirstOccurrenceAndFallbackCompanion() {
        QTemporaryDir dir;
        QVERIFY(dir.isValid());
        QFile toml(dir.path() + QStringLiteral("/books.toml"));
        QVERIFY(toml.open(QIODevice::WriteOnly));
        toml.write("name = \"test\"\n");
        toml.close();

        QTcpServer srv;
        QVERIFY(srv.listen(QHostAddress::LocalHost, 0));
        const QString baseUrl = QStringLiteral("http://127.0.0.1:%1").arg(srv.serverPort());
        int mapGenCalls = 0;

        QObject::connect(&srv, &QTcpServer::newConnection, &srv, [&]() {
            while (QTcpSocket *sock = srv.nextPendingConnection()) {
                auto buf = std::make_shared<QByteArray>();
                QObject::connect(sock, &QTcpSocket::readyRead, sock, [&, sock, buf]() {
                    buf->append(sock->readAll());
                    const int headerEnd = buf->indexOf("\r\n\r\n");
                    if (headerEnd < 0)
                        return;
                    const QByteArray head = buf->left(headerEnd);
                    int contentLen = 0;
                    for (const QByteArray &line : head.split('\n')) {
                        if (line.toLower().startsWith("content-length:"))
                            contentLen = line.mid(15).trimmed().toInt();
                    }
                    const QByteArray body = buf->mid(headerEnd + 4);
                    if (body.size() < contentLen)
                        return;
                    const QList<QByteArray> reqLine = head.split('\n').first().trimmed().split(' ');
                    const QByteArray method = reqLine.size() > 0 ? reqLine.at(0) : QByteArray("GET");
                    const QByteArray path = reqLine.size() > 1 ? reqLine.at(1) : QByteArray("/");

                    QByteArray respJson = "{}";
                    if (path == "/_desktop/ensure/reading") {
                        respJson = QJsonDocument(QJsonObject{{QStringLiteral("ok"), true},
                                                             {QStringLiteral("url"), baseUrl}})
                                       .toJson(QJsonDocument::Compact);
                    } else if (path == "/api/book/B0001") {
                        respJson = R"({"book":{"uid":"B0001","title":"测试典籍"},"chapters":[{"n":1,"title":"第一章","has_map":false}]})";
                    } else if (path == "/api/chapter/B0001/1") {
                        respJson = QJsonDocument(QJsonObject{
                            {QStringLiteral("chapter"), QJsonObject{{QStringLiteral("n"), 1}, {QStringLiteral("title"), QStringLiteral("第一章")}}},
                            {QStringLiteral("blocks"), QJsonArray{
                                QJsonObject{{QStringLiteral("id"), QStringLiteral("B01")},
                                            {QStringLiteral("kind"), QStringLiteral("paragraph")},
                                            {QStringLiteral("text"), QStringLiteral("皇帝参加经筵，讨论排除词与甲，乙以及这是一个超过十个字符的长术语词条。")}},
                                QJsonObject{{QStringLiteral("id"), QStringLiteral("B02")},
                                            {QStringLiteral("kind"), QStringLiteral("paragraph")},
                                            {QStringLiteral("text"), QStringLiteral("次日再次举行经筵，继续评议排除词。")}},
                            }},
                            {QStringLiteral("reading_profile"), QJsonObject{{QStringLiteral("read_type"), QStringLiteral("history")}}},
                            {QStringLiteral("chapter_map"), QJsonObject{
                                {QStringLiteral("supported"), true},
                                {QStringLiteral("sections"), QJsonArray{
                                    QJsonObject{{QStringLiteral("title"), QStringLiteral("第一节")},
                                                {QStringLiteral("summary"), QStringLiteral("开篇")},
                                                {QStringLiteral("block_ids"), QJsonArray{QStringLiteral("B01")}}},
                                    QJsonObject{{QStringLiteral("title"), QStringLiteral("第二节")},
                                                {QStringLiteral("summary"), QStringLiteral("推进")},
                                                {QStringLiteral("block_ids"), QJsonArray{QStringLiteral("B02")}}},
                                }},
                                {QStringLiteral("terms"), QJsonArray{
                                    QJsonObject{{QStringLiteral("term"), QStringLiteral("经筵")},
                                                {QStringLiteral("definition"), QStringLiteral("御前讲学制度")},
                                                {QStringLiteral("group"), QStringLiteral("background")}},
                                    QJsonObject{{QStringLiteral("term"), QStringLiteral("排除词")},
                                                {QStringLiteral("definition"), QStringLiteral("本章核心概念")},
                                                {QStringLiteral("group"), QStringLiteral("concept")}},
                                    QJsonObject{{QStringLiteral("term"), QStringLiteral("这是一个超过十个字符的长术语词条")},
                                                {QStringLiteral("definition"), QStringLiteral("过长词条")},
                                                {QStringLiteral("group"), QStringLiteral("background")}},
                                    QJsonObject{{QStringLiteral("term"), QStringLiteral("甲，乙")},
                                                {QStringLiteral("definition"), QStringLiteral("含标点词条")},
                                                {QStringLiteral("group"), QStringLiteral("background")}},
                                }},
                            }},
                        }).toJson(QJsonDocument::Compact);
                    } else if (path == "/api/chapter/B0001/1/companion") {
                        respJson = R"({"companion":{}})";
                    } else if (path == "/api/chapter/B0001/1/cached-tools") {
                        respJson = R"({"cached_tools":[]})";
                    } else if (method == "POST" && path == "/api/chapter-map/B0001/1") {
                        ++mapGenCalls;
                        respJson = QJsonDocument(QJsonObject{
                            {QStringLiteral("supported"), true},
                            {QStringLiteral("sections"), QJsonArray{
                                QJsonObject{{QStringLiteral("title"), QStringLiteral("重算一节")},
                                            {QStringLiteral("summary"), QStringLiteral("新总结")},
                                            {QStringLiteral("block_ids"), QJsonArray{QStringLiteral("B01"), QStringLiteral("B02")}}},
                            }},
                            {QStringLiteral("terms"), QJsonArray{
                                QJsonObject{{QStringLiteral("term"), QStringLiteral("经筵")},
                                            {QStringLiteral("definition"), QStringLiteral("御前讲学制度")},
                                            {QStringLiteral("group"), QStringLiteral("background")}},
                            }},
                        }).toJson(QJsonDocument::Compact);
                    }
                    const QByteArray http = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: "
                                            + QByteArray::number(respJson.size())
                                            + "\r\nConnection: close\r\n\r\n" + respJson;
                    sock->write(http);
                    sock->flush();
                    sock->disconnectFromHost();
                });
            }
        });

        Backend backend(dir.path() + QStringLiteral("/desktop.json"), new FakeFilePicker());
        backend.m_currentWorkspace = dir.path();
        backend.m_controlUrl = baseUrl;
        backend.m_gatewayReady = true;

        ReadingController reading(&backend);
        reading.openBook(QStringLiteral("B0001"), 1);
        QTRY_VERIFY_WITH_TIMEOUT(!reading.unifiedGlossary().isEmpty(), 2000);

        // Unified glossary groups concept vs background
        QString jyGroup, exclGroup;
        for (const QVariant &gv : reading.unifiedGlossary()) {
            const QVariantMap m = gv.toMap();
            if (m.value(QStringLiteral("term")).toString() == QStringLiteral("经筵"))
                jyGroup = m.value(QStringLiteral("group")).toString();
            else if (m.value(QStringLiteral("term")).toString() == QStringLiteral("排除词"))
                exclGroup = m.value(QStringLiteral("group")).toString();
        }
        QCOMPARE(jyGroup, QStringLiteral("background"));
        QCOMPARE(exclGroup, QStringLiteral("concept"));

        // Strictly first-occurrence only, no concept/too-long/punctuated terms in inline marks
        const QVariantList b01Marks = reading.inlineMarksForBlock(QStringLiteral("B01"));
        const QVariantList b02Marks = reading.inlineMarksForBlock(QStringLiteral("B02"));
        QStringList b01Terms;
        for (const QVariant &mv : b01Marks)
            b01Terms.append(mv.toMap().value(QStringLiteral("term")).toString());
        QCOMPARE(b01Terms, QStringList{QStringLiteral("经筵")});
        QVERIFY(b02Marks.isEmpty());

        // Fallback companion synthesized from chapter_map.sections when /companion is {}
        QVERIFY(!reading.hasCuratedCompanion());
        const QVariantMap eff = reading.effectiveCompanionDoc();
        QVERIFY(eff.value(QStringLiteral("isFallback")).toBool());
        QCOMPARE(eff.value(QStringLiteral("pre")).toMap().value(QStringLiteral("stops")).toList().size(), 2);
        QCOMPARE(eff.value(QStringLiteral("during")).toMap().value(QStringLiteral("notes")).toList().size(), 2);
        QCOMPARE(reading.noteIndexForBlock(QStringLiteral("B02")), 1);

        // generateChapterMap(false) updates chapterMap and marks chapters()[0].has_map = true
        reading.generateChapterMap(false);
        QTRY_VERIFY_WITH_TIMEOUT(mapGenCalls == 1 && !reading.mapLoading(), 2000);
        QCOMPARE(reading.chapterMap().value(QStringLiteral("sections")).toList().first().toMap()
                     .value(QStringLiteral("title")).toString(),
                 QStringLiteral("重算一节"));
        QVERIFY(reading.chapters().first().toMap().value(QStringLiteral("has_map")).toBool());
    }

    void readingControllerProfileOverrideFocusModeArrivalAndHref() {
        QTemporaryDir dir;
        QVERIFY(dir.isValid());
        QFile toml(dir.path() + QStringLiteral("/books.toml"));
        QVERIFY(toml.open(QIODevice::WriteOnly));
        toml.write("name = \"test\"\n");
        toml.close();

        QTcpServer srv;
        QVERIFY(srv.listen(QHostAddress::LocalHost, 0));
        const QString baseUrl = QStringLiteral("http://127.0.0.1:%1").arg(srv.serverPort());
        QObject::connect(&srv, &QTcpServer::newConnection, &srv, [&]() {
            while (QTcpSocket *sock = srv.nextPendingConnection()) {
                QObject::connect(sock, &QTcpSocket::readyRead, sock, [&, sock]() {
                    const QByteArray raw = sock->readAll();
                    const int headerEnd = raw.indexOf("\r\n\r\n");
                    if (headerEnd < 0)
                        return;
                    const QList<QByteArray> reqLine = raw.left(headerEnd).split('\n').first().trimmed().split(' ');
                    const QByteArray path = reqLine.size() > 1 ? reqLine.at(1) : QByteArray("/");
                    QByteArray respJson = "{}";
                    if (path == "/_desktop/ensure/reading") {
                        respJson = QJsonDocument(QJsonObject{{QStringLiteral("ok"), true},
                                                             {QStringLiteral("url"), baseUrl}})
                                       .toJson(QJsonDocument::Compact);
                    } else if (path == "/api/book/B0001") {
                        respJson = R"({"book":{"uid":"B0001","title":"甲书"},"chapters":[{"n":1,"title":"一"},{"n":2,"title":"二"}]})";
                    } else if (path == "/api/book/B0002") {
                        respJson = R"({"book":{"uid":"B0002","title":"乙书"},"chapters":[{"n":5,"title":"五"}]})";
                    } else if (path.startsWith("/api/chapter/B0001/2") && !path.endsWith("/companion") && !path.endsWith("/cached-tools")) {
                        respJson = R"({"chapter":{"n":2,"title":"二"},"blocks":[{"id":"B02","kind":"paragraph","text":"恒星坍缩"}],"reading_profile":{"read_type":"history","name":"历史书","post_tools":[{"kind":"diagram","key":"parallel_timeline","label":"时间轴"}]}})";
                    } else if (path.startsWith("/api/chapter/B0002/5") && !path.endsWith("/companion") && !path.endsWith("/cached-tools")) {
                        respJson = R"({"chapter":{"n":5,"title":"五"},"blocks":[{"id":"B04","kind":"paragraph","text":"脚注目标"}],"reading_profile":{"read_type":"social","name":"社会科学"}})";
                    } else if (path.endsWith("/companion")) {
                        respJson = R"({"companion":{}})";
                    } else if (path.endsWith("/cached-tools")) {
                        respJson = R"({"cached_tools":[]})";
                    }
                    const QByteArray http = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: "
                                            + QByteArray::number(respJson.size())
                                            + "\r\nConnection: close\r\n\r\n" + respJson;
                    sock->write(http);
                    sock->flush();
                    sock->disconnectFromHost();
                });
            }
        });

        Backend backend(dir.path() + QStringLiteral("/desktop.json"), new FakeFilePicker());
        backend.m_currentWorkspace = dir.path();
        backend.m_controlUrl = baseUrl;
        backend.m_gatewayReady = true;

        ReadingController reading(&backend);
        reading.openBook(QStringLiteral("B0001"), 2,
                         QVariantMap{{QStringLiteral("from"), QStringLiteral("search")},
                                     {QStringLiteral("query"), QStringLiteral("黑洞")},
                                     {QStringLiteral("hl"), QStringLiteral("坍缩")},
                                     {QStringLiteral("blockIds"), QStringList{QStringLiteral("B02")}}});
        QTRY_VERIFY_WITH_TIMEOUT(reading.activeReadType() == QStringLiteral("history"), 2000);

        // Arrival active & dismiss
        QVERIFY(reading.arrivalActive());
        QCOMPARE(reading.arrival().value(QStringLiteral("from")).toString(), QStringLiteral("search"));
        QCOMPARE(reading.arrival().value(QStringLiteral("query")).toString(), QStringLiteral("黑洞"));
        QCOMPARE(reading.arrival().value(QStringLiteral("hl")).toString(), QStringLiteral("坍缩"));
        QCOMPARE(reading.arrival().value(QStringLiteral("blockIds")).toStringList(),
                 QStringList{QStringLiteral("B02")});
        reading.dismissArrival();
        QVERIFY(!reading.arrivalActive());

        // Profile override -> philosophy, then clear restores history
        reading.setReadTypeOverride(QStringLiteral("philosophy"));
        QCOMPARE(reading.activeReadType(), QStringLiteral("philosophy"));
        QVERIFY(reading.effectiveProfile().value(QStringLiteral("overridden")).toBool());
        QStringList toolKeys;
        for (const QVariant &tv : reading.postTools())
            toolKeys.append(tv.toMap().value(QStringLiteral("key")).toString());
        QVERIFY(toolKeys.contains(QStringLiteral("argument_map")));
        QVERIFY(toolKeys.contains(QStringLiteral("lineage_dag")));
        QVERIFY(toolKeys.contains(QStringLiteral("term_contrast")));

        reading.setReadTypeOverride(QString());
        QCOMPARE(reading.activeReadType(), QStringLiteral("history"));
        QVERIFY(!reading.effectiveProfile().value(QStringLiteral("overridden")).toBool());

        // Focus mode saves and restores panel & sidebar states
        reading.setChapterPanelOpen(true);
        reading.setCompanionPanelOpen(true);
        backend.setSidebarCollapsed(false);
        reading.toggleFocusMode();
        QVERIFY(reading.focusMode());
        QVERIFY(!reading.chapterPanelOpen());
        QVERIFY(!reading.companionPanelOpen());
        QVERIFY(backend.sidebarCollapsed());
        reading.toggleFocusMode();
        QVERIFY(!reading.focusMode());
        QVERIFY(reading.chapterPanelOpen());
        QVERIFY(reading.companionPanelOpen());
        QVERIFY(!backend.sidebarCollapsed());

        // openHref parses footnote query + #blk-B04 fragment (note: stored as "srcN")
        QVERIFY(reading.openHref(QStringLiteral("/chapter/B0002/05?from=footnote&fn=3&src_n=01#blk-B04")));
        QTRY_VERIFY_WITH_TIMEOUT(reading.selectedUid() == QStringLiteral("B0002")
                                     && reading.selectedChapterNum() == 5
                                     && !reading.chapterBlocks().isEmpty(),
                                 2000);
        QVERIFY(reading.arrivalActive());
        QCOMPARE(reading.arrival().value(QStringLiteral("from")).toString(), QStringLiteral("footnote"));
        QCOMPARE(reading.arrival().value(QStringLiteral("fn")).toString(), QStringLiteral("3"));
        QCOMPARE(reading.arrival().value(QStringLiteral("srcN")).toString(), QStringLiteral("01"));
        QCOMPARE(reading.arrival().value(QStringLiteral("blockIds")).toStringList(),
                 QStringList{QStringLiteral("B04")});

        // SearchController::openCitation & searchInBook / clearBookScope
        SearchController search(&backend);
        QSignalSpy openBookSpy(&backend, &Backend::openBookRequested);
        search.openCitation(QVariantMap{
            {QStringLiteral("book"), QStringLiteral("B0001")},
            {QStringLiteral("path"), QStringLiteral("books/B0001/md/02_ch.md")},
            {QStringLiteral("quote"), QStringLiteral("恒星坍缩")},
            {QStringLiteral("block_id"), QStringLiteral("B02")},
        });
        QCOMPARE(openBookSpy.count(), 1);
        QCOMPARE(openBookSpy.first().at(0).toString(), QStringLiteral("B0001"));
        QCOMPARE(openBookSpy.first().at(1).toInt(), 2);
        const QVariantMap citArr = openBookSpy.first().at(2).toMap();
        QCOMPARE(citArr.value(QStringLiteral("from")).toString(), QStringLiteral("search"));
        QVERIFY(citArr.contains(QStringLiteral("query")));
        QCOMPARE(citArr.value(QStringLiteral("hl")).toString(), QStringLiteral("恒星坍缩"));
        QCOMPARE(citArr.value(QStringLiteral("blockIds")).toStringList(), QStringList{QStringLiteral("B02")});

        search.searchInBook(QStringLiteral("B0001"), QStringLiteral("测试书"), QString());
        QCOMPARE(search.scopedBookUid(), QStringLiteral("B0001"));
        QCOMPARE(search.scopedBookTitle(), QStringLiteral("测试书"));
        search.clearBookScope();
        QVERIFY(search.scopedBookUid().isEmpty());
        QVERIFY(search.scopedBookTitle().isEmpty());
    }

    void multiBlockSelectorDragsAndSelectsAcrossEditors() {
        QQmlEngine engine;
        QQmlComponent comp(&engine);
        comp.setData(
            "import QtQuick\n"
            "Window {\n"
            "    width: 480; height: 480; visible: true\n"
            "    Flickable {\n"
            "        id: flick\n"
            "        objectName: \"flick\"\n"
            "        anchors.fill: parent\n"
            "        contentWidth: width\n"
            "        contentHeight: col.height\n"
            "        Column {\n"
            "            id: col\n"
            "            width: 420; x: 20; y: 20; spacing: 16\n"
            "            TextEdit { objectName: \"ed0\"; width: 420; height: 60; wrapMode: TextEdit.Wrap; font.pixelSize: 16; selectByMouse: true; readOnly: true; text: \"第一段中文测试内容用于跨块拖拽选择验证甲乙丙丁\" }\n"
            "            TextEdit { objectName: \"ed1\"; width: 420; height: 60; wrapMode: TextEdit.Wrap; font.pixelSize: 16; selectByMouse: true; readOnly: true; text: \"第二段中文测试内容完整保留在选区中间戊己庚辛\" }\n"
            "            TextEdit { objectName: \"ed2\"; width: 420; height: 60; wrapMode: TextEdit.Wrap; font.pixelSize: 16; selectByMouse: true; readOnly: true; text: \"第三段中文测试内容作为跨块拖拽结束位置壬癸\" }\n"
            "        }\n"
            "    }\n"
            "}\n",
            QUrl());
        QVERIFY2(!comp.isError(), qPrintable(comp.errorString()));
        std::unique_ptr<QObject> rootObj(comp.create());
        auto *win = qobject_cast<QQuickWindow *>(rootObj.get());
        QVERIFY(win != nullptr);
        win->show();
        QCoreApplication::processEvents();

        auto *flick = win->findChild<QQuickItem *>(QStringLiteral("flick"));
        auto *ed0 = win->findChild<QQuickItem *>(QStringLiteral("ed0"));
        auto *ed1 = win->findChild<QQuickItem *>(QStringLiteral("ed1"));
        auto *ed2 = win->findChild<QQuickItem *>(QStringLiteral("ed2"));
        QVERIFY(flick && ed0 && ed1 && ed2);

        MultiBlockSelector selector;
        selector.setContainer(flick);
        selector.registerEditor(ed0, QStringLiteral("B01"), 0);
        selector.registerEditor(ed1, QStringLiteral("B02"), 1);
        selector.registerEditor(ed2, QStringLiteral("B03"), 2);

        QSignalSpy startedSpy(&selector, &MultiBlockSelector::multiSelectionStarted);
        QSignalSpy finishedSpy(&selector, &MultiBlockSelector::multiSelectionFinished);

        // 1. selectBlockRange(0, 2) joins all 3 blocks with "\n\n"
        selector.selectBlockRange(0, 2);
        QCOMPARE(finishedSpy.count(), 1);
        QCOMPARE(finishedSpy.first().at(0).toStringList(),
                 (QStringList{QStringLiteral("B01"), QStringLiteral("B02"), QStringLiteral("B03")}));
        const QString expectedAll = ed0->property("text").toString() + QStringLiteral("\n\n")
                                    + ed1->property("text").toString() + QStringLiteral("\n\n")
                                    + ed2->property("text").toString();
        QCOMPARE(finishedSpy.first().at(1).toString(), expectedAll);
        QVERIFY(selector.active());

        // 2. clearSelection() deselects all 3 editors
        selector.clearSelection();
        QVERIFY(!selector.active());
        QVERIFY(ed0->property("selectedText").toString().isEmpty());
        QVERIFY(ed1->property("selectedText").toString().isEmpty());
        QVERIFY(ed2->property("selectedText").toString().isEmpty());

        // 3. Synthetic mouse drag from middle of B01 -> B02 -> middle of B03
        finishedSpy.clear();
        QRectF r0, r2;
        QMetaObject::invokeMethod(ed0, "positionToRectangle", Qt::DirectConnection, Q_RETURN_ARG(QRectF, r0), Q_ARG(int, 6));
        QMetaObject::invokeMethod(ed2, "positionToRectangle", Qt::DirectConnection, Q_RETURN_ARG(QRectF, r2), Q_ARG(int, 8));
        const QPointF p0 = ed0->mapToScene(r0.center());
        const QPointF p1 = ed1->mapToScene(QPointF(ed1->width() * 0.5, ed1->height() * 0.4));
        const QPointF p2 = ed2->mapToScene(r2.center());

        QMouseEvent press(QEvent::MouseButtonPress, p0, p0, Qt::LeftButton, Qt::LeftButton, Qt::NoModifier);
        QCoreApplication::sendEvent(win, &press);
        QMouseEvent move1(QEvent::MouseMove, p1, p1, Qt::NoButton, Qt::LeftButton, Qt::NoModifier);
        QCoreApplication::sendEvent(win, &move1);
        QMouseEvent move2(QEvent::MouseMove, p2, p2, Qt::NoButton, Qt::LeftButton, Qt::NoModifier);
        QCoreApplication::sendEvent(win, &move2);
        QMouseEvent release(QEvent::MouseButtonRelease, p2, p2, Qt::LeftButton, Qt::NoButton, Qt::NoModifier);
        QCoreApplication::sendEvent(win, &release);

        QCOMPARE(startedSpy.count(), 1);
        QCOMPARE(finishedSpy.count(), 1);
        QCOMPARE(finishedSpy.first().at(0).toStringList(),
                 (QStringList{QStringLiteral("B01"), QStringLiteral("B02"), QStringLiteral("B03")}));
        const QString dragText = finishedSpy.first().at(1).toString();
        const QStringList parts = dragText.split(QStringLiteral("\n\n"));
        QCOMPARE(parts.size(), 3);
        const QString full0 = ed0->property("text").toString();
        const QString full1 = ed1->property("text").toString();
        const QString full2 = ed2->property("text").toString();
        QVERIFY(!parts.at(0).isEmpty() && parts.at(0).size() < full0.size() && full0.endsWith(parts.at(0)));
        QCOMPARE(parts.at(1), full1);
        QVERIFY(!parts.at(2).isEmpty() && parts.at(2).size() < full2.size() && full2.startsWith(parts.at(2)));

        selector.clearSelection();
        QVERIFY(!selector.active());
        QVERIFY(ed0->property("selectedText").toString().isEmpty());
        QVERIFY(ed1->property("selectedText").toString().isEmpty());
        QVERIFY(ed2->property("selectedText").toString().isEmpty());
    }

    void backendPersistsReaderZhView() {
        QTemporaryDir dir;
        QVERIFY(dir.isValid());
        const QString cfgPath = dir.path() + QStringLiteral("/desktop.json");
        {
            Backend b(cfgPath, new FakeFilePicker());
            QCOMPARE(b.readerZhView(), QStringLiteral("zh"));

            QSignalSpy spy(&b, &Backend::readerZhViewChanged);
            b.setReaderZhView(QStringLiteral("bilingual"));
            QCOMPARE(b.readerZhView(), QStringLiteral("bilingual"));
            QCOMPARE(spy.count(), 1);

            b.setReaderZhView(QStringLiteral("orig"));
            QCOMPARE(b.readerZhView(), QStringLiteral("orig"));
            QCOMPARE(spy.count(), 2);

            b.setReaderZhView(QStringLiteral("bogus-mode"));
            QCOMPARE(b.readerZhView(), QStringLiteral("zh"));
            QCOMPARE(spy.count(), 3);

            b.setReaderZhView(QStringLiteral("bilingual"));
            QCOMPARE(b.readerZhView(), QStringLiteral("bilingual"));
            QCOMPARE(spy.count(), 4);
        }
        {
            Backend b2(cfgPath, new FakeFilePicker());
            QCOMPARE(b2.readerZhView(), QStringLiteral("bilingual"));
            b2.setReaderZhView(QStringLiteral("orig"));
        }
        {
            Backend b3(cfgPath, new FakeFilePicker());
            QCOMPARE(b3.readerZhView(), QStringLiteral("orig"));
        }
    }

    void readingControllerZhHansOpenCcAndSseLlm() {
        QTemporaryDir dir;
        QVERIFY(dir.isValid());
        QFile toml(dir.path() + QStringLiteral("/books.toml"));
        QVERIFY(toml.open(QIODevice::WriteOnly));
        toml.write("name = \"test\"\n");
        toml.close();

        QTcpServer srv;
        QVERIFY(srv.listen(QHostAddress::LocalHost, 0));
        const QString baseUrl = QStringLiteral("http://127.0.0.1:%1").arg(srv.serverPort());

        int bookZhHansPostCount = 0;
        QString lastBookZhHansMode;
        int chapterDeleteCount = 0;
        int bookDeleteCount = 0;
        int bookStatusPolls = 0;
        int zhTextPostCount = 0;
        int chapterMetaRequests = 0;
        bool openCcDone = false;
        bool holdCancelStream = false;
        QPointer<QTcpSocket> heldCancelSock;

        auto writeJson = [](QTcpSocket *sock, int code, const QByteArray &statusText, const QByteArray &body) {
            const QByteArray http = "HTTP/1.1 " + QByteArray::number(code) + " " + statusText
                                    + "\r\nContent-Type: application/json\r\nContent-Length: "
                                    + QByteArray::number(body.size())
                                    + "\r\nConnection: close\r\n\r\n" + body;
            sock->write(http);
            sock->flush();
            sock->disconnectFromHost();
        };

        QObject::connect(&srv, &QTcpServer::newConnection, &srv, [&]() {
            while (QTcpSocket *sock = srv.nextPendingConnection()) {
                auto buf = std::make_shared<QByteArray>();
                QObject::connect(sock, &QTcpSocket::readyRead, sock, [&, sock, buf]() {
                    buf->append(sock->readAll());
                    const int headerEnd = buf->indexOf("\r\n\r\n");
                    if (headerEnd < 0)
                        return;
                    const QByteArray hdrs = buf->left(headerEnd);
                    int contentLen = 0;
                    for (const QByteArray &line : hdrs.split('\n')) {
                        if (line.toLower().startsWith("content-length:"))
                            contentLen = line.mid(15).trimmed().toInt();
                    }
                    if (buf->size() < headerEnd + 4 + contentLen)
                        return;
                    const QByteArray body = buf->mid(headerEnd + 4, contentLen);
                    const QList<QByteArray> reqLine = hdrs.split('\n').first().trimmed().split(' ');
                    const QByteArray method = reqLine.value(0);
                    const QByteArray path = reqLine.value(1);

                    if (path == "/_desktop/ensure/reading") {
                        writeJson(sock, 200, "OK",
                                  QJsonDocument(QJsonObject{{QStringLiteral("ok"), true},
                                                            {QStringLiteral("url"), baseUrl}})
                                      .toJson(QJsonDocument::Compact));
                    } else if (path == "/api/zh-hans/text" && method == "POST") {
                        ++zhTextPostCount;
                        writeJson(sock, 200, "OK",
                                  QJsonDocument(QJsonObject{{QStringLiteral("text"), QStringLiteral("繁转简高亮")}})
                                      .toJson(QJsonDocument::Compact));
                    } else if (path == "/api/book/B_HANT") {
                        writeJson(sock, 200, "OK",
                                  QJsonDocument(QJsonObject{
                                      {QStringLiteral("book"), QJsonObject{
                                          {QStringLiteral("uid"), QStringLiteral("B_HANT")},
                                          {QStringLiteral("title"), QStringLiteral("繁體書")},
                                          {QStringLiteral("zh_title"), openCcDone ? QStringLiteral("繁体书") : QString()},
                                          {QStringLiteral("language"), QStringLiteral("zh-Hant")},
                                      }},
                                      {QStringLiteral("chapters"), QJsonArray{
                                          QJsonObject{{QStringLiteral("n"), 1}, {QStringLiteral("title"), QStringLiteral("第一章")},
                                                      {QStringLiteral("has_zh_hans"), openCcDone},
                                                      {QStringLiteral("zh_hans_status"), openCcDone ? QStringLiteral("ready") : QStringLiteral("none")}}
                                      }}
                                  }).toJson(QJsonDocument::Compact));
                    } else if (path == "/api/chapter/B_HANT/1") {
                        ++chapterMetaRequests;
                        QJsonObject zhDoc{
                            {QStringLiteral("status"), QStringLiteral("ready")},
                            {QStringLiteral("method"), QStringLiteral("opencc")},
                            {QStringLiteral("title"), QStringLiteral("第一章简体")},
                            {QStringLiteral("done_blocks"), 1},
                            {QStringLiteral("total_blocks"), 1},
                            {QStringLiteral("running"), false},
                            {QStringLiteral("blocks"), QJsonObject{
                                {QStringLiteral("P1"), QJsonObject{{QStringLiteral("text"), QStringLiteral("这是繁转简高亮内容。")}, {QStringLiteral("status"), QStringLiteral("ok")}}}
                            }},
                        };
                        writeJson(sock, 200, "OK",
                                  QJsonDocument(QJsonObject{
                                      {QStringLiteral("chapter"), QJsonObject{{QStringLiteral("n"), 1}, {QStringLiteral("title"), QStringLiteral("第一章繁體")}}},
                                      {QStringLiteral("language"), QStringLiteral("zh-Hant")},
                                      {QStringLiteral("zh_hans"), zhDoc},
                                      {QStringLiteral("blocks"), QJsonArray{
                                          QJsonObject{{QStringLiteral("id"), QStringLiteral("P1")}, {QStringLiteral("kind"), QStringLiteral("paragraph")}, {QStringLiteral("text"), QStringLiteral("這是繁轉簡高亮內容。")}}
                                      }}
                                  }).toJson(QJsonDocument::Compact));
                    } else if (path == "/api/book/B_HANT/zh-hans" && method == "POST") {
                        ++bookZhHansPostCount;
                        const QJsonObject reqObj = QJsonDocument::fromJson(body).object();
                        lastBookZhHansMode = reqObj.value(QStringLiteral("mode")).toString();
                        openCcDone = true;
                        writeJson(sock, 200, "OK", R"({"status":"ready","mode":"opencc","done_chapters":1,"total_chapters":1})");
                    } else if (path == "/api/book/B_HANT/zh-hans/status") {
                        writeJson(sock, 200, "OK", R"({"status":"idle","done_chapters":0,"total_chapters":1})");
                    } else if (path == "/api/book/B_EN") {
                        writeJson(sock, 200, "OK",
                                  QJsonDocument(QJsonObject{
                                      {QStringLiteral("book"), QJsonObject{
                                          {QStringLiteral("uid"), QStringLiteral("B_EN")},
                                          {QStringLiteral("title"), QStringLiteral("English Book")},
                                          {QStringLiteral("language"), QStringLiteral("foreign")},
                                      }},
                                      {QStringLiteral("chapters"), QJsonArray{
                                          QJsonObject{{QStringLiteral("n"), 1}, {QStringLiteral("title"), QStringLiteral("Chapter 1")}},
                                          QJsonObject{{QStringLiteral("n"), 2}, {QStringLiteral("title"), QStringLiteral("Chapter 2")}},
                                      }}
                                  }).toJson(QJsonDocument::Compact));
                    } else if (path == "/api/chapter/B_EN/1") {
                        writeJson(sock, 200, "OK",
                                  QJsonDocument(QJsonObject{
                                      {QStringLiteral("chapter"), QJsonObject{{QStringLiteral("n"), 1}, {QStringLiteral("title"), QStringLiteral("Chapter 1")}}},
                                      {QStringLiteral("language"), QStringLiteral("foreign")},
                                      {QStringLiteral("zh_hans"), QJsonObject{{QStringLiteral("status"), QStringLiteral("none")}}},
                                      {QStringLiteral("blocks"), QJsonArray{
                                          QJsonObject{{QStringLiteral("id"), QStringLiteral("P1")}, {QStringLiteral("kind"), QStringLiteral("paragraph")}, {QStringLiteral("text"), QStringLiteral("First paragraph.")}},
                                          QJsonObject{{QStringLiteral("id"), QStringLiteral("P2")}, {QStringLiteral("kind"), QStringLiteral("paragraph")}, {QStringLiteral("text"), QStringLiteral("Second paragraph.")}},
                                      }}
                                  }).toJson(QJsonDocument::Compact));
                    } else if (path == "/api/chapter/B_EN/1/zh-hans" && method == "POST") {
                        if (holdCancelStream) {
                            sock->write("HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nCache-Control: no-cache\r\nConnection: close\r\n\r\n");
                            sock->write("event: start\ndata: {\"total_chunks\":3,\"total_blocks\":6}\n\n");
                            sock->flush();
                            heldCancelSock = sock;
                            return;
                        }
                        sock->write("HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nCache-Control: no-cache\r\nConnection: close\r\n\r\n");
                        sock->write("event: start\ndata: {\"total_chunks\":2,\"total_blocks\":2}\n\n");
                        sock->flush();
                        QTimer::singleShot(40, sock, [sock]() {
                            sock->write("event: chunk_done\ndata: {\"chunk_index\":1,\"total_chunks\":2,\"done_blocks\":1,\"total_blocks\":2,\"title\":\"第一章译名\",\"blocks\":{\"P1\":{\"text\":\"第一段译文。\",\"status\":\"ok\"}}}\n\n");
                            sock->flush();
                        });
                        QTimer::singleShot(110, sock, [sock]() {
                            sock->write("event: done\ndata: {\"status\":\"ready\",\"method\":\"llm\",\"title\":\"第一章译名\",\"done_blocks\":2,\"total_blocks\":2,\"blocks\":{\"P1\":{\"text\":\"第一段译文。\",\"status\":\"ok\"},\"P2\":{\"text\":\"第二段译文。\",\"status\":\"ok\"}}}\n\n");
                            sock->flush();
                            sock->disconnectFromHost();
                        });
                    } else if (path == "/api/chapter/B_EN/1/zh-hans" && method == "DELETE") {
                        ++chapterDeleteCount;
                        writeJson(sock, 200, "OK", R"({"ok":true})");
                    } else if (path == "/api/book/B_EN/zh-hans/estimate") {
                        writeJson(sock, 200, "OK", R"({"uid":"B_EN","language":"foreign","recommended_mode":"llm","total_chapters":2,"done_chapters":0,"pending_chapters":2,"pending_chars":12000,"estimated_chunks":8,"running":false,"book_status":"none"})");
                    } else if (path == "/api/book/B_EN/zh-hans" && method == "POST") {
                        ++bookZhHansPostCount;
                        writeJson(sock, 202, "Accepted", R"({"async":true,"status":"running","mode":"llm","current_chapter":1,"done_chapters":0,"total_chapters":2,"current_done_blocks":0,"current_total_blocks":2})");
                    } else if (path == "/api/book/B_EN/zh-hans" && method == "DELETE") {
                        ++bookDeleteCount;
                        writeJson(sock, 200, "OK", R"({"ok":true})");
                    } else if (path == "/api/book/B_EN/zh-hans/status") {
                        ++bookStatusPolls;
                        if (bookStatusPolls <= 2) {
                            writeJson(sock, 200, "OK", R"({"status":"running","mode":"llm","current_chapter":2,"done_chapters":1,"total_chapters":2,"current_done_blocks":1,"current_total_blocks":2,"chapters":{"1":{"status":"ready"},"2":{"status":"running"}}})");
                        } else {
                            writeJson(sock, 200, "OK", R"({"status":"done","mode":"llm","current_chapter":0,"done_chapters":2,"total_chapters":2,"chapters":{"1":{"status":"ready"},"2":{"status":"ready"}}})");
                        }
                    } else if (path.endsWith("/companion")) {
                        writeJson(sock, 200, "OK", R"({"companion":{}})");
                    } else if (path.endsWith("/cached-tools")) {
                        writeJson(sock, 200, "OK", R"({"cached_tools":[]})");
                    } else {
                        writeJson(sock, 200, "OK", R"({})");
                    }
                });
            }
        });

        Backend backend(dir.path() + QStringLiteral("/desktop.json"), new FakeFilePicker());
        backend.m_currentWorkspace = dir.path();
        backend.m_controlUrl = baseUrl;
        backend.m_gatewayReady = true;
        ReadingController rc(&backend);

        // 1. Traditional Chinese chapter + arrival hl conversion + OpenCC whole-book convert
        QVariantMap arrival{{QStringLiteral("from"), QStringLiteral("search")},
                            {QStringLiteral("hl"), QStringLiteral("繁轉簡高亮")},
                            {QStringLiteral("blockIds"), QStringList{QStringLiteral("P1")}}};
        rc.openBook(QStringLiteral("B_HANT"), 1, arrival);
        QTRY_COMPARE_WITH_TIMEOUT(rc.chapterLanguage(), QStringLiteral("zh-Hant"), 2000);
        QCOMPARE(rc.effectiveZhViewMode(), QStringLiteral("zh"));
        QCOMPARE(rc.zhHansTitle(), QStringLiteral("第一章简体"));
        QVERIFY(rc.hasZhBlock(QStringLiteral("P1")));
        QCOMPARE(rc.zhBlockFor(QStringLiteral("P1")).value(QStringLiteral("text")).toString(),
                 QStringLiteral("这是繁转简高亮内容。"));
        QTRY_COMPARE_WITH_TIMEOUT(rc.arrivalHlZh(), QStringLiteral("繁转简高亮"), 2000);
        QVERIFY(zhTextPostCount >= 1);

        const int prevMeta = chapterMetaRequests;
        rc.convertChapterZhHans(QStringLiteral("auto"), false);
        QTRY_COMPARE_WITH_TIMEOUT(lastBookZhHansMode, QStringLiteral("opencc"), 2000);
        QTRY_VERIFY_WITH_TIMEOUT(chapterMetaRequests > prevMeta, 2000);
        QTRY_COMPARE_WITH_TIMEOUT(rc.currentBook().value(QStringLiteral("zh_title")).toString(),
                                  QStringLiteral("繁体书"), 2000);

        // 2. Foreign chapter SSE streaming translation (start -> chunk_done -> done)
        rc.openBook(QStringLiteral("B_EN"), 1);
        QTRY_COMPARE_WITH_TIMEOUT(rc.chapterLanguage(), QStringLiteral("foreign"), 2000);
        QCOMPARE(rc.effectiveZhViewMode(), QStringLiteral("orig"));

        bool sawMidChunk = false;
        QString midProgress;
        QObject::connect(&rc, &ReadingController::zhHansChanged, &rc, [&]() {
            if (rc.zhHansRunning() && rc.hasZhBlock(QStringLiteral("P1")) && !rc.hasZhBlock(QStringLiteral("P2"))) {
                sawMidChunk = true;
                midProgress = rc.zhHansProgressText();
            }
        });
        rc.convertChapterZhHans(QStringLiteral("llm"), false);
        QTRY_VERIFY_WITH_TIMEOUT(sawMidChunk, 2000);
        QVERIFY2(midProgress.contains(QStringLiteral("1/2")), qPrintable(midProgress));
        QTRY_COMPARE_WITH_TIMEOUT(rc.zhHansStatus(), QStringLiteral("ready"), 2000);
        QVERIFY(!rc.zhHansRunning());
        QCOMPARE(rc.effectiveZhViewMode(), QStringLiteral("zh"));
        QCOMPARE(rc.zhHansTitle(), QStringLiteral("第一章译名"));
        QVERIFY(rc.hasZhBlock(QStringLiteral("P2")));
        QCOMPARE(rc.chapters().first().toMap().value(QStringLiteral("has_zh_hans")).toBool(), true);

        // 3. Cancel active SSE translation cleanly with zero QIODevice::read warnings
        static QStringList qtWarnings;
        qtWarnings.clear();
        QtMessageHandler prevHandler = qInstallMessageHandler([](QtMsgType, const QMessageLogContext &, const QString &msg) {
            if (msg.contains(QStringLiteral("QIODevice::read")))
                qtWarnings.append(msg);
        });
        holdCancelStream = true;
        rc.convertChapterZhHans(QStringLiteral("llm"), true);
        QTRY_VERIFY_WITH_TIMEOUT(heldCancelSock != nullptr, 2000);
        rc.cancelChapterZhHans();
        QTRY_COMPARE_WITH_TIMEOUT(chapterDeleteCount, 1, 2000);
        QVERIFY(!rc.zhHansRunning());
        holdCancelStream = false;
        if (heldCancelSock)
            heldCancelSock->disconnectFromHost();
        QTest::qWait(50);
        qInstallMessageHandler(prevHandler);
        QVERIFY2(qtWarnings.isEmpty(), qPrintable(qtWarnings.join(QLatin1Char('\n'))));

        // 4. Whole-book estimate + HTTP 202 async job + polling to completion
        QSignalSpy estSpy(&rc, &ReadingController::zhHansEstimateReady);
        rc.fetchBookZhHansEstimate();
        QTRY_COMPARE_WITH_TIMEOUT(estSpy.count(), 1, 2000);
        QCOMPARE(rc.zhHansEstimate().value(QStringLiteral("pending_chapters")).toInt(), 2);
        QCOMPARE(rc.zhHansEstimate().value(QStringLiteral("estimated_chunks")).toInt(), 8);

        bookStatusPolls = 1; // next poll returns running, following returns done
        rc.startBookZhHans(QStringLiteral("llm"), false);
        QTRY_VERIFY_WITH_TIMEOUT(rc.zhHansBookRunning(), 2000);
        QTRY_VERIFY_WITH_TIMEOUT(!rc.zhHansBookRunning(), 6000);
        QVERIFY(bookStatusPolls >= 3);
        QCOMPARE(rc.zhHansBookStatus().value(QStringLiteral("status")).toString(), QStringLiteral("done"));
    }

    void mainWindowLoadsWithoutQmlWarnings() {
        QTemporaryDir dir;
        QVERIFY(dir.isValid());
        QFile toml(dir.path() + QStringLiteral("/books.toml"));
        QVERIFY(toml.open(QIODevice::WriteOnly));
        toml.write("name = \"test\"\n");
        toml.close();
        QQuickStyle::setStyle(QStringLiteral("Material"));

        QTcpServer srv;
        QVERIFY(srv.listen(QHostAddress::LocalHost, 0));
        const QString baseUrl = QStringLiteral("http://127.0.0.1:%1").arg(srv.serverPort());
        QObject::connect(&srv, &QTcpServer::newConnection, &srv, [&]() {
            while (QTcpSocket *sock = srv.nextPendingConnection()) {
                QObject::connect(sock, &QTcpSocket::readyRead, sock, [&, sock]() {
                    const QByteArray raw = sock->readAll();
                    const int headerEnd = raw.indexOf("\r\n\r\n");
                    if (headerEnd < 0)
                        return;
                    const QList<QByteArray> reqLine = raw.left(headerEnd).split('\n').first().trimmed().split(' ');
                    const QByteArray path = reqLine.size() > 1 ? reqLine.at(1) : QByteArray("/");
                    QByteArray respJson = "{}";
                    if (path == "/_desktop/ensure/reading") {
                        respJson = QJsonDocument(QJsonObject{{QStringLiteral("ok"), true},
                                                             {QStringLiteral("url"), baseUrl}})
                                       .toJson(QJsonDocument::Compact);
                    } else if (path == "/api/book/B0001") {
                        respJson = R"({"book":{"uid":"B0001","title":"全块类型测试书","author":"作者"},"chapters":[{"n":1,"title":"第一章","has_map":true}]})";
                    } else if (path == "/api/chapter/B0001/1") {
                        respJson = QJsonDocument(QJsonObject{
                            {QStringLiteral("chapter"), QJsonObject{{QStringLiteral("n"), 1}, {QStringLiteral("title"), QStringLiteral("第一章")}}},
                            {QStringLiteral("blocks"), QJsonArray{
                                QJsonObject{{QStringLiteral("id"), QStringLiteral("H1")}, {QStringLiteral("kind"), QStringLiteral("heading")}, {QStringLiteral("level"), 1}, {QStringLiteral("text"), QStringLiteral("一级标题")}},
                                QJsonObject{{QStringLiteral("id"), QStringLiteral("H2")}, {QStringLiteral("kind"), QStringLiteral("heading")}, {QStringLiteral("level"), 2}, {QStringLiteral("text"), QStringLiteral("二级标题")}},
                                QJsonObject{{QStringLiteral("id"), QStringLiteral("H3")}, {QStringLiteral("kind"), QStringLiteral("heading")}, {QStringLiteral("level"), 3}, {QStringLiteral("text"), QStringLiteral("三级标题")}},
                                QJsonObject{{QStringLiteral("id"), QStringLiteral("H4")}, {QStringLiteral("kind"), QStringLiteral("heading")}, {QStringLiteral("level"), 4}, {QStringLiteral("text"), QStringLiteral("四级标题")}},
                                QJsonObject{{QStringLiteral("id"), QStringLiteral("P1")}, {QStringLiteral("kind"), QStringLiteral("paragraph")}, {QStringLiteral("text"), QStringLiteral("包含经筵与脚注的正文段落。")},
                                            {QStringLiteral("fn_refs"), QJsonArray{QJsonObject{{QStringLiteral("marker"), QStringLiteral("1")}, {QStringLiteral("target_block"), QStringLiteral("FN1")}, {QStringLiteral("text"), QStringLiteral("脚注预览内容")}}}}},
                                QJsonObject{{QStringLiteral("id"), QStringLiteral("L1")}, {QStringLiteral("kind"), QStringLiteral("list")},
                                            {QStringLiteral("items"), QJsonArray{QStringLiteral("列表项一"), QStringLiteral("列表项二")}},
                                            {QStringLiteral("item_fn_refs"), QJsonArray{QJsonArray{QJsonObject{{QStringLiteral("marker"), QStringLiteral("1")}, {QStringLiteral("target_block"), QStringLiteral("FN1")}}}, QJsonArray{}}}},
                                QJsonObject{{QStringLiteral("id"), QStringLiteral("T1")}, {QStringLiteral("kind"), QStringLiteral("table")},
                                            {QStringLiteral("head"), QJsonArray{QStringLiteral("列A"), QStringLiteral("列B")}},
                                            {QStringLiteral("rows"), QJsonArray{QJsonArray{QStringLiteral("值1"), QStringLiteral("值2")}}}},
                                QJsonObject{{QStringLiteral("id"), QStringLiteral("Q1")}, {QStringLiteral("kind"), QStringLiteral("quote")}, {QStringLiteral("text"), QStringLiteral("这是一段引用原文。")}},
                                QJsonObject{{QStringLiteral("id"), QStringLiteral("FN1")}, {QStringLiteral("kind"), QStringLiteral("footnote")}, {QStringLiteral("marker"), QStringLiteral("1")},
                                            {QStringLiteral("text"), QStringLiteral("这里是脚注正文说明。")},
                                            {QStringLiteral("ref_blocks"), QJsonArray{QStringLiteral("P1")}}},
                                QJsonObject{{QStringLiteral("id"), QStringLiteral("C1")}, {QStringLiteral("kind"), QStringLiteral("code")}, {QStringLiteral("text"), QStringLiteral("int main() { return 0; }")}},
                            }},
                            {QStringLiteral("reading_profile"), QJsonObject{{QStringLiteral("read_type"), QStringLiteral("history")}}},
                            {QStringLiteral("language"), QStringLiteral("foreign")},
                            {QStringLiteral("zh_hans"), QJsonObject{
                                {QStringLiteral("status"), QStringLiteral("ready")},
                                {QStringLiteral("method"), QStringLiteral("llm")},
                                {QStringLiteral("title"), QStringLiteral("第一章（简体）")},
                                {QStringLiteral("done_blocks"), 4},
                                {QStringLiteral("total_blocks"), 4},
                                {QStringLiteral("running"), false},
                                {QStringLiteral("companion_needs_refresh"), true},
                                {QStringLiteral("blocks"), QJsonObject{
                                    {QStringLiteral("P1"), QJsonObject{
                                        {QStringLiteral("text"), QStringLiteral("包含经筵与脚注的简体正文段落。")},
                                        {QStringLiteral("status"), QStringLiteral("ok")},
                                        {QStringLiteral("fn_offsets"), QJsonArray{12}},
                                        {QStringLiteral("fn_previews"), QJsonArray{QStringLiteral("简体脚注预览内容")}},
                                    }},
                                    {QStringLiteral("L1"), QJsonObject{
                                        {QStringLiteral("items"), QJsonArray{QStringLiteral("简体列表项一"), QStringLiteral("简体列表项二")}},
                                        {QStringLiteral("status"), QStringLiteral("ok")},
                                        {QStringLiteral("item_fn_offsets"), QJsonArray{QJsonArray{5}, QJsonArray{}}},
                                        {QStringLiteral("item_fn_previews"), QJsonArray{QJsonArray{QStringLiteral("列表简体注")}, QJsonArray{}}},
                                    }},
                                    {QStringLiteral("T1"), QJsonObject{
                                        {QStringLiteral("head"), QJsonArray{QStringLiteral("甲列"), QStringLiteral("乙列")}},
                                        {QStringLiteral("rows"), QJsonArray{QJsonArray{QStringLiteral("简1"), QStringLiteral("简2")}}},
                                        {QStringLiteral("status"), QStringLiteral("ok")},
                                    }},
                                    {QStringLiteral("Q1"), QJsonObject{
                                        {QStringLiteral("status"), QStringLiteral("refused")},
                                        {QStringLiteral("reason"), QStringLiteral("policy")},
                                    }},
                                }},
                            }},
                            {QStringLiteral("chapter_map"), QJsonObject{
                                {QStringLiteral("supported"), true},
                                {QStringLiteral("sections"), QJsonArray{QJsonObject{{QStringLiteral("title"), QStringLiteral("第一节")}, {QStringLiteral("block_ids"), QJsonArray{QStringLiteral("P1")}}}}},
                                {QStringLiteral("terms"), QJsonArray{QJsonObject{{QStringLiteral("term"), QStringLiteral("经筵")}, {QStringLiteral("definition"), QStringLiteral("御前讲学")}}}},
                            }},
                        }).toJson(QJsonDocument::Compact);
                    } else if (path == "/api/chapter/B0001/2") {
                        respJson = R"({"chapter":{"n":2,"title":"第二章"},"blocks":[{"id":"P2_1","kind":"paragraph","text":"第二章第一段正文。"},{"id":"P2_2","kind":"paragraph","text":"第二章第二段正文。"},{"id":"P2_3","kind":"paragraph","text":"第二章第三段正文。"}]})";
                    } else if (path.endsWith("/companion")) {
                        respJson = R"({"companion":{}})";
                    } else if (path.endsWith("/cached-tools")) {
                        respJson = R"({"cached_tools":[]})";
                    } else if (path == "/api/records") {
                        respJson = R"({"logs":[],"summary":{}})";
                    } else if (path == "/api/shelf") {
                        respJson = R"({"books":[{"uid":"B0001","title":"全块类型测试书","author":"作者","chapters":2,"chars":10000,"reading_status":"reading","last_chapter":1,"last_read_at":"2026-12-30T10:00:00Z","packs":1},{"uid":"B0002","title":"已读书籍","author":"乙","chapters":5,"chars":20000,"reading_status":"finished","last_chapter":5,"finished_at":"2026-12-28T09:00:00Z","packs":0}],"recent":[{"uid":"B0001","n":"1","title":"第一章","book_title":"全块类型测试书","chapters":2},{"uid":"B0002","n":"5","title":"终章","book_title":"已读书籍","chapters":5}],"stats":{}})";
                    } else if (path == "/api/reading-history") {
                        respJson = R"({"summary":{"finished_books":1,"reading_books":1,"total_books":2,"total_read_chapters":6,"finished_this_month":1},"items":[{"uid":"B0002","title":"已读书籍","author":"乙","chapters":5,"status":"finished","last_chapter":5,"last_chapter_title":"终章","read_chapters_count":5,"finished_at":"2026-12-28T09:00:00Z"},{"uid":"B0001","title":"全块类型测试书","author":"作者","chapters":2,"status":"reading","last_chapter":1,"last_chapter_title":"第一章","read_chapters_count":1,"last_read_at":"2026-12-30T10:00:00Z"}]})";
                    } else if (path.startsWith("/api/reading-progress/")) {
                        respJson = R"({"ok":true,"uid":"B0001","progress":{"uid":"B0001","status":"reading","last_chapter":1,"last_block_id":"","read_chapters":[1],"started_at":"2026-12-30T10:00:00Z","last_read_at":"2026-12-30T10:00:00Z","finished_at":""}})";
                    }
                    const QByteArray http = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: "
                                            + QByteArray::number(respJson.size())
                                            + "\r\nConnection: close\r\n\r\n" + respJson;
                    sock->write(http);
                    sock->flush();
                    sock->disconnectFromHost();
                });
            }
        });

        Theme theme(dir.path() + QStringLiteral("/no-omarchy"), nullptr, {}, {}, false);
        Backend backend(dir.path() + QStringLiteral("/desktop.json"), new FakeFilePicker());
        backend.m_currentWorkspace = dir.path();
        backend.m_controlUrl = baseUrl;
        backend.m_gatewayReady = true;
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

        // Exercise all native top-level tabs and ops/reading sub-views.
        for (const QString &tab : {QStringLiteral("search"), QStringLiteral("reading"),
                                   QStringLiteral("daily"), QStringLiteral("ops"),
                                   QStringLiteral("mobile"), QStringLiteral("home")}) {
            backend.switchTab(tab);
            QCOMPARE(backend.activeTab(), tab);
        }
        for (const QString &tab : {QStringLiteral("overview"), QStringLiteral("import"),
                                   QStringLiteral("split"), QStringLiteral("pipeline")}) {
            opsModel.openSection(tab);
            QCOMPARE(opsModel.subTab(), QStringLiteral("pipeline"));
        }
        for (const QString &tab : {QStringLiteral("ledger"), QStringLiteral("maintain"),
                                   QStringLiteral("logs")}) {
            opsModel.openSection(tab);
            QCOMPARE(opsModel.subTab(), tab);
        }
        opsModel.openSection(QStringLiteral("mobile"));
        QCOMPARE(backend.activeTab(), QStringLiteral("mobile"));
        opsModel.openSection(QStringLiteral("ledger"), QStringLiteral("retire"));
        opsModel.openSection(QStringLiteral("ledger"), QStringLiteral("cold"));
        opsModel.openSection(QStringLiteral("ledger"), QStringLiteral("ledger"));
        opsModel.openSection(QStringLiteral("split"), QStringLiteral("split"));
        opsModel.openSection(QStringLiteral("split"), QStringLiteral("docs"));
        opsModel.openSection(QStringLiteral("split"), QStringLiteral("pdf"));
        opsModel.openSection(QStringLiteral("split"), QStringLiteral("manual"));
        opsModel.openSection(QStringLiteral("overview"));
        QCOMPARE(opsModel.subTab(), QStringLiteral("pipeline"));

        // Exercise ReadingPage with populated chapter containing all block kinds & new reader UI states
        backend.switchTab(QStringLiteral("reading"));
        readingModel.openBook(QStringLiteral("B0001"), 1);
        QTRY_VERIFY_WITH_TIMEOUT(readingModel.chapterBlocks().size() == 10, 2000);
        QCoreApplication::processEvents();
        QTest::qWait(80);

        readingModel.setSpineTab(QStringLiteral("map"));
        QCoreApplication::processEvents();
        readingModel.setSpineTab(QStringLiteral("terms"));
        QCoreApplication::processEvents();
        readingModel.setSpineTab(QStringLiteral("toc"));
        QCoreApplication::processEvents();
        readingModel.toggleFocusMode();
        QCoreApplication::processEvents();
        readingModel.toggleFocusMode();
        QCoreApplication::processEvents();
        for (const QString &pt : {QStringLiteral("warm"), QStringLiteral("cold"),
                                  QStringLiteral("night"), QStringLiteral("auto")}) {
            backend.setReaderPaperTheme(pt);
            QCoreApplication::processEvents();
        }
        backend.setReaderMeasure(780);
        backend.setReaderInlineMarks(false);
        QCoreApplication::processEvents();

        readingModel.setViewMode(QStringLiteral("catalog"));
        readingModel.setViewMode(QStringLiteral("records"));
        QCoreApplication::processEvents();
        if (QObject *rv = win->findChild<QObject *>(QStringLiteral("readingRecordsView"))) {
            rv->setProperty("subTab", QStringLiteral("history"));
            QCoreApplication::processEvents();
            rv->setProperty("historyFilter", QStringLiteral("finished"));
            QCoreApplication::processEvents();
            rv->setProperty("historyFilter", QStringLiteral("reading"));
            QCoreApplication::processEvents();
            rv->setProperty("historyFilter", QStringLiteral("all"));
            rv->setProperty("subTab", QStringLiteral("ops"));
            QCoreApplication::processEvents();
            rv->setProperty("subTab", QStringLiteral("history"));
            QCoreApplication::processEvents();
        } else {
            QFAIL("readingRecordsView not found");
        }
        readingModel.setViewMode(QStringLiteral("reader"));
        // Exercise zh / bilingual / orig switching and single-paragraph peek
        for (const QString &zm : {QStringLiteral("zh"), QStringLiteral("bilingual"),
                                  QStringLiteral("orig"), QStringLiteral("zh")}) {
            readingModel.setZhViewMode(zm);
            QCoreApplication::processEvents();
        }
        if (QObject *rp = win->findChild<QObject *>(QStringLiteral("readingPage"))) {
            QMetaObject::invokeMethod(rp, "toggleOrigExpanded", Q_ARG(QVariant, QStringLiteral("P1")));
            QCoreApplication::processEvents();
            QMetaObject::invokeMethod(rp, "toggleOrigExpanded", Q_ARG(QVariant, QStringLiteral("P1")));
            QCoreApplication::processEvents();
        }
        if (QObject *estDlg = win->findChild<QObject *>(QStringLiteral("bookZhHansEstimateDialog"))) {
            QMetaObject::invokeMethod(estDlg, "open");
            QCoreApplication::processEvents();
            QMetaObject::invokeMethod(estDlg, "close");
            QCoreApplication::processEvents();
        }
        // Verify same-book progress updates do NOT jump scroll back to top,
        // while switching chapters DOES reset readerFlickable scroll position to top (0).
        if (QObject *rf = win->findChild<QObject *>(QStringLiteral("readerFlickable"))) {
            rf->setProperty("contentY", 260.0);
            QCoreApplication::processEvents();
            QVERIFY(rf->property("contentY").toDouble() > 0.0);

            // Simulate debounced progress sync emitting bookChanged() on the same book
            readingModel.recordChapterProgress(QStringLiteral("B0001"), 1, QStringLiteral("P1"));
            QCoreApplication::processEvents();
            QTest::qWait(80);
            QVERIFY2(rf->property("contentY").toDouble() >= 250.0,
                     "Same-book progress update must not reset scroll position to top");

            readingModel.selectChapter(2);
            QTRY_VERIFY_WITH_TIMEOUT(readingModel.selectedChapterNum() == 2 && readingModel.chapterBlocks().size() == 3, 2000);
            QCoreApplication::processEvents();
            QTest::qWait(40);
            QCOMPARE(rf->property("contentY").toDouble(), 0.0);
            readingModel.selectChapter(1);
            QTRY_VERIFY_WITH_TIMEOUT(readingModel.selectedChapterNum() == 1 && readingModel.chapterBlocks().size() == 10, 2000);
            QCoreApplication::processEvents();
        } else {
            QFAIL("readerFlickable not found");
        }

        readingModel.setViewMode(QStringLiteral("shelf"));
        readingModel.refreshShelf();
        QTRY_VERIFY_WITH_TIMEOUT(readingModel.shelfBooks().size() == 2, 2000);
        for (const QString &sf : {QStringLiteral("reading"), QStringLiteral("finished"),
                                  QStringLiteral("notes"), QStringLiteral("all")}) {
            readingModel.setShelfStatusFilter(sf);
            QCoreApplication::processEvents();
        }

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

    void shelfListModelFiltersAndPrecomputesRoles() {
        ShelfListModel model;
        const QVariantList books = {
            QVariantMap{
                {QStringLiteral("uid"), QStringLiteral("B0001")},
                {QStringLiteral("title"), QStringLiteral("21世紀的21堂課")},
                {QStringLiteral("zh_title"), QStringLiteral("21世纪的21堂课")},
                {QStringLiteral("author"), QStringLiteral("哈拉瑞")},
                {QStringLiteral("subject"), QStringLiteral("社会科学")},
                {QStringLiteral("chapters"), 29},
                {QStringLiteral("chars"), 152000},
                {QStringLiteral("zh_hans_summary"), QVariantMap{{QStringLiteral("done_chapters"), 29},
                                                                {QStringLiteral("total_chapters"), 29}}},
            },
            QVariantMap{
                {QStringLiteral("uid"), QStringLiteral("B0007")},
                {QStringLiteral("title"), QStringLiteral("Crimson Kings")},
                {QStringLiteral("author"), QStringLiteral("")},
                {QStringLiteral("subject"), QStringLiteral("想象文学")},
                {QStringLiteral("chapters"), 36},
                {QStringLiteral("chars"), 8500},
                {QStringLiteral("zh_hans_summary"), QVariantMap{{QStringLiteral("done_chapters"), 5},
                                                                {QStringLiteral("total_chapters"), 36}}},
            },
        };

        model.setBooks(books, QStringLiteral("B0001"), QStringLiteral("03"), true);
        QCOMPARE(model.count(), 2);
        QCOMPARE(model.data(model.index(0), ShelfListModel::DisplayTitleRole).toString(),
                 QStringLiteral("21世纪的21堂课"));
        QCOMPARE(model.data(model.index(0), ShelfListModel::MetaTextRole).toString(),
                 QStringLiteral("29 章 · 15.2 万字"));
        QCOMPARE(model.data(model.index(0), ShelfListModel::ZhBadgeRole).toString(),
                 QStringLiteral("简"));
        QCOMPARE(model.data(model.index(0), ShelfListModel::RecentLabelRole).toString(),
                 QStringLiteral("读至第 03 章"));
        QVERIFY(model.data(model.index(0), ShelfListModel::CoverTopRole).value<QColor>().isValid());

        QCOMPARE(model.data(model.index(1), ShelfListModel::AuthorRole).toString(),
                 QStringLiteral("未知作者"));
        QCOMPARE(model.data(model.index(1), ShelfListModel::MetaTextRole).toString(),
                 QStringLiteral("36 章 · 8500 字"));
        QCOMPARE(model.data(model.index(1), ShelfListModel::ZhBadgeRole).toString(),
                 QStringLiteral("简 5/36"));
        QCOMPARE(model.data(model.index(1), ShelfListModel::RecentLabelRole).toString(), QString());

        // Switching preferZhTitle updates displayTitle in-place without dropping rows
        model.setPreferZhTitle(false);
        QCOMPARE(model.data(model.index(0), ShelfListModel::DisplayTitleRole).toString(),
                 QStringLiteral("21世紀的21堂課"));
        model.setPreferZhTitle(true);

        // Filtering matches Simplified zh_title as well as original title / uid
        model.setQuery(QStringLiteral("21世纪"));
        QCOMPARE(model.count(), 1);
        QCOMPARE(model.data(model.index(0), ShelfListModel::UidRole).toString(), QStringLiteral("B0001"));

        model.setQuery(QStringLiteral("crimson"));
        QCOMPARE(model.count(), 1);
        QCOMPARE(model.data(model.index(0), ShelfListModel::UidRole).toString(), QStringLiteral("B0007"));

        model.setQuery(QString());
        QCOMPARE(model.count(), 2);

        // Status filtering, counts, descending time sort, progressRatio, statusBadge, updateBookProgress
        const QVariantList progressBooks = {
            QVariantMap{
                {QStringLiteral("uid"), QStringLiteral("B0001")},
                {QStringLiteral("title"), QStringLiteral("在读旧书")},
                {QStringLiteral("chapters"), 10},
                {QStringLiteral("chars"), 50000},
                {QStringLiteral("reading_status"), QStringLiteral("reading")},
                {QStringLiteral("last_chapter"), 3},
                {QStringLiteral("last_read_at"), QStringLiteral("2026-12-20T08:00:00Z")},
                {QStringLiteral("packs"), 2},
            },
            QVariantMap{
                {QStringLiteral("uid"), QStringLiteral("B0002")},
                {QStringLiteral("title"), QStringLiteral("在读新书")},
                {QStringLiteral("chapters"), 20},
                {QStringLiteral("chars"), 80000},
                {QStringLiteral("reading_status"), QStringLiteral("reading")},
                {QStringLiteral("last_chapter"), 5},
                {QStringLiteral("last_read_at"), QStringLiteral("2026-12-29T12:00:00Z")},
                {QStringLiteral("packs"), 0},
            },
            QVariantMap{
                {QStringLiteral("uid"), QStringLiteral("B0003")},
                {QStringLiteral("title"), QStringLiteral("早读完")},
                {QStringLiteral("chapters"), 8},
                {QStringLiteral("chars"), 30000},
                {QStringLiteral("reading_status"), QStringLiteral("finished")},
                {QStringLiteral("last_chapter"), 8},
                {QStringLiteral("finished_at"), QStringLiteral("2026-11-15T10:00:00Z")},
                {QStringLiteral("packs"), 1},
            },
            QVariantMap{
                {QStringLiteral("uid"), QStringLiteral("B0004")},
                {QStringLiteral("title"), QStringLiteral("刚读完")},
                {QStringLiteral("chapters"), 12},
                {QStringLiteral("chars"), 40000},
                {QStringLiteral("reading_status"), QStringLiteral("finished")},
                {QStringLiteral("last_chapter"), 12},
                {QStringLiteral("finished_at"), QStringLiteral("2026-12-25T10:00:00Z")},
                {QStringLiteral("packs"), 0},
            },
        };
        model.setBooks(progressBooks, QString(), QString(), true);
        QCOMPARE(model.totalCount(), 4);
        QCOMPARE(model.readingCount(), 2);
        QCOMPARE(model.finishedCount(), 2);
        QCOMPARE(model.notesCount(), 2);

        model.setStatusFilter(QStringLiteral("reading"));
        QCOMPARE(model.count(), 2);
        // Sorted by last_read_at desc -> B0002 before B0001
        QCOMPARE(model.data(model.index(0), ShelfListModel::UidRole).toString(), QStringLiteral("B0002"));
        QCOMPARE(model.data(model.index(0), ShelfListModel::StatusBadgeRole).toString(), QStringLiteral("读至 5/20 章"));
        QVERIFY(qAbs(model.data(model.index(0), ShelfListModel::ProgressRatioRole).toDouble() - 0.25) < 1e-6);

        model.setStatusFilter(QStringLiteral("finished"));
        QCOMPARE(model.count(), 2);
        // Sorted by finished_at desc -> B0004 before B0003
        QCOMPARE(model.data(model.index(0), ShelfListModel::UidRole).toString(), QStringLiteral("B0004"));
        QCOMPARE(model.data(model.index(0), ShelfListModel::StatusBadgeRole).toString(), QStringLiteral("已读完 · 12-25"));
        QCOMPARE(model.data(model.index(0), ShelfListModel::ProgressRatioRole).toDouble(), 1.0);

        model.setStatusFilter(QStringLiteral("notes"));
        QCOMPARE(model.count(), 2);
        QCOMPARE(model.data(model.index(0), ShelfListModel::UidRole).toString(), QStringLiteral("B0001"));
        QCOMPARE(model.data(model.index(1), ShelfListModel::UidRole).toString(), QStringLiteral("B0003"));

        // updateBookProgress updates status, counts, and re-applies filter immediately
        model.setStatusFilter(QStringLiteral("finished"));
        model.updateBookProgress(QStringLiteral("B0002"), QVariantMap{
            {QStringLiteral("status"), QStringLiteral("finished")},
            {QStringLiteral("last_chapter"), 20},
            {QStringLiteral("finished_at"), QStringLiteral("2026-12-31T04:00:00Z")},
        });
        QCOMPARE(model.readingCount(), 1);
        QCOMPARE(model.finishedCount(), 3);
        QCOMPARE(model.count(), 3);
        QCOMPARE(model.data(model.index(0), ShelfListModel::UidRole).toString(), QStringLiteral("B0002"));
        QCOMPARE(model.data(model.index(0), ShelfListModel::StatusBadgeRole).toString(), QStringLiteral("已读完 · 12-31"));
    }

    void readingControllerProgressHistoryAndStatusFlow() {
        QTemporaryDir dir;
        QVERIFY(dir.isValid());
        QFile toml(dir.path() + QStringLiteral("/books.toml"));
        QVERIFY(toml.open(QIODevice::WriteOnly));
        toml.write("name = \"test\"\n");
        toml.close();

        QTcpServer srv;
        QVERIFY(srv.listen(QHostAddress::LocalHost, 0));
        const QString baseUrl = QStringLiteral("http://127.0.0.1:%1").arg(srv.serverPort());

        QList<QJsonObject> progressPosts;
        auto writeJson = [](QTcpSocket *sock, int code, const char *reason, const QByteArray &json) {
            const QByteArray http = "HTTP/1.1 " + QByteArray::number(code) + " " + reason
                                    + "\r\nContent-Type: application/json\r\nContent-Length: "
                                    + QByteArray::number(json.size())
                                    + "\r\nConnection: close\r\n\r\n" + json;
            sock->write(http);
            sock->flush();
            sock->disconnectFromHost();
        };

        QObject::connect(&srv, &QTcpServer::newConnection, &srv, [&]() {
            while (QTcpSocket *sock = srv.nextPendingConnection()) {
                auto buf = std::make_shared<QByteArray>();
                QObject::connect(sock, &QTcpSocket::readyRead, sock, [&, sock, buf]() {
                    buf->append(sock->readAll());
                    const int headerEnd = buf->indexOf("\r\n\r\n");
                    if (headerEnd < 0)
                        return;
                    const QByteArray head = buf->left(headerEnd);
                    int contentLen = 0;
                    for (const QByteArray &line : head.split('\n')) {
                        if (line.toLower().startsWith("content-length:"))
                            contentLen = line.mid(15).trimmed().toInt();
                    }
                    const QByteArray body = buf->mid(headerEnd + 4);
                    if (body.size() < contentLen)
                        return;
                    const QList<QByteArray> reqLine = head.split('\n').first().trimmed().split(' ');
                    const QByteArray method = reqLine.value(0);
                    const QByteArray path = reqLine.value(1);

                    if (path == "/_desktop/ensure/reading") {
                        writeJson(sock, 200, "OK",
                                  QJsonDocument(QJsonObject{{QStringLiteral("ok"), true},
                                                            {QStringLiteral("url"), baseUrl}})
                                      .toJson(QJsonDocument::Compact));
                    } else if (path == "/api/shelf") {
                        writeJson(sock, 200, "OK",
                                  R"({"books":[{"uid":"B0099","title":"进度测试书","author":"作者","chapters":4,"chars":12000,"reading_status":"reading","last_chapter":3,"last_block_id":"P3_2","last_read_at":"2026-12-30T10:00:00Z","packs":0}],"recent":[{"uid":"B0099","n":"3","title":"第三章","book_title":"进度测试书","chapters":4}],"stats":{}})");
                    } else if (path == "/api/book/B0099") {
                        writeJson(sock, 200, "OK",
                                  R"({"book":{"uid":"B0099","title":"进度测试书","reading_progress":{"uid":"B0099","status":"reading","last_chapter":3,"last_block_id":"P3_2","read_chapters":[1,3],"started_at":"2026-12-20T09:00:00Z","last_read_at":"2026-12-30T10:00:00Z","finished_at":""}},"chapters":[{"n":1,"title":"一","is_read":true},{"n":2,"title":"二","is_read":false},{"n":3,"title":"三","is_read":true},{"n":4,"title":"四","is_read":false}]})");
                    } else if (path == "/api/chapter/B0099/3") {
                        writeJson(sock, 200, "OK",
                                  R"({"chapter":{"n":3,"title":"三"},"blocks":[{"id":"P3_1","kind":"paragraph","text":"段1"},{"id":"P3_2","kind":"paragraph","text":"段2"}],"reading_progress":{"uid":"B0099","status":"reading","last_chapter":3,"last_block_id":"P3_2","read_chapters":[1,3],"started_at":"2026-12-20T09:00:00Z","last_read_at":"2026-12-30T10:00:00Z","finished_at":""}})");
                    } else if (path == "/api/reading-progress/B0099" && method == "POST") {
                        const QJsonObject reqObj = QJsonDocument::fromJson(body).object();
                        progressPosts.append(reqObj);
                        const QString act = reqObj.value(QStringLiteral("action")).toString();
                        if (act == QLatin1String("status")
                            && reqObj.value(QStringLiteral("status")).toString() == QLatin1String("finished")) {
                            writeJson(sock, 200, "OK",
                                      R"({"ok":true,"uid":"B0099","progress":{"uid":"B0099","status":"finished","last_chapter":3,"last_block_id":"P3_2","read_chapters":[1,3],"started_at":"2026-12-20T09:00:00Z","last_read_at":"2026-12-31T04:00:00Z","finished_at":"2026-12-31T04:00:00Z"}})");
                        } else {
                            writeJson(sock, 200, "OK",
                                      R"({"ok":true,"uid":"B0099","progress":{"uid":"B0099","status":"reading","last_chapter":3,"last_block_id":"P3_2","read_chapters":[1,3],"started_at":"2026-12-20T09:00:00Z","last_read_at":"2026-12-31T03:00:00Z","finished_at":""}})");
                        }
                    } else if (path == "/api/reading-history") {
                        writeJson(sock, 200, "OK",
                                  R"({"summary":{"finished_books":1,"reading_books":2,"total_books":3,"total_read_chapters":15,"finished_this_month":1},"items":[{"uid":"B0099","title":"进度测试书","status":"finished","last_chapter":3,"chapters":4,"read_chapters_count":2,"finished_at":"2026-12-31T04:00:00Z"}]})");
                    } else if (path.endsWith("/companion")) {
                        writeJson(sock, 200, "OK", R"({"companion":{}})");
                    } else if (path.endsWith("/cached-tools")) {
                        writeJson(sock, 200, "OK", R"({"cached_tools":[]})");
                    } else {
                        writeJson(sock, 200, "OK", R"({})");
                    }
                });
            }
        });

        Backend backend(dir.path() + QStringLiteral("/desktop.json"), new FakeFilePicker());
        backend.m_currentWorkspace = dir.path();
        backend.m_controlUrl = baseUrl;
        backend.m_gatewayReady = true;

        ReadingController rc(&backend);
        rc.refreshShelf();
        QTRY_COMPARE_WITH_TIMEOUT(rc.shelfBooks().size(), 1, 2000);

        // openBook(uid, 0) auto-resumes at last_chapter=3 and sets pendingResumeBlockId="P3_2"
        rc.openBook(QStringLiteral("B0099"), 0);
        QTRY_COMPARE_WITH_TIMEOUT(rc.selectedChapterNum(), 3, 2000);
        QCOMPARE(rc.pendingResumeBlockId(), QStringLiteral("P3_2"));
        QCOMPARE(rc.currentBookStatus(), QStringLiteral("reading"));

        // Opening chapter triggers POST /api/reading-progress/B0099 with action="touch"
        QTRY_VERIFY_WITH_TIMEOUT(!progressPosts.isEmpty(), 2000);
        QCOMPARE(progressPosts.first().value(QStringLiteral("action")).toString(), QStringLiteral("touch"));
        QCOMPARE(progressPosts.first().value(QStringLiteral("chapter")).toInt(), 3);
        QCOMPARE(progressPosts.first().value(QStringLiteral("block_id")).toString(), QStringLiteral("P3_2"));

        rc.clearPendingResumeBlock();
        QCOMPARE(rc.pendingResumeBlockId(), QString());

        // setBookReadingStatus("finished") updates currentBookStatus and shelfModel
        QSignalSpy toastSpy(&backend, &Backend::toastRaised);
        rc.setBookReadingStatus(QStringLiteral("B0099"), QStringLiteral("finished"), 3);
        QTRY_COMPARE_WITH_TIMEOUT(rc.currentBookStatus(), QStringLiteral("finished"), 2000);
        QVERIFY(progressPosts.size() >= 2);
        QCOMPARE(progressPosts.last().value(QStringLiteral("action")).toString(), QStringLiteral("status"));
        QCOMPARE(progressPosts.last().value(QStringLiteral("status")).toString(), QStringLiteral("finished"));
        auto *shelf = qobject_cast<ShelfListModel *>(rc.shelfModel());
        QVERIFY(shelf != nullptr);
        QCOMPARE(shelf->finishedCount(), 1);
        QCOMPARE(shelf->readingCount(), 0);
        QVERIFY(toastSpy.count() >= 1);

        // refreshReadingHistory parses summary + items
        rc.refreshReadingHistory();
        QTRY_COMPARE_WITH_TIMEOUT(rc.readingHistory().size(), 1, 2000);
        QCOMPARE(rc.readingHistorySummary().value(QStringLiteral("finished_books")).toInt(), 1);
        QCOMPARE(rc.readingHistorySummary().value(QStringLiteral("total_read_chapters")).toInt(), 15);
        QCOMPARE(rc.readingHistory().first().toMap().value(QStringLiteral("uid")).toString(), QStringLiteral("B0099"));
    }

    void wheelSpeedFilterAcceleratesScrollEvents() {
        QQmlEngine engine;
        QQmlComponent comp(&engine);
        // Use ApplicationWindow (which attaches a full-window QQuickOverlay at z=1000001)
        // to verify WheelSpeedFilter sees through transparent overlays to the Flickable underneath.
        comp.setData(
            "import QtQuick\n"
            "import QtQuick.Controls\n"
            "ApplicationWindow {\n"
            "  width: 400; height: 300; visible: true\n"
            "  Flickable {\n"
            "    id: fl; objectName: 'fl'; anchors.fill: parent\n"
            "    contentWidth: 400; contentHeight: 2000\n"
            "    Item { width: 400; height: 2000 }\n"
            "  }\n"
            "}\n",
            QUrl(QStringLiteral("qrc:/wheel_test.qml")));
        QScopedPointer<QObject> rootObj(comp.create());
        QVERIFY2(rootObj != nullptr, qPrintable(comp.errorString()));
        auto *win = qobject_cast<QQuickWindow *>(rootObj.data());
        QVERIFY(win != nullptr);
        auto *fl = win->findChild<QQuickItem *>(QStringLiteral("fl"));
        QVERIFY(fl != nullptr);
        QTRY_VERIFY_WITH_TIMEOUT(fl->height() > 0.0 && fl->property("contentHeight").toReal() > fl->height(), 1000);

        WheelSpeedFilter filter(nullptr, 100.0, 90, 1.35);
        win->installEventFilter(&filter);

        // 1. Two rapid discrete mouse wheel notches accelerate smoothly: 100 + 135 = 235px
        QWheelEvent w1(QPointF(100, 100), QPointF(100, 100), QPoint(0, 0), QPoint(0, -120),
                       Qt::NoButton, Qt::NoModifier, Qt::NoScrollPhase, false);
        QWheelEvent w2(QPointF(100, 100), QPointF(100, 100), QPoint(0, 0), QPoint(0, -120),
                       Qt::NoButton, Qt::NoModifier, Qt::NoScrollPhase, false);
        QCoreApplication::sendEvent(win, &w1);
        QCoreApplication::sendEvent(win, &w2);
        QTRY_VERIFY_WITH_TIMEOUT(std::abs(fl->property("contentY").toReal() - 235.0) < 1.5, 1000);

        // 2. Precision touchpad pixelDelta scrolls directly at 1.35x (40 * 1.35 = 54px -> 289px)
        QWheelEvent touch(QPointF(100, 100), QPointF(100, 100), QPoint(0, -40), QPoint(0, -40),
                          Qt::NoButton, Qt::NoModifier, Qt::ScrollUpdate, false);
        QCoreApplication::sendEvent(win, &touch);
        QVERIFY(std::abs(fl->property("contentY").toReal() - 289.0) < 1.5);

        // 3. External jump (e.g. chapter switch resetting contentY=0) aborts active scroll animation
        QWheelEvent w3(QPointF(100, 100), QPointF(100, 100), QPoint(0, 0), QPoint(0, -120),
                       Qt::NoButton, Qt::NoModifier, Qt::NoScrollPhase, false);
        QCoreApplication::sendEvent(win, &w3);
        fl->setProperty("contentY", 0.0);
        QTest::qWait(130);
        QCOMPARE(fl->property("contentY").toReal(), 0.0);

        // 4. Ctrl+Wheel zoom gesture is passed through untouched (not scaled to 120px smooth scroll)
        QWheelEvent zoom(QPointF(100, 100), QPointF(100, 100), QPoint(0, 0), QPoint(0, -120),
                         Qt::NoButton, Qt::ControlModifier, Qt::NoScrollPhase, false);
        QCoreApplication::sendEvent(win, &zoom);
        QTest::qWait(120);
        QVERIFY(fl->property("contentY").toReal() < 90.0);
    }
};

QTEST_MAIN(DesktopTests)
#include "desktop_tests.moc"
