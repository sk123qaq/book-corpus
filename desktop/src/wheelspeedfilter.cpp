#include "wheelspeedfilter.h"

#include <QEasingCurve>
#include <QEvent>
#include <QInputDevice>
#include <QQuickItem>
#include <QQuickWindow>
#include <QVariantAnimation>
#include <QWheelEvent>

#include <algorithm>
#include <cmath>

namespace {

bool isVisibleAndEnabled(const QQuickItem *item) {
    return item && item->isVisible() && item->opacity() > 0.0;
}

bool flickableBounds(const QQuickItem *flickable, bool horizontal, qreal &minPos, qreal &maxPos, qreal &curPos) {
    if (!flickable || !flickable->inherits("QQuickFlickable"))
        return false;
    if (!flickable->property("interactive").toBool())
        return false;

    const qreal viewport = horizontal ? flickable->width() : flickable->height();
    const qreal content = flickable->property(horizontal ? "contentWidth" : "contentHeight").toReal();
    if (viewport <= 0.0 || content <= viewport + 1.0)
        return false;

    minPos = flickable->property(horizontal ? "originX" : "originY").toReal();
    maxPos = minPos + std::max<qreal>(0.0, content - viewport);
    curPos = flickable->property(horizontal ? "contentX" : "contentY").toReal();
    return true;
}

struct HitResult {
    QQuickItem *movable = nullptr;
    QQuickItem *fallback = nullptr;
    bool hitWebEngine = false;
};

// Traverse the visible scene tree front-to-back (highest z first) looking
// specifically for scrollable Flickables or WebEngineViews under scenePos.
// This naturally sees through full-window transparent layers like ApplicationWindow's
// QQuickOverlay while still prioritizing open Popups/Dialogs inside QQuickOverlay.
void hitTestScrollTarget(QQuickItem *item, const QPointF &scenePos,
                         bool horizontal, qreal delta, HitResult &out) {
    if (!isVisibleAndEnabled(item) || out.movable || out.hitWebEngine)
        return;

    const QPointF localPos = item->mapFromScene(scenePos);
    const bool inside = item->contains(localPos);
    if (!inside && item->clip())
        return;

    if (inside && item->inherits("QQuickWebEngineView")) {
        out.hitWebEngine = true;
        return;
    }

    QList<QQuickItem *> children = item->childItems();
    if (!children.isEmpty()) {
        std::stable_sort(children.begin(), children.end(), [](const QQuickItem *a, const QQuickItem *b) {
            return a->z() < b->z();
        });
        for (int i = children.size() - 1; i >= 0; --i) {
            hitTestScrollTarget(children.at(i), scenePos, horizontal, delta, out);
            if (out.movable || out.hitWebEngine)
                return;
        }
    }

    if (!inside)
        return;

    qreal minP = 0.0, maxP = 0.0, curP = 0.0;
    if (flickableBounds(item, horizontal, minP, maxP, curP)) {
        if (!out.fallback)
            out.fallback = item;
        const bool canMove = (delta > 0.0 && curP < maxP - 0.5) || (delta < 0.0 && curP > minP + 0.5);
        if (canMove)
            out.movable = item;
    }
}

qreal streakMultiplier(int streak) {
    // Progressive wheel acceleration on rapid consecutive ticks (Chromium/Electron feel).
    static constexpr qreal kTable[] = {1.0, 1.35, 1.75, 2.2, 2.6, 3.0};
    const int idx = std::clamp(streak, 0, static_cast<int>(std::size(kTable)) - 1);
    return kTable[idx];
}

} // namespace

WheelSpeedFilter::WheelSpeedFilter(QObject *parent, qreal pixelsPerNotch, int durationMs, qreal touchpadScale)
    : QObject(parent), m_pixelsPerNotch(pixelsPerNotch), m_durationMs(durationMs), m_touchpadScale(touchpadScale) {}

WheelSpeedFilter::~WheelSpeedFilter() {
    for (auto &st : m_vAnims) {
        if (st.anim)
            st.anim->stop();
    }
    for (auto &st : m_hAnims) {
        if (st.anim)
            st.anim->stop();
    }
}

