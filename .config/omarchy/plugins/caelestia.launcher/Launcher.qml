import QtQuick
import QtQuick.Shapes
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Calc.js" as Calc
import "../caelestia.frame" as CaelestiaFrame

Item {
  id: root

  // Injected by omarchy-shell overlay loader
  property string omarchyPath: Quickshell.env("OMARCHY_PATH")
  property var shell: null
  property var manifest: null

  readonly property string home: Quickshell.env("HOME")
  readonly property string pluginDir: {
    var resolved = String(Qt.resolvedUrl("."))
    if (resolved.indexOf("file://") === 0) resolved = decodeURIComponent(resolved.slice(7))
    return resolved.replace(/\/$/, "")
  }
  readonly property string materialScript: home + "/.local/bin/omarchy-material-wallpaper"

  property bool opened: false
  property string queryText: ""
  property int selectedIndex: 0
  property var allApps: []

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  // ----------------------------------------------------------------- Theme
  // Cohesive Caelestia bezel-merged surface tokens reacting live to Dark & Light themes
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
  readonly property int leftReserve: (barPosition === "left") ? Style.bar.sizeVertical : (frameEnabled ? frameBezel : 0)
  readonly property int rightReserve: (barPosition === "right") ? Style.bar.sizeVertical : (frameEnabled ? frameBezel : 0)
  readonly property int bottomBarThickness: (barPosition === "bottom") ? Style.bar.sizeHorizontal : 0
  readonly property int bottomEdgeInset: bottomBarThickness > 0 ? bottomBarThickness : (frameEnabled ? frameBezel : 0)
  // Opaque and glass surfaces can reach over the bezel without darkening it:
  // the blur behind glass (hypr/glass.lua) replaces what is under it.
  readonly property bool overlapsBezel: barBackgroundMode !== "none" && barBackgroundMode !== "transparent"
  CaelestiaFrame.FrameLine { id: frameLine }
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
    path: root.home + "/.config/omarchy/shell.json"
    watchChanges: true
    printErrors: false
    onLoaded: root.parseShellConfig(text())
    onFileChanged: reload()
  }

  readonly property bool isLightTheme: {
    var bg = Commons.Color.bar.background
    return (0.2126 * bg.r + 0.7152 * bg.g + 0.0722 * bg.b) > 0.5
  }
  readonly property color bgBase: Commons.Color.bar.background
  readonly property color fgPrimary: Commons.Color.foreground
  readonly property color fgMuted: Util.alpha(Commons.Color.foreground, isLightTheme ? 0.60 : 0.64)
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
  readonly property color bezelHairline: frameLine.bottomColor

  readonly property color cardSurface: root.barBackgroundMode === "glassy"
    ? Util.alpha(accent, 0.10)
    : Qt.tint(bgBase, Util.alpha(accent, isLightTheme ? 0.07 : 0.08))
  readonly property color cardSurfaceHigh: root.barBackgroundMode === "glassy"
    ? Util.alpha(accent, 0.18)
    : Qt.tint(bgBase, Util.alpha(accent, isLightTheme ? 0.13 : 0.14))
  readonly property color accentSoft: Util.alpha(accent, isLightTheme ? 0.17 : 0.16)
  readonly property color accentSoftHover: Util.alpha(accent, isLightTheme ? 0.27 : 0.25)
  readonly property color outlineSubtle: Util.alpha(fgPrimary, isLightTheme ? 0.12 : 0.10)
  readonly property color onAccent: {
    var a = Commons.Color.accent
    var lum = 0.2126 * a.r + 0.7152 * a.g + 0.0722 * a.b
    return lum > 0.48 ? "#14100d" : "#f8f4f0"
  }

  readonly property real bevelEarRadius: 22
  readonly property real bevelBodyRadius: 22
  readonly property int cardRadius: Math.max(12, Style.cornerRadius)
  readonly property int pillRadius: Math.max(10, Style.cornerRadius - 2)

  // Sleek Caelestia bottom-docked proportions tuned for 1200x675 logical screens
  readonly property int viewportWidth: panel.screen && panel.screen.width > 0 ? panel.screen.width : 1200
  readonly property int viewportHeight: panel.screen && panel.screen.height > 0 ? panel.screen.height : 675
  readonly property int cardWidth: Math.min(Math.round(Style.space(552)), Math.max(360, viewportWidth - root.leftReserve - root.rightReserve - Style.space(96)))
  readonly property int maxCardHeight: Math.min(Math.round(Style.space(420)), Math.max(240, viewportHeight - root.bottomEdgeInset - Style.space(84)))
  readonly property int rowHeight: Style.space(46)

  // ------------------------------------------------------------------ Mode
  readonly property string trimmedQuery: queryText.trim()
  readonly property string activeMode: {
    if (trimmedQuery.indexOf("=") === 0) return "calc"
    if (trimmedQuery.indexOf(">") === 0) return "commands"
    return "apps"
  }
  readonly property string modeIcon: activeMode === "calc" ? "󰪚" : (activeMode === "commands" ? "󰘳" : "󰍉")
  readonly property string calcExpression: activeMode === "calc" ? trimmedQuery.slice(1).trim() : ""
  readonly property var calcResult: activeMode === "calc" ? Calc.evaluate(calcExpression) : ({ ok: false, empty: true, value: 0, raw: "" })
  readonly property string commandFilter: activeMode === "commands" ? trimmedQuery.slice(1).trim() : ""

  // Hand Deck-backed modes over to the bottom Deck. The sleep lets this
  // launcher's slide-out finish first so the two drawers do not overlap.
  function deckModeArgv(mode) {
    return ["sh", "-c", "sleep 0.32; exec omarchy-shell muham-deck open \"$1\" \"$2\"", "sh", String(mode || "wallpaper"), "{\"query\":\"\"}"]
  }
  readonly property var deckWallpaperArgv: deckModeArgv("wallpaper")
  readonly property var sessionDrawerArgv: ["sh", "-c", "sleep 0.32; exec omarchy-shell shell summon caelestia.session"]

  // ------------------------------------------------------- Command Catalog
  readonly property var commandCatalog: [
    {
      id: "wallpaper-picker",
      icon: "󰸉",
      title: strings.t("cmd.wallpaperPicker"),
      subtitle: strings.t("cmd.wallpaperPickerSub"),
      keywords: "wallpaper picker image background matugen theme",
      argv: root.deckWallpaperArgv
    },
    {
      id: "theme-picker",
      icon: "󰏘",
      title: strings.t("cmd.themePicker"),
      subtitle: strings.t("cmd.themePickerSub"),
      keywords: "theme palette appearance color omarchy deck",
      argv: root.deckModeArgv("theme")
    },
    {
      id: "emoji-picker",
      icon: "󰞅",
      title: strings.t("cmd.emojiPicker"),
      subtitle: strings.t("cmd.emojiPickerSub"),
      keywords: "emoji emoticon symbol icon deck",
      argv: root.deckModeArgv("emoji")
    },
    {
      id: "power-deck",
      icon: "󰐥",
      title: strings.t("cmd.powerDeck"),
      subtitle: strings.t("cmd.powerDeckSub"),
      keywords: "power lock hibernate reboot shutdown session drawer",
      argv: root.sessionDrawerArgv
    },
    {
      id: "wallpaper-shuffle",
      icon: "󰒟",
      title: strings.t("cmd.shuffleWallpaper"),
      subtitle: strings.t("cmd.shuffleWallpaperSub"),
      keywords: "shuffle random wallpaper material you theme",
      argv: [root.materialScript, "--random"]
    },
    {
      id: "mode-dark",
      icon: "󰖔",
      title: strings.t("cmd.darkMode"),
      subtitle: strings.t("cmd.darkModeSub"),
      keywords: "dark mode night theme material you",
      argv: [root.materialScript, "--current", "--mode", "dark"]
    },
    {
      id: "mode-light",
      icon: "󰖙",
      title: strings.t("cmd.lightMode"),
      subtitle: strings.t("cmd.lightModeSub"),
      keywords: "light mode day theme material you",
      argv: [root.materialScript, "--current", "--mode", "light"]
    },
    {
      id: "scheme-tonal-spot",
      icon: "󰏘",
      title: strings.t("cmd.schemeTonalSpot"),
      subtitle: strings.t("cmd.schemeTonalSpotSub"),
      keywords: "scheme tonal spot palette default material",
      argv: [root.materialScript, "--current", "--type", "tonal-spot"]
    },
    {
      id: "scheme-expressive",
      icon: "󰏘",
      title: strings.t("cmd.schemeExpressive"),
      subtitle: strings.t("cmd.schemeExpressiveSub"),
      keywords: "scheme expressive palette playful material",
      argv: [root.materialScript, "--current", "--type", "expressive"]
    },
    {
      id: "scheme-vibrant",
      icon: "󰏘",
      title: strings.t("cmd.schemeVibrant"),
      subtitle: strings.t("cmd.schemeVibrantSub"),
      keywords: "scheme vibrant palette saturated material",
      argv: [root.materialScript, "--current", "--type", "vibrant"]
    },
    {
      id: "scheme-fidelity",
      icon: "󰏘",
      title: strings.t("cmd.schemeFidelity"),
      subtitle: strings.t("cmd.schemeFidelitySub"),
      keywords: "scheme fidelity palette accurate source material",
      argv: [root.materialScript, "--current", "--type", "fidelity"]
    },
    {
      id: "scheme-monochrome",
      icon: "󰏘",
      title: strings.t("cmd.schemeMonochrome"),
      subtitle: strings.t("cmd.schemeMonochromeSub"),
      keywords: "scheme monochrome grayscale minimal material",
      argv: [root.materialScript, "--current", "--type", "monochrome"]
    },
    {
      id: "open-style",
      icon: "󰔎",
      title: strings.t("cmd.openStyle"),
      subtitle: strings.t("cmd.openStyleSub"),
      keywords: "style studio wallpaper bar theme modules caelestia",
      argv: ["omarchy-shell", "shell", "toggle", "caelestia.style"]
    },
    {
      id: "open-dashboard",
      icon: "󰕮",
      title: strings.t("cmd.openDashboard"),
      subtitle: strings.t("cmd.openDashboardSub"),
      keywords: "dashboard media visualizer telemetry controls caelestia",
      argv: ["omarchy-shell", "shell", "toggle", "caelestia.dashboard"]
    },
    {
      id: "open-notif-center",
      icon: "󰂚",
      title: strings.t("cmd.openNotifCenter"),
      subtitle: strings.t("cmd.openNotifCenterSub"),
      keywords: "notifications center history dnd caelestia",
      argv: ["omarchy-shell", "shell", "toggle", "caelestia.notif-center"]
    },
    {
      id: "open-utilities",
      icon: "󰄀",
      title: strings.t("cmd.openUtilities"),
      subtitle: strings.t("cmd.openUtilitiesSub"),
      keywords: "utilities capture screenshot record tools caelestia",
      argv: ["omarchy-shell", "shell", "toggle", "caelestia.utilities"]
    },
    {
      id: "open-session",
      icon: "󰐥",
      title: strings.t("cmd.openSession"),
      subtitle: strings.t("cmd.openSessionSub"),
      keywords: "session power logout reboot shutdown suspend caelestia",
      argv: ["omarchy-shell", "shell", "toggle", "caelestia.session"]
    },
    {
      id: "lock-screen",
      icon: "󰌾",
      title: strings.t("cmd.lockScreen"),
      subtitle: strings.t("cmd.lockScreenSub"),
      keywords: "lock screen security sleep",
      argv: ["omarchy-system-lock"]
    }
  ]

  // --------------------------------------------------------- Fuzzy Ranking
  function fuzzySubsequenceScore(needle, haystack) {
    if (!needle || !haystack) return -1
    var ni = 0
    var hi = 0
    var score = 0
    var consecutive = 0
    while (ni < needle.length && hi < haystack.length) {
      if (needle.charAt(ni) === haystack.charAt(hi)) {
        consecutive++
        var wordStart = (hi === 0 || haystack.charAt(hi - 1) === " " || haystack.charAt(hi - 1) === "-" || haystack.charAt(hi - 1) === "_")
        score += 10 + consecutive * 4 + (wordStart ? 12 : 0)
        ni++
      } else {
        consecutive = 0
      }
      hi++
    }
    return ni === needle.length ? Math.max(1, score - Math.min(20, haystack.length - needle.length)) : -1
  }

  function rankApp(app, needle) {
    var name = String(app.name || "").toLowerCase()
    var genericName = String(app.genericName || "").toLowerCase()
    var comment = String(app.comment || "").toLowerCase()
    var keywords = String(app.keywords || "").toLowerCase()
    var desktopId = String(app.desktopId || "").toLowerCase()

    if (!needle) return 100

    if (name === needle) return 1000
    if (name.indexOf(needle) === 0) return 900 - Math.min(80, name.length - needle.length)

    var wordIdx = name.indexOf(" " + needle)
    if (wordIdx >= 0) return 780 - Math.min(60, wordIdx)

    var subIdx = name.indexOf(needle)
    if (subIdx >= 0) return 680 - Math.min(60, subIdx)

    if (desktopId.indexOf(needle) === 0) return 620
    if (genericName.indexOf(needle) >= 0) return 540
    if (keywords.indexOf(needle) >= 0) return 480
    if (comment.indexOf(needle) >= 0) return 420
    if (desktopId.indexOf(needle) >= 0) return 380

    var fuzzy = fuzzySubsequenceScore(needle, name)
    if (fuzzy > 0) return 200 + fuzzy

    return -1
  }

  function rankCommand(cmd, needle) {
    if (!needle) return 100
    var title = String(cmd.title || "").toLowerCase()
    var subtitle = String(cmd.subtitle || "").toLowerCase()
    var keywords = String(cmd.keywords || "").toLowerCase()

    if (title === needle) return 1000
    if (title.indexOf(needle) === 0) return 900
    if (title.indexOf(" " + needle) >= 0) return 800
    if (title.indexOf(needle) >= 0) return 700
    if (keywords.indexOf(needle) >= 0) return 560
    if (subtitle.indexOf(needle) >= 0) return 460

    var fuzzy = fuzzySubsequenceScore(needle, title)
    if (fuzzy > 0) return 220 + fuzzy

    return -1
  }

  readonly property var filteredApps: {
    var list = root.allApps || []
    var needle = root.activeMode === "apps" ? root.trimmedQuery.toLowerCase() : ""
    if (!needle) return list.slice(0, 60)

    var scored = []
    for (var i = 0; i < list.length; i++) {
      var s = root.rankApp(list[i], needle)
      if (s > 0) scored.push({ app: list[i], score: s })
    }
    scored.sort(function(a, b) {
      if (b.score !== a.score) return b.score - a.score
      return String(a.app.name).localeCompare(String(b.app.name))
    })
    var out = []
    var limit = Math.min(scored.length, 40)
    for (var j = 0; j < limit; j++) out.push(scored[j].app)
    return out
  }

  readonly property var filteredCommands: {
    var list = root.commandCatalog || []
    var needle = root.activeMode === "commands" ? root.commandFilter.toLowerCase() : ""
    if (!needle) return list

    var scored = []
    for (var i = 0; i < list.length; i++) {
      var s = root.rankCommand(list[i], needle)
      if (s > 0) scored.push({ cmd: list[i], score: s })
    }
    scored.sort(function(a, b) { return b.score - a.score })
    var out = []
    for (var j = 0; j < scored.length; j++) out.push(scored[j].cmd)
    return out
  }

  readonly property var currentList: activeMode === "commands" ? filteredCommands : filteredApps
  readonly property int currentCount: activeMode === "calc" ? (calcResult.ok ? 1 : 0) : currentList.length

  readonly property int targetCardHeight: {
    var chrome = Style.space(14) + Style.space(10) + Style.space(46) + Style.space(8) + Style.space(20) + Style.space(8)
    if (activeMode === "calc") {
      return Math.min(maxCardHeight, chrome + Style.space(160))
    }
    var count = currentList.length
    if (count === 0) {
      return Math.min(maxCardHeight, chrome + Style.space(114))
    }
    var rows = Math.min(count, 6)
    return Math.min(maxCardHeight, chrome + rows * rowHeight + Math.max(0, rows - 1) * Style.space(3) + Style.space(4))
  }

  // Typing ">wallpaper", ">theme", ">emoji", or ">power" hands off after a short debounce.
  readonly property string deckHandoffMode: {
    var m = trimmedQuery.toLowerCase().match(/^>\s*(wallpaper|theme|emoji|power)$/)
    return m ? m[1] : ""
  }

  Timer {
    id: deckHandoffTimer
    interval: 150
    repeat: false
    running: root.opened && root.deckHandoffMode !== ""
    onTriggered: {
      if (!root.opened || root.deckHandoffMode === "") return
      var mode = root.deckHandoffMode
      root.dismiss()
      if (mode === "power") Util.execArgv(root.sessionDrawerArgv)
      else Util.execArgv(root.deckModeArgv(mode))
    }
  }

  onQueryTextChanged: {
    selectedIndex = 0
    if (resultsList.count > 0) resultsList.positionViewAtBeginning()
  }

  onCurrentCountChanged: {
    if (currentCount <= 0) selectedIndex = 0
    else if (selectedIndex >= currentCount) selectedIndex = currentCount - 1
  }

  // ------------------------------------------------------------- Lifecycle
  function open(payloadJson) {
    var initialQuery = ""
    if (payloadJson) {
      try {
        var parsed = JSON.parse(String(payloadJson))
        if (parsed && typeof parsed.query === "string") {
          initialQuery = parsed.query.slice(0, 120)
        }
      } catch (e) {}
    }
    root.queryText = initialQuery
    searchInput.text = initialQuery
    root.selectedIndex = 0
    root.opened = true
    if (!appScanProc.running) appScanProc.running = true
    Qt.callLater(function() {
      searchInput.forceActiveFocus()
      searchInput.cursorPosition = searchInput.text.length
    })
  }

  function close() {
    root.opened = false
  }

  function dismiss() {
    root.opened = false
    if (root.shell && typeof root.shell.hide === "function")
      root.shell.hide((root.manifest && root.manifest.id) || "caelestia.launcher")
  }

  function toggle() {
    if (root.opened) root.dismiss()
    else root.open("{}")
  }

  // --------------------------------------------------------------- Actions
  function moveSelection(delta) {
    if (activeMode === "calc") return
    var n = currentList.length
    if (n <= 0) return
    var next = (selectedIndex + delta) % n
    if (next < 0) next += n
    selectedIndex = next
    resultsList.positionViewAtIndex(selectedIndex, ListView.Contain)
  }

  function setModePrefix(prefix) {
    if (queryText.indexOf(prefix) === 0) {
      searchInput.text = ""
    } else {
      searchInput.text = prefix
    }
    searchInput.forceActiveFocus()
    searchInput.cursorPosition = searchInput.text.length
  }

  function resolveAppIcon(iconName) {
    var name = String(iconName || "").trim()
    if (!name) return ""
    if (name.indexOf("file://") === 0 || name.indexOf("image://") === 0) return name
    if (name.charAt(0) === "/") return Util.fileUrl(name)
    return Quickshell.iconPath(name, true)
  }

  function launchApp(app) {
    if (!app) return
    root.dismiss()
    if (app.terminal && app.execArgs && app.execArgs.length > 0) {
      Util.execArgv(["uwsm-app", "--", "foot", "-e"].concat(app.execArgs))
      return
    }
    var desktopId = String(app.desktopId || "").trim()
    if (desktopId) {
      Util.execArgv(["uwsm-app", "--", "gtk-launch", desktopId + ".desktop"])
    }
  }

  function executeCommand(cmd) {
    if (!cmd || !cmd.argv || cmd.argv.length === 0) return
    root.dismiss()
    Util.execArgv(cmd.argv)
  }

  function copyCalcResult() {
    if (!calcResult || !calcResult.ok || !calcResult.raw) return
    var rawValue = String(calcResult.raw)
    root.dismiss()
    Util.execArgv(["wl-copy", "--", rawValue])
    Util.execArgv(["omarchy-notification-send", "-t", "2200", strings.t("calc.copiedTitle"), rawValue])
  }

  function activateCurrent() {
    if (activeMode === "calc") {
      if (calcResult.ok) copyCalcResult()
      return
    }
    if (selectedIndex < 0 || selectedIndex >= currentList.length) return
    var item = currentList[selectedIndex]
    if (activeMode === "commands") executeCommand(item)
    else launchApp(item)
  }

  // ------------------------------------------------------- One-shot Scanner
  Process {
    id: appScanProc
    command: ["python3", root.pluginDir + "/scan_apps.py"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          var parsed = JSON.parse(text || "[]")
          if (Array.isArray(parsed)) root.allApps = parsed
        } catch (e) {}
      }
    }
  }

  // ------------------------------------------------------------- Overlay UI
  OverlayWindow {
    id: panel
    shown: root.opened || launcherDrawer.slideProgress > 0.001
    shownKeyboardFocus: root.opened ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.namespace: "caelestia-launcher"

    // Transparent click-outside catcher keeps desktop & bezel 100% crisp
    MouseArea {
      anchors.fill: parent
      enabled: root.opened
      onClicked: root.dismiss()
    }

    // Seamless Bottom-Docked Caelestia Drawer with Concave Bevels
    Item {
      id: launcherClip
      readonly property real yPad: 1
      readonly property real earR: root.bevelEarRadius
      readonly property real bodyR: root.bevelBodyRadius
      readonly property real bodyW: root.cardWidth
      readonly property real bodyH: root.targetCardHeight
      readonly property real totalW: bodyW + earR * 2

      anchors.horizontalCenter: parent.horizontalCenter
      anchors.horizontalCenterOffset: Math.round((root.leftReserve - root.rightReserve) / 2)
      anchors.bottom: parent.bottom
      anchors.bottomMargin: Math.max(0, root.bottomEdgeInset - root.bottomBridge)
      width: totalW
      height: yPad + bodyH + root.bottomBridge
      clip: false
      visible: launcherDrawer.slideProgress > 0.001

      Behavior on height {
        enabled: root.opened
        NumberAnimation {
          duration: Style.duration(280)
          easing.type: Easing.Bezier
          easing.bezierCurve: [0.22, 0.90, 0.28, 1.0, 1.0, 1.0]
        }
      }

      Item {
        id: launcherDrawer
        width: launcherClip.width
        height: launcherClip.height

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

        // Keep concave ears pinned flush to the bottom bezel throughout the
        // entire pop-up and pop-down animation, morphing smoothly from a wide
        // liquid S-wave when almost closed to exact quarter-circle fillets open.
        Shape {
          id: launcherShape
          anchors.fill: parent
          antialiasing: true
          preferredRendererType: Shape.CurveRenderer

          readonly property real animBodyH: Math.max(0, launcherClip.height - launcherClip.yPad - root.bottomBridge)
          readonly property real visH: Math.max(0, launcherDrawer.slideProgress * animBodyH)
          readonly property real yEdge: launcherClip.height - root.bottomBridge
          readonly property real yTop: yEdge - visH
          readonly property real yBottom: yEdge + root.bottomBridge
          readonly property real xLeft: launcherClip.earR
          readonly property real xRight: launcherClip.earR + launcherClip.bodyW

          readonly property real maxE: launcherClip.earR
          readonly property real maxB: Math.min(launcherClip.bodyR, launcherClip.bodyW / 2)
          readonly property real s: Math.min(1.0, Math.max(0.0, visH / Math.max(1.0, maxE + maxB)))
          readonly property real u: s * s * (3.0 - 2.0 * s)
          readonly property real earH: s < 1.0 ? (visH * maxE / Math.max(1.0, maxE + maxB)) : maxE
          readonly property real bodyH: s < 1.0 ? (visH * maxB / Math.max(1.0, maxE + maxB)) : maxB
          readonly property real yEarEnd: yEdge - earH
          readonly property real yBodyStart: yTop + bodyH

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

          // Seamless solid bezel-matched body + liquid bottom concave bevel ears
          ShapePath {
            fillRule: ShapePath.WindingFill
            strokeColor: "transparent"
            strokeWidth: 0
            fillColor: root.bezelFill

            Behavior on fillColor {
              ColorAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic }
            }

            startX: launcherShape.xLeft - launcherShape.maxE
            startY: launcherShape.yBottom
            PathLine { x: launcherShape.xLeft - launcherShape.maxE; y: launcherShape.yEdge }
            // Bottom-left concave fillet curving up from bottom bezel
            PathCubic {
              control1X: launcherShape.xLeft - launcherShape.eDx1
              control1Y: launcherShape.yEdge
              control2X: launcherShape.xLeft - launcherShape.eDx2
              control2Y: launcherShape.yEdge - launcherShape.eDy2
              x: launcherShape.xLeft
              y: launcherShape.yEarEnd
            }
            PathLine { x: launcherShape.xLeft; y: launcherShape.yBodyStart }
            // Top-left convex rounded corner
            PathCubic {
              control1X: launcherShape.xLeft + launcherShape.bDx1
              control1Y: launcherShape.yTop + launcherShape.bDy1
              control2X: launcherShape.xLeft + launcherShape.bDx2
              control2Y: launcherShape.yTop
              x: launcherShape.xLeft + launcherShape.maxB
              y: launcherShape.yTop
            }
            PathLine { x: launcherShape.xRight - launcherShape.maxB; y: launcherShape.yTop }
            // Top-right convex rounded corner
            PathCubic {
              control1X: launcherShape.xRight - launcherShape.bDx2
              control1Y: launcherShape.yTop
              control2X: launcherShape.xRight - launcherShape.bDx1
              control2Y: launcherShape.yTop + launcherShape.bDy1
              x: launcherShape.xRight
              y: launcherShape.yBodyStart
            }
            PathLine { x: launcherShape.xRight; y: launcherShape.yEarEnd }
            // Bottom-right concave fillet curving back into bottom bezel
            PathCubic {
              control1X: launcherShape.xRight + launcherShape.eDx2
              control1Y: launcherShape.yEdge - launcherShape.eDy2
              control2X: launcherShape.xRight + launcherShape.eDx1
              control2Y: launcherShape.yEdge
              x: launcherShape.xRight + launcherShape.maxE
              y: launcherShape.yEdge
            }
            PathLine { x: launcherShape.xRight + launcherShape.maxE; y: launcherShape.yBottom }
            PathLine { x: launcherShape.xLeft - launcherShape.maxE; y: launcherShape.yBottom }
          }

          // Continuous 2px dynamic wallpaper-colored outline matching caelestia.frame
          ShapePath {
            id: launcherHairlinePath
            fillColor: "transparent"
            strokeColor: root.bezelHairline
            strokeWidth: launcherShape.visH > 0.5 ? 2 : 0

            Behavior on strokeColor {
              ColorAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic }
            }

            startX: launcherShape.xLeft - launcherShape.maxE
            startY: launcherShape.yEdge - 0.5
            PathCubic {
              control1X: launcherShape.xLeft - launcherShape.eDx1
              control1Y: launcherShape.yEdge - 0.5
              control2X: launcherShape.xLeft - launcherShape.eDx2 - launcherShape.hairNx
              control2Y: launcherShape.yEdge - launcherShape.eDy2 - launcherShape.hairNyMid
              x: launcherShape.xLeft - launcherShape.hairNx
              y: launcherShape.yEarEnd - launcherShape.hairNyMid
            }
            PathLine { x: launcherShape.xLeft - launcherShape.hairNx; y: launcherShape.yBodyStart - launcherShape.hairNyMid }
            PathCubic {
              control1X: launcherShape.xLeft + launcherShape.bDx1 - launcherShape.hairNx
              control1Y: launcherShape.yTop + launcherShape.bDy1 - launcherShape.hairNyMid
              control2X: launcherShape.xLeft + launcherShape.bDx2
              control2Y: launcherShape.yTop - 0.5
              x: launcherShape.xLeft + launcherShape.maxB
              y: launcherShape.yTop - 0.5
            }
            PathLine { x: launcherShape.xRight - launcherShape.maxB; y: launcherShape.yTop - 0.5 }
            PathCubic {
              control1X: launcherShape.xRight - launcherShape.bDx2
              control1Y: launcherShape.yTop - 0.5
              control2X: launcherShape.xRight - launcherShape.bDx1 + launcherShape.hairNx
              control2Y: launcherShape.yTop + launcherShape.bDy1 - launcherShape.hairNyMid
              x: launcherShape.xRight + launcherShape.hairNx
              y: launcherShape.yBodyStart - launcherShape.hairNyMid
            }
            PathLine { x: launcherShape.xRight + launcherShape.hairNx; y: launcherShape.yEarEnd - launcherShape.hairNyMid }
            PathCubic {
              control1X: launcherShape.xRight + launcherShape.eDx2 + launcherShape.hairNx
              control1Y: launcherShape.yEdge - launcherShape.eDy2 - launcherShape.hairNyMid
              control2X: launcherShape.xRight + launcherShape.eDx1
              control2Y: launcherShape.yEdge - 0.5
              x: launcherShape.xRight + launcherShape.maxE
              y: launcherShape.yEdge - 0.5
            }
          }
        }

        // Clip interior content to the visible rising drawer body so it glides
        // smoothly out of the bottom bezel while concave ears stay glued.
        Item {
          id: launcherContentClip
          x: launcherClip.earR
          y: launcherShape.yTop
          width: launcherClip.bodyW
          height: launcherShape.visH
          clip: true

        // Prevent outside click dismiss when clicking inside the drawer body
        MouseArea {
          anchors.fill: parent
          onClicked: searchInput.forceActiveFocus()
        }

        // Caelestia Bottom-Anchored Interior: Results on top -> subtle hints -> Search Pill at bottom
        Item {
          id: contentFrame
          x: Style.space(14)
          y: Style.space(14)
          width: launcherClip.bodyW - Style.space(28)
          height: Math.max(0, launcherShape.animBodyH - Style.space(24))

          // ============================================================
          // BODY AREA (Apps List / Commands List / Instant Calculator)
          // ============================================================
          Item {
            id: bodyArea
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: footerBar.top
            anchors.bottomMargin: Style.space(6)

            // ---------------- MODE 1 & 3: Apps / Commands List ----------------
            ListView {
              id: resultsList
              anchors.fill: parent
              visible: root.activeMode !== "calc" && root.currentList.length > 0
              clip: true
              spacing: Style.space(3)
              boundsBehavior: Flickable.StopAtBounds
              model: root.activeMode === "calc" ? [] : root.currentList
              currentIndex: root.selectedIndex

              delegate: Rectangle {
                id: rowCard
                required property var modelData
                required property int index

                readonly property bool isSelected: index === root.selectedIndex
                readonly property bool isCommand: root.activeMode === "commands"
                readonly property string resolvedIcon: isCommand ? "" : root.resolveAppIcon(modelData.icon)

                width: resultsList.width
                height: root.rowHeight
                radius: root.cardRadius
                color: isSelected
                  ? root.cardSurfaceHigh
                  : (rowMouse.containsMouse ? root.cardSurface : "transparent")
                border.width: 1
                border.color: isSelected ? Util.alpha(root.accent, 0.32) : "transparent"

                Behavior on color { ColorAnimation { duration: Style.duration(90) } }

                // Leading App / Command Icon
                Rectangle {
                  id: iconWell
                  width: Style.space(32)
                  height: Style.space(32)
                  radius: root.pillRadius
                  anchors.left: parent.left
                  anchors.leftMargin: Style.space(8)
                  anchors.verticalCenter: parent.verticalCenter
                  color: rowCard.isSelected ? Util.alpha(root.accent, 0.20) : root.cardSurface

                  SizedImage {
                    id: appIconImg
                    anchors.fill: parent
                    anchors.margins: Style.space(4)
                    visible: !rowCard.isCommand && rowCard.resolvedIcon !== "" && status !== Image.Error
                    url: rowCard.resolvedIcon
                    crop: false
                  }

                  PlainText {
                    anchors.centerIn: parent
                    visible: rowCard.isCommand || rowCard.resolvedIcon === "" || appIconImg.status === Image.Error
                    text: rowCard.isCommand
                      ? String(rowCard.modelData.icon || "󰘳")
                      : (rowCard.modelData.terminal ? "󰆍" : "󰣆")
                    color: rowCard.isSelected ? root.accent : root.fgPrimary
                    font.pixelSize: Style.font.icon
                  }
                }

                // Trailing Badge + Enter Indicator
                Row {
                  id: trailingMeta
                  anchors.right: parent.right
                  anchors.rightMargin: Style.space(10)
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: Style.space(8)

                  Rectangle {
                    visible: rowCard.isCommand || !!rowCard.modelData.terminal
                    height: Style.space(20)
                    width: badgeTxt.implicitWidth + Style.space(12)
                    radius: height / 2
                    anchors.verticalCenter: parent.verticalCenter
                    color: rowCard.isSelected ? Util.alpha(root.accent, 0.24) : root.cardSurface

                    PlainText {
                      id: badgeTxt
                      anchors.centerIn: parent
                      text: rowCard.isCommand ? strings.t("badge.command") : strings.t("badge.terminal")
                      color: rowCard.isSelected ? root.accent : root.fgMuted
                      font.pixelSize: Style.font.caption
                      font.bold: true
                    }
                  }

                  PlainText {
                    visible: rowCard.isSelected
                    anchors.verticalCenter: parent.verticalCenter
                    text: "󰌑"
                    color: root.accent
                    font.pixelSize: Style.font.icon
                  }
                }

                // Title & Subtitle
                Column {
                  anchors.left: iconWell.right
                  anchors.leftMargin: Style.space(10)
                  anchors.right: trailingMeta.left
                  anchors.rightMargin: Style.space(10)
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: Style.space(1)

                  PlainText {
                    width: parent.width
                    text: rowCard.isCommand ? String(rowCard.modelData.title || "") : String(rowCard.modelData.name || "")
                    color: root.fgPrimary
                    font.pixelSize: Style.font.subtitle
                    font.bold: rowCard.isSelected
                    elide: Text.ElideRight
                  }

                  PlainText {
                    width: parent.width
                    readonly property string sub: rowCard.isCommand
                      ? String(rowCard.modelData.subtitle || "")
                      : String(rowCard.modelData.genericName || rowCard.modelData.comment || rowCard.modelData.desktopId || "")
                    visible: sub.length > 0
                    text: sub
                    color: root.fgMuted
                    font.pixelSize: Style.font.bodySmall
                    elide: Text.ElideRight
                  }
                }

                MouseArea {
                  id: rowMouse
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onEntered: root.selectedIndex = rowCard.index
                  onClicked: {
                    root.selectedIndex = rowCard.index
                    root.activateCurrent()
                  }
                }
              }
            }

            // ---------------- Empty State (Apps / Commands) ----------------
            Rectangle {
              anchors.fill: parent
              visible: root.activeMode !== "calc" && root.currentList.length === 0
              radius: root.cardRadius
              color: root.cardSurface
              border.width: 1
              border.color: root.outlineSubtle

              Column {
                anchors.centerIn: parent
                width: parent.width - Style.space(32)
                spacing: Style.space(4)

                PlainText {
                  anchors.horizontalCenter: parent.horizontalCenter
                  text: root.activeMode === "commands" ? "󰘳" : "󰍉"
                  color: root.fgMuted
                  font.pixelSize: Style.font.display
                }

                PlainText {
                  anchors.horizontalCenter: parent.horizontalCenter
                  text: root.activeMode === "commands" ? strings.t("empty.commandsTitle") : strings.t("empty.appsTitle")
                  color: root.fgPrimary
                  font.pixelSize: Style.font.title
                  font.bold: true
                }

                PlainText {
                  anchors.horizontalCenter: parent.horizontalCenter
                  width: parent.width
                  horizontalAlignment: Text.AlignHCenter
                  text: root.activeMode === "commands" ? strings.t("empty.commandsSubtitle") : strings.t("empty.appsSubtitle")
                  color: root.fgMuted
                  font.pixelSize: Style.font.bodySmall
                  wrapMode: Text.WordWrap
                }
              }
            }

            // ---------------- MODE 2: Instant Calculator Hero Card ----------------
            Rectangle {
              id: calcHero
              anchors.fill: parent
              visible: root.activeMode === "calc"
              radius: root.cardRadius
              color: root.calcResult.ok ? root.cardSurfaceHigh : root.cardSurface
              border.width: 1
              border.color: root.calcResult.ok ? Util.alpha(root.accent, 0.42) : root.outlineSubtle

              Behavior on color { ColorAnimation { duration: Style.duration(140) } }

              // Valid Result State
              Item {
                anchors.fill: parent
                anchors.margins: Style.space(16)
                visible: root.calcResult.ok

                // Top row: badge + expression echo
                Row {
                  id: calcTopRow
                  anchors.top: parent.top
                  anchors.left: parent.left
                  anchors.right: parent.right
                  spacing: Style.space(8)

                  Rectangle {
                    height: Style.space(22)
                    width: calcBadgeLabel.implicitWidth + Style.space(14)
                    radius: height / 2
                    color: root.accentSoft

                    PlainText {
                      id: calcBadgeLabel
                      anchors.centerIn: parent
                      text: strings.t("calc.badge")
                      color: root.accent
                      font.pixelSize: Style.font.caption
                      font.bold: true
                    }
                  }

                  PlainText {
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.max(40, parent.width - calcBadgeLabel.implicitWidth - Style.space(24))
                    text: root.calcExpression + " ="
                    color: root.fgMuted
                    font.pixelSize: Style.font.body
                    elide: Text.ElideLeft
                  }
                }

                // Center Hero Number
                PlainText {
                  anchors.left: parent.left
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  anchors.verticalCenterOffset: Style.space(2)
                  text: root.calcResult.ok ? Commons.I18n.formatNumber(root.calcResult.value) : ""
                  color: root.fgPrimary
                  font.pixelSize: Math.round(Style.font.displayLarge * 1.25)
                  font.bold: true
                  elide: Text.ElideRight
                }

                // Bottom row: Raw value + Copy CTA Pill
                Item {
                  anchors.left: parent.left
                  anchors.right: parent.right
                  anchors.bottom: parent.bottom
                  height: Style.space(30)

                  PlainText {
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.right: copyPill.left
                    anchors.rightMargin: Style.space(10)
                    text: strings.t("calc.rawLabel").arg(root.calcResult.raw)
                    color: root.fgMuted
                    font.pixelSize: Style.font.bodySmall
                    elide: Text.ElideRight
                  }

                  Rectangle {
                    id: copyPill
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    height: Style.space(30)
                    width: copyPillRow.implicitWidth + Style.space(20)
                    radius: height / 2
                    color: copyArea.containsMouse ? Util.alpha(root.accent, 0.9) : root.accent

                    Row {
                      id: copyPillRow
                      anchors.centerIn: parent
                      spacing: Style.space(6)

                      PlainText {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "󰆏"
                        color: root.onAccent
                        font.pixelSize: Style.font.iconSmall
                      }

                      PlainText {
                        anchors.verticalCenter: parent.verticalCenter
                        text: strings.t("calc.copyHint")
                        color: root.onAccent
                        font.pixelSize: Style.font.bodySmall
                        font.bold: true
                      }
                    }

                    MouseArea {
                      id: copyArea
                      anchors.fill: parent
                      hoverEnabled: true
                      cursorShape: Qt.PointingHandCursor
                      onClicked: root.copyCalcResult()
                    }
                  }
                }
              }

              // Empty / Typing Helper State
              Column {
                anchors.centerIn: parent
                width: parent.width - Style.space(32)
                visible: !root.calcResult.ok
                spacing: Style.space(8)

                PlainText {
                  anchors.horizontalCenter: parent.horizontalCenter
                  text: root.calcResult.empty ? strings.t("calc.emptyTitle") : strings.t("calc.invalidTitle")
                  color: root.fgPrimary
                  font.pixelSize: Style.font.title
                  font.bold: true
                }

                PlainText {
                  anchors.horizontalCenter: parent.horizontalCenter
                  width: parent.width
                  horizontalAlignment: Text.AlignHCenter
                  text: root.calcResult.empty ? strings.t("calc.emptySubtitle") : strings.t("calc.invalidSubtitle")
                  color: root.fgMuted
                  font.pixelSize: Style.font.bodySmall
                  wrapMode: Text.WordWrap
                }

                // Clickable Example Chips
                Row {
                  anchors.horizontalCenter: parent.horizontalCenter
                  visible: root.calcResult.empty
                  spacing: Style.space(6)

                  Repeater {
                    model: [
                      strings.t("calc.example1"),
                      strings.t("calc.example2"),
                      strings.t("calc.example3")
                    ]

                    delegate: Rectangle {
                      required property string modelData
                      height: Style.space(26)
                      width: exTxt.implicitWidth + Style.space(16)
                      radius: height / 2
                      color: exMouse.containsMouse ? root.accentSoftHover : root.accentSoft

                      PlainText {
                        id: exTxt
                        anchors.centerIn: parent
                        text: modelData
                        color: root.accent
                        font.pixelSize: Style.font.caption
                        font.bold: true
                      }

                      MouseArea {
                        id: exMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                          searchInput.text = modelData
                          searchInput.forceActiveFocus()
                          searchInput.cursorPosition = searchInput.text.length
                        }
                      }
                    }
                  }
                }
              }
            }
          }

          // ============================================================
          // COMPACT STATUS & KEYBOARD HINTS STRIP
          // ============================================================
          Item {
            id: footerBar
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: searchPill.top
            anchors.bottomMargin: Style.space(8)
            height: Style.space(20)

            PlainText {
              anchors.left: parent.left
              anchors.leftMargin: Style.space(4)
              anchors.verticalCenter: parent.verticalCenter
              text: {
                if (root.activeMode === "calc") return strings.t("mode.calc")
                if (root.activeMode === "commands")
                  return strings.tn("count.commands", root.filteredCommands.length).arg(Commons.I18n.formatNumber(root.filteredCommands.length))
                return strings.tn("count.apps", root.filteredApps.length).arg(Commons.I18n.formatNumber(root.filteredApps.length))
              }
              color: root.fgMuted
              font.pixelSize: Style.font.caption
            }

            Row {
              anchors.right: parent.right
              anchors.rightMargin: Style.space(4)
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.space(12)

              PlainText {
                visible: root.activeMode !== "calc"
                text: "↑↓ " + strings.t("footer.navigate")
                color: root.fgMuted
                font.pixelSize: Style.font.caption
              }

              PlainText {
                text: "↵ " + (root.activeMode === "calc"
                  ? strings.t("footer.copy")
                  : (root.activeMode === "commands" ? strings.t("footer.run") : strings.t("footer.launch")))
                color: root.accent
                font.pixelSize: Style.font.caption
                font.bold: true
              }

              PlainText {
                text: "Esc " + strings.t("footer.close")
                color: root.fgMuted
                font.pixelSize: Style.font.caption
              }
            }
          }

          // ============================================================
          // BOTTOM SEARCH PILL (Anchored to bottom edge like Caelestia)
          // ============================================================
          Rectangle {
            id: searchPill
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: Style.space(46)
            radius: height / 2
            color: root.cardSurface
            border.width: 1
            border.color: searchInput.activeFocus ? Util.alpha(root.accent, 0.50) : root.outlineSubtle

            Behavior on border.color { ColorAnimation { duration: Style.duration(120) } }

            // Dynamic Mode Icon Badge
            Rectangle {
              id: modeBadge
              width: Style.space(32)
              height: Style.space(32)
              radius: width / 2
              anchors.left: parent.left
              anchors.leftMargin: Style.space(7)
              anchors.verticalCenter: parent.verticalCenter
              color: root.activeMode === "apps" ? root.accentSoft : root.accent

              Behavior on color { ColorAnimation { duration: Style.duration(120) } }

              PlainText {
                anchors.centerIn: parent
                text: root.modeIcon
                color: root.activeMode === "apps" ? root.accent : root.onAccent
                font.pixelSize: Style.font.icon
              }
            }

            // Right Controls: Clear button + Mode Hint Pills
            Row {
              id: searchRightControls
              anchors.right: parent.right
              anchors.rightMargin: Style.space(8)
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.space(6)

              // Clear button
              Rectangle {
                visible: root.queryText.length > 0
                width: Style.space(24)
                height: Style.space(24)
                radius: width / 2
                anchors.verticalCenter: parent.verticalCenter
                color: clearArea.containsMouse ? root.cardSurfaceHigh : "transparent"

                PlainText {
                  anchors.centerIn: parent
                  text: "󰅖"
                  color: clearArea.containsMouse ? root.fgPrimary : root.fgMuted
                  font.pixelSize: Style.font.iconSmall
                }

                MouseArea {
                  id: clearArea
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: {
                    searchInput.text = ""
                    searchInput.forceActiveFocus()
                  }
                }
              }

              // "= calc" pill
              Rectangle {
                height: Style.space(24)
                width: calcHintText.implicitWidth + Style.space(12)
                radius: height / 2
                anchors.verticalCenter: parent.verticalCenter
                color: root.activeMode === "calc"
                  ? root.accent
                  : (calcHintArea.containsMouse ? root.accentSoftHover : root.accentSoft)

                Behavior on color { ColorAnimation { duration: Style.duration(110) } }

                PlainText {
                  id: calcHintText
                  anchors.centerIn: parent
                  text: strings.t("hint.calc")
                  color: root.activeMode === "calc" ? root.onAccent : root.accent
                  font.pixelSize: Style.font.caption
                  font.bold: true
                }

                MouseArea {
                  id: calcHintArea
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.setModePrefix("= ")
                }
              }

              // "> style" pill
              Rectangle {
                height: Style.space(24)
                width: cmdHintText.implicitWidth + Style.space(12)
                radius: height / 2
                anchors.verticalCenter: parent.verticalCenter
                color: root.activeMode === "commands"
                  ? root.accent
                  : (cmdHintArea.containsMouse ? root.accentSoftHover : root.accentSoft)

                Behavior on color { ColorAnimation { duration: Style.duration(110) } }

                PlainText {
                  id: cmdHintText
                  anchors.centerIn: parent
                  text: strings.t("hint.commands")
                  color: root.activeMode === "commands" ? root.onAccent : root.accent
                  font.pixelSize: Style.font.caption
                  font.bold: true
                }

                MouseArea {
                  id: cmdHintArea
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.setModePrefix("> ")
                }
              }
            }

            // Search Input Field
            Item {
              anchors.left: modeBadge.right
              anchors.leftMargin: Style.space(10)
              anchors.right: searchRightControls.left
              anchors.rightMargin: Style.space(8)
              anchors.top: parent.top
              anchors.bottom: parent.bottom
              clip: true

              PlainText {
                anchors.verticalCenter: parent.verticalCenter
                anchors.left: parent.left
                anchors.right: parent.right
                visible: searchInput.text.length === 0
                text: strings.t("search.placeholder")
                color: root.fgMuted
                font.pixelSize: Style.font.title
                elide: Text.ElideRight
              }

              TextInput {
                id: searchInput
                anchors.fill: parent
                verticalAlignment: TextInput.AlignVCenter
                color: root.fgPrimary
                selectionColor: root.accentSoftHover
                selectedTextColor: root.fgPrimary
                font.family: Style.font.family
                font.pixelSize: Style.font.title
                selectByMouse: true
                maximumLength: 200
                focus: true

                onTextChanged: root.queryText = text

                Keys.onPressed: function(event) {
                  if (event.key === Qt.Key_Escape) {
                    root.dismiss()
                    event.accepted = true
                  } else if (event.key === Qt.Key_Down || event.key === Qt.Key_Tab || (event.key === Qt.Key_J && (event.modifiers & Qt.ControlModifier))) {
                    root.moveSelection(1)
                    event.accepted = true
                  } else if (event.key === Qt.Key_Up || event.key === Qt.Key_Backtab || (event.key === Qt.Key_K && (event.modifiers & Qt.ControlModifier))) {
                    root.moveSelection(-1)
                    event.accepted = true
                  } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                    root.activateCurrent()
                    event.accepted = true
                  } else if (event.key === Qt.Key_U && (event.modifiers & Qt.ControlModifier)) {
                    searchInput.text = ""
                    event.accepted = true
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
}
