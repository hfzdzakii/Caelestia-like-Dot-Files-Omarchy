import QtQuick
import QtQuick.Shapes
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "../caelestia.frame" as CaelestiaFrame

// Right-edge bezel-merged power drawer (Lock, Hibernate, Reboot, Shutdown).
// No cursor hotspot: opens only on bar button click, SUPER+ESCAPE, or >power.
Item {
  id: root

  property var shell: null
  property var manifest: null

  readonly property string home: Quickshell.env("HOME")
  readonly property string pluginDir: {
    var resolved = String(Qt.resolvedUrl("."))
    if (resolved.indexOf("file://") === 0) resolved = decodeURIComponent(resolved.slice(7))
    return resolved.replace(/\/$/, "")
  }
  readonly property string execScript: pluginDir + "/exec-power.sh"
  readonly property bool sessionLocked: !!(shell && shell.sessionLocked === true)

  // ------------------------------------------------------------------ State
  property bool opened: false
  property bool windowMounted: false
  property int selectedIndex: 0
  property int pendingActionIndex: -1
  property bool dryRun: Quickshell.env("SESSION_DRY_RUN") === "1"

  readonly property var actions: [
    {
      id: "lock",
      label: "Lock",
      icon: "󰌾",
      destructive: false,
      urgent: false
    },
    {
      id: "hibernate",
      label: "Hibernate",
      icon: "󰤄",
      destructive: false,
      urgent: false
    },
    {
      id: "reboot",
      label: "Reboot",
      icon: "󰜉",
      destructive: true,
      urgent: true
    },
    {
      id: "shutdown",
      label: "Shutdown",
      icon: "󰐥",
      destructive: true,
      urgent: true
    }
  ]

  readonly property var pendingAction: (pendingActionIndex >= 0 && pendingActionIndex < actions.length)
    ? actions[pendingActionIndex]
    : null

  // ---------------------------------------------------------- Shell metrics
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
  readonly property int rightEdgeInset: rightBarThickness > 0 ? rightBarThickness : (frameEnabled ? frameBezel : 0)
  // Opaque and glass surfaces can reach over the bezel without darkening it:
  // the blur behind glass (hypr/glass.lua) replaces what is under it.
  readonly property bool overlapsBezel: barBackgroundMode !== "none" && barBackgroundMode !== "transparent"
  CaelestiaFrame.FrameLine { id: frameLine }
  readonly property real rightBridge: overlapsBezel ? frameLine.overlap(rightEdgeInset) : 0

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
        if (pid === "caelestia.frame") { hasFrame = true; break }
      }
      if (hasFrame && disabled.indexOf("caelestia.frame") !== -1) hasFrame = false
      root.frameEnabled = hasFrame
    } catch (e) {}
  }

  FileView {
    id: shellConfigFile
    path: root.home + "/.config/omarchy/shell.json"
    watchChanges: true
    printErrors: false
    onLoaded: root.parseShellConfig(text())
    onFileChanged: reload()
  }

  // ----------------------------------------------------------------- Theme
  readonly property color surfaceBase: Commons.Color.bar.background
  readonly property color surfaceText: Commons.Color.foreground
  readonly property bool isLightTheme: relativeLuminance(surfaceBase) > 0.5
  readonly property color accentColor: Commons.Color.accent
  readonly property color urgentColor: Commons.Color.urgent

  readonly property color bezelFill: {
    var base = Commons.Color.bar.background
    if (root.barBackgroundMode === "glassy")
      return Util.alpha(base, Math.min(base.a, 0.68))
    if (root.barBackgroundMode === "none" || root.barBackgroundMode === "transparent")
      return Util.alpha(Commons.Color.background, 0.72)
    return base
  }
  readonly property color bezelHairline: frameLine.rightColor

  function relativeLuminance(c) {
    if (!c) return 0
    var col = Qt.color(c)
    return 0.2126 * col.r + 0.7152 * col.g + 0.0722 * col.b
  }

  function contrastOn(bg) {
    if (!bg) return Commons.Color.background
    var bgL = relativeLuminance(bg)
    var dBg = Math.abs(bgL - relativeLuminance(Commons.Color.background))
    var dFg = Math.abs(bgL - relativeLuminance(Commons.Color.foreground))
    return dBg >= dFg ? Commons.Color.background : Commons.Color.foreground
  }

  // ---------------------------------------------------------------- Metrics
  readonly property int bodyWidth: Style.space(54)
  readonly property real earRadius: 18
  readonly property real bodyRadius: 18
  readonly property int padV: Style.space(10)
  readonly property int btnSize: Style.space(40)
  readonly property int btnSpacing: Style.space(8)
  readonly property int bodyHeight: padV * 2 + actions.length * btnSize + (actions.length - 1) * btnSpacing

  // --------------------------------------------------------------- Lifecycle
  function open(payloadJson) {
    if (root.sessionLocked) return
    var dry = Quickshell.env("SESSION_DRY_RUN") === "1"
    if (payloadJson) {
      try {
        var parsed = JSON.parse(String(payloadJson))
        if (parsed && parsed.dryRun === true) dry = true
      } catch (e) {}
    }
    root.dryRun = dry
    root.selectedIndex = 0
    root.pendingActionIndex = -1
    confirmTimer.stop()
    unmapTimer.stop()
    // Ensure right-edge OSD does not overlap with the power drawer.
    Util.execArgv(["omarchy-shell", "-q", "osd", "close"])
    root.windowMounted = true
    root.opened = true
    Qt.callLater(function() {
      if (root.opened) keyCatcher.forceActiveFocus()
    })
  }

  function close() {
    confirmTimer.stop()
    root.pendingActionIndex = -1
    root.opened = false
    var exitMs = Style.duration(300)
    if (exitMs <= 0) {
      unmapTimer.stop()
      root.windowMounted = false
    } else {
      unmapTimer.interval = exitMs + 40
      unmapTimer.restart()
    }
  }

  function dismiss() {
    root.close()
    if (root.shell && typeof root.shell.hide === "function")
      root.shell.hide((root.manifest && root.manifest.id) || "caelestia.session")
  }

  function toggle(payloadJson) {
    if (root.opened) root.dismiss()
    else root.open(payloadJson || "{}")
  }

  onSessionLockedChanged: if (sessionLocked && opened) dismiss()

  Timer {
    id: unmapTimer
    interval: 340
    repeat: false
    onTriggered: if (!root.opened) root.windowMounted = false
  }

  Timer {
    id: confirmTimer
    interval: 4000
    repeat: false
    onTriggered: root.pendingActionIndex = -1
  }

  // ----------------------------------------------------------------- Actions
  function moveSelection(delta) {
    var n = actions.length
    if (n <= 0) return
    confirmTimer.stop()
    pendingActionIndex = -1
    selectedIndex = (selectedIndex + delta + n) % n
  }

  function cancelPending() {
    confirmTimer.stop()
    pendingActionIndex = -1
  }

  function triggerIndex(index) {
    if (index < 0 || index >= actions.length) return
    var action = actions[index]
    selectedIndex = index
    if (!action.destructive) {
      executeAction(action)
      return
    }
    if (pendingActionIndex === index) {
      executeAction(action)
      return
    }
    pendingActionIndex = index
    confirmTimer.restart()
  }

  function executeAction(action) {
    if (!action || !action.id) return
    confirmTimer.stop()
    pendingActionIndex = -1
    var argv = [root.execScript]
    if (root.dryRun) argv.push("--dry-run")
    argv.push(String(action.id))
    console.log("caelestia.session exec:", JSON.stringify(argv))
    root.dismiss()
    Util.execArgv(argv)
  }

  // -------------------------------------------------------------------- IPC
  ShellIpc {
    target: "caelestia-session"

    function open(payloadJson: string): string {
      root.open(payloadJson)
      return "ok"
    }

    function close(): string {
      root.dismiss()
      return "ok"
    }

    function toggle(): string {
      root.toggle("")
      return "ok"
    }

    function state(): string {
      return root.opened ? "open" : "closed"
    }

    function debugState(): string {
      return JSON.stringify({
        opened: root.opened,
        mounted: root.windowMounted,
        selectedIndex: root.selectedIndex,
        pendingId: root.pendingAction ? root.pendingAction.id : "",
        dryRun: root.dryRun
      })
    }
  }

  // ------------------------------------------------------------- Overlay UI
  OverlayWindow {
    id: panel
    shown: root.windowMounted
    shownLayer: WlrLayer.Overlay
    shownKeyboardFocus: root.opened ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.namespace: "caelestia-session"

    onContentRevealedChanged: {
      if (contentRevealed && root.opened) {
        Qt.callLater(function() {
          if (root.opened) keyCatcher.forceActiveFocus()
        })
      }
    }

    // Fullscreen dark scrim while the power drawer is open.
    Rectangle {
      id: backdrop
      anchors.fill: parent
      color: Util.alpha("#000000", root.isLightTheme ? 0.50 : 0.62)
      opacity: (root.opened && panel.contentRevealed) ? 1 : 0

      Behavior on opacity {
        NumberAnimation {
          duration: Style.duration(root.opened ? 240 : 200)
          easing.type: Easing.OutCubic
        }
      }
    }

    // Click outside the right drawer dismisses immediately.
    MouseArea {
      anchors.fill: parent
      enabled: root.opened
      onClicked: root.dismiss()
    }

    Item {
      id: keyCatcher
      anchors.fill: parent
      focus: true

      Keys.priority: Keys.BeforeItem
      Keys.onPressed: function(event) {
        if (!root.opened) return

        if (event.key === Qt.Key_Escape) {
          if (root.pendingActionIndex >= 0) root.cancelPending()
          else root.dismiss()
          event.accepted = true
          return
        }

        if (event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier)) return

        switch (event.key) {
        case Qt.Key_Up:
        case Qt.Key_Backtab:
          root.moveSelection(-1)
          event.accepted = true
          break
        case Qt.Key_Down:
        case Qt.Key_Tab:
          root.moveSelection(1)
          event.accepted = true
          break
        case Qt.Key_Home:
          root.cancelPending()
          root.selectedIndex = 0
          event.accepted = true
          break
        case Qt.Key_End:
          root.cancelPending()
          root.selectedIndex = root.actions.length - 1
          event.accepted = true
          break
        case Qt.Key_Return:
        case Qt.Key_Enter:
        case Qt.Key_Space:
          if (!event.isAutoRepeat) root.triggerIndex(root.selectedIndex)
          event.accepted = true
          break
        case Qt.Key_1:
          if (!event.isAutoRepeat) root.triggerIndex(0)
          event.accepted = true
          break
        case Qt.Key_2:
          if (!event.isAutoRepeat) root.triggerIndex(1)
          event.accepted = true
          break
        case Qt.Key_3:
          if (!event.isAutoRepeat) root.triggerIndex(2)
          event.accepted = true
          break
        case Qt.Key_4:
          if (!event.isAutoRepeat) root.triggerIndex(3)
          event.accepted = true
          break
        }
      }
    }

    // Bezel-matched vertical drawer clipped cleanly to the right frame edge.
    Item {
      id: verticalClip
      readonly property real xPad: 1
      readonly property real earR: root.earRadius
      readonly property real bodyR: root.bodyRadius
      readonly property real bodyW: root.bodyWidth
      readonly property real bodyH: root.bodyHeight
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

        readonly property bool shownNow: root.opened && panel.contentRevealed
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

        Item {
          id: verticalContentClip
          x: verticalShape.xBody
          y: verticalClip.earR
          width: verticalShape.visW
          height: verticalClip.bodyH
          clip: true

        // Prevent clicks on empty padding inside the drawer from closing it.
        MouseArea {
          anchors.fill: parent
          onClicked: {}
        }

        Column {
          id: buttonCol
          x: Math.round((verticalClip.bodyW - root.btnSize) / 2)
          y: root.padV
          width: root.btnSize
          spacing: root.btnSpacing

          Repeater {
            model: root.actions

            Rectangle {
              id: actionBtn
              required property var modelData
              required property int index

              readonly property bool isSelected: index === root.selectedIndex
              readonly property bool isPending: index === root.pendingActionIndex
              readonly property bool isHovered: btnMouse.containsMouse
              readonly property color tone: modelData.urgent ? root.urgentColor : root.accentColor

              width: root.btnSize
              height: root.btnSize
              radius: Style.space(12)
              scale: btnMouse.pressed ? 0.94 : 1.0

              color: isPending
                ? tone
                : (isHovered || isSelected
                    ? Util.alpha(tone, root.isLightTheme ? 0.18 : 0.20)
                    : Util.alpha(root.surfaceText, root.isLightTheme ? 0.06 : 0.07))

              border.width: isPending ? 0 : (isSelected ? 1.5 : 1)
              border.color: isSelected
                ? Util.alpha(tone, 0.72)
                : Util.alpha(root.surfaceText, isHovered ? 0.16 : 0.08)

              Behavior on color { ColorAnimation { duration: Style.duration(130) } }
              Behavior on scale { NumberAnimation { duration: Style.duration(90); easing.type: Easing.OutCubic } }

              Text {
                textFormat: Text.PlainText
                anchors.centerIn: parent
                text: actionBtn.modelData.icon
                font.family: Style.font.family
                font.pixelSize: Style.font.iconLarge
                color: actionBtn.isPending
                  ? root.contrastOn(actionBtn.tone)
                  : ((actionBtn.isSelected || actionBtn.isHovered) && actionBtn.modelData.urgent
                      ? actionBtn.tone
                      : (actionBtn.isSelected ? root.accentColor : root.surfaceText))
              }

              MouseArea {
                id: btnMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onEntered: root.selectedIndex = actionBtn.index
                onClicked: root.triggerIndex(actionBtn.index)
              }
            }
          }
        }
        }
      }
    }

    // Compact floating label/confirmation pill beside the hovered/selected/pending button.
    Rectangle {
      id: hintPill
      readonly property int targetIdx: root.pendingActionIndex >= 0 ? root.pendingActionIndex : root.selectedIndex
      readonly property var targetAction: (targetIdx >= 0 && targetIdx < root.actions.length) ? root.actions[targetIdx] : null
      readonly property bool confirming: root.pendingActionIndex >= 0
      readonly property color tone: targetAction && targetAction.urgent ? root.urgentColor : root.accentColor
      readonly property real buttonCenterY: verticalClip.y + verticalClip.earR + root.padV
        + targetIdx * (root.btnSize + root.btnSpacing) + root.btnSize / 2

      visible: opacity > 0.01 && root.opened && !!targetAction
      opacity: (root.opened && panel.contentRevealed && !!targetAction) ? 1 : 0
      scale: opacity > 0.5 ? 1 : 0.96
      anchors.right: verticalClip.left
      anchors.rightMargin: Style.space(8)
      y: Math.round(buttonCenterY - height / 2)
      height: Style.space(28)
      width: hintText.implicitWidth + Style.space(20)
      radius: height / 2
      color: confirming
        ? Qt.tint(root.surfaceBase, Util.alpha(tone, 0.24))
        : Qt.tint(root.surfaceBase, Util.alpha(tone, 0.10))
      border.width: 1
      border.color: confirming ? Util.alpha(tone, 0.80) : Util.alpha(root.surfaceText, 0.14)

      Behavior on y { NumberAnimation { duration: Style.duration(130); easing.type: Easing.OutCubic } }
      Behavior on opacity { NumberAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic } }

      Text {
        id: hintText
        textFormat: Text.PlainText
        anchors.centerIn: parent
        text: hintPill.targetAction
          ? (hintPill.confirming
              ? ("Press again to " + hintPill.targetAction.label)
              : (hintPill.targetAction.destructive ? (hintPill.targetAction.label + " (2x)") : hintPill.targetAction.label))
          : ""
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
        font.bold: hintPill.confirming
        color: hintPill.confirming ? hintPill.tone : root.surfaceText
      }
    }
  }
}
