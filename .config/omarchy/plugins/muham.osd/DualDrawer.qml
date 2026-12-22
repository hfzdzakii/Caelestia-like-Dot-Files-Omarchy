import QtQuick
import QtQuick.Shapes
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "OsdModel.js" as OsdModel

// Right-edge drawer that carries the brightness and volume sliders together.
//
//   - Hover the middle of the right screen edge: the drawer slides out and stays
//     while the pointer is over it, then closes shortly after the pointer leaves.
//   - Press a volume or brightness key: both sliders appear (the changed one
//     animates) for ~1.5 s, or longer while the pointer rests on the drawer.
//   - Drag, click, or scroll a slider to change that value; click a knob to mute
//     or unmute (volume only).
//
// Muham's Osd.qml owns the instance and routes volume/brightness OSD requests
// here. Colors, bezel geometry, and helpers come from `osd`, so the drawer
// merges with caelestia.frame exactly like the single-value OSD tab does.
Item {
  id: dd

  required property var osd

  readonly property var shell: osd ? osd.shell : null
  readonly property bool sessionLocked: !!(shell && shell.sessionLocked === true)

  // ------------------------------------------------------------------ State
  property bool opened: false
  property bool openedByHover: false
  property bool windowMounted: false

  property int brightness: 50
  property int volume: 50
  property bool muted: false

  property string flashKind: ""

  readonly property bool pointerInside: pointerSensor.hovered
  readonly property bool busy: brightnessSlider.pressed || volumeSlider.pressed

  readonly property int keyDurationMs: 1500
  readonly property int leaveDelayMs: 450
  readonly property int hoverGraceMs: 800

  // ---------------------------------------------------------------- Metrics
  readonly property int bodyWidth: Style.space(52)
  readonly property real earRadius: 18
  readonly property real bodyRadius: 18
  readonly property int padV: Style.space(12)
  readonly property int labelH: Style.space(16)
  readonly property int labelGap: Style.space(4)
  readonly property int trackH: Style.space(88)
  readonly property int sliderGap: Style.space(10)
  readonly property int cellH: labelH + labelGap + trackH
  readonly property int bodyHeight: padV * 2 + cellH * 2 + sliderGap

  // ----------------------------------------------------------------- Colors
  readonly property color fillColor: Commons.Color.accent
  readonly property color knobColor: osd.mixColor(Commons.Color.accent, Commons.Color.background, 0.32)
  readonly property color knobIconColor: osd.contrastOn(dd.knobColor)
  readonly property color labelColor: osd.surfaceText

  // ----------------------------------------------------------------- Icons
  readonly property string brightnessIcon: "󰖙"
  readonly property string volumeIcon: {
    if (dd.muted || dd.volume <= 0) return OsdModel.iconFor("volume-muted", 0)
    if (dd.volume <= 33) return OsdModel.iconFor("volume-low", dd.volume)
    if (dd.volume <= 66) return OsdModel.iconFor("volume-medium", dd.volume)
    return OsdModel.iconFor("volume-high", dd.volume)
  }

  // ---------------------------------------------------------------- Routing
  function handles(iconKey) {
    var k = String(iconKey || "")
    return k.indexOf("volume") === 0 || k === "brightness" || k === "display"
  }

  function showFromKey(iconKey, value, maxValue) {
    var k = String(iconKey || "")
    var pct = Math.round(Math.max(0, Math.min(100, value * 100 / Math.max(1, maxValue))))
    if (k.indexOf("volume") === 0) {
      dd.volume = pct
      dd.muted = (k === "volume-muted" && pct > 0)
      flash("volume")
    } else {
      dd.brightness = Math.max(1, pct)
      flash("brightness")
    }
    dd.readState()
    dd.activate(false)
  }

  function flash(kind) {
    dd.flashKind = kind
    flashTimer.restart()
  }

  function activate(byHover) {
    if (dd.sessionLocked) return
    var wasOpen = dd.opened
    if (!wasOpen) {
      if (dd.osd && dd.osd.dismissPower) dd.osd.dismissPower()
      Util.execArgv(["omarchy-shell", "-q", "caelestia-session", "close"])
    }
    hideTimer.stop()
    graceTimer.stop()
    unmapTimer.stop()
    dd.windowMounted = true
    dd.opened = true
    if (!wasOpen) dd.openedByHover = byHover
    if (byHover && !wasOpen) {
      dd.readState()
      graceTimer.restart()
    } else if (!byHover && !dd.pointerInside) {
      dd.armHide(dd.keyDurationMs)
    }
  }

  function armHide(ms) {
    hideTimer.interval = ms
    hideTimer.restart()
  }

  function dismiss() {
    hideTimer.stop()
    graceTimer.stop()
    dd.opened = false
    dd.openedByHover = false
    var exitMs = Style.duration(300)
    if (exitMs <= 0) {
      unmapTimer.stop()
      dd.windowMounted = false
    } else {
      unmapTimer.interval = exitMs + 40
      unmapTimer.restart()
    }
  }

  onPointerInsideChanged: {
    if (!dd.opened) return
    if (dd.pointerInside) {
      hideTimer.stop()
    } else if (!graceTimer.running) {
      dd.armHide(dd.leaveDelayMs)
    }
  }

  onSessionLockedChanged: if (dd.sessionLocked && dd.opened) dd.dismiss()

  Timer {
    id: hideTimer
    repeat: false
    onTriggered: {
      if (!dd.opened) return
      if (dd.busy || dd.pointerInside) return
      dd.dismiss()
    }
  }

  // After a hover open the compositor may not have delivered the pointer to the
  // fresh surface yet; only start closing once this grace has passed.
  Timer {
    id: graceTimer
    interval: dd.hoverGraceMs
    repeat: false
    onTriggered: {
      if (dd.opened && !dd.pointerInside && !dd.busy) dd.armHide(dd.leaveDelayMs)
    }
  }

  Timer {
    id: unmapTimer
    interval: 340
    repeat: false
    onTriggered: if (!dd.opened) dd.windowMounted = false
  }

  Timer {
    id: flashTimer
    interval: 1300
    repeat: false
    onTriggered: dd.flashKind = ""
  }

  // ------------------------------------------------------ System read/write
  function readState() {
    if (!readProc.running) readProc.running = true
  }

  function applyState(raw) {
    var parts = String(raw || "").trim().split(/\s+/)
    if (parts.length < 3) return
    var vol = parseInt(parts[0], 10)
    var bri = parseInt(parts[2], 10)
    if (!dd.busy) {
      if (!isNaN(vol) && vol >= 0) dd.volume = Math.min(100, vol)
      dd.muted = (parts[1] === "yes")
      if (!isNaN(bri) && bri >= 0) dd.brightness = Math.max(1, Math.min(100, bri))
    }
  }

  Process {
    id: readProc
    command: ["bash", "-c", [
      "sink=$(omarchy-audio-output-sink 2>/dev/null)",
      "vol=$(LC_ALL=C pactl get-sink-volume \"$sink\" 2>/dev/null | grep -oE '[0-9]+%' | head -1 | tr -d %)",
      "mute=$(LC_ALL=C pactl get-sink-mute \"$sink\" 2>/dev/null | awk '{print $2}')",
      "bri=$(omarchy-brightness-display 2>/dev/null)",
      "printf '%s %s %s\\n' \"${vol:--1}\" \"${mute:-no}\" \"${bri:--1}\""
    ].join("; ")]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: dd.applyState(text)
    }
  }

  property int pendingVolume: -1
  property int pendingBrightness: -1

  function writeVolume(pct) {
    dd.volume = pct
    dd.muted = false
    dd.pendingVolume = pct
    dd.flushVolume()
  }

  function flushVolume() {
    if (volumeProc.running || dd.pendingVolume < 0) return
    var pct = dd.pendingVolume
    dd.pendingVolume = -1
    volumeProc.command = ["bash", "-c",
      "sink=$(omarchy-audio-output-sink); pactl set-sink-volume \"$sink\" \"$1%\"; pactl set-sink-mute \"$sink\" 0",
      "dual-osd", String(pct)]
    volumeProc.running = true
  }

  Process {
    id: volumeProc
    onRunningChanged: if (!running) dd.flushVolume()
  }

  function writeBrightness(pct) {
    dd.brightness = pct
    dd.pendingBrightness = pct
    dd.flushBrightness()
  }

  function flushBrightness() {
    if (brightnessProc.running || dd.pendingBrightness < 0) return
    var pct = dd.pendingBrightness
    dd.pendingBrightness = -1
    brightnessProc.command = ["omarchy-brightness-display", "--no-osd", pct + "%"]
    brightnessProc.running = true
  }

  Process {
    id: brightnessProc
    onRunningChanged: if (!running) dd.flushBrightness()
  }

  function toggleMute() {
    dd.muted = !dd.muted
    muteProc.running = true
  }

  Process {
    id: muteProc
    command: ["bash", "-c", "pactl set-sink-mute \"$(omarchy-audio-output-sink)\" toggle"]
    onRunningChanged: if (!running) dd.readState()
  }

  function stepVolume(direction) {
    dd.writeVolume(Math.max(0, Math.min(100, dd.volume + direction * 5)))
    dd.flash("volume")
  }

  function stepBrightness(direction) {
    var step = (direction < 0 ? dd.brightness <= 5 : dd.brightness < 5) ? 1 : 5
    dd.writeBrightness(Math.max(1, Math.min(100, dd.brightness + direction * step)))
    dd.flash("brightness")
  }

  // ------------------------------------------------------------- Fullscreen
  // Same check as the top drawer: keep the hot edge out of fullscreen
  // games/videos so direct scanout is never disturbed.
  property int hyprRevision: 0

  function fullscreenOn(name) {
    var rev = hyprRevision
    if (!name) return false
    var screen = null
    for (var s = 0; s < Quickshell.screens.length; s++) {
      if (String(Quickshell.screens[s].name) === name) { screen = Quickshell.screens[s]; break }
    }
    var monitor = screen ? Hyprland.monitorFor(screen) : null
    if (!monitor) return false
    var special = monitor.lastIpcObject ? monitor.lastIpcObject.specialWorkspace : null
    var specialName = special && special.name ? String(special.name) : ""
    if (specialName) {
      var all = Hyprland.toplevels ? Hyprland.toplevels.values : []
      for (var t = 0; t < all.length; t++) {
        var tl = all[t]
        if (!tl || !tl.workspace || tl.workspace.name !== specialName) continue
        var tipc = tl.lastIpcObject || {}
        if ((Number(tipc.fullscreen) & 2) !== 0) return true
      }
      return false
    }
    var ws = monitor.activeWorkspace
    if (!ws || !ws.hasFullscreen) return false
    var windows = ws.toplevels ? ws.toplevels.values : []
    for (var i = 0; i < windows.length; i++) {
      var ipc = windows[i].lastIpcObject || {}
      if ((Number(ipc.fullscreen) & 2) !== 0) return true
    }
    return false
  }

  Connections {
    target: Hyprland
    function onRawEvent(event) {
      if (!event) return
      switch (String(event.name || "")) {
      case "fullscreen": case "openwindow": case "closewindow": case "movewindowv2":
      case "activewindowv2": case "workspacev2": case "focusedmonv2": case "changefloatingmode":
      case "activespecial": case "activespecialv2":
        hyprRefreshTimer.restart()
      }
    }
  }

  Timer {
    id: hyprRefreshTimer
    interval: 100
    onTriggered: {
      Hyprland.refreshMonitors()
      Hyprland.refreshWorkspaces()
      hyprSettleTimer.restart()
    }
  }

  Timer {
    id: hyprSettleTimer
    interval: 220
    onTriggered: dd.hyprRevision++
  }

  // ----------------------------------------------------- Right-edge hot zone
  // 5px wide, centered, 40% of the screen height: only the middle of the edge
  // opens the drawer, so scrollbars elsewhere on the edge never trigger it.
  Variants {
    model: Quickshell.screens

    delegate: Component {
      PanelWindow {
        id: edgeWin
        required property var modelData

        screen: modelData
        readonly property string sName: screen ? String(screen.name || "") : ""
        readonly property bool isFullscreen: dd.fullscreenOn(sName)

        visible: !dd.sessionLocked && !isFullscreen && !dd.windowMounted

        color: "transparent"
        surfaceFormat.opaque: false
        implicitWidth: 5

        anchors {
          right: true
          top: true
          bottom: true
        }

        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.namespace: "omarchy-osd-dual-hotedge"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

        mask: Region { item: hotZone }

        Item {
          id: hotZone
          width: edgeWin.width
          height: Math.max(160, Math.round(edgeWin.height * 0.40))
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter

          HoverHandler {
            id: edgeHover
            onHoveredChanged: {
              if (hovered) edgeOpenTimer.restart()
              else edgeOpenTimer.stop()
            }
          }
        }

        Timer {
          id: edgeOpenTimer
          interval: 200
          repeat: false
          onTriggered: {
            if (edgeWin.visible && edgeHover.hovered && !dd.sessionLocked && !edgeWin.isFullscreen)
              dd.activate(true)
          }
        }
      }
    }
  }

  // ----------------------------------------------------------- Drawer window
  OverlayWindow {
    id: panel
    shown: dd.windowMounted
    shownKeyboardFocus: WlrKeyboardFocus.None
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.namespace: "omarchy-osd-dual"

    Item { id: emptyMask; width: 0; height: 0 }

    // Only the drawer (plus the bezel strip it grows from) takes pointer input;
    // everything else on the screen stays click-through.
    mask: Region { item: dd.opened ? envelope : emptyMask }

    // Parent of the whole drawer, bezel strip included. The pointer sensor is a
    // HoverHandler on this ancestor: unlike a sibling underneath, it keeps
    // hover while the sliders' hover-enabled MouseAreas are under the cursor.
    Item {
      id: envelope
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      width: verticalClip.width + Math.max(0, dd.osd.rightEdgeInset - dd.osd.rightOpaqueBridge)
      height: verticalClip.totalH

      HoverHandler { id: pointerSensor }

    Item {
      id: verticalClip
      readonly property real xPad: 1
      readonly property real earR: dd.earRadius
      readonly property real bodyR: dd.bodyRadius
      readonly property real bodyW: dd.bodyWidth
      readonly property real bodyH: dd.bodyHeight
      readonly property real totalH: bodyH + earR * 2

      anchors.right: parent.right
      anchors.rightMargin: Math.max(0, dd.osd.rightEdgeInset - dd.osd.rightOpaqueBridge)
      anchors.verticalCenter: parent.verticalCenter
      width: xPad + bodyW + dd.osd.rightOpaqueBridge
      height: totalH
      clip: false
      visible: verticalDrawer.slideProgress > 0.001

      Item {
        id: verticalDrawer
        width: verticalClip.width
        height: verticalClip.height

        readonly property bool shownNow: dd.opened && panel.contentRevealed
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
          readonly property real xRight: xEdge + dd.osd.rightOpaqueBridge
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
            fillColor: dd.osd.bezelFill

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
            strokeColor: dd.osd.bezelHairline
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

        Item {
          id: content
          x: 0
          y: 0
          width: verticalClip.bodyW
          height: verticalClip.bodyH

          // ---- Brightness (top)
          Item {
            id: brightnessCell
            anchors.top: parent.top
            anchors.topMargin: dd.padV
            anchors.left: parent.left
            anchors.right: parent.right
            height: dd.cellH

            Text {
              textFormat: Text.PlainText
              anchors.top: parent.top
              anchors.left: parent.left
              anchors.right: parent.right
              height: dd.labelH
              horizontalAlignment: Text.AlignHCenter
              verticalAlignment: Text.AlignVCenter
              text: Commons.I18n.formatNumber(dd.brightness) + "%"
              font.family: Style.font.family
              font.bold: true
              font.pixelSize: Style.font.caption
              color: dd.labelColor
              opacity: (brightnessSlider.hovered || brightnessSlider.pressed || dd.flashKind === "brightness") ? 1 : 0
              Behavior on opacity { NumberAnimation { duration: Style.duration(140) } }
            }

            DrawerSlider {
              id: brightnessSlider
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.bottom: parent.bottom
              height: dd.trackH
              icon: dd.brightnessIcon
              ratio: (dd.brightness - 1) / 99
              trackColor: dd.osd.trackFill
              fillColor: dd.fillColor
              knobColor: dd.knobColor
              iconColor: dd.knobIconColor
              onMoved: function(r) { dd.writeBrightness(Math.max(1, Math.round(1 + r * 99))); dd.flash("brightness") }
              onStepped: function(dir) { dd.stepBrightness(dir) }
            }
          }

          // ---- Volume (bottom)
          Item {
            id: volumeCell
            anchors.top: brightnessCell.bottom
            anchors.topMargin: dd.sliderGap
            anchors.left: parent.left
            anchors.right: parent.right
            height: dd.cellH

            Text {
              textFormat: Text.PlainText
              anchors.top: parent.top
              anchors.left: parent.left
              anchors.right: parent.right
              height: dd.labelH
              horizontalAlignment: Text.AlignHCenter
              verticalAlignment: Text.AlignVCenter
              text: dd.muted ? "mute" : Commons.I18n.formatNumber(dd.volume) + "%"
              font.family: Style.font.family
              font.bold: true
              font.pixelSize: Style.font.caption
              color: dd.labelColor
              opacity: (volumeSlider.hovered || volumeSlider.pressed || dd.flashKind === "volume") ? 1 : 0
              Behavior on opacity { NumberAnimation { duration: Style.duration(140) } }
            }

            DrawerSlider {
              id: volumeSlider
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.bottom: parent.bottom
              height: dd.trackH
              icon: dd.volumeIcon
              ratio: dd.volume / 100
              dimmed: dd.muted
              trackColor: dd.osd.trackFill
              fillColor: dd.fillColor
              knobColor: dd.knobColor
              iconColor: dd.knobIconColor
              onMoved: function(r) { dd.writeVolume(Math.round(r * 100)); dd.flash("volume") }
              onStepped: function(dir) { dd.stepVolume(dir) }
              onIconClicked: dd.toggleMute()
            }
          }
        }
        }
      }
    }
    }
  }
}
