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

  // ------------------------------------------------------- Display State
  property string monitorName: "eDP-1"
  property string monitorSpec: ""
  property int externalMonitorCount: 0

  // ------------------------------------------------------- Toggles State
  property bool stayAwakeEnabled: false
  property bool nightLightEnabled: false
  property int nightLightTemp: 0
  property bool dndEnabled: false
  property bool animationsEnabled: !Style.reduceMotion
  property bool recordingActive: false
  property bool recordingStopping: false

  // Screen recording options & recent files
  property bool optDesktopAudio: true
  property bool optMicrophoneAudio: false
  property bool optFullscreen: false
  property string recordingsDir: Quickshell.env("OMARCHY_SCREENRECORD_DIR") || (drawer.home + "/Videos")
  property var recentRecordings: []
  property string confirmDeletePath: ""

  Connections {
    target: Style
    function onReduceMotionChanged() {
      tab.animationsEnabled = !Style.reduceMotion
    }
  }

  onActiveChanged: {
    if (active) {
      confirmDeletePath = ""
      refreshToolsStatus()
      refreshMonitors()
      refreshRecordings()
    } else {
      statusFollowupTimer.stop()
      deleteConfirmTimer.stop()
      confirmDeletePath = ""
    }
  }

  function refreshToolsStatus() {
    if (!statusProc.running) statusProc.running = true
  }

  function refreshMonitors() {
    if (!monitorProc.running) monitorProc.running = true
  }

  function refreshRecordings() {
    if (!recordingsProc.running) recordingsProc.running = true
  }

  function scheduleStatusRefresh(ms) {
    statusFollowupTimer.interval = ms
    statusFollowupTimer.restart()
  }

  // ------------------------------------------------------------- Actions
  function openDisplaySettings() {
    drawer.activeTab = 3
    drawer.focusKeyCatcher()
  }

  function toggleStayAwake() {
    stayAwakeEnabled = !stayAwakeEnabled
    Util.execArgv(["omarchy", "toggle", "idle"])
    scheduleStatusRefresh(280)
  }

  function toggleNightLight() {
    nightLightEnabled = !nightLightEnabled
    Util.execArgv(["omarchy", "toggle", "nightlight"])
    scheduleStatusRefresh(700)
  }

  function toggleDnd() {
    dndEnabled = !dndEnabled
    if (!dndToggleProc.running) dndToggleProc.running = true
  }

  function toggleAnimations() {
    animationsEnabled = !animationsEnabled
    Util.execArgv(["omarchy", "toggle", "animations"])
    scheduleStatusRefresh(450)
  }

  function launchScreenshot() {
    drawer.dismissAndLaunch(["omarchy", "capture", "screenshot", "region", "copy"])
  }

  function launchOcr() {
    drawer.dismissAndLaunch(["omarchy", "capture", "text"])
  }

  function launchQrScan() {
    drawer.dismissAndLaunch(["omarchy", "capture", "qr"])
  }

  function launchColorPicker() {
    drawer.dismissAndLaunch(["bash", "-c", "pkill -x hyprpicker || exec hyprpicker -a"])
  }

  function startRecording() {
    var argv = ["omarchy", "capture", "screenrecording"]
    if (optDesktopAudio) argv.push("--with-desktop-audio")
    if (optMicrophoneAudio) argv.push("--with-microphone-audio")
    if (optFullscreen) argv.push("--fullscreen")
    drawer.dismissAndLaunch(argv)
  }

  function stopRecording() {
    if (recordingStopping || stopRecordingProc.running) return
    recordingStopping = true
    stopRecordingProc.running = true
  }

  function openRecording(path) {
    var target = String(path || "")
    if (!target) return
    drawer.dismissAndLaunch(["xdg-open", target])
  }

  function requestDeleteRecording(path) {
    var target = String(path || "")
    if (!target) return
    if (confirmDeletePath !== target) {
      confirmDeletePath = target
      deleteConfirmTimer.restart()
      return
    }
    deleteConfirmTimer.stop()
    confirmDeletePath = ""
    var prefix = recordingsDir.replace(/\/+$/, "") + "/"
    if (target.indexOf(prefix) !== 0 || target.indexOf("/../") !== -1) return
    if (deleteRecordingProc.running) return
    deleteRecordingProc.command = ["rm", "-f", "--", target]
    deleteRecordingProc.running = true
  }

  function formatFileSize(bytes) {
    var n = Math.max(0, Number(bytes) || 0)
    if (n < 1000) return drawer.strings.t("tools.sizeB").arg(Commons.I18n.formatNumber(Math.round(n), 0))
    if (n < 1000000) return drawer.strings.t("tools.sizeKB").arg(Commons.I18n.formatNumber(n / 1000, 1))
    if (n < 1000000000) return drawer.strings.t("tools.sizeMB").arg(Commons.I18n.formatNumber(n / 1000000, 1))
    return drawer.strings.t("tools.sizeGB").arg(Commons.I18n.formatNumber(n / 1000000000, 2))
  }

  function launchStyleStudio() {
    drawer.dismissAndLaunch(["omarchy-shell", "shell", "toggle", "caelestia.style"])
  }

  function launchSessionOverlay() {
    drawer.dismissAndLaunch(["omarchy-shell", "shell", "toggle", "caelestia.session"])
  }

  // ----------------------------------------------------------- Processes
  Process {
    id: monitorProc
    command: ["hyprctl", "monitors", "-j"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          var arr = JSON.parse(String(text || "[]"))
          if (!Array.isArray(arr) || arr.length === 0) return
          var focused = arr[0]
          for (var i = 0; i < arr.length; i++) {
            if (arr[i] && arr[i].focused) { focused = arr[i]; break }
          }
          tab.monitorName = String(focused.name || "Display")
          var hz = Math.round(Number(focused.refreshRate) || 60)
          var sc = Number(focused.scale) || 1
          var scStr = (Math.round(sc * 100) % 100 === 0) ? sc.toFixed(0) : sc.toFixed(2).replace(/0$/, "")
          tab.monitorSpec = focused.width + "×" + focused.height + " @ " + hz + "Hz · " + scStr + "x"
          tab.externalMonitorCount = Math.max(0, arr.length - 1)
        } catch (e) {}
      }
    }
  }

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
          tab.stayAwakeEnabled = data.stayAwake === true
          tab.nightLightEnabled = data.nightLight === true
          tab.nightLightTemp = Number(data.nightLightTemp) || 0
          tab.dndEnabled = data.dnd === true
          tab.animationsEnabled = data.animations !== false
          tab.recordingActive = data.recording === true
        } catch (e) {}
      }
    }
  }

  Process {
    id: dndToggleProc
    command: ["omarchy-shell", "notifications", "toggleDnd"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var out = String(text || "").trim()
        if (out === "on") tab.dndEnabled = true
        else if (out === "off") tab.dndEnabled = false
        Util.execArgv(["omarchy-shell", "-q", "omarchy.indicators", "refresh"])
      }
    }
  }

  Process {
    id: stopRecordingProc
    command: ["omarchy", "capture", "screenrecording", "--stop-recording"]
    onExited: function() {
      tab.recordingStopping = false
      tab.recordingActive = false
      if (tab.active) {
        tab.refreshToolsStatus()
        tab.refreshRecordings()
      }
    }
  }

  Process {
    id: deleteRecordingProc
    onExited: function() {
      if (tab.active) tab.refreshRecordings()
    }
  }

  Process {
    id: recordingsProc
    command: [
      "python3", "-c",
      "import json, os, re\n" +
      "home = os.path.expanduser('~')\n" +
      "rec_dir = os.environ.get('OMARCHY_SCREENRECORD_DIR', '').strip()\n" +
      "if not rec_dir:\n" +
      "    rec_dir = os.path.join(home, 'Videos')\n" +
      "items = []\n" +
      "if os.path.isdir(rec_dir):\n" +
      "    exts = ('.mp4', '.mkv', '.webm')\n" +
      "    try:\n" +
      "        with os.scandir(rec_dir) as it:\n" +
      "            for entry in it:\n" +
      "                try:\n" +
      "                    if not entry.is_file(follow_symlinks=False): continue\n" +
      "                    if not entry.name.lower().endswith(exts): continue\n" +
      "                    st = entry.stat(follow_symlinks=False)\n" +
      "                    items.append({'name': entry.name[:120], 'path': entry.path, 'size': int(st.st_size), 'mtime': int(st.st_mtime)})\n" +
      "                except OSError:\n" +
      "                    continue\n" +
      "    except OSError:\n" +
      "        pass\n" +
      "items.sort(key=lambda x: x['mtime'], reverse=True)\n" +
      "print(json.dumps({'dir': rec_dir, 'items': items[:4]}))\n"
    ]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          var parsed = JSON.parse(String(text || "{}"))
          if (typeof parsed.dir === "string" && parsed.dir.length > 0)
            tab.recordingsDir = parsed.dir
          tab.recentRecordings = Array.isArray(parsed.items) ? parsed.items : []
        } catch (e) {
          tab.recentRecordings = []
        }
      }
    }
  }

  Timer {
    id: statusFollowupTimer
    interval: 300
    repeat: false
    onTriggered: if (tab.active) tab.refreshToolsStatus()
  }

  Timer {
    id: deleteConfirmTimer
    interval: 3500
    repeat: false
    onTriggered: tab.confirmDeletePath = ""
  }

  Timer {
    interval: 2500
    running: tab.active && tab.recordingActive
    repeat: true
    onTriggered: tab.refreshToolsStatus()
  }

  QtObject {
    id: briSliderTheme
    property color background: drawer.cardSurface
    property color foreground: drawer.fgPrimary
  }

  // Reusable Toggle Pill
  component QuickToggleTile: Rectangle {
    id: qtTile
    property string icon: ""
    property string title: ""
    property string subtitle: ""
    property bool activeState: false
    signal clicked()

    height: Style.space(46)
    radius: drawer.pillRadius
    color: activeState
      ? (qtMouse.containsMouse ? Qt.lighter(drawer.accent, 1.07) : drawer.accent)
      : (qtMouse.containsMouse ? drawer.accentSoft : drawer.cardSurfaceHigh)
    border.width: 1
    border.color: activeState
      ? Util.alpha(drawer.accent, 0.9)
      : (qtMouse.containsMouse ? Util.alpha(drawer.accent, 0.38) : drawer.outlineSubtle)
    scale: qtMouse.pressed ? 0.97 : 1.0

    Behavior on color { ColorAnimation { duration: Style.duration(130); easing.type: Easing.OutCubic } }
    Behavior on scale { NumberAnimation { duration: Style.duration(90); easing.type: Easing.OutCubic } }

    Row {
      anchors.fill: parent
      anchors.leftMargin: Style.space(10)
      anchors.rightMargin: Style.space(8)
      spacing: Style.space(8)

      PlainText {
        anchors.verticalCenter: parent.verticalCenter
        text: qtTile.icon
        color: qtTile.activeState ? drawer.onAccent : drawer.accent
        font.pixelSize: Style.font.icon
      }

      Column {
        anchors.verticalCenter: parent.verticalCenter
        width: Math.max(40, parent.width - Style.space(28))
        spacing: Style.space(1)

        PlainText {
          width: parent.width
          text: qtTile.title
          color: qtTile.activeState ? drawer.onAccent : drawer.fgPrimary
          font.pixelSize: Style.font.bodySmall
          font.bold: true
          elide: Text.ElideRight
        }

        PlainText {
          width: parent.width
          text: qtTile.subtitle
          color: qtTile.activeState ? Util.alpha(drawer.onAccent, 0.84) : drawer.fgMuted
          font.pixelSize: Math.max(9, Style.font.caption - 1)
          elide: Text.ElideRight
        }
      }
    }

    MouseArea {
      id: qtMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: qtTile.clicked()
    }
  }

  // Reusable Capture Button
  component CaptureBtn: Rectangle {
    id: capBtn
    property string icon: ""
    property string label: ""
    signal clicked()

    height: Style.space(50)
    radius: drawer.pillRadius
    color: capMouse.containsMouse ? drawer.accentSoft : drawer.cardSurfaceHigh
    border.width: 1
    border.color: capMouse.containsMouse ? Util.alpha(drawer.accent, 0.50) : drawer.outlineSubtle
    scale: capMouse.pressed ? 0.96 : 1.0

    Behavior on color { ColorAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic } }
    Behavior on scale { NumberAnimation { duration: Style.duration(80); easing.type: Easing.OutCubic } }

    Column {
      anchors.centerIn: parent
      width: parent.width - Style.space(6)
      spacing: Style.space(3)

      PlainText {
        anchors.horizontalCenter: parent.horizontalCenter
        text: capBtn.icon
        color: capMouse.containsMouse ? drawer.accent : drawer.fgPrimary
        font.pixelSize: Style.font.icon
      }

      PlainText {
        width: parent.width
        horizontalAlignment: Text.AlignHCenter
        text: capBtn.label
        color: capMouse.containsMouse ? drawer.fgPrimary : drawer.fgMuted
        font.pixelSize: Math.max(9, Style.font.caption - 1)
        font.bold: capMouse.containsMouse
        elide: Text.ElideRight
      }
    }

    MouseArea {
      id: capMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: capBtn.clicked()
    }
  }

  // Reusable Recording Option Chip
  component RecChip: Rectangle {
    id: rChip
    property string label: ""
    property bool selected: false
    property bool disabled: false
    signal toggled()

    height: Style.space(22)
    width: chipLabel.implicitWidth + Style.space(14)
    radius: height / 2
    opacity: disabled ? 0.45 : 1.0
    color: selected ? drawer.accentSoft : drawer.cardSurfaceHigh
    border.width: 1
    border.color: selected ? Util.alpha(drawer.accent, 0.65) : drawer.outlineSubtle

    PlainText {
      id: chipLabel
      anchors.centerIn: parent
      text: rChip.label
      color: rChip.selected ? drawer.accent : drawer.fgMuted
      font.pixelSize: Math.max(9, Style.font.caption - 1)
      font.bold: rChip.selected
    }

    MouseArea {
      anchors.fill: parent
      enabled: !rChip.disabled
      cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
      onClicked: rChip.toggled()
    }
  }

  // =========================================================================
  // 2-COLUMN TOOLS LAYOUT
  // =========================================================================
  Row {
    id: toolsSplit
    anchors.fill: parent
    spacing: Style.space(10)

    readonly property int colW: Math.round((width - spacing) / 2)

    // ------------------------------------------- LEFT: Display + Toggles
    Column {
      width: toolsSplit.colW
      height: parent.height
      spacing: Style.space(10)

      // ---- DISPLAY CARD ----
      Rectangle {
        width: parent.width
        height: Style.space(106)
        radius: drawer.cardRadius
        color: drawer.cardSurface
        border.width: 1
        border.color: drawer.outlineSubtle

        Column {
          anchors.fill: parent
          anchors.margins: Style.space(11)
          spacing: Style.space(8)

          // Monitor readout + Display Settings button
          Item {
            width: parent.width
            height: Style.space(32)

            Column {
              anchors.left: parent.left
              anchors.right: dispSettingsBtn.left
              anchors.rightMargin: Style.space(8)
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.space(1)

              Row {
                spacing: Style.space(6)
                PlainText {
                  anchors.verticalCenter: parent.verticalCenter
                  text: "󰍹"
                  color: drawer.accent
                  font.pixelSize: Style.font.body
                }
                PlainText {
                  anchors.verticalCenter: parent.verticalCenter
                  text: tab.monitorName + (tab.externalMonitorCount > 0 ? (" +" + tab.externalMonitorCount) : "")
                  color: drawer.fgPrimary
                  font.pixelSize: Style.font.bodySmall
                  font.bold: true
                }
              }

              PlainText {
                width: parent.width
                text: tab.monitorSpec || drawer.strings.t("tools.display")
                color: drawer.fgMuted
                font.pixelSize: Math.max(9, Style.font.caption - 1)
                elide: Text.ElideRight
              }
            }

            Rectangle {
              id: dispSettingsBtn
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              height: Style.space(26)
              width: dispBtnLabel.implicitWidth + Style.space(14)
              radius: height / 2
              color: dispBtnMouse.containsMouse ? drawer.accentSoft : drawer.cardSurfaceHigh
              border.width: 1
              border.color: dispBtnMouse.containsMouse ? Util.alpha(drawer.accent, 0.5) : drawer.outlineSubtle

              PlainText {
                id: dispBtnLabel
                anchors.centerIn: parent
                text: drawer.strings.t("tools.displaySettings")
                color: dispBtnMouse.containsMouse ? drawer.accent : drawer.fgPrimary
                font.pixelSize: Math.max(9, Style.font.caption - 1)
                font.bold: true
              }

              MouseArea {
                id: dispBtnMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: tab.openDisplaySettings()
              }
            }
          }

          // Smooth Brightness Slider
          Row {
            width: parent.width
            height: Style.space(28)
            spacing: Style.space(8)

            PlainText {
              anchors.verticalCenter: parent.verticalCenter
              text: Helpers.brightnessIconFor(drawer.brightnessPercent)
              color: drawer.accent
              font.pixelSize: Style.font.icon
            }

            PanelSlider {
              id: briSlider
              width: Math.max(100, parent.width - Style.space(62))
              height: parent.height
              bar: briSliderTheme
              enabled: drawer.brightnessAvailable
              opacity: drawer.brightnessAvailable ? 1.0 : 0.45
              minimum: 1
              maximum: 100
              step: 5
              integer: true
              value: drawer.brightnessPercent
              trackColor: drawer.trackFill
              fillColor: drawer.accent
              knobColor: drawer.accent
              knobSize: Style.space(13)
              trackHeight: Style.space(4)
              onDraggingChanged: drawer.brightnessDragging = dragging
              onMoved: function(v) { drawer.applyBrightness(v) }
            }

            PlainText {
              width: Style.space(34)
              horizontalAlignment: Text.AlignRight
              anchors.verticalCenter: parent.verticalCenter
              text: drawer.brightnessAvailable ? (drawer.brightnessPercent + "%") : "--"
              color: drawer.fgMuted
              font.pixelSize: Style.font.caption
              font.bold: true
            }
          }
        }
      }

      // ---- QUICK TOGGLES CARD (2x2 Grid) ----
      Rectangle {
        width: parent.width
        height: parent.height - Style.space(106) - Style.space(10) - Style.space(44) - Style.space(10)
        radius: drawer.cardRadius
        color: drawer.cardSurface
        border.width: 1
        border.color: drawer.outlineSubtle

        Column {
          anchors.fill: parent
          anchors.margins: Style.space(10)
          spacing: Style.space(7)

          PlainText {
            text: drawer.strings.t("tools.toggles")
            color: drawer.fgMuted
            font.pixelSize: Style.font.caption
            font.bold: true
          }

          Grid {
            width: parent.width
            columns: 2
            spacing: Style.space(7)
            readonly property int cellW: Math.floor((width - spacing) / 2)

            QuickToggleTile {
              width: parent.cellW
              icon: tab.stayAwakeEnabled ? "󰅶" : "󰾪"
              title: drawer.strings.t("tools.stayAwake")
              subtitle: tab.stayAwakeEnabled ? drawer.strings.t("tools.active") : drawer.strings.t("tools.off")
              activeState: tab.stayAwakeEnabled
              onClicked: tab.toggleStayAwake()
            }

            QuickToggleTile {
              width: parent.cellW
              icon: tab.nightLightEnabled ? "󰖔" : "󰖙"
              title: drawer.strings.t("tools.nightLight")
              subtitle: tab.nightLightEnabled
                ? (tab.nightLightTemp > 0 ? (tab.nightLightTemp + "K") : drawer.strings.t("tools.active"))
                : drawer.strings.t("tools.off")
              activeState: tab.nightLightEnabled
              onClicked: tab.toggleNightLight()
            }

            QuickToggleTile {
              width: parent.cellW
              icon: tab.dndEnabled ? "󰂛" : "󰂚"
              title: drawer.strings.t("tools.dnd")
              subtitle: tab.dndEnabled ? drawer.strings.t("tools.active") : drawer.strings.t("tools.off")
              activeState: tab.dndEnabled
              onClicked: tab.toggleDnd()
            }

            QuickToggleTile {
              width: parent.cellW
              icon: tab.animationsEnabled ? "󰗘" : "󰗙"
              title: drawer.strings.t("tools.animations")
              subtitle: tab.animationsEnabled ? drawer.strings.t("tools.enabled") : drawer.strings.t("tools.reduced")
              activeState: tab.animationsEnabled
              onClicked: tab.toggleAnimations()
            }
          }
        }
      }

      // ---- QUICK ACTIONS STRIP (Style Studio + Session Overlay) ----
      Row {
        width: parent.width
        height: Style.space(44)
        spacing: Style.space(8)

        readonly property int btnW: Math.floor((width - spacing) / 2)

        Rectangle {
          width: parent.btnW
          height: parent.height
          radius: drawer.cardRadius
          color: styleBtnMouse.containsMouse ? drawer.accentSoft : drawer.cardSurface
          border.width: 1
          border.color: styleBtnMouse.containsMouse ? Util.alpha(drawer.accent, 0.5) : drawer.outlineSubtle

          Row {
            anchors.centerIn: parent
            spacing: Style.space(7)

            PlainText {
              anchors.verticalCenter: parent.verticalCenter
              text: "󰔎"
              color: drawer.accent
              font.pixelSize: Style.font.icon
            }
            PlainText {
              anchors.verticalCenter: parent.verticalCenter
              text: drawer.strings.t("tools.styleStudio")
              color: drawer.fgPrimary
              font.pixelSize: Style.font.bodySmall
              font.bold: true
            }
          }

          MouseArea {
            id: styleBtnMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: tab.launchStyleStudio()
          }
        }

        Rectangle {
          width: parent.width - parent.btnW - parent.spacing
          height: parent.height
          radius: drawer.cardRadius
          color: sessBtnMouse.containsMouse ? drawer.urgentSoft : drawer.cardSurface
          border.width: 1
          border.color: sessBtnMouse.containsMouse ? Util.alpha(drawer.urgent, 0.5) : drawer.outlineSubtle

          Row {
            anchors.centerIn: parent
            spacing: Style.space(7)

            PlainText {
              anchors.verticalCenter: parent.verticalCenter
              text: "󰐥"
              color: drawer.urgent
              font.pixelSize: Style.font.icon
            }
            PlainText {
              anchors.verticalCenter: parent.verticalCenter
              text: drawer.strings.t("tools.session")
              color: drawer.fgPrimary
              font.pixelSize: Style.font.bodySmall
              font.bold: true
            }
          }

          MouseArea {
            id: sessBtnMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: tab.launchSessionOverlay()
          }
        }
      }
    }

    // ----------------------------------------- RIGHT: Capture & Recording
    Rectangle {
      width: toolsSplit.width - toolsSplit.colW - toolsSplit.spacing
      height: parent.height
      radius: drawer.cardRadius
      color: drawer.cardSurface
      border.width: 1
      border.color: drawer.outlineSubtle

      Column {
        anchors.fill: parent
        anchors.margins: Style.space(11)
        spacing: Style.space(9)

        PlainText {
          text: drawer.strings.t("tools.capture")
          color: drawer.fgMuted
          font.pixelSize: Style.font.caption
          font.bold: true
        }

        // 4 Capture Action Tiles
        Row {
          width: parent.width
          spacing: Style.space(6)
          readonly property real tileW: (width - spacing * 3) / 4

          CaptureBtn {
            width: parent.tileW
            icon: "󰄀"
            label: drawer.strings.t("tools.screenshot")
            onClicked: tab.launchScreenshot()
          }
          CaptureBtn {
            width: parent.tileW
            icon: "󰦨"
            label: drawer.strings.t("tools.ocr")
            onClicked: tab.launchOcr()
          }
          CaptureBtn {
            width: parent.tileW
            icon: "󰐲"
            label: drawer.strings.t("tools.qr")
            onClicked: tab.launchQrScan()
          }
          CaptureBtn {
            width: parent.tileW
            icon: "󰈋"
            label: drawer.strings.t("tools.colorPicker")
            onClicked: tab.launchColorPicker()
          }
        }

        // Record Button + Option Chips Row
        Item {
          width: parent.width
          height: Style.space(32)

          Rectangle {
            id: recActionBtn
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            height: Style.space(30)
            width: recBtnRow.implicitWidth + Style.space(18)
            radius: height / 2
            color: tab.recordingActive
              ? drawer.urgent
              : (recBtnMouse.containsMouse ? Qt.lighter(drawer.accent, 1.07) : drawer.accent)

            Row {
              id: recBtnRow
              anchors.centerIn: parent
              spacing: Style.space(6)

              PlainText {
                anchors.verticalCenter: parent.verticalCenter
                text: tab.recordingActive ? "󰓛" : "󰻃"
                color: tab.recordingActive ? drawer.onUrgent : drawer.onAccent
                font.pixelSize: Style.font.body
              }
              PlainText {
                anchors.verticalCenter: parent.verticalCenter
                text: tab.recordingStopping
                  ? drawer.strings.t("tools.recordStopping")
                  : (tab.recordingActive ? drawer.strings.t("tools.recordStop") : drawer.strings.t("tools.recordStart"))
                color: tab.recordingActive ? drawer.onUrgent : drawer.onAccent
                font.pixelSize: Style.font.caption
                font.bold: true
              }
            }

            MouseArea {
              id: recBtnMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: tab.recordingActive ? tab.stopRecording() : tab.startRecording()
            }
          }

          Row {
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(4)

            RecChip {
              label: drawer.strings.t("tools.optAudio")
              selected: tab.optDesktopAudio
              disabled: tab.recordingActive
              onToggled: tab.optDesktopAudio = !tab.optDesktopAudio
            }
            RecChip {
              label: drawer.strings.t("tools.optMic")
              selected: tab.optMicrophoneAudio
              disabled: tab.recordingActive
              onToggled: tab.optMicrophoneAudio = !tab.optMicrophoneAudio
            }
            RecChip {
              label: drawer.strings.t("tools.optFull")
              selected: tab.optFullscreen
              disabled: tab.recordingActive
              onToggled: tab.optFullscreen = !tab.optFullscreen
            }
          }
        }

        // Divider + Recent Recordings Header
        Rectangle {
          width: parent.width
          height: 1
          color: drawer.outlineSubtle
        }

        PlainText {
          text: drawer.strings.t("tools.recentRecordings")
          color: drawer.fgMuted
          font.pixelSize: Style.font.caption
          font.bold: true
        }

        // Recent ~/Videos Recordings List
        ListView {
          width: parent.width
          height: Math.max(60, parent.height - Style.space(156))
          clip: true
          spacing: Style.space(4)
          boundsBehavior: Flickable.StopAtBounds
          model: tab.recentRecordings

          delegate: Rectangle {
            required property var modelData
            readonly property bool pendingDelete: tab.confirmDeletePath === modelData.path

            width: ListView.view.width
            height: Style.space(30)
            radius: drawer.pillRadius
            color: recItemMouse.containsMouse ? drawer.cardSurfaceHigh : "transparent"

            Row {
              anchors.fill: parent
              anchors.leftMargin: Style.space(6)
              anchors.rightMargin: Style.space(4)
              spacing: Style.space(7)

              PlainText {
                anchors.verticalCenter: parent.verticalCenter
                text: "󰕧"
                color: drawer.accent
                font.pixelSize: Style.font.body
              }

              PlainText {
                width: Math.max(60, parent.width - Style.space(98))
                anchors.verticalCenter: parent.verticalCenter
                text: pendingDelete ? drawer.strings.t("tools.deleteConfirm") : modelData.name
                color: pendingDelete ? drawer.urgent : drawer.fgPrimary
                font.pixelSize: Style.font.caption
                font.bold: pendingDelete
                elide: Text.ElideMiddle
              }

              PlainText {
                width: Style.space(44)
                horizontalAlignment: Text.AlignRight
                anchors.verticalCenter: parent.verticalCenter
                text: tab.formatFileSize(modelData.size)
                color: drawer.fgMuted
                font.pixelSize: Math.max(9, Style.font.caption - 1)
              }

              Rectangle {
                width: Style.space(22)
                height: Style.space(22)
                radius: width / 2
                anchors.verticalCenter: parent.verticalCenter
                color: pendingDelete
                  ? drawer.urgentSoft
                  : (delMouse.containsMouse ? drawer.urgentSoft : "transparent")

                PlainText {
                  anchors.centerIn: parent
                  text: "󰆴"
                  color: (pendingDelete || delMouse.containsMouse) ? drawer.urgent : drawer.fgMuted
                  font.pixelSize: Style.font.caption
                }

                MouseArea {
                  id: delMouse
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: tab.requestDeleteRecording(modelData.path)
                }
              }
            }

            MouseArea {
              id: recItemMouse
              anchors.fill: parent
              anchors.rightMargin: Style.space(28)
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: tab.openRecording(modelData.path)
            }
          }

          PlainText {
            anchors.centerIn: parent
            visible: tab.recentRecordings.length === 0
            text: drawer.strings.t("tools.noRecordings")
            color: drawer.fgMuted
            font.pixelSize: Style.font.caption
          }
        }
      }
    }
  }
}
