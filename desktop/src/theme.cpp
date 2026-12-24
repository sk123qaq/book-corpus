#include "theme.h"

#include <QDBusArgument>
#include <QDBusConnection>
#include <QDBusMessage>
#include <QDBusReply>
#include <QDBusVariant>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QRegularExpression>
#include <QStandardPaths>
#include <algorithm>
#include <cmath>

namespace {

constexpr auto kPortalService = "org.freedesktop.portal.Desktop";
constexpr auto kPortalPath = "/org/freedesktop/portal/desktop";
constexpr auto kSettingsIface = "org.freedesktop.portal.Settings";

double luminance(const QColor &c) {
    auto linear = [](double v) { return v <= 0.04045 ? v / 12.92 : std::pow((v + 0.055) / 1.055, 2.4); };
    return 0.2126 * linear(c.redF()) + 0.7152 * linear(c.greenF()) + 0.0722 * linear(c.blueF());
}

double contrastRatio(const QColor &a, const QColor &b) {
    const double l1 = std::max(luminance(a), luminance(b));
    const double l2 = std::min(luminance(a), luminance(b));
    return (l1 + 0.05) / (l2 + 0.05);
}

QColor blend(const QColor &a, const QColor &b, double t) {
    return QColor::fromRgbF(a.redF() + (b.redF() - a.redF()) * t, a.greenF() + (b.greenF() - a.greenF()) * t,
                            a.blueF() + (b.blueF() - a.blueF()) * t);
}

const QHash<QString, QColor> &lightFallback() {
    static const QHash<QString, QColor> colors{
        {"accent", QColor("#992C1A")},    {"background", QColor("#F4F2EC")}, {"foreground", QColor("#1D1B18")},
        {"selection", QColor("#E4DDD1")}, {"muted", QColor("#676158")},      {"red", QColor("#B42318")},
        {"green", QColor("#1B6B46")},     {"yellow", QColor("#A65B0A")},     {"orange", QColor("#B54708")},
        {"blue", QColor("#1F4E79")},      {"magenta", QColor("#6B3FA0")},    {"cyan", QColor("#0E6B74")},
    };
    return colors;
}

const QHash<QString, QColor> &darkFallback() {
    static const QHash<QString, QColor> colors{
        {"accent", QColor("#D16650")},    {"background", QColor("#161614")}, {"foreground", QColor("#ECE9E2")},
        {"selection", QColor("#2E2B26")}, {"muted", QColor("#9B958A")},      {"red", QColor("#F07178")},
        {"green", QColor("#7FBF9E")},     {"yellow", QColor("#E0AF68")},     {"orange", QColor("#FF9E64")},
        {"blue", QColor("#7AA2F7")},      {"magenta", QColor("#BB9AF7")},    {"cyan", QColor("#7DCFFF")},
    };
    return colors;
}

const QList<QStringList> &colorAliases() {
    static const QList<QStringList> list{
        {"background", "bg", "color0"},
        {"foreground", "fg", "color7"},
        {"red", "color1"},
        {"green", "color2"},
        {"yellow", "color3"},
        {"blue", "color4"},
        {"magenta", "color5", "purple"},
        {"cyan", "color6"},
        {"muted", "color8", "dark_foreground"},
        {"selection", "selection_background", "color8", "background"},
        {"orange", "yellow"},
    };
    return list;
}

QVariant readPortalValue(const QString &ns, const QString &key) {
    auto bus = QDBusConnection::sessionBus();
    if (!bus.isConnected())
        return {};
    QDBusMessage msg =
        QDBusMessage::createMethodCall(kPortalService, kPortalPath, kSettingsIface, QStringLiteral("Read"));
    msg << ns << key;
    QDBusReply<QDBusVariant> reply = bus.call(msg, QDBus::Block, 300);
    if (!reply.isValid())
        return {};
    return reply.value().variant();
}

QColor parseAccentVariant(const QVariant &v) {
    if (!v.canConvert<QDBusArgument>())
        return {};
    const auto arg = v.value<QDBusArgument>();
    double r = -1, g = -1, b = -1;
    arg.beginStructure();
    arg >> r >> g >> b;
    arg.endStructure();
    if (r < 0 || g < 0 || b < 0 || r > 1.0 || g > 1.0 || b > 1.0)
        return {};
    return QColor::fromRgbF(r, g, b);
}

QString nearestExistingAncestor(QString path) {
    while (!path.isEmpty() && !QFileInfo::exists(path)) {
        const QString parent = QFileInfo(path).absolutePath();
        if (parent == path)
            break;
        path = parent;
    }
    return path;
}

} // namespace

