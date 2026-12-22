import QtQuick
import qs.Commons
import qs.Commons as Commons

// 3-row emoji grid for the Deck "emoji" mode.
// Shares the same keyboard-first model as DeckStrip without taking focus:
// parent handles keys and calls next/previous/up/down/pageUp/pageDown/first/last.
Item {
  id: root

  property var model: []
  property int currentIndex: 0
  property bool active: true

  signal activated(int index)

  focus: false
  activeFocusOnTab: false

  readonly property int rows: 3
  readonly property int captionHeight: Style.space(22)
  readonly property int captionGap: Style.space(4)
  readonly property int gridAreaHeight: Math.max(Style.space(120), height - captionHeight - captionGap)
  readonly property int cellHeight: Math.max(Style.space(40), Math.floor(gridAreaHeight / rows))
  readonly property int cellWidth: Math.max(Style.space(46), Math.round(cellHeight * 0.92))
  readonly property int columns: Math.max(1, Math.floor(width / cellWidth))
  readonly property int count: modelLength()
  readonly property var currentEmoji: (currentIndex >= 0 && currentIndex < count) ? model[currentIndex] : null

  function modelLength() {
    return model ? (model.length !== undefined ? model.length : (model.count || 0)) : 0
  }

  function clampIndex(i) {
    var n = modelLength()
    if (n <= 0) return 0
    return Math.max(0, Math.min(n - 1, i))
  }

  function revealCurrent() {
    if (modelLength() > 0 && currentIndex >= 0 && currentIndex < modelLength()) {
      grid.positionViewAtIndex(currentIndex, GridView.Contain)
    }
  }

  function next() { currentIndex = clampIndex(currentIndex + 1) }
  function previous() { currentIndex = clampIndex(currentIndex - 1) }
  function up() {
    if (currentIndex - columns >= 0) currentIndex = currentIndex - columns
  }
  function down() {
    if (currentIndex + columns < modelLength()) currentIndex = currentIndex + columns
  }
  function pageUp() { currentIndex = clampIndex(currentIndex - columns * rows) }
  function pageDown() { currentIndex = clampIndex(currentIndex + columns * rows) }
  function first() { currentIndex = 0 }
  function last() { currentIndex = clampIndex(modelLength() - 1) }

  onCurrentIndexChanged: {
    if (modelLength() === 0) return
    var c = clampIndex(currentIndex)
    if (c !== currentIndex) currentIndex = c
    Qt.callLater(revealCurrent)
  }

  onModelChanged: {
    var n = modelLength()
    if (n === 0) {
      currentIndex = 0
    } else {
      var c = clampIndex(currentIndex)
      if (c !== currentIndex) currentIndex = c
    }
    Qt.callLater(revealCurrent)
  }

  onColumnsChanged: Qt.callLater(revealCurrent)

  GridView {
    id: grid
    anchors.top: parent.top
    anchors.horizontalCenter: parent.horizontalCenter
    width: root.columns * root.cellWidth
    height: root.cellHeight * root.rows
    cellWidth: root.cellWidth
    cellHeight: root.cellHeight
    model: root.active ? root.model : []
    clip: true
    focus: false
    activeFocusOnTab: false
    boundsBehavior: Flickable.StopAtBounds
    cacheBuffer: root.cellHeight * 2

    WheelHandler {
      acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
      target: null
      onWheel: function(event) {
        var delta = event.pixelDelta.y * Style.touchpadScrollFactor || event.angleDelta.y / 120 * root.cellHeight
        if (delta === 0) return
        var bottom = grid.originY + Math.max(0, grid.contentHeight - grid.height)
        grid.contentY = Math.max(grid.originY, Math.min(bottom, grid.contentY - delta))
        event.accepted = true
      }
    }

    delegate: Item {
      id: cell
      required property int index
      required property var modelData

      readonly property bool selected: cell.index === root.currentIndex

      width: root.cellWidth
      height: root.cellHeight

      Rectangle {
        anchors.fill: parent
        anchors.margins: Style.space(3)
        radius: Style.space(10)
        color: cell.selected
          ? Util.alpha(Commons.Color.accent, 0.22)
          : (cellMouse.containsMouse ? Util.alpha(Commons.Color.foreground, 0.08) : "transparent")
        border.width: cell.selected ? 2 : 1
        border.color: cell.selected
          ? Commons.Color.accent
          : (cellMouse.containsMouse ? Util.alpha(Commons.Color.foreground, 0.14) : "transparent")

        Behavior on color { ColorAnimation { duration: Style.duration(90) } }

        Text {
          textFormat: Text.PlainText
          anchors.centerIn: parent
          text: cell.modelData && cell.modelData.e ? String(cell.modelData.e) : ""
          font.family: Style.font.family
          font.pixelSize: Style.font.display
          horizontalAlignment: Text.AlignHCenter
          verticalAlignment: Text.AlignVCenter
        }

        MouseArea {
          id: cellMouse
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: {
            root.currentIndex = cell.index
            root.activated(cell.index)
          }
        }
      }
    }
  }

  // Selected emoji + keyword caption under the 3-row grid
  Item {
    anchors.left: parent.left
    anchors.right: parent.right
    anchors.bottom: parent.bottom
    height: root.captionHeight
    visible: root.count > 0 && root.currentEmoji !== null

    Text {
      textFormat: Text.PlainText
      anchors.centerIn: parent
      width: Math.min(implicitWidth, parent.width - Style.space(16))
      text: root.currentEmoji
        ? (String(root.currentEmoji.e || "") + "  " + String(root.currentEmoji.k || ""))
        : ""
      color: Util.alpha(Commons.Color.foreground, 0.72)
      font.family: Style.font.family
      font.pixelSize: Style.font.caption
      elide: Text.ElideRight
      horizontalAlignment: Text.AlignHCenter
    }
  }
}
