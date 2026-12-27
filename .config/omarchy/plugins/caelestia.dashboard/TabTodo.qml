import QtQuick
import qs.Commons

Item {
  id: tab

  required property var drawer
  property bool active: false

  readonly property var planner: drawer.planner
  property bool showDone: false
  property string editingId: ""

  readonly property int openCount: planner.todos.filter(function(t) { return !t.done }).length
  readonly property int doneCount: planner.todos.length - openCount
  readonly property var understood: field.text.trim() === "" ? null : planner.parse(field.text)

  // Flat list of headers and todos: overdue, today, upcoming, no date, done
  readonly property var rows: {
    var today = planner.keyOf(planner.nowMs)
    var groups = { overdue: [], today: [], upcoming: [], someday: [], done: [] }
    planner.todos.forEach(function(todo) {
      var key = todo.done ? "done"
        : (planner.isOverdue(todo) ? "overdue"
          : (!todo.due ? "someday" : (planner.keyOf(todo.due) === today ? "today" : "upcoming")))
      groups[key].push(todo)
    })
    var out = []
    ;["overdue", "today", "upcoming", "someday"].forEach(function(key) {
      if (groups[key].length === 0) return
      out.push({ header: key, count: groups[key].length })
      groups[key].sort(function(a, b) { return a.due - b.due || a.created - b.created })
        .forEach(function(todo) { out.push({ todo: todo, group: key }) })
    })
    if (groups.done.length > 0) {
      out.push({ header: "done", count: groups.done.length })
      if (showDone) groups.done.sort(function(a, b) { return b.done - a.done })
        .forEach(function(todo) { out.push({ todo: todo, group: "done" }) })
    }
    return out
  }

  onActiveChanged: if (!active) { editingId = ""; showDone = false }

  function focusMain() { field.edit() }

  function goneIn(todo) {
    var hours = Math.max(1, Math.ceil((todo.done + planner.keepDoneMs - planner.nowMs) / 3600000))
    return drawer.strings.t("plan.goneIn").arg(hours)
  }

  Rectangle {
    anchors.fill: parent
    radius: drawer.cardRadius
    color: drawer.cardSurface
    border.width: 1
    border.color: drawer.outlineSubtle

    DrawerField {
      id: field
      drawer: tab.drawer
      anchors.top: parent.top
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.margins: Style.space(12)
      implicitHeight: Style.space(40)
      icon: "󰐕"
      placeholder: drawer.strings.t("plan.todoPlaceholder")
      hint: tab.understood ? tab.planner.whenLabel(tab.understood.at.getTime(), tab.understood.hasTime) : ""
      onAccepted: function(text) {
        if (text.trim() === "") return
        tab.planner.addTodo(text.trim())
        field.text = ""
      }
    }

    Column {
      anchors.centerIn: list
      visible: tab.planner.todos.length === 0
      spacing: Style.space(6)

      PlainText {
        anchors.horizontalCenter: parent.horizontalCenter
        text: "󰄲"
        color: Util.alpha(drawer.accent, 0.6)
        font.pixelSize: Style.space(36)
      }
      PlainText {
        anchors.horizontalCenter: parent.horizontalCenter
        text: drawer.strings.t("plan.todoEmpty")
        color: drawer.fgMuted
        font.pixelSize: Style.font.caption
      }
    }

    ListView {
      id: list
      anchors.top: field.bottom
      anchors.topMargin: Style.space(6)
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.bottom: parent.bottom
      anchors.leftMargin: Style.space(12)
      anchors.rightMargin: Style.space(12)
      anchors.bottomMargin: Style.space(10)
      clip: true
      spacing: Style.space(2)
      boundsBehavior: Flickable.StopAtBounds
      // Indexes only: ticking one item must not scroll the list back to the top
      model: tab.rows.length

      delegate: Item {
        id: row
        required property int index
        readonly property var entry: tab.rows[index] || ({ header: "" })
        readonly property bool isHeader: entry.todo === undefined
        readonly property var todo: entry.todo || ({ id: "", text: "", due: 0, done: 0, hasTime: false })
        readonly property bool editing: !isHeader && tab.editingId === todo.id

        width: ListView.view.width
        height: isHeader ? Style.space(28) : Style.space(36)

        // ---- Group header
        Row {
          visible: row.isHeader
          anchors.left: parent.left
          anchors.leftMargin: Style.space(8)
          anchors.bottom: parent.bottom
          anchors.bottomMargin: Style.space(4)
          spacing: Style.space(6)

          PlainText {
            text: row.isHeader && row.entry.header ? drawer.strings.t("plan.group." + row.entry.header) : ""
            color: row.entry.header === "overdue" ? drawer.urgent : drawer.fgMuted
            font.pixelSize: Style.font.caption
            font.bold: true
          }
          PlainText {
            text: row.isHeader ? String(row.entry.count || "") : ""
            color: drawer.fgMuted
            font.pixelSize: Style.font.caption
          }
          PlainText {
            visible: row.entry.header === "done"
            text: tab.showDone ? "󰅀" : "󰅂"
            color: drawer.fgMuted
            font.pixelSize: Style.font.caption
          }
        }
        MouseArea {
          anchors.fill: parent
          enabled: row.entry.header === "done"
          visible: enabled
          cursorShape: Qt.PointingHandCursor
          onClicked: tab.showDone = !tab.showDone
        }

        // ---- Todo
        Rectangle {
          visible: !row.isHeader
          anchors.fill: parent
          radius: Style.space(10)
          color: rowHover.hovered || row.editing ? drawer.cardSurfaceHigh : "transparent"

          HoverHandler { id: rowHover }

          RoundButton {
            id: check
            drawer: tab.drawer
            anchors.left: parent.left
            anchors.leftMargin: Style.space(6)
            anchors.verticalCenter: parent.verticalCenter
            size: Style.space(28)
            icon: row.todo.done ? "󰄲" : "󰄱"
            onClicked: tab.planner.setTodoDone(row.todo.id, !row.todo.done)
          }

          PlainText {
            visible: !row.editing
            anchors.left: check.right
            anchors.leftMargin: Style.space(8)
            anchors.right: tail.left
            anchors.rightMargin: Style.space(10)
            anchors.verticalCenter: parent.verticalCenter
            text: row.todo.text
            color: row.todo.done ? drawer.fgMuted : drawer.fgPrimary
            font.pixelSize: Style.font.bodySmall
            font.strikeout: row.todo.done > 0
            elide: Text.ElideRight

            MouseArea {
              anchors.fill: parent
              enabled: !row.todo.done
              cursorShape: Qt.IBeamCursor
              onClicked: {
                tab.editingId = row.todo.id
                editor.text = row.todo.text
                editor.edit()
              }
            }
          }

          DrawerField {
            id: editor
            drawer: tab.drawer
            visible: row.editing
            plain: true
            anchors.left: check.right
            anchors.leftMargin: Style.space(2)
            anchors.right: tail.left
            anchors.rightMargin: Style.space(10)
            anchors.verticalCenter: parent.verticalCenter
            height: Style.space(28)
            onAccepted: function(text) {
              if (text.trim() !== "" && text.trim() !== row.todo.text) tab.planner.rewordTodo(row.todo.id, text.trim())
              tab.editingId = ""
              tab.drawer.releaseInput()
            }
            onEditingEnded: if (row.editing) tab.editingId = ""
          }

          Row {
            id: tail
            anchors.right: parent.right
            anchors.rightMargin: Style.space(8)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(6)

            PlainText {
              anchors.verticalCenter: parent.verticalCenter
              visible: text !== ""
              text: row.todo.done ? tab.goneIn(row.todo)
                : (row.todo.due ? tab.planner.whenLabel(row.todo.due, row.todo.hasTime) : "")
              color: row.entry.group === "overdue" ? drawer.urgent
                : (row.entry.group === "today" ? drawer.accent : drawer.fgMuted)
              font.pixelSize: Style.font.caption
              font.bold: row.entry.group === "overdue" || row.entry.group === "today"
            }
            RoundButton {
              drawer: tab.drawer
              opacity: rowHover.hovered ? 1 : 0
              icon: "󰅖"
              danger: true
              onClicked: tab.planner.removeTodo(row.todo.id)
            }
          }
        }
      }
    }
  }
}
