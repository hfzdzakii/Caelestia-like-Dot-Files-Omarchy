import QtQuick
import Quickshell
import qs.Commons

Item {
  id: tab

  required property var drawer
  property bool active: false

  readonly property var recorder: drawer.screenTime
  property string shownDay: ""     // empty: all seven days together
  property int hoveredBar: -1
  property bool eraseArmed: false

  readonly property var week: {
    var out = []
    var now = drawer.nowDate
    for (var back = 6; back >= 0; back--) {
      var date = new Date(now.getFullYear(), now.getMonth(), now.getDate() - back)
      var key = recorder.dayKey(date)
      out.push({ key: key, date: date, today: back === 0, seconds: total(recorder.days[key]) })
    }
    return out
  }
  readonly property real weekTotal: week.reduce(function(sum, day) { return sum + day.seconds }, 0)
  readonly property int usedDays: week.filter(function(day) { return day.seconds >= 60 }).length
  readonly property real tallest: Math.max(3600, Math.max.apply(null, week.map(function(day) { return day.seconds })))
  readonly property int shownIndex: week.findIndex(function(day) { return day.key === shownDay })
  readonly property real shownTotal: shownIndex >= 0 ? week[shownIndex].seconds : weekTotal

  // Longest first, under a minute left out
  readonly property var apps: {
    var sums = {}
    week.forEach(function(day, index) {
      if (tab.shownIndex >= 0 && index !== tab.shownIndex) return
      var used = recorder.days[day.key] || {}
      Object.keys(used).forEach(function(id) { sums[id] = (sums[id] || 0) + used[id] })
    })
    return Object.keys(sums).filter(function(id) { return sums[id] >= 60 })
      .sort(function(a, b) { return sums[b] - sums[a] })
      .map(function(id) { return { id: id, seconds: sums[id] } })
  }

  onActiveChanged: {
    if (active) {
      recorder.settle()
      shownDay = recorder.dayKey(new Date())
    }
    eraseArmed = false
  }

  function total(used) {
    if (!used) return 0
    return Object.keys(used).reduce(function(sum, id) { return sum + used[id] }, 0)
  }
  function span(seconds) {
    var minutes = Math.floor(seconds / 60)
    if (minutes < 60) return minutes + "m"
    return Math.floor(minutes / 60) + "h " + String(minutes % 60).padStart(2, "0") + "m"
  }
  function nameOf(id) {
    var entry = DesktopEntries.heuristicLookup(id)
    if (entry && entry.name) return entry.name
    var web = id.match(/^chrome-(.+?)__/)
    if (web) return web[1]
    var last = id.split(".").pop().replace(/[-_]+/g, " ")
    return last.charAt(0).toUpperCase() + last.slice(1)
  }
  function iconOf(id) {
    var entry = DesktopEntries.heuristicLookup(id)
    return Quickshell.iconPath(entry && entry.icon ? entry.icon : id, true)
  }
  function dayName(day) {
    return day.today ? drawer.strings.t("plan.today") : day.date.toLocaleDateString(drawer.activeLocale, "dddd d MMMM")
  }

  Timer { id: disarm; interval: 3500; onTriggered: tab.eraseArmed = false }

  Row {
    anchors.fill: parent
    spacing: Style.space(10)

    // ----------------------------------------------------- Seven days
    Rectangle {
      id: weekCard
      width: Math.round((parent.width - parent.spacing) * 0.46)
      height: parent.height
      radius: drawer.cardRadius
      color: drawer.cardSurface
      border.width: 1
      border.color: drawer.outlineSubtle

      Column {
        id: headline
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.margins: Style.space(16)
        spacing: Style.space(2)

        PlainText {
          text: tab.shownIndex >= 0 ? tab.dayName(tab.week[tab.shownIndex]) : drawer.strings.t("screen.week")
          color: drawer.fgMuted
          font.pixelSize: Style.font.caption
          font.bold: true
        }
        PlainText {
          text: tab.span(tab.shownTotal)
          color: drawer.fgPrimary
          font.pixelSize: Style.space(34)
          font.bold: true
        }
        PlainText {
          text: tab.recorder.paused ? drawer.strings.t("screen.paused")
            : drawer.strings.t("screen.average").arg(tab.span(tab.usedDays > 0 ? tab.weekTotal / tab.usedDays : 0))
          color: tab.recorder.paused ? drawer.urgent : drawer.fgMuted
          font.pixelSize: Style.font.caption
        }
      }

      Item {
        id: chart
        anchors.top: headline.bottom
        anchors.topMargin: Style.space(22)
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: controls.top
        anchors.margins: Style.space(14)
        readonly property real plotH: height - Style.space(24)

        Rectangle {
          y: chart.plotH
          width: parent.width
          height: 1
          color: drawer.outlineSubtle
        }

        Row {
          anchors.fill: parent
          Repeater {
            model: 7
            Item {
              id: column
              required property int index
              readonly property var day: tab.week[index]
              readonly property bool chosen: tab.shownIndex === index
              width: chart.width / 7
              height: chart.height

              Rectangle {
                id: barShape
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.bottom: parent.bottom
                anchors.bottomMargin: chart.height - chart.plotH
                width: Math.min(Style.space(26), parent.width - Style.space(10))
                height: column.day.seconds < 60 ? 0 : Math.max(Style.space(4), (chart.plotH - Style.space(18)) * column.day.seconds / tab.tallest)
                topLeftRadius: Math.min(Style.space(5), height)
                topRightRadius: topLeftRadius
                color: drawer.accent
                opacity: column.chosen || tab.shownIndex < 0 ? 1 : (tab.hoveredBar === column.index ? 0.7 : 0.38)
                Behavior on opacity { NumberAnimation { duration: Style.duration(140) } }
                Behavior on height { NumberAnimation { duration: Style.duration(260); easing.type: Easing.OutCubic } }
              }
              PlainText {
                visible: tab.hoveredBar === column.index || column.chosen
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.bottom: barShape.top
                anchors.bottomMargin: Style.space(4)
                text: tab.span(column.day.seconds)
                color: drawer.fgPrimary
                font.pixelSize: Math.max(9, Style.font.caption - 1)
              }
              PlainText {
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.bottom: parent.bottom
                text: column.day.date.toLocaleDateString(drawer.activeLocale, "ddd")
                color: column.chosen ? drawer.fgPrimary : drawer.fgMuted
                font.pixelSize: Style.font.caption
                font.bold: column.chosen
              }
              MouseArea {
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onContainsMouseChanged: {
                  if (containsMouse) tab.hoveredBar = column.index
                  else if (tab.hoveredBar === column.index) tab.hoveredBar = -1
                }
                onClicked: tab.shownDay = column.chosen ? "" : column.day.key
              }
            }
          }
        }
      }

      Row {
        id: controls
        anchors.left: parent.left
        anchors.bottom: parent.bottom
        anchors.margins: Style.space(14)
        spacing: Style.space(6)

        RoundButton {
          drawer: tab.drawer
          size: Style.space(28)
          label: drawer.strings.t("screen.week")
          selected: tab.shownIndex < 0
          onClicked: tab.shownDay = ""
        }
        RoundButton {
          drawer: tab.drawer
          size: Style.space(28)
          icon: tab.recorder.paused ? "󰐊" : "󰏤"
          label: drawer.strings.t(tab.recorder.paused ? "screen.resume" : "screen.pause")
          onClicked: tab.recorder.setPaused(!tab.recorder.paused)
        }
        RoundButton {
          drawer: tab.drawer
          size: Style.space(28)
          icon: "󰆴"
          label: drawer.strings.t(tab.eraseArmed ? "tools.deleteConfirm" : "screen.erase")
          danger: true
          filled: tab.eraseArmed
          onClicked: {
            if (!tab.eraseArmed) { tab.eraseArmed = true; disarm.restart(); return }
            tab.eraseArmed = false
            tab.recorder.erase()
          }
        }
      }
    }

    // ----------------------------------------------------------- Apps
    Rectangle {
      width: parent.width - weekCard.width - parent.spacing
      height: parent.height
      radius: drawer.cardRadius
      color: drawer.cardSurface
      border.width: 1
      border.color: drawer.outlineSubtle

      PlainText {
        anchors.centerIn: parent
        visible: tab.apps.length === 0
        text: drawer.strings.t("screen.empty")
        color: drawer.fgMuted
        font.pixelSize: Style.font.caption
      }

      ListView {
        anchors.fill: parent
        anchors.margins: Style.space(12)
        clip: true
        spacing: Style.space(4)
        boundsBehavior: Flickable.StopAtBounds
        model: tab.apps.length

        delegate: Item {
          id: appRow
          required property int index
          readonly property var entry: tab.apps[index] || ({ id: "", seconds: 0 })
          readonly property string icon: entry.id === "" ? "" : tab.iconOf(entry.id)
          width: ListView.view.width
          height: Style.space(42)

          Image {
            id: appIcon
            anchors.left: parent.left
            anchors.leftMargin: Style.space(4)
            anchors.verticalCenter: parent.verticalCenter
            width: Style.space(26)
            height: width
            sourceSize.width: 64
            sourceSize.height: 64
            source: appRow.icon
            asynchronous: true
          }
          PlainText {
            anchors.centerIn: appIcon
            visible: appRow.icon === ""
            text: "󰣆"
            color: drawer.fgMuted
            font.pixelSize: Style.space(22)
          }
          PlainText {
            anchors.left: appIcon.right
            anchors.leftMargin: Style.space(12)
            anchors.right: appTime.left
            anchors.rightMargin: Style.space(8)
            anchors.top: parent.top
            anchors.topMargin: Style.space(5)
            text: appRow.entry.id === "" ? "" : tab.nameOf(appRow.entry.id)
            color: drawer.fgPrimary
            font.pixelSize: Style.font.caption
            font.bold: true
            elide: Text.ElideRight
          }
          PlainText {
            id: appTime
            anchors.right: parent.right
            anchors.rightMargin: Style.space(6)
            anchors.top: parent.top
            anchors.topMargin: Style.space(5)
            text: tab.span(appRow.entry.seconds)
            color: drawer.fgMuted
            font.pixelSize: Style.font.caption
          }
          Rectangle {
            anchors.left: appIcon.right
            anchors.leftMargin: Style.space(12)
            anchors.right: parent.right
            anchors.rightMargin: Style.space(6)
            anchors.bottom: parent.bottom
            anchors.bottomMargin: Style.space(8)
            height: Style.space(5)
            radius: height / 2
            color: drawer.trackFill
            Rectangle {
              height: parent.height
              radius: height / 2
              width: Math.max(height, parent.width * appRow.entry.seconds / Math.max(1, tab.apps.length > 0 ? tab.apps[0].seconds : 1))
              color: drawer.accent
            }
          }
        }
      }
    }
  }
}
