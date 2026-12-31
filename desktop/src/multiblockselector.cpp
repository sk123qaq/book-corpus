#include "multiblockselector.h"

#include <QEvent>
#include <QMouseEvent>
#include <QRectF>

#include <algorithm>
#include <cmath>
#include <limits>

namespace {
constexpr qreal kAutoScrollEdgePx = 36.0;
constexpr qreal kAutoScrollStepPx = 18.0;
constexpr int kAutoScrollIntervalMs = 30;
} // namespace

MultiBlockSelector::MultiBlockSelector(QObject *parent) : QObject(parent) {
    m_scrollTimer.setInterval(kAutoScrollIntervalMs);
    connect(&m_scrollTimer, &QTimer::timeout, this, &MultiBlockSelector::onAutoScrollTick);
}

MultiBlockSelector::~MultiBlockSelector() {
    stopAutoScroll();
    detachWindow();
}

void MultiBlockSelector::setContainer(QQuickItem *flickable) {
    if (m_flickable == flickable)
        return;
    if (m_windowChangedConn) {
        disconnect(m_windowChangedConn);
        m_windowChangedConn = {};
    }
    detachWindow();
    stopAutoScroll();
    m_anchorEditor = nullptr;
    m_draggingMulti = false;
    m_flickable = flickable;
    if (!m_flickable)
        return;
    attachWindow(m_flickable->window());
    m_windowChangedConn = connect(m_flickable, &QQuickItem::windowChanged, this,
                                  [this](QQuickWindow *win) { attachWindow(win); });
}

void MultiBlockSelector::attachWindow(QQuickWindow *win) {
    if (m_window == win)
        return;
    detachWindow();
    m_window = win;
    if (m_window)
        m_window->installEventFilter(this);
}

void MultiBlockSelector::detachWindow() {
    if (m_window) {
        m_window->removeEventFilter(this);
        m_window = nullptr;
    }
}

void MultiBlockSelector::pruneDeadEditors() {
    m_editors.erase(std::remove_if(m_editors.begin(), m_editors.end(),
                                   [](const EditorEntry &e) { return e.item.isNull(); }),
                    m_editors.end());
}

void MultiBlockSelector::sortEditors() {
    std::sort(m_editors.begin(), m_editors.end(),
              [](const EditorEntry &a, const EditorEntry &b) { return a.orderIndex < b.orderIndex; });
}

bool MultiBlockSelector::isEditorUsable(const QQuickItem *item) {
    return item && item->isVisible() && item->width() > 0.0 && item->height() > 0.0;
}

int MultiBlockSelector::findEditorIndex(const QQuickItem *editor) const {
    for (int i = 0; i < m_editors.size(); ++i) {
        if (m_editors.at(i).item == editor)
            return i;
    }
    return -1;
}

void MultiBlockSelector::registerEditor(QQuickItem *editor, const QString &blockId, int orderIndex) {
    if (!editor)
        return;
    pruneDeadEditors();
    const int existing = findEditorIndex(editor);
    if (existing >= 0) {
        m_editors[existing].blockId = blockId;
        m_editors[existing].orderIndex = orderIndex;
        sortEditors();
        return;
    }
    EditorEntry entry;
    entry.item = editor;
    entry.blockId = blockId;
    entry.orderIndex = orderIndex;
    m_editors.append(entry);
    sortEditors();
    connect(editor, &QObject::destroyed, this, [this, editor] { unregisterEditor(editor); });
}

void MultiBlockSelector::unregisterEditor(QQuickItem *editor) {
    if (editor && m_anchorEditor == editor) {
        m_anchorEditor = nullptr;
        m_anchorOrder = -1;
        m_draggingMulti = false;
        stopAutoScroll();
    }
    m_editors.erase(std::remove_if(m_editors.begin(), m_editors.end(),
                                   [editor](const EditorEntry &e) {
                                       return e.item.isNull() || e.item == editor;
                                   }),
                    m_editors.end());
}

void MultiBlockSelector::setSelectionState(const QStringList &blockIds, const QString &combinedText, bool active) {
    const bool activeChangedFlag = (m_active != active);
    const bool selChangedFlag = (m_selectedBlockIds != blockIds || m_selectedText != combinedText);
    m_active = active;
    m_selectedBlockIds = blockIds;
    m_selectedText = combinedText;
    if (selChangedFlag)
        emit selectionChanged();
    if (activeChangedFlag)
        emit activeChanged();
}

