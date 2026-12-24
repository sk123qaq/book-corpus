#pragma once

#include <QObject>
#include <QString>

// Stores API keys in the desktop Secret Service (GNOME Keyring / KDE Wallet /
// libsecret) so plaintext keys never touch books.toml or JSON config files.
class SecretStore : public QObject {
    Q_OBJECT

public:
    explicit SecretStore(QObject *parent = nullptr);

    bool available() const;
    QString loadSecret(const QString &slot) const;
    bool saveSecret(const QString &slot, const QString &value, QString *errorOut = nullptr) const;
    bool hasSecret(const QString &slot) const;
    bool deleteSecret(const QString &slot, QString *errorOut = nullptr) const;
};
