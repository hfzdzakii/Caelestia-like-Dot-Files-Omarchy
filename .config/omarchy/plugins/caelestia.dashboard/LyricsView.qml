import QtQuick
import Quickshell.Io
import qs.Commons

// Lyrics that follow the song. Nothing is looked up unless this is on screen.
Rectangle {
  id: view

  required property var drawer
  property bool active: false
  property real position: 0
  property real length: 0
  property bool canSeek: false
  signal seek(real seconds)

  readonly property string script: decodeURIComponent(String(Qt.resolvedUrl("scripts/lyrics.py")).replace(/^file:\/\//, ""))
  readonly property int longestSong: 20 * 60
  readonly property bool tooLong: length > longestSong
  readonly property string song: !drawer.hasMedia || drawer.mediaTitle === "" ? ""
    : JSON.stringify([drawer.mediaTitle, drawer.mediaArtist, drawer.mediaAlbum, String(Math.round(length))])

  property string answered: ""   // the song the lines belong to
  property string state_: ""
  property var lines: []
  readonly property bool fresh: song !== "" && answered === song
  readonly property bool synced: fresh && state_ === "synced"
  readonly property bool readable: fresh && lines.length > 0

  // A line lights up a touch early, it reads better than late
  readonly property int currentLine: {
    if (!synced) return -1
    var found = -1
    for (var i = 0; i < lines.length && lines[i].at <= position + 0.2; i++) found = i
    return found
  }

  radius: drawer.cardRadius
  color: drawer.cardSurface
  border.width: 1
  border.color: drawer.outlineSubtle

  onSongChanged: settle.restart()
  onActiveChanged: if (active) settle.restart()

  // Players announce title, artist and length one after the other
  Timer {
    id: settle
    interval: 500
    onTriggered: view.lookUp()
  }

  function lookUp() {
    if (!active || song === "" || tooLong || finder.running) return
    if (fresh && state_ !== "offline") return
    finder.asked = song
    finder.command = [script].concat(JSON.parse(song))
    finder.running = true
  }

  Process {
    id: finder
    property string asked: ""
    stdout: StdioCollector { id: found; waitForEnd: true }
    onExited: {
      var result = { state: "offline", lines: [] }
      try { result = JSON.parse(found.text) } catch (e) {}
      view.lines = result.lines
      view.state_ = result.state
      view.answered = asked
      list.held = false
      Qt.callLater(list.jump)
      if (asked !== view.song) settle.restart()
    }
  }

  Column {
    anchors.centerIn: parent
    width: parent.width - Style.space(40)
    visible: !view.readable
    spacing: Style.space(8)

    PlainText {
      anchors.horizontalCenter: parent.horizontalCenter
      text: "󰎈"
      color: Util.alpha(drawer.accent, 0.6)
      font.pixelSize: Style.space(36)
    }
    PlainText {
      width: parent.width
      horizontalAlignment: Text.AlignHCenter
      wrapMode: Text.Wrap
      text: drawer.strings.t("lyrics." + (view.song === "" ? "idle"
        : (view.tooLong ? "tooLong" : (!view.fresh ? "searching" : view.state_))))
      color: drawer.fgMuted
      font.pixelSize: Style.font.caption
    }
  }

  ListView {
    id: list
    // Scrolled by hand: leave it there for a while, then follow the song again
    property bool held: false

    function jump() {
      if (view.currentLine < 0) positionViewAtBeginning()
      else positionViewAtIndex(view.currentLine, ListView.Center)
    }

    visible: view.readable
    anchors.fill: parent
    anchors.margins: Style.space(12)
    anchors.bottomMargin: note.visible ? Style.space(30) : Style.space(12)
    clip: true
    boundsBehavior: Flickable.StopAtBounds
    model: view.lines.length
    currentIndex: view.currentLine
    highlightFollowsCurrentItem: view.synced && !held
    highlightRangeMode: view.synced && !held ? ListView.ApplyRange : ListView.NoHighlightRange
    preferredHighlightBegin: height * 0.36
    preferredHighlightEnd: height * 0.52
    highlightMoveDuration: Style.duration(320)
    highlightMoveVelocity: -1

    onMovementStarted: { held = true; release.stop() }
    onMovementEnded: release.restart()
    Timer { id: release; interval: 4000; onTriggered: list.held = false }

    WheelHandler {
      acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
      onWheel: function(event) {
        list.held = true
        release.restart()
        var top = list.originY
        var bottom = Math.max(top, top + list.contentHeight - list.height)
        list.contentY = Math.max(top, Math.min(bottom, list.contentY - event.angleDelta.y * 0.6))
      }
    }

    delegate: Item {
      id: line
      required property int index
      readonly property var entry: view.lines[index] || ({ at: -1, text: "" })
      readonly property bool current: view.synced && index === view.currentLine

      width: ListView.view.width
      height: words.implicitHeight + Style.space(view.synced ? 12 : 4)

      Rectangle {
        anchors.fill: parent
        radius: Style.space(8)
        color: hover.hovered && view.synced && view.canSeek ? drawer.cardSurfaceHigh : "transparent"
      }
      PlainText {
        id: words
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.margins: Style.space(8)
        anchors.verticalCenter: parent.verticalCenter
        wrapMode: Text.Wrap
        text: line.entry.text !== "" ? line.entry.text : (view.synced ? "♪" : " ")
        color: line.current ? drawer.accent : (view.synced ? drawer.fgMuted : drawer.fgPrimary)
        opacity: line.current || !view.synced ? 1 : (line.index < view.currentLine ? 0.55 : 0.85)
        font.pixelSize: view.synced ? Style.font.body : Style.font.bodySmall
        font.bold: line.current
        Behavior on color { ColorAnimation { duration: Style.duration(200) } }
      }
      HoverHandler { id: hover; cursorShape: view.synced && view.canSeek ? Qt.PointingHandCursor : Qt.ArrowCursor }
      TapHandler {
        enabled: view.synced && view.canSeek
        onTapped: { list.held = false; view.seek(line.entry.at) }
      }
    }
  }

  PlainText {
    id: note
    visible: view.readable && !view.synced
    anchors.horizontalCenter: parent.horizontalCenter
    anchors.bottom: parent.bottom
    anchors.bottomMargin: Style.space(9)
    text: drawer.strings.t("lyrics.notSynced")
    color: drawer.fgMuted
    font.pixelSize: Math.max(9, Style.font.caption - 1)
  }
}
