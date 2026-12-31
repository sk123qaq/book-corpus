#pragma once

#include <QObject>
#include <QPointF>
#include <QPointer>
#include <QQuickItem>
#include <QQuickWindow>
#include <QString>
#include <QStringList>
#include <QTimer>
#include <QVector>

// Enables character-accurate mouse drag selection across multiple sibling
// Qt Quick TextEdit blocks inside a Flickable container.
class MultiBlockSelector : public QObject {
    Q_OBJECT
    Q_PROPERTY(bool active READ active NOTIFY activeChanged)
    Q_PROPERTY(QStringList selectedBlockIds READ selectedBlockIds NOTIFY selectionChanged)
    Q_PROPERTY(QString selectedText READ selectedText NOTIFY selectionChanged)

public:
    explicit MultiBlockSelector(QObject *parent = nullptr);
    ~MultiBlockSelector() override;

    bool active() const { return m_active; }
    QStringList selectedBlockIds() const { return m_selectedBlockIds; }
    QString selectedText() const { return m_selectedText; }

    Q_INVOKABLE void setContainer(QQuickItem *flickable);
    Q_INVOKABLE void registerEditor(QQuickItem *editor, const QString &blockId, int orderIndex);
    Q_INVOKABLE void unregisterEditor(QQuickItem *editor);
    Q_INVOKABLE void clearSelection();
    Q_INVOKABLE void selectBlockRange(int fromOrder, int toOrder);

signals:
    void multiSelectionStarted();
    void multiSelectionFinished(const QStringList &blockIds, const QString &combinedText,
                                qreal sceneX, qreal sceneY, qreal sceneBottomY);
    void activeChanged();
    void selectionChanged();

protected:
    bool eventFilter(QObject *watched, QEvent *event) override;

private:
    struct EditorEntry {
        QPointer<QQuickItem> item;
        QString blockId;
        int orderIndex = 0;
    };

    void attachWindow(QQuickWindow *win);
    void detachWindow();
    void pruneDeadEditors();
    void sortEditors();
    static bool isEditorUsable(const QQuickItem *item);
    int findEditorIndex(const QQuickItem *editor) const;
    int hitEditorIndex(const QPointF &scenePos) const;
    int nearestEditorIndexAtY(qreal sceneY) const;
    static int editorLength(QQuickItem *editor);
    static int editorPositionAt(QQuickItem *editor, const QPointF &scenePos);
    static void editorSelect(QQuickItem *editor, int start, int end);
    static void editorSelectAll(QQuickItem *editor);
    static void editorDeselect(QQuickItem *editor);
    static QString editorSelectedText(const QQuickItem *editor);
    static QRectF editorPositionRect(QQuickItem *editor, int pos);
    void updateDragSelection(const QPointF &scenePos);
    void finalizeSelection(const QPointF &fallbackScenePos);
    void updateAutoScroll(const QPointF &scenePos);
    void stopAutoScroll();
    void onAutoScrollTick();
    void setSelectionState(const QStringList &blockIds, const QString &combinedText, bool active);

    QPointer<QQuickItem> m_flickable;
    QPointer<QQuickWindow> m_window;
    QMetaObject::Connection m_windowChangedConn;

    QVector<EditorEntry> m_editors;
    bool m_active = false;
    QStringList m_selectedBlockIds;
    QString m_selectedText;

    QPointer<QQuickItem> m_anchorEditor;
    int m_anchorOrder = -1;
    int m_anchorCharPos = 0;
    QPointF m_pressScenePos;
    QPointF m_lastScenePos;
    bool m_draggingMulti = false;

    QTimer m_scrollTimer;
    qreal m_scrollDelta = 0.0;
};
