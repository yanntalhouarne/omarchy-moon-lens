import QtQuick

// Procedural vector Moonlight icon (8-spoke circular moon emblem) rendered at native DPR
// in clean monochrome/greyscale following the active Omarchy theme.
Canvas {
  id: icon

  property color iconColor: "#d8dee9"
  property real rimAlpha: 0.36

  implicitWidth: 16
  implicitHeight: 16
  antialiasing: true
  renderStrategy: Canvas.Cooperative

  onIconColorChanged: requestPaint()
  onRimAlphaChanged: requestPaint()
  onWidthChanged: requestPaint()
  onHeightChanged: requestPaint()

  onPaint: {
    var ctx = getContext("2d")
    ctx.reset()
    ctx.clearRect(0, 0, width, height)

    var side = Math.min(width, height)
    if (side <= 2) return

    var cx = width * 0.5
    var cy = height * 0.5
    var rOuter = side * 0.465
    var rInner = rOuter * 0.75
    // Match Moonlight's 8-spoke circular emblem geometry (scaled slightly for crisp 13-16px bar icons)
    var spokeW = Math.max(0.82, side * 0.048)

    ctx.save()

    // 1. Bright monochrome inner moon disc
    ctx.fillStyle = iconColor
    ctx.beginPath()
    ctx.arc(cx, cy, rInner, 0, Math.PI * 2)
    ctx.fill()

    // 2. Cut the 4 diametric rays (0, 45, 90, 135 deg) cleanly out of the moon disc
    ctx.globalCompositeOperation = "destination-out"
    ctx.strokeStyle = "#000000"
    ctx.lineWidth = spokeW
    ctx.lineCap = "butt"
    var angles = [0, Math.PI * 0.25, Math.PI * 0.5, Math.PI * 0.75]
    for (var i = 0; i < angles.length; i++) {
      var a = angles[i]
      var dx = Math.cos(a) * (rInner + 1.0)
      var dy = Math.sin(a) * (rInner + 1.0)
      ctx.beginPath()
      ctx.moveTo(cx - dx, cy - dy)
      ctx.lineTo(cx + dx, cy + dy)
      ctx.stroke()
    }

    // 3. Paint the softer greyscale outer ring behind both the outer rim and the spoke slots
    ctx.globalCompositeOperation = "destination-over"
    ctx.fillStyle = Qt.rgba(iconColor.r, iconColor.g, iconColor.b, rimAlpha)
    ctx.beginPath()
    ctx.arc(cx, cy, rOuter, 0, Math.PI * 2)
    ctx.fill()

    ctx.restore()
  }
}
