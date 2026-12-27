import QtQuick
import QtQuick.Shapes
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Wayland
import Quickshell.Services.Mpris
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "DrawerHelpers.js" as Helpers
import "../caelestia.frame" as CaelestiaFrame

Item {
  id: root

  // Injected by omarchy-shell overlay loader
  property string omarchyPath: Quickshell.env("OMARCHY_PATH")
  property var shell: null
  property var manifest: null

  readonly property string home: Quickshell.env("HOME")
  readonly property string userName: Quickshell.env("USER") || "user"
  property string hostName: "msi-omarchy"

  // ------------------------------------------------------- Drawer & Tab State
  property bool opened: false
  property bool openedByHover: false
  // True while the pointer is anywhere over the drawer. Tracked by two handlers
  // (top-edge envelope + the drawer clip, which is the parent of every tab and
  // card) because child MouseAreas with hoverEnabled can steal hover from a
  // handler that sits beneath them as a sibling.
  readonly property bool pointerInDrawer: drawerHoverHandler.hovered || drawerClipHoverHandler.hovered
  onPointerInDrawerChanged: {
    if (!root.opened || !root.openedByHover) return
    if (root.pointerInDrawer) hoverCloseTimer.stop()
    else if (!root.textInputFocused && !hoverOpenGraceTimer.running) hoverCloseTimer.restart()
  }
  property bool textInputFocused: false
  property int activeTab: 0 // 0: Dashboard, 1: Media & Audio, 2: Tools, 3: Display

  readonly property bool sessionLocked: !!(shell && shell.sessionLocked === true)

  readonly property alias strings: i18nStrings

  Commons.Translations {
    id: i18nStrings
    directory: Qt.resolvedUrl("i18n")
  }

  readonly property var tabMeta: [
    { id: "dashboard", icon: "󰕮", label: i18nStrings.t("tabs.dashboard") },
    { id: "media", icon: "󰎈", label: i18nStrings.t("tabs.media") },
    { id: "tools", icon: "󰒓", label: i18nStrings.t("tabs.tools") },
    { id: "display", icon: "󰍹", label: i18nStrings.t("tabs.display") }
  ]

  function tabIndexFor(key) {
    if (typeof key === "number" && key >= 0 && key < 4) return Math.floor(key)
    var s = String(key || "").trim().toLowerCase()
    if (s === "0" || s === "dashboard" || s === "home") return 0
    if (s === "1" || s === "media" || s === "audio" || s === "media-audio") return 1
    if (s === "2" || s === "tools" || s === "utilities") return 2
    if (s === "3" || s === "display" || s === "screen" || s === "monitor" || s === "monitors") return 3
    return -1
  }

  // --------------------------------------------------------- Bar & Frame Sync
  property string shellBarPosition: "left"
  property string shellBarBackground: "opaque"
  property bool frameEnabled: true

  readonly property var barState: shell && shell.bar ? shell.bar : null
  readonly property bool barHidden: !!(barState && barState.barHidden === true)
  readonly property string barPosition: (shell && shell.barConfig && shell.barConfig.position)
    ? String(shell.barConfig.position)
    : shellBarPosition
  readonly property string barBackgroundMode: (shell && shell.barConfig && shell.barConfig.background)
    ? String(shell.barConfig.background)
    : shellBarBackground

  function barThicknessFor(screenName) {
    if (root.barHidden) return 0
    if (root.barState) {
      var sizes = root.barState.barSizes
      var key = String(screenName || "")
      if (sizes && Object.prototype.hasOwnProperty.call(sizes, key)) {
        var perScreen = Number(sizes[key])
        if (isFinite(perScreen) && perScreen > 0) return perScreen
      }
      var shared = Number(root.barState.barSize)
      if (isFinite(shared) && shared > 0) return shared
    }
    var vertical = root.barPosition === "left" || root.barPosition === "right"
    return vertical ? Style.bar.sizeVertical : Style.bar.sizeHorizontal
  }

  readonly property int frameBezel: 7
  readonly property string activeScreenName: panel.screen ? String(panel.screen.name || "") : ""
  readonly property int activeBarThickness: barThicknessFor(activeScreenName)
  readonly property int leftReserve: (!barHidden && barPosition === "left") ? activeBarThickness : (frameEnabled ? frameBezel : 0)
  readonly property int rightReserve: (!barHidden && barPosition === "right") ? activeBarThickness : (frameEnabled ? frameBezel : 0)
  readonly property int topBarThickness: (!barHidden && barPosition === "top") ? activeBarThickness : 0
  readonly property int topEdgeInset: topBarThickness > 0 ? topBarThickness : (frameEnabled ? frameBezel : 0)
  // Opaque and glass surfaces can reach over the bezel without darkening it:
  // the blur behind glass (hypr/glass.lua) replaces what is under it.
  readonly property bool overlapsBezel: barBackgroundMode !== "none" && barBackgroundMode !== "transparent"
  CaelestiaFrame.FrameLine { id: frameLine }
  readonly property real topBridge: overlapsBezel ? frameLine.overlap(topEdgeInset) : 0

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

  // Check ~/.face existence passively
  property bool faceFileExists: false
  FileView {
    id: faceProbe
    path: root.home + "/.face"
    watchChanges: true
    printErrors: false
    onLoaded: root.faceFileExists = true
    onLoadFailed: root.faceFileExists = false
    onFileChanged: reload()
  }

  // ----------------------------------------------------------------- Theme
  // Pixel-exact Caelestia bezel & Material You tonal tokens reacting live
  readonly property bool isLightTheme: {
    var bg = Commons.Color.bar.background
    return (0.2126 * bg.r + 0.7152 * bg.g + 0.0722 * bg.b) > 0.5
  }
  readonly property color bgBase: Commons.Color.bar.background
  readonly property color fgPrimary: Commons.Color.foreground
  readonly property color fgMuted: Util.alpha(Commons.Color.foreground, isLightTheme ? 0.60 : 0.65)
  readonly property color accent: Commons.Color.accent
  readonly property color urgent: Commons.Color.urgent

  readonly property color bezelFill: {
    var base = Commons.Color.bar.background
    if (root.barBackgroundMode === "glassy")
      return Util.alpha(base, Math.min(base.a, 0.68))
    if (root.barBackgroundMode === "none" || root.barBackgroundMode === "transparent")
      return Util.alpha(Commons.Color.background, 0.78)
    return base
  }
  readonly property color bezelHairline: frameLine.topColor

  readonly property color cardSurface: root.barBackgroundMode === "glassy"
    ? Util.alpha(accent, 0.10)
    : Qt.tint(bgBase, Util.alpha(accent, isLightTheme ? 0.06 : 0.07))
  readonly property color cardSurfaceHigh: root.barBackgroundMode === "glassy"
    ? Util.alpha(accent, 0.18)
    : Qt.tint(bgBase, Util.alpha(accent, isLightTheme ? 0.12 : 0.13))
  readonly property color accentSoft: Util.alpha(accent, isLightTheme ? 0.17 : 0.16)
  readonly property color accentSoftHover: Util.alpha(accent, isLightTheme ? 0.27 : 0.25)
  readonly property color urgentSoft: Util.alpha(urgent, isLightTheme ? 0.18 : 0.20)
  readonly property color outlineSubtle: Util.alpha(fgPrimary, isLightTheme ? 0.12 : 0.10)
  readonly property color trackFill: Util.alpha(fgPrimary, isLightTheme ? 0.12 : 0.11)

  function contrastOn(c) {
    if (!c) return "#f8f4f0"
    var lum = 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b
    return lum > 0.48 ? "#14100d" : "#f8f4f0"
  }
  readonly property color onAccent: contrastOn(Commons.Color.accent)
  readonly property color onUrgent: contrastOn(Commons.Color.urgent)

  readonly property real bevelEarRadius: 22
  readonly property real bevelBodyRadius: 22
  readonly property int cardRadius: Math.max(12, Style.cornerRadius + 2)
  readonly property int pillRadius: Math.max(10, Style.cornerRadius)

  // Adaptive dimensions tuned for 1200x675 logical screens (~760x390)
  readonly property int viewportWidth: panel.screen && panel.screen.width > 0 ? panel.screen.width : 1200
  readonly property int viewportHeight: panel.screen && panel.screen.height > 0 ? panel.screen.height : 675
  readonly property int cardWidth: Math.min(Math.round(Style.space(760)), Math.max(520, viewportWidth - root.leftReserve - root.rightReserve - Style.space(56)))
  readonly property int cardHeight: Math.min(Math.round(Style.space(394)), Math.max(320, viewportHeight - root.topEdgeInset - Style.space(48)))

  // ----------------------------------------------------------------- Clock
  property var nowDate: new Date()
  readonly property var activeLocale: Qt.locale(Commons.I18n.formatLocale)

  // --------------------------------------------------------------- Weather
  // Sleman (lat: -7.71556, lon: 110.35556) via Open-Meteo, cached 15 min
  readonly property string openMeteoUserAgent: "omarchy-shell (+https://github.com/omacom/omarchy)"
  property bool weatherReady: false
  property bool weatherLoading: false
  property real weatherTempC: 0
  property int weatherHumidity: -1
  property string weatherIcon: ""
  property string weatherCondition: ""
  property double weatherFetchedAt: 0

  function refreshWeather(force) {
    if (weatherProc.running) return
    var now = Date.now()
    if (!force && weatherReady && (now - weatherFetchedAt) < 15 * 60 * 1000) return
    weatherLoading = true
    weatherProc.running = true
  }

  Component.onCompleted: {
    refreshWeather(false)
  }

  Process {
    id: weatherProc
    command: [
      "curl", "-fsS", "--max-time", "5", "-A", root.openMeteoUserAgent,
      "https://api.open-meteo.com/v1/forecast?latitude=-7.71556&longitude=110.35556"
        + "&current=temperature_2m,relative_humidity_2m,weather_code,is_day&timezone=Asia%2FJakarta"
    ]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        root.weatherLoading = false
        try {
          var data = JSON.parse(String(text || "{}"))
          var cur = data && data.current ? data.current : null
          if (!cur || cur.temperature_2m === undefined || cur.temperature_2m === null) return
          var t = parseFloat(cur.temperature_2m)
          if (!isFinite(t)) return
          root.weatherTempC = Math.round(t)
          root.weatherHumidity = isFinite(parseFloat(cur.relative_humidity_2m)) ? Math.round(parseFloat(cur.relative_humidity_2m)) : -1
          var isNight = Number(cur.is_day) === 0
          root.weatherIcon = Helpers.weatherIconForWmo(cur.weather_code, isNight)
          root.weatherCondition = Helpers.weatherLabelForWmo(cur.weather_code)
          root.weatherReady = true
          root.weatherFetchedAt = Date.now()
        } catch (e) {}
      }
    }
    onExited: function(code) {
      if (code !== 0) root.weatherLoading = false
    }
  }

  // ------------------------------------------------------------- Telemetry
  property int cpuPercent: 0
  property real prevCpuTotal: -1
  property real prevCpuIdle: -1
  property int memPercent: 0
  property real memUsedGiB: 0
  property real memTotalGiB: 0
  property int tempCelsius: 0
  property bool tempAvailable: false
  property int batteryPercent: 0
  property string batteryStatus: ""
  property bool batteryAvailable: false
  property string uptimeLong: "--"
  property string gpuState: "none" // none | asleep | active
  property int gpuPercent: 0
  property int gpuTempCelsius: 0
  property real gpuMemUsedGiB: 0
  property real gpuMemTotalGiB: 0
  property real gpuPowerW: -1

  property int volumePercent: 50
  property bool volumeMuted: false
  property int pendingVolumePercent: 50
  property int micPercent: 50
  property bool micMuted: false
  property int pendingMicPercent: 50
  property int brightnessPercent: 50
  property bool brightnessAvailable: false
  property bool brightnessDragging: false
  property int pendingBrightnessPercent: 50

  // ----------------------------------------------------------------- Media
  property int preferredPlayerIndex: 0
  readonly property var mprisPlayers: Mpris.players ? Mpris.players.values : []
  readonly property var activePlayer: {
    var list = mprisPlayers
    if (!list || list.length === 0) return null
    if (preferredPlayerIndex >= 0 && preferredPlayerIndex < list.length) {
      var pinned = list[preferredPlayerIndex]
      if (pinned && (pinned.isPlaying || pinned.trackTitle || pinned.trackArtist)) return pinned
    }
    for (var i = 0; i < list.length; i++) {
      if (list[i] && list[i].isPlaying) return list[i]
    }
    for (var j = 0; j < list.length; j++) {
      if (list[j] && (list[j].trackTitle || list[j].trackArtist)) return list[j]
    }
    return list[0]
  }
  readonly property bool hasMedia: activePlayer !== null && !!(activePlayer.trackTitle || activePlayer.trackArtist)
  readonly property bool mediaPlaying: !!activePlayer && !!activePlayer.isPlaying
  readonly property string mediaTitle: activePlayer ? String(activePlayer.trackTitle || "") : ""
  readonly property string mediaArtist: activePlayer ? String(activePlayer.trackArtist || "") : ""
  readonly property string mediaAlbum: activePlayer ? String(activePlayer.trackAlbum || "") : ""
  readonly property string mediaArtUrl: activePlayer && activePlayer.trackArtUrl ? String(activePlayer.trackArtUrl) : ""
  readonly property string mediaIdentity: activePlayer ? String(activePlayer.identity || activePlayer.desktopEntry || i18nStrings.t("media.sourceFallback")) : i18nStrings.t("media.sourceFallback")

  // -------------------------------------------------------- Audio Spectrum
  readonly property int barCount: 22
  property var spectrumBars: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
  property bool spectrumLive: false
  readonly property bool needsVisualizer: root.opened && (root.activeTab === 0 || root.activeTab === 1)

  function resetSpectrum() {
    spectrumBars = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
    spectrumLive = false
  }

  function parseSpectrumLine(line) {
    var trimmed = String(line || "").trim()
    if (!trimmed) return
    var parts = trimmed.split(",")
    if (parts.length < barCount) return
    var next = []
    var active = false
    for (var i = 0; i < barCount; i++) {
      var v = parseFloat(parts[i])
      if (!isFinite(v) || v < 0) v = 0
      else if (v > 1) v = 1
      if (v > 0.015) active = true
      next.push(v)
    }
    spectrumBars = next
    spectrumLive = active
  }

  onNeedsVisualizerChanged: {
    if (!needsVisualizer) resetSpectrum()
  }

  // Live PipeWire spectrum — strictly runs ONLY while drawer is open on Tab 0 or Tab 1
  Process {
    id: visProc
    running: root.needsVisualizer
    command: [root.home + "/.local/bin/caelestia-audio-vis"]
    stdout: SplitParser {
      onRead: function(line) { root.parseSpectrumLine(line) }
    }
  }

  // ------------------------------------------------------- Fullscreen Check
  // Mirrors muham.notifications/Service.qml so hot-edge stays out of the way
  // during fullscreen games/videos (also preserving direct scanout).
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
      Hyprland.refreshToplevels()
      hyprSettleTimer.restart()
    }
  }

  Timer {
    id: hyprSettleTimer
    interval: 220
    onTriggered: root.hyprRevision++
  }

  // ------------------------------------------------------------- Lifecycle
  property var pendingLaunchArgv: []

  function focusKeyCatcher() {
    Qt.callLater(function() {
      if (root.opened && !root.textInputFocused) keyCatcher.forceActiveFocus()
    })
  }

  function _activateDrawer(tabIdx, fromHover) {
    if (root.sessionLocked) return
    hoverCloseTimer.stop()
    if (tabIdx >= 0 && tabIdx < 4) root.activeTab = tabIdx
    root.openedByHover = !!fromHover
    root.opened = true
    root.nowDate = new Date()
    root.pollTelemetry()
    root.refreshWeather(false)
    cpuPrimeTimer.restart()
    if (fromHover) hoverOpenGraceTimer.restart()
    else hoverOpenGraceTimer.stop()
    focusKeyCatcher()
  }

  function open(payloadJson) {
    var targetTab = -1
    if (payloadJson) {
      try {
        var parsed = JSON.parse(String(payloadJson))
        if (parsed && parsed.tab !== undefined) targetTab = tabIndexFor(parsed.tab)
      } catch (e) {}
    }
    _activateDrawer(targetTab >= 0 ? targetTab : 0, false)
  }

  function openFromHover() {
    if (root.opened || root.sessionLocked) return
    _activateDrawer(0, true)
  }

  function close() {
    hoverCloseTimer.stop()
    hoverOpenGraceTimer.stop()
    root.opened = false
    root.openedByHover = false
    root.textInputFocused = false
  }

  function dismiss() {
    close()
    if (root.shell && typeof root.shell.hide === "function")
      root.shell.hide((root.manifest && root.manifest.id) || "caelestia.dashboard")
  }

  function dismissAndLaunch(argv) {
    if (!argv || argv.length === 0) return
    root.pendingLaunchArgv = argv
    root.dismiss()
    // Wait for slide-up animation to fully unmap so capture tools never grab the drawer
    launchAfterDismissTimer.interval = Style.duration(300) + 60
    launchAfterDismissTimer.restart()
  }

  function openTabByName(tabName) {
    var idx = tabIndexFor(tabName)
    _activateDrawer(idx >= 0 ? idx : 0, false)
  }

  function toggleTabByName(tabName) {
    var idx = tabIndexFor(tabName)
    if (idx < 0) idx = 0
    if (root.opened && !root.openedByHover && root.activeTab === idx) {
      root.dismiss()
    } else {
      _activateDrawer(idx, false)
    }
  }

  onSessionLockedChanged: {
    if (sessionLocked && root.opened) root.dismiss()
  }

  onOpenedChanged: {
    if (!opened) {
      cpuPrimeTimer.stop()
      hoverCloseTimer.stop()
      hoverOpenGraceTimer.stop()
      root.textInputFocused = false
      resetSpectrum()
    }
  }

  // Dedicated ShellIpc target so Super+D / Super+Alt+T open or switch tabs cleanly
  ShellIpc {
    target: "caelestia-dashboard"

    function openTab(tab: string): void {
      root.openTabByName(tab)
    }

    function toggleTab(tab: string): void {
      root.toggleTabByName(tab)
    }

    function close(): void {
      root.dismiss()
    }
  }

  // --------------------------------------------------------------- Actions
  function cyclePlayer() {
    if (!mprisPlayers || mprisPlayers.length <= 1) return
    preferredPlayerIndex = (preferredPlayerIndex + 1) % mprisPlayers.length
  }

  function mediaPlayPause() {
    var p = activePlayer
    if (!p) return
    if (p.isPlaying && p.canPause) p.pause()
    else if (!p.isPlaying && p.canPlay) p.play()
    else if (p.canTogglePlaying) p.togglePlaying()
  }

  function mediaPrev() {
    if (activePlayer && activePlayer.canGoPrevious) activePlayer.previous()
  }

  function mediaNext() {
    if (activePlayer && activePlayer.canGoNext) activePlayer.next()
  }

  function applyVolume(percent) {
    var clamped = Math.max(0, Math.min(100, Math.round(percent)))
    volumePercent = clamped
    pendingVolumePercent = clamped
    if (volumeMuted && clamped > 0) {
      volumeMuted = false
      Util.execArgv(["wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", "0"])
    }
    volDebounce.restart()
  }

  function toggleVolumeMute() {
    volumeMuted = !volumeMuted
    Util.execArgv(["wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", "toggle"])
  }

  function applyMicVolume(percent) {
    var clamped = Math.max(0, Math.min(100, Math.round(percent)))
    micPercent = clamped
    pendingMicPercent = clamped
    if (micMuted && clamped > 0) {
      micMuted = false
      Util.execArgv(["wpctl", "set-mute", "@DEFAULT_AUDIO_SOURCE@", "0"])
    }
    micDebounce.restart()
  }

  function toggleMicMute() {
    micMuted = !micMuted
    Util.execArgv(["wpctl", "set-mute", "@DEFAULT_AUDIO_SOURCE@", "toggle"])
  }

  function applyBrightness(percent) {
    var clamped = Math.max(1, Math.min(100, Math.round(percent)))
    brightnessPercent = clamped
    pendingBrightnessPercent = clamped
    briDebounce.restart()
  }

  // ------------------------------------------------------- Telemetry Probe
  function pollTelemetry() {
    if (!telemetryProc.running) telemetryProc.running = true
    if (root.opened && root.activeTab === 0 && !gpuProc.running) gpuProc.running = true
  }

  function parseGpu(raw) {
    var out = String(raw || "").trim()
    if (out === "asleep") {
      gpuState = "asleep"
      return
    }
    var f = out.split(",").map(function(v) { return parseFloat(v) })
    if (f.length < 5 || !isFinite(f[0]) || !isFinite(f[1])) {
      gpuState = "none"
      return
    }
    gpuPercent = Math.max(0, Math.min(100, Math.round(f[0])))
    gpuTempCelsius = Math.round(f[1])
    gpuMemUsedGiB = isFinite(f[2]) ? f[2] / 1024.0 : 0
    gpuMemTotalGiB = isFinite(f[3]) ? f[3] / 1024.0 : 0
    gpuPowerW = isFinite(f[4]) ? f[4] : -1
    gpuState = "active"
  }

  // NVIDIA dGPU. nvidia-smi wakes a runtime-suspended GPU, so check sysfs first.
  Process {
    id: gpuProc
    command: [
      "bash", "-c",
      "for d in /sys/bus/pci/devices/*; do "
      + "  [[ $(<\"$d/vendor\") == 0x10de && $(<\"$d/class\") == 0x03* ]] || continue; "
      + "  case $(<\"$d/power/runtime_status\") in "
      + "    suspend*) echo asleep ;; "
      + "    *) nvidia-smi -i \"${d##*/}\" --query-gpu=utilization.gpu,temperature.gpu,memory.used,memory.total,power.draw --format=csv,noheader,nounits 2>/dev/null ;; "
      + "  esac; "
      + "  break; "
      + "done"
    ]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.parseGpu(text)
    }
  }

  function parseTelemetry(raw) {
    var lines = String(raw || "").split("\n")
    for (var i = 0; i < lines.length; i++) {
      var line = lines[i]
      var eq = line.indexOf("=")
      if (eq < 0) continue
      var key = line.slice(0, eq)
      var val = line.slice(eq + 1).trim()

      if (key === "host" && val) {
        hostName = val
      } else if (key === "uptime" && val) {
        uptimeLong = Helpers.formatUptimeLong(parseFloat(val))
      } else if (key === "cpu" && val) {
        var cp = val.split(/\s+/)
        if (cp.length >= 2) {
          var total = parseFloat(cp[0])
          var idle = parseFloat(cp[1])
          if (isFinite(total) && isFinite(idle)) {
            if (prevCpuTotal >= 0 && total > prevCpuTotal) {
              var dt = total - prevCpuTotal
              var di = idle - prevCpuIdle
              cpuPercent = Math.max(0, Math.min(100, Math.round(((dt - di) / dt) * 100)))
            }
            prevCpuTotal = total
            prevCpuIdle = idle
          }
        }
      } else if (key === "mem" && val) {
        var mp = val.split(/\s+/)
        if (mp.length >= 2) {
          var memTotal = parseFloat(mp[0])
          var memAvail = parseFloat(mp[1])
          if (isFinite(memTotal) && memTotal > 0 && isFinite(memAvail)) {
            var used = Math.max(0, memTotal - memAvail)
            memTotalGiB = memTotal / 1048576.0
            memUsedGiB = used / 1048576.0
            memPercent = Math.max(0, Math.min(100, Math.round((used / memTotal) * 100)))
          }
        }
      } else if (key === "temp") {
        var mc = parseInt(val, 10)
        if (isFinite(mc) && mc > 5000 && mc < 150000) {
          tempCelsius = Math.round(mc / 1000.0)
          tempAvailable = true
        } else {
          tempAvailable = false
        }
      } else if (key === "bat") {
        if (val) {
          var bp = val.split("|")
          var cap = parseInt(bp[0], 10)
          if (isFinite(cap)) {
            batteryPercent = Math.max(0, Math.min(100, cap))
            batteryStatus = bp.length > 1 ? bp[1] : ""
            batteryAvailable = true
          }
        } else {
          batteryAvailable = false
        }
      } else if (key === "vol" && val) {
        var vm = val.match(/Volume:\s*([0-9.]+)/)
        if (vm) {
          volumePercent = Math.max(0, Math.min(100, Math.round(parseFloat(vm[1]) * 100)))
          volumeMuted = val.indexOf("MUTED") !== -1
        }
      } else if (key === "mic" && val) {
        var mm = val.match(/Volume:\s*([0-9.]+)/)
        if (mm) {
          micPercent = Math.max(0, Math.min(100, Math.round(parseFloat(mm[1]) * 100)))
          micMuted = val.indexOf("MUTED") !== -1
        }
      } else if (key === "bri") {
        var bm = val.match(/,(\d+)%,/)
        if (bm) {
          brightnessAvailable = true
          if (!brightnessDragging) {
            brightnessPercent = Math.max(1, Math.min(100, parseInt(bm[1], 10)))
          }
        } else {
          brightnessAvailable = false
        }
      }
    }
  }

  Process {
    id: telemetryProc
    command: [
      "bash", "-c",
      "printf 'host=%s\\n' \"$(uname -n)\";"
      + "read -r up _ < /proc/uptime; printf 'uptime=%s\\n' \"$up\";"
      + "awk '/^cpu /{tot=$2+$3+$4+$5+$6+$7+$8+$9; idle=$5+$6; printf \"cpu=%.0f %.0f\\n\", tot, idle; exit}' /proc/stat;"
      + "awk '/^MemTotal:/{t=$2} /^MemAvailable:/{a=$2} END{printf \"mem=%s %s\\n\", t, a}' /proc/meminfo;"
      + "temp='';"
      + "for pref in x86_pkg_temp TCPU k10temp coretemp acpitz; do "
      + "  for z in /sys/class/thermal/thermal_zone*; do "
      + "    [[ -r \"$z/type\" && -r \"$z/temp\" ]] || continue; "
      + "    if [[ \"$(<\"$z/type\")\" == \"$pref\" ]]; then temp=\"$(<\"$z/temp\")\"; break 2; fi; "
      + "  done; "
      + "done; printf 'temp=%s\\n' \"$temp\";"
      + "bat='';"
      + "for b in /sys/class/power_supply/BAT*; do "
      + "  if [[ -r \"$b/capacity\" ]]; then bat=\"$(<\"$b/capacity\")|$(cat \"$b/status\" 2>/dev/null)\"; break; fi; "
      + "done; printf 'bat=%s\\n' \"$bat\";"
      + "printf 'vol=%s\\n' \"$(wpctl get-volume @DEFAULT_AUDIO_SINK@ 2>/dev/null)\";"
      + "printf 'mic=%s\\n' \"$(wpctl get-volume @DEFAULT_AUDIO_SOURCE@ 2>/dev/null)\";"
      + "printf 'bri=%s\\n' \"$(brightnessctl -m 2>/dev/null | head -n1)\""
    ]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.parseTelemetry(text)
    }
  }

  Timer {
    id: telemetryTimer
    interval: 2000
    running: root.opened
    repeat: true
    onTriggered: root.pollTelemetry()
  }

  Timer {
    id: cpuPrimeTimer
    interval: 400
    repeat: false
    onTriggered: if (root.opened) root.pollTelemetry()
  }

  Timer {
    id: clockTimer
    interval: 1000
    running: root.opened
    repeat: true
    onTriggered: root.nowDate = new Date()
  }

  Timer {
    id: volDebounce
    interval: 45
    repeat: false
    onTriggered: {
      var ratio = (root.pendingVolumePercent / 100.0).toFixed(2)
      Util.execArgv(["wpctl", "set-volume", "-l", "1.0", "@DEFAULT_AUDIO_SINK@", ratio])
    }
  }

  Timer {
    id: micDebounce
    interval: 45
    repeat: false
    onTriggered: {
      var ratio = (root.pendingMicPercent / 100.0).toFixed(2)
      Util.execArgv(["wpctl", "set-volume", "-l", "1.0", "@DEFAULT_AUDIO_SOURCE@", ratio])
    }
  }

  Timer {
    id: briDebounce
    interval: 50
    repeat: false
    onTriggered: {
      Util.execArgv(["brightnessctl", "-q", "set", root.pendingBrightnessPercent + "%"])
    }
  }

  Timer {
    id: launchAfterDismissTimer
    interval: 360
    repeat: false
    onTriggered: {
      if (root.pendingLaunchArgv && root.pendingLaunchArgv.length > 0) {
        var argv = root.pendingLaunchArgv
        root.pendingLaunchArgv = []
        Util.execArgv(argv)
      }
    }
  }

  // Hover auto-close timers (active ONLY when openedByHover is true)
  Timer {
    id: hoverCloseTimer
    interval: 320
    repeat: false
    onTriggered: {
      if (root.opened && root.openedByHover && !root.textInputFocused && !root.pointerInDrawer) {
        root.dismiss()
      }
    }
  }

  Timer {
    id: hoverOpenGraceTimer
    interval: 550
    repeat: false
    onTriggered: {
      if (root.opened && root.openedByHover && !root.textInputFocused && !root.pointerInDrawer) {
        hoverCloseTimer.restart()
      }
    }
  }

  // =========================================================================
  // TOP-CENTER HOT-EDGE HOVER SENSOR (40% width, 5px tall, fullscreen-safe)
  // =========================================================================
  Variants {
    id: hotEdgeVariants
    model: Quickshell.screens

    delegate: Component {
      PanelWindow {
        id: edgeWin
        required property var modelData

        screen: modelData
        readonly property string sName: screen ? String(screen.name || "") : ""
        readonly property bool isFullscreen: root.fullscreenOn(sName)

        // Unmap completely on fullscreen, lock, or while drawer is visible
        visible: !root.sessionLocked && !isFullscreen && !root.opened && drawerBody.slideProgress <= 0.001

        color: "transparent"
        surfaceFormat.opaque: false
        implicitHeight: 5

        anchors {
          top: true
          left: true
          right: true
        }

        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.namespace: "caelestia-dashboard-hotedge"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

        // Restrict pointer hit area strictly to the top-center 40% zone
        mask: Region { item: hotEdgeZone }

        readonly property int screenBarThick: root.barThicknessFor(sName)
        readonly property int screenLeftRes: (!root.barHidden && root.barPosition === "left") ? screenBarThick : (root.frameEnabled ? root.frameBezel : 0)
        readonly property int screenRightRes: (!root.barHidden && root.barPosition === "right") ? screenBarThick : (root.frameEnabled ? root.frameBezel : 0)

        Item {
          id: hotEdgeZone
          width: Math.max(240, Math.round(edgeWin.width * 0.40))
          height: edgeWin.height
          anchors.top: parent.top
          anchors.horizontalCenter: parent.horizontalCenter
          anchors.horizontalCenterOffset: Math.round((edgeWin.screenLeftRes - edgeWin.screenRightRes) / 2)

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
            if (edgeWin.visible && edgeHover.hovered && !root.sessionLocked && !edgeWin.isFullscreen) {
              root.openFromHover()
            }
          }
        }
      }
    }
  }

  // =========================================================================
  // MAIN BEZEL-MERGED TOP DRAWER OVERLAY
  // =========================================================================
  OverlayWindow {
    id: panel
    shown: root.opened || drawerBody.slideProgress > 0.001
    shownKeyboardFocus: root.opened ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.namespace: "caelestia-dashboard"

    // Transparent click-outside catcher keeps desktop & bezel 100% crisp
    MouseArea {
      anchors.fill: parent
      enabled: root.opened
      onClicked: root.dismiss()
    }

    // Hover tracking envelope covering top edge + drawer body so moving from
    // the top hot-edge into the drawer never triggers a false pointer-leave.
    Item {
      id: drawerHoverEnvelope
      anchors.top: parent.top
      anchors.horizontalCenter: parent.horizontalCenter
      anchors.horizontalCenterOffset: Math.round((root.leftReserve - root.rightReserve) / 2)
      width: drawerClip.totalW
      height: root.topEdgeInset + drawerClip.bodyH + Style.space(6)
      visible: root.opened

      HoverHandler {
        id: drawerHoverHandler
      }
    }

    // Seamless Top-Docked Caelestia Drawer Clip Window
    Item {
      id: drawerClip
      readonly property real yPad: 1
      readonly property real earR: root.bevelEarRadius
      readonly property real bodyR: root.bevelBodyRadius
      readonly property real bodyW: root.cardWidth
      readonly property real bodyH: root.cardHeight
      readonly property real totalW: bodyW + earR * 2

      anchors.horizontalCenter: parent.horizontalCenter
      anchors.horizontalCenterOffset: Math.round((root.leftReserve - root.rightReserve) / 2)
      anchors.top: parent.top
      anchors.topMargin: Math.max(0, root.topEdgeInset - root.topBridge)
      width: totalW
      height: root.topBridge + bodyH + yPad
      clip: false
      visible: drawerBody.slideProgress > 0.001

      // Ancestor of the tab bar, tab views and every card: stays hovered while
      // the pointer moves across tabs and their hover-enabled children.
      HoverHandler {
        id: drawerClipHoverHandler
      }

      Item {
        id: drawerBody
        width: drawerClip.width
        height: drawerClip.height

        property real slideProgress: root.opened && panel.contentRevealed ? 1.0 : 0.0
        Behavior on slideProgress {
          NumberAnimation {
            duration: Style.duration(root.opened ? 380 : 300)
            easing.type: Easing.Bezier
            easing.bezierCurve: root.opened
              ? [0.18, 0.90, 0.24, 1.0, 1.0, 1.0]
              : [0.40, 0.0, 0.20, 1.0, 1.0, 1.0]
          }
        }

        // Keep top concave ears pinned flush to the top bezel throughout the
        // entire pop-down and pop-up animation, morphing smoothly from a wide
        // liquid S-wave when almost closed to exact quarter-circle fillets open.
        Shape {
          id: drawerShape
          anchors.fill: parent
          antialiasing: true
          preferredRendererType: Shape.CurveRenderer

          readonly property real yTop: 0
          readonly property real yEdge: root.topBridge
          readonly property real visH: Math.max(0, drawerBody.slideProgress * drawerClip.bodyH)
          readonly property real yBottom: yEdge + visH
          readonly property real xLeft: drawerClip.earR
          readonly property real xRight: drawerClip.earR + drawerClip.bodyW

          readonly property real maxE: drawerClip.earR
          readonly property real maxB: Math.min(drawerClip.bodyR, drawerClip.bodyW / 2)
          readonly property real s: Math.min(1.0, Math.max(0.0, visH / Math.max(1.0, maxE + maxB)))
          readonly property real u: s * s * (3.0 - 2.0 * s)
          readonly property real earH: s < 1.0 ? (visH * maxE / Math.max(1.0, maxE + maxB)) : maxE
          readonly property real bodyH: s < 1.0 ? (visH * maxB / Math.max(1.0, maxE + maxB)) : maxB
          readonly property real yEarEnd: yEdge + earH
          readonly property real yBodyStart: yBottom - bodyH

          readonly property real kd: 0.05228475
          readonly property real c1Ratio: 0.5 + kd * u
          readonly property real c2Off: 0.25 * (1.0 - u)
          readonly property real c2Along: 0.5 - kd * u
          readonly property real eDx1: maxE * (1.0 - c1Ratio)
          readonly property real eDx2: maxE * c2Off
          readonly property real eDy2: earH * c2Along
          readonly property real bDx1: maxB * c2Off
          readonly property real bDy1: bodyH * c2Along
          readonly property real bDx2: maxB * (1.0 - c1Ratio)
          readonly property real hairNx: 0.5 * u
          readonly property real hairNyMid: 0.5 * (1.0 - u)

          // Seamless solid bezel-matched body + liquid top concave bevel ears
          ShapePath {
            fillRule: ShapePath.WindingFill
            strokeColor: "transparent"
            strokeWidth: 0
            fillColor: root.bezelFill

            Behavior on fillColor {
              ColorAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic }
            }

            startX: drawerShape.xLeft - drawerShape.maxE
            startY: drawerShape.yTop
            PathLine { x: drawerShape.xRight + drawerShape.maxE; y: drawerShape.yTop }
            PathLine { x: drawerShape.xRight + drawerShape.maxE; y: drawerShape.yEdge }
            // Top-right concave fillet curving down from top bezel
            PathCubic {
              control1X: drawerShape.xRight + drawerShape.eDx1
              control1Y: drawerShape.yEdge
              control2X: drawerShape.xRight + drawerShape.eDx2
              control2Y: drawerShape.yEdge + drawerShape.eDy2
              x: drawerShape.xRight
              y: drawerShape.yEarEnd
            }
            PathLine { x: drawerShape.xRight; y: drawerShape.yBodyStart }
            // Bottom-right convex rounded corner
            PathCubic {
              control1X: drawerShape.xRight - drawerShape.bDx1
              control1Y: drawerShape.yBottom - drawerShape.bDy1
              control2X: drawerShape.xRight - drawerShape.bDx2
              control2Y: drawerShape.yBottom
              x: drawerShape.xRight - drawerShape.maxB
              y: drawerShape.yBottom
            }
            PathLine { x: drawerShape.xLeft + drawerShape.maxB; y: drawerShape.yBottom }
            // Bottom-left convex rounded corner
            PathCubic {
              control1X: drawerShape.xLeft + drawerShape.bDx2
              control1Y: drawerShape.yBottom
              control2X: drawerShape.xLeft + drawerShape.bDx1
              control2Y: drawerShape.yBottom - drawerShape.bDy1
              x: drawerShape.xLeft
              y: drawerShape.yBodyStart
            }
            PathLine { x: drawerShape.xLeft; y: drawerShape.yEarEnd }
            // Top-left concave fillet curving back into top bezel
            PathCubic {
              control1X: drawerShape.xLeft - drawerShape.eDx2
              control1Y: drawerShape.yEdge + drawerShape.eDy2
              control2X: drawerShape.xLeft - drawerShape.eDx1
              control2Y: drawerShape.yEdge
              x: drawerShape.xLeft - drawerShape.maxE
              y: drawerShape.yEdge
            }
            PathLine { x: drawerShape.xLeft - drawerShape.maxE; y: drawerShape.yTop }
          }

          // Continuous 2px dynamic wallpaper-colored outline matching caelestia.frame
          ShapePath {
            id: drawerHairlinePath
            fillColor: "transparent"
            strokeColor: root.bezelHairline
            strokeWidth: drawerShape.visH > 0.5 ? 2 : 0

            Behavior on strokeColor {
              ColorAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic }
            }

            startX: drawerShape.xLeft - drawerShape.maxE
            startY: drawerShape.yEdge + 0.5
            // Top-left concave fillet
            PathCubic {
              control1X: drawerShape.xLeft - drawerShape.eDx1
              control1Y: drawerShape.yEdge + 0.5
              control2X: drawerShape.xLeft - drawerShape.eDx2 - drawerShape.hairNx
              control2Y: drawerShape.yEdge + drawerShape.eDy2 + drawerShape.hairNyMid
              x: drawerShape.xLeft - drawerShape.hairNx
              y: drawerShape.yEarEnd + drawerShape.hairNyMid
            }
            PathLine { x: drawerShape.xLeft - drawerShape.hairNx; y: drawerShape.yBodyStart + drawerShape.hairNyMid }
            // Bottom-left convex corner
            PathCubic {
              control1X: drawerShape.xLeft + drawerShape.bDx1 - drawerShape.hairNx
              control1Y: drawerShape.yBottom - drawerShape.bDy1 + drawerShape.hairNyMid
              control2X: drawerShape.xLeft + drawerShape.bDx2
              control2Y: drawerShape.yBottom + 0.5
              x: drawerShape.xLeft + drawerShape.maxB
              y: drawerShape.yBottom + 0.5
            }
            PathLine { x: drawerShape.xRight - drawerShape.maxB; y: drawerShape.yBottom + 0.5 }
            // Bottom-right convex corner
            PathCubic {
              control1X: drawerShape.xRight - drawerShape.bDx2
              control1Y: drawerShape.yBottom + 0.5
              control2X: drawerShape.xRight - drawerShape.bDx1 + drawerShape.hairNx
              control2Y: drawerShape.yBottom - drawerShape.bDy1 + drawerShape.hairNyMid
              x: drawerShape.xRight + drawerShape.hairNx
              y: drawerShape.yBodyStart + drawerShape.hairNyMid
            }
            PathLine { x: drawerShape.xRight + drawerShape.hairNx; y: drawerShape.yEarEnd + drawerShape.hairNyMid }
            // Top-right concave fillet
            PathCubic {
              control1X: drawerShape.xRight + drawerShape.eDx2 + drawerShape.hairNx
              control1Y: drawerShape.yEdge + drawerShape.eDy2 + drawerShape.hairNyMid
              control2X: drawerShape.xRight + drawerShape.eDx1
              control2Y: drawerShape.yEdge + 0.5
              x: drawerShape.xRight + drawerShape.maxE
              y: drawerShape.yEdge + 0.5
            }
          }
        }

        // Clip interior content to the visible descending drawer body while
        // the concave ears remain glued flush to the top bezel.
        Item {
          id: drawerContentClip
          x: drawerClip.earR
          y: drawerShape.yEdge
          width: drawerClip.bodyW
          height: drawerShape.visH
          clip: true

        // Prevent backdrop click-dismiss when clicking inside the drawer body
        MouseArea {
          anchors.fill: parent
          onClicked: root.focusKeyCatcher()
        }

        // Keyboard handler (1-4, Tab/Shift+Tab, Esc — suspended while typing)
        Item {
          id: keyCatcher
          anchors.fill: parent
          focus: true
          Keys.priority: Keys.BeforeItem
          Keys.onPressed: function(event) {
            if (root.textInputFocused) return
            if (event.key === Qt.Key_Escape) {
              root.dismiss()
              event.accepted = true
            } else if (event.key === Qt.Key_Tab) {
              root.activeTab = (root.activeTab + 1) % 4
              event.accepted = true
            } else if (event.key === Qt.Key_Backtab) {
              root.activeTab = (root.activeTab + 3) % 4
              event.accepted = true
            } else if (event.text >= "1" && event.text <= "4") {
              root.activeTab = parseInt(event.text, 10) - 1
              event.accepted = true
            }
          }
        }

        // =====================================================================
        // DRAWER INTERIOR: Top Caelestia Tab Bar + Active Tab Body
        // =====================================================================
        Item {
          id: contentFrame
          x: Style.space(14)
          y: drawerShape.visH - drawerClip.bodyH + Style.space(6)
          width: drawerClip.bodyW - Style.space(28)
          height: drawerClip.bodyH - Style.space(20)

          // ------------------------------------------------------- Tab Bar
          Item {
            id: tabBar
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            height: Style.space(44)

            readonly property real tabW: width / 4

            Row {
              anchors.fill: parent

              Repeater {
                model: root.tabMeta

                Item {
                  required property var modelData
                  required property int index
                  readonly property bool isSelected: root.activeTab === index

                  width: tabBar.tabW
                  height: tabBar.height

                  Rectangle {
                    anchors.fill: parent
                    anchors.topMargin: Style.space(2)
                    anchors.bottomMargin: Style.space(5)
                    anchors.leftMargin: Style.space(4)
                    anchors.rightMargin: Style.space(4)
                    radius: root.pillRadius
                    color: tabMouse.containsMouse && !isSelected ? root.cardSurface : "transparent"

                    Behavior on color { ColorAnimation { duration: Style.duration(110) } }
                  }

                  Column {
                    anchors.centerIn: parent
                    anchors.verticalCenterOffset: -Style.space(2)
                    spacing: Style.space(2)

                    PlainText {
                      anchors.horizontalCenter: parent.horizontalCenter
                      text: modelData.icon
                      color: isSelected ? root.accent : (tabMouse.containsMouse ? root.fgPrimary : root.fgMuted)
                      font.pixelSize: Style.font.icon
                    }

                    PlainText {
                      anchors.horizontalCenter: parent.horizontalCenter
                      text: modelData.label
                      color: isSelected ? root.fgPrimary : (tabMouse.containsMouse ? root.fgPrimary : root.fgMuted)
                      font.pixelSize: Style.font.caption
                      font.bold: isSelected
                    }
                  }

                  MouseArea {
                    id: tabMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                      root.activeTab = index
                      root.focusKeyCatcher()
                    }
                  }
                }
              }
            }

            // Bottom subtle divider line
            Rectangle {
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.bottom: parent.bottom
              height: 1
              color: root.outlineSubtle
            }

            // Smooth animated active underline indicator
            Rectangle {
              width: Math.round(tabBar.tabW * 0.44)
              height: Style.space(2.5)
              radius: height / 2
              anchors.bottom: parent.bottom
              x: Math.round(root.activeTab * tabBar.tabW + (tabBar.tabW - width) / 2)
              color: root.accent

              Behavior on x {
                NumberAnimation {
                  duration: Style.duration(220)
                  easing.type: Easing.Bezier
                  easing.bezierCurve: Style.easeOut
                }
              }
            }
          }

          // ------------------------------------------------------- Tab Views
          Item {
            id: tabStack
            anchors.top: tabBar.bottom
            anchors.topMargin: Style.space(10)
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom

            TabDashboard {
              anchors.fill: parent
              drawer: root
              visible: root.activeTab === 0
              active: root.opened && root.activeTab === 0
            }

            TabMediaAudio {
              anchors.fill: parent
              drawer: root
              visible: root.activeTab === 1
              active: root.opened && root.activeTab === 1
            }

            TabTools {
              anchors.fill: parent
              drawer: root
              visible: root.activeTab === 2
              active: root.opened && root.activeTab === 2
            }

            TabDisplay {
              anchors.fill: parent
              drawer: root
              visible: root.activeTab === 3
              active: root.opened && root.activeTab === 3
            }
          }
        }
        }
      }
    }
  }
}