QQuickItem *WheelSpeedFilter::findScrollableFlickable(QQuickItem *root, const QPointF &scenePos,
                                                      bool horizontal, qreal delta) const {
    HitResult res;
    hitTestScrollTarget(root, scenePos, horizontal, delta, res);
    if (res.hitWebEngine)
        return nullptr;
    return res.movable ? res.movable : res.fallback;
}

void WheelSpeedFilter::stopAnim(QQuickItem *flickable, bool horizontal) {
    auto &map = horizontal ? m_hAnims : m_vAnims;
    auto it = map.find(flickable);
    if (it != map.end() && it->anim) {
        it->anim->stop();
        it->hasLastApplied = false;
        it->streak = 0;
        it->lastDir = 0;
    }
}

void WheelSpeedFilter::directScroll(QQuickItem *flickable, bool horizontal, qreal delta) {
    stopAnim(flickable, horizontal);
    qreal minP = 0.0, maxP = 0.0, curP = 0.0;
    if (!flickableBounds(flickable, horizontal, minP, maxP, curP))
        return;
    QMetaObject::invokeMethod(flickable, "cancelFlick");
    const qreal next = std::clamp(curP + delta, minP, maxP);
    flickable->setProperty(horizontal ? "contentX" : "contentY", next);
}

void WheelSpeedFilter::animateScroll(QQuickItem *flickable, bool horizontal, qreal baseDelta) {
    qreal minP = 0.0, maxP = 0.0, curP = 0.0;
    if (!flickableBounds(flickable, horizontal, minP, maxP, curP))
        return;

    QMetaObject::invokeMethod(flickable, "cancelFlick");

    auto &map = horizontal ? m_hAnims : m_vAnims;
    auto it = map.find(flickable);
    if (it == map.end()) {
        ScrollAnim st;
        st.item = flickable;
        st.horizontal = horizontal;
        st.anim = new QVariantAnimation(this);
        // Chromium ImpulseCurve approximation: steep initial velocity (~76% in first 25% of duration),
        // silky glide into target at 120-160Hz VSync.
        st.anim->setEasingCurve(QEasingCurve::OutQuint);
        const char *propName = horizontal ? "contentX" : "contentY";
        QPointer<QQuickItem> guarded(flickable);
        connect(st.anim, &QVariantAnimation::valueChanged, this, [this, guarded, horizontal, propName](const QVariant &v) {
            auto &m = horizontal ? m_hAnims : m_vAnims;
            auto found = m.find(guarded.data());
            if (!guarded || found == m.end()) {
                if (found != m.end() && found->anim)
                    found->anim->stop();
                return;
            }
            // If code or user jumped contentY/X externally (e.g. chapter switch or scrollbar drag), yield immediately.
            const qreal live = guarded->property(propName).toReal();
            if (found->hasLastApplied && std::abs(live - found->lastApplied) > 2.5) {
                found->anim->stop();
                found->hasLastApplied = false;
                found->streak = 0;
                return;
            }
            qreal bMin = 0.0, bMax = 0.0, bCur = 0.0;
            if (!flickableBounds(guarded, horizontal, bMin, bMax, bCur)) {
                found->anim->stop();
                found->hasLastApplied = false;
                return;
            }
            const qreal clamped = std::clamp(v.toReal(), bMin, bMax);
            found->lastApplied = clamped;
            found->hasLastApplied = true;
            guarded->setProperty(propName, clamped);
        });
        connect(st.anim, &QVariantAnimation::finished, this, [this, guarded, horizontal]() {
            auto &m = horizontal ? m_hAnims : m_vAnims;
            auto found = m.find(guarded.data());
            if (found != m.end())
                found->hasLastApplied = false;
        });
        connect(flickable, &QObject::destroyed, this, [this, flickable, horizontal]() {
            auto &m = horizontal ? m_hAnims : m_vAnims;
            auto found = m.find(flickable);
            if (found != m.end()) {
                if (found->anim) {
                    found->anim->stop();
                    found->anim->deleteLater();
                }
                m.erase(found);
            }
        });
        it = map.insert(flickable, st);
    }

    ScrollAnim &st = it.value();
    const int dir = baseDelta >= 0.0 ? 1 : -1;
    const bool rapidSameDir = st.lastWheelTimer.isValid() && st.lastWheelTimer.elapsed() <= 220 && st.lastDir == dir;
    if (rapidSameDir)
        st.streak = std::min(st.streak + 1, 5);
    else
        st.streak = 0;
    st.lastDir = dir;
    st.lastWheelTimer.restart();

    const qreal delta = baseDelta * streakMultiplier(st.streak);

    const bool running = st.anim && st.anim->state() == QAbstractAnimation::Running;
    // Detect if position jumped externally since our last tick.
    const bool externalJump = running && st.hasLastApplied && std::abs(curP - st.lastApplied) > 2.5;
    // On direction reversal mid-animation, pivot cleanly from current live position instead of old target.
    const bool reversed = running && ((st.target - curP) * delta < 0.0);
    const qreal base = (running && !externalJump && !reversed) ? st.target : curP;
    const qreal nextTarget = std::clamp(base + delta, minP, maxP);

    if (std::abs(nextTarget - curP) < 0.5) {
        if (st.anim)
            st.anim->stop();
        st.hasLastApplied = false;
        return;
    }

    st.target = nextTarget;
    st.lastApplied = curP;
    st.hasLastApplied = true;
    st.anim->stop();
    st.anim->setStartValue(curP);
    st.anim->setEndValue(nextTarget);
    const int dur = st.streak >= 2 ? std::min(m_durationMs + 35, 240) : m_durationMs;
    st.anim->setDuration(dur);
    st.anim->start();
}

