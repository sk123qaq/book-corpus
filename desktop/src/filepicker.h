#pragma once

#include <QObject>
#include <QString>
#include <QStringList>

// Abstract file picker so tests can inject a fake without touching D-Bus portals.
class FilePicker : public QObject {
    Q_OBJECT

public:
    explicit FilePicker(QObject *parent = nullptr) : QObject(parent) {}
    ~FilePicker() override = default;

    virtual void pickDirectory(const QString &title, const QString &requestId) = 0;
    virtual void pickBooks(const QString &title, const QStringList &extensions, const QString &requestId) = 0;

signals:
    void filesChosen(const QString &requestId, const QStringList &paths);
    void failed(const QString &requestId, const QString &message);
};
