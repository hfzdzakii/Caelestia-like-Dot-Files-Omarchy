import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons

Item {
  id: card

  required property var windowData
  required property int cardWidth
  required property int cardHeight
  property bool selected: false
  property bool activeWindow: false
  property bool liveCapture: false
  property bool showWorkspaceBadge: false
  property string minimizedLabel: "Minimized"
  property string closeTooltip: "Close window"
  property bool armed: false

  signal activated(var winData)
  signal closeRequested(var winData)
  signal pointerMoved(var item, var mouse)

  width: cardWidth
  height: cardHeight

  readonly property bool closeHovered: closeArea.containsMouse
  // Single-cursor invariant: only the active selection (`selected`) is highlighted
  // so a stationary mouse pointer and keyboard navigation never highlight two cards.
  readonly property bool highlighted: selected

  readonly property int headerH: Math.max(Style.space(28), Style.font.bodySmall + Style.space(14))
  readonly property int outerPad: Style.space(8)
  readonly property int cardRadius: Math.max(Style.space(10), Style.cornerRadius)
  readonly property int previewRadius: Math.max(Style.space(6), cardRadius - Style.space(3))

  readonly property string cls: String(windowData ? (windowData.cls || "") : "")
  readonly property string titleText: String(windowData ? (windowData.title || cls || "Window") : "Window")
  readonly property bool minimized: !!(windowData && windowData.minimized)
  readonly property bool badgeShown: minimized || (showWorkspaceBadge && wsId > 0)
  readonly property int wsId: windowData ? (windowData.workspaceId || 0) : 0

  readonly property string iconName: {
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
    return Qt.hsla(h / 360, 0.28, 0.19, 1)
  }

  component PT: Text {
    textFormat: Text.PlainText
    font.family: Style.font.family
  }

  Item {
    id: visualShell
    anchors.fill: parent
    scale: card.highlighted ? 1.02 : 1.0
    Behavior on scale {
      NumberAnimation {
        duration: Style.duration(120)
        easing.type: Easing.OutCubic
      }
    }

    Rectangle {
      id: surface
      anchors.fill: parent
      radius: card.cardRadius
      color: card.highlighted
        ? Util.alpha(Commons.Color.menu.background, 0.96)
        : Util.alpha(Commons.Color.menu.background, 0.86)
      border.width: card.highlighted || card.armed ? 2 : 1
      border.color: card.armed ? Commons.Color.urgent : card.highlighted
        ? Commons.Color.accent
        : (card.activeWindow
          ? Util.alpha(Commons.Color.foreground, 0.42)
          : Util.alpha(Commons.Color.foreground, 0.16))

      Behavior on border.color {
        ColorAnimation { duration: Style.duration(110) }
      }
    }

    // Click on card body to focus window; pointer movement updates single selection
    MouseArea {
      id: bodyClick
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      acceptedButtons: Qt.LeftButton | Qt.MiddleButton
      onPositionChanged: function(mouse) { card.pointerMoved(bodyClick, mouse) }
      onClicked: function(mouse) {
        if (mouse.button === Qt.MiddleButton) card.closeRequested(card.windowData)
        else card.activated(card.windowData)
      }
    }

    // Top title strip: app icon + title + optional workspace chip + close button
    Item {
      id: header
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.top: parent.top
      anchors.leftMargin: card.outerPad
      anchors.rightMargin: card.outerPad
      anchors.topMargin: Style.space(5)
      height: card.headerH

      Row {
        id: titleRow
        anchors.left: parent.left
        anchors.right: closeBtn.visible ? closeBtn.left : parent.right
        anchors.rightMargin: closeBtn.visible ? Style.space(6) : 0
        anchors.verticalCenter: parent.verticalCenter
        spacing: Style.space(7)

        // App icon (16px)
        Item {
          width: Style.space(16)
          height: Style.space(16)
          anchors.verticalCenter: parent.verticalCenter

          Image {
            id: smallIcon
            anchors.fill: parent
            source: card.iconSource
            sourceSize: Qt.size(32, 32)
            asynchronous: true
            fillMode: Image.PreserveAspectFit
            visible: status === Image.Ready
          }

          Rectangle {
            anchors.fill: parent
            radius: Style.space(4)
            color: card.tintForClass(card.cls)
            visible: !smallIcon.visible

            PT {
              anchors.centerIn: parent
              text: card.cls ? card.cls.replace(/^chrome-/, "").charAt(0).toUpperCase() : "W"
              color: Commons.Color.menu.text
              font.pixelSize: Style.font.caption
              font.bold: true
            }
          }
        }

        // "Minimized", or the workspace in All Workspaces mode
        Rectangle {
          visible: card.badgeShown
          anchors.verticalCenter: parent.verticalCenter
          width: wsLabel.implicitWidth + Style.space(10)
          height: Style.font.caption + Style.space(6)
          radius: height / 2
          color: Util.alpha(Commons.Color.accent, 0.2)
          border.width: 1
          border.color: Util.alpha(Commons.Color.accent, 0.45)

          PT {
            id: wsLabel
            anchors.centerIn: parent
            text: card.minimized ? "󰖰 " + card.minimizedLabel : "WS " + card.wsId
            color: Commons.Color.accent
            font.pixelSize: Math.max(9, Style.font.caption - 1)
            font.bold: true
          }
        }

        PT {
          id: titleLabel
          width: Math.max(20, parent.width - Style.space(24) - (card.badgeShown ? wsLabel.implicitWidth + Style.space(18) : 0))
          anchors.verticalCenter: parent.verticalCenter
          text: card.titleText
          color: card.highlighted ? Commons.Color.menu.text : Util.alpha(Commons.Color.menu.text, 0.88)
          font.pixelSize: Style.font.bodySmall
          font.bold: card.highlighted || card.activeWindow
          elide: Text.ElideRight
          maximumLineCount: 1
        }
      }

      // Close button (above bodyClick MouseArea)
      Rectangle {
        id: closeBtn
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        width: Style.space(22)
        height: Style.space(22)
        radius: width / 2
        visible: card.highlighted || card.armed
        z: 2
        color: card.closeHovered || card.armed
          ? Commons.Color.urgent
          : Util.alpha(Commons.Color.foreground, 0.12)

        Behavior on color {
          ColorAnimation { duration: Style.duration(100) }
        }

        PT {
          anchors.centerIn: parent
          text: "×"
          color: card.closeHovered || card.armed ? Commons.Color.background : Commons.Color.menu.text
          font.pixelSize: Style.font.subtitle
          font.bold: true
        }

        MouseArea {
          id: closeArea
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onPositionChanged: function(mouse) { card.pointerMoved(closeArea, mouse) }
          onClicked: function(mouse) {
            mouse.accepted = true
            card.closeRequested(card.windowData)
          }
        }
      }
    }

    // Preview viewport area
    Item {
      id: previewSlot
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.top: header.bottom
      anchors.bottom: parent.bottom
      anchors.leftMargin: card.outerPad
      anchors.rightMargin: card.outerPad
      anchors.topMargin: Style.space(4)
      anchors.bottomMargin: card.outerPad

      readonly property real rawAspect: (card.windowData && card.windowData.h > 0)
        ? (card.windowData.w / card.windowData.h)
        : (16 / 9)
      readonly property real winAspect: Math.max(0.45, Math.min(2.4, rawAspect))
      readonly property real boxW: Math.max(24, width)
      readonly property real boxH: Math.max(24, height)
      readonly property real fittedW: Math.min(boxW, boxH * winAspect)
      readonly property real fittedH: fittedW / winAspect

      Item {
        id: previewFrame
        width: Math.round(previewSlot.fittedW)
        height: Math.round(previewSlot.fittedH)
        anchors.centerIn: parent

        Item {
          id: previewContent
          anchors.fill: parent
          opacity: card.minimized && !card.highlighted ? 0.6 : 1
          Behavior on opacity { NumberAnimation { duration: Style.duration(110) } }
          layer.enabled: true
          layer.effect: MultiEffect {
            maskEnabled: true
            maskSource: previewMask
            maskThresholdMin: 0.5
            maskSpreadAtMin: 1.0
          }

          Rectangle {
            anchors.fill: parent
            color: card.tintForClass(card.cls)
          }

          // Fallback icon & class label while ScreencopyView has no frame
          Item {
            anchors.fill: parent
            visible: !captureLoader.hasFrame

            readonly property real bigIconSize: Math.max(20, Math.min(Math.min(width, height) * 0.36, Style.space(56)))

            Image {
              id: bigIcon
              anchors.centerIn: parent
              anchors.verticalCenterOffset: -Style.space(8)
              width: parent.bigIconSize
              height: parent.bigIconSize
              source: card.iconSource
              sourceSize: Qt.size(128, 128)
              asynchronous: true
              fillMode: Image.PreserveAspectFit
              visible: status === Image.Ready
            }

            PT {
              visible: !bigIcon.visible
              anchors.centerIn: parent
              anchors.verticalCenterOffset: -Style.space(8)
              text: card.cls ? card.cls.replace(/^chrome-/, "").charAt(0).toUpperCase() : "W"
              color: Util.alpha(Commons.Color.foreground, 0.72)
              font.pixelSize: Math.max(16, parent.bigIconSize * 0.65)
              font.bold: true
            }

            PT {
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.top: bigIcon.visible ? bigIcon.bottom : parent.verticalCenter
              anchors.topMargin: bigIcon.visible ? Style.space(6) : Style.space(18)
              anchors.leftMargin: Style.space(10)
              anchors.rightMargin: Style.space(10)
              horizontalAlignment: Text.AlignHCenter
              elide: Text.ElideRight
              maximumLineCount: 1
              text: card.cls || card.titleText
              color: Util.alpha(Commons.Color.foreground, 0.6)
              font.pixelSize: Style.font.caption
            }
          }

          Loader {
            id: captureLoader
            anchors.fill: parent
            property bool failed: false
            property int retries: 0
            readonly property bool hasFrame: !failed && item !== null && item.hasContent
            active: card.liveCapture && !failed
              && card.windowData && card.windowData.toplevel
              && card.windowData.toplevel.wayland !== null

            sourceComponent: ScreencopyView {
              captureSource: card.windowData.toplevel.wayland
              live: card.liveCapture
              paintCursor: false
              onHasContentChanged: if (hasContent) captureLoader.retries = 0
              onStopped: {
                captureLoader.failed = true
                if (captureLoader.retries < 4) retryTimer.restart()
              }
            }

            Timer {
              id: retryTimer
              interval: 250 * (captureLoader.retries + 1)
              onTriggered: {
                captureLoader.retries++
                captureLoader.failed = false
              }
            }
          }
        }

        Item {
          id: previewMask
          anchors.fill: parent
          visible: false
          layer.enabled: true
          Rectangle {
            anchors.fill: parent
            radius: card.previewRadius
            color: "black"
          }
        }

        Rectangle {
          anchors.fill: parent
          radius: card.previewRadius
          color: "transparent"
          border.width: 1
          border.color: Util.alpha(Commons.Color.foreground, card.highlighted ? 0.25 : 0.12)
        }
      }
    }
  }
}
