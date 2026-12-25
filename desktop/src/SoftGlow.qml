import QtQuick

Canvas {
    id: root
    property color glowColor: theme.accent
    property real glowAlpha: theme.light ? 0.14 : 0.18
    property real centerX: 0.88
    property real centerY: -0.05
    property real radiusPx: 260

    onGlowColorChanged: requestPaint()
    onGlowAlphaChanged: requestPaint()
    onCenterXChanged: requestPaint()
    onCenterYChanged: requestPaint()
    onRadiusPxChanged: requestPaint()
    onWidthChanged: requestPaint()
    onHeightChanged: requestPaint()

    onPaint: {
        const ctx = getContext("2d")
        ctx.reset()
        const cx = width * centerX
        const cy = height * centerY
        const r = Math.max(radiusPx, 40)
        const grad = ctx.createRadialGradient(cx, cy, 0, cx, cy, r)
        grad.addColorStop(0.0, Qt.rgba(glowColor.r, glowColor.g, glowColor.b, glowAlpha).toString())
        grad.addColorStop(0.55, Qt.rgba(glowColor.r, glowColor.g, glowColor.b, glowAlpha * 0.25).toString())
        grad.addColorStop(1.0, "rgba(0,0,0,0)")
        ctx.fillStyle = grad
        ctx.fillRect(0, 0, width, height)
    }
}