Theme::Theme(const QString &directory, QObject *parent, const QString &hyprctl, const QString &hyprlandEvents,
             bool enablePortal)
    : QObject(parent),
      m_directory(directory.isEmpty() ? QDir::homePath() + QStringLiteral("/.local/state/omarchy/current") : directory),
      m_shellConfig(QDir::homePath() + QStringLiteral("/.config/omarchy/shell.toml")),
      m_portalEnabled(enablePortal && directory.isEmpty()) {
    m_colors = lightFallback();

    m_debounce.setSingleShot(true);
    m_debounce.setInterval(80);
    connect(&m_watcher, &QFileSystemWatcher::directoryChanged, this, [this] { m_debounce.start(); });
    connect(&m_watcher, &QFileSystemWatcher::fileChanged, this, [this] { m_debounce.start(); });
    connect(&m_debounce, &QTimer::timeout, this, &Theme::reload);

    const bool hyprland = directory.isEmpty() && !qEnvironmentVariableIsEmpty("HYPRLAND_INSTANCE_SIGNATURE");
    m_hyprctl = !hyprctl.isEmpty() ? hyprctl : (hyprland ? QStandardPaths::findExecutable("hyprctl") : QString());
    if (hyprland || !hyprctl.isEmpty())
        m_radius = 0;

    m_roundingTimeout.setSingleShot(true);
    m_roundingTimeout.setInterval(500);
    connect(&m_roundingTimeout, &QTimer::timeout, &m_roundingProcess, &QProcess::kill);
    connect(&m_roundingProcess, &QProcess::errorOccurred, this, [this] { m_roundingTimeout.stop(); });
    connect(&m_roundingProcess, &QProcess::finished, this, [this](int code, QProcess::ExitStatus status) {
        m_roundingTimeout.stop();
        const auto value = QJsonDocument::fromJson(m_roundingProcess.readAllStandardOutput()).object().value("int");
        if (code == 0 && status == QProcess::NormalExit && value.isDouble() && value.toInt(-1) >= 0
            && value.toInt() != m_radius) {
            m_radius = value.toInt();
            emit changed();
        }
        if (m_roundingAgain) {
            m_roundingAgain = false;
            refreshRounding();
        }
    });

    const QString events = !hyprlandEvents.isEmpty()
                               ? hyprlandEvents
                               : (hyprland ? qEnvironmentVariable("XDG_RUNTIME_DIR") + QStringLiteral("/hypr/")
                                                 + qEnvironmentVariable("HYPRLAND_INSTANCE_SIGNATURE")
                                                 + QStringLiteral("/.socket2.sock")
                                           : QString());
    connect(&m_events, &QLocalSocket::readyRead, this, [this] {
        while (m_events.canReadLine()) {
            if (m_events.readLine().startsWith("configreloaded>>"))
                refreshRounding();
        }
    });
    connect(&m_events, &QLocalSocket::connected, this, [this] {
        m_reconnect.setInterval(1000);
        refreshRounding();
    });
    m_reconnect.setSingleShot(true);
    m_reconnect.setInterval(1000);
    connect(&m_events, &QLocalSocket::disconnected, &m_reconnect, qOverload<>(&QTimer::start));
    connect(&m_events, &QLocalSocket::errorOccurred, &m_reconnect, qOverload<>(&QTimer::start));
    connect(&m_reconnect, &QTimer::timeout, this, [this, events] {
        m_reconnect.setInterval(std::min(m_reconnect.interval() * 2, 60000));
        m_events.abort();
        m_events.connectToServer(events, QIODevice::ReadOnly);
    });
    if (!events.isEmpty())
        m_events.connectToServer(events, QIODevice::ReadOnly);

    if (m_portalEnabled) {
        connectPortalSignals();
        const QVariant scheme = readPortalValue(QStringLiteral("org.freedesktop.appearance"),
                                                QStringLiteral("color-scheme"));
        if (scheme.isValid()) {
            const uint v = scheme.toUInt();
            if (v == 1) {
                m_portalDark = true;
                m_portalHasScheme = true;
            } else if (v == 2) {
                m_portalDark = false;
                m_portalHasScheme = true;
            }
        }
        const QColor acc = parseAccentVariant(
            readPortalValue(QStringLiteral("org.freedesktop.appearance"), QStringLiteral("accent-color")));
        if (acc.isValid())
            m_portalAccent = acc;
        const QVariant scale = readPortalValue(QStringLiteral("org.gnome.desktop.interface"),
                                               QStringLiteral("text-scaling-factor"));
        if (scale.isValid() && scale.toDouble() >= 0.7 && scale.toDouble() <= 2.5)
            m_portalScale = scale.toDouble();
    }

    refreshRounding();
    reload();
}

Theme::~Theme() {
    m_events.disconnect();
    m_roundingProcess.disconnect();
    if (m_roundingProcess.state() != QProcess::NotRunning) {
        m_roundingProcess.kill();
        m_roundingProcess.waitForFinished(1000);
    }
}

