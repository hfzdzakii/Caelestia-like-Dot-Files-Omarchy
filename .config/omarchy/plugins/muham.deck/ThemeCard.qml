import QtQuick
import qs.Commons
import qs.Commons as Commons

// Card face for the Deck "theme" mode, used through DeckStrip.cardContent.
// Shows the theme preview screenshot (or wallpaper fallback) with a compact
// palette swatch strip parsed from colors.toml.
Item {
  id: root

  required property var modelData
  required property int index
  required property bool isCurrent
  required property real cardWidth
  required property real cardHeight

  readonly property string thumbPath: modelData && modelData.thumb ? String(modelData.thumb) : ""
  readonly property string previewPath: modelData && modelData.preview ? String(modelData.preview) : ""
  readonly property string imageSource: thumbPath !== "" ? thumbPath : previewPath
  readonly property var swatches: {
    var s = modelData ? modelData.swatches : null
    if (!s || s.length === undefined) return []
    var out = []
    var n = Math.min(8, s.length)
    for (var i = 0; i < n; i++) out.push(String(s[i]))
    return out
  }
  readonly property color themeBg: (modelData && modelData.bg) ? String(modelData.bg) : Commons.Color.bar.background
  readonly property color themeAccent: (modelData && modelData.accent) ? String(modelData.accent) : Commons.Color.accent
  readonly property color themeFg: (modelData && modelData.fg) ? String(modelData.fg) : Commons.Color.foreground
  readonly property string initialLetter: (modelData && modelData.name) ? String(modelData.name).charAt(0).toUpperCase() : "T"

  function fileUrl(path) {
    if (!path) return ""
    return "file://" + String(path).split("/").map(encodeURIComponent).join("/")
  }

  Rectangle {
    anchors.fill: parent
    color: root.themeBg
  }

  Text {
    textFormat: Text.PlainText
    anchors.centerIn: parent
    anchors.verticalCenterOffset: -Style.space(8)
    visible: previewImg.status !== Image.Ready
    text: root.initialLetter
    font.family: Style.font.family
    font.pixelSize: Style.font.displayLarge
    font.bold: true
    color: Util.alpha(root.themeFg, 0.55)
  }

  Image {
    id: previewImg
    anchors.fill: parent
    asynchronous: true
    cache: false
    smooth: true
    fillMode: Image.PreserveAspectCrop
    sourceSize.width: Math.round(root.cardWidth * 2)
    source: root.imageSource !== "" ? root.fileUrl(root.imageSource) : ""
    opacity: status === Image.Ready ? 1 : 0
    Behavior on opacity { NumberAnimation { duration: Style.duration(160) } }
  }

  // Subtle bottom palette bar from the theme's colors.toml
  Rectangle {
    visible: root.swatches.length > 0
    anchors.horizontalCenter: parent.horizontalCenter
    anchors.bottom: parent.bottom
    anchors.bottomMargin: Style.space(6)
    height: Style.space(16)
    width: swatchRow.implicitWidth + Style.space(10)
    radius: height / 2
    color: Qt.rgba(0, 0, 0, 0.62)
    border.width: 1
    border.color: Util.alpha(root.themeAccent, 0.45)

    Row {
      id: swatchRow
      anchors.centerIn: parent
      spacing: Style.space(4)

      Repeater {
        model: root.swatches
        Rectangle {
          required property string modelData
          width: Style.space(8)
          height: Style.space(8)
          radius: width / 2
          color: modelData
          border.width: 1
          border.color: Qt.rgba(1, 1, 1, 0.25)
        }
      }
    }
  }
}
