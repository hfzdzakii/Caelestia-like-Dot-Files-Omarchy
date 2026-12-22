import QtQuick
import qs.Commons

// Local plain-text display element to ensure all dynamic strings stay safe
// against rich-text/markup interpretation (see Omarchy Plugin UI Safety).
Text {
  textFormat: Text.PlainText
  font.family: Style.font.family
}
