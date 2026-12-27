import QtQuick
import qs.Commons

// One-line text box. While it has the keyboard the drawer's own keys are off.
Rectangle {
  id: field

  required property var drawer
  property alias text: input.text
  property string icon: ""
  property string placeholder: ""
  property string hint: ""      // right-hand note, such as the date that was understood
  property bool hintIsError: false
  property bool plain: false    // no box, for editing in place
  property real fontSize: Style.font.bodySmall
  property bool bold: false

  signal accepted(string text)
  signal editingEnded() // lost the keyboard

  function edit() {
    input.forceActiveFocus()
    input.cursorPosition = input.text.length
  }

  function selectAll() { input.selectAll() }

  implicitHeight: Style.space(36)
  radius: plain ? Style.space(6) : height / 2
  color: plain && !input.activeFocus ? "transparent" : drawer.cardSurfaceHigh
  border.width: plain && !input.activeFocus ? 0 : 1
  border.color: input.activeFocus ? Util.alpha(drawer.accent, 0.7) : drawer.outlineSubtle

  Behavior on border.color { ColorAnimation { duration: Style.duration(120) } }

  PlainText {
    id: iconText
    visible: field.icon !== ""
    anchors.left: parent.left
    anchors.leftMargin: Style.space(13)
    anchors.verticalCenter: parent.verticalCenter
    text: field.icon
    color: drawer.accent
    font.pixelSize: Style.font.body
  }

  TextInput {
    id: input
    anchors.left: iconText.visible ? iconText.right : parent.left
    anchors.leftMargin: Style.space(field.plain ? 6 : 9)
    anchors.right: hintText.visible ? hintText.left : parent.right
    anchors.rightMargin: Style.space(field.plain ? 6 : 12)
    anchors.verticalCenter: parent.verticalCenter
    color: drawer.fgPrimary
    selectionColor: drawer.accent
    selectedTextColor: drawer.onAccent
    selectByMouse: true
    clip: true
    maximumLength: 500
    font.family: Style.font.family
    font.pixelSize: field.fontSize
    font.bold: field.bold

    onActiveFocusChanged: {
      if (activeFocus) {
        drawer.focusedInput = input
      } else {
        if (drawer.focusedInput === input) drawer.focusedInput = null
        field.editingEnded()
      }
    }
    onAccepted: field.accepted(text)
    Keys.onPressed: function(event) {
      if (event.key === Qt.Key_Escape || event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) {
        drawer.releaseInput()
        event.accepted = true
      }
    }

    PlainText {
      visible: input.text === "" && input.preeditText === ""
      text: field.placeholder
      color: drawer.fgMuted
      font: input.font
      width: parent.width
      elide: Text.ElideRight
    }
  }

  PlainText {
    id: hintText
    visible: field.hint !== ""
    anchors.right: parent.right
    anchors.rightMargin: Style.space(14)
    anchors.verticalCenter: parent.verticalCenter
    text: field.hint
    color: field.hintIsError ? drawer.fgMuted : drawer.accent
    font.pixelSize: Style.font.caption
    font.bold: !field.hintIsError
  }
}
