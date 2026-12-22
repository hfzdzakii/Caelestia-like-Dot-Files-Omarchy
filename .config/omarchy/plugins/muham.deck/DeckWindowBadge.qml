import QtQuick
import QtQuick.Effects
import Quickshell
import qs.Commons

// Top-left icon pill for WorkspacePreview and WindowPreview cards.
// Non-Chrome windows show a circular app icon; Chrome/Chrome-PWA windows expand
// into a pill showing the app icon, circular profile avatar, and profile name.
Rectangle {
  id: badge

  property string windowClass: ""
  property var chromeProfile: null
  property real maxWidth: 160
  property int pillHeight: Style.space(22)

  readonly property string cls: String(windowClass || "")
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

  readonly property string profileName: (chromeProfile && chromeProfile.profileName)
    ? String(chromeProfile.profileName).trim()
    : ""
  readonly property string avatarPath: (chromeProfile && chromeProfile.avatarPath)
    ? String(chromeProfile.avatarPath).trim()
    : ""
  readonly property string avatarSource: avatarPath !== ""
    ? ("file://" + avatarPath.split("/").map(encodeURIComponent).join("/"))
    : ""
  readonly property bool showProfile: profileName !== ""

  readonly property int iconSize: Math.max(11, Math.round(pillHeight * 0.62))
  readonly property int avatarSize: Math.max(12, Math.round(pillHeight * 0.68))
  readonly property int leftPad: Style.space(5)
  readonly property int rightPad: Style.space(7)
  readonly property int gap1: Style.space(3)
  readonly property int gap2: Style.space(4)

  readonly property real fixedChromeWidth: leftPad + iconSize + gap1 + avatarSize + gap2 + rightPad
  readonly property real maxLabelWidth: Math.max(0, maxWidth - fixedChromeWidth)

  function profileTint(name) {
    let h = 0
    for (let i = 0; i < name.length; i++) h = (h * 31 + name.charCodeAt(i)) % 360
    return Qt.hsla(h / 360, 0.55, 0.42, 1)
  }

  height: pillHeight
  width: showProfile
    ? Math.min(maxWidth, Math.max(pillHeight, fixedChromeWidth + profileText.implicitWidth))
    : pillHeight
  radius: pillHeight / 2
  color: Qt.rgba(0.06, 0.065, 0.08, 0.84)
  border.width: 1
  border.color: Qt.rgba(1, 1, 1, 0.16)

  // Compact circular icon when there is no Chrome profile detail.
  Item {
    anchors.fill: parent
    visible: !badge.showProfile

    Image {
      id: plainIcon
      anchors.centerIn: parent
      width: badge.iconSize
      height: badge.iconSize
      source: badge.iconSource
      sourceSize: Qt.size(28, 28)
      asynchronous: true
      fillMode: Image.PreserveAspectFit
      visible: badge.iconSource !== "" && status === Image.Ready
    }

    Text {
      textFormat: Text.PlainText
      anchors.centerIn: parent
      visible: !plainIcon.visible
      text: badge.cls ? badge.cls.replace(/^chrome-/, "").charAt(0).toUpperCase() : "W"
      color: Qt.rgba(1, 1, 1, 0.82)
      font.family: Style.font.family
      font.pixelSize: Math.max(9, Math.round(badge.pillHeight * 0.46))
      font.bold: true
    }
  }

  // Detailed Chrome pill: app icon + circular profile avatar + profile name.
  Row {
    anchors.left: parent.left
    anchors.leftMargin: badge.leftPad
    anchors.verticalCenter: parent.verticalCenter
    spacing: 0
    visible: badge.showProfile

    Item {
      width: badge.iconSize
      height: badge.iconSize
      anchors.verticalCenter: parent.verticalCenter

      Image {
        id: chromeAppIcon
        anchors.fill: parent
        source: badge.iconSource
        sourceSize: Qt.size(28, 28)
        asynchronous: true
        fillMode: Image.PreserveAspectFit
        visible: badge.iconSource !== "" && status === Image.Ready
      }

      Text {
        textFormat: Text.PlainText
        anchors.centerIn: parent
        visible: !chromeAppIcon.visible
        text: "C"
        color: Qt.rgba(1, 1, 1, 0.85)
        font.family: Style.font.family
        font.pixelSize: Math.max(9, Math.round(badge.iconSize * 0.78))
        font.bold: true
      }
    }

    Item { width: badge.gap1; height: 1 }

    Item {
      id: avatarBox
      width: badge.avatarSize
      height: badge.avatarSize
      anchors.verticalCenter: parent.verticalCenter

      Item {
        id: avatarMask
        anchors.fill: parent
        visible: false
        layer.enabled: true
        Rectangle {
          anchors.fill: parent
          radius: width / 2
          color: "black"
        }
      }

      Item {
        anchors.fill: parent
        layer.enabled: true
        layer.effect: MultiEffect {
          maskEnabled: true
          maskSource: avatarMask
          maskThresholdMin: 0.5
          maskSpreadAtMin: 1.0
        }

        Rectangle {
          anchors.fill: parent
          color: badge.profileTint(badge.profileName)
          visible: avatarImg.status !== Image.Ready
        }

        Text {
          textFormat: Text.PlainText
          anchors.centerIn: parent
          visible: avatarImg.status !== Image.Ready
          text: badge.profileName.charAt(0).toUpperCase()
          color: "white"
          font.family: Style.font.family
          font.pixelSize: Math.max(8, Math.round(badge.avatarSize * 0.62))
          font.bold: true
        }

        Image {
          id: avatarImg
          anchors.fill: parent
          source: badge.avatarSource
          sourceSize: Qt.size(32, 32)
          asynchronous: true
          smooth: true
          fillMode: Image.PreserveAspectCrop
          visible: badge.avatarSource !== "" && status === Image.Ready
        }
      }

      Rectangle {
        anchors.fill: parent
        radius: width / 2
        color: "transparent"
        border.width: 1
        border.color: Qt.rgba(1, 1, 1, 0.35)
      }
    }

    Item { width: badge.gap2; height: 1 }

    Text {
      id: profileText
      textFormat: Text.PlainText
      anchors.verticalCenter: parent.verticalCenter
      width: Math.min(implicitWidth, badge.maxLabelWidth)
      text: badge.profileName
      color: Qt.rgba(1, 1, 1, 0.94)
      font.family: Style.font.family
      font.pixelSize: Math.max(9, Style.font.caption - 1)
      font.weight: Font.Medium
      elide: Text.ElideRight
      maximumLineCount: 1
    }
  }
}
