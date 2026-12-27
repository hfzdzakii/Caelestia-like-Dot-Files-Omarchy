import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons

// What a drawer needs to continue the frame without a seam: the colors of the
// frame's outline, and how far to reach over the bezel or bar it grows from.
Item {
  id: root

  property string rawStart: ""
  property string rawEnd: ""

  // The wallpaper-derived gradient from the theme's colors.toml, running from
  // the viewport's top left to its bottom right. Solid themes use the accent.
  readonly property color startColor: Util.alpha(rawStart ? Qt.color(rawStart) : Commons.Color.accent, 0.90)
  readonly property color endColor: Util.alpha(rawEnd ? Qt.color(rawEnd) : Commons.Color.accent, 0.90)

  // The outline's color where a drawer is docked, at the middle of that edge.
  readonly property color topColor: at(0.5, 0)
  readonly property color bottomColor: at(0.5, 1)
  readonly property color rightColor: at(1, 0.5)
  readonly property color topRightColor: at(0.9, 0.05)

  readonly property var monitor: Hyprland.focusedMonitor
  readonly property real pixelScale: monitor && monitor.scale > 0 ? monitor.scale : 1

  // fx, fy: position as a fraction of the screen.
  function at(fx, fy) {
    var w = monitor && monitor.width > 0 ? monitor.width : 16
    var h = monitor && monitor.height > 0 ? monitor.height : 9
    var t = (fx * w * w + fy * h * h) / (w * w + h * h)
    var a = startColor, b = endColor
    return Qt.rgba(a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t, a.a)
  }

  // At least a physical pixel of overlap, ending on a whole one: a half-covered
  // pixel shows as a line on glass, and the outline reaches 0.5 past its edge.
  function overlap(inset, scale) {
    if (!(inset > 0)) return 0
    var s = scale > 0 ? scale : pixelScale
    return inset - Math.max(0, Math.floor(inset * s - 1 + 0.001)) / s
  }

  function parse(raw) {
    var line = String(raw || "").match(/^\s*hyprland_active_border\s*=\s*"([^"]+)"/m)
    var stops = []
    var re = /rgba?\(\s*([0-9a-fA-F]{6,8})\s*\)|#([0-9a-fA-F]{6,8})/g
    var m
    while (line && (m = re.exec(line[1])) !== null) stops.push("#" + (m[1] || m[2]).slice(0, 6))
    rawStart = stops.length > 0 ? stops[0] : ""
    rawEnd = stops.length > 1 ? stops[1] : rawStart
  }

  FileView {
    path: Quickshell.env("HOME") + "/.local/state/omarchy/current/theme/colors.toml"
    watchChanges: true
    printErrors: false
    onLoaded: root.parse(text())
    onFileChanged: reload()
  }
}
