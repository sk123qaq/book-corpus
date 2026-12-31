#pragma once

#include <QHash>
#include <QObject>
#include <QPointer>

class QQuickItem;
class QVariantAnimation;

// Global QQuickWindow wheel filter that replaces Qt Quick's mobile touch-flick
// wheel inertia with standard web-browser (Chromium-like) smooth scrolling:
//   - Discrete mouse wheel: linear 120 px per notch, 145 ms OutCubic VSync ease,
//     smoothly retargeted on rapid notches, auto-cancels on external jumps.
//   - Precision touchpad (pixelDelta): direct 1:1 pixel scrolling.
//   - Ctrl+Wheel zoom and embedded WebEngineViews are passed through untouched.
class WheelSpeedFilter : public QObject {
    Q_OBJECT

public:
    explicit WheelSpeedFilter(QObject *parent = nullptr,
                              qreal pixelsPerNotch = 120.0,
                              int durationMs = 145);
    ~WheelSpeedFilter() override;

    qreal pixelsPerNotch() const { return m_pixelsPerNotch; }
    int durationMs() const { return m_durationMs; }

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
    };

    QQuickItem *findScrollableFlickable(QQuickItem *root, const QPointF &scenePos,
                                        bool horizontal, qreal delta) const;
    void animateScroll(QQuickItem *flickable, bool horizontal, qreal delta);
    void directScroll(QQuickItem *flickable, bool horizontal, qreal delta);
    void stopAnim(QQuickItem *flickable, bool horizontal);

    qreal m_pixelsPerNotch = 120.0;
    int m_durationMs = 145;
    QHash<QQuickItem *, ScrollAnim> m_vAnims;
    QHash<QQuickItem *, ScrollAnim> m_hAnims;
};
