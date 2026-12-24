#pragma once

#include "filepicker.h"

#include <QDBusMessage>
#include <QDBusObjectPath>
#include <QHash>
#include <QVariantMap>

// Native file/directory chooser backed by xdg-desktop-portal (works identically
// on Omarchy/Hyprland and Fedora GNOME/KDE).
class PortalFilePicker : public FilePicker {
    Q_OBJECT

public:
    explicit PortalFilePicker(QObject *parent = nullptr);
    ~PortalFilePicker() override;

    void pickDirectory(const QString &title, const QString &requestId) override;
    void pickBooks(const QString &title, const QStringList &extensions, const QString &requestId) override;

private slots:
    void onPortalResponse(uint response, const QVariantMap &results, const QDBusMessage &message);

private:
    void openPortal(const QString &title, const QVariantMap &options, const QString &requestId);
    QString nextToken();

    QHash<QString, QString> m_pending;
    quint64 m_counter = 0;
};
