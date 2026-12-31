#pragma once

#include <QObject>

// Global QQuickWindow wheel event filter that accelerates desktop mouse-wheel
// and touchpad scrolling across all Flickable / ListView / GridView pages while
// leaving Ctrl+Wheel zoom gestures untouched.
class WheelSpeedFilter : public QObject {
    Q_OBJECT

public:
    explicit WheelSpeedFilter(QObject *parent = nullptr,
                              qreal wheelScale = 2.5,
                              qreal touchpadScale = 1.8);

    qreal wheelScale() const { return m_wheelScale; }
    qreal touchpadScale() const { return m_touchpadScale; }

protected:
    bool eventFilter(QObject *obj, QEvent *event) override;

private:
    qreal m_wheelScale = 2.5;
    qreal m_touchpadScale = 1.8;
    bool m_forwarding = false;
};
