import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons

// Scaled-down live preview of a single Hyprland window for the ALT + TAB
// window-stack drawer, matching WorkspacePreview's card frame and live
// ScreencopyView behavior.
Item {
  id: root

  property string windowAddress: ""
  property string windowClass: ""
  property string windowTitle: ""
  property var chromeProfiles: ({})
  property bool hasTopRightBadge: false
  property real aspect: 16 / 9
  property bool live: true
  property int revision: 0

  implicitWidth: 240
  implicitHeight: Math.round(implicitWidth / aspect)

  onRevisionChanged: Hyprland.refreshToplevels()
  Component.onCompleted: Hyprland.refreshToplevels()

  function normAddr(addr) {
    return String(addr || "").trim().toLowerCase().replace(/^0x/, "")
  }

  readonly property string targetNorm: normAddr(windowAddress)

  readonly property var toplevel: {
    root.revision
    if (targetNorm === "") return null
    const list = Hyprland.toplevels.values
    for (let i = 0; i < list.length; i++) {
      const t = list[i]
      if (!t) continue
      if (normAddr(t.address) === targetNorm) return t
      const o = t.lastIpcObject
      if (o && normAddr(o.address) === targetNorm) return t
    }
    return null
  }

  readonly property var ipc: toplevel ? toplevel.lastIpcObject : null
  readonly property string cls: (ipc && ipc["class"]) ? String(ipc["class"]) : root.windowClass
  readonly property string title: (ipc && ipc.title) ? String(ipc.title) : root.windowTitle
  readonly property var chromeProfile: (chromeProfiles && targetNorm !== "" && chromeProfiles[targetNorm])
    ? chromeProfiles[targetNorm]
    : null

  readonly property real winAspect: {
    if (ipc && ipc.size && ipc.size.length >= 2 && ipc.size[1] > 0) {
      return Math.max(0.45, Math.min(2.4, ipc.size[0] / ipc.size[1]))
    }
    return root.aspect
  }

  readonly property string iconName: {
    const _rev = DesktopEntries.applications.values.length
    const entry = cls ? DesktopEntries.heuristicLookup(cls) : null
    return entry && entry.icon ? entry.icon : cls
  }

  readonly property string iconSource: {
    if (!iconName) return ""
    if (iconName.charAt(0) === "/") return "file://" + iconName
    return Quickshell.iconPath(iconName, true)
  }

  function tintForClass(name) {
    let h = 0
    for (let i = 0; i < name.length; i++) h = (h * 31 + name.charCodeAt(i)) % 360
    return Qt.hsla(h / 360, 0.28, 0.2, 1)
  }

  readonly property real frameW: Math.max(1, Math.min(width, height * aspect))
  readonly property real frameH: frameW / aspect
  readonly property int frameRadius: Style.space(8)
  readonly property bool fillFrame: Math.abs(winAspect - aspect) < 0.08

  Item {
    id: frame
    width: root.frameW
    height: root.frameH
    anchors.centerIn: parent

    Rectangle {
      anchors.fill: parent
      radius: root.frameRadius
      color: Qt.rgba(0.075, 0.08, 0.1, 1)
      border.width: 1
      border.color: Qt.rgba(1, 1, 1, 0.07)

      gradient: Gradient {
        orientation: Gradient.Vertical
        GradientStop { position: 0; color: Qt.rgba(0.11, 0.115, 0.14, 1) }
        GradientStop { position: 1; color: Qt.rgba(0.06, 0.065, 0.08, 1) }
      }
    }

    Item {
      id: previewArea
      anchors.fill: parent
      anchors.margins: root.fillFrame ? 1 : Style.space(6)

      readonly property real boxW: Math.max(4, width)
      readonly property real boxH: Math.max(4, height)
      readonly property real fittedW: root.fillFrame ? boxW : Math.min(boxW, boxH * root.winAspect)
      readonly property real fittedH: root.fillFrame ? boxH : fittedW / root.winAspect

      Item {
        id: windowBox
        width: Math.round(previewArea.fittedW)
        height: Math.round(previewArea.fittedH)
        anchors.centerIn: parent

        readonly property int boxRadius: root.fillFrame ? Math.max(2, root.frameRadius - 1) : Style.space(6)

        Item {
          id: maskShape
          anchors.fill: parent
          visible: false
          layer.enabled: true
          Rectangle {
            anchors.fill: parent
            radius: windowBox.boxRadius
            color: "black"
          }
        }

        Item {
          id: content
          anchors.fill: parent
          layer.enabled: true
          layer.effect: MultiEffect {
            maskEnabled: true
            maskSource: maskShape
            maskThresholdMin: 0.5
            maskSpreadAtMin: 1.0
          }

          Rectangle {
            anchors.fill: parent
            color: root.tintForClass(root.cls)
          }

          // Icon + title shown when live capture is unavailable or still starting.
          Item {
            anchors.fill: parent
            visible: !capture.hasFrame

            readonly property real iconSize: Math.max(12, Math.min(Math.min(width, height) * 0.44, 48))
            readonly property bool showTitle: width >= 56 && height >= 40

            Image {
              id: fallbackIcon
              visible: status === Image.Ready && parent.iconSize >= 10
              source: root.iconSource
              width: parent.iconSize
              height: parent.iconSize
              sourceSize: Qt.size(96, 96)
              asynchronous: true
              fillMode: Image.PreserveAspectFit
              x: (parent.width - width) / 2
              y: parent.showTitle
                ? (parent.height - height) / 2 - Style.font.caption
                : (parent.height - height) / 2
            }

            Text {
              textFormat: Text.PlainText
              visible: !fallbackIcon.visible && parent.iconSize >= 10
              anchors.centerIn: parent
              anchors.verticalCenterOffset: parent.showTitle ? -Style.font.caption : 0
              text: root.cls ? root.cls.replace(/^chrome-/, "").charAt(0).toUpperCase() : "W"
              color: Qt.rgba(1, 1, 1, 0.72)
              font.family: Style.font.family
              font.pixelSize: Math.max(10, parent.iconSize * 0.7)
              font.bold: true
            }

            Text {
              textFormat: Text.PlainText
              visible: parent.showTitle
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.bottom: parent.bottom
              anchors.margins: 4
              horizontalAlignment: Text.AlignHCenter
              elide: Text.ElideRight
              maximumLineCount: 1
              text: root.title || root.cls
              color: Qt.rgba(1, 1, 1, 0.65)
              font.family: Style.font.family
              font.pixelSize: Math.max(8, Style.font.caption - 1)
            }
          }

          Loader {
            id: capture
            anchors.fill: parent
            property bool failed: false
            property int retries: 0
            readonly property bool hasFrame: !failed && item !== null && item.hasContent
            active: root.live && !failed && root.toplevel !== null && root.toplevel.wayland !== null

            sourceComponent: ScreencopyView {
              captureSource: root.toplevel.wayland
              live: root.live
              paintCursor: false
              onHasContentChanged: if (hasContent) capture.retries = 0
              onStopped: {
                capture.failed = true
                if (capture.retries < 5) retryTimer.restart()
              }
            }

            Timer {
              id: retryTimer
              interval: 400 * (capture.retries + 1)
              onTriggered: {
                capture.retries++
                capture.failed = false
              }
            }
          }
        }

        Rectangle {
          anchors.fill: parent
          radius: windowBox.boxRadius
          color: "transparent"
          border.width: root.fillFrame ? 0 : 1
          border.color: Qt.rgba(1, 1, 1, 0.16)
        }
      }
    }

    // Detailed app/profile pill in the top-left when live capture is visible (or
    // always for Chrome profiles), opposite the "active" badge on the top-right.
    DeckWindowBadge {
      visible: capture.hasFrame || root.chromeProfile !== null
      anchors.top: parent.top
      anchors.left: parent.left
      anchors.margins: Style.space(8)
      windowClass: root.cls
      chromeProfile: root.chromeProfile
      maxWidth: Math.max(Style.space(40), frame.width - Style.space(16) - (root.hasTopRightBadge ? Style.space(56) : 0))
    }
  }
}
