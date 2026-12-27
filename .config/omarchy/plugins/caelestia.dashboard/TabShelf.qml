import QtQuick
import Quickshell.Io
import qs.Commons

// A place to put files down for a moment. Only their paths are remembered:
// the files stay where they are. Drag them out again, copy or convert them.
Item {
  id: tab

  required property var drawer
  property bool active: false

  readonly property var planner: drawer.planner
  readonly property string script: decodeURIComponent(String(Qt.resolvedUrl("scripts/convert.py")).replace(/^file:\/\//, ""))
  readonly property var paths: planner.shelf

  property var details: ({})      // path -> what convert.py says about it
  property var chosen: []         // selected paths; none means all
  property string message: ""

  readonly property var subject: chosen.length > 0 ? chosen : paths
  readonly property var subjectInfo: subject.map(function(path) { return details[path] })
    .filter(function(info) { return !!info && info.exists })
  readonly property var subjectPaths: subjectInfo.map(function(info) { return info.path })

  // Only what every one of the files can become
  readonly property var targets: {
    if (subjectInfo.length === 0) return []
    return subjectInfo[0].targets.filter(function(name) {
      return subjectInfo.every(function(info) { return info.targets.indexOf(name) !== -1 && info.kind === subjectInfo[0].kind })
    })
  }

  onPathsChanged: Qt.callLater(refresh)
  onActiveChanged: if (active) look()

  function refresh() {
    chosen = chosen.filter(function(path) { return paths.indexOf(path) !== -1 })
    look()
  }

  function look() {
    if (paths.length === 0) { details = ({}); return }
    if (inspector.running) { inspector.again = true; return }
    inspector.command = [script, "info"].concat(paths)
    inspector.running = true
  }

  Process {
    id: inspector
    property bool again: false
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var map = {}
        try { JSON.parse(text).forEach(function(info) { map[info.path] = info }) } catch (e) { return }
        tab.details = map
      }
    }
    onExited: if (again) { again = false; Qt.callLater(tab.look) }
  }

  function pathOf(url) {
    var text = String(url).trim()
    if (text.indexOf("file://") !== 0) return ""
    try { return decodeURIComponent(text.replace(/^file:\/\/[^\/]*/, "")).replace(/(.)\/$/, "$1") } catch (e) { return "" }
  }
  function urlOf(path) { return "file://" + path.split("/").map(encodeURIComponent).join("/") }
  function uriList(list) { return list.map(urlOf).join("\r\n") + "\r\n" }

  // Takes anything list-like of URLs. Says so when there was no file in it.
  function addUrls(urls) {
    var found = []
    for (var i = 0; i < urls.length; i++) {
      var path = pathOf(urls[i])
      if (path !== "" && found.indexOf(path) === -1) found.push(path)
    }
    if (found.length === 0) {
      tell(drawer.strings.t("shelf.notFiles"))
      return false
    }
    planner.addToShelf(found)
    chosen = found.length === paths.length ? [] : found
    return true
  }

  function tell(text) {
    message = text
    messageTimer.restart()
  }
  Timer { id: messageTimer; interval: 3500; onTriggered: tab.message = "" }

  function toggle(path) {
    chosen = chosen.indexOf(path) === -1 ? chosen.concat([path]) : chosen.filter(function(p) { return p !== path })
  }

  function copy() {
    if (subjectPaths.length === 0) return
    Util.execArgv(["wl-copy", "--type", "text/uri-list", "--", uriList(subjectPaths)])
    tell(drawer.strings.t("shelf.copied"))
  }

  Process {
    id: paster
    command: ["wl-paste", "--no-newline", "--type", "text/uri-list"]
    stdout: StdioCollector { id: pasted; waitForEnd: true }
    onExited: tab.addUrls(pasted.text.split(/\r?\n/).filter(function(line) { return line !== "" && line.charAt(0) !== "#" }))
  }

  function sizeLabel(bytes) {
    if (bytes < 1024) return bytes + " B"
    var units = ["KB", "MB", "GB", "TB"], value = bytes, unit = -1
    do { value /= 1024; unit++ } while (value >= 1000 && unit < 3)
    return (value < 10 ? value.toFixed(1) : Math.round(value)) + " " + units[unit]
  }

  readonly property var glyphs: ({
    image: "󰋩", audio: "󰎈", video: "󰕧", pdf: "󰈦", doc: "󰈙", sheet: "󰈛", slides: "󰈧", folder: "󰉋", other: "󰈔"
  })

  // --------------------------------------------------------- Converting
  property bool working: false
  property string progress: ""
  property int percent: 0
  property var outcomes: []  // { name, out, error }

  function convert(target) {
    if (working || subjectPaths.length === 0) return
    outcomes = []
    percent = 0
    progress = ""
    working = true
    converter.stopped = false
    converter.command = [script, "run", target].concat(subjectPaths)
    converter.running = true
  }

  Process {
    id: converter
    property bool stopped: false
    stdout: SplitParser {
      onRead: function(line) {
        var step
        try { step = JSON.parse(line) } catch (e) { return }
        if (step.percent !== undefined) {
          tab.percent = step.percent
          tab.progress = (step.of > 1 ? step.file + "/" + step.of + "  " : "") + step.name
        } else {
          tab.outcomes = tab.outcomes.concat([{ name: step.name, out: step.out || "", error: step.error || "" }])
        }
      }
    }
    onExited: {
      tab.working = false
      var made = tab.outcomes.filter(function(o) { return o.out !== "" }).map(function(o) { return o.out })
      if (made.length > 0) {
        tab.planner.addToShelf(made)
        tab.chosen = made
      }
      if (stopped) tab.tell(drawer.strings.t("shelf.stopped"))
      else if (!tab.active) {
        var failed = tab.outcomes.length - made.length
        Util.execArgv(["omarchy-notification-send", "-g", failed > 0 ? "󰀪" : "󰄬",
          drawer.strings.t(failed > 0 ? "shelf.someFailed" : "shelf.finished"),
          "\u200b" + tab.outcomes.map(function(o) { return o.out !== "" ? o.out.split("/").pop() : o.name + ": " + o.error }).join("\n")])
      }
    }
  }

  // ------------------------------------------------------------- Layout
  Row {
    anchors.fill: parent
    spacing: Style.space(10)

    Rectangle {
      id: filesCard
      width: Math.round((parent.width - parent.spacing) * 0.64)
      height: parent.height
      radius: drawer.cardRadius
      color: drawer.dropWaiting ? Qt.tint(drawer.cardSurface, Util.alpha(drawer.accent, 0.14)) : drawer.cardSurface
      border.width: drawer.dropWaiting ? 2 : 1
      border.color: drawer.dropWaiting ? drawer.accent : drawer.outlineSubtle
      Behavior on color { ColorAnimation { duration: Style.duration(140) } }

      Item {
        id: header
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.margins: Style.space(12)
        height: Style.space(26)

        PlainText {
          anchors.left: parent.left
          anchors.leftMargin: Style.space(4)
          anchors.right: headerButtons.left
          anchors.rightMargin: Style.space(8)
          anchors.verticalCenter: parent.verticalCenter
          text: tab.message !== "" ? tab.message
            : (tab.paths.length === 0 ? drawer.strings.t("tabs.shelf")
              : drawer.strings.t(tab.paths.length === 1 ? "shelf.oneFile" : "shelf.files").arg(tab.paths.length))
          color: tab.message !== "" ? drawer.accent : drawer.fgPrimary
          font.pixelSize: Style.font.bodySmall
          font.bold: true
          elide: Text.ElideRight
        }
        Row {
          id: headerButtons
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          spacing: Style.space(6)

          RoundButton {
            drawer: tab.drawer
            icon: "󰆒"
            label: drawer.strings.t("shelf.paste")
            onClicked: if (!paster.running) paster.running = true
          }
          RoundButton {
            drawer: tab.drawer
            visible: tab.paths.length > 0
            icon: "󰃢"
            label: drawer.strings.t("shelf.clear")
            danger: true
            onClicked: tab.planner.removeFromShelf(tab.paths)
          }
        }
      }

      Column {
        anchors.centerIn: parent
        visible: tab.paths.length === 0
        spacing: Style.space(8)

        PlainText {
          anchors.horizontalCenter: parent.horizontalCenter
          text: "󰀼"
          color: Util.alpha(drawer.accent, drawer.dropWaiting ? 1.0 : 0.6)
          font.pixelSize: Style.space(44)
        }
        PlainText {
          anchors.horizontalCenter: parent.horizontalCenter
          text: drawer.strings.t(drawer.dropWaiting ? "shelf.dropHere" : "shelf.empty")
          color: drawer.dropWaiting ? drawer.fgPrimary : drawer.fgMuted
          font.pixelSize: Style.font.caption
        }
      }

      GridView {
        id: grid
        anchors.top: header.bottom
        anchors.topMargin: Style.space(8)
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.leftMargin: Style.space(10)
        anchors.rightMargin: Style.space(10)
        anchors.bottomMargin: Style.space(8)
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        // The wheel scrolls; pressing and moving belongs to dragging files out
        interactive: false
        cellWidth: Math.floor(width / 4)
        cellHeight: Style.space(118)
        model: tab.paths

        WheelHandler {
          acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
          onWheel: function(event) {
            grid.contentY = Math.max(0, Math.min(Math.max(0, grid.contentHeight - grid.height), grid.contentY - event.angleDelta.y * 0.6))
          }
        }

        delegate: Item {
          id: tile
          required property string modelData
          readonly property var info: tab.details[modelData] || ({ name: modelData.split("/").pop(), kind: "other", size: 0, exists: true })
          readonly property bool picked: tab.chosen.indexOf(modelData) !== -1
          readonly property var load: picked ? tab.subjectPaths : [modelData]

          width: grid.cellWidth
          height: grid.cellHeight
          opacity: info.exists ? 1 : 0.45

          Drag.dragType: Drag.Automatic
          Drag.active: tileMouse.drag.active
          Drag.onDragStarted: drawer.draggingOut = true
          Drag.onDragFinished: drawer.draggingOut = false
          Drag.supportedActions: Qt.CopyAction
          Drag.proposedAction: Qt.CopyAction
          Drag.mimeData: ({ "text/uri-list": tab.uriList(tile.load) })
          Drag.hotSpot.x: Style.space(20)
          Drag.hotSpot.y: Style.space(20)

          Rectangle {
            id: face
            anchors.fill: parent
            anchors.margins: Style.space(4)
            radius: Style.space(12)
            color: tile.picked ? drawer.accentSoftHover : (tileMouse.containsMouse ? drawer.cardSurfaceHigh : "transparent")
            border.width: tile.picked ? 1 : 0
            border.color: Util.alpha(drawer.accent, 0.6)

            Item {
              id: picture
              anchors.top: parent.top
              anchors.topMargin: Style.space(8)
              anchors.horizontalCenter: parent.horizontalCenter
              width: parent.width - Style.space(20)
              height: Style.space(60)

              Image {
                id: thumb
                anchors.fill: parent
                visible: status === Image.Ready
                source: tile.info.kind === "image" && tile.info.exists ? tab.urlOf(tile.modelData) : ""
                sourceSize.width: 260
                sourceSize.height: 160
                fillMode: Image.PreserveAspectFit
                asynchronous: true
                autoTransform: true
              }
              PlainText {
                anchors.centerIn: parent
                visible: !thumb.visible
                text: tab.glyphs[tile.info.kind] || tab.glyphs.other
                color: drawer.accent
                font.pixelSize: Style.space(40)
              }
            }
            PlainText {
              id: nameText
              anchors.top: picture.bottom
              anchors.topMargin: Style.space(5)
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.margins: Style.space(6)
              horizontalAlignment: Text.AlignHCenter
              text: tile.info.name
              color: drawer.fgPrimary
              font.pixelSize: Style.font.caption
              elide: Text.ElideMiddle
            }
            PlainText {
              anchors.top: nameText.bottom
              anchors.horizontalCenter: parent.horizontalCenter
              text: !tile.info.exists ? drawer.strings.t("shelf.missing")
                : (tile.info.kind === "folder" ? drawer.strings.t("shelf.folder") : tab.sizeLabel(tile.info.size))
              color: tile.info.exists ? drawer.fgMuted : drawer.urgent
              font.pixelSize: Math.max(9, Style.font.caption - 1)
            }
          }

          Item { id: carried } // moved instead of the tile

          MouseArea {
            id: tileMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            drag.target: tile.info.exists ? carried : null
            drag.threshold: 10
            // The picture under the pointer has to exist before the drag starts
            onPressed: face.grabToImage(function(result) { tile.Drag.imageSource = result.url })
            onClicked: tab.toggle(tile.modelData)
            onDoubleClicked: if (tile.info.exists) drawer.dismissAndLaunch(["xdg-open", tile.modelData])
          }
          RoundButton {
            drawer: tab.drawer
            anchors.top: parent.top
            anchors.right: parent.right
            anchors.margins: Style.space(6)
            size: Style.space(22)
            visible: tileMouse.containsMouse || hoverSelf.hovered
            icon: "󰅖"
            danger: true
            onClicked: tab.planner.removeFromShelf([tile.modelData])
            HoverHandler { id: hoverSelf }
          }
        }
      }
    }

    // --------------------------------------------------------- Actions
    Rectangle {
      width: parent.width - filesCard.width - parent.spacing
      height: parent.height
      radius: drawer.cardRadius
      color: drawer.cardSurface
      border.width: 1
      border.color: drawer.outlineSubtle

      Column {
        id: actions
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.margins: Style.space(14)
        spacing: Style.space(10)
        opacity: tab.subjectInfo.length > 0 ? 1 : 0.45
        enabled: tab.subjectInfo.length > 0

        PlainText {
          width: parent.width
          text: tab.subjectInfo.length === 0 ? drawer.strings.t("shelf.nothing")
            : (tab.subjectInfo.length === 1 ? tab.subjectInfo[0].name
              : drawer.strings.t(tab.chosen.length > 0 ? "shelf.selected" : "shelf.all").arg(tab.subjectInfo.length))
          color: drawer.fgPrimary
          font.pixelSize: Style.font.bodySmall
          font.bold: true
          elide: Text.ElideMiddle
        }

        Flow {
          width: parent.width
          spacing: Style.space(6)

          RoundButton { drawer: tab.drawer; size: Style.space(28); icon: "󰆏"; label: drawer.strings.t("shelf.copy"); onClicked: tab.copy() }
          RoundButton {
            drawer: tab.drawer
            size: Style.space(28)
            visible: tab.subjectInfo.length === 1
            icon: "󰏌"
            label: drawer.strings.t("shelf.open")
            onClicked: drawer.dismissAndLaunch(["xdg-open", tab.subjectPaths[0]])
          }
          RoundButton {
            drawer: tab.drawer
            size: Style.space(28)
            visible: tab.subjectInfo.length === 1
            icon: "󰝰"
            label: drawer.strings.t("shelf.showFolder")
            onClicked: drawer.dismissAndLaunch(["xdg-open", tab.subjectInfo[0].folder])
          }
        }

        PlainText {
          topPadding: Style.space(4)
          text: drawer.strings.t("shelf.convert")
          color: drawer.fgMuted
          font.pixelSize: Style.font.caption
          font.bold: true
        }
        PlainText {
          visible: tab.targets.length === 0 && tab.subjectInfo.length > 0
          width: parent.width
          wrapMode: Text.Wrap
          text: drawer.strings.t(tab.subjectInfo.length > 1 ? "shelf.mixed" : "shelf.noTargets")
          color: drawer.fgMuted
          font.pixelSize: Style.font.caption
        }
        Flow {
          width: parent.width
          spacing: Style.space(6)
          enabled: !tab.working

          Repeater {
            model: tab.targets
            RoundButton {
              required property string modelData
              drawer: tab.drawer
              size: Style.space(28)
              label: drawer.strings.t("shelf.to." + (modelData === "pdf" && tab.subjectInfo.length > 1
                && tab.subjectInfo[0].kind === "image" ? "onePdf" : modelData))
              onClicked: tab.convert(modelData)
            }
          }
        }
      }

      Column {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.margins: Style.space(14)
        spacing: Style.space(6)

        Repeater {
          model: tab.working ? [] : tab.outcomes.slice(-4)
          Row {
            id: outcome
            required property var modelData
            width: parent.width
            spacing: Style.space(6)
            PlainText {
              text: outcome.modelData.error ? "󰅖" : "󰄬"
              color: outcome.modelData.error ? drawer.urgent : drawer.accent
              font.pixelSize: Style.font.caption
            }
            PlainText {
              width: parent.width - Style.space(20)
              text: outcome.modelData.error ? outcome.modelData.name + ": " + outcome.modelData.error : outcome.modelData.out.split("/").pop()
              color: outcome.modelData.error ? drawer.fgPrimary : drawer.fgMuted
              wrapMode: Text.Wrap
              maximumLineCount: 3
              elide: Text.ElideRight
              font.pixelSize: Style.font.caption
            }
          }
        }

        Item {
          visible: tab.working
          width: parent.width
          height: Style.space(44)

          PlainText {
            anchors.left: parent.left
            anchors.right: stopButton.left
            anchors.rightMargin: Style.space(8)
            anchors.top: parent.top
            anchors.topMargin: Style.space(4)
            text: tab.progress
            color: drawer.fgPrimary
            font.pixelSize: Style.font.caption
            elide: Text.ElideMiddle
          }
          RoundButton {
            id: stopButton
            drawer: tab.drawer
            anchors.right: parent.right
            anchors.top: parent.top
            icon: "󰓛"
            danger: true
            onClicked: { converter.stopped = true; converter.signal(15) }
          }
          Rectangle {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: Style.space(5)
            radius: height / 2
            color: drawer.trackFill
            Rectangle {
              id: bar
              height: parent.height
              radius: height / 2
              color: drawer.accent
              width: Math.max(height, parent.width * (tab.percent > 0 ? tab.percent / 100 : 0.15))
              Behavior on width { NumberAnimation { duration: Style.duration(200) } }
              // No percentage from this converter: breathe instead
              SequentialAnimation on opacity {
                running: tab.working && tab.percent === 0 && tab.active
                loops: Animation.Infinite
                onStopped: bar.opacity = 1
                NumberAnimation { to: 0.35; duration: 600 }
                NumberAnimation { to: 1.0; duration: 600 }
              }
            }
          }
        }
      }
    }
  }
}
