import QtQuick
import qs.Commons

// One vertical slider for the right-edge drawer: a pill track, a fill rising
// from the bottom, and a round knob riding the fill's top edge with its icon.
// Drag or click the track to set a value, scroll to step, click the knob
// (without dragging) to fire iconClicked.
Item {
  id: slider

  property string icon: ""
  property real ratio: 0
  property bool dimmed: false
  property bool animate: true
  property int knobSize: Style.space(28)

  property color trackColor: "#33000000"
  property color fillColor: "#ff808080"
  property color knobColor: "#ff404040"
  property color iconColor: "#ffffffff"

  readonly property bool pressed: dragArea.pressed
  readonly property bool hovered: dragArea.containsMouse

  signal moved(real ratio)
  signal iconClicked()
  signal stepped(int direction)

  readonly property real span: Math.max(1, track.height - slider.knobSize)
  readonly property real clampedRatio: Math.max(0, Math.min(1, slider.ratio))

  Rectangle {
    id: track
    anchors.horizontalCenter: parent.horizontalCenter
    width: slider.knobSize
    height: parent.height
    radius: width / 2
    color: slider.trackColor
    clip: true

    Rectangle {
      id: fill
      anchors.bottom: parent.bottom
      width: parent.width
      height: slider.knobSize + slider.span * slider.clampedRatio
      radius: width / 2
      color: slider.fillColor
      opacity: slider.dimmed ? 0.45 : 1.0

      Behavior on height {
        enabled: slider.animate && !slider.pressed
        NumberAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic }
      }
      Behavior on color { ColorAnimation { duration: Style.duration(160) } }
      Behavior on opacity { NumberAnimation { duration: Style.duration(160) } }
    }
  }

  Rectangle {
    id: knob
    x: track.x
    y: track.height - fill.height
    width: slider.knobSize
    height: slider.knobSize
    radius: width / 2
    color: slider.knobColor
    scale: dragArea.pressed ? 0.94 : 1.0

    Behavior on scale { NumberAnimation { duration: Style.duration(90) } }
    Behavior on color { ColorAnimation { duration: Style.duration(160) } }

    Text {
      textFormat: Text.PlainText
      anchors.centerIn: parent
      text: slider.icon
      font.family: Style.font.family
      font.pixelSize: Style.font.icon
      color: slider.iconColor
      Behavior on color { ColorAnimation { duration: Style.duration(160) } }
    }
  }

  MouseArea {
    id: dragArea
    anchors.fill: parent
    hoverEnabled: true
    cursorShape: Qt.PointingHandCursor
    acceptedButtons: Qt.LeftButton

    property bool onKnob: false
    property bool dragged: false
    property real pressY: 0
    property real grabOffset: 0

    function apply(y) {
      var r = (track.height - y - slider.knobSize / 2) / slider.span
      slider.moved(Math.max(0, Math.min(1, r)))
    }

    onPressed: function(mouse) {
      pressY = mouse.y
      dragged = false
      var knobCenterY = knob.y + knob.height / 2
      onKnob = Math.abs(mouse.y - knobCenterY) <= knob.height / 2
      grabOffset = onKnob ? (mouse.y - knobCenterY) : 0
      if (!onKnob) {
        dragged = true
        apply(mouse.y)
      }
    }
    onPositionChanged: function(mouse) {
      if (!pressed) return
      if (!dragged && Math.abs(mouse.y - pressY) < 3) return
      dragged = true
      apply(mouse.y - grabOffset)
    }
    onReleased: {
      if (onKnob && !dragged) slider.iconClicked()
    }
    onWheel: function(wheel) {
      if (wheel.angleDelta.y !== 0) slider.stepped(wheel.angleDelta.y > 0 ? 1 : -1)
      wheel.accepted = true
    }
  }
}
