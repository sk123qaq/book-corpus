#pragma once

#include <QElapsedTimer>
#include <QHash>
#include <QObject>
#include <QPointer>

class QQuickItem;
class QVariantAnimation;

// Global QQuickWindow wheel filter emulating Chromium / Electron (Antigravity)
// smooth scrolling:
//   - Discrete mouse wheel: Chromium ImpulseCurve-like fast-kick OutQuint ease
//     (~210 ms VSync-synced) with progressive acceleration on rapid notches
//     (100 px base step -> up to 2.8x on rapid spins, instant reset on pause or
//     direction reversal).
//   - Precision touchpad (Wayland pixelDelta): direct immediate scrolling (1.35x).
//   - Ctrl+Wheel zoom and embedded WebEngineViews are passed through untouched.
class WheelSpeedFilter : public QObject {
    Q_OBJECT

public:
    explicit WheelSpeedFilter(QObject *parent = nullptr,
                              qreal pixelsPerNotch = 100.0,
                              int durationMs = 210,
                              qreal touchpadScale = 1.35);
    ~WheelSpeedFilter() override;

    qreal pixelsPerNotch() const { return m_pixelsPerNotch; }
    int durationMs() const { return m_durationMs; }
    qreal touchpadScale() const { return m_touchpadScale; }

protected:
    bool eventFilter(QObject *obj, QEvent *event) override;

private:
    struct ScrollAnim {
        QPointer<QQuickItem> item;
        QPointer<QVariantAnimation> anim;
        qreal target = 0.0;
        qreal lastApplied = 0.0;
        bool hasLastApplied = false;
        bool horizontal = false;
        QElapsedTimer lastWheelTimer;
        int streak = 0;
        int lastDir = 0;
    };

    QQuickItem *findScrollableFlickable(QQuickItem *root, const QPointF &scenePos,
                                        bool horizontal, qreal delta) const;
    void animateScroll(QQuickItem *flickable, bool horizontal, qreal baseDelta);
    void directScroll(QQuickItem *flickable, bool horizontal, qreal delta);
    void stopAnim(QQuickItem *flickable, bool horizontal);

    qreal m_pixelsPerNotch = 100.0;
    int m_durationMs = 210;
    qreal m_touchpadScale = 1.35;
    QHash<QQuickItem *, ScrollAnim> m_vAnims;
    QHash<QQuickItem *, ScrollAnim> m_hAnims;
};
