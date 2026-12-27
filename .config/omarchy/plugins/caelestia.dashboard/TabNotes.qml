import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons

// Markdown files in ~/Documents/Notes. Typing saves by itself.
Item {
  id: tab

  required property var drawer
  property bool active: false

  readonly property string script: decodeURIComponent(String(Qt.resolvedUrl("scripts/notes.py")).replace(/^file:\/\//, ""))
  readonly property string folder: Quickshell.env("CAELESTIA_NOTES_DIR") || drawer.home + "/Documents/Notes"

  property var notes: []
  property string current: ""      // file name without .md
  property string filter: ""
  property string confirmTrash: ""
  property bool dirty: false
  property bool filling: false     // the text is being set by us, not typed
  property bool loading: false     // no typing until the note is in the box
  property string failure: ""

  readonly property var shown: {
    var wanted = filter.trim().toLowerCase()
    return wanted === "" ? notes : notes.filter(function(note) {
      return (note.name + " " + note.preview).toLowerCase().indexOf(wanted) !== -1
    })
  }

  onActiveChanged: {
    if (active) {
      run(["list"])
      if (file.path !== "") file.reload()
    } else {
      flush()
      confirmTrash = ""
    }
  }

  function focusMain() { current === "" ? create() : body.forceActiveFocus() }

  // ------------------------------------------------------------- Files
  property var queue: []

  function run(args) {
    queue = queue.concat([args])
    next()
  }
  function next() {
    if (tool.running || queue.length === 0) return
    tool.action = queue[0]
    queue = queue.slice(1)
    tool.command = [script].concat(tool.action)
    tool.running = true
  }

  Process {
    id: tool
    property var action: []
    stdout: StdioCollector { id: toolOut; waitForEnd: true }
    onExited: function(code) {
      var out = toolOut.text.trim()
      var verb = action[0]
      if (code !== 0) {
        console.warn("caelestia.dashboard: notes", action.join(" "), "failed")
        if (verb === "rename") tab.run(["list"])
      } else if (verb === "list") {
        tab.applyList(JSON.parse(out || "[]"))
      } else if (verb === "new") {
        tab.open(out)
        tab.run(["list"])
        title.edit()
        title.selectAll()
      } else if (verb === "rename") {
        if (tab.current === action[1]) {
          tab.current = out
          file.path = tab.folder + "/" + out + ".md"
          title.text = out
        }
        tab.run(["list"])
      } else {
        tab.run(["list"])
      }
      Qt.callLater(tab.next)
    }
  }

  function applyList(list) {
    notes = list
    if (current !== "" && !list.some(function(note) { return note.name === current })) close()
    if (current === "" && list.length > 0) open(list[0].name)
  }

  function open(name) {
    if (name === current) return
    flush()
    failure = ""
    current = name
    title.text = name
    loading = true
    file.path = folder + "/" + name + ".md"
  }

  function close() {
    saveTimer.stop()
    dirty = false
    current = ""
    file.path = ""
    title.text = ""
    fill("")
  }

  function create() {
    flush()
    run(["new"])
  }

  function rename(text) {
    if (current === "" || text.trim() === current) return
    if (text.trim() === "") { title.text = current; return }
    flush()
    run(["rename", current, text.trim()])
  }

  function trash(name) {
    if (confirmTrash !== name) {
      confirmTrash = name
      trashTimer.restart()
      return
    }
    confirmTrash = ""
    if (name === current) { flush(); close() }
    run(["trash", name])
  }

  function fill(text) {
    if (body.text === text) return
    filling = true
    body.text = text
    filling = false
  }

  function flush() {
    saveTimer.stop()
    if (!dirty || current === "") return
    dirty = false
    file.setText(body.text)
  }

  FileView {
    id: file
    printErrors: false
    atomicWrites: true
    blockWrites: true
    watchChanges: true
    // Changed elsewhere, for example in Obsidian. Unsaved typing here wins.
    onFileChanged: if (!tab.dirty) reload()
    onLoaded: {
      if (!tab.dirty) tab.fill(text())
      tab.loading = false
    }
    onSaved: {
      tab.failure = ""
      if (tab.active) tab.run(["list"])
    }
    onSaveFailed: {
      tab.dirty = true
      tab.failure = tab.drawer.strings.t("notes.saveFailed")
    }
  }

  Timer {
    id: saveTimer
    interval: 600
    onTriggered: tab.flush()
  }
  Timer {
    id: trashTimer
    interval: 3500
    onTriggered: tab.confirmTrash = ""
  }

  // ------------------------------------------------------------- Layout
  Row {
    anchors.fill: parent
    spacing: Style.space(10)

    Rectangle {
      id: listCard
      width: Math.round(parent.width * 0.31)
      height: parent.height
      radius: drawer.cardRadius
      color: drawer.cardSurface
      border.width: 1
      border.color: drawer.outlineSubtle

      DrawerField {
        id: search
        drawer: tab.drawer
        anchors.left: parent.left
        anchors.right: addButton.left
        anchors.top: parent.top
        anchors.margins: Style.space(10)
        anchors.rightMargin: Style.space(6)
        implicitHeight: Style.space(32)
        icon: "󰍉"
        placeholder: drawer.strings.t("notes.search")
        onTextChanged: tab.filter = text
      }
      RoundButton {
        id: addButton
        drawer: tab.drawer
        anchors.right: parent.right
        anchors.rightMargin: Style.space(10)
        anchors.verticalCenter: search.verticalCenter
        size: Style.space(32)
        filled: true
        icon: "󰐕"
        onClicked: tab.create()
      }

      ListView {
        anchors.top: search.bottom
        anchors.topMargin: Style.space(8)
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.leftMargin: Style.space(8)
        anchors.rightMargin: Style.space(8)
        anchors.bottomMargin: Style.space(8)
        clip: true
        spacing: Style.space(3)
        boundsBehavior: Flickable.StopAtBounds
        model: tab.shown

        delegate: Rectangle {
          id: noteRow
          required property var modelData
          readonly property bool chosen: modelData.name === tab.current
          readonly property bool armed: tab.confirmTrash === modelData.name

          width: ListView.view.width
          height: Style.space(46)
          radius: Style.space(11)
          color: chosen ? drawer.accentSoftHover : (noteHover.hovered ? drawer.cardSurfaceHigh : "transparent")

          HoverHandler { id: noteHover }

          MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: tab.open(noteRow.modelData.name)
          }

          Column {
            anchors.left: parent.left
            anchors.leftMargin: Style.space(12)
            anchors.right: trashButton.left
            anchors.rightMargin: Style.space(4)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(2)

            PlainText {
              width: parent.width
              text: noteRow.armed ? drawer.strings.t("tools.deleteConfirm") : noteRow.modelData.name
              color: noteRow.armed ? drawer.urgent : drawer.fgPrimary
              font.pixelSize: Style.font.caption
              font.bold: true
              elide: Text.ElideRight
            }
            PlainText {
              width: parent.width
              text: tab.drawer.planner.dayLabel(noteRow.modelData.modified)
                + (noteRow.modelData.preview !== "" ? "  " + noteRow.modelData.preview : "")
              color: drawer.fgMuted
              font.pixelSize: Math.max(9, Style.font.caption - 1)
              elide: Text.ElideRight
            }
          }

          RoundButton {
            id: trashButton
            drawer: tab.drawer
            anchors.right: parent.right
            anchors.rightMargin: Style.space(6)
            anchors.verticalCenter: parent.verticalCenter
            opacity: noteHover.hovered || noteRow.armed ? 1 : 0
            icon: "󰆴"
            danger: true
            onClicked: tab.trash(noteRow.modelData.name)
          }
        }
      }
    }

    Rectangle {
      width: parent.width - listCard.width - parent.spacing
      height: parent.height
      radius: drawer.cardRadius
      color: drawer.cardSurface
      border.width: 1
      border.color: drawer.outlineSubtle

      Column {
        anchors.centerIn: parent
        visible: tab.current === ""
        spacing: Style.space(10)

        PlainText {
          anchors.horizontalCenter: parent.horizontalCenter
          text: "󰠮"
          color: Util.alpha(drawer.accent, 0.6)
          font.pixelSize: Style.space(36)
        }
        RoundButton {
          drawer: tab.drawer
          anchors.horizontalCenter: parent.horizontalCenter
          size: Style.space(30)
          filled: true
          icon: "󰐕"
          label: drawer.strings.t("notes.new")
          onClicked: tab.create()
        }
      }

      Item {
        anchors.fill: parent
        anchors.margins: Style.space(12)
        visible: tab.current !== ""

        DrawerField {
          id: title
          drawer: tab.drawer
          plain: true
          bold: true
          fontSize: Style.font.subtitle
          anchors.top: parent.top
          anchors.left: parent.left
          anchors.right: status.left
          anchors.rightMargin: Style.space(8)
          height: Style.space(32)
          placeholder: tab.current
          onAccepted: body.forceActiveFocus()
          onEditingEnded: tab.rename(text)
        }
        PlainText {
          id: status
          anchors.right: parent.right
          anchors.rightMargin: Style.space(6)
          anchors.verticalCenter: title.verticalCenter
          text: tab.failure !== "" ? tab.failure : drawer.strings.t(tab.dirty ? "notes.saving" : "notes.saved")
          color: tab.failure !== "" ? drawer.urgent : drawer.fgMuted
          font.pixelSize: Style.font.caption
        }

        Flickable {
          id: scroller
          anchors.top: title.bottom
          anchors.topMargin: Style.space(6)
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.bottom: parent.bottom
          contentWidth: width
          contentHeight: Math.max(height, body.implicitHeight)
          clip: true
          boundsBehavior: Flickable.StopAtBounds

          function follow(rect) {
            if (rect.y < contentY) contentY = rect.y
            else if (rect.y + rect.height > contentY + height) contentY = rect.y + rect.height - height
          }

          TextEdit {
            id: body
            width: scroller.width
            height: scroller.contentHeight
            leftPadding: Style.space(6)
            rightPadding: Style.space(10)
            color: drawer.fgPrimary
            selectionColor: drawer.accent
            selectedTextColor: drawer.onAccent
            selectByMouse: true
            textFormat: TextEdit.PlainText
            wrapMode: TextEdit.Wrap
            readOnly: tab.loading
            font.family: Style.font.family
            font.pixelSize: Style.font.bodySmall
            onCursorRectangleChanged: scroller.follow(cursorRectangle)
            onTextChanged: {
              if (tab.filling || tab.current === "") return
              tab.dirty = true
              saveTimer.restart()
            }
            onActiveFocusChanged: {
              if (activeFocus) drawer.focusedInput = body
              else if (drawer.focusedInput === body) drawer.focusedInput = null
            }
            Keys.onEscapePressed: drawer.releaseInput()

            PlainText {
              visible: body.text === "" && body.preeditText === ""
              x: body.leftPadding
              text: drawer.strings.t("notes.placeholder")
              color: drawer.fgMuted
              font: body.font
            }
          }
        }
      }
    }
  }
}
