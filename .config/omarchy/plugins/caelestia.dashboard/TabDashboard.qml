import QtQuick
import qs.Commons
import qs.Commons as Commons
import "DrawerHelpers.js" as Helpers

Item {
  id: tab

  required property var drawer
  property bool active: false

  property int calendarMonthOffset: 0
  property bool thirdBarBatteryMode: drawer.batteryAvailable && String(drawer.batteryStatus).toLowerCase() === "discharging"

  readonly property var displayedMonthDate: {
    var base = drawer.nowDate || new Date()
    return new Date(base.getFullYear(), base.getMonth() + calendarMonthOffset, 1)
  }
  readonly property int displayYear: displayedMonthDate.getFullYear()
  readonly property int displayMonth: displayedMonthDate.getMonth()
  readonly property var calendarCells: Helpers.buildCalendarCells(displayYear, displayMonth, drawer.nowDate)
  readonly property var weekdayNames: ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]

  readonly property string hourStr: {
    var d = drawer.nowDate || new Date()
    var h = d.getHours()
    return h < 10 ? "0" + h : String(h)
  }
  readonly property string minuteStr: {
    var d = drawer.nowDate || new Date()
    var m = d.getMinutes()
    return m < 10 ? "0" + m : String(m)
  }
  readonly property string shortDayStr: {
    var d = drawer.nowDate || new Date()
    return d.toLocaleDateString(drawer.activeLocale, "ddd, d")
  }

  readonly property string gpuSummary: {
    if (drawer.gpuState !== "active") return drawer.strings.t("dashboard.gpuAsleep")
    var text = drawer.strings.t("dashboard.gpuDetail")
      .arg(drawer.gpuTempCelsius)
      .arg(Commons.I18n.formatNumber(drawer.gpuMemUsedGiB, 1))
      .arg(Commons.I18n.formatNumber(drawer.gpuMemTotalGiB, 0))
    if (drawer.gpuPowerW >= 0) text += " · " + Commons.I18n.formatNumber(drawer.gpuPowerW, 0) + " W"
    return text
  }

  // Mini visualizer samples (14 evenly sampled bands from the 22-band spectrum)
  readonly property var miniBands: [0, 1, 3, 4, 6, 8, 9, 11, 13, 14, 16, 18, 19, 21]

  Row {
    id: mainRow
    anchors.fill: parent
    spacing: Style.space(10)

    readonly property int leftWidth: Math.round((width - spacing) * 0.675)
    readonly property int rightWidth: width - spacing - leftWidth

    // =========================================================================
    // LEFT AREA (Weather + Profile on Top, Clock + Calendar + 3 Bars on Bottom)
    // =========================================================================
    Column {
      id: leftCol
      width: mainRow.leftWidth
      height: parent.height
      spacing: Style.space(10)

      readonly property int topRowHeight: Style.space(98)
      readonly property int bottomRowHeight: Math.max(150, height - topRowHeight - spacing)

      // ----------------------------------------------------------- Top Row
      Row {
        width: parent.width
        height: leftCol.topRowHeight
        spacing: Style.space(10)

        readonly property int weatherWidth: Math.round((width - spacing) * 0.39)
        readonly property int profileWidth: width - spacing - weatherWidth

        // ---- Weather Card (Open-Meteo) ----
        Rectangle {
          width: parent.weatherWidth
          height: parent.height
          radius: drawer.cardRadius
          color: weatherMouse.containsMouse ? drawer.cardSurfaceHigh : drawer.cardSurface
          border.width: 1
          border.color: weatherMouse.containsMouse ? Util.alpha(drawer.accent, 0.35) : drawer.outlineSubtle

          Behavior on color { ColorAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic } }

          Row {
            anchors.centerIn: parent
            width: parent.width - Style.space(20)
            spacing: Style.space(10)

            PlainText {
              anchors.verticalCenter: parent.verticalCenter
              text: drawer.weatherReady ? drawer.weatherIcon : ""
              color: drawer.accent
              font.pixelSize: Style.space(34)
            }

            Column {
              anchors.verticalCenter: parent.verticalCenter
              width: Math.max(40, parent.width - Style.space(44))
              spacing: Style.space(1)

              PlainText {
                width: parent.width
                text: drawer.weatherReady
                  ? (Commons.I18n.formatNumber(drawer.weatherTempC, 0) + "°C")
                  : "--°C"
                color: drawer.fgPrimary
                font.pixelSize: Style.space(20)
                font.bold: true
                elide: Text.ElideRight
              }

              PlainText {
                width: parent.width
                text: drawer.weatherLoading
                  ? drawer.strings.t("dashboard.weatherLoading")
                  : (drawer.weatherReady ? drawer.weatherCondition : drawer.strings.t("dashboard.weatherUnavailable"))
                color: drawer.fgPrimary
                font.pixelSize: Style.font.caption
                elide: Text.ElideRight
              }

              PlainText {
                width: parent.width
                text: drawer.planner.placeName
                  + (drawer.weatherReady && drawer.weatherHumidity >= 0 ? (" · " + drawer.weatherHumidity + "%") : "")
                color: drawer.fgMuted
                font.pixelSize: Math.max(9, Style.font.caption - 1)
                elide: Text.ElideRight
              }
            }
          }

          MouseArea {
            id: weatherMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: { drawer.planner.refreshPlace(); drawer.refreshWeather(true) }
          }
        }

        // ---- Profile & System Card ----
        Rectangle {
          width: parent.profileWidth
          height: parent.height
          radius: drawer.cardRadius
          color: drawer.cardSurface
          border.width: 1
          border.color: drawer.outlineSubtle

          Row {
            anchors.fill: parent
            anchors.leftMargin: Style.space(14)
            anchors.rightMargin: Style.space(12)
            spacing: Style.space(14)

            CircularImage {
              width: Style.space(62)
              height: Style.space(62)
              anchors.verticalCenter: parent.verticalCenter
              sourceUrl: drawer.faceFileExists ? Util.fileUrl(drawer.home + "/.face") : ""
              fallbackText: drawer.userName.length > 0 ? drawer.userName.charAt(0).toUpperCase() : "O"
              fallbackBg: drawer.accentSoft
              fallbackFg: drawer.accent
              fallbackPixelSize: Style.space(26)
              borderColor: Util.alpha(drawer.accent, 0.55)
              borderWidth: 1.5
            }

            Column {
              anchors.verticalCenter: parent.verticalCenter
              width: Math.max(80, parent.width - Style.space(76))
              spacing: Style.space(5)

              Row {
                width: parent.width
                spacing: Style.space(8)

                PlainText {
                  width: Style.space(15)
                  horizontalAlignment: Text.AlignHCenter
                  anchors.verticalCenter: parent.verticalCenter
                  text: "󰣇"
                  color: drawer.accent
                  font.pixelSize: Style.font.body
                }
                PlainText {
                  width: parent.width - Style.space(23)
                  anchors.verticalCenter: parent.verticalCenter
                  text: drawer.strings.t("dashboard.osLabel")
                  color: drawer.fgPrimary
                  font.pixelSize: Style.font.bodySmall
                  font.bold: true
                  elide: Text.ElideRight
                }
              }

              Row {
                width: parent.width
                spacing: Style.space(8)

                PlainText {
                  width: Style.space(15)
                  horizontalAlignment: Text.AlignHCenter
                  anchors.verticalCenter: parent.verticalCenter
                  text: ""
                  color: drawer.accent
                  font.pixelSize: Style.font.body
                }
                PlainText {
                  width: parent.width - Style.space(23)
                  anchors.verticalCenter: parent.verticalCenter
                  text: drawer.strings.t("dashboard.wmLabel") + " · " + drawer.hostName
                  color: drawer.fgPrimary
                  font.pixelSize: Style.font.bodySmall
                  elide: Text.ElideRight
                }
              }

              Row {
                width: parent.width
                spacing: Style.space(8)

                PlainText {
                  width: Style.space(15)
                  horizontalAlignment: Text.AlignHCenter
                  anchors.verticalCenter: parent.verticalCenter
                  text: "󰔟"
                  color: drawer.fgMuted
                  font.pixelSize: Style.font.body
                }
                PlainText {
                  width: parent.width - Style.space(23)
                  anchors.verticalCenter: parent.verticalCenter
                  text: drawer.strings.t("dashboard.uptime").arg(drawer.uptimeLong)
                  color: drawer.fgMuted
                  font.pixelSize: Style.font.caption
                  elide: Text.ElideRight
                }
              }

              Row {
                width: parent.width
                spacing: Style.space(8)
                visible: drawer.gpuState !== "none"

                PlainText {
                  width: Style.space(15)
                  horizontalAlignment: Text.AlignHCenter
                  anchors.verticalCenter: parent.verticalCenter
                  text: "󰢮"
                  color: drawer.gpuState === "active" ? drawer.accent : drawer.fgMuted
                  font.pixelSize: Style.font.body
                }
                PlainText {
                  width: parent.width - Style.space(23)
                  anchors.verticalCenter: parent.verticalCenter
                  text: tab.gpuSummary
                  color: drawer.gpuState === "active" && drawer.gpuTempCelsius >= 82 ? drawer.urgent : drawer.fgMuted
                  font.pixelSize: Style.font.caption
                  elide: Text.ElideRight
                }
              }
            }
          }
        }
      }

      // -------------------------------------------------------- Bottom Row
      Row {
        width: parent.width
        height: leftCol.bottomRowHeight
        spacing: Style.space(10)

        readonly property int clockWidth: Math.round(Style.space(104))
        readonly property int barsWidth: Math.round(Style.space(drawer.gpuState !== "none" ? 132 : 102))
        readonly property int calendarWidth: Math.max(176, width - clockWidth - barsWidth - spacing * 2)

        // ---- Stacked Clock Card ----
        Rectangle {
          width: parent.clockWidth
          height: parent.height
          radius: drawer.cardRadius
          color: drawer.cardSurface
          border.width: 1
          border.color: drawer.outlineSubtle

          Column {
            anchors.centerIn: parent
            width: parent.width - Style.space(8)
            spacing: Style.space(5)

            PlainText {
              anchors.horizontalCenter: parent.horizontalCenter
              text: tab.hourStr
              color: drawer.fgPrimary
              font.pixelSize: Style.space(36)
              font.bold: true
            }

            Row {
              anchors.horizontalCenter: parent.horizontalCenter
              spacing: Style.space(4)

              Repeater {
                model: 3
                Rectangle {
                  width: Style.space(4)
                  height: Style.space(4)
                  radius: width / 2
                  color: drawer.accent
                  opacity: index === 1 ? 1.0 : 0.65
                }
              }
            }

            PlainText {
              anchors.horizontalCenter: parent.horizontalCenter
              text: tab.minuteStr
              color: drawer.fgPrimary
              font.pixelSize: Style.space(36)
              font.bold: true
            }

            Item { width: 1; height: Style.space(2) }

            PlainText {
              anchors.horizontalCenter: parent.horizontalCenter
              text: tab.shortDayStr
              color: drawer.fgMuted
              font.pixelSize: Style.font.bodySmall
              font.bold: true
            }

            PlainText {
              width: parent.width
              horizontalAlignment: Text.AlignHCenter
              text: [drawer.planner.placeName, Qt.formatDateTime(drawer.nowDate, "t")].filter(function(part) { return part !== "" }).join(" · ")
              color: Util.alpha(drawer.accent, 0.85)
              font.pixelSize: Math.max(9, Style.font.caption - 1)
              elide: Text.ElideRight
            }
          }
        }

        // ---- Interactive Monthly Calendar Card ----
        Rectangle {
          width: parent.calendarWidth
          height: parent.height
          radius: drawer.cardRadius
          color: drawer.cardSurface
          border.width: 1
          border.color: drawer.outlineSubtle

          Column {
            anchors.fill: parent
            anchors.margins: Style.space(10)
            spacing: Style.space(4)

            // Month header with prev / today / next controls
            Item {
              width: parent.width
              height: Style.space(20)

              Rectangle {
                width: Style.space(20)
                height: Style.space(20)
                radius: width / 2
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                color: prevMonthMouse.containsMouse ? drawer.cardSurfaceHigh : "transparent"

                PlainText {
                  anchors.centerIn: parent
                  text: "󰅁"
                  color: drawer.fgMuted
                  font.pixelSize: Style.font.body
                }
                MouseArea {
                  id: prevMonthMouse
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: tab.calendarMonthOffset -= 1
                }
              }

              PlainText {
                anchors.centerIn: parent
                text: Helpers.monthName(tab.displayYear, tab.displayMonth, drawer.activeLocale)
                color: tab.calendarMonthOffset === 0 ? drawer.fgPrimary : drawer.accent
                font.pixelSize: Style.font.bodySmall
                font.bold: true

                MouseArea {
                  anchors.fill: parent
                  cursorShape: tab.calendarMonthOffset !== 0 ? Qt.PointingHandCursor : Qt.ArrowCursor
                  onClicked: tab.calendarMonthOffset = 0
                }
              }

              Rectangle {
                width: Style.space(20)
                height: Style.space(20)
                radius: width / 2
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                color: nextMonthMouse.containsMouse ? drawer.cardSurfaceHigh : "transparent"

                PlainText {
                  anchors.centerIn: parent
                  text: "󰅂"
                  color: drawer.fgMuted
                  font.pixelSize: Style.font.body
                }
                MouseArea {
                  id: nextMonthMouse
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: tab.calendarMonthOffset += 1
                }
              }
            }

            // Weekday names header
            Row {
              width: parent.width
              height: Style.space(16)

              Repeater {
                model: tab.weekdayNames
                PlainText {
                  required property string modelData
                  width: parent.width / 7
                  height: parent.height
                  horizontalAlignment: Text.AlignHCenter
                  verticalAlignment: Text.AlignVCenter
                  text: modelData
                  color: drawer.fgMuted
                  font.pixelSize: Math.max(9, Style.font.caption - 1)
                  font.bold: true
                }
              }
            }

            // 6x7 day grid
            Grid {
              width: parent.width
              height: Math.max(90, parent.height - Style.space(44))
              columns: 7
              rows: 6

              readonly property real cellW: width / 7
              readonly property real cellH: height / 6
              readonly property real badgeSize: Math.min(cellW - 2, cellH - 1, Style.space(22))

              Repeater {
                model: tab.calendarCells

                Item {
                  id: dayCell
                  required property var modelData
                  readonly property var holiday: (drawer.planner.holidays[modelData.key] || [])[0] || null
                  readonly property bool dayOff: !!holiday && holiday.kind !== "observance"

                  width: parent.cellW
                  height: parent.cellH

                  Rectangle {
                    anchors.centerIn: parent
                    width: parent.parent.badgeSize
                    height: parent.parent.badgeSize
                    radius: width / 2
                    color: dayCell.modelData.isToday ? drawer.accent
                      : (dayMouse.containsMouse ? drawer.cardSurfaceHigh : "transparent")

                    PlainText {
                      anchors.centerIn: parent
                      text: String(dayCell.modelData.day)
                      color: dayCell.modelData.isToday ? drawer.onAccent
                        : (dayCell.dayOff ? drawer.holidayColor(dayCell.holiday.kind) : drawer.fgPrimary)
                      opacity: dayCell.modelData.inMonth ? 1.0 : 0.4
                      font.pixelSize: Style.font.caption
                      font.bold: dayCell.modelData.isToday || dayCell.dayOff
                    }

                    Rectangle {
                      visible: drawer.planner.hasOpenItems(dayCell.modelData.key)
                      anchors.horizontalCenter: parent.horizontalCenter
                      anchors.bottom: parent.bottom
                      anchors.bottomMargin: Style.space(1)
                      width: Style.space(4)
                      height: width
                      radius: width / 2
                      color: dayCell.modelData.isToday ? drawer.onAccent : drawer.accent
                    }
                  }

                  MouseArea {
                    id: dayMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: drawer.showDay(dayCell.modelData.date)
                  }
                }
              }
            }
          }
        }

        // ---- Vertical Resource Bars Card (CPU / RAM / GPU / Temp or Battery) ----
        Rectangle {
          width: parent.barsWidth
          height: parent.height
          radius: drawer.cardRadius
          color: drawer.cardSurface
          border.width: 1
          border.color: drawer.outlineSubtle

          Row {
            anchors.fill: parent
            anchors.margins: Style.space(10)
            spacing: Style.space(6)

            readonly property int barTotal: drawer.gpuState !== "none" ? 4 : 3
            readonly property real colW: (width - spacing * (barTotal - 1)) / barTotal

            // Bar 1: CPU
            Item {
              width: parent.colW
              height: parent.height

              PlainText {
                id: cpuValLabel
                anchors.top: parent.top
                anchors.horizontalCenter: parent.horizontalCenter
                text: drawer.cpuPercent + "%"
                color: drawer.fgMuted
                font.pixelSize: Math.max(9, Style.font.caption - 2)
                font.bold: true
              }

              Rectangle {
                id: cpuTrack
                width: Style.space(10)
                anchors.top: cpuValLabel.bottom
                anchors.topMargin: Style.space(5)
                anchors.bottom: cpuIconLabel.top
                anchors.bottomMargin: Style.space(6)
                anchors.horizontalCenter: parent.horizontalCenter
                radius: width / 2
                color: drawer.trackFill

                Rectangle {
                  width: parent.width
                  height: Math.max(width, parent.height * Math.max(0.06, Math.min(1.0, drawer.cpuPercent / 100.0)))
                  anchors.bottom: parent.bottom
                  radius: width / 2
                  color: drawer.cpuPercent >= 85 ? drawer.urgent : drawer.accent

                  Behavior on height {
                    NumberAnimation { duration: Style.duration(280); easing.type: Easing.OutCubic }
                  }
                }
              }

              PlainText {
                id: cpuIconLabel
                anchors.bottom: parent.bottom
                anchors.horizontalCenter: parent.horizontalCenter
                text: "󰻠"
                color: drawer.fgMuted
                font.pixelSize: Style.font.body
              }
            }

            // Bar 2: RAM
            Item {
              width: parent.colW
              height: parent.height

              PlainText {
                id: ramValLabel
                anchors.top: parent.top
                anchors.horizontalCenter: parent.horizontalCenter
                text: drawer.memPercent + "%"
                color: drawer.fgMuted
                font.pixelSize: Math.max(9, Style.font.caption - 2)
                font.bold: true
              }

              Rectangle {
                width: Style.space(10)
                anchors.top: ramValLabel.bottom
                anchors.topMargin: Style.space(5)
                anchors.bottom: ramIconLabel.top
                anchors.bottomMargin: Style.space(6)
                anchors.horizontalCenter: parent.horizontalCenter
                radius: width / 2
                color: drawer.trackFill

                Rectangle {
                  width: parent.width
                  height: Math.max(width, parent.height * Math.max(0.06, Math.min(1.0, drawer.memPercent / 100.0)))
                  anchors.bottom: parent.bottom
                  radius: width / 2
                  color: drawer.memPercent >= 88 ? drawer.urgent : Qt.lighter(drawer.accent, drawer.isLightTheme ? 0.88 : 1.12)

                  Behavior on height {
                    NumberAnimation { duration: Style.duration(280); easing.type: Easing.OutCubic }
                  }
                }
              }

              PlainText {
                id: ramIconLabel
                anchors.bottom: parent.bottom
                anchors.horizontalCenter: parent.horizontalCenter
                text: "󰍛"
                color: drawer.fgMuted
                font.pixelSize: Style.font.body
              }
            }

            // Bar 3: GPU usage (empty while the dGPU is asleep)
            Item {
              width: parent.colW
              height: parent.height
              visible: drawer.gpuState !== "none"

              readonly property bool awake: drawer.gpuState === "active"

              PlainText {
                id: gpuValLabel
                anchors.top: parent.top
                anchors.horizontalCenter: parent.horizontalCenter
                text: parent.awake ? (drawer.gpuPercent + "%") : "zz"
                color: drawer.fgMuted
                font.pixelSize: Math.max(9, Style.font.caption - 2)
                font.bold: true
              }

              Rectangle {
                width: Style.space(10)
                anchors.top: gpuValLabel.bottom
                anchors.topMargin: Style.space(5)
                anchors.bottom: gpuIconLabel.top
                anchors.bottomMargin: Style.space(6)
                anchors.horizontalCenter: parent.horizontalCenter
                radius: width / 2
                color: drawer.trackFill

                Rectangle {
                  width: parent.width
                  height: Math.max(width, parent.height * Math.max(0.06, Math.min(1.0, drawer.gpuPercent / 100.0)))
                  anchors.bottom: parent.bottom
                  radius: width / 2
                  visible: drawer.gpuState === "active"
                  color: drawer.gpuPercent >= 90 ? drawer.urgent : drawer.accent

                  Behavior on height {
                    NumberAnimation { duration: Style.duration(280); easing.type: Easing.OutCubic }
                  }
                }
              }

              PlainText {
                id: gpuIconLabel
                anchors.bottom: parent.bottom
                anchors.horizontalCenter: parent.horizontalCenter
                text: "󰢮"
                color: drawer.fgMuted
                font.pixelSize: Style.font.body
              }
            }

            // Bar 4: Temp / Battery (click to toggle between Temp and Battery)
            Item {
              width: parent.colW
              height: parent.height

              readonly property bool showBat: tab.thirdBarBatteryMode && drawer.batteryAvailable
              readonly property real ratio: showBat
                ? Math.max(0.06, Math.min(1.0, drawer.batteryPercent / 100.0))
                : Math.max(0.06, Math.min(1.0, (drawer.tempCelsius - 20) / 75.0))
              readonly property bool isWarn: showBat
                ? (drawer.batteryPercent <= 20 && String(drawer.batteryStatus).toLowerCase() !== "charging")
                : (drawer.tempCelsius >= 82)

              PlainText {
                id: thirdValLabel
                anchors.top: parent.top
                anchors.horizontalCenter: parent.horizontalCenter
                text: parent.showBat
                  ? (drawer.batteryPercent + "%")
                  : (drawer.tempAvailable ? (drawer.tempCelsius + "°") : "--")
                color: parent.isWarn ? drawer.urgent : drawer.fgMuted
                font.pixelSize: Math.max(9, Style.font.caption - 2)
                font.bold: true
              }

              Rectangle {
                width: Style.space(10)
                anchors.top: thirdValLabel.bottom
                anchors.topMargin: Style.space(5)
                anchors.bottom: thirdIconLabel.top
                anchors.bottomMargin: Style.space(6)
                anchors.horizontalCenter: parent.horizontalCenter
                radius: width / 2
                color: drawer.trackFill

                Rectangle {
                  width: parent.width
                  height: Math.max(width, parent.height * parent.parent.ratio)
                  anchors.bottom: parent.bottom
                  radius: width / 2
                  color: parent.parent.isWarn
                    ? drawer.urgent
                    : Qt.tint(drawer.accent, Util.alpha(drawer.fgPrimary, 0.16))

                  Behavior on height {
                    NumberAnimation { duration: Style.duration(280); easing.type: Easing.OutCubic }
                  }
                }
              }

              PlainText {
                id: thirdIconLabel
                anchors.bottom: parent.bottom
                anchors.horizontalCenter: parent.horizontalCenter
                text: parent.showBat
                  ? Helpers.batteryIconFor(drawer.batteryPercent, drawer.batteryStatus)
                  : "󰔏"
                color: parent.isWarn ? drawer.urgent : drawer.fgMuted
                font.pixelSize: Style.font.body
              }

              MouseArea {
                anchors.fill: parent
                cursorShape: drawer.batteryAvailable ? Qt.PointingHandCursor : Qt.ArrowCursor
                onClicked: {
                  if (drawer.batteryAvailable) tab.thirdBarBatteryMode = !tab.thirdBarBatteryMode
                }
              }
            }
          }
        }
      }
    }

    // =========================================================================
    // RIGHT AREA: Mini Media Card + Circular Art + Mini Audio Visualizer
    // =========================================================================
    Rectangle {
      id: mediaCard
      width: mainRow.rightWidth
      height: parent.height
      radius: drawer.cardRadius
      color: drawer.cardSurface
      border.width: 1
      border.color: drawer.outlineSubtle

      // Quick jump to full Media & Audio tab
      Rectangle {
        anchors.top: parent.top
        anchors.right: parent.right
        anchors.margins: Style.space(8)
        width: Style.space(24)
        height: Style.space(24)
        radius: width / 2
        color: expandMediaMouse.containsMouse ? drawer.accentSoft : "transparent"

        PlainText {
          anchors.centerIn: parent
          text: "󰓃"
          color: expandMediaMouse.containsMouse ? drawer.accent : drawer.fgMuted
          font.pixelSize: Style.font.body
        }

        MouseArea {
          id: expandMediaMouse
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: drawer.showTab("media")
        }
      }

      Column {
        anchors.fill: parent
        anchors.margins: Style.space(14)
        spacing: Style.space(8)

        // Circular Album Art
        Item {
          width: parent.width
          height: Style.space(146)

          CircularImage {
            width: Style.space(138)
            height: Style.space(138)
            anchors.centerIn: parent
            sourceUrl: drawer.mediaArtUrl !== "" ? drawer.mediaArtUrl : ""
            fallbackText: "󰝚"
            fallbackBg: drawer.accentSoft
            fallbackFg: drawer.accent
            fallbackPixelSize: Style.space(46)
            fallbackBold: false
            borderColor: Util.alpha(drawer.accent, drawer.mediaPlaying ? 0.65 : 0.30)
            borderWidth: 2
          }
        }

        // Track Title / Album / Artist
        Column {
          width: parent.width
          spacing: Style.space(2)

          PlainText {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: drawer.hasMedia ? drawer.mediaTitle : drawer.strings.t("media.noMedia")
            color: drawer.fgPrimary
            font.pixelSize: Style.font.body
            font.bold: true
            elide: Text.ElideRight
          }

          PlainText {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: drawer.hasMedia
              ? (drawer.mediaAlbum || drawer.mediaIdentity)
              : drawer.strings.t("media.noMediaSubtitle")
            color: drawer.fgMuted
            font.pixelSize: Style.font.caption
            elide: Text.ElideRight
          }

          PlainText {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            visible: drawer.hasMedia && drawer.mediaArtist !== ""
            text: drawer.mediaArtist
            color: Util.alpha(drawer.fgPrimary, 0.78)
            font.pixelSize: Style.font.caption
            elide: Text.ElideRight
          }
        }

        // Transport Controls (Prev / Play-Pause / Next)
        Row {
          anchors.horizontalCenter: parent.horizontalCenter
          spacing: Style.space(10)

          Rectangle {
            width: Style.space(30)
            height: Style.space(30)
            radius: width / 2
            anchors.verticalCenter: parent.verticalCenter
            color: prevMouse.containsMouse ? drawer.cardSurfaceHigh : "transparent"

            PlainText {
              anchors.centerIn: parent
              text: "󰒮"
              color: drawer.hasMedia ? drawer.fgPrimary : drawer.fgMuted
              font.pixelSize: Style.font.icon
            }
            MouseArea {
              id: prevMouse
              anchors.fill: parent
              hoverEnabled: true
              enabled: drawer.hasMedia
              cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
              onClicked: drawer.mediaPrev()
            }
          }

          Rectangle {
            width: Style.space(36)
            height: Style.space(36)
            radius: width / 2
            anchors.verticalCenter: parent.verticalCenter
            color: playMouse.containsMouse ? Qt.lighter(drawer.accent, 1.08) : drawer.accent
            opacity: drawer.hasMedia ? 1.0 : 0.45
            scale: playMouse.pressed ? 0.94 : 1.0

            Behavior on scale { NumberAnimation { duration: Style.duration(90); easing.type: Easing.OutCubic } }

            PlainText {
              anchors.centerIn: parent
              text: drawer.mediaPlaying ? "󰏤" : "󰐊"
              color: drawer.onAccent
              font.pixelSize: Style.font.iconLarge
            }
            MouseArea {
              id: playMouse
              anchors.fill: parent
              hoverEnabled: true
              enabled: drawer.hasMedia
              cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
              onClicked: drawer.mediaPlayPause()
            }
          }

          Rectangle {
            width: Style.space(30)
            height: Style.space(30)
            radius: width / 2
            anchors.verticalCenter: parent.verticalCenter
            color: nextMouse.containsMouse ? drawer.cardSurfaceHigh : "transparent"

            PlainText {
              anchors.centerIn: parent
              text: "󰒭"
              color: drawer.hasMedia ? drawer.fgPrimary : drawer.fgMuted
              font.pixelSize: Style.font.icon
            }
            MouseArea {
              id: nextMouse
              anchors.fill: parent
              hoverEnabled: true
              enabled: drawer.hasMedia
              cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
              onClicked: drawer.mediaNext()
            }
          }
        }

        // Sleek Mini Audio Visualizer
        Item {
          width: parent.width
          height: Math.max(Style.space(34), mediaCard.height - Style.space(280))

          Row {
            id: miniVisRow
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            height: parent.height - Style.space(4)
            spacing: Style.space(5)

            Repeater {
              model: tab.miniBands

              Item {
                required property int modelData
                required property int index
                width: Style.space(7)
                height: miniVisRow.height

                readonly property real level: {
                  var bars = drawer.spectrumBars
                  if (!bars || modelData >= bars.length) return 0
                  return Number(bars[modelData]) || 0
                }
                readonly property real idleFloor: 0.14 + 0.08 * Math.sin(index * 0.85)

                Rectangle {
                  width: parent.width
                  height: Math.max(Style.space(4), parent.height * (drawer.spectrumLive ? Math.max(0.12, parent.level) : parent.idleFloor))
                  anchors.bottom: parent.bottom
                  radius: width / 2
                  color: drawer.spectrumLive
                    ? Util.alpha(drawer.accent, 0.55 + 0.45 * parent.level)
                    : Util.alpha(drawer.accent, 0.28)

                  Behavior on height {
                    NumberAnimation { duration: Style.duration(75); easing.type: Easing.OutCubic }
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