void Theme::connectPortalSignals() {
    auto bus = QDBusConnection::sessionBus();
    if (!bus.isConnected())
        return;
    bus.connect(kPortalService, kPortalPath, kSettingsIface, QStringLiteral("SettingChanged"), this,
                SLOT(onPortalSettingChanged(QString, QString, QDBusVariant)));
}

void Theme::onPortalSettingChanged(const QString &ns, const QString &key, const QDBusVariant &value) {
    bool relevant = false;
    if (ns == QLatin1String("org.freedesktop.appearance") && key == QLatin1String("color-scheme")) {
        const uint v = value.variant().toUInt();
        m_portalHasScheme = (v == 1 || v == 2);
        m_portalDark = (v == 1);
        relevant = true;
    } else if (ns == QLatin1String("org.freedesktop.appearance") && key == QLatin1String("accent-color")) {
        const QColor acc = parseAccentVariant(value.variant());
        if (acc.isValid()) {
            m_portalAccent = acc;
            relevant = true;
        }
    } else if (ns == QLatin1String("org.gnome.desktop.interface") && key == QLatin1String("text-scaling-factor")) {
        const double s = value.variant().toDouble();
        if (s >= 0.7 && s <= 2.5) {
            m_portalScale = s;
            relevant = true;
        }
    }
    if (relevant && m_source != QLatin1String("omarchy"))
        applyPortalSettings();
}

void Theme::refreshRounding() {
    if (m_hyprctl.isEmpty())
        return;
    if (m_roundingProcess.state() != QProcess::NotRunning) {
        m_roundingAgain = true;
        return;
    }
    m_roundingProcess.start(m_hyprctl, {"-j", "getoption", "decoration:rounding"});
    m_roundingTimeout.start();
}

Theme::Palette Theme::readThemeColors(const QString &path) {
    Palette palette;
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly))
        return palette;
    static const QRegularExpression entry(
        QStringLiteral("^\\s*([a-z0-9_]+)\\s*=\\s*([\"']?)(#[0-9a-fA-F]{6}|light|dark)\\2\\s*(#.*)?$"));
    QHash<QString, QString> modes;
    while (!file.atEnd()) {
        const auto match = entry.match(QString::fromUtf8(file.readLine()).trimmed());
        if (!match.hasMatch())
            continue;
        const QString key = match.captured(1);
        const QString value = match.captured(3);
        if (value.startsWith('#'))
            palette.colors.insert(key, QColor(value));
        else
            modes.insert(key, value);
    }
    for (const QStringList &names : colorAliases()) {
        for (const QString &name : names.mid(1)) {
            if (!palette.colors.contains(names.first()) && palette.colors.contains(name))
                palette.colors.insert(names.first(), palette.colors.value(name));
        }
    }
    QString mode = modes.value("mode", modes.value("theme_type"));
    if (mode.isEmpty() && QFileInfo::exists(QFileInfo(path).absolutePath() + QStringLiteral("/light.mode")))
        mode = QStringLiteral("light");
    if (mode.isEmpty() && palette.colors.contains("background"))
        mode = luminance(palette.colors.value("background")) > 0.45 ? QStringLiteral("light")
                                                                    : QStringLiteral("dark");
    palette.light = (mode == QLatin1String("light"));
    palette.valid = !palette.colors.isEmpty();
    return palette;
}

int Theme::readShellFontSize(const QString &path, int fallback) {
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly))
        return fallback;
    bool inFont = false;
    static const QRegularExpression sectionRe(QStringLiteral("^\\s*\\[([a-zA-Z0-9_.-]+)\\]\\s*$"));
    static const QRegularExpression sizeRe(QStringLiteral("^\\s*base-size\\s*=\\s*(\\d{1,2})\\s*(#.*)?$"));
    while (!file.atEnd()) {
        const QString line = QString::fromUtf8(file.readLine()).trimmed();
        if (const auto s = sectionRe.match(line); s.hasMatch()) {
            inFont = (s.captured(1) == QLatin1String("font"));
            continue;
        }
        if (inFont) {
            if (const auto m = sizeRe.match(line); m.hasMatch())
                return std::clamp(m.captured(1).toInt(), 10, 22);
        }
    }
    return fallback;
}

void Theme::rearmWatcher() {
    const QStringList existing = m_watcher.directories() + m_watcher.files();
    if (!existing.isEmpty())
        m_watcher.removePaths(existing);

    const QStringList targets{
        nearestExistingAncestor(m_directory),
        nearestExistingAncestor(m_directory + QStringLiteral("/theme")),
        nearestExistingAncestor(m_directory + QStringLiteral("/theme/colors.toml")),
        nearestExistingAncestor(m_shellConfig),
    };
    for (const QString &p : targets) {
        if (!p.isEmpty() && QFileInfo::exists(p))
            m_watcher.addPath(p);
    }
}

