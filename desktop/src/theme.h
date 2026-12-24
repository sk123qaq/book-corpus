#pragma once

#include <QColor>
#include <QDBusVariant>
#include <QFileSystemWatcher>
#include <QHash>
#include <QLocalSocket>
#include <QObject>
#include <QProcess>
#include <QTimer>
#include <QVariantMap>

// Live desktop theme:
//  - On Omarchy/Hyprland: reads colors.toml, shell.toml font size, and hyprctl
//    decoration:rounding (updated on configreloaded>> events).
//  - On Fedora GNOME/KDE (or any non-Omarchy desktop): follows
//    org.freedesktop.portal.Settings (color-scheme, accent-color,
//    text-scaling-factor) and falls back cleanly to a warm paper-and-vermilion
//    editorial palette matching the L5-C bookmark icon.
class Theme : public QObject {
    Q_OBJECT
    Q_PROPERTY(QColor accent READ accent NOTIFY changed)
    Q_PROPERTY(QColor accentForeground READ accentForeground NOTIFY changed)
    Q_PROPERTY(QColor background READ background NOTIFY changed)
    Q_PROPERTY(QColor surface READ surface NOTIFY changed)
    Q_PROPERTY(QColor surfaceAlt READ surfaceAlt NOTIFY changed)
    Q_PROPERTY(QColor border READ border NOTIFY changed)
    Q_PROPERTY(QColor foreground READ foreground NOTIFY changed)
    Q_PROPERTY(QColor muted READ muted NOTIFY changed)
    Q_PROPERTY(QColor success READ success NOTIFY changed)
    Q_PROPERTY(QColor warning READ warning NOTIFY changed)
    Q_PROPERTY(QColor danger READ danger NOTIFY changed)
    Q_PROPERTY(QVariantMap colors READ colors NOTIFY changed)
    Q_PROPERTY(bool light READ light NOTIFY changed)
    Q_PROPERTY(int radius READ radius NOTIFY changed)
    Q_PROPERTY(int fontSize READ fontSize NOTIFY changed)
    Q_PROPERTY(QString source READ source NOTIFY changed)
    Q_PROPERTY(QString webThemeJson READ webThemeJson NOTIFY changed)

public:
    explicit Theme(const QString &currentDirectory = {}, QObject *parent = nullptr, const QString &hyprctl = {},
                   const QString &hyprlandEvents = {}, bool enablePortal = true);
    ~Theme() override;

    QColor accent() const { return color("accent"); }
    QColor accentForeground() const;
    QColor background() const { return color("background"); }
    QColor surface() const;
    QColor surfaceAlt() const;
    QColor border() const;
    QColor foreground() const { return color("foreground"); }
    QColor muted() const { return color("muted"); }
    QColor success() const { return color("green"); }
    QColor warning() const { return color("yellow"); }
    QColor danger() const { return color("red"); }
    QVariantMap colors() const;
    bool light() const { return m_light; }
    int radius() const { return m_radius; }
    int fontSize() const { return m_fontSize; }
    QString source() const { return m_source; }
    QString webThemeJson() const;

    struct Palette {
        QHash<QString, QColor> colors;
        bool light = true;
        bool valid = false;
    };
    static Palette readThemeColors(const QString &path);
    static int readShellFontSize(const QString &path, int fallback = 13);

signals:
    void changed();

private slots:
    void onPortalSettingChanged(const QString &ns, const QString &key, const QDBusVariant &value);

private:
    QColor color(const QString &key) const;
    void reload();
    void applyPortalSettings();
    void refreshRounding();
    void rearmWatcher();
    void connectPortalSignals();

    QString m_directory;
    QString m_shellConfig;
    QString m_source = QStringLiteral("fallback");
    QHash<QString, QColor> m_colors;
    bool m_light = true;
    int m_radius = 6;
    int m_fontSize = 13;
    bool m_portalEnabled = true;
    bool m_portalDark = false;
    bool m_portalHasScheme = false;
    QColor m_portalAccent;
    double m_portalScale = 1.0;

    QFileSystemWatcher m_watcher;
    QTimer m_debounce;
    QString m_hyprctl;
    bool m_roundingAgain = false;
    QProcess m_roundingProcess;
    QTimer m_roundingTimeout;
    QLocalSocket m_events;
    QTimer m_reconnect;
};
