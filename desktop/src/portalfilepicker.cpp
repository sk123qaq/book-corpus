#include "portalfilepicker.h"

#include <QCoreApplication>
#include <QDBusArgument>
#include <QDBusConnection>
#include <QDBusInterface>
#include <QDBusMetaType>
#include <QDBusPendingCallWatcher>
#include <QDBusPendingReply>
#include <QGuiApplication>
#include <QList>
#include <QMetaType>
#include <QUrl>
#include <QWindow>

struct PortalFilterRule {
    uint type = 0;
    QString pattern;
};
Q_DECLARE_METATYPE(PortalFilterRule)

struct PortalFilter {
    QString label;
    QList<PortalFilterRule> rules;
};
Q_DECLARE_METATYPE(PortalFilter)

QDBusArgument &operator<<(QDBusArgument &arg, const PortalFilterRule &rule) {
    arg.beginStructure();
    arg << rule.type << rule.pattern;
    arg.endStructure();
    return arg;
}

const QDBusArgument &operator>>(const QDBusArgument &arg, PortalFilterRule &rule) {
    arg.beginStructure();
    arg >> rule.type >> rule.pattern;
    arg.endStructure();
    return arg;
}

QDBusArgument &operator<<(QDBusArgument &arg, const PortalFilter &filter) {
    arg.beginStructure();
    arg << filter.label << filter.rules;
    arg.endStructure();
    return arg;
}

const QDBusArgument &operator>>(const QDBusArgument &arg, PortalFilter &filter) {
    arg.beginStructure();
    arg >> filter.label >> filter.rules;
    arg.endStructure();
    return arg;
}

namespace {

constexpr auto kPortalService = "org.freedesktop.portal.Desktop";
constexpr auto kPortalPath = "/org/freedesktop/portal/desktop";
constexpr auto kFileChooserIface = "org.freedesktop.portal.FileChooser";
constexpr auto kRequestIface = "org.freedesktop.portal.Request";

QVariant buildExtensionFilter(const QString &label, const QStringList &extensions) {
    qDBusRegisterMetaType<PortalFilterRule>();
    qDBusRegisterMetaType<QList<PortalFilterRule>>();
    qDBusRegisterMetaType<PortalFilter>();
    qDBusRegisterMetaType<QList<PortalFilter>>();

    PortalFilter filter;
    filter.label = label;
    for (const QString &ext : extensions)
        filter.rules.append({0u, QStringLiteral("*.%1").arg(ext)});
    return QVariant::fromValue(QList<PortalFilter>{filter});
}

QString senderSegment(QDBusConnection bus) {
    QString name = bus.baseService();
    if (name.startsWith(':'))
        name.remove(0, 1);
    name.replace('.', '_');
    return name;
}

} // namespace

PortalFilePicker::PortalFilePicker(QObject *parent) : FilePicker(parent) {}

PortalFilePicker::~PortalFilePicker() {
    auto bus = QDBusConnection::sessionBus();
    for (auto it = m_pending.cbegin(); it != m_pending.cend(); ++it) {
        bus.disconnect(kPortalService, it.key(), kRequestIface, QStringLiteral("Response"), this,
                       SLOT(onPortalResponse(uint, QVariantMap, QDBusMessage)));
    }
}

QString PortalFilePicker::nextToken() {
    ++m_counter;
    return QStringLiteral("book_corpus_%1_%2").arg(QCoreApplication::applicationPid()).arg(m_counter);
}

void PortalFilePicker::pickDirectory(const QString &title, const QString &requestId) {
    QVariantMap options;
    options.insert(QStringLiteral("directory"), true);
    options.insert(QStringLiteral("modal"), true);
    openPortal(title, options, requestId);
}

void PortalFilePicker::pickBooks(const QString &title, const QStringList &extensions, const QString &requestId) {
    QVariantMap options;
    options.insert(QStringLiteral("multiple"), true);
    options.insert(QStringLiteral("modal"), true);
    if (!extensions.isEmpty())
        options.insert(QStringLiteral("filters"), buildExtensionFilter(QStringLiteral("电子书与文档"), extensions));
    openPortal(title, options, requestId);
}

void PortalFilePicker::openPortal(const QString &title, const QVariantMap &baseOptions, const QString &requestId) {
    auto bus = QDBusConnection::sessionBus();
    if (!bus.isConnected()) {
        emit failed(requestId, QStringLiteral("桌面 D-Bus 会话不可用，无法打开原生文件选择器"));
        return;
    }

    const QString token = nextToken();
    const QString expectedPath =
        QStringLiteral("/org/freedesktop/portal/desktop/request/%1/%2").arg(senderSegment(bus), token);

    QVariantMap options = baseOptions;
    options.insert(QStringLiteral("handle_token"), token);

    m_pending.insert(expectedPath, requestId);
    bus.connect(kPortalService, expectedPath, kRequestIface, QStringLiteral("Response"), this,
                SLOT(onPortalResponse(uint, QVariantMap, QDBusMessage)));

    QDBusMessage msg = QDBusMessage::createMethodCall(kPortalService, kPortalPath, kFileChooserIface,
                                                      QStringLiteral("OpenFile"));
    msg << QString() << title << options;

    auto *watcher = new QDBusPendingCallWatcher(bus.asyncCall(msg), this);
    connect(watcher, &QDBusPendingCallWatcher::finished, this, [this, watcher, expectedPath, requestId] {
        watcher->deleteLater();
        QDBusPendingReply<QDBusObjectPath> reply = *watcher;
        auto sessionBus = QDBusConnection::sessionBus();
        if (reply.isError()) {
            sessionBus.disconnect(kPortalService, expectedPath, kRequestIface, QStringLiteral("Response"), this,
                                  SLOT(onPortalResponse(uint, QVariantMap, QDBusMessage)));
            m_pending.remove(expectedPath);
            emit failed(requestId, QStringLiteral("无法调用 xdg-desktop-portal：%1").arg(reply.error().message()));
            return;
        }
        const QString actualPath = reply.value().path();
        if (!actualPath.isEmpty() && actualPath != expectedPath) {
            sessionBus.disconnect(kPortalService, expectedPath, kRequestIface, QStringLiteral("Response"), this,
                                  SLOT(onPortalResponse(uint, QVariantMap, QDBusMessage)));
            m_pending.remove(expectedPath);
            m_pending.insert(actualPath, requestId);
            sessionBus.connect(kPortalService, actualPath, kRequestIface, QStringLiteral("Response"), this,
                               SLOT(onPortalResponse(uint, QVariantMap, QDBusMessage)));
        }
    });
}

void PortalFilePicker::onPortalResponse(uint response, const QVariantMap &results, const QDBusMessage &message) {
    const QString path = message.path();
    auto bus = QDBusConnection::sessionBus();
    bus.disconnect(kPortalService, path, kRequestIface, QStringLiteral("Response"), this,
                   SLOT(onPortalResponse(uint, QVariantMap, QDBusMessage)));
    const QString requestId = m_pending.take(path);
    if (requestId.isEmpty() || response != 0)
        return;

    QStringList paths;
    const QStringList uris = results.value(QStringLiteral("uris")).toStringList();
    for (const QString &uri : uris) {
        const QUrl url(uri);
        if (url.isLocalFile())
            paths.append(url.toLocalFile());
    }
    if (!paths.isEmpty())
        emit filesChosen(requestId, paths);
}
