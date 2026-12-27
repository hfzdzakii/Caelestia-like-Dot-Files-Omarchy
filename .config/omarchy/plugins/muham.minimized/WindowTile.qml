import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons

// One minimized window: preview on top, app icon and title below.
Item {
  id: tile

  property var toplevel: null
  property string fallbackTitle: ""
  property bool selected: false
  property bool armed: false
  property bool live: false
  property int previewHeight: 90
  property color surfaceColor: "black"

  signal activated()
  signal closeRequested()
  signal pointerMoved()

  readonly property var ipc: toplevel && toplevel.lastIpcObject ? toplevel.lastIpcObject : ({})
  readonly property string cls: String((toplevel && toplevel.wayland && toplevel.wayland.appId) || ipc["class"] || "")
  readonly property string title: String((toplevel && toplevel.title) || ipc.title || cls || fallbackTitle)
  readonly property real windowAspect: ipc.size && ipc.size[1] > 0 ? ipc.size[0] / ipc.size[1] : 16 / 9

  readonly property string iconSource: {
    var apps = DesktopEntries.applications.values
    var entry = cls ? DesktopEntries.heuristicLookup(cls) : null
    var hostEnd = cls.indexOf("__")
    if (!entry && cls.indexOf("chrome-") === 0 && hostEnd > 7) {
      // A web app's class carries its host: chrome-<host>__<path>-<profile>.
      var host = cls.slice(0, hostEnd + 2)
      for (var i = 0; i < apps.length && !entry; i++)
        if (String(apps[i].startupClass || "").indexOf(host) === 0) entry = apps[i]
    }
    var names = [entry && entry.icon ? String(entry.icon) : "", cls]
    if (cls.indexOf("org.omarchy.") === 0) names.push(cls.slice(12), "omarchy")
    if (cls.indexOf("chrome-") === 0) names.push("google-chrome", "chromium")
    names.push("application-x-executable")
    for (var n = 0; n < names.length; n++) {
      if (!names[n]) continue
      if (names[n].charAt(0) === "/") return "file://" + names[n]
      var path = Quickshell.iconPath(names[n], true)
      if (path) return path
    }
    return ""
  }

  implicitHeight: previewHeight + label.height

  Item {
    id: body
    anchors.fill: parent
    transform: Translate {
      y: tile.selected ? -Style.space(2) : 0
      Behavior on y { NumberAnimation { duration: Style.duration(130); easing.type: Easing.OutCubic } }
    }

    Rectangle {
      id: preview
      width: parent.width
      height: tile.previewHeight
      radius: Style.space(10)
      color: tile.surfaceColor

      Item {
        id: previewMask
        anchors.fill: picture
        visible: false
        layer.enabled: true
        Rectangle { anchors.fill: parent; radius: Style.space(7); color: "black" }
      }

      Item {
        id: picture
        readonly property real pad: Style.space(5)
        readonly property real maxW: preview.width - pad * 2
        readonly property real maxH: preview.height - pad * 2
        width: Math.round(Math.min(maxW, maxH * tile.windowAspect))
        height: Math.round(Math.min(maxH, width / tile.windowAspect))
        anchors.centerIn: parent
        opacity: capture.item && capture.item.hasContent ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic } }

        layer.enabled: true
        layer.effect: MultiEffect {
          maskEnabled: true
          maskSource: previewMask
          maskThresholdMin: 0.5
          maskSpreadAtMin: 1.0
        }

        Loader {
          id: capture
          anchors.fill: parent
          active: tile.live && !!tile.toplevel && !!tile.toplevel.wayland
          // Oversampled with mipmaps: text shrunk straight to this size aliases.
          layer.enabled: true
          layer.smooth: true
          layer.mipmap: true
          layer.textureSize: Qt.size(Math.max(1, width * 6), Math.max(1, height * 6))
          sourceComponent: ScreencopyView {
            captureSource: tile.toplevel ? tile.toplevel.wayland : null
            live: true
            paintCursor: false
          }
        }
      }

      // Stands in until the first captured frame.
      Image {
        anchors.centerIn: parent
        width: Math.round(parent.height * 0.42)
        height: width
        source: tile.iconSource
        sourceSize: Qt.size(96, 96)
        asynchronous: true
        opacity: 1 - picture.opacity
      }

      Rectangle {
        anchors.fill: parent
        radius: parent.radius
        color: "transparent"
        border.width: tile.selected || tile.armed ? 2 : 1
        border.color: tile.armed ? Commons.Color.urgent
          : tile.selected ? Commons.Color.accent
          : Util.alpha(Commons.Color.foreground, 0.12)
        Behavior on border.color { ColorAnimation { duration: Style.duration(110) } }
      }
    }

    Item {
      id: label
      anchors.top: preview.bottom
      width: parent.width
      height: Style.space(26)

      Row {
        anchors.centerIn: parent
        anchors.verticalCenterOffset: Style.space(2)
        spacing: Style.space(6)

        Image {
          id: appIcon
          width: Style.space(15)
          height: width
          anchors.verticalCenter: parent.verticalCenter
          source: tile.iconSource
          sourceSize: Qt.size(48, 48)
          asynchronous: true
        }

        Text {
          textFormat: Text.PlainText
          anchors.verticalCenter: parent.verticalCenter
          width: Math.min(implicitWidth, label.width - appIcon.width - Style.space(14))
          elide: Text.ElideRight
          maximumLineCount: 1
          text: tile.title
          color: tile.selected ? Commons.Color.foreground : Util.alpha(Commons.Color.foreground, 0.72)
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
          Behavior on color { ColorAnimation { duration: Style.duration(110) } }
        }
      }
    }

    MouseArea {
      id: bodyArea
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      acceptedButtons: Qt.LeftButton | Qt.MiddleButton
      onEntered: tile.pointerMoved()
      onPositionChanged: tile.pointerMoved()
      onClicked: function(mouse) {
        if (mouse.button === Qt.MiddleButton) tile.closeRequested()
        else tile.activated()
      }
    }

    Rectangle {
      width: Style.space(20)
      height: width
      radius: width / 2
      anchors.top: parent.top
      anchors.right: parent.right
      anchors.margins: Style.space(7)
      visible: opacity > 0
      opacity: bodyArea.containsMouse || closeArea.containsMouse ? 1 : 0
      color: closeArea.containsMouse ? Commons.Color.urgent : Util.alpha(Commons.Color.background, 0.88)
      Behavior on opacity { NumberAnimation { duration: Style.duration(110) } }
      Behavior on color { ColorAnimation { duration: Style.duration(110) } }

      Text {
        textFormat: Text.PlainText
        anchors.centerIn: parent
        text: "󰅖"
        color: closeArea.containsMouse ? Commons.Color.background : Commons.Color.foreground
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
      }

      MouseArea {
        id: closeArea
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: tile.closeRequested()
      }
    }
  }
}