void MultiBlockSelector::clearSelection() {
    stopAutoScroll();
    m_anchorEditor = nullptr;
    m_anchorOrder = -1;
    m_draggingMulti = false;
    pruneDeadEditors();
    for (const EditorEntry &e : std::as_const(m_editors)) {
        if (e.item)
            editorDeselect(e.item);
    }
    setSelectionState({}, {}, false);
}

void MultiBlockSelector::selectBlockRange(int fromOrder, int toOrder) {
    pruneDeadEditors();
    sortEditors();
    const int lo = qMin(fromOrder, toOrder);
    const int hi = qMax(fromOrder, toOrder);
    for (const EditorEntry &e : std::as_const(m_editors)) {
        if (!isEditorUsable(e.item))
            continue;
        if (e.orderIndex >= lo && e.orderIndex <= hi)
            editorSelectAll(e.item);
        else
            editorDeselect(e.item);
    }
    finalizeSelection(QPointF());
}

int MultiBlockSelector::editorLength(QQuickItem *editor) {
    if (!editor)
        return 0;
    return qMax(0, editor->property("length").toInt());
}

int MultiBlockSelector::editorPositionAt(QQuickItem *editor, const QPointF &scenePos) {
    if (!editor)
        return 0;
    const QPointF local = editor->mapFromScene(scenePos);
    const qreal cx = qBound(0.0, local.x(), editor->width());
    const qreal cy = qBound(0.0, local.y(), editor->height());
    int pos = 0;
    QMetaObject::invokeMethod(editor, "positionAt", Qt::DirectConnection,
                              Q_RETURN_ARG(int, pos), Q_ARG(qreal, cx), Q_ARG(qreal, cy));
    return qBound(0, pos, editorLength(editor));
}

void MultiBlockSelector::editorSelect(QQuickItem *editor, int start, int end) {
    if (!editor)
        return;
    const int len = editorLength(editor);
    const int s = qBound(0, start, len);
    const int e = qBound(0, end, len);
    QMetaObject::invokeMethod(editor, "select", Qt::DirectConnection,
                              Q_ARG(int, s), Q_ARG(int, e));
}

void MultiBlockSelector::editorSelectAll(QQuickItem *editor) {
    if (!editor)
        return;
    QMetaObject::invokeMethod(editor, "selectAll", Qt::DirectConnection);
}

void MultiBlockSelector::editorDeselect(QQuickItem *editor) {
    if (!editor)
        return;
    QMetaObject::invokeMethod(editor, "deselect", Qt::DirectConnection);
}

QString MultiBlockSelector::editorSelectedText(const QQuickItem *editor) {
    if (!editor)
        return {};
    return editor->property("selectedText").toString();
}

QRectF MultiBlockSelector::editorPositionRect(QQuickItem *editor, int pos) {
    if (!editor)
        return {};
    QRectF r;
    QMetaObject::invokeMethod(editor, "positionToRectangle", Qt::DirectConnection,
                              Q_RETURN_ARG(QRectF, r), Q_ARG(int, qBound(0, pos, editorLength(editor))));
    return r;
}

int MultiBlockSelector::hitEditorIndex(const QPointF &scenePos) const {
    for (int i = 0; i < m_editors.size(); ++i) {
        const EditorEntry &e = m_editors.at(i);
        if (!isEditorUsable(e.item))
            continue;
        const QPointF local = e.item->mapFromScene(scenePos);
        if (local.x() >= 0.0 && local.x() <= e.item->width()
            && local.y() >= 0.0 && local.y() <= e.item->height()) {
            return i;
        }
    }
    return -1;
}

int MultiBlockSelector::nearestEditorIndexAtY(qreal sceneY) const {
    if (m_flickable) {
        const QPointF topLeft = m_flickable->mapToScene(QPointF(0.0, 0.0));
        const qreal bottom = topLeft.y() + m_flickable->height();
        if (sceneY < topLeft.y() - kAutoScrollEdgePx || sceneY > bottom + kAutoScrollEdgePx)
            return -1;
    }
    int bestIdx = -1;
    qreal bestDist = std::numeric_limits<qreal>::max();
    for (int i = 0; i < m_editors.size(); ++i) {
        const EditorEntry &e = m_editors.at(i);
        if (!isEditorUsable(e.item))
            continue;
        const qreal top = e.item->mapToScene(QPointF(0.0, 0.0)).y();
        const qreal bottom = top + e.item->height();
        qreal dist = 0.0;
        if (sceneY < top)
            dist = top - sceneY;
        else if (sceneY > bottom)
            dist = sceneY - bottom;
        if (dist < bestDist) {
            bestDist = dist;
            bestIdx = i;
        }
    }
    return bestIdx;
}

