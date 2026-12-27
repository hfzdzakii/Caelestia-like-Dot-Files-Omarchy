import QtQuick
import qs.Commons

// Small round icon button used inside cards and rows.
Rectangle {
  id: button

  required property var drawer
  property string icon: ""
  property string label: ""   // makes it a pill
  property bool danger: false
  property bool filled: false
  property bool selected: false
  property real size: Style.space(24)
  signal clicked()

  readonly property color tone: danger ? drawer.urgent : drawer.accent

  width: label !== "" ? row.implicitWidth + Style.space(18) : size
  height: size
  radius: height / 2
  opacity: enabled ? 1.0 : 0.4
  color: filled || selected
    ? (mouse.containsMouse ? Qt.lighter(tone, 1.07) : tone)
    : (mouse.containsMouse ? Util.alpha(tone, 0.22) : (label !== "" ? drawer.cardSurfaceHigh : "transparent"))
  scale: mouse.pressed ? 0.94 : 1.0

  Behavior on color { ColorAnimation { duration: Style.duration(110) } }
  Behavior on scale { NumberAnimation { duration: Style.duration(80) } }

  Row {
    id: row
    anchors.centerIn: parent
    spacing: Style.space(5)

    PlainText {
      visible: button.icon !== ""
      anchors.verticalCenter: parent.verticalCenter
      text: button.icon
      color: button.filled || button.selected
        ? (button.danger ? drawer.onUrgent : drawer.onAccent)
        : (mouse.containsMouse ? button.tone : drawer.fgMuted)
      font.pixelSize: Math.round(button.size * 0.54)
    }
    PlainText {
      visible: button.label !== ""
      anchors.verticalCenter: parent.verticalCenter
      text: button.label
      color: button.filled || button.selected
        ? (button.danger ? drawer.onUrgent : drawer.onAccent)
        : (mouse.containsMouse ? button.tone : drawer.fgPrimary)
      font.pixelSize: Style.font.caption
      font.bold: button.filled || button.selected
    }
  }

  MouseArea {
    id: mouse
    anchors.fill: parent
    hoverEnabled: true
    cursorShape: Qt.PointingHandCursor
    onClicked: button.clicked()
  }
}
