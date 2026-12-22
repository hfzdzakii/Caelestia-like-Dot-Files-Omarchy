import QtQuick
import qs.Commons
import qs.Commons as Commons

// Card face for the Deck "clipboard" mode, used through DeckStrip.cardContent.
// DeckStrip supplies the rounded mask, outline, pin badge, labels and dimming;
// this only draws what is inside the card: a text excerpt, an image thumbnail,
// or a file entry (preview when the file is an image, icon + name otherwise).
//
// modelData: { kind: "text" | "image" | "file", excerpt, previewImage, fileName, ... }
// (built by Deck.qml buildClipItems)
Item {
  id: root

  required property var modelData
  required property int index
  required property bool isCurrent
  required property real cardWidth
  required property real cardHeight

  readonly property string kind: modelData && modelData.kind ? String(modelData.kind) : "text"
  readonly property string imagePath: modelData && modelData.previewImage ? String(modelData.previewImage) : ""
  readonly property int pad: Style.space(9)
  // Room for the kind icon row (icon at y = space(6)) so the excerpt starts below it.
  readonly property int headerHeight: Style.space(6) + Math.round(Style.font.icon * 1.35) + Style.space(5)
  readonly property color fg: Commons.Color.foreground
  readonly property bool imageReady: preview.status === Image.Ready
  readonly property string kindIcon: kind === "image" ? "\uDB80\uDE1F" : (kind === "file" ? "\uDB80\uDE14" : "\uDB80\uDE19")

  function fileUrl(path) {
    if (!path) return ""
    return "file://" + String(path).split("/").map(encodeURIComponent).join("/")
  }

  Rectangle {
    anchors.fill: parent
    color: Qt.tint(Commons.Color.bar.background, Util.alpha(Commons.Color.accent, 0.07))
  }

  // Image and image-file entries: thumbnail decoded at a bounded size, kept in
  // aspect so a screenshot is never cropped.
  Image {
    id: preview
    anchors.fill: parent
    anchors.margins: 1
    visible: root.imagePath !== ""
    asynchronous: true
    cache: false
    smooth: true
    fillMode: Image.PreserveAspectFit
    sourceSize.width: Math.round(root.cardWidth * 2)
    sourceSize.height: Math.round(root.cardHeight * 2)
    source: root.imagePath !== "" ? root.fileUrl(root.imagePath) : ""
    opacity: status === Image.Ready ? 1 : 0
    Behavior on opacity { NumberAnimation { duration: Style.duration(160) } }
  }

  // Text entries: multi-line excerpt below a small kind icon.
  Text {
    textFormat: Text.PlainText
    visible: root.kind === "text"
    x: root.pad
    y: root.headerHeight
    width: root.width - root.pad * 2
    height: root.height - root.headerHeight - root.pad
    text: root.modelData && root.modelData.excerpt ? String(root.modelData.excerpt) : ""
    wrapMode: Text.WrapAtWordBoundaryOrAnywhere
    maximumLineCount: 6
    elide: Text.ElideRight
    clip: true
    lineHeight: 1.12
    font.family: Style.font.family
    font.pixelSize: Style.font.caption + 1
    color: Util.alpha(root.fg, 0.92)
  }

  // File entries without an image preview (or while it fails to load).
  Column {
    visible: root.kind === "file" && !root.imageReady
    anchors.centerIn: parent
    width: root.width - root.pad * 2
    spacing: Style.space(6)

    Text {
      textFormat: Text.PlainText
      anchors.horizontalCenter: parent.horizontalCenter
      text: "\uDB80\uDE14"
      font.family: Style.font.family
      font.pixelSize: Style.font.display
      color: Util.alpha(root.fg, 0.55)
    }

    Text {
      textFormat: Text.PlainText
      width: parent.width
      horizontalAlignment: Text.AlignHCenter
      wrapMode: Text.WrapAtWordBoundaryOrAnywhere
      maximumLineCount: 3
      elide: Text.ElideMiddle
      text: root.modelData && root.modelData.fileName ? String(root.modelData.fileName) : ""
      font.family: Style.font.family
      font.pixelSize: Style.font.caption + 1
      color: Util.alpha(root.fg, 0.9)
    }
  }

  // Image entry whose file is gone or still decoding.
  Text {
    textFormat: Text.PlainText
    visible: root.kind === "image" && !root.imageReady
    anchors.centerIn: parent
    text: "\uDB80\uDE1F"
    font.family: Style.font.family
    font.pixelSize: Style.font.display
    color: Util.alpha(root.fg, 0.4)
  }

  // Kind icon, top left (the pin badge sits top right, drawn by DeckStrip).
  Text {
    textFormat: Text.PlainText
    visible: root.kind === "text" || root.imageReady
    x: root.pad
    y: Style.space(6)
    text: root.kindIcon
    font.family: Style.font.family
    font.pixelSize: Style.font.icon
    color: root.imageReady ? Util.alpha("#ffffff", 0.85) : Util.alpha(root.fg, 0.5)
    style: root.imageReady ? Text.Outline : Text.Normal
    styleColor: Util.alpha("#000000", 0.55)
  }
}