bool MultiBlockSelector::eventFilter(QObject *watched, QEvent *event) {
    if (watched != m_window || !m_flickable || !m_flickable->isVisible() || !m_flickable->isEnabled())
        return QObject::eventFilter(watched, event);

    switch (event->type()) {
    case QEvent::MouseButtonPress: {
        auto *me = static_cast<QMouseEvent *>(event);
        if (me->button() != Qt::LeftButton)
            return false;
        pruneDeadEditors();
        const QPointF scenePos = me->scenePosition();
        const QPointF flickLocal = m_flickable->mapFromScene(scenePos);
        if (flickLocal.x() < 0.0 || flickLocal.x() > m_flickable->width()
            || flickLocal.y() < 0.0 || flickLocal.y() > m_flickable->height()) {
            m_anchorEditor = nullptr;
            m_anchorOrder = -1;
            return false;
        }
        if (m_active) {
            for (const EditorEntry &e : std::as_const(m_editors)) {
                if (e.item)
                    editorDeselect(e.item);
            }
            setSelectionState({}, {}, false);
        }
        const int idx = hitEditorIndex(scenePos);
        if (idx < 0) {
            m_anchorEditor = nullptr;
            m_anchorOrder = -1;
            return false;
        }
        const EditorEntry &entry = m_editors.at(idx);
        m_anchorEditor = entry.item;
        m_anchorOrder = entry.orderIndex;
        m_pressScenePos = scenePos;
        m_lastScenePos = scenePos;
        m_anchorCharPos = editorPositionAt(entry.item, scenePos);
        m_draggingMulti = false;
        // Never consume press so normal clicks, links, footnotes, and single-block selection work.
        return false;
    }
    case QEvent::MouseMove: {
        auto *me = static_cast<QMouseEvent *>(event);
        if (!m_anchorEditor || !(me->buttons() & Qt::LeftButton))
            return false;
        pruneDeadEditors();
        const QPointF scenePos = me->scenePosition();
        m_lastScenePos = scenePos;

        int targetIdx = hitEditorIndex(scenePos);
        if (targetIdx < 0)
            targetIdx = nearestEditorIndexAtY(scenePos.y());
        if (targetIdx < 0)
            return m_draggingMulti;

        const EditorEntry &target = m_editors.at(targetIdx);
        if (!m_draggingMulti) {
            if (target.orderIndex == m_anchorOrder)
                return false; // Let native single-block drag handle it.
            m_draggingMulti = true;
            emit multiSelectionStarted();
        }
        updateDragSelection(scenePos);
        updateAutoScroll(scenePos);
        return true;
    }
    case QEvent::MouseButtonRelease: {
        stopAutoScroll();
        if (!m_anchorEditor && !m_draggingMulti)
            return false;
        auto *me = static_cast<QMouseEvent *>(event);
        const bool wasMulti = m_draggingMulti;
        m_anchorEditor = nullptr;
        m_anchorOrder = -1;
        m_draggingMulti = false;
        if (wasMulti) {
            finalizeSelection(me->scenePosition());
            return true; // Consume release so Qt doesn't collapse the selection.
        }
        return false;
    }
    default:
        break;
    }
    return QObject::eventFilter(watched, event);
}

void MultiBlockSelector::updateDragSelection(const QPointF &scenePos) {
    if (!m_anchorEditor)
        return;
    int targetIdx = hitEditorIndex(scenePos);
    if (targetIdx < 0)
        targetIdx = nearestEditorIndexAtY(scenePos.y());
    if (targetIdx < 0)
        return;

    const EditorEntry &target = m_editors.at(targetIdx);
    const int targetOrder = target.orderIndex;
    const int targetPos = editorPositionAt(target.item, scenePos);
    const int targetLen = editorLength(target.item);
    const int anchorLen = editorLength(m_anchorEditor);

    for (const EditorEntry &e : std::as_const(m_editors)) {
        if (!isEditorUsable(e.item))
            continue;
        if (targetOrder > m_anchorOrder) {
            if (e.orderIndex == m_anchorOrder)
                editorSelect(e.item, m_anchorCharPos, anchorLen);
            else if (e.orderIndex > m_anchorOrder && e.orderIndex < targetOrder)
                editorSelectAll(e.item);
            else if (e.orderIndex == targetOrder)
                editorSelect(e.item, 0, targetPos);
            else
                editorDeselect(e.item);
        } else if (targetOrder < m_anchorOrder) {
            if (e.orderIndex == m_anchorOrder)
                editorSelect(e.item, 0, m_anchorCharPos);
            else if (e.orderIndex < m_anchorOrder && e.orderIndex > targetOrder)
                editorSelectAll(e.item);
            else if (e.orderIndex == targetOrder)
                editorSelect(e.item, targetPos, targetLen);
            else
                editorDeselect(e.item);
        } else {
            if (e.orderIndex == m_anchorOrder)
                editorSelect(e.item, qMin(m_anchorCharPos, targetPos), qMax(m_anchorCharPos, targetPos));
            else
                editorDeselect(e.item);
        }
    }
}

