import QtQuick
import qs.Commons

// Local plain-text display element to ensure all notification strings remain
// immune to rich-text/markup interpretation (see Omarchy Plugin UI Safety).
Text {
  textFormat: Text.PlainText
  font.family: Style.font.family
}
