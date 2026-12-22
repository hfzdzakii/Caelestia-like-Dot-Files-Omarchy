import QtQuick
import QtQuick.Effects
import qs.Commons

// Circular masked image with a clean fallback badge when no image is available.
// Keeps the mask layer permanently enabled to avoid Qt MultiEffect cache bugs.
Item {
  id: root

  property url sourceUrl: ""
  property string fallbackText: ""
  property color fallbackBg: "transparent"
  property color fallbackFg: "#ffffff"
  property real fallbackPixelSize: Style.font.heading
  property bool fallbackBold: true
  property color borderColor: "transparent"
  property real borderWidth: 0

  readonly property bool imageReady: picture.status === Image.Ready && String(sourceUrl) !== ""

  Rectangle {
    anchors.fill: parent
    radius: width / 2
    color: root.fallbackBg
    visible: !root.imageReady

    PlainText {
      anchors.centerIn: parent
      text: root.fallbackText
      color: root.fallbackFg
      font.pixelSize: root.fallbackPixelSize
      font.bold: root.fallbackBold
    }
  }

  Image {
    id: picture
    anchors.fill: parent
    visible: false
    source: root.sourceUrl
    sourceSize.width: Math.max(2, Math.ceil(root.width * Screen.devicePixelRatio))
    sourceSize.height: Math.max(2, Math.ceil(root.height * Screen.devicePixelRatio))
    fillMode: Image.PreserveAspectCrop
    asynchronous: true
    cache: true
    smooth: true
  }

  Item {
    id: disc
    anchors.fill: parent
    visible: false
    layer.enabled: true

    Rectangle {
      anchors.fill: parent
      radius: width / 2
      color: "black"
    }
  }

  MultiEffect {
    anchors.fill: parent
    visible: root.imageReady
    source: picture
    maskEnabled: true
    maskSource: disc
    maskThresholdMin: 0.5
    maskSpreadAtMin: 1.0
  }

  Rectangle {
    anchors.fill: parent
    radius: width / 2
    color: "transparent"
    border.width: root.borderWidth
    border.color: root.borderColor
    visible: root.borderWidth > 0
  }
}