void MultiBlockSelector::finalizeSelection(const QPointF &fallbackScenePos) {
    pruneDeadEditors();
    sortEditors();

    QStringList blockIds;
    QStringList texts;
    QQuickItem *firstEditor = nullptr;
    for (const EditorEntry &e : std::as_const(m_editors)) {
        if (!isEditorUsable(e.item))
            continue;
        const QString sel = editorSelectedText(e.item);
        if (sel.isEmpty())
            continue;
        if (!firstEditor)
            firstEditor = e.item;
        texts.append(sel);
        const QString bid = e.blockId.trimmed();
        if (!bid.isEmpty() && !blockIds.contains(bid))
            blockIds.append(bid);
    }

    const QString combined = texts.join(QStringLiteral("\n\n"));
    const bool hasSelection = !combined.isEmpty() || !blockIds.isEmpty();
    setSelectionState(blockIds, combined, hasSelection);
    if (!hasSelection)
        return;

    qreal sceneX = fallbackScenePos.x();
    qreal sceneY = fallbackScenePos.y();
    qreal sceneBottomY = fallbackScenePos.y();
    if (firstEditor) {
        const int selStart = firstEditor->property("selectionStart").toInt();
        const QRectF localRect = editorPositionRect(firstEditor, selStart);
        const QPointF tl = firstEditor->mapToScene(localRect.topLeft());
        const QPointF br = firstEditor->mapToScene(localRect.bottomRight());
        sceneX = tl.x();
        sceneY = tl.y();
        sceneBottomY = br.y();
    }
    emit multiSelectionFinished(blockIds, combined, sceneX, sceneY, sceneBottomY);
}

void MultiBlockSelector::updateAutoScroll(const QPointF &scenePos) {
    if (!m_flickable || !m_draggingMulti) {
        stopAutoScroll();
        return;
    }
    const QPointF local = m_flickable->mapFromScene(scenePos);
    const qreal h = m_flickable->height();
    if (local.y() < kAutoScrollEdgePx) {
        const qreal ratio = qBound(0.15, (kAutoScrollEdgePx - local.y()) / kAutoScrollEdgePx, 1.0);
        m_scrollDelta = -kAutoScrollStepPx * ratio;
    } else if (local.y() > h - kAutoScrollEdgePx) {
        const qreal ratio = qBound(0.15, (local.y() - (h - kAutoScrollEdgePx)) / kAutoScrollEdgePx, 1.0);
        m_scrollDelta = kAutoScrollStepPx * ratio;
    } else {
        m_scrollDelta = 0.0;
    }
    if (std::abs(m_scrollDelta) > 0.01) {
        if (!m_scrollTimer.isActive())
            m_scrollTimer.start();
    } else {
        stopAutoScroll();
    }
}

void MultiBlockSelector::stopAutoScroll() {
    m_scrollDelta = 0.0;
    if (m_scrollTimer.isActive())
        m_scrollTimer.stop();
}

void MultiBlockSelector::onAutoScrollTick() {
    if (!m_flickable || !m_draggingMulti || std::abs(m_scrollDelta) < 0.01) {
        stopAutoScroll();
        return;
    }
    const qreal curY = m_flickable->property("contentY").toReal();
    const qreal contentH = m_flickable->property("contentHeight").toReal();
    const qreal viewH = m_flickable->height();
    const qreal maxY = qMax(0.0, contentH - viewH);
    const qreal nextY = qBound(0.0, curY + m_scrollDelta, maxY);
    if (std::abs(nextY - curY) > 0.01) {
        m_flickable->setProperty("contentY", nextY);
        updateDragSelection(m_lastScenePos);
    } else {
        stopAutoScroll();
    }
}
