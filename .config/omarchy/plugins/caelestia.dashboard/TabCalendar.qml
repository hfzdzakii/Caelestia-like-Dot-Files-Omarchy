import QtQuick
import qs.Commons
import "DrawerHelpers.js" as Helpers

Item {
  id: tab

  required property var drawer
  property bool active: false

  readonly property var planner: drawer.planner
  property int monthOffset: 0
  property var selectedDay: new Date()

  readonly property var shownMonth: new Date(drawer.nowDate.getFullYear(), drawer.nowDate.getMonth() + monthOffset, 1)
  readonly property string todayKey: planner.dayKey(drawer.nowDate)
  readonly property string selectedKey: planner.dayKey(selectedDay)
  readonly property var cells: Helpers.buildCalendarCells(shownMonth.getFullYear(), shownMonth.getMonth(), drawer.nowDate)
  readonly property var selectedHolidays: planner.holidays[selectedKey] || []

  // What is on the selected day. Reminders still waiting for an answer also show today.
  readonly property var agenda: {
    var day = planner.byDay[selectedKey] || { reminders: [], todos: [] }
    var rows = day.reminders.map(function(r) { return { type: "reminder", item: r, at: r.at } })
      .concat(day.todos.map(function(t) { return { type: "todo", item: t, at: t.hasTime ? t.due : 0 } }))
    if (selectedKey === todayKey) {
      planner.reminders.forEach(function(r) {
        if (planner.isWaiting(r) && planner.keyOf(r.at) !== todayKey) rows.push({ type: "reminder", item: r, at: r.at })
      })
    }
    return rows.sort(function(a, b) { return (a.item.done ? 1 : 0) - (b.item.done ? 1 : 0) || a.at - b.at })
  }

  readonly property var monthHolidays: {
    var prefix = planner.dayKey(shownMonth).slice(0, 8)
    return Object.keys(planner.holidays).filter(function(key) { return key.indexOf(prefix) === 0 }).map(function(key) {
      return { key: key, day: Number(key.slice(8)), name: planner.holidays[key][0].name, kind: planner.holidays[key][0].kind }
    })
  }

  readonly property var understood: field.text.trim() === "" ? null : planner.parse(field.text, selectedDay)
  readonly property bool usable: !!understood && understood.at.getTime() > planner.nowMs
    && (understood.hasTime || planner.dayKey(understood.at) !== todayKey)

  function showDay(date) {
    selectedDay = new Date(date.getFullYear(), date.getMonth(), date.getDate())
    monthOffset = (date.getFullYear() - drawer.nowDate.getFullYear()) * 12 + date.getMonth() - drawer.nowDate.getMonth()
  }

  function focusMain() { field.edit() }

  function add(text) {
    if (!usable) return
    planner.addReminder(text.trim(), understood.at.getTime())
    showDay(understood.at)
    field.text = ""
  }

  Row {
    anchors.fill: parent
    spacing: Style.space(10)

    // ----------------------------------------------------- Month
    Rectangle {
      id: monthCard
      width: Math.round((parent.width - parent.spacing) * 0.54)
      height: parent.height
      radius: drawer.cardRadius
      color: drawer.cardSurface
      border.width: 1
      border.color: drawer.outlineSubtle

      Item {
        id: monthHeader
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.margins: Style.space(12)
        height: Style.space(26)

        PlainText {
          anchors.left: parent.left
          anchors.leftMargin: Style.space(6)
          anchors.verticalCenter: parent.verticalCenter
          text: tab.shownMonth.toLocaleDateString(drawer.activeLocale, "MMMM yyyy")
          color: drawer.fgPrimary
          font.pixelSize: Style.font.subtitle
          font.bold: true
        }
        Row {
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          spacing: Style.space(4)

          RoundButton {
            drawer: tab.drawer
            visible: tab.selectedKey !== tab.todayKey || tab.monthOffset !== 0
            label: drawer.strings.t("plan.today")
            onClicked: tab.showDay(new Date())
          }
          RoundButton { drawer: tab.drawer; icon: "󰅁"; onClicked: tab.monthOffset -= 1 }
          RoundButton { drawer: tab.drawer; icon: "󰅂"; onClicked: tab.monthOffset += 1 }
        }
      }

      Row {
        id: weekdays
        anchors.top: monthHeader.bottom
        anchors.topMargin: Style.space(6)
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.margins: Style.space(10)
        height: Style.space(18)

        Repeater {
          model: ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
          PlainText {
            required property string modelData
            width: weekdays.width / 7
            horizontalAlignment: Text.AlignHCenter
            text: modelData
            color: drawer.fgMuted
            font.pixelSize: Style.font.caption
            font.bold: true
          }
        }
      }

      Grid {
        id: grid
        anchors.top: weekdays.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: legend.top
        anchors.leftMargin: Style.space(10)
        anchors.rightMargin: Style.space(10)
        anchors.bottomMargin: Style.space(6)
        columns: 7
        rows: 6

        Repeater {
          model: tab.cells

          Item {
            id: cell
            required property var modelData
            readonly property var holiday: (tab.planner.holidays[modelData.key] || [])[0] || null
            readonly property bool chosen: modelData.key === tab.selectedKey
            readonly property bool dayOff: !!holiday && holiday.kind !== "observance"
            readonly property bool planned: tab.planner.hasOpenItems(modelData.key)

            width: grid.width / 7
            height: grid.height / 6
            opacity: modelData.inMonth ? 1.0 : 0.38

            Rectangle {
              anchors.centerIn: parent
              width: Math.min(parent.width - Style.space(4), Style.space(46))
              height: parent.height - Style.space(3)
              radius: Style.space(10)
              color: cell.modelData.isToday ? drawer.accent
                : (cell.chosen ? drawer.accentSoftHover
                  : (dayMouse.containsMouse ? drawer.cardSurfaceHigh : "transparent"))
              border.width: cell.chosen ? 1.5 : 0
              border.color: cell.modelData.isToday ? drawer.fgPrimary : drawer.accent

              PlainText {
                anchors.centerIn: parent
                anchors.verticalCenterOffset: marks.visible ? -Style.space(3) : 0
                text: cell.modelData.day
                color: cell.modelData.isToday ? drawer.onAccent
                  : (cell.dayOff ? drawer.holidayColor(cell.holiday.kind) : drawer.fgPrimary)
                font.pixelSize: Style.font.bodySmall
                font.bold: cell.modelData.isToday || cell.dayOff || cell.chosen
              }

              Row {
                id: marks
                visible: cell.planned || !!cell.holiday
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.bottom: parent.bottom
                anchors.bottomMargin: Style.space(5)
                spacing: Style.space(3)

                Rectangle {
                  visible: cell.planned
                  width: Style.space(5)
                  height: width
                  radius: width / 2
                  color: cell.modelData.isToday ? drawer.onAccent : drawer.accent
                }
                Rectangle {
                  visible: !!cell.holiday
                  width: Style.space(5)
                  height: width
                  radius: width / 2
                  color: cell.holiday
                    ? (cell.modelData.isToday ? Util.alpha(drawer.onAccent, 0.55) : drawer.holidayColor(cell.holiday.kind))
                    : "transparent"
                }
              }
            }

            MouseArea {
              id: dayMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: tab.showDay(cell.modelData.date)
            }
          }
        }
      }

      // Holidays of the shown month
      Flickable {
        id: legend
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.leftMargin: Style.space(18)
        anchors.rightMargin: Style.space(14)
        anchors.bottomMargin: Style.space(12)
        height: tab.monthHolidays.length === 0 ? 0 : Math.min(contentHeight, Style.space(54))
        contentHeight: legendFlow.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds

        Flow {
          id: legendFlow
          width: legend.width
          spacing: Style.space(4)

          Repeater {
            model: tab.monthHolidays

            Row {
              id: legendItem
              required property var modelData
              spacing: Style.space(6)
              width: Math.floor((legendFlow.width - legendFlow.spacing) / 2)

              PlainText {
                id: legendDay
                width: Style.space(16)
                horizontalAlignment: Text.AlignRight
                text: legendItem.modelData.day
                color: drawer.holidayColor(legendItem.modelData.kind)
                font.pixelSize: Style.font.caption
                font.bold: true
              }
              PlainText {
                width: parent.width - legendDay.width - parent.spacing
                text: legendItem.modelData.name
                color: drawer.fgMuted
                font.pixelSize: Style.font.caption
                elide: Text.ElideRight
              }
            }
          }
        }
      }
    }

    Column {
      id: side
      width: parent.width - monthCard.width - parent.spacing
      height: parent.height
      spacing: Style.space(10)

      // --------------------------------------------------- Selected day
      Rectangle {
        width: parent.width
        height: parent.height - timerCard.height - parent.spacing
        radius: drawer.cardRadius
        color: drawer.cardSurface
        border.width: 1
        border.color: drawer.outlineSubtle

        Column {
          id: dayTitle
          anchors.top: parent.top
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.margins: Style.space(14)
          spacing: Style.space(3)

          PlainText {
            text: tab.selectedDay.toLocaleDateString(drawer.activeLocale, "dddd, d MMMM")
            color: drawer.fgPrimary
            font.pixelSize: Style.font.body
            font.bold: true
          }
          Repeater {
            model: tab.selectedHolidays
            PlainText {
              required property var modelData
              width: dayTitle.width
              text: modelData.name
              color: drawer.holidayColor(modelData.kind)
              font.pixelSize: Style.font.caption
              font.bold: modelData.kind !== "observance"
              elide: Text.ElideRight
            }
          }
        }

        PlainText {
          anchors.centerIn: agendaList
          width: agendaList.width - Style.space(24)
          horizontalAlignment: Text.AlignHCenter
          visible: tab.agenda.length === 0
          text: drawer.strings.t("plan.nothing")
          color: drawer.fgMuted
          font.pixelSize: Style.font.caption
        }

        ListView {
          id: agendaList
          anchors.top: dayTitle.bottom
          anchors.topMargin: Style.space(8)
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.bottom: field.top
          anchors.margins: Style.space(8)
          clip: true
          spacing: Style.space(2)
          boundsBehavior: Flickable.StopAtBounds
          model: tab.agenda

          delegate: Rectangle {
            id: entry
            required property var modelData
            readonly property var item: modelData.item
            readonly property bool isTodo: modelData.type === "todo"
            readonly property bool waiting: !isTodo && tab.planner.isWaiting(item)

            width: ListView.view.width
            height: Style.space(34)
            radius: Style.space(9)
            color: waiting ? drawer.urgentSoft : (entryHover.hovered ? drawer.cardSurfaceHigh : "transparent")

            HoverHandler { id: entryHover }

            RoundButton {
              id: entryCheck
              drawer: tab.drawer
              anchors.left: parent.left
              anchors.leftMargin: Style.space(5)
              anchors.verticalCenter: parent.verticalCenter
              icon: entry.item.done ? "󰄲" : (entry.isTodo ? "󰄱" : "󰂚")
              onClicked: entry.isTodo
                ? tab.planner.setTodoDone(entry.item.id, !entry.item.done)
                : tab.planner.setReminderDone(entry.item.id, !entry.item.done)
            }

            PlainText {
              anchors.left: entryCheck.right
              anchors.leftMargin: Style.space(6)
              anchors.right: entryActions.left
              anchors.rightMargin: Style.space(6)
              anchors.verticalCenter: parent.verticalCenter
              text: entry.item.text
              color: entry.item.done ? drawer.fgMuted : drawer.fgPrimary
              font.pixelSize: Style.font.caption
              font.strikeout: entry.item.done > 0
              elide: Text.ElideRight
            }

            Row {
              id: entryActions
              anchors.right: parent.right
              anchors.rightMargin: Style.space(6)
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.space(2)

              PlainText {
                visible: !entryHover.hovered && entry.modelData.at > 0
                anchors.verticalCenter: parent.verticalCenter
                rightPadding: Style.space(4)
                text: tab.planner.keyOf(entry.modelData.at) === tab.selectedKey
                  ? tab.planner.timeLabel(entry.modelData.at)
                  : tab.planner.whenLabel(entry.modelData.at, true)
                color: entry.waiting ? drawer.urgent : drawer.accent
                font.pixelSize: Style.font.caption
                font.bold: true
              }
              RoundButton {
                drawer: tab.drawer
                visible: entryHover.hovered && entry.waiting
                label: drawer.strings.t("plan.snooze").arg(tab.planner.snoozeMinutes)
                onClicked: tab.planner.snoozeReminder(entry.item.id)
              }
              RoundButton {
                drawer: tab.drawer
                visible: entryHover.hovered
                icon: "󰅖"
                danger: true
                onClicked: entry.isTodo
                  ? tab.planner.removeTodo(entry.item.id)
                  : tab.planner.removeReminder(entry.item.id)
              }
            }
          }
        }

        DrawerField {
          id: field
          drawer: tab.drawer
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.bottom: parent.bottom
          anchors.margins: Style.space(10)
          icon: "󰂚"
          placeholder: drawer.strings.t("plan.reminderPlaceholder")
          hintIsError: !tab.usable
          hint: text.trim() === "" ? ""
            : (tab.usable ? tab.planner.whenLabel(tab.understood.at.getTime(), true) : drawer.strings.t("plan.needsTime"))
          onAccepted: function(text) { tab.add(text) }
        }
      }

      // --------------------------------------------------- Timer
      Rectangle {
        id: timerCard
        width: parent.width
        height: Style.space(92)
        radius: drawer.cardRadius
        color: drawer.cardSurface
        border.width: 1
        border.color: drawer.outlineSubtle

        Row {
          anchors.left: parent.left
          anchors.leftMargin: Style.space(16)
          anchors.top: parent.top
          anchors.topMargin: Style.space(12)
          spacing: Style.space(10)

          PlainText {
            anchors.verticalCenter: parent.verticalCenter
            text: "󰔛"
            color: tab.planner.timerActive ? drawer.accent : drawer.fgMuted
            font.pixelSize: Style.font.iconLarge
          }
          PlainText {
            anchors.verticalCenter: parent.verticalCenter
            text: Helpers.formatCountdown(tab.planner.timerRemaining)
            color: tab.planner.timerActive ? drawer.fgPrimary : drawer.fgMuted
            font.pixelSize: Style.space(24)
            font.bold: true
          }
        }

        Row {
          anchors.right: parent.right
          anchors.rightMargin: Style.space(12)
          anchors.top: parent.top
          anchors.topMargin: Style.space(13)
          spacing: Style.space(6)
          visible: tab.planner.timerActive

          RoundButton {
            drawer: tab.drawer
            size: Style.space(30)
            icon: "󰜉"
            onClicked: tab.planner.resetTimer()
          }
          RoundButton {
            drawer: tab.drawer
            size: Style.space(30)
            filled: true
            icon: tab.planner.timerRunning ? "󰏤" : "󰐊"
            onClicked: tab.planner.toggleTimer()
          }
        }

        Row {
          id: presets
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.bottom: parent.bottom
          anchors.margins: Style.space(12)
          spacing: Style.space(6)
          visible: !tab.planner.timerActive

          Repeater {
            model: [5, 10, 15, 25, 45, 60]
            RoundButton {
              required property int modelData
              drawer: tab.drawer
              width: (presets.width - presets.spacing * 5) / 6
              size: Style.space(26)
              label: drawer.strings.t("plan.minutesShort").arg(modelData)
              onClicked: tab.planner.startTimer(modelData)
            }
          }
        }

        Row {
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.bottom: parent.bottom
          anchors.margins: Style.space(12)
          anchors.leftMargin: Style.space(16)
          spacing: Style.space(10)
          visible: tab.planner.timerActive

          Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width - extend.width - parent.spacing
            height: Style.space(6)
            radius: height / 2
            color: drawer.trackFill

            Rectangle {
              height: parent.height
              radius: height / 2
              width: Math.max(height, parent.width * (tab.planner.timerTotal > 0
                ? Math.min(1, tab.planner.timerRemaining / tab.planner.timerTotal) : 0))
              color: drawer.accent
            }
          }
          RoundButton {
            id: extend
            drawer: tab.drawer
            size: Style.space(26)
            label: drawer.strings.t("plan.addMinutes").arg(5)
            onClicked: tab.planner.extendTimer(5)
          }
        }
      }
    }
  }
}