bool WheelSpeedFilter::eventFilter(QObject *obj, QEvent *event) {
    if (event->type() != QEvent::Wheel)
        return QObject::eventFilter(obj, event);

    auto *win = qobject_cast<QQuickWindow *>(obj);
    if (!win || !win->contentItem())
        return QObject::eventFilter(obj, event);

    auto *we = static_cast<QWheelEvent *>(event);
    if (we->modifiers().testFlag(Qt::ControlModifier))
        return QObject::eventFilter(obj, event);

    const QPoint px = we->pixelDelta();
    const QPoint ang = we->angleDelta();
    if (px.isNull() && ang.isNull())
        return QObject::eventFilter(obj, event);

    const bool isTouchpad = (we->phase() != Qt::NoScrollPhase)
                            || (we->pointingDevice()
                                && we->pointingDevice()->type() == QInputDevice::DeviceType::TouchPad);
    const bool useDirectPixel = isTouchpad && !px.isNull();
    const bool shiftHeld = we->modifiers().testFlag(Qt::ShiftModifier);
    qreal dx = useDirectPixel
                   ? -static_cast<qreal>(px.x()) * m_touchpadScale
                   : -(static_cast<qreal>(ang.x()) / 120.0) * m_pixelsPerNotch;
    qreal dy = useDirectPixel
                   ? -static_cast<qreal>(px.y()) * m_touchpadScale
                   : -(static_cast<qreal>(ang.y()) / 120.0) * m_pixelsPerNotch;
    if (shiftHeld && std::abs(dx) < 0.5 && std::abs(dy) >= 0.5) {
        dx = dy;
        dy = 0.0;
    }

    const bool horizontal = std::abs(dx) > std::abs(dy);
    const qreal delta = horizontal ? dx : dy;
    if (std::abs(delta) < 0.5)
        return QObject::eventFilter(obj, event);

    QQuickItem *flickable = findScrollableFlickable(win->contentItem(), we->position(), horizontal, delta);
    if (!flickable)
        return QObject::eventFilter(obj, event);

    if (useDirectPixel)
        directScroll(flickable, horizontal, delta);
    else
        animateScroll(flickable, horizontal, delta);

    we->accept();
    return true;
}
