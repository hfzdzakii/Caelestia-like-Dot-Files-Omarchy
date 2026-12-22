import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Active window indicator for the Caelestia left vertical bar (also works
// horizontally). Shows a category/desktop icon and the active application +
// window title rotated vertically below it, or "Desktop" when no window has focus.
BarWidget {
  id: root
  moduleName: "caelestia.active-window"

  readonly property var toplevel: ToplevelManager.activeToplevel
  readonly property string rawAppId: toplevel && toplevel.appId ? String(toplevel.appId).trim() : ""
  readonly property string rawTitle: toplevel && toplevel.title ? String(toplevel.title).trim() : ""
  readonly property bool hasWindow: !!toplevel && (rawAppId !== "" || rawTitle !== "")

  readonly property string appName: {
    if (!hasWindow || rawAppId === "") return ""
    var _rev = DesktopEntries.applications.values.length
    var entry = DesktopEntries.heuristicLookup(rawAppId)
    if (entry && entry.name) return String(entry.name)
    var parts = rawAppId.split(".")
    var tail = parts[parts.length - 1] || rawAppId
    return tail.charAt(0).toUpperCase() + tail.slice(1)
  }

  readonly property string displayText: {
    if (!hasWindow) return "Desktop"
    if (rawTitle !== "" && appName !== "") {
      if (rawTitle.toLowerCase().indexOf(appName.toLowerCase()) !== -1) return rawTitle
      return appName + " — " + rawTitle
    }
    return rawTitle || appName || "Window"
  }

  readonly property string activeIcon: {
    if (!hasWindow) return "󰍹"
    var id = (rawAppId + " " + appName).toLowerCase()
    if (/spotify|cider|amberol|rhythmbox|elisa|lollypop|gapless|audacious|music|ncspot|cmus|deadbeef/.test(id))
      return "󰎈"
    if (/foot|alacritty|kitty|ghostty|wezterm|konsole|xterm|terminal/.test(id))
      return "󰆍"
    if (/chrome|chromium|firefox|zen|brave|vivaldi|librewolf|qutebrowser|epiphany/.test(id))
      return "󰖟"
    if (/t3code|t3|vscode|code|cursor|zed|neovim|nvim|helix|sublime|jetbrains|idea|pycharm/.test(id))
      return "󰨞"
    if (/folio|nautilus|thunar|dolphin|nemo|pcmanfm|files/.test(id))
      return "󰉋"
    if (/discord|vesktop|telegram|slack|element|signal|whatsapp/.test(id))
      return "󰭹"
    if (/omaview|loupe|imv|feh|gimp|inkscape|krita|blender|mpv|vlc/.test(id))
      return "󰋩"
    if (/omawrite|obsidian|libreoffice|plain|evince|zathura|okular/.test(id))
      return "󰈙"
    if (/omacalc|calc/.test(id))
      return "󰪚"
    return "󰖯"
  }

  readonly property int maxLabelExtent: Number(setting("maxLength", 220))
  readonly property color fgColor: root.bar ? root.bar.barForeground : Commons.Color.foreground
  readonly property string fontFam: root.bar ? root.bar.fontFamily : Style.font.family
  readonly property int labelFontSize: Style.font.bodySmall
  readonly property int iconBoxSize: Math.max(Style.bar.iconSize, Style.bar.iconCanvas)
  readonly property int gapSize: Style.space(6)
  readonly property int padStart: Style.space(6)
  readonly property int padEnd: Style.space(8)
  readonly property int textExtent: Math.min(maxLabelExtent, Math.max(Style.space(24), Math.ceil(labelMetrics.advanceWidth) + 2))

  implicitWidth: root.vertical
    ? root.barSize
    : (padStart + iconBoxSize + gapSize + textExtent + padEnd)
  implicitHeight: root.vertical
    ? (padStart + iconBoxSize + gapSize + textExtent + padEnd)
    : root.barSize

  Behavior on implicitWidth {
    enabled: !root.vertical
    NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic }
  }
  Behavior on implicitHeight {
    enabled: root.vertical
    NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic }
  }

  TextMetrics {
    id: labelMetrics
    font.family: root.fontFam
    font.pixelSize: root.labelFontSize
    font.weight: Font.Medium
    text: root.displayText
  }

  // Vertical layout (left / right bar)
  Item {
    visible: root.vertical
    anchors.fill: parent

    Item {
      id: vIconBox
      anchors.horizontalCenter: parent.horizontalCenter
      y: root.padStart
      width: root.iconBoxSize
      height: root.iconBoxSize

      OpticalGlyph {
        anchors.fill: parent
        text: root.activeIcon
        fontFamily: root.fontFam
        fontSize: Style.bar.iconFont
        paintedSize: Style.bar.iconSize
        color: root.fgColor
      }
    }

    Item {
      id: vTextSlot
      anchors.horizontalCenter: parent.horizontalCenter
      y: vIconBox.y + vIconBox.height + root.gapSize
      width: parent.width
      height: root.textExtent
      clip: true

      Text {
        textFormat: Text.PlainText
        anchors.centerIn: parent
        width: vTextSlot.height
        height: vTextSlot.width
        rotation: 90
        text: root.displayText
        color: root.fgColor
        opacity: root.hasWindow ? 0.88 : 0.72
        font.family: root.fontFam
        font.pixelSize: root.labelFontSize
        font.weight: Font.Medium
        horizontalAlignment: Text.AlignLeft
        verticalAlignment: Text.AlignVCenter
        elide: Text.ElideRight
        maximumLineCount: 1
      }
    }
  }

  // Horizontal layout fallback (top / bottom bar)
  Item {
    visible: !root.vertical
    anchors.fill: parent

    Item {
      id: hIconBox
      anchors.verticalCenter: parent.verticalCenter
      x: root.padStart
      width: root.iconBoxSize
      height: root.iconBoxSize

      OpticalGlyph {
        anchors.fill: parent
        text: root.activeIcon
        fontFamily: root.fontFam
        fontSize: Style.bar.iconFont
        paintedSize: Style.bar.iconSize
        color: root.fgColor
      }
    }

    Text {
      textFormat: Text.PlainText
      anchors.verticalCenter: parent.verticalCenter
      x: hIconBox.x + hIconBox.width + root.gapSize
      width: root.textExtent
      text: root.displayText
      color: root.fgColor
      opacity: root.hasWindow ? 0.88 : 0.72
      font.family: root.fontFam
      font.pixelSize: root.labelFontSize
      font.weight: Font.Medium
      elide: Text.ElideRight
      maximumLineCount: 1
    }
  }

  MouseArea {
    anchors.fill: parent
    hoverEnabled: true
    onEntered: if (root.bar) root.bar.showTooltip(root, root.displayText)
    onExited: if (root.bar) root.bar.hideTooltip(root)
  }
}
