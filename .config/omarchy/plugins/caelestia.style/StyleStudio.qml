import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui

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
  readonly property string defaultBgPath: home + "/.local/state/omarchy/current/background"

  property bool opened: false
  property bool applying: false

  // Live probed state (refreshed on open and on live theme/shell changes while open)
  property string activeThemeSlug: ""
  property string activeThemeName: "Omarchy"
  property string wallpaperPath: ""
  property string wallpaperName: ""
  property string activeScheme: "tonal-spot"
  property string barPosition: "top"
  property string barBackground: "glassy"
  property bool frameEnabled: false
  property bool ambientClockEnabled: false
  property bool animationsEnabled: true

  readonly property url wallpaperUrl: {
    var target = wallpaperPath !== "" ? wallpaperPath : defaultBgPath
    return target ? Util.fileUrl(target) : ""
  }

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  // ----------------------------------------------------------------- Theme
  // Cohesive Material 3 tonal tokens derived live from Commons.Color
  readonly property bool isLightTheme: {
    var bg = Commons.Color.background
    return (0.2126 * bg.r + 0.7152 * bg.g + 0.0722 * bg.b) > 0.5
  }
  readonly property string currentMode: isLightTheme ? "light" : "dark"
  readonly property color bgBase: Commons.Color.background
  readonly property color fgPrimary: Commons.Color.foreground
  readonly property color fgMuted: Util.alpha(Commons.Color.foreground, isLightTheme ? 0.62 : 0.66)
  readonly property color accent: Commons.Color.accent
  readonly property color scrimColor: Util.alpha(isLightTheme ? "#000000" : Commons.Color.background, isLightTheme ? 0.28 : 0.50)

  readonly property color shellSurface: Util.alpha(Commons.Color.menu.background, barBackground === "glassy" ? 0.68 : (isLightTheme ? 0.96 : 0.95))
  readonly property color cardSurface: barBackground === "glassy"
    ? Util.alpha(accent, 0.10)
    : Qt.tint(bgBase, Util.alpha(accent, isLightTheme ? 0.06 : 0.07))
  readonly property color cardSurfaceHigh: barBackground === "glassy"
    ? Util.alpha(accent, 0.18)
    : Qt.tint(bgBase, Util.alpha(accent, isLightTheme ? 0.12 : 0.14))
  readonly property color accentSoft: Util.alpha(accent, isLightTheme ? 0.18 : 0.17)
  readonly property color accentSoftHover: Util.alpha(accent, isLightTheme ? 0.28 : 0.26)
  readonly property color outlineSubtle: Util.alpha(fgPrimary, isLightTheme ? 0.12 : 0.10)
  readonly property color trackOff: Util.alpha(fgPrimary, isLightTheme ? 0.16 : 0.15)
  readonly property color onAccent: {
    var a = Commons.Color.accent
    var lum = 0.2126 * a.r + 0.7152 * a.g + 0.0722 * a.b
    return lum > 0.48 ? "#14100d" : "#f8f4f0"
  }

  readonly property int outerRadius: Math.max(16, Style.cornerRadius + 6)
  readonly property int cardRadius: Math.max(12, Style.cornerRadius + 2)
  readonly property int pillRadius: Math.max(10, Style.cornerRadius)

  // Clamped cleanly to 1200x675 logical screens
  readonly property int cardWidth: Math.min(Math.round(Style.space(700)), Math.max(480, panel.width - Style.gapsOut * 4))
  readonly property int cardHeight: Math.min(Math.round(Style.space(490)), Math.max(380, panel.height - Style.gapsOut * 4))

  // ------------------------------------------------------------- Catalogs
  readonly property var schemeItems: [
    { slug: "tonal-spot",  label: strings.t("scheme.tonalSpot") },
    { slug: "expressive",  label: strings.t("scheme.expressive") },
    { slug: "vibrant",     label: strings.t("scheme.vibrant") },
    { slug: "fidelity",    label: strings.t("scheme.fidelity") },
    { slug: "fruit-salad", label: strings.t("scheme.fruitSalad") },
    { slug: "rainbow",     label: strings.t("scheme.rainbow") },
    { slug: "neutral",     label: strings.t("scheme.neutral") },
    { slug: "monochrome",  label: strings.t("scheme.monochrome") }
  ]

  readonly property var barPosItems: [
    { value: "top",    label: strings.t("bar.posTop") },
    { value: "left",   label: strings.t("bar.posLeft") },
    { value: "bottom", label: strings.t("bar.posBottom") },
    { value: "right",  label: strings.t("bar.posRight") }
  ]

  readonly property var barStyleItems: [
    { value: "glassy", label: strings.t("bar.bgGlassy") },
    { value: "opaque", label: strings.t("bar.bgOpaque") },
    { value: "none",   label: strings.t("bar.bgNone") }
  ]

  readonly property var stockThemeItems: [
    { slug: "caelestia-dynamic", label: strings.t("themes.caelestia"),  swatch: root.accent },
    { slug: "catppuccin",        label: strings.t("themes.catppuccin"), swatch: "#cba6f7" },
    { slug: "nord",              label: strings.t("themes.nord"),       swatch: "#88c0d0" },
    { slug: "tokyo-night",       label: strings.t("themes.tokyoNight"), swatch: "#7aa2f7" }
  ]

  // ------------------------------------------------------------- Lifecycle
  function open(payloadJson) {
    root.opened = true
    root.applying = false
    root.probeState()
    Qt.callLater(function() { keyCatcher.forceActiveFocus() })
  }

  function close() {
    root.opened = false
    root.applying = false
  }

  function dismiss() {
    root.opened = false
    root.applying = false
    if (root.shell && typeof root.shell.hide === "function")
      root.shell.hide((root.manifest && root.manifest.id) || "caelestia.style")
  }

  function toggle() {
    if (root.opened) root.dismiss()
    else root.open("{}")
  }

  function probeState() {
    if (!root.opened) return
    if (!stateProc.running) stateProc.running = true
  }

  function markApplying() {
    root.applying = true
    applyResetTimer.restart()
  }

  // --------------------------------------------------------------- Actions
  function pickWallpaper() {
    root.dismiss()
    Util.execArgv([root.materialScript, "--mode", root.currentMode, "--type", root.activeScheme])
  }

  function shuffleWallpaper() {
    markApplying()
    Util.execArgv([root.materialScript, "--random", "--mode", root.currentMode, "--type", root.activeScheme])
  }

  function applyMode(mode) {
    markApplying()
    Util.execArgv([root.materialScript, "--current", "--mode", mode, "--type", root.activeScheme])
  }

  function applyScheme(slug) {
    root.activeScheme = slug
    markApplying()
    Util.execArgv([root.materialScript, "--current", "--mode", root.currentMode, "--type", slug])
  }

  function applyBarPosition(pos) {
    root.barPosition = pos
    Util.execArgv(["omarchy", "bar", "position", pos])
  }

  function applyBarBackground(bg) {
    root.barBackground = bg
    Util.execArgv(["omarchy", "bar", "background", bg])
  }

  function toggleFrame() {
    var next = !root.frameEnabled
    root.frameEnabled = next
    Util.execArgv(["omarchy", "plugin", next ? "enable" : "disable", "caelestia.frame"])
  }

  function toggleAmbientClock() {
    var next = !root.ambientClockEnabled
    root.ambientClockEnabled = next
    Util.execArgv(["omarchy", "plugin", next ? "enable" : "disable", "caelestia.ambient-clock"])
  }

  function toggleAnimations() {
    root.animationsEnabled = !root.animationsEnabled
    Util.execArgv(["omarchy", "toggle", "animations"])
  }

  function applyStockTheme(slug) {
    root.activeThemeSlug = slug
    markApplying()
    Util.execArgv(["omarchy", "theme", "set", slug])
  }

  // -------------------------------------------------- Live Watchers (Open Only)
  // Strictly inactive when closed (zero idle CPU / zero background watches)
  FileView {
    id: themeGenWatcher
    path: root.home + "/.local/state/omarchy/current/theme.generation"
    watchChanges: root.opened
    printErrors: false
    onFileChanged: {
      if (root.opened) {
        root.applying = false
        applyResetTimer.stop()
        root.probeState()
      }
    }
  }

  FileView {
    id: shellCfgWatcher
    path: root.home + "/.config/omarchy/shell.json"
    watchChanges: root.opened
    printErrors: false
    onFileChanged: {
      if (root.opened) root.probeState()
    }
  }

  Timer {
    id: applyResetTimer
    interval: 4500
    repeat: false
    onTriggered: {
      root.applying = false
      if (root.opened) root.probeState()
    }
  }

  Process {
    id: stateProc
    command: ["python3", root.pluginDir + "/probe_state.py"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var data = null
        try {
          data = JSON.parse(text || "{}")
        } catch (e) {
          return
        }
        if (!data || typeof data !== "object") return
        if (typeof data.themeSlug === "string") root.activeThemeSlug = data.themeSlug
        if (typeof data.themeName === "string" && data.themeName) root.activeThemeName = data.themeName
        if (typeof data.wallpaperPath === "string") root.wallpaperPath = data.wallpaperPath
        if (typeof data.wallpaperName === "string") root.wallpaperName = data.wallpaperName
        if (typeof data.scheme === "string" && data.scheme) root.activeScheme = data.scheme
        if (typeof data.barPosition === "string" && data.barPosition) root.barPosition = data.barPosition
        if (typeof data.barBackground === "string" && data.barBackground) root.barBackground = data.barBackground
        if (typeof data.frameEnabled === "boolean") root.frameEnabled = data.frameEnabled
        if (typeof data.ambientClockEnabled === "boolean") root.ambientClockEnabled = data.ambientClockEnabled
        if (typeof data.animationsEnabled === "boolean") root.animationsEnabled = data.animationsEnabled
      }
    }
  }

  // ------------------------------------------------------------- Overlay UI
  OverlayWindow {
    id: panel
    shown: root.opened || card.reveal > 0.01
    shownKeyboardFocus: root.opened ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    WlrLayershell.namespace: "caelestia-style"

    // Scrim backdrop
    Rectangle {
      anchors.fill: parent
      color: root.scrimColor
      opacity: card.reveal
    }

    MouseArea {
      anchors.fill: parent
      enabled: root.opened
      onClicked: root.dismiss()
    }

    // Main Material 3 Style Studio Surface
    BorderSurface {
      id: card
      width: root.cardWidth
      height: root.cardHeight
      anchors.centerIn: parent
      radius: root.outerRadius
      color: root.shellSurface
      borderSpec: Border.flat(root.outlineSubtle, 1)
      padding: Style.space(14)

      property real reveal: root.opened && panel.contentRevealed ? 1 : 0
      Behavior on reveal {
        id: revealBehavior
        NumberAnimation {
          duration: Style.duration(revealBehavior.targetValue > 0 ? 180 : 120)
          easing.type: Easing.Bezier
          easing.bezierCurve: Style.easeOut
        }
      }

      opacity: reveal
      scale: 0.96 + 0.04 * reveal
      transformOrigin: Item.Center

      // Swallow clicks inside the studio card
      MouseArea {
        anchors.fill: parent
        onClicked: {}
      }

      Item {
        id: keyCatcher
        anchors.fill: parent
        focus: true
        Keys.priority: Keys.BeforeItem
        Keys.onPressed: function(event) {
          if (event.key === Qt.Key_Escape) {
            root.dismiss()
            event.accepted = true
          }
        }
      }

      Column {
        id: studioLayout
        anchors.fill: parent
        anchors.topMargin: card.contentTopInset
        anchors.rightMargin: card.contentRightInset
        anchors.bottomMargin: card.contentBottomInset
        anchors.leftMargin: card.contentLeftInset
        spacing: Style.space(10)

        readonly property int headerHeight: Style.space(40)
        readonly property int bodyHeight: Math.max(240, height - headerHeight - spacing)

        // ============================================================
        // HEADER STRIP
        // ============================================================
        Item {
          width: parent.width
          height: studioLayout.headerHeight

          Row {
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(10)

            Rectangle {
              width: Style.space(34)
              height: Style.space(34)
              radius: width / 2
              color: root.accentSoft
              anchors.verticalCenter: parent.verticalCenter

              PlainText {
                anchors.centerIn: parent
                text: "󰏘"
                color: root.accent
                font.pixelSize: Style.font.iconLarge
              }
            }

            Column {
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.space(1)

              PlainText {
                text: strings.t("header.title")
                color: root.fgPrimary
                font.pixelSize: Style.font.heading
                font.bold: true
              }

              PlainText {
                text: strings.t("header.subtitle")
                color: root.fgMuted
                font.pixelSize: Style.font.caption
              }
            }
          }

          Row {
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(8)

            // Live applying status pill
            Rectangle {
              visible: root.applying
              height: Style.space(24)
              width: applyingLabel.implicitWidth + Style.space(16)
              radius: height / 2
              anchors.verticalCenter: parent.verticalCenter
              color: root.accentSoft

              PlainText {
                id: applyingLabel
                anchors.centerIn: parent
                text: strings.t("header.applying")
                color: root.accent
                font.pixelSize: Style.font.caption
                font.bold: true
              }
            }

            // Close button
            Rectangle {
              width: Style.space(30)
              height: Style.space(30)
              radius: width / 2
              anchors.verticalCenter: parent.verticalCenter
              color: closeMouse.pressed
                ? root.accentSoftHover
                : (closeMouse.containsMouse ? root.cardSurfaceHigh : "transparent")
              border.width: 1
              border.color: closeMouse.containsMouse ? root.outlineSubtle : "transparent"

              Behavior on color { ColorAnimation { duration: Style.duration(110) } }

              PlainText {
                anchors.centerIn: parent
                text: "󰅖"
                color: closeMouse.containsMouse ? root.fgPrimary : root.fgMuted
                font.pixelSize: Style.font.icon
              }

              MouseArea {
                id: closeMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.dismiss()
              }
            }
          }
        }

        // ============================================================
        // 2-COLUMN MATERIAL 3 BENTO BODY
        // ============================================================
        Row {
          id: bentoBody
          width: parent.width
          height: studioLayout.bodyHeight
          spacing: Style.space(10)

          readonly property int leftColWidth: Math.round((width - spacing) * 0.52)
          readonly property int rightColWidth: width - spacing - leftColWidth

          // ----------------------------------------------------------
          // LEFT COLUMN: Wallpaper Preview, Actions, Mode & 2x4 Schemes
          // ----------------------------------------------------------
          Column {
            id: leftCol
            width: bentoBody.leftColWidth
            height: parent.height
            spacing: Style.space(8)

            readonly property int actionsHeight: Style.space(34)
            readonly property int modeHeight: Style.space(32)
            readonly property int schemeCardHeight: Style.space(172)
            readonly property int previewHeight: Math.max(Style.space(116), height - actionsHeight - modeHeight - schemeCardHeight - spacing * 3)

            // 1. Live Current Wallpaper Preview Card
            BorderSurface {
              width: parent.width
              height: leftCol.previewHeight
              radius: root.cardRadius
              color: root.cardSurfaceHigh
              borderSpec: Border.flat(root.outlineSubtle, 1)

              SizedImage {
                id: wpPreview
                anchors.fill: parent
                anchors.margins: 1
                crop: true
                url: root.wallpaperUrl
              }

              PlainText {
                anchors.centerIn: parent
                visible: wpPreview.status === Image.Error || root.wallpaperUrl === ""
                text: strings.t("wallpaper.empty")
                color: root.fgMuted
                font.pixelSize: Style.font.bodySmall
              }

              // Bottom scrim for legible theme badge & wallpaper title
              Rectangle {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                height: Style.space(52)
                radius: root.cardRadius
                gradient: Gradient {
                  GradientStop { position: 0.0; color: "transparent" }
                  GradientStop { position: 1.0; color: Util.alpha("#000000", 0.72) }
                }
              }

              // Live palette swatch dots (top-right)
              Rectangle {
                anchors.top: parent.top
                anchors.right: parent.right
                anchors.margins: Style.space(8)
                height: Style.space(22)
                width: swatchRow.implicitWidth + Style.space(12)
                radius: height / 2
                color: Util.alpha(root.bgBase, 0.76)
                border.width: 1
                border.color: Util.alpha("#ffffff", 0.14)

                Row {
                  id: swatchRow
                  anchors.centerIn: parent
                  spacing: Style.space(4)

                  Repeater {
                    model: [root.bgBase, root.cardSurfaceHigh, root.accent, root.fgPrimary]
                    delegate: Rectangle {
                      required property color modelData
                      width: Style.space(10)
                      height: Style.space(10)
                      radius: width / 2
                      color: modelData
                      border.width: 1
                      border.color: Util.alpha("#ffffff", 0.25)
                    }
                  }
                }
              }

              // Active Theme Badge + Wallpaper Name (bottom-left)
              Row {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.margins: Style.space(8)
                spacing: Style.space(6)

                Rectangle {
                  height: Style.space(22)
                  width: themeBadgeText.implicitWidth + Style.space(14)
                  radius: height / 2
                  color: root.accent
                  anchors.verticalCenter: parent.verticalCenter

                  PlainText {
                    id: themeBadgeText
                    anchors.centerIn: parent
                    text: root.activeThemeName
                    color: root.onAccent
                    font.pixelSize: Style.font.caption
                    font.bold: true
                  }
                }

                PlainText {
                  anchors.verticalCenter: parent.verticalCenter
                  visible: root.wallpaperName.length > 0
                  width: Math.max(40, parent.width - themeBadgeText.implicitWidth - Style.space(26))
                  text: root.wallpaperName
                  color: "#f4f2ee"
                  font.pixelSize: Style.font.caption
                  elide: Text.ElideRight
                }
              }
            }

            // 2. Primary Tonal Buttons Row (Pick Wallpaper / Shuffle)
            Row {
              width: parent.width
              height: leftCol.actionsHeight
              spacing: Style.space(8)

              readonly property int btnWidth: Math.floor((width - spacing) / 2)

              // Pick Wallpaper (filled primary tonal CTA)
              Rectangle {
                width: parent.btnWidth
                height: parent.height
                radius: root.pillRadius
                color: pickMouse.pressed
                  ? Util.alpha(root.accent, 0.85)
                  : (pickMouse.containsMouse ? Util.alpha(root.accent, 0.92) : root.accent)

                Behavior on color { ColorAnimation { duration: Style.duration(110) } }

                Row {
                  anchors.centerIn: parent
                  spacing: Style.space(6)

                  PlainText {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "󰸉"
                    color: root.onAccent
                    font.pixelSize: Style.font.icon
                  }

                  PlainText {
                    anchors.verticalCenter: parent.verticalCenter
                    text: strings.t("wallpaper.pick")
                    color: root.onAccent
                    font.pixelSize: Style.font.bodySmall
                    font.bold: true
                  }
                }

                MouseArea {
                  id: pickMouse
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.pickWallpaper()
                }
              }

              // Shuffle (soft tonal CTA — stays open to re-skin live!)
              Rectangle {
                width: parent.width - parent.btnWidth - parent.spacing
                height: parent.height
                radius: root.pillRadius
                color: shufMouse.pressed
                  ? root.accentSoftHover
                  : (shufMouse.containsMouse ? root.accentSoftHover : root.accentSoft)
                border.width: 1
                border.color: Util.alpha(root.accent, 0.30)

                Behavior on color { ColorAnimation { duration: Style.duration(110) } }

                Row {
                  anchors.centerIn: parent
                  spacing: Style.space(6)

                  PlainText {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "󰒟"
                    color: root.accent
                    font.pixelSize: Style.font.icon
                  }

                  PlainText {
                    anchors.verticalCenter: parent.verticalCenter
                    text: strings.t("wallpaper.shuffle")
                    color: root.fgPrimary
                    font.pixelSize: Style.font.bodySmall
                    font.bold: true
                  }
                }

                MouseArea {
                  id: shufMouse
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.shuffleWallpaper()
                }
              }
            }

            // 3. Mode Segmented Chips (Dark / Light)
            Rectangle {
              width: parent.width
              height: leftCol.modeHeight
              radius: root.pillRadius
              color: root.cardSurface
              border.width: 1
              border.color: root.outlineSubtle

              Row {
                id: modeRow
                anchors.fill: parent
                anchors.margins: Style.space(3)
                spacing: Style.space(4)

                readonly property int segW: Math.floor((width - spacing) / 2)

                Repeater {
                  model: [
                    { mode: "dark",  icon: "󰖔", label: strings.t("mode.dark") },
                    { mode: "light", icon: "󰖙", label: strings.t("mode.light") }
                  ]

                  delegate: Rectangle {
                    required property var modelData
                    required property int index
                    readonly property bool selected: root.currentMode === modelData.mode

                    width: index === 0 ? modeRow.segW : (modeRow.width - modeRow.segW - modeRow.spacing)
                    height: modeRow.height
                    radius: Math.max(6, root.pillRadius - 3)
                    color: selected
                      ? root.accent
                      : (modeMouse.containsMouse ? root.cardSurfaceHigh : "transparent")

                    Behavior on color { ColorAnimation { duration: Style.duration(120) } }

                    Row {
                      anchors.centerIn: parent
                      spacing: Style.space(6)

                      PlainText {
                        anchors.verticalCenter: parent.verticalCenter
                        text: modelData.icon
                        color: selected ? root.onAccent : root.fgMuted
                        font.pixelSize: Style.font.iconSmall
                      }

                      PlainText {
                        anchors.verticalCenter: parent.verticalCenter
                        text: modelData.label
                        color: selected ? root.onAccent : root.fgPrimary
                        font.pixelSize: Style.font.bodySmall
                        font.bold: selected
                      }
                    }

                    MouseArea {
                      id: modeMouse
                      anchors.fill: parent
                      hoverEnabled: true
                      cursorShape: Qt.PointingHandCursor
                      onClicked: root.applyMode(modelData.mode)
                    }
                  }
                }
              }
            }

            // 4. Material You Scheme Chips (2x4 Grid)
            Rectangle {
              width: parent.width
              height: leftCol.schemeCardHeight
              radius: root.cardRadius
              color: root.cardSurface
              border.width: 1
              border.color: root.outlineSubtle

              Column {
                anchors.fill: parent
                anchors.margins: Style.space(10)
                spacing: Style.space(7)

                PlainText {
                  text: strings.t("scheme.section")
                  color: root.fgMuted
                  font.pixelSize: Style.font.caption
                  font.bold: true
                }

                Grid {
                  id: schemeGrid
                  width: parent.width
                  columns: 2
                  columnSpacing: Style.space(6)
                  rowSpacing: Style.space(6)

                  readonly property int chipW: Math.floor((width - columnSpacing) / 2)
                  readonly property int chipH: Style.space(28)

                  Repeater {
                    model: root.schemeItems

                    delegate: Rectangle {
                      required property var modelData
                      readonly property bool selected: root.activeThemeSlug === "caelestia-dynamic" && root.activeScheme === modelData.slug

                      width: schemeGrid.chipW
                      height: schemeGrid.chipH
                      radius: root.pillRadius
                      color: selected
                        ? root.accentSoftHover
                        : (schemeMouse.containsMouse ? root.cardSurfaceHigh : Util.alpha(root.bgBase, 0.45))
                      border.width: 1
                      border.color: selected ? Util.alpha(root.accent, 0.60) : root.outlineSubtle

                      Behavior on color { ColorAnimation { duration: Style.duration(100) } }

                      Row {
                        anchors.left: parent.left
                        anchors.leftMargin: Style.space(9)
                        anchors.right: parent.right
                        anchors.rightMargin: Style.space(8)
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: Style.space(6)

                        Rectangle {
                          width: Style.space(7)
                          height: Style.space(7)
                          radius: width / 2
                          anchors.verticalCenter: parent.verticalCenter
                          color: selected ? root.accent : Util.alpha(root.fgMuted, 0.45)
                        }

                        PlainText {
                          anchors.verticalCenter: parent.verticalCenter
                          width: parent.width - Style.space(14)
                          text: modelData.label
                          color: selected ? root.fgPrimary : root.fgMuted
                          font.pixelSize: Style.font.bodySmall
                          font.bold: selected
                          elide: Text.ElideRight
                        }
                      }

                      MouseArea {
                        id: schemeMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.applyScheme(modelData.slug)
                      }
                    }
                  }
                }
              }
            }
          }

          // ----------------------------------------------------------
          // RIGHT COLUMN: Omarchy Bar, Desktop Modules & Stock Themes
          // ----------------------------------------------------------
          Column {
            id: rightCol
            width: bentoBody.rightColWidth
            height: parent.height
            spacing: Style.space(8)

            readonly property int barCardHeight: Style.space(138)
            readonly property int themesCardHeight: Style.space(92)
            readonly property int modulesCardHeight: Math.max(Style.space(140), height - barCardHeight - themesCardHeight - spacing * 2)

            // 1. Omarchy Bar Card (Position + Surface Style)
            Rectangle {
              width: parent.width
              height: rightCol.barCardHeight
              radius: root.cardRadius
              color: root.cardSurface
              border.width: 1
              border.color: root.outlineSubtle

              Column {
                anchors.fill: parent
                anchors.margins: Style.space(10)
                spacing: Style.space(6)

                PlainText {
                  text: strings.t("bar.section")
                  color: root.fgMuted
                  font.pixelSize: Style.font.caption
                  font.bold: true
                }

                // Bar Position
                PlainText {
                  text: strings.t("bar.position")
                  color: root.fgPrimary
                  font.pixelSize: Style.font.caption
                }

                Row {
                  id: barPosRow
                  width: parent.width
                  height: Style.space(28)
                  spacing: Style.space(5)

                  readonly property int chipW: Math.floor((width - spacing * 3) / 4)

                  Repeater {
                    model: root.barPosItems

                    delegate: Rectangle {
                      required property var modelData
                      readonly property bool selected: root.barPosition === modelData.value

                      width: barPosRow.chipW
                      height: barPosRow.height
                      radius: root.pillRadius
                      color: selected
                        ? root.accent
                        : (posMouse.containsMouse ? root.cardSurfaceHigh : Util.alpha(root.bgBase, 0.45))
                      border.width: 1
                      border.color: selected ? "transparent" : root.outlineSubtle

                      Behavior on color { ColorAnimation { duration: Style.duration(110) } }

                      PlainText {
                        anchors.centerIn: parent
                        text: modelData.label
                        color: selected ? root.onAccent : root.fgPrimary
                        font.pixelSize: Style.font.caption
                        font.bold: selected
                      }

                      MouseArea {
                        id: posMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.applyBarPosition(modelData.value)
                      }
                    }
                  }
                }

                // Bar Surface Style
                PlainText {
                  text: strings.t("bar.style")
                  color: root.fgPrimary
                  font.pixelSize: Style.font.caption
                }

                Row {
                  id: barStyleRow
                  width: parent.width
                  height: Style.space(28)
                  spacing: Style.space(5)

                  readonly property int chipW: Math.floor((width - spacing * 2) / 3)

                  Repeater {
                    model: root.barStyleItems

                    delegate: Rectangle {
                      required property var modelData
                      readonly property bool selected: root.barBackground === modelData.value

                      width: barStyleRow.chipW
                      height: barStyleRow.height
                      radius: root.pillRadius
                      color: selected
                        ? root.accent
                        : (bgMouse.containsMouse ? root.cardSurfaceHigh : Util.alpha(root.bgBase, 0.45))
                      border.width: 1
                      border.color: selected ? "transparent" : root.outlineSubtle

                      Behavior on color { ColorAnimation { duration: Style.duration(110) } }

                      PlainText {
                        anchors.centerIn: parent
                        text: modelData.label
                        color: selected ? root.onAccent : root.fgPrimary
                        font.pixelSize: Style.font.caption
                        font.bold: selected
                      }

                      MouseArea {
                        id: bgMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.applyBarBackground(modelData.value)
                      }
                    }
                  }
                }
              }
            }

            // 2. Desktop Aesthetic Toggles Card
            Rectangle {
              width: parent.width
              height: rightCol.modulesCardHeight
              radius: root.cardRadius
              color: root.cardSurface
              border.width: 1
              border.color: root.outlineSubtle

              Column {
                anchors.fill: parent
                anchors.margins: Style.space(10)
                spacing: Style.space(6)

                PlainText {
                  text: strings.t("modules.section")
                  color: root.fgMuted
                  font.pixelSize: Style.font.caption
                  font.bold: true
                }

                // Toggle Row 1: Rounded Screen Frame (caelestia.frame)
                StudioToggleRow {
                  width: parent.width
                  icon: "󰹑"
                  title: strings.t("modules.frame")
                  subtitle: strings.t("modules.frameSub")
                  checked: root.frameEnabled
                  onToggled: root.toggleFrame()
                }

                // Toggle Row 2: Ambient Desktop Clock (caelestia.ambient-clock)
                StudioToggleRow {
                  width: parent.width
                  icon: "󰥔"
                  title: strings.t("modules.clock")
                  subtitle: strings.t("modules.clockSub")
                  checked: root.ambientClockEnabled
                  onToggled: root.toggleAmbientClock()
                }

                // Toggle Row 3: Hyprland Animations & Blur
                StudioToggleRow {
                  width: parent.width
                  icon: "󰗘"
                  title: strings.t("modules.animations")
                  subtitle: strings.t("modules.animationsSub")
                  checked: root.animationsEnabled
                  onToggled: root.toggleAnimations()
                }
              }
            }

            // 3. Quick Stock Themes Card (2x2 Grid)
            Rectangle {
              width: parent.width
              height: rightCol.themesCardHeight
              radius: root.cardRadius
              color: root.cardSurface
              border.width: 1
              border.color: root.outlineSubtle

              Column {
                anchors.fill: parent
                anchors.margins: Style.space(10)
                spacing: Style.space(6)

                PlainText {
                  text: strings.t("themes.section")
                  color: root.fgMuted
                  font.pixelSize: Style.font.caption
                  font.bold: true
                }

                Grid {
                  id: themesGrid
                  width: parent.width
                  columns: 2
                  columnSpacing: Style.space(6)
                  rowSpacing: Style.space(5)

                  readonly property int tileW: Math.floor((width - columnSpacing) / 2)
                  readonly property int tileH: Style.space(26)

                  Repeater {
                    model: root.stockThemeItems

                    delegate: Rectangle {
                      required property var modelData
                      readonly property bool selected: root.activeThemeSlug === modelData.slug

                      width: themesGrid.tileW
                      height: themesGrid.tileH
                      radius: root.pillRadius
                      color: selected
                        ? root.accentSoftHover
                        : (themeMouse.containsMouse ? root.cardSurfaceHigh : Util.alpha(root.bgBase, 0.45))
                      border.width: 1
                      border.color: selected ? Util.alpha(root.accent, 0.60) : root.outlineSubtle

                      Behavior on color { ColorAnimation { duration: Style.duration(110) } }

                      Row {
                        anchors.left: parent.left
                        anchors.leftMargin: Style.space(8)
                        anchors.right: parent.right
                        anchors.rightMargin: Style.space(6)
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: Style.space(6)

                        Rectangle {
                          width: Style.space(9)
                          height: Style.space(9)
                          radius: width / 2
                          anchors.verticalCenter: parent.verticalCenter
                          color: modelData.swatch
                        }

                        PlainText {
                          anchors.verticalCenter: parent.verticalCenter
                          width: parent.width - Style.space(16)
                          text: modelData.label
                          color: selected ? root.fgPrimary : root.fgMuted
                          font.pixelSize: Style.font.caption
                          font.bold: selected
                          elide: Text.ElideRight
                        }
                      }

                      MouseArea {
                        id: themeMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.applyStockTheme(modelData.slug)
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

  // Inline reusable Material 3 toggle row component
  component StudioToggleRow: Rectangle {
    id: toggleRow
    property string icon: ""
    property string title: ""
    property string subtitle: ""
    property bool checked: false
    signal toggled()

    height: Style.space(40)
    radius: root.pillRadius
    color: rowArea.containsMouse ? root.cardSurfaceHigh : Util.alpha(root.bgBase, 0.38)
    border.width: 1
    border.color: toggleRow.checked ? Util.alpha(root.accent, 0.30) : root.outlineSubtle

    Behavior on color { ColorAnimation { duration: Style.duration(100) } }

    Rectangle {
      id: rowIconBox
      width: Style.space(28)
      height: Style.space(28)
      radius: width / 2
      anchors.left: parent.left
      anchors.leftMargin: Style.space(7)
      anchors.verticalCenter: parent.verticalCenter
      color: toggleRow.checked ? root.accentSoft : root.cardSurfaceHigh

      PlainText {
        anchors.centerIn: parent
        text: toggleRow.icon
        color: toggleRow.checked ? root.accent : root.fgMuted
        font.pixelSize: Style.font.iconSmall
      }
    }

    // Material 3 Pill Switch
    Rectangle {
      id: pillTrack
      width: Style.space(36)
      height: Style.space(20)
      radius: height / 2
      anchors.right: parent.right
      anchors.rightMargin: Style.space(8)
      anchors.verticalCenter: parent.verticalCenter
      color: toggleRow.checked ? root.accent : root.trackOff

      Behavior on color { ColorAnimation { duration: Style.duration(140) } }

      Rectangle {
        width: Style.space(14)
        height: Style.space(14)
        radius: width / 2
        anchors.verticalCenter: parent.verticalCenter
        x: toggleRow.checked ? (parent.width - width - Style.space(3)) : Style.space(3)
        color: toggleRow.checked ? root.onAccent : root.fgPrimary

        Behavior on x {
          NumberAnimation {
            duration: Style.duration(140)
            easing.type: Easing.Bezier
            easing.bezierCurve: Style.easeOut
          }
        }
      }
    }

    Column {
      anchors.left: rowIconBox.right
      anchors.leftMargin: Style.space(8)
      anchors.right: pillTrack.left
      anchors.rightMargin: Style.space(8)
      anchors.verticalCenter: parent.verticalCenter
      spacing: 1

      PlainText {
        width: parent.width
        text: toggleRow.title
        color: root.fgPrimary
        font.pixelSize: Style.font.bodySmall
        font.bold: true
        elide: Text.ElideRight
      }

      PlainText {
        width: parent.width
        text: toggleRow.subtitle
        color: root.fgMuted
        font.pixelSize: Style.font.caption
        elide: Text.ElideRight
      }
    }

    MouseArea {
      id: rowArea
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: toggleRow.toggled()
    }
  }
}
