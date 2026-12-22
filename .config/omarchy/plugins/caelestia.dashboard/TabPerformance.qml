import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import "DrawerHelpers.js" as Helpers

Item {
  id: tab

  required property var drawer
  property bool active: false

  // ------------------------------------------------ Performance Telemetry
  property int fanRpm: -1
  property bool fanAvailable: false
  property int pkgTempC: 0
  property string batRate: ""
  property string batTime: ""
  property string batStateText: ""
  property string activeProfile: "balanced"
  property string sortBy: "cpu" // "cpu" | "mem"
  property var topProcesses: []

  onActiveChanged: {
    if (active) pollPerformance()
  }

  function pollPerformance() {
    if (!perfProc.running) perfProc.running = true
  }

  function setPowerProfile(profile) {
    if (!profile) return
    activeProfile = profile
    Util.execArgv(["powerprofilesctl", "set", profile])
    profileRefreshTimer.restart()
  }

  function setSortBy(mode) {
    if (sortBy === mode) return
    sortBy = mode
    pollPerformance()
  }

  // Only polls while the Performance tab is visible — 0% CPU when closed!
  Timer {
    interval: 2200
    running: tab.active
    repeat: true
    onTriggered: tab.pollPerformance()
  }

  Timer {
    id: profileRefreshTimer
    interval: 350
    repeat: false
    onTriggered: if (tab.active) tab.pollPerformance()
  }

  Process {
    id: perfProc
    command: [
      "python3", "-c",
      "import json, re, subprocess\n" +
      "def run(cmd):\n" +
      "    try:\n" +
      "        r = subprocess.run(cmd, capture_output=True, text=True, timeout=3)\n" +
      "        return r.stdout or ''\n" +
      "    except Exception:\n" +
      "        return ''\n" +
      "sens = run(['sensors'])\n" +
      "fan = -1\n" +
      "for m in re.finditer(r'fan\\d+:\\s*(\\d+)\\s*RPM', sens):\n" +
      "    val = int(m.group(1))\n" +
      "    if fan < 0 or val > fan: fan = val\n" +
      "pkg = -1\n" +
      "pm = re.search(r'Package id \\d+:\\s*\\+?([0-9.]+)', sens)\n" +
      "if pm:\n" +
      "    pkg = int(round(float(pm.group(1))))\n" +
      "bat = {}\n" +
      "for line in run(['omarchy-battery-status', '--shell']).splitlines():\n" +
      "    if '\\t' in line:\n" +
      "        k, v = line.split('\\t', 1)\n" +
      "        bat[k.strip()] = v.strip()\n" +
      "prof = run(['powerprofilesctl', 'get']).strip() or 'balanced'\n" +
      "sort_flag = '--sort=-pmem' if '" + tab.sortBy + "' == 'mem' else '--sort=-pcpu'\n" +
      "procs = []\n" +
      "for line in run(['ps', '-eo', 'pid=,comm=,pcpu=,pmem=', sort_flag]).splitlines():\n" +
      "    parts = line.strip().split()\n" +
      "    if len(parts) < 4: continue\n" +
      "    name = parts[1][:26]\n" +
      "    if name == 'ps': continue\n" +
      "    procs.append({'pid': parts[0], 'name': name, 'cpu': parts[2], 'mem': parts[3]})\n" +
      "    if len(procs) >= 5: break\n" +
      "print(json.dumps({'fan': fan, 'pkg': pkg, 'bat': bat, 'profile': prof, 'procs': procs}))\n"
    ]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          var d = JSON.parse(String(text || "{}"))
          if (typeof d.fan === "number" && d.fan >= 0) {
            tab.fanRpm = d.fan
            tab.fanAvailable = true
          } else {
            tab.fanAvailable = false
          }
          if (typeof d.pkg === "number" && d.pkg > 0) tab.pkgTempC = d.pkg
          if (d.bat && typeof d.bat === "object") {
            tab.batRate = String(d.bat.rate || "")
            tab.batTime = String(d.bat.time || "")
            tab.batStateText = String(d.bat.state || "")
          }
          if (d.profile) tab.activeProfile = String(d.profile)
          if (Array.isArray(d.procs)) tab.topProcesses = d.procs
        } catch (e) {}
      }
    }
  }

  readonly property int effectiveTempC: pkgTempC > 0 ? pkgTempC : drawer.tempCelsius

  // =========================================================================
  // PERFORMANCE LAYOUT: 4 Telemetry Cards -> Power Profiles -> Top Processes
  // =========================================================================
  Column {
    anchors.fill: parent
    spacing: Style.space(10)

    // ------------------------------------------- ROW 1: 4 Telemetry Cards
    Row {
      width: parent.width
      height: Style.space(86)
      spacing: Style.space(8)

      readonly property real cardW: (width - spacing * 3) / 4

      // Card 1: CPU
      Rectangle {
        width: parent.cardW
        height: parent.height
        radius: drawer.cardRadius
        color: drawer.cardSurface
        border.width: 1
        border.color: drawer.outlineSubtle

        Column {
          anchors.fill: parent
          anchors.margins: Style.space(10)
          anchors.topMargin: Style.space(7)
          anchors.bottomMargin: Style.space(7)
          spacing: Style.space(2)

          Row {
            width: parent.width
            spacing: Style.space(5)
            PlainText { text: "󰻠"; color: drawer.accent; font.pixelSize: Style.font.body }
            PlainText { text: drawer.strings.t("perf.cpu"); color: drawer.fgMuted; font.pixelSize: Style.font.caption; font.bold: true }
          }

          PlainText {
            text: drawer.cpuPercent + "%"
            color: drawer.cpuPercent >= 85 ? drawer.urgent : drawer.fgPrimary
            font.pixelSize: Style.space(20)
            font.bold: true
          }

          Rectangle {
            width: parent.width
            height: Style.space(5)
            radius: height / 2
            color: drawer.trackFill

            Rectangle {
              width: Math.max(height, parent.width * Math.min(1.0, drawer.cpuPercent / 100.0))
              height: parent.height
              radius: height / 2
              color: drawer.cpuPercent >= 85 ? drawer.urgent : drawer.accent
              Behavior on width { NumberAnimation { duration: Style.duration(260); easing.type: Easing.OutCubic } }
            }
          }

          PlainText {
            width: parent.width
            text: "i7-12650H"
            color: drawer.fgMuted
            font.pixelSize: Math.max(9, Style.font.caption - 1)
            elide: Text.ElideRight
          }
        }
      }

      // Card 2: Memory
      Rectangle {
        width: parent.cardW
        height: parent.height
        radius: drawer.cardRadius
        color: drawer.cardSurface
        border.width: 1
        border.color: drawer.outlineSubtle

        Column {
          anchors.fill: parent
          anchors.margins: Style.space(10)
          anchors.topMargin: Style.space(7)
          anchors.bottomMargin: Style.space(7)
          spacing: Style.space(2)

          Row {
            width: parent.width
            spacing: Style.space(5)
            PlainText { text: "󰍛"; color: drawer.accent; font.pixelSize: Style.font.body }
            PlainText { text: drawer.strings.t("perf.memory"); color: drawer.fgMuted; font.pixelSize: Style.font.caption; font.bold: true }
          }

          PlainText {
            text: drawer.memPercent + "%"
            color: drawer.memPercent >= 88 ? drawer.urgent : drawer.fgPrimary
            font.pixelSize: Style.space(20)
            font.bold: true
          }

          Rectangle {
            width: parent.width
            height: Style.space(5)
            radius: height / 2
            color: drawer.trackFill

            Rectangle {
              width: Math.max(height, parent.width * Math.min(1.0, drawer.memPercent / 100.0))
              height: parent.height
              radius: height / 2
              color: drawer.memPercent >= 88 ? drawer.urgent : drawer.accent
              Behavior on width { NumberAnimation { duration: Style.duration(260); easing.type: Easing.OutCubic } }
            }
          }

          PlainText {
            width: parent.width
            text: drawer.strings.t("perf.memDetail")
              .arg(Commons.I18n.formatNumber(drawer.memUsedGiB, 1))
              .arg(Commons.I18n.formatNumber(drawer.memTotalGiB, 0))
            color: drawer.fgMuted
            font.pixelSize: Math.max(9, Style.font.caption - 1)
            elide: Text.ElideRight
          }
        }
      }

      // Card 3: Thermal & Fan
      Rectangle {
        width: parent.cardW
        height: parent.height
        radius: drawer.cardRadius
        color: drawer.cardSurface
        border.width: 1
        border.color: drawer.outlineSubtle

        Column {
          anchors.fill: parent
          anchors.margins: Style.space(10)
          anchors.topMargin: Style.space(7)
          anchors.bottomMargin: Style.space(7)
          spacing: Style.space(2)

          Row {
            width: parent.width
            spacing: Style.space(5)
            PlainText { text: "󰔏"; color: tab.effectiveTempC >= 82 ? drawer.urgent : drawer.accent; font.pixelSize: Style.font.body }
            PlainText { text: drawer.strings.t("perf.thermal"); color: drawer.fgMuted; font.pixelSize: Style.font.caption; font.bold: true }
          }

          PlainText {
            text: tab.effectiveTempC > 0 ? (tab.effectiveTempC + "°C") : "--°C"
            color: tab.effectiveTempC >= 82 ? drawer.urgent : drawer.fgPrimary
            font.pixelSize: Style.space(20)
            font.bold: true
          }

          Row {
            spacing: Style.space(4)
            PlainText {
              anchors.verticalCenter: parent.verticalCenter
              text: "󰈐"
              color: drawer.accent
              font.pixelSize: Style.font.caption
            }
            PlainText {
              anchors.verticalCenter: parent.verticalCenter
              text: tab.fanAvailable
                ? (tab.fanRpm > 0
                    ? drawer.strings.t("perf.fanRpm").arg(Commons.I18n.formatNumber(tab.fanRpm, 0))
                    : drawer.strings.t("perf.fanSilent"))
                : "-- RPM"
              color: drawer.fgPrimary
              font.pixelSize: Math.max(9, Style.font.caption - 1)
              font.bold: true
            }
          }
        }
      }

      // Card 4: Battery Detail
      Rectangle {
        width: parent.cardW
        height: parent.height
        radius: drawer.cardRadius
        color: drawer.cardSurface
        border.width: 1
        border.color: drawer.outlineSubtle

        readonly property bool isLow: drawer.batteryAvailable && drawer.batteryPercent <= 20 && String(drawer.batteryStatus).toLowerCase() !== "charging"

        Column {
          anchors.fill: parent
          anchors.margins: Style.space(10)
          anchors.topMargin: Style.space(7)
          anchors.bottomMargin: Style.space(7)
          spacing: Style.space(2)

          Row {
            width: parent.width
            spacing: Style.space(5)
            PlainText {
              text: Helpers.batteryIconFor(drawer.batteryPercent, drawer.batteryStatus)
              color: parent.parent.isLow ? drawer.urgent : drawer.accent
              font.pixelSize: Style.font.body
            }
            PlainText {
              text: {
                if (!drawer.batteryAvailable) return drawer.strings.t("perf.battery")
                var st = tab.batStateText || String(drawer.batteryStatus || "").toLowerCase()
                if (!st) return drawer.strings.t("perf.battery")
                return st.charAt(0).toUpperCase() + st.slice(1)
              }
              color: drawer.fgMuted
              font.pixelSize: Style.font.caption
              font.bold: true
            }
          }

          PlainText {
            text: drawer.batteryAvailable ? (drawer.batteryPercent + "%") : drawer.strings.t("perf.noBattery")
            color: parent.isLow ? drawer.urgent : drawer.fgPrimary
            font.pixelSize: Style.space(20)
            font.bold: true
          }

          PlainText {
            width: parent.width
            text: {
              if (!drawer.batteryAvailable) return ""
              var parts = []
              if (tab.batRate) parts.push(tab.batRate)
              if (tab.batTime) parts.push(tab.batTime)
              return parts.join(" · ") || drawer.strings.t("perf.battery")
            }
            color: drawer.fgMuted
            font.pixelSize: Math.max(9, Style.font.caption - 1)
            elide: Text.ElideRight
          }
        }
      }
    }

    // ------------------------------------------- ROW 2: Power Profile Switcher
    Rectangle {
      width: parent.width
      height: Style.space(46)
      radius: drawer.cardRadius
      color: drawer.cardSurface
      border.width: 1
      border.color: drawer.outlineSubtle

      Row {
        anchors.fill: parent
        anchors.leftMargin: Style.space(12)
        anchors.rightMargin: Style.space(10)
        spacing: Style.space(10)

        PlainText {
          anchors.verticalCenter: parent.verticalCenter
          text: drawer.strings.t("perf.powerProfile")
          color: drawer.fgMuted
          font.pixelSize: Style.font.caption
          font.bold: true
          width: Style.space(96)
        }

        Row {
          anchors.verticalCenter: parent.verticalCenter
          width: parent.width - Style.space(106)
          height: Style.space(30)
          spacing: Style.space(6)

          readonly property real pillW: (width - spacing * 2) / 3

          Repeater {
            model: [
              { id: "power-saver", icon: "󰌪", label: drawer.strings.t("perf.profilePowerSaver") },
              { id: "balanced", icon: "󰊚", label: drawer.strings.t("perf.profileBalanced") },
              { id: "performance", icon: "󰓅", label: drawer.strings.t("perf.profilePerformance") }
            ]

            Rectangle {
              required property var modelData
              readonly property bool selected: tab.activeProfile === modelData.id

              width: parent.pillW
              height: parent.height
              radius: height / 2
              color: selected
                ? drawer.accent
                : (profMouse.containsMouse ? drawer.accentSoft : drawer.cardSurfaceHigh)
              border.width: 1
              border.color: selected
                ? drawer.accent
                : (profMouse.containsMouse ? Util.alpha(drawer.accent, 0.45) : drawer.outlineSubtle)

              Behavior on color { ColorAnimation { duration: Style.duration(130); easing.type: Easing.OutCubic } }

              Row {
                anchors.centerIn: parent
                spacing: Style.space(6)

                PlainText {
                  anchors.verticalCenter: parent.verticalCenter
                  text: modelData.icon
                  color: selected ? drawer.onAccent : drawer.accent
                  font.pixelSize: Style.font.body
                }
                PlainText {
                  anchors.verticalCenter: parent.verticalCenter
                  text: modelData.label
                  color: selected ? drawer.onAccent : drawer.fgPrimary
                  font.pixelSize: Style.font.caption
                  font.bold: selected
                }
              }

              MouseArea {
                id: profMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: tab.setPowerProfile(modelData.id)
              }
            }
          }
        }
      }
    }

    // ------------------------------------------- ROW 3: Top Processes
    Rectangle {
      width: parent.width
      height: Math.max(100, parent.height - Style.space(86) - Style.space(46) - Style.space(20))
      radius: drawer.cardRadius
      color: drawer.cardSurface
      border.width: 1
      border.color: drawer.outlineSubtle

      Column {
        anchors.fill: parent
        anchors.margins: Style.space(8)
        spacing: Style.space(4)

        // Header + Sort Toggle
        Item {
          id: processHeader
          width: parent.width
          height: Style.space(20)

          PlainText {
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            text: drawer.strings.t("perf.topProcesses")
            color: drawer.fgMuted
            font.pixelSize: Style.font.caption
            font.bold: true
          }

          Row {
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(5)

            Repeater {
              model: [
                { id: "cpu", label: drawer.strings.t("perf.sortCpu") },
                { id: "mem", label: drawer.strings.t("perf.sortMem") }
              ]

              Rectangle {
                required property var modelData
                readonly property bool isSel: tab.sortBy === modelData.id

                height: Style.space(20)
                width: sortLbl.implicitWidth + Style.space(14)
                radius: height / 2
                color: isSel ? drawer.accentSoft : drawer.cardSurfaceHigh
                border.width: 1
                border.color: isSel ? Util.alpha(drawer.accent, 0.55) : drawer.outlineSubtle

                PlainText {
                  id: sortLbl
                  anchors.centerIn: parent
                  text: modelData.label
                  color: isSel ? drawer.accent : drawer.fgMuted
                  font.pixelSize: Math.max(9, Style.font.caption - 1)
                  font.bold: isSel
                }

                MouseArea {
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  onClicked: tab.setSortBy(modelData.id)
                }
              }
            }
          }
        }

        // Process Rows: five rows share whatever height the card has left
        Column {
          id: processRows
          width: parent.width
          height: parent.height - processHeader.height - parent.spacing
          spacing: Style.space(2)
          readonly property real rowH: Math.floor((height - spacing * 4) / 5)

          Repeater {
            model: tab.topProcesses

            Rectangle {
              required property var modelData
              required property int index

              width: parent.width
              height: processRows.rowH
              radius: Style.space(6)
              color: index % 2 === 0 ? drawer.cardSurfaceHigh : "transparent"

              Row {
                anchors.fill: parent
                anchors.leftMargin: Style.space(8)
                anchors.rightMargin: Style.space(8)
                spacing: Style.space(8)

                PlainText {
                  width: Style.space(54)
                  anchors.verticalCenter: parent.verticalCenter
                  text: "#" + modelData.pid
                  color: drawer.fgMuted
                  font.pixelSize: Math.max(9, Style.font.caption - 1)
                }

                PlainText {
                  width: Math.max(100, parent.width - Style.space(184))
                  anchors.verticalCenter: parent.verticalCenter
                  text: modelData.name
                  color: drawer.fgPrimary
                  font.pixelSize: Style.font.caption
                  font.bold: true
                  elide: Text.ElideRight
                }

                PlainText {
                  width: Style.space(54)
                  horizontalAlignment: Text.AlignRight
                  anchors.verticalCenter: parent.verticalCenter
                  text: modelData.cpu + "% CPU"
                  color: tab.sortBy === "cpu" ? drawer.accent : drawer.fgMuted
                  font.pixelSize: Math.max(9, Style.font.caption - 1)
                  font.bold: tab.sortBy === "cpu"
                }

                PlainText {
                  width: Style.space(54)
                  horizontalAlignment: Text.AlignRight
                  anchors.verticalCenter: parent.verticalCenter
                  text: modelData.mem + "% RAM"
                  color: tab.sortBy === "mem" ? drawer.accent : drawer.fgMuted
                  font.pixelSize: Math.max(9, Style.font.caption - 1)
                  font.bold: tab.sortBy === "mem"
                }
              }
            }
          }
        }
      }
    }
  }
}
