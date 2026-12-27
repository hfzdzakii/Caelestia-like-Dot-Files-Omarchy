import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

Panel {
  id: root
  moduleName: "caelestia.utilities"
  ipcTarget: "caelestia.utilities"

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  readonly property string home: Quickshell.env("HOME")
  readonly property string runtimeDir: Quickshell.env("XDG_RUNTIME_DIR") || (home + "/.local/state/omarchy")
  readonly property string recPidPath: runtimeDir + "/omarchy-screenrecord-pid"
  readonly property string stayAwakeDirPath: home + "/.local/state/omarchy/indicators"

  // Prefer the built-in idle service when exposed by the bar host, with a
  // zero-idle-CPU inotify FileView fallback for custom bar hosts.
  readonly property var idleService: root.bar && root.bar.shell && typeof root.bar.shell.firstPartyServiceFor === "function"
    ? root.bar.shell.firstPartyServiceFor("omarchy.idle")
    : null

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  // ----------------------------------------------------------------- Theme
  // Derived from Commons.Color.popups so inner tonal cards match the native
  // Omarchy KeyboardPanel surface seamlessly in both dark and light themes.
  readonly property color popupBg: Commons.Color.popups.background
  readonly property bool isLightTheme: (0.2126 * popupBg.r + 0.7152 * popupBg.g + 0.0722 * popupBg.b) > 0.5
  readonly property color fgPrimary: Commons.Color.popups.text
  readonly property color fgMuted: Util.alpha(fgPrimary, isLightTheme ? 0.62 : 0.66)
  readonly property color accent: Commons.Color.accent
  readonly property color urgent: Commons.Color.urgent

  readonly property color cardSurface: root.bar && root.bar.glassy
    ? Util.alpha(accent, 0.10)
    : Qt.tint(popupBg, Util.alpha(accent, isLightTheme ? 0.06 : 0.07))
  readonly property color cardSurfaceHigh: root.bar && root.bar.glassy
    ? Util.alpha(accent, 0.18)
    : Qt.tint(popupBg, Util.alpha(accent, isLightTheme ? 0.12 : 0.13))
  readonly property color accentSoft: Util.alpha(accent, isLightTheme ? 0.18 : 0.17)
  readonly property color accentSoftHover: Util.alpha(accent, isLightTheme ? 0.28 : 0.26)
  readonly property color urgentSoft: Util.alpha(urgent, isLightTheme ? 0.18 : 0.20)
  readonly property color outlineSubtle: Util.alpha(fgPrimary, isLightTheme ? 0.12 : 0.10)
  readonly property color hoverSurface: Util.alpha(fgPrimary, isLightTheme ? 0.08 : 0.08)

  function contrastOn(c) {
    if (!c) return "#f8f4f0"
    var lum = 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b
    return lum > 0.48 ? "#14100d" : "#f8f4f0"
  }

  readonly property color onAccent: contrastOn(Commons.Color.accent)
  readonly property color onUrgent: contrastOn(Commons.Color.urgent)

  readonly property int cardRadius: Math.max(10, Style.cornerRadius)
  readonly property int pillRadius: Math.max(8, Style.cornerRadius - 2)
  readonly property var activeLocale: Qt.locale(Commons.I18n.formatLocale)

  // --------------------------------------------------------------- State
  property bool localStayAwake: false
  property bool nightLightEnabled: false
  property int nightLightTemp: 0
  property bool dndEnabled: false
  property bool animationsEnabled: !Style.reduceMotion
  property bool recordingActive: false
  property bool recordingStopping: false

  readonly property bool stayAwakeEnabled: idleService ? !!idleService.stayAwake : localStayAwake
  readonly property bool hasActiveIndicator: recordingActive || stayAwakeEnabled

  // Screen recording option chips
  property bool optDesktopAudio: true
  property bool optMicrophoneAudio: false
  property bool optFullscreen: false

  // Recent recordings list
  property string recordingsDir: Quickshell.env("OMARCHY_SCREENRECORD_DIR") || (home + "/Videos")
  property var recentRecordings: []
  property string confirmDeletePath: ""
  property var pendingLaunchArgv: []

  // Keep animations toggle in sync when Hyprland reloads config while open
  Connections {
    target: Style
    function onReduceMotionChanged() {
      root.animationsEnabled = !Style.reduceMotion
    }
  }

  // ------------------------------------------------------------- Lifecycle
  onOpenedChanged: {
    if (opened) {
      root.confirmDeletePath = ""
      root.refreshStatus()
      root.refreshRecordings()
    } else {
      statusFollowupTimer.stop()
      deleteConfirmTimer.stop()
      recordingWatchTimer.stop()
      root.confirmDeletePath = ""
    }
  }

  // Close the popup cleanly before launching interactive capture tools
  // (screenshot, OCR, QR, color picker, region recording) so the panel
  // finishes fading out and unmapping before the capture frame is grabbed.
  function dismissAndLaunch(argv) {
    root.pendingLaunchArgv = argv
    root.close()
    launchAfterDismissTimer.interval = Style.duration(140) + 40
    launchAfterDismissTimer.restart()
  }

  // --------------------------------------------------------------- Actions
  function refreshRecordingStatus() {
    if (!recStatusProc.running) recStatusProc.running = true
  }

  function refreshStayAwakeStatus() {
    if (!root.idleService && !stayAwakeProc.running) stayAwakeProc.running = true
  }

  function refreshStatus() {
    if (!root.opened) return
    if (!statusProc.running) statusProc.running = true
  }

  function refreshRecordings() {
    if (!root.opened) return
    if (!recordingsProc.running) recordingsProc.running = true
  }

  function scheduleStatusRefresh(delayMs) {
    if (!root.opened) return
    statusFollowupTimer.interval = delayMs
    statusFollowupTimer.restart()
  }

  function toggleStayAwake() {
    root.localStayAwake = !root.stayAwakeEnabled
    Util.execArgv(["omarchy", "toggle", "idle"])
    scheduleStatusRefresh(280)
  }

  function toggleNightLight() {
    root.nightLightEnabled = !root.nightLightEnabled
    Util.execArgv(["omarchy", "toggle", "nightlight"])
    scheduleStatusRefresh(700)
  }

  function toggleDnd() {
    root.dndEnabled = !root.dndEnabled
    if (!dndToggleProc.running) {
      dndToggleProc.running = true
    } else {
      Util.execArgv(["omarchy-shell", "notifications", "toggleDnd"])
      scheduleStatusRefresh(250)
    }
  }

  function toggleAnimations() {
    root.animationsEnabled = !root.animationsEnabled
    Util.execArgv(["omarchy", "toggle", "animations"])
    scheduleStatusRefresh(450)
  }

  function launchScreenshotRegion() {
    dismissAndLaunch(["omarchy", "capture", "screenshot", "region", "copy"])
  }

  function launchScreenshotFullscreen() {
    dismissAndLaunch(["omarchy", "capture", "screenshot", "fullscreen", "copy"])
  }

  function launchOcrText() {
    dismissAndLaunch(["omarchy", "capture", "text"])
  }

  function launchColorPicker() {
    // Matches /usr/share/omarchy/default/hypr/bindings/utilities.lua
    dismissAndLaunch(["bash", "-c", "pkill -x hyprpicker || exec hyprpicker -a"])
  }

  function launchQrScan() {
    dismissAndLaunch(["omarchy", "capture", "qr"])
  }

  function startRecording() {
    var argv = ["omarchy", "capture", "screenrecording"]
    if (root.optDesktopAudio) argv.push("--with-desktop-audio")
    if (root.optMicrophoneAudio) argv.push("--with-microphone-audio")
    if (root.optFullscreen) argv.push("--fullscreen")
    dismissAndLaunch(argv)
  }

  function stopRecording() {
    if (root.recordingStopping || stopRecordingProc.running) return
    root.recordingStopping = true
    stopRecordingProc.running = true
  }

  function openRecording(path) {
    var target = String(path || "")
    if (!target) return
    dismissAndLaunch(["xdg-open", target])
  }

  function openRecordingsFolder() {
    var dir = String(root.recordingsDir || "")
    if (!dir) return
    dismissAndLaunch(["xdg-open", dir])
  }

  function requestDeleteRecording(path) {
    var target = String(path || "")
    if (!target) return
    if (root.confirmDeletePath !== target) {
      root.confirmDeletePath = target
      deleteConfirmTimer.restart()
      return
    }
    deleteConfirmTimer.stop()
    root.confirmDeletePath = ""
    // Defense-in-depth: only delete files inside the resolved recordings dir
    var prefix = root.recordingsDir.replace(/\/+$/, "") + "/"
    if (target.indexOf(prefix) !== 0 || target.indexOf("/../") !== -1) return
    if (deleteRecordingProc.running) return
    deleteRecordingProc.command = ["rm", "-f", "--", target]
    deleteRecordingProc.running = true
  }

  function formatFileSize(bytes) {
    var n = Math.max(0, Number(bytes) || 0)
    if (n < 1000) return strings.t("recordings.sizeB").arg(Commons.I18n.formatNumber(Math.round(n), 0))
    if (n < 1000000) return strings.t("recordings.sizeKB").arg(Commons.I18n.formatNumber(n / 1000, 1))
    if (n < 1000000000) return strings.t("recordings.sizeMB").arg(Commons.I18n.formatNumber(n / 1000000, 1))
    return strings.t("recordings.sizeGB").arg(Commons.I18n.formatNumber(n / 1000000000, 2))
  }

  function formatTimestamp(epochSeconds) {
    var s = Number(epochSeconds) || 0
    if (s <= 0) return ""
    var d = new Date(s * 1000)
    var now = new Date()
    var sameDay = d.getFullYear() === now.getFullYear()
      && d.getMonth() === now.getMonth()
      && d.getDate() === now.getDate()
    return sameDay
      ? d.toLocaleTimeString(root.activeLocale, "HH:mm")
      : d.toLocaleDateString(root.activeLocale, "d MMM") + " " + d.toLocaleTimeString(root.activeLocale, "HH:mm")
  }

  // ------------------------------------------- Event-Driven Bar Watchers
  // Zero periodic polling / 0% idle CPU while closed.
  FileView {
    id: recPidWatcher
    path: root.recPidPath
    watchChanges: true
    printErrors: false
    onFileChanged: recDebounceTimer.restart()
    onLoaded: recDebounceTimer.restart()
    onLoadFailed: recDebounceTimer.restart()
  }

  FileView {
    id: stayAwakeWatcher
    path: root.stayAwakeDirPath
    watchChanges: !root.idleService
    printErrors: false
    onFileChanged: if (!root.idleService) stayAwakeDebounceTimer.restart()
    onLoaded: if (!root.idleService) stayAwakeDebounceTimer.restart()
    onLoadFailed: if (!root.idleService) stayAwakeDebounceTimer.restart()
  }

  Timer {
    id: recDebounceTimer
    interval: 120
    repeat: false
    onTriggered: root.refreshRecordingStatus()
  }

  Timer {
    id: stayAwakeDebounceTimer
    interval: 120
    repeat: false
    onTriggered: root.refreshStayAwakeStatus()
  }

  Process {
    id: recStatusProc
    command: ["omarchy-capture-screenrecording", "--status"]
    onExited: function(exitCode) {
      root.recordingActive = (exitCode === 0)
    }
  }

  Process {
    id: stayAwakeProc
    command: ["omarchy-toggle-idle", "status"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          var parsed = JSON.parse(String(text || "{}"))
          root.localStayAwake = parsed.enabled === true
        } catch (e) {
          root.localStayAwake = false
        }
      }
    }
  }

  Component.onCompleted: {
    refreshRecordingStatus()
    refreshStayAwakeStatus()
  }

  // ------------------------------------------------------------- Processes
  // Batched read-only status probe — ONLY invoked while panel is open.
  Process {
    id: statusProc
    command: [
      "bash", "-c",
      "idle=$(omarchy-toggle-idle status 2>/dev/null); " +
      "nl=$(omarchy-toggle-nightlight --status 2>/dev/null); " +
      "dnd=$(omarchy-shell notifications isDnd 2>/dev/null); " +
      "if omarchy-hyprland-toggle-enabled no-animations; then anim=false; else anim=true; fi; " +
      "if omarchy-capture-screenrecording --status; then rec=true; else rec=false; fi; " +
      "jq -cn --arg idle \"$idle\" --arg nl \"$nl\" --arg dnd \"$dnd\" --argjson anim \"$anim\" --argjson rec \"$rec\" " +
      "'((try ($idle | fromjson) catch {})) as $i | ((try ($nl | fromjson) catch {})) as $n | " +
      "{stayAwake: ($i.enabled == true), nightLight: ($n.enabled == true), " +
      "nightLightTemp: (if ($n.temperature | type) == \"number\" then $n.temperature else 0 end), " +
      "dnd: ($dnd == \"on\"), animations: $anim, recording: $rec}'"
    ]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          var data = JSON.parse(String(text || "{}"))
          root.localStayAwake = data.stayAwake === true
          root.nightLightEnabled = data.nightLight === true
          root.nightLightTemp = Number(data.nightLightTemp) || 0
          root.dndEnabled = data.dnd === true
          root.animationsEnabled = data.animations !== false
          root.recordingActive = data.recording === true
        } catch (e) {
          // Ignore malformed transient output
        }
      }
    }
  }

  // Direct DND toggle via omarchy-shell IPC + bar indicator sync
  Process {
    id: dndToggleProc
    command: ["omarchy-shell", "notifications", "toggleDnd"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var out = String(text || "").trim()
        if (out === "on") root.dndEnabled = true
        else if (out === "off") root.dndEnabled = false
        Util.execArgv(["omarchy-shell", "-q", "omarchy.indicators", "refresh"])
      }
    }
  }

  // Stop active recording and immediately refresh both status and recordings list
  Process {
    id: stopRecordingProc
    command: ["omarchy", "capture", "screenrecording", "--stop-recording"]
    onExited: function() {
      root.recordingStopping = false
      root.recordingActive = false
      if (root.opened) {
        root.refreshStatus()
        root.refreshRecordings()
      }
    }
  }

  // Safe argv-only deletion of a confirmed recording file
  Process {
    id: deleteRecordingProc
    onExited: function() {
      if (root.opened) root.refreshRecordings()
    }
  }

  // Safe recordings scanner — ONLY invoked when panel opens (or after stop/delete).
  Process {
    id: recordingsProc
    command: [
      "python3", "-c",
      "import json, os, re\n" +
      "home = os.path.expanduser('~')\n" +
      "rec_dir = os.environ.get('OMARCHY_SCREENRECORD_DIR', '').strip()\n" +
      "if not rec_dir:\n" +
      "    ud = os.path.join(home, '.config', 'user-dirs.dirs')\n" +
      "    if os.path.isfile(ud):\n" +
      "        try:\n" +
      "            with open(ud, 'r', encoding='utf-8', errors='ignore') as f:\n" +
      "                for line in f:\n" +
      "                    m = re.match(r'^\\s*XDG_VIDEOS_DIR\\s*=\\s*\"([^\"]+)\"', line)\n" +
      "                    if m:\n" +
      "                        rec_dir = m.group(1).replace('$HOME', home)\n" +
      "                        break\n" +
      "        except OSError:\n" +
      "            pass\n" +
      "if not rec_dir:\n" +
      "    rec_dir = os.path.join(home, 'Videos')\n" +
      "items = []\n" +
      "if os.path.isdir(rec_dir):\n" +
      "    exts = ('.mp4', '.mkv', '.webm')\n" +
      "    try:\n" +
      "        with os.scandir(rec_dir) as it:\n" +
      "            for entry in it:\n" +
      "                try:\n" +
      "                    if not entry.is_file(follow_symlinks=False):\n" +
      "                        continue\n" +
      "                    if not entry.name.lower().endswith(exts):\n" +
      "                        continue\n" +
      "                    st = entry.stat(follow_symlinks=False)\n" +
      "                    items.append({'name': entry.name[:160], 'path': entry.path, 'size': int(st.st_size), 'mtime': int(st.st_mtime)})\n" +
      "                except OSError:\n" +
      "                    continue\n" +
      "    except OSError:\n" +
      "        pass\n" +
      "items.sort(key=lambda x: x['mtime'], reverse=True)\n" +
      "print(json.dumps({'dir': rec_dir, 'items': items[:5]}))\n"
    ]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          var parsed = JSON.parse(String(text || "{}"))
          if (typeof parsed.dir === "string" && parsed.dir.length > 0)
            root.recordingsDir = parsed.dir
          var list = Array.isArray(parsed.items) ? parsed.items : []
          var clean = []
          for (var i = 0; i < Math.min(5, list.length); i++) {
            var entry = list[i]
            if (!entry || typeof entry.path !== "string" || typeof entry.name !== "string") continue
            clean.push({
              name: String(entry.name).slice(0, 160),
              path: String(entry.path),
              size: Math.max(0, Number(entry.size) || 0),
              mtime: Math.max(0, Number(entry.mtime) || 0)
            })
          }
          root.recentRecordings = clean
        } catch (e) {
          root.recentRecordings = []
        }
      }
    }
  }

  // --------------------------------------------------------------- Timers
  // All panel timers stay stopped while closed (0% idle CPU).
  Timer {
    id: statusFollowupTimer
    interval: 300
    repeat: false
    onTriggered: root.refreshStatus()
  }

  Timer {
    id: deleteConfirmTimer
    interval: 4000
    repeat: false
    onTriggered: root.confirmDeletePath = ""
  }

  Timer {
    id: launchAfterDismissTimer
    interval: 180
    repeat: false
    onTriggered: {
      if (root.pendingLaunchArgv && root.pendingLaunchArgv.length > 0) {
        var argv = root.pendingLaunchArgv
        root.pendingLaunchArgv = []
        Util.execArgv(argv)
      }
    }
  }

  // Light check ONLY while panel is open AND actively recording.
  Timer {
    id: recordingWatchTimer
    interval: 2500
    running: root.opened && root.recordingActive
    repeat: true
    onTriggered: root.refreshStatus()
  }

  // ----------------------------------------------------- Reusable Controls
  component TogglePill: Rectangle {
    id: pill
    property string icon: ""
    property string title: ""
    property string subtitle: ""
    property bool active: false
    signal clicked()

    height: Style.space(38)
    radius: root.pillRadius
    color: pill.active
      ? (pillMouse.containsMouse ? Qt.lighter(root.accent, 1.07) : root.accent)
      : (pillMouse.containsMouse ? root.cardSurfaceHigh : root.cardSurface)
    border.width: 1
    border.color: pill.active
      ? Util.alpha(root.accent, 0.9)
      : (pillMouse.containsMouse ? Util.alpha(root.accent, 0.35) : root.outlineSubtle)
    scale: pillMouse.pressed ? 0.97 : 1.0

    Behavior on color { ColorAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic } }
    Behavior on scale { NumberAnimation { duration: Style.duration(90); easing.type: Easing.OutCubic } }

    Row {
      anchors.fill: parent
      anchors.leftMargin: Style.space(10)
      anchors.rightMargin: Style.space(8)
      spacing: Style.space(8)

      PlainText {
        anchors.verticalCenter: parent.verticalCenter
        text: pill.icon
        color: pill.active ? root.onAccent : root.accent
        font.pixelSize: Style.font.icon
      }

      Column {
        anchors.verticalCenter: parent.verticalCenter
        width: Math.max(0, parent.width - Style.space(28))
        spacing: Style.space(1)

        PlainText {
          width: parent.width
          text: pill.title
          color: pill.active ? root.onAccent : root.fgPrimary
          font.pixelSize: Style.font.bodySmall
          font.bold: true
          elide: Text.ElideRight
        }

        PlainText {
          width: parent.width
          text: pill.subtitle
          color: pill.active ? Util.alpha(root.onAccent, 0.82) : root.fgMuted
          font.pixelSize: Style.font.caption
          elide: Text.ElideRight
        }
      }
    }

    MouseArea {
      id: pillMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: pill.clicked()
    }
  }

  component CaptureTile: Rectangle {
    id: tile
    property string icon: ""
    property string label: ""
    signal clicked()

    height: Style.space(50)
    radius: root.cardRadius
    color: tileMouse.containsMouse ? root.accentSoft : root.cardSurface
    border.width: 1
    border.color: tileMouse.containsMouse ? Util.alpha(root.accent, 0.50) : root.outlineSubtle
    scale: tileMouse.pressed ? 0.96 : 1.0

    Behavior on color { ColorAnimation { duration: Style.duration(130); easing.type: Easing.OutCubic } }
    Behavior on scale { NumberAnimation { duration: Style.duration(90); easing.type: Easing.OutCubic } }

    Column {
      anchors.centerIn: parent
      width: parent.width - Style.space(6)
      spacing: Style.space(3)

      PlainText {
        anchors.horizontalCenter: parent.horizontalCenter
        text: tile.icon
        color: tileMouse.containsMouse ? root.accent : root.fgPrimary
        font.pixelSize: Style.font.iconLarge
      }

      PlainText {
        width: parent.width
        horizontalAlignment: Text.AlignHCenter
        text: tile.label
        color: tileMouse.containsMouse ? root.fgPrimary : root.fgMuted
        font.pixelSize: Style.font.caption
        font.bold: tileMouse.containsMouse
        elide: Text.ElideRight
      }
    }

    MouseArea {
      id: tileMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: tile.clicked()
    }
  }

  component OptionChip: Rectangle {
    id: chip
    property string icon: ""
    property string label: ""
    property bool selected: false
    property bool disabled: false
    signal toggled()

    height: Style.space(26)
    radius: height / 2
    opacity: chip.disabled ? 0.48 : 1.0
    color: chip.selected
      ? (chipMouse.containsMouse && !chip.disabled ? root.accentSoftHover : root.accentSoft)
      : (chipMouse.containsMouse && !chip.disabled ? root.hoverSurface : root.cardSurface)
    border.width: 1
    border.color: chip.selected ? Util.alpha(root.accent, 0.65) : root.outlineSubtle

    Behavior on color { ColorAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic } }

    Row {
      anchors.centerIn: parent
      spacing: Style.space(4)

      PlainText {
        anchors.verticalCenter: parent.verticalCenter
        text: chip.icon
        color: chip.selected ? root.accent : root.fgMuted
        font.pixelSize: Style.font.iconSmall
      }

      PlainText {
        anchors.verticalCenter: parent.verticalCenter
        text: chip.label
        color: chip.selected ? root.fgPrimary : root.fgMuted
        font.pixelSize: Style.font.caption
        font.bold: chip.selected
      }
    }

    MouseArea {
      id: chipMouse
      anchors.fill: parent
      enabled: !chip.disabled
      hoverEnabled: true
      cursorShape: chip.disabled ? Qt.ArrowCursor : Qt.PointingHandCursor
      onClicked: chip.toggled()
    }
  }

  // ----------------------------------------------------------- Bar Button
  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: "󰒓"
    active: root.hasActiveIndicator
    useActiveColor: root.hasActiveIndicator
    activeColor: root.recordingActive ? Commons.Color.urgent : Commons.Color.accent
    tooltipText: root.opened
      ? ""
      : (root.recordingActive
          ? strings.t("widget.tooltipRecording")
          : (root.stayAwakeEnabled ? strings.t("widget.tooltipStayAwake") : strings.t("widget.tooltip")))
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.LeftButton) root.toggle()
    }
  }

  // Crisp status dot when screen recording or Stay Awake is active
  Rectangle {
    enabled: false
    visible: root.hasActiveIndicator
    width: Style.space(5)
    height: width
    radius: width / 2
    color: root.recordingActive ? Commons.Color.urgent : Commons.Color.accent
    x: Math.round((button.width + Style.bar.iconCanvas) / 2 - width / 2)
    y: Math.round((button.height - Style.bar.iconCanvas) / 2 - width / 2 + 1)
  }

  // ------------------------------------------------------- Keyboard Panel
  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: panel.loadedContent
    contentWidth: panel.fittedContentWidth(Style.space(380))
    contentHeight: panel.fittedContentHeight(panel.loadedContentHeight)

    content: PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      implicitHeight: mainColumn.implicitHeight
      onCloseRequested: {
        if (root.confirmDeletePath !== "") {
          root.confirmDeletePath = ""
          deleteConfirmTimer.stop()
        } else {
          root.close()
        }
      }
      onTabRequested: function(direction) { root.switchPanel(direction) }

      Flickable {
        id: panelFlick
        anchors.fill: parent
        clip: true
        contentWidth: width
        contentHeight: mainColumn.implicitHeight
        boundsBehavior: Flickable.StopAtBounds
        interactive: contentHeight > height

        ScrollBar.vertical: ScrollBar {
          id: vbar
          policy: panelFlick.contentHeight > panelFlick.height ? ScrollBar.AsNeeded : ScrollBar.AlwaysOff
          width: Style.space(4)
          contentItem: Rectangle {
            implicitWidth: Style.space(4)
            radius: width / 2
            color: vbar.pressed
              ? Util.alpha(root.accent, 0.7)
              : Util.alpha(root.fgPrimary, 0.24)
          }
        }

        Column {
          id: mainColumn
          width: panelFlick.width
          spacing: Style.space(8)

          // ============================================================
          // HEADER
          // ============================================================
          Item {
            width: parent.width
            height: Style.space(26)

            Row {
              anchors.left: parent.left
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.space(8)

              PlainText {
                anchors.verticalCenter: parent.verticalCenter
                text: "󰒓"
                color: root.recordingActive ? root.urgent : root.accent
                font.pixelSize: Style.font.iconLarge
              }

              PlainText {
                anchors.verticalCenter: parent.verticalCenter
                text: strings.t("header.title")
                color: root.fgPrimary
                font.pixelSize: Style.font.heading
                font.bold: true
              }
            }
          }

          // ============================================================
          // CARD 1: QUICK TOGGLES (2x2 Material 3 tonal pills)
          // ============================================================
          Rectangle {
            width: parent.width
            height: togglesCol.implicitHeight + Style.space(16)
            radius: root.cardRadius
            color: root.cardSurface
            border.width: 1
            border.color: root.outlineSubtle

            Column {
              id: togglesCol
              anchors.top: parent.top
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.margins: Style.space(8)
              spacing: Style.space(6)

              PlainText {
                text: strings.t("toggles.section")
                color: root.fgMuted
                font.pixelSize: Style.font.caption
                font.bold: true
                font.letterSpacing: 1.0
              }

              Grid {
                id: togglesGrid
                width: parent.width
                columns: 2
                rowSpacing: Style.space(5)
                columnSpacing: Style.space(5)

                readonly property int cellWidth: Math.floor((width - columnSpacing) / 2)

                TogglePill {
                  width: togglesGrid.cellWidth
                  icon: ""
                  title: strings.t("toggles.stayAwake")
                  subtitle: root.stayAwakeEnabled ? strings.t("toggles.on") : strings.t("toggles.off")
                  active: root.stayAwakeEnabled
                  onClicked: root.toggleStayAwake()
                }

                TogglePill {
                  width: togglesGrid.cellWidth
                  icon: "󰔎"
                  title: strings.t("toggles.nightLight")
                  subtitle: root.nightLightEnabled
                    ? (root.nightLightTemp > 0
                        ? strings.t("toggles.tempK").arg(Commons.I18n.formatNumber(root.nightLightTemp, 0))
                        : strings.t("toggles.on"))
                    : strings.t("toggles.off")
                  active: root.nightLightEnabled
                  onClicked: root.toggleNightLight()
                }

                TogglePill {
                  width: togglesGrid.cellWidth
                  icon: "󰂛"
                  title: strings.t("toggles.dnd")
                  subtitle: root.dndEnabled ? strings.t("toggles.on") : strings.t("toggles.off")
                  active: root.dndEnabled
                  onClicked: root.toggleDnd()
                }

                TogglePill {
                  width: togglesGrid.cellWidth
                  icon: "󰗘"
                  title: strings.t("toggles.animations")
                  subtitle: root.animationsEnabled ? strings.t("toggles.on") : strings.t("toggles.off")
                  active: root.animationsEnabled
                  onClicked: root.toggleAnimations()
                }
              }
            }
          }

          // ============================================================
          // CARD 2: CAPTURE TOOLS (4 squircles + QR Scan pill)
          // ============================================================
          Rectangle {
            width: parent.width
            height: captureCol.implicitHeight + Style.space(16)
            radius: root.cardRadius
            color: root.cardSurface
            border.width: 1
            border.color: root.outlineSubtle

            Column {
              id: captureCol
              anchors.top: parent.top
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.margins: Style.space(8)
              spacing: Style.space(6)

              Item {
                width: parent.width
                height: Style.space(18)

                PlainText {
                  anchors.left: parent.left
                  anchors.verticalCenter: parent.verticalCenter
                  text: strings.t("capture.section")
                  color: root.fgMuted
                  font.pixelSize: Style.font.caption
                  font.bold: true
                  font.letterSpacing: 1.0
                }

                // QR Scan pill
                Rectangle {
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  height: Style.space(20)
                  width: qrRow.implicitWidth + Style.space(12)
                  radius: height / 2
                  color: qrMouse.containsMouse ? root.accentSoft : root.cardSurfaceHigh
                  border.width: 1
                  border.color: qrMouse.containsMouse ? Util.alpha(root.accent, 0.55) : root.outlineSubtle

                  Row {
                    id: qrRow
                    anchors.centerIn: parent
                    spacing: Style.space(4)

                    PlainText {
                      anchors.verticalCenter: parent.verticalCenter
                      text: "󰐲"
                      color: qrMouse.containsMouse ? root.accent : root.fgMuted
                      font.pixelSize: Style.font.iconSmall
                    }

                    PlainText {
                      anchors.verticalCenter: parent.verticalCenter
                      text: strings.t("capture.qr")
                      color: qrMouse.containsMouse ? root.fgPrimary : root.fgMuted
                      font.pixelSize: Style.font.caption
                      font.bold: qrMouse.containsMouse
                    }
                  }

                  MouseArea {
                    id: qrMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.launchQrScan()
                  }
                }
              }

              Row {
                id: captureRow
                width: parent.width
                spacing: Style.space(5)

                readonly property int tileWidth: Math.floor((width - spacing * 3) / 4)

                CaptureTile {
                  width: captureRow.tileWidth
                  icon: "󰩭"
                  label: strings.t("capture.screenshot")
                  onClicked: root.launchScreenshotRegion()
                }

                CaptureTile {
                  width: captureRow.tileWidth
                  icon: "󰹑"
                  label: strings.t("capture.fullscreen")
                  onClicked: root.launchScreenshotFullscreen()
                }

                CaptureTile {
                  width: captureRow.tileWidth
                  icon: "󰴑"
                  label: strings.t("capture.ocr")
                  onClicked: root.launchOcrText()
                }

                CaptureTile {
                  width: captureRow.tileWidth
                  icon: "󰃉"
                  label: strings.t("capture.color")
                  onClicked: root.launchColorPicker()
                }
              }
            }
          }

          // ============================================================
          // CARD 3: SCREEN RECORDING + RECENT RECORDINGS LIST
          // ============================================================
          Rectangle {
            width: parent.width
            height: recordCol.implicitHeight + Style.space(16)
            radius: root.cardRadius
            color: root.cardSurface
            border.width: 1
            border.color: root.recordingActive ? Util.alpha(root.urgent, 0.55) : root.outlineSubtle

            Column {
              id: recordCol
              anchors.top: parent.top
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.margins: Style.space(8)
              spacing: Style.space(6)

              // Recording section header + live status badge
              Item {
                width: parent.width
                height: Style.space(18)

                PlainText {
                  anchors.left: parent.left
                  anchors.verticalCenter: parent.verticalCenter
                  text: strings.t("recording.section")
                  color: root.fgMuted
                  font.pixelSize: Style.font.caption
                  font.bold: true
                  font.letterSpacing: 1.0
                }

                Rectangle {
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  height: Style.space(18)
                  width: statusBadgeRow.implicitWidth + Style.space(12)
                  radius: height / 2
                  color: root.recordingActive ? root.urgentSoft : root.cardSurfaceHigh
                  border.width: 1
                  border.color: root.recordingActive ? Util.alpha(root.urgent, 0.55) : root.outlineSubtle

                  Row {
                    id: statusBadgeRow
                    anchors.centerIn: parent
                    spacing: Style.space(5)

                    Rectangle {
                      id: pulseDot
                      width: Style.space(6)
                      height: width
                      radius: width / 2
                      anchors.verticalCenter: parent.verticalCenter
                      color: root.recordingActive ? root.urgent : Util.alpha(root.fgMuted, 0.55)

                      SequentialAnimation on opacity {
                        running: root.opened && root.recordingActive && !Style.reduceMotion
                        loops: Animation.Infinite
                        onRunningChanged: if (!running) pulseDot.opacity = 1.0
                        NumberAnimation { from: 1.0; to: 0.25; duration: Style.duration(650); easing.type: Easing.OutCubic }
                        NumberAnimation { from: 0.25; to: 1.0; duration: Style.duration(650); easing.type: Easing.OutCubic }
                      }
                    }

                    PlainText {
                      anchors.verticalCenter: parent.verticalCenter
                      text: root.recordingActive
                        ? strings.t("recording.statusActive")
                        : strings.t("recording.statusReady")
                      color: root.recordingActive ? root.urgent : root.fgMuted
                      font.pixelSize: Style.font.caption
                      font.bold: root.recordingActive
                    }
                  }
                }
              }

              // Recording option chips
              Row {
                id: optRow
                width: parent.width
                spacing: Style.space(5)

                readonly property int chipWidth: Math.floor((width - spacing * 2) / 3)

                OptionChip {
                  width: optRow.chipWidth
                  icon: "󰕾"
                  label: strings.t("recording.optDesktopAudio")
                  selected: root.optDesktopAudio
                  disabled: root.recordingActive
                  onToggled: root.optDesktopAudio = !root.optDesktopAudio
                }

                OptionChip {
                  width: optRow.chipWidth
                  icon: "󰍬"
                  label: strings.t("recording.optMic")
                  selected: root.optMicrophoneAudio
                  disabled: root.recordingActive
                  onToggled: root.optMicrophoneAudio = !root.optMicrophoneAudio
                }

                OptionChip {
                  width: optRow.chipWidth
                  icon: "󰊓"
                  label: strings.t("recording.optFullscreen")
                  selected: root.optFullscreen
                  disabled: root.recordingActive
                  onToggled: root.optFullscreen = !root.optFullscreen
                }
              }

              // Primary Start / Stop Recording pill button
              Rectangle {
                id: recordActionBtn
                width: parent.width
                height: Style.space(32)
                radius: height / 2
                opacity: root.recordingStopping ? 0.72 : 1.0
                color: root.recordingActive
                  ? (recordBtnMouse.containsMouse ? Qt.lighter(root.urgent, 1.08) : root.urgent)
                  : (recordBtnMouse.containsMouse ? Qt.lighter(root.accent, 1.08) : root.accent)
                scale: recordBtnMouse.pressed ? 0.98 : 1.0

                Behavior on color { ColorAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic } }
                Behavior on scale { NumberAnimation { duration: Style.duration(90); easing.type: Easing.OutCubic } }

                Row {
                  anchors.centerIn: parent
                  spacing: Style.space(7)

                  PlainText {
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.recordingActive ? "󰓛" : "󰻂"
                    color: root.recordingActive ? root.onUrgent : root.onAccent
                    font.pixelSize: Style.font.icon
                  }

                  PlainText {
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.recordingStopping
                      ? strings.t("recording.stopping")
                      : (root.recordingActive ? strings.t("recording.stop") : strings.t("recording.start"))
                    color: root.recordingActive ? root.onUrgent : root.onAccent
                    font.pixelSize: Style.font.bodySmall
                    font.bold: true
                  }
                }

                MouseArea {
                  id: recordBtnMouse
                  anchors.fill: parent
                  enabled: !root.recordingStopping
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: {
                    if (root.recordingActive) root.stopRecording()
                    else root.startRecording()
                  }
                }
              }

              // Subtle divider
              Rectangle {
                width: parent.width
                height: 1
                color: root.outlineSubtle
              }

              // Recent recordings header
              Item {
                width: parent.width
                height: Style.space(18)

                Row {
                  anchors.left: parent.left
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: Style.space(6)

                  PlainText {
                    anchors.verticalCenter: parent.verticalCenter
                    text: strings.t("recordings.section")
                    color: root.fgMuted
                    font.pixelSize: Style.font.caption
                    font.bold: true
                    font.letterSpacing: 0.9
                  }

                  Rectangle {
                    visible: root.recentRecordings.length > 0
                    anchors.verticalCenter: parent.verticalCenter
                    height: Style.space(15)
                    width: countText.implicitWidth + Style.space(8)
                    radius: height / 2
                    color: root.accentSoft

                    PlainText {
                      id: countText
                      anchors.centerIn: parent
                      text: strings.tn("recordings.count", root.recentRecordings.length)
                        .arg(Commons.I18n.formatNumber(root.recentRecordings.length, 0))
                      color: root.accent
                      font.pixelSize: Style.font.caption
                    }
                  }
                }

                // Open recordings folder icon button
                Rectangle {
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  width: Style.space(22)
                  height: Style.space(18)
                  radius: Style.space(6)
                  color: folderMouse.containsMouse ? root.hoverSurface : "transparent"

                  PlainText {
                    anchors.centerIn: parent
                    text: "󰉋"
                    color: folderMouse.containsMouse ? root.accent : root.fgMuted
                    font.pixelSize: Style.font.iconSmall
                  }

                  MouseArea {
                    id: folderMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.openRecordingsFolder()
                  }
                }
              }

              // Empty placeholder
              Item {
                visible: root.recentRecordings.length === 0
                width: parent.width
                height: Style.space(26)

                Row {
                  anchors.centerIn: parent
                  spacing: Style.space(6)

                  PlainText {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "󰕧"
                    color: Util.alpha(root.fgMuted, 0.7)
                    font.pixelSize: Style.font.iconSmall
                  }

                  PlainText {
                    anchors.verticalCenter: parent.verticalCenter
                    text: strings.t("recordings.empty")
                    color: root.fgMuted
                    font.pixelSize: Style.font.caption
                  }
                }
              }

              // Recent recordings list
              Column {
                id: recordingsListCol
                visible: root.recentRecordings.length > 0
                width: parent.width
                spacing: Style.space(4)

                Repeater {
                  model: root.recentRecordings

                  delegate: Rectangle {
                    id: recRow
                    required property var modelData
                    readonly property bool confirming: root.confirmDeletePath === modelData.path

                    width: recordingsListCol.width
                    height: Style.space(34)
                    radius: root.pillRadius
                    color: recRow.confirming
                      ? root.urgentSoft
                      : (rowMouse.containsMouse ? root.cardSurfaceHigh : "transparent")
                    border.width: 1
                    border.color: recRow.confirming
                      ? Util.alpha(root.urgent, 0.55)
                      : (rowMouse.containsMouse ? root.outlineSubtle : "transparent")

                    MouseArea {
                      id: rowMouse
                      anchors.fill: parent
                      hoverEnabled: true
                      cursorShape: Qt.PointingHandCursor
                      onClicked: {
                        if (recRow.confirming) {
                          root.confirmDeletePath = ""
                          deleteConfirmTimer.stop()
                        } else {
                          root.openRecording(recRow.modelData.path)
                        }
                      }
                    }

                    Row {
                      anchors.left: parent.left
                      anchors.right: deleteBtn.left
                      anchors.verticalCenter: parent.verticalCenter
                      anchors.leftMargin: Style.space(7)
                      anchors.rightMargin: Style.space(6)
                      spacing: Style.space(7)

                      PlainText {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "󰿎"
                        color: rowMouse.containsMouse ? root.accent : root.fgMuted
                        font.pixelSize: Style.font.icon
                      }

                      Column {
                        anchors.verticalCenter: parent.verticalCenter
                        width: Math.max(0, parent.width - Style.space(22))
                        spacing: Style.space(1)

                        PlainText {
                          width: parent.width
                          text: recRow.modelData.name
                          color: root.fgPrimary
                          font.pixelSize: Style.font.bodySmall
                          elide: Text.ElideMiddle
                        }

                        PlainText {
                          width: parent.width
                          text: strings.t("recordings.meta")
                            .arg(root.formatFileSize(recRow.modelData.size))
                            .arg(root.formatTimestamp(recRow.modelData.mtime))
                          color: root.fgMuted
                          font.pixelSize: Style.font.caption
                          elide: Text.ElideRight
                        }
                      }
                    }

                    // Inline 2-click confirm trash button
                    Rectangle {
                      id: deleteBtn
                      anchors.right: parent.right
                      anchors.verticalCenter: parent.verticalCenter
                      anchors.rightMargin: Style.space(5)
                      height: Style.space(22)
                      width: recRow.confirming ? (deleteRow.implicitWidth + Style.space(12)) : Style.space(24)
                      radius: recRow.confirming ? height / 2 : Style.space(6)
                      color: recRow.confirming
                        ? (deleteMouse.containsMouse ? Qt.lighter(root.urgent, 1.08) : root.urgent)
                        : (deleteMouse.containsMouse ? root.urgentSoft : "transparent")

                      Behavior on width { NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic } }

                      Row {
                        id: deleteRow
                        anchors.centerIn: parent
                        spacing: Style.space(3)

                        PlainText {
                          anchors.verticalCenter: parent.verticalCenter
                          text: "󰆴"
                          color: recRow.confirming
                            ? root.onUrgent
                            : (deleteMouse.containsMouse ? root.urgent : root.fgMuted)
                          font.pixelSize: Style.font.iconSmall
                        }

                        PlainText {
                          visible: recRow.confirming
                          anchors.verticalCenter: parent.verticalCenter
                          text: strings.t("recordings.confirmDelete")
                          color: root.onUrgent
                          font.pixelSize: Style.font.caption
                          font.bold: true
                        }
                      }

                      MouseArea {
                        id: deleteMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: function(mouse) {
                          mouse.accepted = true
                          root.requestDeleteRecording(recRow.modelData.path)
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
  }
}
