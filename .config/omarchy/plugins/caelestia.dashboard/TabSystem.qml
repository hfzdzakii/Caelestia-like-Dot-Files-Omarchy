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

  readonly property string script: decodeURIComponent(String(Qt.resolvedUrl("scripts/system.py")).replace(/^file:\/\//, ""))

  // ------------------------------------------------ Performance Telemetry
  property int fanRpm: -1
  property int pkgTempC: 0
  property string cpuModel: ""
  property string batRate: ""
  property string batTime: ""
  property string batStateText: ""
  property string activeProfile: "balanced"
  property string sortBy: "cpu" // "cpu" | "mem"
  property var disks: []
  property var apps: []
  property bool loaded: false

  readonly property int effectiveTempC: pkgTempC > 0 ? pkgTempC : drawer.tempCelsius

  // ------------------------------------------------ Ending apps
  // First click arms a row, second click asks the app to quit. If it is still
  // there after forceAfterMs the row offers a force kill.
  readonly property int forceAfterMs: 5000
  property string armedKey: ""
  property var endedAt: ({}) // app key -> time of the quit request
  property double nowMs: 0

  onActiveChanged: {
    if (active) {
      poll()
    } else {
      armedKey = ""
      endedAt = ({})
    }
  }

  function poll() {
    nowMs = Date.now()
    if (!probeProc.running) probeProc.running = true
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
    armedKey = ""
    poll()
  }

  function rowState(app) {
    var asked = endedAt[app.key]
    if (asked !== undefined) return nowMs - asked >= forceAfterMs ? "force" : "ending"
    return armedKey === app.key ? "armed" : "idle"
  }

  function clickEnd(app) {
    var state = rowState(app)
    if (state === "ending") return
    if (state === "idle") {
      armedKey = app.key
      disarmTimer.restart()
      return
    }
    armedKey = ""
    var next = Object.assign({}, endedAt)
    next[app.key] = Date.now()
    endedAt = next
    nowMs = Date.now()
    Util.execArgv(state === "force"
      ? [script, "end", "--force"].concat(app.all)
      : [script, "end"].concat(app.roots))
    followupTimer.restart()
  }

  function gib(bytes, digits) {
    return Commons.I18n.formatNumber(bytes / 1073741824, digits) + " GB"
  }

  function memText(bytes) {
    return bytes >= 1073741824 ? gib(bytes, 1) : Commons.I18n.formatNumber(bytes / 1048576, 0) + " MB"
  }

  // Only polls while this tab is visible
  Timer {
    interval: 2200
    running: tab.active
    repeat: true
    onTriggered: tab.poll()
  }

  // Lets "Ending" turn into "Force kill" on time, not at the next poll
  Timer {
    interval: 500
    running: tab.active && Object.keys(tab.endedAt).length > 0
    repeat: true
    onTriggered: tab.nowMs = Date.now()
  }

  Timer {
    id: profileRefreshTimer
    interval: 350
    onTriggered: if (tab.active) tab.poll()
  }

  Timer {
    id: followupTimer
    interval: 500
    onTriggered: if (tab.active) tab.poll()
  }

  Timer {
    id: disarmTimer
    interval: 3500
    onTriggered: tab.armedKey = ""
  }

  Process {
    id: probeProc
    command: [tab.script, "probe", tab.sortBy]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          var d = JSON.parse(String(text || "{}"))
          tab.fanRpm = Number(d.fan)
          if (d.pkg > 0) tab.pkgTempC = d.pkg
          tab.cpuModel = String(d.cpuModel || "")
          tab.batRate = String(d.bat.rate || "")
          tab.batTime = String(d.bat.time || "")
          tab.batStateText = String(d.bat.state || "")
          tab.activeProfile = String(d.profile)
          tab.disks = d.disks
          // Forget quit requests of apps that are gone
          var pending = {}
          for (var i = 0; i < d.apps.length; i++) {
            var key = d.apps[i].key
            if (tab.endedAt[key] !== undefined) pending[key] = tab.endedAt[key]
          }
          tab.endedAt = pending
          tab.apps = d.apps
          tab.loaded = true
        } catch (e) {
          console.warn("caelestia.dashboard: system probe failed:", e)
        }
      }
    }
  }

  // ------------------------------------------------ Reusable parts
  component Card: Rectangle {
    radius: drawer.cardRadius
    color: drawer.cardSurface
    border.width: 1
    border.color: drawer.outlineSubtle
  }

  component Meter: Rectangle {
    id: meter
    property real ratio: 0
    property bool hot: false

    height: Style.space(5)
    radius: height / 2
    color: drawer.trackFill

    Rectangle {
      width: Math.max(height, parent.width * Math.max(0, Math.min(1, meter.ratio)))
      height: parent.height
      radius: height / 2
      color: meter.hot ? drawer.urgent : drawer.accent
      Behavior on width { NumberAnimation { duration: Style.duration(260); easing.type: Easing.OutCubic } }
    }
  }

  component StatCard: Card {
    id: stat
    property string icon: ""
    property string title: ""
    property string value: ""
    property string detail: ""
    property real ratio: 0
    property bool hot: false
    property bool dimmed: false

    height: parent.height

    Column {
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      anchors.margins: Style.space(12)
      spacing: Style.space(4)

      Row {
        spacing: Style.space(6)
        PlainText {
          text: stat.icon
          color: stat.hot ? drawer.urgent : (stat.dimmed ? drawer.fgMuted : drawer.accent)
          font.pixelSize: Style.font.body
        }
        PlainText {
          text: stat.title
          color: drawer.fgMuted
          font.pixelSize: Style.font.caption
          font.bold: true
        }
      }

      PlainText {
        width: parent.width
        text: stat.value
        color: stat.hot ? drawer.urgent : (stat.dimmed ? drawer.fgMuted : drawer.fgPrimary)
        font.pixelSize: Style.space(20)
        font.bold: true
        elide: Text.ElideRight
      }

      Meter {
        width: parent.width
        ratio: stat.ratio
        hot: stat.hot
        opacity: stat.dimmed ? 0.4 : 1.0
      }

      PlainText {
        width: parent.width
        text: stat.detail || " "
        color: drawer.fgMuted
        font.pixelSize: Math.max(9, Style.font.caption - 1)
        elide: Text.ElideRight
      }
    }
  }

  // =========================================================================
  // LAYOUT: stat cards, then apps on the left, power profile and disks right
  // =========================================================================
  Column {
    anchors.fill: parent
    spacing: Style.space(10)

    Row {
      id: statRow
      width: parent.width
      height: Style.space(100)
      spacing: Style.space(8)

      readonly property real cardW: (width - spacing * 4) / 5

      StatCard {
        width: statRow.cardW
        icon: "󰻠"
        title: drawer.strings.t("perf.cpu")
        value: drawer.cpuPercent + "%"
        ratio: drawer.cpuPercent / 100
        hot: drawer.cpuPercent >= 85
        detail: tab.cpuModel
      }

      StatCard {
        width: statRow.cardW
        icon: "󰍛"
        title: drawer.strings.t("perf.memory")
        value: drawer.memPercent + "%"
        ratio: drawer.memPercent / 100
        hot: drawer.memPercent >= 88
        detail: drawer.strings.t("perf.memDetail")
          .arg(Commons.I18n.formatNumber(drawer.memUsedGiB, 1))
          .arg(Commons.I18n.formatNumber(drawer.memTotalGiB, 0))
      }

      StatCard {
        width: statRow.cardW
        readonly property bool awake: drawer.gpuState === "active"
        icon: "󰢮"
        title: drawer.strings.t("perf.gpu")
        dimmed: !awake
        value: awake
          ? drawer.gpuPercent + "%"
          : drawer.strings.t(drawer.gpuState === "asleep" ? "perf.gpuAsleep" : "perf.gpuNone")
        ratio: awake ? drawer.gpuPercent / 100 : 0
        hot: awake && drawer.gpuTempCelsius >= 85
        detail: awake
          ? drawer.gpuTempCelsius + "°C · " + drawer.strings.t("perf.memDetail")
              .arg(Commons.I18n.formatNumber(drawer.gpuMemUsedGiB, 1))
              .arg(Commons.I18n.formatNumber(drawer.gpuMemTotalGiB, 0))
          : ""
      }

      StatCard {
        width: statRow.cardW
        icon: "󰔏"
        title: drawer.strings.t("perf.thermal")
        value: tab.effectiveTempC > 0 ? tab.effectiveTempC + "°C" : "--°C"
        ratio: tab.effectiveTempC / 100
        hot: tab.effectiveTempC >= 82
        detail: tab.fanRpm < 0 ? ""
          : (tab.fanRpm > 0
            ? drawer.strings.t("perf.fanRpm").arg(Commons.I18n.formatNumber(tab.fanRpm, 0))
            : drawer.strings.t("perf.fanSilent"))
      }

      StatCard {
        width: statRow.cardW
        icon: Helpers.batteryIconFor(drawer.batteryPercent, drawer.batteryStatus)
        title: {
          var state = tab.batStateText || String(drawer.batteryStatus || "").toLowerCase()
          if (!drawer.batteryAvailable || !state) return drawer.strings.t("perf.battery")
          return state.charAt(0).toUpperCase() + state.slice(1)
        }
        value: drawer.batteryAvailable ? drawer.batteryPercent + "%" : drawer.strings.t("perf.noBattery")
        ratio: drawer.batteryAvailable ? drawer.batteryPercent / 100 : 0
        hot: drawer.batteryAvailable && drawer.batteryPercent <= 20
          && String(drawer.batteryStatus).toLowerCase() !== "charging"
        detail: drawer.batteryAvailable
          ? [tab.batRate, tab.batTime].filter(function(part) { return part !== "" }).join(" · ")
          : ""
      }
    }

    Row {
      id: lowerRow
      width: parent.width
      height: parent.height - statRow.height - parent.spacing
      spacing: Style.space(10)

      readonly property real sideW: Math.round(width * 0.36)

      // ------------------------------------------- Running apps
      Card {
        width: lowerRow.width - lowerRow.sideW - lowerRow.spacing
        height: parent.height

        Item {
          id: appsHeader
          anchors.top: parent.top
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.margins: Style.space(10)
          anchors.leftMargin: Style.space(14)
          height: Style.space(22)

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
                id: sortPill
                required property var modelData
                readonly property bool isSel: tab.sortBy === modelData.id

                height: Style.space(22)
                width: sortLbl.implicitWidth + Style.space(18)
                radius: height / 2
                color: isSel ? drawer.accentSoft : drawer.cardSurfaceHigh
                border.width: 1
                border.color: isSel ? Util.alpha(drawer.accent, 0.55) : drawer.outlineSubtle

                PlainText {
                  id: sortLbl
                  anchors.centerIn: parent
                  text: sortPill.modelData.label
                  color: sortPill.isSel ? drawer.accent : drawer.fgMuted
                  font.pixelSize: Math.max(9, Style.font.caption - 1)
                  font.bold: sortPill.isSel
                }

                MouseArea {
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  onClicked: tab.setSortBy(sortPill.modelData.id)
                }
              }
            }
          }
        }

        PlainText {
          anchors.centerIn: parent
          visible: !tab.loaded
          text: drawer.strings.t("perf.loading")
          color: drawer.fgMuted
          font.pixelSize: Style.font.caption
        }

        // The row count is fixed so refreshing never resets the scroll position.
        ListView {
          id: appList
          anchors.top: appsHeader.bottom
          anchors.topMargin: Style.space(6)
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.bottom: parent.bottom
          anchors.leftMargin: Style.space(8)
          anchors.rightMargin: Style.space(8)
          anchors.bottomMargin: Style.space(8)
          clip: true
          spacing: Style.space(2)
          boundsBehavior: Flickable.StopAtBounds
          model: tab.apps.length

          delegate: Rectangle {
            id: appRow
            required property int index
            readonly property var app: tab.apps[index] || ({ key: "", name: "", count: 0, cpu: 0, mem: 0, locked: true, roots: [], all: [] })
            readonly property string state_: tab.rowState(app)

            width: ListView.view.width
            height: Style.space(30)
            radius: Style.space(8)
            color: rowHover.hovered ? drawer.cardSurfaceHigh : "transparent"

            HoverHandler { id: rowHover }

            Row {
              anchors.left: parent.left
              anchors.leftMargin: Style.space(8)
              anchors.right: cpuText.left
              anchors.rightMargin: Style.space(8)
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.space(6)

              PlainText {
                width: Math.min(implicitWidth, parent.width - countText.width - parent.spacing)
                text: appRow.state_ === "armed"
                  ? drawer.strings.t("perf.endConfirm").arg(appRow.app.name)
                  : (appRow.state_ === "ending" ? drawer.strings.t("perf.ending") + " " + appRow.app.name : appRow.app.name)
                color: appRow.state_ === "armed" ? drawer.urgent
                  : (appRow.state_ === "ending" ? drawer.fgMuted : drawer.fgPrimary)
                font.pixelSize: Style.font.caption
                font.bold: true
                elide: Text.ElideRight
              }
              PlainText {
                id: countText
                visible: appRow.app.count > 1 && appRow.state_ === "idle"
                text: "×" + appRow.app.count
                color: drawer.fgMuted
                font.pixelSize: Math.max(9, Style.font.caption - 1)
              }
            }

            PlainText {
              id: cpuText
              width: Style.space(58)
              anchors.right: memLabel.left
              anchors.verticalCenter: parent.verticalCenter
              horizontalAlignment: Text.AlignRight
              text: Commons.I18n.formatNumber(appRow.app.cpu, 1) + "%"
              color: tab.sortBy === "cpu" ? drawer.accent : drawer.fgMuted
              font.pixelSize: Style.font.caption
              font.bold: tab.sortBy === "cpu"
            }

            PlainText {
              id: memLabel
              width: Style.space(74)
              anchors.right: endSlot.left
              anchors.rightMargin: Style.space(6)
              anchors.verticalCenter: parent.verticalCenter
              horizontalAlignment: Text.AlignRight
              text: tab.memText(appRow.app.mem)
              color: tab.sortBy === "mem" ? drawer.accent : drawer.fgMuted
              font.pixelSize: Style.font.caption
              font.bold: tab.sortBy === "mem"
            }

            Item {
              id: endSlot
              anchors.right: parent.right
              anchors.rightMargin: Style.space(4)
              anchors.verticalCenter: parent.verticalCenter
              width: appRow.state_ === "force" ? endButton.width : Style.space(24)
              height: parent.height

              Rectangle {
                id: endButton
                visible: !appRow.app.locked && appRow.state_ !== "ending"
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                height: Style.space(22)
                width: appRow.state_ === "force" ? forceLabel.implicitWidth + Style.space(16) : height
                radius: height / 2
                color: appRow.state_ === "force" ? drawer.urgent
                  : (endMouse.containsMouse || appRow.state_ === "armed" ? drawer.urgentSoft : "transparent")

                PlainText {
                  id: forceLabel
                  anchors.centerIn: parent
                  text: appRow.state_ === "force" ? drawer.strings.t("perf.forceKill") : "󰅖"
                  color: appRow.state_ === "force" ? drawer.onUrgent
                    : (endMouse.containsMouse || appRow.state_ === "armed" ? drawer.urgent : drawer.fgMuted)
                  font.pixelSize: Style.font.caption
                  font.bold: appRow.state_ === "force"
                }

                MouseArea {
                  id: endMouse
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: tab.clickEnd(appRow.app)
                }
              }
            }
          }
        }
      }

      Column {
        width: lowerRow.sideW
        height: parent.height
        spacing: Style.space(10)

        // ------------------------------------------- Power profile
        Card {
          id: powerCard
          width: parent.width
          height: Style.space(132)

          Column {
            anchors.fill: parent
            anchors.margins: Style.space(10)
            spacing: Style.space(5)

            PlainText {
              leftPadding: Style.space(4)
              height: Style.space(16)
              text: drawer.strings.t("perf.powerProfile")
              color: drawer.fgMuted
              font.pixelSize: Style.font.caption
              font.bold: true
            }

            Repeater {
              model: [
                { id: "power-saver", icon: "󰌪", label: drawer.strings.t("perf.profilePowerSaver") },
                { id: "balanced", icon: "󰊚", label: drawer.strings.t("perf.profileBalanced") },
                { id: "performance", icon: "󰓅", label: drawer.strings.t("perf.profilePerformance") }
              ]

              Rectangle {
                id: profile
                required property var modelData
                readonly property bool selected: tab.activeProfile === modelData.id

                width: parent.width
                height: Style.space(27)
                radius: height / 2
                color: selected ? drawer.accent
                  : (profMouse.containsMouse ? drawer.accentSoft : drawer.cardSurfaceHigh)

                Behavior on color { ColorAnimation { duration: Style.duration(130); easing.type: Easing.OutCubic } }

                Row {
                  anchors.left: parent.left
                  anchors.leftMargin: Style.space(12)
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: Style.space(8)

                  PlainText {
                    anchors.verticalCenter: parent.verticalCenter
                    text: profile.modelData.icon
                    color: profile.selected ? drawer.onAccent : drawer.accent
                    font.pixelSize: Style.font.body
                  }
                  PlainText {
                    anchors.verticalCenter: parent.verticalCenter
                    text: profile.modelData.label
                    color: profile.selected ? drawer.onAccent : drawer.fgPrimary
                    font.pixelSize: Style.font.caption
                    font.bold: profile.selected
                  }
                }

                MouseArea {
                  id: profMouse
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: tab.setPowerProfile(profile.modelData.id)
                }
              }
            }
          }
        }

        // ------------------------------------------- Storage
        Card {
          width: parent.width
          height: parent.height - powerCard.height - parent.spacing

          PlainText {
            id: storageTitle
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.topMargin: Style.space(12)
            anchors.leftMargin: Style.space(14)
            text: drawer.strings.t("perf.storage")
            color: drawer.fgMuted
            font.pixelSize: Style.font.caption
            font.bold: true
          }

          ListView {
            anchors.top: storageTitle.bottom
            anchors.topMargin: Style.space(6)
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.leftMargin: Style.space(6)
            anchors.rightMargin: Style.space(6)
            anchors.bottomMargin: Style.space(8)
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            model: tab.disks

            delegate: Rectangle {
              id: diskRow
              required property var modelData
              readonly property real ratio: modelData.used / modelData.total

              width: ListView.view.width
              height: Style.space(52)
              radius: drawer.pillRadius
              color: diskMouse.containsMouse ? drawer.cardSurfaceHigh : "transparent"

              Column {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.margins: Style.space(8)
                anchors.verticalCenter: parent.verticalCenter
                spacing: Style.space(4)

                Item {
                  width: parent.width
                  height: diskName.implicitHeight

                  PlainText {
                    id: diskName
                    anchors.left: parent.left
                    anchors.right: diskPercent.left
                    text: "󰋊  " + (diskRow.modelData.mount === "/"
                      ? drawer.strings.t("perf.diskSystem")
                      : diskRow.modelData.mount.split("/").pop())
                    color: drawer.fgPrimary
                    font.pixelSize: Style.font.caption
                    font.bold: true
                    elide: Text.ElideRight
                  }
                  PlainText {
                    id: diskPercent
                    anchors.right: parent.right
                    text: Math.round(diskRow.ratio * 100) + "%"
                    color: diskRow.ratio >= 0.9 ? drawer.urgent : drawer.fgPrimary
                    font.pixelSize: Style.font.caption
                    font.bold: true
                  }
                }

                Meter {
                  width: parent.width
                  ratio: diskRow.ratio
                  hot: diskRow.ratio >= 0.9
                }

                PlainText {
                  width: parent.width
                  text: drawer.strings.t("perf.diskFree")
                    .arg(tab.gib(diskRow.modelData.free, diskRow.modelData.total < 1e11 ? 1 : 0))
                    .arg(tab.gib(diskRow.modelData.total, diskRow.modelData.total < 1e11 ? 1 : 0))
                  color: drawer.fgMuted
                  font.pixelSize: Math.max(9, Style.font.caption - 1)
                  elide: Text.ElideRight
                }
              }

              MouseArea {
                id: diskMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: drawer.dismissAndLaunch(["xdg-open", diskRow.modelData.mount])
              }
            }
          }
        }
      }
    }
  }
}
