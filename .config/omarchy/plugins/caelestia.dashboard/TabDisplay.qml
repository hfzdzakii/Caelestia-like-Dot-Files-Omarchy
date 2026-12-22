import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "DrawerHelpers.js" as Helpers

Item {
  id: tab

  required property var drawer
  property bool active: false

  readonly property string pluginDir: {
    var resolved = String(Qt.resolvedUrl("."))
    if (resolved.indexOf("file://") === 0) resolved = decodeURIComponent(resolved.slice(7))
    return resolved.replace(/\/$/, "")
  }
  readonly property string displayModeScript: pluginDir + "/scripts/display-mode.sh"

  // ------------------------------------------------------- Display State
  property var displays: []
  property string displaysShape: ""
  property string internalMonitor: ""
  property string externalMonitor: ""
  property string focusedMonitor: ""
  property bool internalEnabled: true
  property var brightnessLevels: ({})
  property string selectedName: ""
  property string pendingMode: ""

  // Quick toggles & text size
  property bool stayAwakeEnabled: false
  property bool nightLightEnabled: false
  property int nightLightTemp: 0
  property int textSizePreviewPx: -1
  property bool brightnessDragging: false
  property string pendingBriMonitor: ""
  property int pendingBriPercent: 50

  // Sequential action queue so Hyprland display changes never race each other
  property var queuedActions: []
  property bool actionBusy: actionProc.running || queuedActions.length > 0

  readonly property var scalePresets: ["1", "1.25", "1.6", "2", "3", "4"]
  readonly property var textSizeStops: [9, 10, 11, 12, 13, 14, 15, 16, 18, 20]

  readonly property var enabledDisplays: {
    var out = []
    for (var i = 0; i < displays.length; i++) {
      var d = displays[i]
      if (!d || !d.name || d.name === "FALLBACK" || !d.enabled || !(d.width > 0)) continue
      var scales = Helpers.availableScales(scalePresets, d.width, d.height)
      var resolutions = Helpers.resolutionOptions(d.availableModes, d.width, d.height)
      var refreshes = Helpers.refreshOptions(d.availableModes, d.width, d.height)
      out.push({
        name: String(d.name),
        title: Helpers.displayTitle(d, drawer.strings.t("display.builtIn")),
        builtIn: /^(eDP|LVDS|DSI)-/.test(String(d.name)),
        focused: !!d.focused,
        width: Number(d.width) || 0,
        height: Number(d.height) || 0,
        currentRes: (Number(d.width) || 0) + "x" + (Number(d.height) || 0),
        refreshRate: Number(d.refreshRate) || 60,
        scale: Number(d.scale) || 1,
        transform: (Number(d.transform) || 0) % 4,
        mirrorOf: String(d.mirrorOf || "none"),
        scales: scales,
        scaleIndex: Helpers.matchingScaleIndex(scales, d.scale, d.width, d.height),
        resolutions: resolutions,
        refreshes: refreshes
      })
    }
    return out
  }

  readonly property int connectedExternalCount: {
    var count = 0
    for (var i = 0; i < displays.length; i++) {
      var d = displays[i]
      if (!d || !d.name || d.name === "FALLBACK") continue
      if (!/^(eDP|LVDS|DSI)-/.test(String(d.name))) count++
    }
    return count
  }

  readonly property int enabledExternalCount: {
    var count = 0
    for (var i = 0; i < enabledDisplays.length; i++) {
      if (!enabledDisplays[i].builtIn) count++
    }
    return count
  }

  readonly property bool hasExternal: connectedExternalCount > 0 || externalMonitor !== ""
  readonly property bool hasInternal: internalMonitor !== ""

  readonly property bool mirroredNow: {
    for (var i = 0; i < enabledDisplays.length; i++) {
      if (enabledDisplays[i].mirrorOf && enabledDisplays[i].mirrorOf !== "none") return true
    }
    return false
  }

  readonly property string activeProjection: {
    if (pendingMode !== "") return pendingMode
    if (mirroredNow) return "duplicate"
    if (hasInternal) {
      if (!internalEnabled && enabledExternalCount > 0) return "external-only"
      if (internalEnabled && enabledExternalCount > 0) return "extend"
      return "main-only"
    }
    return enabledDisplays.length > 1 ? "extend" : "main-only"
  }

  readonly property var currentDisplay: {
    var fallback = null
    for (var i = 0; i < enabledDisplays.length; i++) {
      if (enabledDisplays[i].name === selectedName) return enabledDisplays[i]
      if (enabledDisplays[i].focused && !fallback) fallback = enabledDisplays[i]
    }
    return fallback || (enabledDisplays.length > 0 ? enabledDisplays[0] : null)
  }

  readonly property int activeBrightnessPercent: {
    if (currentDisplay) {
      var lvl = brightnessLevels[currentDisplay.name]
      if (typeof lvl === "number" && isFinite(lvl) && lvl >= 0) return Math.max(1, Math.min(100, Math.round(lvl)))
      if (currentDisplay.builtIn && drawer.brightnessAvailable) return drawer.brightnessPercent
    }
    return drawer.brightnessAvailable ? drawer.brightnessPercent : 50
  }

  readonly property bool activeBrightnessReady: {
    if (currentDisplay) {
      var lvl = brightnessLevels[currentDisplay.name]
      if (typeof lvl === "number" && isFinite(lvl) && lvl >= 0) return true
      if (currentDisplay.builtIn) return drawer.brightnessAvailable
      return false
    }
    return drawer.brightnessAvailable
  }

  readonly property int displayedTextPx: textSizePreviewPx > 0 ? textSizePreviewPx : Math.round(Style.font.baseSize)

  readonly property string headerBadgeText: {
    if (!hasExternal) return drawer.strings.t("display.singleBadge")
    if (mirroredNow) return drawer.strings.t("display.mirroredBadge")
    if (enabledDisplays.length > 1) return drawer.strings.t("display.extendedBadge")
    return drawer.strings.t("display.multiBadge").arg(Commons.I18n.formatNumber(1 + connectedExternalCount, 0))
  }

  onActiveChanged: {
    if (active) {
      refreshAll()
    } else {
      statusFollowupTimer.stop()
      pendingSettleTimer.stop()
      pendingMode = ""
      textSizePreviewPx = -1
    }
  }

  Connections {
    target: Style
    function onFontBaseSizeChanged() {
      if (tab.textSizePreviewPx > 0 && Math.round(Style.font.baseSize) === tab.textSizePreviewPx) {
        tab.textSizePreviewPx = -1
      }
    }
  }

  function refreshAll() {
    if (!stateProc.running) stateProc.running = true
    if (!statusProc.running) statusProc.running = true
  }

  function runAction(argv) {
    if (!argv || argv.length === 0) return
    if (actionProc.running) {
      queuedActions = queuedActions.concat([argv])
      return
    }
    actionProc.command = argv
    actionProc.running = true
  }

  function runNextAction() {
    if (actionProc.running) return
    if (queuedActions.length > 0) {
      var next = queuedActions[0]
      queuedActions = queuedActions.slice(1)
      actionProc.command = next
      actionProc.running = true
    } else if (tab.active) {
      refreshAll()
    }
  }

  function applyProjection(mode) {
    if (!mode) return
    if (mode !== "main-only" && !hasExternal) return
    pendingMode = mode
    pendingSettleTimer.restart()
    runAction([displayModeScript, mode])
  }

  function turnScreenOff() {
    drawer.dismissAndLaunch(["bash", "-c", "sleep 0.15 && \"$1\" screen-off", "_", displayModeScript])
  }

  function applyDisplayBrightness(pct) {
    var clamped = Math.max(1, Math.min(100, Math.round(pct)))
    var target = currentDisplay ? currentDisplay.name : ""
    if (!target || (currentDisplay && currentDisplay.builtIn)) {
      drawer.applyBrightness(clamped)
    }
    if (target) {
      var copy = {}
      for (var k in brightnessLevels) copy[k] = brightnessLevels[k]
      copy[target] = clamped
      brightnessLevels = copy
      pendingBriMonitor = target
      pendingBriPercent = clamped
      briDebounce.restart()
    }
  }

  function setResolution(res) {
    if (!currentDisplay || !res || res === currentDisplay.currentRes) return
    runAction(["omarchy-hyprland-monitor-resolution", "--monitor", currentDisplay.name, res])
  }

  function setRefreshRate(rateStr) {
    if (!currentDisplay || !rateStr) return
    runAction(["omarchy-hyprland-monitor-resolution", "--monitor", currentDisplay.name, currentDisplay.currentRes + "@" + rateStr])
  }

  function setScale(scaleStr) {
    if (!currentDisplay || !scaleStr) return
    runAction(["omarchy-hyprland-monitor-scaling", "--monitor", currentDisplay.name, scaleStr])
  }

  function setOrientation(degrees) {
    if (!currentDisplay) return
    runAction(["omarchy-hyprland-monitor-rotate", "--monitor", currentDisplay.name, String(degrees)])
  }

  function placeCurrentDisplay(side) {
    if (!currentDisplay || enabledDisplays.length < 2) return
    var rects = Helpers.placeDisplay(displays, currentDisplay.name, side)
    if (!rects || rects.length === 0) return
    var argv = ["omarchy-hyprland-monitor-layout"]
    for (var i = 0; i < rects.length; i++) {
      argv.push(rects[i].name + "=" + rects[i].x + "x" + rects[i].y)
    }
    runAction(argv)
  }

  function stepTextSize(delta) {
    var cur = displayedTextPx
    var idx = 0
    var bestDist = 1e9
    for (var i = 0; i < textSizeStops.length; i++) {
      var d = Math.abs(textSizeStops[i] - cur)
      if (d < bestDist) { bestDist = d; idx = i }
    }
    var nextIdx = Math.max(0, Math.min(textSizeStops.length - 1, idx + delta))
    var nextPx = textSizeStops[nextIdx]
    textSizePreviewPx = nextPx
    runAction(["omarchy-display-text-size", String(nextPx)])
  }

  function resetTextSize() {
    textSizePreviewPx = 12
    runAction(["omarchy-display-text-size", "reset"])
  }

  function toggleStayAwake() {
    stayAwakeEnabled = !stayAwakeEnabled
    Util.execArgv(["omarchy", "toggle", "idle"])
    statusFollowupTimer.interval = 280
    statusFollowupTimer.restart()
  }

  function toggleNightLight() {
    nightLightEnabled = !nightLightEnabled
    Util.execArgv(["omarchy", "toggle", "nightlight"])
    statusFollowupTimer.interval = 700
    statusFollowupTimer.restart()
  }

  function openFullMonitorPanel() {
    drawer.dismissAndLaunch(["omarchy-shell", "shell", "toggle", "omarchy.monitor"])
  }

  // ----------------------------------------------------------- Processes
  Process {
    id: stateProc
    command: ["omarchy-monitor-state"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var lines = String(text || "").split("\n")
        tab.internalMonitor = String(lines[1] || "").trim()
        tab.externalMonitor = String(lines[2] || "").trim()
        tab.internalEnabled = String(lines[3] || "").trim() !== ""
        tab.focusedMonitor = String(lines[5] || "").trim()

        var rawDisplays = String(lines[7] || "[]").trim()
        try {
          var parsed = JSON.parse(rawDisplays || "[]")
          if (Array.isArray(parsed)) {
            var levels = {}
            for (var i = 0; i < parsed.length; i++) {
              var item = parsed[i]
              if (item && item.enabled && typeof item.brightness === "number") {
                levels[item.name] = item.brightness
              }
            }
            if (!tab.brightnessDragging) tab.brightnessLevels = levels
            var shape = JSON.stringify(parsed, function(k, v) { return k === "brightness" ? undefined : v })
            if (shape !== tab.displaysShape) {
              tab.displaysShape = shape
              tab.displays = parsed
            }
          }
        } catch (e) {}

        if (!tab.actionBusy && tab.pendingMode !== "") {
          tab.pendingMode = ""
        }
      }
    }
  }

  Process {
    id: statusProc
    command: [
      "bash", "-c",
      "idle=$(omarchy-toggle-idle status 2>/dev/null); " +
      "nl=$(omarchy-toggle-nightlight --status 2>/dev/null); " +
      "jq -cn --arg idle \"$idle\" --arg nl \"$nl\" " +
      "'((try ($idle | fromjson) catch {})) as $i | ((try ($nl | fromjson) catch {})) as $n | " +
      "{stayAwake: ($i.enabled == true), nightLight: ($n.enabled == true), " +
      "nightLightTemp: (if ($n.temperature | type) == \"number\" then $n.temperature else 0 end)}'"
    ]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          var data = JSON.parse(String(text || "{}"))
          tab.stayAwakeEnabled = data.stayAwake === true
          tab.nightLightEnabled = data.nightLight === true
          tab.nightLightTemp = Number(data.nightLightTemp) || 0
        } catch (e) {}
      }
    }
  }

  Process {
    id: actionProc
    stdout: StdioCollector { waitForEnd: true }
    onRunningChanged: {
      if (!running) Qt.callLater(tab.runNextAction)
    }
  }

  Timer {
    interval: 4000
    running: tab.active
    repeat: true
    onTriggered: tab.refreshAll()
  }

  Timer {
    id: statusFollowupTimer
    interval: 350
    repeat: false
    onTriggered: if (tab.active && !statusProc.running) statusProc.running = true
  }

  Timer {
    id: pendingSettleTimer
    interval: 4500
    repeat: false
    onTriggered: tab.pendingMode = ""
  }

  Timer {
    id: briDebounce
    interval: 60
    repeat: false
    onTriggered: {
      if (tab.pendingBriMonitor) {
        Util.execArgv(["omarchy-brightness-display", "--no-osd", "--monitor", tab.pendingBriMonitor, tab.pendingBriPercent + "%"])
      }
    }
  }

  QtObject {
    id: briSliderTheme
    property color background: drawer.cardSurface
    property color foreground: drawer.fgPrimary
  }

  // Reusable Mode Tile (Main Screen / Duplicate / Extend / Second Screen)
  component ModeTile: Rectangle {
    id: mTile
    property string icon: ""
    property string title: ""
    property string subtitle: ""
    property bool selected: false
    property bool tileAvailable: true
    signal clicked()

    height: Style.space(48)
    radius: drawer.pillRadius
    opacity: tileAvailable ? 1.0 : 0.45
    color: selected
      ? (mMouse.containsMouse ? Qt.lighter(drawer.accent, 1.07) : drawer.accent)
      : (tileAvailable && mMouse.containsMouse ? drawer.accentSoft : drawer.cardSurfaceHigh)
    border.width: 1
    border.color: selected
      ? Util.alpha(drawer.accent, 0.9)
      : (tileAvailable && mMouse.containsMouse ? Util.alpha(drawer.accent, 0.42) : drawer.outlineSubtle)
    scale: tileAvailable && mMouse.pressed ? 0.97 : 1.0

    Behavior on color { ColorAnimation { duration: Style.duration(130); easing.type: Easing.OutCubic } }
    Behavior on scale { NumberAnimation { duration: Style.duration(90); easing.type: Easing.OutCubic } }

    Row {
      anchors.fill: parent
      anchors.leftMargin: Style.space(10)
      anchors.rightMargin: Style.space(8)
      spacing: Style.space(8)

      PlainText {
        anchors.verticalCenter: parent.verticalCenter
        text: mTile.icon
        color: mTile.selected ? drawer.onAccent : drawer.accent
        font.pixelSize: Style.font.icon
      }

      Column {
        anchors.verticalCenter: parent.verticalCenter
        width: Math.max(40, parent.width - Style.space(28))
        spacing: Style.space(1)

        PlainText {
          width: parent.width
          text: mTile.title
          color: mTile.selected ? drawer.onAccent : drawer.fgPrimary
          font.pixelSize: Style.font.bodySmall
          font.bold: true
          elide: Text.ElideRight
        }

        PlainText {
          width: parent.width
          text: mTile.tileAvailable ? mTile.subtitle : drawer.strings.t("display.noExternal")
          color: mTile.selected ? Util.alpha(drawer.onAccent, 0.85) : drawer.fgMuted
          font.pixelSize: Math.max(9, Style.font.caption - 1)
          elide: Text.ElideRight
        }
      }
    }

    MouseArea {
      id: mMouse
      anchors.fill: parent
      hoverEnabled: true
      enabled: mTile.tileAvailable
      cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
      onClicked: mTile.clicked()
    }
  }

  // Reusable Compact Eye-Care Toggle Tile
  component EyeCareTile: Rectangle {
    id: ecTile
    property string icon: ""
    property string title: ""
    property string subtitle: ""
    property bool activeState: false
    signal clicked()

    height: Style.space(42)
    radius: drawer.pillRadius
    color: activeState
      ? (ecMouse.containsMouse ? Qt.lighter(drawer.accent, 1.07) : drawer.accent)
      : (ecMouse.containsMouse ? drawer.accentSoft : drawer.cardSurfaceHigh)
    border.width: 1
    border.color: activeState
      ? Util.alpha(drawer.accent, 0.9)
      : (ecMouse.containsMouse ? Util.alpha(drawer.accent, 0.38) : drawer.outlineSubtle)
    scale: ecMouse.pressed ? 0.97 : 1.0

    Behavior on color { ColorAnimation { duration: Style.duration(130); easing.type: Easing.OutCubic } }
    Behavior on scale { NumberAnimation { duration: Style.duration(90); easing.type: Easing.OutCubic } }

    Row {
      anchors.fill: parent
      anchors.leftMargin: Style.space(9)
      anchors.rightMargin: Style.space(8)
      spacing: Style.space(7)

      PlainText {
        anchors.verticalCenter: parent.verticalCenter
        text: ecTile.icon
        color: ecTile.activeState ? drawer.onAccent : drawer.accent
        font.pixelSize: Style.font.body
      }

      Column {
        anchors.verticalCenter: parent.verticalCenter
        width: Math.max(36, parent.width - Style.space(26))
        spacing: 0

        PlainText {
          width: parent.width
          text: ecTile.title
          color: ecTile.activeState ? drawer.onAccent : drawer.fgPrimary
          font.pixelSize: Style.font.caption
          font.bold: true
          elide: Text.ElideRight
        }

        PlainText {
          width: parent.width
          text: ecTile.subtitle
          color: ecTile.activeState ? Util.alpha(drawer.onAccent, 0.84) : drawer.fgMuted
          font.pixelSize: Math.max(9, Style.font.caption - 1)
          elide: Text.ElideRight
        }
      }
    }

    MouseArea {
      id: ecMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: ecTile.clicked()
    }
  }

  // Reusable Option Pill for Resolution / Refresh / Scale / Orientation / Position
  component SettingPill: Rectangle {
    id: sPill
    property string label: ""
    property bool selected: false
    signal clicked()

    height: Style.space(26)
    radius: height / 2
    color: selected
      ? drawer.accent
      : (spMouse.containsMouse ? drawer.accentSoft : drawer.cardSurfaceHigh)
    border.width: 1
    border.color: selected
      ? drawer.accent
      : (spMouse.containsMouse ? Util.alpha(drawer.accent, 0.45) : drawer.outlineSubtle)
    scale: spMouse.pressed ? 0.96 : 1.0

    Behavior on color { ColorAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic } }
    Behavior on scale { NumberAnimation { duration: Style.duration(80); easing.type: Easing.OutCubic } }

    PlainText {
      anchors.centerIn: parent
      text: sPill.label
      color: sPill.selected ? drawer.onAccent : drawer.fgPrimary
      font.pixelSize: Math.max(9, Style.font.caption - 1)
      font.bold: sPill.selected
    }

    MouseArea {
      id: spMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: sPill.clicked()
    }
  }

  // =========================================================================
  // 2-COLUMN DISPLAY LAYOUT
  // =========================================================================
  Row {
    id: displaySplit
    anchors.fill: parent
    spacing: Style.space(10)

    readonly property int leftW: Math.round((width - spacing) * 0.46)
    readonly property int rightW: width - spacing - leftW

    // ----------------------------------------- LEFT: Screen Modes + Brightness
    Column {
      width: displaySplit.leftW
      height: parent.height
      spacing: Style.space(10)

      // ---- SCREEN MODE / PROJECTION + SCREEN OFF CARD ----
      Rectangle {
        width: parent.width
        height: Style.space(192)
        radius: drawer.cardRadius
        color: drawer.cardSurface
        border.width: 1
        border.color: drawer.outlineSubtle

        Column {
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          anchors.leftMargin: Style.space(10)
          anchors.rightMargin: Style.space(10)
          spacing: Style.space(9)

          // Header + Display Count Badge
          Item {
            width: parent.width
            height: Style.space(20)

            PlainText {
              anchors.left: parent.left
              anchors.verticalCenter: parent.verticalCenter
              text: drawer.strings.t("display.screenMode")
              color: drawer.fgMuted
              font.pixelSize: Style.font.caption
              font.bold: true
            }

            Rectangle {
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              height: Style.space(18)
              width: badgeLbl.implicitWidth + Style.space(12)
              radius: height / 2
              color: tab.hasExternal ? drawer.accentSoft : drawer.cardSurfaceHigh
              border.width: 1
              border.color: tab.hasExternal ? Util.alpha(drawer.accent, 0.45) : drawer.outlineSubtle

              PlainText {
                id: badgeLbl
                anchors.centerIn: parent
                text: tab.headerBadgeText
                color: tab.hasExternal ? drawer.accent : drawer.fgMuted
                font.pixelSize: Math.max(9, Style.font.caption - 1)
                font.bold: true
              }
            }
          }

          // 2x2 Projection Grid
          Grid {
            width: parent.width
            columns: 2
            spacing: Style.space(7)
            readonly property int cellW: Math.floor((width - spacing) / 2)

            ModeTile {
              width: parent.cellW
              icon: "󰌢"
              title: drawer.strings.t("display.modeMainOnly")
              subtitle: drawer.strings.t("display.modeMainOnlySub")
              selected: tab.activeProjection === "main-only"
              tileAvailable: true
              onClicked: tab.applyProjection("main-only")
            }

            ModeTile {
              width: parent.cellW
              icon: "󰍺"
              title: drawer.strings.t("display.modeDuplicate")
              subtitle: drawer.strings.t("display.modeDuplicateSub")
              selected: tab.activeProjection === "duplicate"
              tileAvailable: tab.hasExternal && tab.hasInternal
              onClicked: tab.applyProjection("duplicate")
            }

            ModeTile {
              width: parent.cellW
              icon: "󰹑"
              title: drawer.strings.t("display.modeExtend")
              subtitle: drawer.strings.t("display.modeExtendSub")
              selected: tab.activeProjection === "extend"
              tileAvailable: tab.hasExternal
              onClicked: tab.applyProjection("extend")
            }

            ModeTile {
              width: parent.cellW
              icon: "󰍹"
              title: drawer.strings.t("display.modeExternalOnly")
              subtitle: drawer.strings.t("display.modeExternalOnlySub")
              selected: tab.activeProjection === "external-only"
              tileAvailable: tab.hasExternal && tab.hasInternal
              onClicked: tab.applyProjection("external-only")
            }
          }

          // Screen Off Action Bar
          Rectangle {
            width: parent.width
            height: Style.space(36)
            radius: drawer.pillRadius
            color: offMouse.containsMouse ? drawer.urgentSoft : drawer.cardSurfaceHigh
            border.width: 1
            border.color: offMouse.containsMouse ? Util.alpha(drawer.urgent, 0.55) : drawer.outlineSubtle
            scale: offMouse.pressed ? 0.98 : 1.0

            Behavior on color { ColorAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic } }
            Behavior on scale { NumberAnimation { duration: Style.duration(80); easing.type: Easing.OutCubic } }

            Item {
              anchors.fill: parent
              anchors.leftMargin: Style.space(10)
              anchors.rightMargin: Style.space(10)

              Row {
                id: offLeftRow
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                spacing: Style.space(8)

                PlainText {
                  anchors.verticalCenter: parent.verticalCenter
                  text: "󰶐"
                  color: drawer.urgent
                  font.pixelSize: Style.font.icon
                }

                PlainText {
                  anchors.verticalCenter: parent.verticalCenter
                  text: drawer.strings.t("display.screenOff")
                  color: drawer.fgPrimary
                  font.pixelSize: Style.font.bodySmall
                  font.bold: true
                }
              }

              PlainText {
                id: offHintText
                anchors.right: parent.right
                anchors.left: offLeftRow.right
                anchors.leftMargin: Style.space(8)
                anchors.verticalCenter: parent.verticalCenter
                horizontalAlignment: Text.AlignRight
                text: drawer.strings.t("display.screenOffHint")
                color: drawer.fgMuted
                font.pixelSize: Math.max(9, Style.font.caption - 1)
                elide: Text.ElideRight
              }
            }

            MouseArea {
              id: offMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: tab.turnScreenOff()
            }
          }
        }
      }

      // ---- BRIGHTNESS + NIGHT LIGHT / STAY AWAKE CARD ----
      Rectangle {
        width: parent.width
        height: Math.max(90, parent.height - Style.space(192) - Style.space(10))
        radius: drawer.cardRadius
        color: drawer.cardSurface
        border.width: 1
        border.color: drawer.outlineSubtle

        Column {
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          anchors.leftMargin: Style.space(10)
          anchors.rightMargin: Style.space(10)
          spacing: Style.space(9)

          // Brightness Slider Row
          Row {
            width: parent.width
            height: Style.space(28)
            spacing: Style.space(8)

            PlainText {
              anchors.verticalCenter: parent.verticalCenter
              text: Helpers.brightnessIconFor(tab.activeBrightnessPercent)
              color: tab.activeBrightnessReady ? drawer.accent : drawer.fgMuted
              font.pixelSize: Style.font.icon
            }

            PanelSlider {
              width: Math.max(100, parent.width - Style.space(62))
              height: parent.height
              bar: briSliderTheme
              enabled: tab.activeBrightnessReady
              opacity: tab.activeBrightnessReady ? 1.0 : 0.45
              minimum: 1
              maximum: 100
              step: 5
              integer: true
              value: tab.activeBrightnessPercent
              trackColor: drawer.trackFill
              fillColor: drawer.accent
              knobColor: drawer.accent
              knobSize: Style.space(13)
              trackHeight: Style.space(4)
              onDraggingChanged: tab.brightnessDragging = dragging
              onMoved: function(v) { tab.applyDisplayBrightness(v) }
            }

            PlainText {
              width: Style.space(34)
              horizontalAlignment: Text.AlignRight
              anchors.verticalCenter: parent.verticalCenter
              text: tab.activeBrightnessReady ? (tab.activeBrightnessPercent + "%") : "--"
              color: drawer.fgMuted
              font.pixelSize: Style.font.caption
              font.bold: true
            }
          }

          // Night Light + Stay Awake Row
          Row {
            width: parent.width
            spacing: Style.space(7)
            readonly property int halfW: Math.floor((width - spacing) / 2)

            EyeCareTile {
              width: parent.halfW
              icon: tab.nightLightEnabled ? "󰖔" : "󰖙"
              title: drawer.strings.t("display.nightLight")
              subtitle: tab.nightLightEnabled
                ? (tab.nightLightTemp > 0 ? (tab.nightLightTemp + "K") : drawer.strings.t("display.active"))
                : drawer.strings.t("display.off")
              activeState: tab.nightLightEnabled
              onClicked: tab.toggleNightLight()
            }

            EyeCareTile {
              width: parent.width - parent.halfW - parent.spacing
              icon: tab.stayAwakeEnabled ? "󰅶" : "󰾪"
              title: drawer.strings.t("display.stayAwake")
              subtitle: tab.stayAwakeEnabled ? drawer.strings.t("display.active") : drawer.strings.t("display.off")
              activeState: tab.stayAwakeEnabled
              onClicked: tab.toggleStayAwake()
            }
          }
        }
      }
    }

    // ----------------------------------------- RIGHT: Display Properties Card
    Rectangle {
      width: displaySplit.rightW
      height: parent.height
      radius: drawer.cardRadius
      color: drawer.cardSurface
      border.width: 1
      border.color: drawer.outlineSubtle

      Column {
        anchors.fill: parent
        anchors.margins: Style.space(11)
        spacing: Style.space(8)

        // Header: Display Switcher / Spec + Full Panel button
        Item {
          width: parent.width
          height: Style.space(34)

          // Single display summary OR Multi-display picker pills
          Row {
            anchors.left: parent.left
            anchors.right: morePanelBtn.left
            anchors.rightMargin: Style.space(8)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(6)
            visible: tab.enabledDisplays.length <= 1

            PlainText {
              anchors.verticalCenter: parent.verticalCenter
              text: tab.currentDisplay && tab.currentDisplay.builtIn ? "󰌢" : "󰍹"
              color: drawer.accent
              font.pixelSize: Style.font.icon
            }

            Column {
              anchors.verticalCenter: parent.verticalCenter
              width: Math.max(60, parent.width - Style.space(26))
              spacing: 0

              PlainText {
                width: parent.width
                text: tab.currentDisplay
                  ? (tab.currentDisplay.title + " · " + tab.currentDisplay.name)
                  : "Display"
                color: drawer.fgPrimary
                font.pixelSize: Style.font.bodySmall
                font.bold: true
                elide: Text.ElideRight
              }

              PlainText {
                width: parent.width
                text: tab.currentDisplay
                  ? (tab.currentDisplay.width + "×" + tab.currentDisplay.height
                      + " @ " + Math.round(tab.currentDisplay.refreshRate) + " Hz · "
                      + Helpers.normalizeScale(tab.currentDisplay.scale) + "×")
                  : ""
                color: drawer.fgMuted
                font.pixelSize: Math.max(9, Style.font.caption - 1)
                elide: Text.ElideRight
              }
            }
          }

          Row {
            anchors.left: parent.left
            anchors.right: morePanelBtn.left
            anchors.rightMargin: Style.space(8)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(5)
            visible: tab.enabledDisplays.length > 1

            Repeater {
              model: tab.enabledDisplays

              Rectangle {
                required property var modelData
                readonly property bool isSel: tab.currentDisplay && tab.currentDisplay.name === modelData.name

                height: Style.space(28)
                width: Math.min(Style.space(128), dispChipRow.implicitWidth + Style.space(16))
                radius: height / 2
                color: isSel ? drawer.accent : (dcMouse.containsMouse ? drawer.accentSoft : drawer.cardSurfaceHigh)
                border.width: 1
                border.color: isSel ? drawer.accent : (dcMouse.containsMouse ? Util.alpha(drawer.accent, 0.45) : drawer.outlineSubtle)

                Row {
                  id: dispChipRow
                  anchors.centerIn: parent
                  spacing: Style.space(5)

                  PlainText {
                    anchors.verticalCenter: parent.verticalCenter
                    text: modelData.builtIn ? "󰌢" : "󰍹"
                    color: isSel ? drawer.onAccent : drawer.accent
                    font.pixelSize: Style.font.body
                  }

                  PlainText {
                    anchors.verticalCenter: parent.verticalCenter
                    text: modelData.name
                    color: isSel ? drawer.onAccent : drawer.fgPrimary
                    font.pixelSize: Style.font.caption
                    font.bold: isSel
                  }
                }

                MouseArea {
                  id: dcMouse
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: tab.selectedName = modelData.name
                }
              }
            }
          }

          Rectangle {
            id: morePanelBtn
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            height: Style.space(24)
            width: moreLbl.implicitWidth + Style.space(14)
            radius: height / 2
            color: moreMouse.containsMouse ? drawer.accentSoft : drawer.cardSurfaceHigh
            border.width: 1
            border.color: moreMouse.containsMouse ? Util.alpha(drawer.accent, 0.5) : drawer.outlineSubtle

            PlainText {
              id: moreLbl
              anchors.centerIn: parent
              text: drawer.strings.t("display.morePanel")
              color: moreMouse.containsMouse ? drawer.accent : drawer.fgMuted
              font.pixelSize: Math.max(9, Style.font.caption - 1)
              font.bold: true
            }

            MouseArea {
              id: moreMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: tab.openFullMonitorPanel()
            }
          }
        }

        Rectangle {
          width: parent.width
          height: 1
          color: drawer.outlineSubtle
        }

        // ---- Resolution Row ----
        Item {
          width: parent.width
          height: Style.space(28)

          PlainText {
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            width: Style.space(76)
            text: drawer.strings.t("display.resolution")
            color: drawer.fgMuted
            font.pixelSize: Style.font.caption
            font.bold: true
          }

          Row {
            anchors.left: parent.left
            anchors.leftMargin: Style.space(82)
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(5)

            readonly property var resList: (tab.currentDisplay && tab.currentDisplay.resolutions && tab.currentDisplay.resolutions.length > 0)
              ? tab.currentDisplay.resolutions
              : (tab.currentDisplay ? [tab.currentDisplay.currentRes] : [])
            readonly property real pillW: resList.length > 0
              ? Math.min(Style.space(88), Math.floor((width - spacing * Math.max(0, resList.length - 1)) / resList.length))
              : width

            Repeater {
              model: parent.resList

              SettingPill {
                required property string modelData
                width: parent.pillW
                label: parent.resList.length === 1 ? modelData : Helpers.resolutionLabel(modelData)
                selected: tab.currentDisplay && tab.currentDisplay.currentRes === modelData
                onClicked: tab.setResolution(modelData)
              }
            }
          }
        }

        // ---- Refresh Rate Row ----
        Item {
          width: parent.width
          height: Style.space(28)

          PlainText {
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            width: Style.space(76)
            text: drawer.strings.t("display.refresh")
            color: drawer.fgMuted
            font.pixelSize: Style.font.caption
            font.bold: true
          }

          Row {
            anchors.left: parent.left
            anchors.leftMargin: Style.space(82)
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(5)

            readonly property var rateList: (tab.currentDisplay && tab.currentDisplay.refreshes && tab.currentDisplay.refreshes.length > 0)
              ? tab.currentDisplay.refreshes
              : (tab.currentDisplay ? [{ label: Math.round(tab.currentDisplay.refreshRate) + " Hz", whole: Math.round(tab.currentDisplay.refreshRate), rate: String(Math.round(tab.currentDisplay.refreshRate)) }] : [])
            readonly property real pillW: rateList.length > 0
              ? Math.min(Style.space(78), Math.floor((width - spacing * Math.max(0, rateList.length - 1)) / rateList.length))
              : width

            Repeater {
              model: parent.rateList

              SettingPill {
                required property var modelData
                width: parent.pillW
                label: modelData.label
                selected: tab.currentDisplay && Math.round(tab.currentDisplay.refreshRate) === modelData.whole
                onClicked: tab.setRefreshRate(modelData.rate)
              }
            }
          }
        }

        // ---- Scale Row ----
        Item {
          width: parent.width
          height: Style.space(28)

          PlainText {
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            width: Style.space(76)
            text: drawer.strings.t("display.scale")
            color: drawer.fgMuted
            font.pixelSize: Style.font.caption
            font.bold: true
          }

          Row {
            anchors.left: parent.left
            anchors.leftMargin: Style.space(82)
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(5)

            readonly property var scaleList: (tab.currentDisplay && tab.currentDisplay.scales) ? tab.currentDisplay.scales : []
            readonly property real pillW: scaleList.length > 0
              ? Math.floor((width - spacing * Math.max(0, scaleList.length - 1)) / scaleList.length)
              : width

            Repeater {
              model: parent.scaleList

              SettingPill {
                required property string modelData
                required property int index
                width: parent.pillW
                label: modelData + "×"
                selected: tab.currentDisplay && tab.currentDisplay.scaleIndex === index
                onClicked: tab.setScale(modelData)
              }
            }
          }
        }

        // ---- Orientation Row ----
        Item {
          width: parent.width
          height: Style.space(28)

          PlainText {
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            width: Style.space(76)
            text: drawer.strings.t("display.orientation")
            color: drawer.fgMuted
            font.pixelSize: Style.font.caption
            font.bold: true
          }

          Row {
            anchors.left: parent.left
            anchors.leftMargin: Style.space(82)
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(5)

            readonly property real pillW: Math.floor((width - spacing * 3) / 4)

            Repeater {
              model: [
                { deg: 0, label: "0°" },
                { deg: 90, label: "90°" },
                { deg: 180, label: "180°" },
                { deg: 270, label: "270°" }
              ]

              SettingPill {
                required property var modelData
                required property int index
                width: parent.pillW
                label: modelData.label
                selected: tab.currentDisplay && tab.currentDisplay.transform === index
                onClicked: tab.setOrientation(modelData.deg)
              }
            }
          }
        }

        // ---- Position Row (visible in Extend mode with 2+ active screens) ----
        Item {
          width: parent.width
          height: Style.space(28)
          visible: tab.enabledDisplays.length > 1 && !tab.mirroredNow

          PlainText {
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            width: Style.space(76)
            text: drawer.strings.t("display.position")
            color: drawer.fgMuted
            font.pixelSize: Style.font.caption
            font.bold: true
          }

          Row {
            anchors.left: parent.left
            anchors.leftMargin: Style.space(82)
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(5)

            readonly property real pillW: Math.floor((width - spacing * 3) / 4)

            Repeater {
              model: [
                { id: "left", label: drawer.strings.t("display.posLeft") },
                { id: "right", label: drawer.strings.t("display.posRight") },
                { id: "above", label: drawer.strings.t("display.posAbove") },
                { id: "below", label: drawer.strings.t("display.posBelow") }
              ]

              SettingPill {
                required property var modelData
                width: parent.pillW
                label: modelData.label
                selected: false
                onClicked: tab.placeCurrentDisplay(modelData.id)
              }
            }
          }
        }

        // ---- UI Text Size Row ----
        Item {
          width: parent.width
          height: Style.space(28)

          PlainText {
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            width: Style.space(76)
            text: drawer.strings.t("display.textSize")
            color: drawer.fgMuted
            font.pixelSize: Style.font.caption
            font.bold: true
          }

          Row {
            anchors.left: parent.left
            anchors.leftMargin: Style.space(82)
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(6)

            SettingPill {
              width: Style.space(34)
              label: "−"
              onClicked: tab.stepTextSize(-1)
            }

            Rectangle {
              height: Style.space(26)
              width: Style.space(68)
              radius: height / 2
              color: drawer.cardSurfaceHigh
              border.width: 1
              border.color: drawer.outlineSubtle

              PlainText {
                anchors.centerIn: parent
                text: drawer.strings.t("display.textSizeUnit").arg(Commons.I18n.formatNumber(tab.displayedTextPx, 0))
                color: drawer.fgPrimary
                font.pixelSize: Math.max(9, Style.font.caption - 1)
                font.bold: true
              }
            }

            SettingPill {
              width: Style.space(34)
              label: "+"
              onClicked: tab.stepTextSize(1)
            }

            SettingPill {
              width: Style.space(58)
              label: drawer.strings.t("display.reset")
              visible: tab.displayedTextPx !== 12
              onClicked: tab.resetTextSize()
            }
          }
        }
      }
    }
  }
}
