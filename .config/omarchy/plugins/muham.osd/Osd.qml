import QtQuick
import QtQuick.Shapes
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "OsdModel.js" as OsdModel
import "../caelestia.frame" as CaelestiaFrame

Item {
  id: root

  property var shell: null
  property var manifest: null

  property bool opened: false
  property bool windowMounted: false
  property bool animateBar: false

  property string icon: ""
  property string message: ""
  property string iconKey: ""
  property int value: 0
  property int maxValue: 100
  property bool hasProgress: true
  property int duration: 1200

  // Shell layout awareness so the OSD merges pixel-for-pixel with caelestia.frame
  // and omarchy-bar regardless of bar position, surface mode, or frame toggle.
  property string shellBarPosition: "left"
  property string shellBarBackground: "opaque"
  property bool frameEnabled: true

  readonly property string barPosition: (shell && shell.barConfig && shell.barConfig.position)
    ? String(shell.barConfig.position)
    : shellBarPosition
  readonly property string barBackgroundMode: (shell && shell.barConfig && shell.barConfig.background)
    ? String(shell.barConfig.background)
    : shellBarBackground

  readonly property int frameBezel: 7
  readonly property int rightBarThickness: (barPosition === "right") ? Style.bar.sizeVertical : 0
  readonly property int bottomBarThickness: (barPosition === "bottom") ? Style.bar.sizeHorizontal : 0
  readonly property int rightEdgeInset: rightBarThickness > 0 ? rightBarThickness : (frameEnabled ? frameBezel : 0)
  readonly property int bottomEdgeInset: bottomBarThickness > 0 ? bottomBarThickness : (frameEnabled ? frameBezel : 0)
  // Opaque and glass surfaces can reach over the bezel without darkening it:
  // the blur behind glass (hypr/glass.lua) replaces what is under it.
  readonly property bool overlapsBezel: barBackgroundMode !== "none" && barBackgroundMode !== "transparent"
  CaelestiaFrame.FrameLine { id: frameLine }
  readonly property real rightBridge: overlapsBezel ? frameLine.overlap(rightEdgeInset) : 0
  readonly property real bottomBridge: overlapsBezel ? frameLine.overlap(bottomEdgeInset) : 0

  function parseShellConfig(raw) {
    try {
      var cfg = JSON.parse(raw || "{}")
      if (!cfg || typeof cfg !== "object") return
      if (cfg.bar && typeof cfg.bar === "object") {
        if (cfg.bar.position) root.shellBarPosition = String(cfg.bar.position)
        if (cfg.bar.background) root.shellBarBackground = String(cfg.bar.background)
      }
      var plugins = Array.isArray(cfg.plugins) ? cfg.plugins : []
      var disabled = Array.isArray(cfg.disabledPlugins) ? cfg.disabledPlugins : []
      var hasFrame = false
      for (var i = 0; i < plugins.length; i++) {
        var entry = plugins[i]
        var pid = (entry && typeof entry === "object") ? String(entry.id || "") : String(entry || "")
        if (pid === "caelestia.frame") {
          hasFrame = true
          break
        }
      }
      if (hasFrame && disabled.indexOf("caelestia.frame") !== -1) hasFrame = false
      root.frameEnabled = hasFrame
    } catch (e) {}
  }

  FileView {
    id: shellConfigFile
    path: Quickshell.env("HOME") + "/.config/omarchy/shell.json"
    watchChanges: true
    printErrors: false
    onLoaded: root.parseShellConfig(text())
    onFileChanged: reload()
  }

  readonly property bool mediaOsd: iconKey.indexOf("media") === 0 || iconKey.indexOf("player") === 0
  readonly property bool isMuted: iconKey === "volume-muted"
    || iconKey === "volume-mute"
    || iconKey === "muted"
    || iconKey === "mute"
    || iconKey === "microphone-muted"
    || iconKey === "microphone-off"
    || iconKey === "mic-muted"
    || iconKey === "mic-off"
  readonly property bool isUrgentAction: iconKey === "shutdown"
    || iconKey === "power"
    || iconKey === "poweroff"
    || iconKey === "reboot"
    || iconKey === "restart"
    || iconKey === "logout"
    || iconKey === "sign-out"
    || iconKey === "leave"
  readonly property bool isZeroLevel: root.hasProgress && root.value <= 0

  readonly property int percentValue: root.hasProgress
    ? Math.round(Util.clamp(root.value, 0, Math.max(1, root.maxValue)) * 100 / Math.max(1, root.maxValue))
    : 0
  readonly property real progressRatio: root.hasProgress
    ? Util.clamp(root.value / Math.max(1, root.maxValue), 0, 1)
    : 0
  readonly property string percentLabel: Commons.I18n.formatNumber(root.percentValue) + "%"

  readonly property bool visualShown: root.opened && panel.contentRevealed
  readonly property bool verticalShown: root.visualShown && root.hasProgress
  readonly property bool horizontalShown: root.visualShown && !root.hasProgress

  // Exact bezel surface match with caelestia.frame & omarchy-bar.
  readonly property color surfaceBase: Commons.Color.bar.background
  readonly property color surfaceText: Commons.Color.foreground
  readonly property bool isLightTheme: root.relativeLuminance(root.surfaceBase) > 0.5

  readonly property color bezelFill: {
    var base = Commons.Color.bar.background
    if (root.barBackgroundMode === "glassy")
      return Util.alpha(base, Math.min(base.a, 0.68))
    if (root.barBackgroundMode === "none" || root.barBackgroundMode === "transparent")
      return Util.alpha(Commons.Color.background, 0.72)
    return base
  }
  // Matches caelestia.frame's exact innerAccentColor so the 1px hairline flows
  // seamlessly around the concave bevels without breaks or double borders.
  readonly property color bezelHairline: frameLine.rightColor

  readonly property color trackFill: Util.alpha(
    root.mixColor(root.surfaceText, Commons.Color.accent, 0.20),
    root.isLightTheme ? 0.14 : 0.16
  )

  readonly property color activeTone: root.isUrgentAction
    ? Commons.Color.urgent
    : (root.isMuted
        ? root.mixColor(Commons.Color.urgent, Commons.Color.muted, 0.28)
        : (root.isZeroLevel ? Commons.Color.muted : Commons.Color.accent))
  readonly property bool badgeSolid: !root.isMuted && !root.isZeroLevel
  readonly property color badgeFill: root.badgeSolid
    ? root.activeTone
    : Util.alpha(root.activeTone, root.isLightTheme ? 0.16 : 0.20)
  readonly property color badgeBorder: root.badgeSolid
    ? Qt.rgba(0, 0, 0, 0)
    : Util.alpha(root.activeTone, 0.38)
  readonly property color badgeIconColor: root.badgeSolid
    ? root.contrastOn(root.activeTone)
    : root.activeTone
  readonly property color barFill: root.isMuted
    ? Util.alpha(root.activeTone, 0.52)
    : root.activeTone
  readonly property color percentTextColor: root.isMuted
    ? root.activeTone
    : root.surfaceText

  // Vertical docked Caelestia tab metrics (right edge)
  readonly property int verticalWidth: Style.space(52)
  readonly property int verticalHeight: Style.space(204)
  readonly property real verticalEarRadius: 18
  readonly property real verticalBodyRadius: 18
  readonly property int verticalBadgeSize: Style.space(34)
  readonly property int verticalBadgeMargin: Math.round((root.verticalWidth - root.verticalBadgeSize) / 2)
  readonly property int verticalTrackWidth: Style.space(14)

  // Horizontal docked Caelestia tab metrics (bottom edge)
  readonly property int horizontalHeight: Style.space(48)
  readonly property real horizontalEarRadius: 16
  readonly property real horizontalBodyRadius: 16
  readonly property int horizontalBadgeSize: Style.space(32)
  readonly property int horizontalBadgeMargin: Math.round((root.horizontalHeight - root.horizontalBadgeSize) / 2)
  readonly property int horizontalGap: Style.space(10)
  readonly property int horizontalRightPad: Style.space(18)
  readonly property int maxMessageWidth: {
    const preferred = root.mediaOsd ? Style.space(360) : Style.space(280)
    const screenCap = panel.width > 0 ? Math.max(Style.space(160), panel.width - Style.space(180)) : preferred
    return Math.min(preferred, screenCap)
  }
  readonly property int messageWidth: Math.min(Math.ceil(messageMetrics.advanceWidth), root.maxMessageWidth)
  readonly property int horizontalPillWidth: root.message === ""
    ? Math.max(root.horizontalHeight, Style.space(56))
    : root.horizontalBadgeMargin + root.horizontalBadgeSize + root.horizontalGap + root.messageWidth + root.horizontalRightPad

  readonly property int iconInkWidth: Math.ceil(iconMetrics.tightBoundingRect.width)

  function mixColor(base, tint, ratio) {
    const t = Util.clamp(ratio, 0, 1)
    const a = Qt.color(base)
    const b = Qt.color(tint)
    return Qt.rgba(
      a.r + (b.r - a.r) * t,
      a.g + (b.g - a.g) * t,
      a.b + (b.b - a.b) * t,
      1.0
    )
  }

  function relativeLuminance(c) {
    if (!c) return 0
    const col = Qt.color(c)
    return 0.2126 * col.r + 0.7152 * col.g + 0.0722 * col.b
  }

  function contrastOn(bg) {
    if (!bg) return Commons.Color.background
    const bgL = root.relativeLuminance(bg)
    const dBg = Math.abs(bgL - root.relativeLuminance(Commons.Color.background))
    const dFg = Math.abs(bgL - root.relativeLuminance(Commons.Color.foreground))
    return dBg >= dFg ? Commons.Color.background : Commons.Color.foreground
  }

  function iconFor(name, percent) {
    return OsdModel.iconFor(name, percent)
  }

  function show(iconName, rawMessage, rawValue, rawMax, rawProgressText, rawDuration) {
    const next = OsdModel.stateForShow(iconName, rawMessage, rawValue, rawMax, rawProgressText, rawDuration, Commons.I18n.formatNumber)
    // Volume and brightness share one interactive drawer so both sliders come
    // out together. Every other OSD (keyboard backlight, mic, media, messages)
    // keeps the tabs below.
    if (next.hasProgress && dual.handles(next.iconKey)) {
      if (root.opened) root.close()
      dual.showFromKey(next.iconKey, next.value, next.maxValue)
      return
    }
    if (dual.opened) dual.dismiss()
    if (powerDrawer.opened) powerDrawer.dismiss()
    if (!root.opened) Util.execArgv(["omarchy-shell", "-q", "caelestia-session", "close"])

    const wasOpen = root.opened
    const wasProgress = root.hasProgress

    unmapTimer.stop()

    // Start fresh opens or mode switches directly at the new level; only
    // subsequent updates while the vertical tab remains open animate the bar.
    if (!wasOpen || !wasProgress || !next.hasProgress) {
      root.animateBar = false
    }

    root.iconKey = next.iconKey
    root.maxValue = next.maxValue
    root.hasProgress = next.hasProgress
    root.value = next.value
    root.message = next.message
    root.icon = next.icon
    root.duration = next.duration

    root.windowMounted = true
    root.opened = true

    if (root.duration > 0) hideTimer.restart()
    else hideTimer.stop()

    if (next.hasProgress && !root.animateBar) {
      Qt.callLater(function() {
        if (root.opened && root.hasProgress) root.animateBar = true
      })
    }
  }

  function open(payloadJson) {
    try {
      const p = JSON.parse(payloadJson || "{}")
      if (!p || typeof p !== "object") return
      const rawMessage = (p.message === undefined || p.message === null) ? "" : String(p.message).slice(0, 256)
      show(
        (p.icon === undefined || p.icon === null) ? "" : String(p.icon),
        rawMessage,
        (p.value === undefined || p.value === null) ? "" : String(p.value),
        (p.max === undefined || p.max === null) ? "100" : String(p.max),
        (p.progressText === undefined || p.progressText === null) ? "" : String(p.progressText),
        (p.duration === undefined || p.duration === null) ? "1200" : String(p.duration)
      )
    } catch (e) {}
  }

  function dismissDual() {
    if (dual.opened) dual.dismiss()
  }

  function dismissPower() {
    if (powerDrawer.opened) powerDrawer.dismiss()
  }

  function close() {
    hideTimer.stop()
    root.opened = false
    root.animateBar = false
    const exitMs = Style.duration(300)
    if (exitMs <= 0) {
      unmapTimer.stop()
      root.windowMounted = false
    } else {
      unmapTimer.interval = exitMs + 40
      unmapTimer.restart()
    }
  }

  Timer {
    id: hideTimer
    interval: root.duration
    onTriggered: root.close()
  }

  Timer {
    id: unmapTimer
    interval: 340
    repeat: false
    onTriggered: {
      if (!root.opened) root.windowMounted = false
    }
  }

  TextMetrics {
    id: messageMetrics
    font.family: Style.font.family
    font.bold: true
    font.pixelSize: Style.font.title
    text: root.message
  }

  TextMetrics {
    id: iconMetrics
    font.family: Style.font.family
    font.pixelSize: Style.font.iconLarge
    text: root.icon
  }

  ShellIpc {
    target: "osd"
    function show(payloadJson: string): string {
      root.open(payloadJson)
      return "ok"
    }
    function close(): string { root.close(); dual.dismiss(); powerDrawer.dismiss(); return "ok" }
    function state(): string { return (root.opened || dual.opened || powerDrawer.opened) ? "open" : "closed" }
    function powerCycle(): string { powerDrawer.cycle(); return "ok" }
    function powerShow(): string { powerDrawer.showOnly(); return "ok" }
    function powerSet(profile: string): string { powerDrawer.selectProfile(profile); return "ok" }
    function ping(): string { return "ok" }
  }

  DualDrawer {
    id: dual
    osd: root
  }

  PowerDrawer {
    id: powerDrawer
    osd: root
  }

  OverlayWindow {
    id: panel
    shown: root.windowMounted
    shownKeyboardFocus: WlrKeyboardFocus.None
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.namespace: "omarchy-osd"
    // Visual-only surface: keep the layer-shell input region empty so the OSD
    // never blocks clicks to the desktop below it.
    mask: Region {}

    // -------------------------------------------------------------------------
    // Layout 1: Caelestia Seamless Right-Edge Drawer with Concave Bevels
    // Docked flush to the right screen bezel/bar with inverted top & bottom
    // concave fillets so it emerges organically out of the screen frame.
    // -------------------------------------------------------------------------
    Item {
      id: verticalClip
      readonly property real xPad: 1
      readonly property real earR: root.verticalEarRadius
      readonly property real bodyR: root.verticalBodyRadius
      readonly property real bodyW: root.verticalWidth
      readonly property real bodyH: root.verticalHeight
      readonly property real totalH: bodyH + earR * 2

      anchors.right: parent.right
      anchors.rightMargin: Math.max(0, root.rightEdgeInset - root.rightBridge)
      anchors.verticalCenter: parent.verticalCenter
      width: xPad + bodyW + root.rightBridge
      height: totalH
      clip: false
      visible: verticalDrawer.slideProgress > 0.001

      Item {
        id: verticalDrawer
        width: verticalClip.width
        height: verticalClip.height

        property real slideProgress: root.verticalShown ? 1.0 : 0.0
        Behavior on slideProgress {
          NumberAnimation {
            duration: Style.duration(root.verticalShown ? 360 : 300)
            easing.type: Easing.Bezier
            easing.bezierCurve: root.verticalShown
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
          readonly property real xRight: xEdge + root.rightBridge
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

          // Seamless solid bezel-matched tab + liquid top & bottom concave bevel ears
          ShapePath {
            fillRule: ShapePath.WindingFill
            strokeColor: "transparent"
            strokeWidth: 0
            fillColor: root.bezelFill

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

          // Continuous 2px dynamic wallpaper-colored outline matching caelestia.frame
          ShapePath {
            id: verticalHairlinePath
            fillColor: "transparent"
            strokeColor: root.bezelHairline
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

        // Clip interior controls to the emerging right-edge drawer body
        Item {
          id: verticalContentClip
          x: verticalShape.xBody
          y: verticalClip.earR
          width: verticalShape.visW
          height: verticalClip.bodyH
          clip: true

        // Inner vertical OSD controls cleanly centered inside the drawer body
        Item {
          id: verticalContent
          x: 0
          y: 0
          width: verticalClip.bodyW
          height: verticalClip.bodyH

          // Top numeric percentage readout
          Item {
            id: percentSlot
            anchors.top: parent.top
            anchors.topMargin: Style.space(12)
            anchors.left: parent.left
            anchors.right: parent.right
            height: Style.space(22)

            Text {
              textFormat: Text.PlainText
              anchors.centerIn: parent
              width: parent.width - Style.space(8)
              horizontalAlignment: Text.AlignHCenter
              verticalAlignment: Text.AlignVCenter
              text: root.percentLabel
              font.family: Style.font.family
              font.bold: true
              font.pixelSize: Style.font.bodySmall
              fontSizeMode: Text.HorizontalFit
              minimumPixelSize: Math.max(8, Style.font.caption - 1)
              color: root.percentTextColor
              maximumLineCount: 1

              Behavior on color {
                ColorAnimation { duration: Style.duration(160); easing.type: Easing.OutCubic }
              }
            }
          }

          // Thick vertical Material 3 progress track rising bottom-to-top
          Rectangle {
            id: verticalTrack
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: percentSlot.bottom
            anchors.topMargin: Style.space(6)
            anchors.bottom: verticalBadge.top
            anchors.bottomMargin: Style.space(10)
            width: root.verticalTrackWidth
            radius: width / 2
            color: root.trackFill
            clip: true

            Rectangle {
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.bottom: parent.bottom
              height: Math.round(parent.height * root.progressRatio)
              radius: Math.min(width / 2, height / 2)
              color: root.barFill

              Behavior on height {
                enabled: root.animateBar
                NumberAnimation {
                  duration: Style.duration(180)
                  easing.type: Easing.OutCubic
                }
              }
              Behavior on color {
                ColorAnimation { duration: Style.duration(160); easing.type: Easing.OutCubic }
              }
            }
          }

          // Bottom concentric circular Material 3 icon badge
          Rectangle {
            id: verticalBadge
            width: root.verticalBadgeSize
            height: root.verticalBadgeSize
            radius: width / 2
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: root.verticalBadgeMargin
            color: root.badgeFill
            border.width: root.badgeSolid ? 0 : Math.max(1, Style.space(1))
            border.color: root.badgeBorder

            Behavior on color {
              ColorAnimation { duration: Style.duration(160); easing.type: Easing.OutCubic }
            }
            Behavior on border.color {
              ColorAnimation { duration: Style.duration(160); easing.type: Easing.OutCubic }
            }

            Text {
              textFormat: Text.PlainText
              x: root.iconInkWidth > 0
                ? Math.round((parent.width - root.iconInkWidth) / 2 - iconMetrics.tightBoundingRect.x)
                : Math.round((parent.width - implicitWidth) / 2)
              anchors.verticalCenter: parent.verticalCenter
              text: root.icon
              font: iconMetrics.font
              color: root.badgeIconColor

              Behavior on color {
                ColorAnimation { duration: Style.duration(160); easing.type: Easing.OutCubic }
              }
            }
          }
        }
        }
      }
    }

    // -------------------------------------------------------------------------
    // Layout 2: Caelestia Seamless Bottom-Edge Status Tab with Concave Bevels
    // Shown for text/status messages without a numeric percentage.
    // -------------------------------------------------------------------------
    Item {
      id: horizontalClip
      readonly property real yPad: 1
      readonly property real earR: root.horizontalEarRadius
      readonly property real bodyR: root.horizontalBodyRadius
      readonly property real bodyW: root.horizontalPillWidth
      readonly property real bodyH: root.horizontalHeight
      readonly property real totalW: bodyW + earR * 2

      anchors.horizontalCenter: parent.horizontalCenter
      anchors.bottom: parent.bottom
      anchors.bottomMargin: Math.max(0, root.bottomEdgeInset - root.bottomBridge)
      width: totalW
      height: yPad + bodyH + root.bottomBridge
      clip: false
      visible: horizontalDrawer.slideProgress > 0.001

      Behavior on width {
        enabled: root.horizontalShown
        NumberAnimation {
          duration: Style.duration(260)
          easing.type: Easing.Bezier
          easing.bezierCurve: [0.22, 0.90, 0.28, 1.0, 1.0, 1.0]
        }
      }

      Item {
        id: horizontalDrawer
        width: horizontalClip.width
        height: horizontalClip.height

        property real slideProgress: root.horizontalShown ? 1.0 : 0.0
        Behavior on slideProgress {
          NumberAnimation {
            duration: Style.duration(root.horizontalShown ? 360 : 300)
            easing.type: Easing.Bezier
            easing.bezierCurve: root.horizontalShown
              ? [0.18, 0.90, 0.24, 1.0, 1.0, 1.0]
              : [0.40, 0.0, 0.20, 1.0, 1.0, 1.0]
          }
        }

        // Keep bottom concave ears pinned flush to the bottom bezel, morphing
        // smoothly from a wide liquid S-wave to exact quarter-circle fillets.
        Shape {
          id: horizontalShape
          anchors.fill: parent
          antialiasing: true
          preferredRendererType: Shape.CurveRenderer

          readonly property real animBodyW: Math.max(0, horizontalClip.width - horizontalClip.earR * 2)
          readonly property real visH: Math.max(0, horizontalDrawer.slideProgress * horizontalClip.bodyH)
          readonly property real yEdge: horizontalClip.yPad + horizontalClip.bodyH
          readonly property real yTop: yEdge - visH
          readonly property real yBottom: yEdge + root.bottomBridge
          readonly property real xLeft: horizontalClip.earR
          readonly property real xRight: horizontalClip.earR + animBodyW

          readonly property real maxE: horizontalClip.earR
          readonly property real maxB: Math.min(horizontalClip.bodyR, Math.max(0.01, animBodyW / 2))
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

          ShapePath {
            fillRule: ShapePath.WindingFill
            strokeColor: "transparent"
            strokeWidth: 0
            fillColor: root.bezelFill

            Behavior on fillColor {
              ColorAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic }
            }

            startX: horizontalShape.xLeft - horizontalShape.maxE
            startY: horizontalShape.yBottom
            PathLine { x: horizontalShape.xLeft - horizontalShape.maxE; y: horizontalShape.yEdge }
            PathCubic {
              control1X: horizontalShape.xLeft - horizontalShape.eDx1
              control1Y: horizontalShape.yEdge
              control2X: horizontalShape.xLeft - horizontalShape.eDx2
              control2Y: horizontalShape.yEdge - horizontalShape.eDy2
              x: horizontalShape.xLeft
              y: horizontalShape.yEarEnd
            }
            PathLine { x: horizontalShape.xLeft; y: horizontalShape.yBodyStart }
            PathCubic {
              control1X: horizontalShape.xLeft + horizontalShape.bDx1
              control1Y: horizontalShape.yTop + horizontalShape.bDy1
              control2X: horizontalShape.xLeft + horizontalShape.bDx2
              control2Y: horizontalShape.yTop
              x: horizontalShape.xLeft + horizontalShape.maxB
              y: horizontalShape.yTop
            }
            PathLine { x: horizontalShape.xRight - horizontalShape.maxB; y: horizontalShape.yTop }
            PathCubic {
              control1X: horizontalShape.xRight - horizontalShape.bDx2
              control1Y: horizontalShape.yTop
              control2X: horizontalShape.xRight - horizontalShape.bDx1
              control2Y: horizontalShape.yTop + horizontalShape.bDy1
              x: horizontalShape.xRight
              y: horizontalShape.yBodyStart
            }
            PathLine { x: horizontalShape.xRight; y: horizontalShape.yEarEnd }
            PathCubic {
              control1X: horizontalShape.xRight + horizontalShape.eDx2
              control1Y: horizontalShape.yEdge - horizontalShape.eDy2
              control2X: horizontalShape.xRight + horizontalShape.eDx1
              control2Y: horizontalShape.yEdge
              x: horizontalShape.xRight + horizontalShape.maxE
              y: horizontalShape.yEdge
            }
            PathLine { x: horizontalShape.xRight + horizontalShape.maxE; y: horizontalShape.yBottom }
            PathLine { x: horizontalShape.xLeft - horizontalShape.maxE; y: horizontalShape.yBottom }
          }

          // Continuous 2px dynamic wallpaper-colored outline matching caelestia.frame
          ShapePath {
            id: horizontalHairlinePath
            fillColor: "transparent"
            strokeColor: frameLine.bottomColor
            strokeWidth: horizontalShape.visH > 0.5 ? 2 : 0

            Behavior on strokeColor {
              ColorAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic }
            }

            startX: horizontalShape.xLeft - horizontalShape.maxE
            startY: horizontalShape.yEdge - 0.5
            PathCubic {
              control1X: horizontalShape.xLeft - horizontalShape.eDx1
              control1Y: horizontalShape.yEdge - 0.5
              control2X: horizontalShape.xLeft - horizontalShape.eDx2 - horizontalShape.hairNx
              control2Y: horizontalShape.yEdge - horizontalShape.eDy2 - horizontalShape.hairNyMid
              x: horizontalShape.xLeft - horizontalShape.hairNx
              y: horizontalShape.yEarEnd - horizontalShape.hairNyMid
            }
            PathLine { x: horizontalShape.xLeft - horizontalShape.hairNx; y: horizontalShape.yBodyStart - horizontalShape.hairNyMid }
            PathCubic {
              control1X: horizontalShape.xLeft + horizontalShape.bDx1 - horizontalShape.hairNx
              control1Y: horizontalShape.yTop + horizontalShape.bDy1 - horizontalShape.hairNyMid
              control2X: horizontalShape.xLeft + horizontalShape.bDx2
              control2Y: horizontalShape.yTop - 0.5
              x: horizontalShape.xLeft + horizontalShape.maxB
              y: horizontalShape.yTop - 0.5
            }
            PathLine { x: horizontalShape.xRight - horizontalShape.maxB; y: horizontalShape.yTop - 0.5 }
            PathCubic {
              control1X: horizontalShape.xRight - horizontalShape.bDx2
              control1Y: horizontalShape.yTop - 0.5
              control2X: horizontalShape.xRight - horizontalShape.bDx1 + horizontalShape.hairNx
              control2Y: horizontalShape.yTop + horizontalShape.bDy1 - horizontalShape.hairNyMid
              x: horizontalShape.xRight + horizontalShape.hairNx
              y: horizontalShape.yBodyStart - horizontalShape.hairNyMid
            }
            PathLine { x: horizontalShape.xRight + horizontalShape.hairNx; y: horizontalShape.yEarEnd - horizontalShape.hairNyMid }
            PathCubic {
              control1X: horizontalShape.xRight + horizontalShape.eDx2 + horizontalShape.hairNx
              control1Y: horizontalShape.yEdge - horizontalShape.eDy2 - horizontalShape.hairNyMid
              control2X: horizontalShape.xRight + horizontalShape.eDx1
              control2Y: horizontalShape.yEdge - 0.5
              x: horizontalShape.xRight + horizontalShape.maxE
              y: horizontalShape.yEdge - 0.5
            }
          }
        }

        // Clip interior horizontal OSD controls to the rising drawer body
        Item {
          id: horizontalContentClip
          x: horizontalClip.earR
          y: horizontalShape.yTop
          width: horizontalShape.animBodyW
          height: horizontalShape.visH
          clip: true

        // Inner horizontal OSD controls
        Item {
          x: 0
          y: 0
          width: horizontalShape.animBodyW
          height: horizontalClip.bodyH

          Rectangle {
            id: horizontalBadge
            width: root.horizontalBadgeSize
            height: root.horizontalBadgeSize
            radius: width / 2
            anchors.left: parent.left
            anchors.leftMargin: root.horizontalBadgeMargin
            anchors.verticalCenter: parent.verticalCenter
            color: root.badgeFill
            border.width: root.badgeSolid ? 0 : Math.max(1, Style.space(1))
            border.color: root.badgeBorder

            Behavior on color {
              ColorAnimation { duration: Style.duration(160); easing.type: Easing.OutCubic }
            }
            Behavior on border.color {
              ColorAnimation { duration: Style.duration(160); easing.type: Easing.OutCubic }
            }

            Text {
              textFormat: Text.PlainText
              x: root.iconInkWidth > 0
                ? Math.round((parent.width - root.iconInkWidth) / 2 - iconMetrics.tightBoundingRect.x)
                : Math.round((parent.width - implicitWidth) / 2)
              anchors.verticalCenter: parent.verticalCenter
              text: root.icon
              font: iconMetrics.font
              color: root.badgeIconColor

              Behavior on color {
                ColorAnimation { duration: Style.duration(160); easing.type: Easing.OutCubic }
              }
            }
          }

          Text {
            textFormat: Text.PlainText
            visible: root.message !== ""
            anchors.left: horizontalBadge.right
            anchors.leftMargin: root.horizontalGap
            anchors.right: parent.right
            anchors.rightMargin: root.horizontalRightPad
            anchors.verticalCenter: parent.verticalCenter
            text: root.message
            font.family: Style.font.family
            font.bold: true
            font.pixelSize: Style.font.title
            color: root.surfaceText
            elide: Text.ElideRight
            maximumLineCount: 1
          }
        }
        }
      }
    }
  }
}
