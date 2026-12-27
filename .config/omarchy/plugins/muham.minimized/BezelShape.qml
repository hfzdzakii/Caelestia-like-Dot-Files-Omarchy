import QtQuick
import QtQuick.Shapes
import qs.Commons

// Bezel-matched drawer body with concave ears that merge into the bottom bezel,
// plus the accent outline of caelestia.frame. Same shape as in muham.deck.
Shape {
  id: sh
  property real yPad: 1
  property real earRadius: 22
  property real bodyRadius: 22
  property real bodyW: 0
  property real bodyH: 0
  property real bridge: 0
  property real slideProgress: 1.0
  property color bezelColor: "black"
  property color hairColor: "transparent"
  readonly property real totalW: bodyW + earRadius * 2

  antialiasing: true
  preferredRendererType: Shape.CurveRenderer

  readonly property real visH: Math.max(0, bodyH * slideProgress)
  readonly property real yEdge: yPad + bodyH
  readonly property real yTop: yEdge - visH
  readonly property real yBottom: yEdge + bridge
  readonly property real xLeft: earRadius
  readonly property real xRight: earRadius + bodyW

  readonly property real maxE: earRadius
  readonly property real maxB: Math.min(bodyRadius, bodyW / 2)
  readonly property real s: Math.min(1.0, Math.max(0.0, visH / Math.max(1.0, maxE + maxB)))
  readonly property real u: s * s * (3.0 - 2.0 * s)
  readonly property real earH: s < 1.0 ? (visH * maxE / Math.max(1.0, maxE + maxB)) : maxE
  readonly property real bodyHCur: s < 1.0 ? (visH * maxB / Math.max(1.0, maxE + maxB)) : maxB
  readonly property real yEarEnd: yEdge - earH
  readonly property real yBodyStart: yTop + bodyHCur

  readonly property real kd: 0.05228475
  readonly property real c1Ratio: 0.5 + kd * u
  readonly property real c2Off: 0.25 * (1.0 - u)
  readonly property real c2Along: 0.5 - kd * u
  readonly property real eDx1: maxE * (1.0 - c1Ratio)
  readonly property real eDx2: maxE * c2Off
  readonly property real eDy2: earH * c2Along
  readonly property real bDx1: maxB * c2Off
  readonly property real bDy1: bodyHCur * c2Along
  readonly property real bDx2: maxB * (1.0 - c1Ratio)
  readonly property real hairNx: 0.5 * u
  readonly property real hairNyMid: 0.5 * (1.0 - u)

  // Bezel-matched body with liquid concave ears pinned to the bottom bezel
  ShapePath {
    fillRule: ShapePath.WindingFill
    strokeColor: "transparent"
    strokeWidth: 0
    fillColor: sh.bezelColor

    Behavior on fillColor {
      ColorAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic }
    }

    startX: sh.xLeft - sh.maxE
    startY: sh.yBottom
    PathLine { x: sh.xLeft - sh.maxE; y: sh.yEdge }
    PathCubic {
      control1X: sh.xLeft - sh.eDx1
      control1Y: sh.yEdge
      control2X: sh.xLeft - sh.eDx2
      control2Y: sh.yEdge - sh.eDy2
      x: sh.xLeft
      y: sh.yEarEnd
    }
    PathLine { x: sh.xLeft; y: sh.yBodyStart }
    PathCubic {
      control1X: sh.xLeft + sh.bDx1
      control1Y: sh.yTop + sh.bDy1
      control2X: sh.xLeft + sh.bDx2
      control2Y: sh.yTop
      x: sh.xLeft + sh.maxB
      y: sh.yTop
    }
    PathLine { x: sh.xRight - sh.maxB; y: sh.yTop }
    PathCubic {
      control1X: sh.xRight - sh.bDx2
      control1Y: sh.yTop
      control2X: sh.xRight - sh.bDx1
      control2Y: sh.yTop + sh.bDy1
      x: sh.xRight
      y: sh.yBodyStart
    }
    PathLine { x: sh.xRight; y: sh.yEarEnd }
    PathCubic {
      control1X: sh.xRight + sh.eDx2
      control1Y: sh.yEdge - sh.eDy2
      control2X: sh.xRight + sh.eDx1
      control2Y: sh.yEdge
      x: sh.xRight + sh.maxE
      y: sh.yEdge
    }
    PathLine { x: sh.xRight + sh.maxE; y: sh.yBottom }
    PathLine { x: sh.xLeft - sh.maxE; y: sh.yBottom }
  }

  // 2px dynamic wallpaper-colored outline matching caelestia.frame
  ShapePath {
    id: hairPath
    fillColor: "transparent"
    strokeColor: sh.hairColor
    strokeWidth: sh.visH > 0.5 ? 2 : 0

    Behavior on strokeColor {
      ColorAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic }
    }

    startX: sh.xLeft - sh.maxE
    startY: sh.yEdge - 0.5
    PathCubic {
      control1X: sh.xLeft - sh.eDx1
      control1Y: sh.yEdge - 0.5
      control2X: sh.xLeft - sh.eDx2 - sh.hairNx
      control2Y: sh.yEdge - sh.eDy2 - sh.hairNyMid
      x: sh.xLeft - sh.hairNx
      y: sh.yEarEnd - sh.hairNyMid
    }
    PathLine { x: sh.xLeft - sh.hairNx; y: sh.yBodyStart - sh.hairNyMid }
    PathCubic {
      control1X: sh.xLeft + sh.bDx1 - sh.hairNx
      control1Y: sh.yTop + sh.bDy1 - sh.hairNyMid
      control2X: sh.xLeft + sh.bDx2
      control2Y: sh.yTop - 0.5
      x: sh.xLeft + sh.maxB
      y: sh.yTop - 0.5
    }
    PathLine { x: sh.xRight - sh.maxB; y: sh.yTop - 0.5 }
    PathCubic {
      control1X: sh.xRight - sh.bDx2
      control1Y: sh.yTop - 0.5
      control2X: sh.xRight - sh.bDx1 + sh.hairNx
      control2Y: sh.yTop + sh.bDy1 - sh.hairNyMid
      x: sh.xRight + sh.hairNx
      y: sh.yBodyStart - sh.hairNyMid
    }
    PathLine { x: sh.xRight + sh.hairNx; y: sh.yEarEnd - sh.hairNyMid }
    PathCubic {
      control1X: sh.xRight + sh.eDx2 + sh.hairNx
      control1Y: sh.yEdge - sh.eDy2 - sh.hairNyMid
      control2X: sh.xRight + sh.eDx1
      control2Y: sh.yEdge - 0.5
      x: sh.xRight + sh.maxE
      y: sh.yEdge - 0.5
    }
  }
}
