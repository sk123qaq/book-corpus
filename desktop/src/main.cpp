#include <QCommandLineParser>
#include <QCoreApplication>
#include <QGuiApplication>
#include <QIcon>
#include <QJsonDocument>
#include <QJsonObject>
#include <QKeySequence>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QQuickStyle>
#include <QQuickWindow>
#include <QTimer>
#include <QUrl>
#include <QtWebEngineQuick>

#include "backend.h"
#include "opscontroller.h"
#include "readingcontroller.h"
#include "searchcontroller.h"
#include "theme.h"
#include "wheelspeedfilter.h"

#include <cstdio>

namespace {

bool wantsHeadless(int argc, char *argv[]) {
    for (int i = 1; i < argc; ++i) {
        const QByteArray arg(argv[i]);
        if (arg == "--help" || arg == "-h" || arg == "--version" || arg == "-v" || arg == "--check")
            return true;
    }
    return false;
}

} // namespace

int main(int argc, char *argv[]) {
    const bool headless = wantsHeadless(argc, argv);
    if (headless) {
        qputenv("QT_QPA_PLATFORM", "offscreen");
    } else if (qEnvironmentVariable("QT_QPA_PLATFORM") != QLatin1String("offscreen")) {
        QtWebEngineQuick::initialize();
        Backend::setWebEngineAvailable(true);
    }

    QGuiApplication app(argc, argv);
    WheelSpeedFilter wheelSpeedFilter(&app);
    app.installEventFilter(&wheelSpeedFilter);
    app.setApplicationName(QStringLiteral("book-corpus-desktop"));
    app.setApplicationVersion(QStringLiteral(BC_APP_VERSION));
    app.setDesktopFileName(QStringLiteral("book-corpus"));
    app.setWindowIcon(QIcon::fromTheme(QStringLiteral("book-corpus"), QIcon(QStringLiteral(":/book-corpus.svg"))));

    QCommandLineParser parser;
    parser.setApplicationDescription(QStringLiteral("Book Corpus Linux 原生桌面应用"));
    parser.addHelpOption();
    parser.addVersionOption();
    QCommandLineOption rootOpt({QStringLiteral("r"), QStringLiteral("root")}, QStringLiteral("启动时打开的书库目录"),
                               QStringLiteral("dir"));
    QCommandLineOption checkOpt(QStringLiteral("check"), QStringLiteral("无界面自检并输出 JSON"));
    parser.addOption(rootOpt);
    parser.addOption(checkOpt);
    parser.process(app);

    if (parser.isSet(checkOpt)) {
        Theme theme;
        QJsonObject out;
        out.insert(QStringLiteral("ok"), true);
        out.insert(QStringLiteral("version"), QStringLiteral(BC_APP_VERSION));
        out.insert(QStringLiteral("python"), Backend::resolvePythonExecutable());
        out.insert(QStringLiteral("theme_source"), theme.source());
        out.insert(QStringLiteral("theme_light"), theme.light());
        std::puts(QJsonDocument(out).toJson(QJsonDocument::Compact).constData());
        return 0;
    }

    QQuickStyle::setStyle(QStringLiteral("Material"));

    Theme theme;
    Backend backend;
    OpsController opsModel(&backend);
    ReadingController readingModel(&backend);
    SearchController searchModel(&backend);

    QQmlApplicationEngine engine;
    engine.rootContext()->setContextProperty(QStringLiteral("theme"), &theme);
    engine.rootContext()->setContextProperty(QStringLiteral("backend"), &backend);
    engine.rootContext()->setContextProperty(QStringLiteral("opsModel"), &opsModel);
    engine.rootContext()->setContextProperty(QStringLiteral("readingModel"), &readingModel);
    engine.rootContext()->setContextProperty(QStringLiteral("searchModel"), &searchModel);
    engine.load(QUrl(QStringLiteral("qrc:/Main.qml")));
    if (engine.rootObjects().isEmpty())
        return 1;

    QObject::connect(&app, &QCoreApplication::aboutToQuit, &backend, &Backend::shutdown);

    const QString cliRoot = parser.value(rootOpt);
    const QString lookShot = qEnvironmentVariable("OMARCHY_LOOK_SCREENSHOT");
    if (!lookShot.isEmpty()) {
        const QStringList size = qEnvironmentVariable("OMARCHY_LOOK_SIZE").split('x');
        if (auto *window = qobject_cast<QQuickWindow *>(engine.rootObjects().constFirst());
            window && size.size() == 2) {
            window->resize(size[0].toInt(), size[1].toInt());
        }
        const QString lookTab = qEnvironmentVariable("BC_LOOK_TAB");
        const QString lookSubTab = qEnvironmentVariable("BC_LOOK_SUBTAB");
        const QString lookDialog = qEnvironmentVariable("BC_LOOK_DIALOG");
        if (!lookTab.isEmpty())
            backend.setActiveTab(lookTab);
        if (!lookSubTab.isEmpty()) {
            if (lookTab == QLatin1String("ops"))
                opsModel.setSubTab(lookSubTab);
            else if (lookTab == QLatin1String("reading"))
                readingModel.setViewMode(lookSubTab);
        }
        backend.start(cliRoot);

        const QStringList keys = qEnvironmentVariable("OMARCHY_LOOK_KEYS").split(' ', Qt::SkipEmptyParts);
        for (int i = 0; i < keys.size(); ++i) {
            QTimer::singleShot(900 + i * 300, &app, [&engine, key = QKeySequence(keys[i])] {
                for (QObject *shortcut : engine.rootObjects().constFirst()->findChildren<QObject *>()) {
                    if (qstrcmp(shortcut->metaObject()->className(), "QQuickShortcut") == 0
                        && shortcut->property("enabled").toBool()
                        && QKeySequence(shortcut->property("sequence").toString()) == key) {
                        QMetaObject::invokeMethod(shortcut, "activated");
                        break;
                    }
                }
            });
        }
        if (!lookDialog.isEmpty()) {
            QTimer::singleShot(1100, &app, [&engine, lookDialog] {
                if (QObject *dlg = engine.rootObjects().constFirst()->findChild<QObject *>(lookDialog))
                    QMetaObject::invokeMethod(dlg, "open");
            });
        }
        const int delay = qEnvironmentVariableIsSet("OMARCHY_LOOK_DELAY_MS")
                              ? qEnvironmentVariableIntValue("OMARCHY_LOOK_DELAY_MS")
                              : 1600;
        QTimer::singleShot(900 + keys.size() * 300 + delay, &app, [&engine, lookShot] {
            if (auto *window = qobject_cast<QQuickWindow *>(engine.rootObjects().constFirst()))
                window->grabWindow().save(lookShot);
            QCoreApplication::quit();
        });
    } else {
        backend.start(cliRoot);
    }

    return app.exec();
}
