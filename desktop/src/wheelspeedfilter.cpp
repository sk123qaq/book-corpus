#include "wheelspeedfilter.h"

#include <QCoreApplication>
#include <QEvent>
#include <QQuickWindow>
#include <QWheelEvent>

#include <cmath>

namespace {

QPoint scalePoint(const QPoint &pt, qreal factor) {
    if (pt.isNull())
        return pt;
    return QPoint(static_cast<int>(std::lround(pt.x() * factor)),
                  static_cast<int>(std::lround(pt.y() * factor)));
}

} // namespace

WheelSpeedFilter::WheelSpeedFilter(QObject *parent, qreal wheelScale, qreal touchpadScale)
    : QObject(parent), m_wheelScale(wheelScale), m_touchpadScale(touchpadScale) {}

bool WheelSpeedFilter::eventFilter(QObject *obj, QEvent *event) {
    if (m_forwarding || event->type() != QEvent::Wheel)
        return QObject::eventFilter(obj, event);

    // Scale once at the QQuickWindow boundary before Qt Quick dispatches to items.
    if (!qobject_cast<QQuickWindow *>(obj))
        return QObject::eventFilter(obj, event);

    auto *we = static_cast<QWheelEvent *>(event);
    if (we->modifiers().testFlag(Qt::ControlModifier))
        return QObject::eventFilter(obj, event);

    const bool hasPixel = !we->pixelDelta().isNull();
    const qreal factor = hasPixel ? m_touchpadScale : m_wheelScale;
    if (factor <= 1.0)
        return QObject::eventFilter(obj, event);

    const QPoint scaledPixel = scalePoint(we->pixelDelta(), factor);
    const QPoint scaledAngle = scalePoint(we->angleDelta(), factor);
    if (scaledPixel == we->pixelDelta() && scaledAngle == we->angleDelta())
        return QObject::eventFilter(obj, event);

    QWheelEvent scaled(we->position(),
                       we->globalPosition(),
                       scaledPixel,
                       scaledAngle,
                       we->buttons(),
                       we->modifiers(),
                       we->phase(),
                       we->inverted(),
                       we->source(),
                       we->pointingDevice());

    m_forwarding = true;
    QCoreApplication::sendEvent(obj, &scaled);
    m_forwarding = false;
    we->setAccepted(scaled.isAccepted());
    return true;
}
