import QtQuick
import QtQuick.Shapes
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Right-edge Caelestia drawer for laptop power profile selection
// (Turbo / Balance / Power Saver).
//
//   - Never opens on pointer edge hover: appears only when triggered via IPC
//     (e.g. pressing F7 / MSI Fn+F7).
//   - Clicking any mode or scrolling over the open drawer switches directly;
//     hovering keeps it open until the pointer leaves, then auto-hides.
Item {
  id: pd

  required property var osd

  readonly property var shell: osd ? osd.shell : null
  readonly property bool sessionLocked: !!(shell && shell.sessionLocked === true)

  // ------------------------------------------------------------------ State
  property bool opened: false
  property bool windowMounted: false
  property string activeProfile: "balanced"
  property string pendingWrite: ""
  property bool cycleAfterRead: false

  readonly property bool pointerInside: pointerSensor.hovered
  readonly property int displayDurationMs: 1800
  readonly property int leaveDelayMs: 450

  readonly property var modes: [
    { id: "performance", icon: "󰓅", label: "Turbo" },
    { id: "balanced", icon: "󰊚", label: "Balance" },
    { id: "power-saver", icon: "󰌪", label: "Saver" }
  ]

  // ---------------------------------------------------------------- Metrics
  readonly property int bodyWidth: Style.space(58)
  readonly property real earRadius: 18
  readonly property real bodyRadius: 18
  readonly property int padV: Style.space(12)
  readonly property int cellH: Style.space(54)
  readonly property int cellGap: Style.space(8)
  readonly property int badgeSize: Style.space(34)
  readonly property int bodyHeight: padV * 2 + cellH * 3 + cellGap * 2

  // ----------------------------------------------------------------- Colors
  readonly property color trackColor: osd ? osd.trackFill : Util.alpha(Commons.Color.foreground, 0.14)
  readonly property color surfaceText: osd ? osd.surfaceText : Commons.Color.foreground

  // ---------------------------------------------------------------- Routing
  function normalizeProfile(raw) {
    var p = String(raw || "").trim()
    if (p === "performance" || p === "balanced" || p === "power-saver") return p
    return "balanced"
  }

  function nextProfile(current) {
    var cur = normalizeProfile(current)
    if (cur === "performance") return "balanced"
    if (cur === "balanced") return "power-saver"
    return "performance"
  }

  function stepProfile(direction) {
    var idx = 1
    for (var i = 0; i < modes.length; i++) {
      if (modes[i].id === pd.activeProfile) { idx = i; break }
    }
    var nextIdx = (idx + direction + modes.length) % modes.length
    pd.selectProfile(modes[nextIdx].id)
  }

  function showOnly() {
    if (pd.sessionLocked) return
    pd.cycleAfterRead = false
    if (!readProc.running) readProc.running = true
    pd.activate()
  }

  function cycle() {
    if (pd.sessionLocked) return
    // While already open, cycle in-memory immediately so rapid key taps stay snappy.
    if (pd.opened) {
      pd.selectProfile(pd.nextProfile(pd.activeProfile))
      return
    }
    // When closed, sync with the live system profile first in case it changed elsewhere.
    pd.cycleAfterRead = true
    if (!readProc.running) readProc.running = true
  }

  function selectProfile(profile) {
    if (pd.sessionLocked) return
    var target = normalizeProfile(profile)
    pd.activeProfile = target
    pd.pendingWrite = target
    pd.flushWrite()
    pd.activate()
  }

  function activate() {
    if (pd.sessionLocked) return
    if (pd.osd) {
      if (pd.osd.opened) pd.osd.close()
      if (pd.osd.dismissDual) pd.osd.dismissDual()
    }
    if (!pd.opened) Util.execArgv(["omarchy-shell", "-q", "caelestia-session", "close"])
    hideTimer.stop()
    unmapTimer.stop()
    pd.windowMounted = true
    pd.opened = true
    if (!pd.pointerInside) pd.armHide(pd.displayDurationMs)
  }

  function armHide(ms) {
    hideTimer.interval = ms
    hideTimer.restart()
  }

  function dismiss() {
    hideTimer.stop()
    pd.opened = false
    var exitMs = Style.duration(300)
    if (exitMs <= 0) {
      unmapTimer.stop()
      pd.windowMounted = false
    } else {
      unmapTimer.interval = exitMs + 40
      unmapTimer.restart()
    }
  }

  onPointerInsideChanged: {
    if (!pd.opened) return
    if (pd.pointerInside) hideTimer.stop()
    else pd.armHide(pd.leaveDelayMs)
  }

  onSessionLockedChanged: if (pd.sessionLocked && pd.opened) pd.dismiss()

  Timer {
    id: hideTimer
    repeat: false
    onTriggered: {
      if (!pd.opened || pd.pointerInside) return
      pd.dismiss()
    }
  }

  Timer {
    id: unmapTimer
    interval: 340
    repeat: false
    onTriggered: if (!pd.opened) pd.windowMounted = false
  }

  // ------------------------------------------------------ System read/write
  Process {
    id: readProc
    command: ["powerprofilesctl", "get"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var current = pd.normalizeProfile(text)
        pd.activeProfile = current
        if (pd.cycleAfterRead) {
          pd.cycleAfterRead = false
          pd.selectProfile(pd.nextProfile(current))
        }
      }
    }
  }

  function flushWrite() {
    if (writeProc.running || pd.pendingWrite === "") return
    var profile = pd.pendingWrite
    pd.pendingWrite = ""
    writeProc.command = ["omarchy-powerprofiles-set", "autodetect", profile]
    writeProc.running = true
  }

  Process {
    id: writeProc
    onRunningChanged: if (!running) pd.flushWrite()
  }

  // ----------------------------------------------------------- Drawer window
  OverlayWindow {
    id: panel
    shown: pd.windowMounted
    shownKeyboardFocus: WlrKeyboardFocus.None
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.namespace: "omarchy-osd-power"

    Item { id: emptyMask; width: 0; height: 0 }

    // Click-through everywhere except the drawer body while opened.
    mask: Region { item: pd.opened ? envelope : emptyMask }

    Item {
      id: envelope
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      width: verticalClip.width + Math.max(0, pd.osd.rightEdgeInset - pd.osd.rightOpaqueBridge)
      height: verticalClip.totalH

      HoverHandler { id: pointerSensor }

      WheelHandler {
        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
        onWheel: function(event) {
          if (!pd.opened) return
          if (event.angleDelta.y > 0) pd.stepProfile(-1)
          else if (event.angleDelta.y < 0) pd.stepProfile(1)
        }
      }

      Item {
        id: verticalClip
        readonly property real xPad: 1
        readonly property real earR: pd.earRadius
        readonly property real bodyR: pd.bodyRadius
        readonly property real bodyW: pd.bodyWidth
        readonly property real bodyH: pd.bodyHeight
        readonly property real totalH: bodyH + earR * 2

        anchors.right: parent.right
        anchors.rightMargin: Math.max(0, pd.osd.rightEdgeInset - pd.osd.rightOpaqueBridge)
        anchors.verticalCenter: parent.verticalCenter
        width: xPad + bodyW + pd.osd.rightOpaqueBridge
        height: totalH
        clip: false
        visible: verticalDrawer.slideProgress > 0.001

        Item {
          id: verticalDrawer
          width: verticalClip.width
          height: verticalClip.height

          readonly property bool shownNow: pd.opened && panel.contentRevealed
          property real slideProgress: shownNow ? 1.0 : 0.0
          Behavior on slideProgress {
            NumberAnimation {
              duration: Style.duration(verticalDrawer.shownNow ? 360 : 300)
              easing.type: Easing.Bezier
              easing.bezierCurve: verticalDrawer.shownNow
                ? [0.18, 0.90, 0.24, 1.0, 1.0, 1.0]
                : [0.40, 0.0, 0.20, 1.0, 1.0, 1.0]
            }
          }

          // Keep right concave ears pinned flush to the right bezel edge, morphing
          // smoothly from a wide liquid S-wave to exact quarter-circle fillets.
          Shape {
            id: verticalShape
            anchors.fill: parent
            antialiasing: true
            preferredRendererType: Shape.CurveRenderer

            readonly property real xEdge: verticalClip.xPad + verticalClip.bodyW
            readonly property real xRight: xEdge + pd.osd.rightOpaqueBridge
            readonly property real visW: Math.max(0, verticalDrawer.slideProgress * verticalClip.bodyW)
            readonly property real xBody: xEdge - visW
            readonly property real yTop: verticalClip.earR
            readonly property real yBot: verticalClip.earR + verticalClip.bodyH

            readonly property real maxE: verticalClip.earR
            readonly property real maxB: Math.min(verticalClip.bodyR, verticalClip.bodyH / 2)
            readonly property real s: Math.min(1.0, Math.max(0.0, visW / Math.max(1.0, maxE + maxB)))
            readonly property real u: s * s * (3.0 - 2.0 * s)
            readonly property real earW: s < 1.0 ? (visW * maxE / Math.max(1.0, maxE + maxB)) : maxE
            readonly property real bodyWCur: s < 1.0 ? (visW * maxB / Math.max(1.0, maxE + maxB)) : maxB
            readonly property real xEarEnd: xEdge - earW
            readonly property real xBodyStart: xBody + bodyWCur

            readonly property real kd: 0.05228475
            readonly property real c1Ratio: 0.5 + kd * u
            readonly property real c2Off: 0.25 * (1.0 - u)
            readonly property real c2Along: 0.5 - kd * u
            readonly property real eDy1: maxE * (1.0 - c1Ratio)
            readonly property real eDy2: maxE * c2Off
            readonly property real eDx2: earW * c2Along
            readonly property real bDy1: maxB * c2Off
            readonly property real bDx1: bodyWCur * c2Along
            readonly property real bDy2: maxB * (1.0 - c1Ratio)
            readonly property real hairNy: 0.5 * u
            readonly property real hairNxMid: 0.5 * (1.0 - u)

            ShapePath {
              fillRule: ShapePath.WindingFill
              strokeColor: "transparent"
              strokeWidth: 0
              fillColor: pd.osd.bezelFill

              Behavior on fillColor {
                ColorAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic }
              }

              startX: verticalShape.xRight
              startY: verticalShape.yTop - verticalShape.maxE
              PathLine { x: verticalShape.xEdge; y: verticalShape.yTop - verticalShape.maxE }
              PathCubic {
                control1X: verticalShape.xEdge
                control1Y: verticalShape.yTop - verticalShape.eDy1
                control2X: verticalShape.xEdge - verticalShape.eDx2
                control2Y: verticalShape.yTop - verticalShape.eDy2
                x: verticalShape.xEarEnd
                y: verticalShape.yTop
              }
              PathLine { x: verticalShape.xBodyStart; y: verticalShape.yTop }
              PathCubic {
                control1X: verticalShape.xBody + verticalShape.bDx1
                control1Y: verticalShape.yTop + verticalShape.bDy1
                control2X: verticalShape.xBody
                control2Y: verticalShape.yTop + verticalShape.bDy2
                x: verticalShape.xBody
                y: verticalShape.yTop + verticalShape.maxB
              }
              PathLine { x: verticalShape.xBody; y: verticalShape.yBot - verticalShape.maxB }
              PathCubic {
                control1X: verticalShape.xBody
                control1Y: verticalShape.yBot - verticalShape.bDy2
                control2X: verticalShape.xBody + verticalShape.bDx1
                control2Y: verticalShape.yBot - verticalShape.bDy1
                x: verticalShape.xBodyStart
                y: verticalShape.yBot
              }
              PathLine { x: verticalShape.xEarEnd; y: verticalShape.yBot }
              PathCubic {
                control1X: verticalShape.xEdge - verticalShape.eDx2
                control1Y: verticalShape.yBot + verticalShape.eDy2
                control2X: verticalShape.xEdge
                control2Y: verticalShape.yBot + verticalShape.eDy1
                x: verticalShape.xEdge
                y: verticalShape.yBot + verticalShape.maxE
              }
              PathLine { x: verticalShape.xRight; y: verticalShape.yBot + verticalShape.maxE }
              PathLine { x: verticalShape.xRight; y: verticalShape.yTop - verticalShape.maxE }
            }

            ShapePath {
              id: verticalHairlinePath
              fillColor: "transparent"
              strokeColor: pd.osd.bezelHairline
              strokeWidth: verticalShape.visW > 0.5 ? 2 : 0

              Behavior on strokeColor {
                ColorAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic }
              }

              startX: verticalShape.xEdge - 0.5
              startY: verticalShape.yTop - verticalShape.maxE
              PathCubic {
                control1X: verticalShape.xEdge - 0.5
                control1Y: verticalShape.yTop - verticalShape.eDy1
                control2X: verticalShape.xEdge - verticalShape.eDx2 - verticalShape.hairNxMid
                control2Y: verticalShape.yTop - verticalShape.eDy2 - verticalShape.hairNy
                x: verticalShape.xEarEnd - verticalShape.hairNxMid
                y: verticalShape.yTop - verticalShape.hairNy
              }
              PathLine { x: verticalShape.xBodyStart - verticalShape.hairNxMid; y: verticalShape.yTop - verticalShape.hairNy }
              PathCubic {
                control1X: verticalShape.xBody + verticalShape.bDx1 - verticalShape.hairNxMid
                control1Y: verticalShape.yTop + verticalShape.bDy1 - verticalShape.hairNy
                control2X: verticalShape.xBody - 0.5
                control2Y: verticalShape.yTop + verticalShape.bDy2
                x: verticalShape.xBody - 0.5
                y: verticalShape.yTop + verticalShape.maxB
              }
              PathLine { x: verticalShape.xBody - 0.5; y: verticalShape.yBot - verticalShape.maxB }
              PathCubic {
                control1X: verticalShape.xBody - 0.5
                control1Y: verticalShape.yBot - verticalShape.bDy2
                control2X: verticalShape.xBody + verticalShape.bDx1 - verticalShape.hairNxMid
                control2Y: verticalShape.yBot - verticalShape.bDy1 + verticalShape.hairNy
                x: verticalShape.xBodyStart - verticalShape.hairNxMid
                y: verticalShape.yBot + verticalShape.hairNy
              }
              PathLine { x: verticalShape.xEarEnd - verticalShape.hairNxMid; y: verticalShape.yBot + verticalShape.hairNy }
              PathCubic {
                control1X: verticalShape.xEdge - verticalShape.eDx2 - verticalShape.hairNxMid
                control1Y: verticalShape.yBot + verticalShape.eDy2 + verticalShape.hairNy
                control2X: verticalShape.xEdge - 0.5
                control2Y: verticalShape.yBot + verticalShape.eDy1
                x: verticalShape.xEdge - 0.5
                y: verticalShape.yBot + verticalShape.maxE
              }
            }
          }

          Item {
            id: verticalContentClip
            x: verticalShape.xBody
            y: verticalClip.earR
            width: verticalShape.visW
            height: verticalClip.bodyH
            clip: true

          Column {
            id: content
            x: 0
            y: pd.padV
            width: verticalClip.bodyW
            spacing: pd.cellGap

            Repeater {
              model: pd.modes

              Item {
                id: modeCell
                required property var modelData
                readonly property bool selected: pd.activeProfile === modelData.id
                readonly property bool hovered: cellMouse.containsMouse

                width: content.width
                height: pd.cellH

                Rectangle {
                  id: badge
                  anchors.top: parent.top
                  anchors.horizontalCenter: parent.horizontalCenter
                  width: pd.badgeSize
                  height: pd.badgeSize
                  radius: width / 2
                  scale: cellMouse.pressed ? 0.92 : 1.0
                  color: modeCell.selected
                    ? Commons.Color.accent
                    : (modeCell.hovered ? Util.alpha(Commons.Color.accent, 0.22) : pd.trackColor)
                  border.width: (!modeCell.selected && modeCell.hovered) ? 1 : 0
                  border.color: Util.alpha(Commons.Color.accent, 0.45)

                  Behavior on scale { NumberAnimation { duration: Style.duration(100); easing.type: Easing.OutCubic } }
                  Behavior on color { ColorAnimation { duration: Style.duration(160); easing.type: Easing.OutCubic } }

                  Text {
                    textFormat: Text.PlainText
                    anchors.centerIn: parent
                    text: modeCell.modelData.icon
                    font.family: Style.font.family
                    font.pixelSize: Style.font.subtitle
                    color: modeCell.selected
                      ? pd.osd.contrastOn(Commons.Color.accent)
                      : (modeCell.hovered ? Commons.Color.accent : Util.alpha(pd.surfaceText, 0.72))

                    Behavior on color { ColorAnimation { duration: Style.duration(160); easing.type: Easing.OutCubic } }
                  }
                }

                Text {
                  textFormat: Text.PlainText
                  anchors.top: badge.bottom
                  anchors.topMargin: Style.space(3)
                  anchors.left: parent.left
                  anchors.leftMargin: Style.space(4)
                  anchors.right: parent.right
                  anchors.rightMargin: Style.space(4)
                  horizontalAlignment: Text.AlignHCenter
                  text: modeCell.modelData.label
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                  font.bold: modeCell.selected
                  fontSizeMode: Text.HorizontalFit
                  minimumPixelSize: Math.max(8, Style.font.caption - 2)
                  maximumLineCount: 1
                  color: modeCell.selected ? pd.surfaceText : Util.alpha(pd.surfaceText, 0.62)

                  Behavior on color { ColorAnimation { duration: Style.duration(160); easing.type: Easing.OutCubic } }
                }

                MouseArea {
                  id: cellMouse
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: pd.selectProfile(modeCell.modelData.id)
                }
              }
            }
          }
          }
        }
      }
    }
  }
}