void Theme::applyPortalSettings() {
    const bool useDark = m_portalHasScheme ? m_portalDark : false;
    m_colors = useDark ? darkFallback() : lightFallback();
    if (m_portalAccent.isValid())
        m_colors.insert("accent", m_portalAccent);
    m_light = !useDark;
    m_fontSize = std::clamp(static_cast<int>(std::lround(13.0 * m_portalScale)), 11, 24);
    m_source = m_portalHasScheme ? QStringLiteral("portal") : QStringLiteral("fallback");
    emit changed();
}

void Theme::reload() {
    rearmWatcher();
    const QString colorsPath = m_directory + QStringLiteral("/theme/colors.toml");
    const Palette p = readThemeColors(colorsPath);
    if (p.valid) {
        QHash<QString, QColor> merged = p.light ? lightFallback() : darkFallback();
        for (auto it = p.colors.cbegin(); it != p.colors.cend(); ++it)
            merged.insert(it.key(), it.value());
        m_colors = merged;
        m_light = p.light;
        m_fontSize = readShellFontSize(m_shellConfig, 13);
        m_source = QStringLiteral("omarchy");
        emit changed();
        return;
    }
    if (m_portalEnabled) {
        applyPortalSettings();
        return;
    }
    m_colors = lightFallback();
    m_light = true;
    m_fontSize = 13;
    m_source = QStringLiteral("fallback");
    emit changed();
}

QColor Theme::color(const QString &key) const {
    if (key == QLatin1String("muted")) {
        const QColor raw = m_colors.value(key, (m_light ? lightFallback() : darkFallback()).value(key));
        const QColor bg = m_colors.value("background", m_light ? QColor("#F4F2EC") : QColor("#161614"));
        const QColor fg = m_colors.value("foreground", m_light ? QColor("#1D1B18") : QColor("#ECE9E2"));
        if (contrastRatio(raw, bg) < 4.2)
            return blend(bg, fg, 0.64);
        return raw;
    }
    if (m_colors.contains(key))
        return m_colors.value(key);
    return (m_light ? lightFallback() : darkFallback()).value(key, QColor("#992C1A"));
}

QColor Theme::accentForeground() const {
    return luminance(accent()) > 0.46 ? QColor("#141311") : QColor("#FAF9F5");
}

QColor Theme::surface() const {
    if (m_colors.contains("lighter_background")) {
        const QColor cand = m_colors.value("lighter_background");
        if (!m_light || luminance(cand) > luminance(background()))
            return cand;
    }
    return m_light ? blend(background(), QColor("#FFFFFF"), 0.78) : blend(background(), QColor("#FFFFFF"), 0.06);
}

QColor Theme::surfaceAlt() const {
    if (m_colors.contains("dark_background") && m_light)
        return m_colors.value("dark_background");
    return m_light ? blend(background(), QColor("#000000"), 0.04) : blend(background(), QColor("#FFFFFF"), 0.11);
}

QColor Theme::border() const {
    return m_light ? QColor(foreground().red(), foreground().green(), foreground().blue(), 34)
                   : QColor(foreground().red(), foreground().green(), foreground().blue(), 42);
}

QVariantMap Theme::colors() const {
    QVariantMap out;
    for (auto it = m_colors.cbegin(); it != m_colors.cend(); ++it)
        out.insert(it.key(), it.value());
    out.insert(QStringLiteral("surface"), surface());
    out.insert(QStringLiteral("surface_alt"), surfaceAlt());
    out.insert(QStringLiteral("border"), border());
    return out;
}

QString Theme::webThemeJson() const {
    QJsonObject obj;
    obj.insert(QStringLiteral("light"), m_light);
    obj.insert(QStringLiteral("radius"), m_radius);
    obj.insert(QStringLiteral("fontSize"), m_fontSize);
    obj.insert(QStringLiteral("bg"), background().name(QColor::HexRgb));
    obj.insert(QStringLiteral("surface"), surface().name(QColor::HexRgb));
    obj.insert(QStringLiteral("surfaceAlt"), surfaceAlt().name(QColor::HexRgb));
    obj.insert(QStringLiteral("fg"), foreground().name(QColor::HexRgb));
    obj.insert(QStringLiteral("muted"), muted().name(QColor::HexRgb));
    obj.insert(QStringLiteral("accent"), accent().name(QColor::HexRgb));
    obj.insert(QStringLiteral("accentFg"), accentForeground().name(QColor::HexRgb));
    obj.insert(QStringLiteral("border"), m_light ? QStringLiteral("rgba(28,27,24,0.12)")
                                                 : QStringLiteral("rgba(236,233,226,0.14)"));
    return QString::fromUtf8(QJsonDocument(obj).toJson(QJsonDocument::Compact));
}
