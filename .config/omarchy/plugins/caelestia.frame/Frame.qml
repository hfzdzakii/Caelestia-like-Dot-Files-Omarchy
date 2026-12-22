import QtQuick
import QtQuick.Shapes
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Click-through Caelestia-inspired screen bezel with concave inner rounded
// corners that merges cleanly with the active Omarchy bar edge and fades out
// whenever a fullscreen window is active on that monitor.
Item {
  id: root

  property var shell: null
  property var manifest: null

  readonly property var barState: shell && shell.bar ? shell.bar : null
  readonly property var barConfig: shell && shell.barConfig ? shell.barConfig : ({})
  readonly property string barPosition: barState && barState.position ? String(barState.position) : "left"
  readonly property bool barHidden: !!(barState && barState.barHidden === true)
  readonly property string barBackgroundMode: barConfig && barConfig.background ? String(barConfig.background) : "opaque"

  // Parse the wallpaper-derived gradient from the active theme's colors.toml
  // (e.g. omarchy-material-wallpaper's hyprland_active_border) and fall back
  // cleanly to Commons.Color.accent on solid themes.
  property string rawBorderStart: ""
  property string rawBorderEnd: ""

  readonly property color borderStartColor: {
    var c = rawBorderStart ? Qt.color(rawBorderStart) : Commons.Color.accent
    return Util.alpha(c, 0.90)
  }
  readonly property color borderEndColor: {
    var c = rawBorderEnd ? Qt.color(rawBorderEnd) : (rawBorderStart ? Qt.color(rawBorderStart) : Commons.Color.accent)
    return Util.alpha(c, 0.90)
  }

  function parseThemeColors(raw) {
    var text = String(raw || "")
    var lineMatch = text.match(/^\s*hyprland_active_border\s*=\s*"([^"]+)"/m)
    if (!lineMatch) {
      root.rawBorderStart = ""
      root.rawBorderEnd = ""
      return
    }
    var expr = lineMatch[1]
    var stops = []
    var re = /rgba?\(\s*([0-9a-fA-F]{6,8})\s*\)|#([0-9a-fA-F]{6,8})/g
    var m
    while ((m = re.exec(expr)) !== null) {
      var hex = (m[1] || m[2] || "").slice(0, 6)
      if (hex.length === 6) stops.push("#" + hex)
    }
    root.rawBorderStart = stops.length > 0 ? stops[0] : ""
    root.rawBorderEnd = stops.length > 1 ? stops[1] : root.rawBorderStart
  }

  FileView {
    id: themeColorsFile
    path: Quickshell.env("HOME") + "/.local/state/omarchy/current/theme/colors.toml"
    watchChanges: true
    printErrors: false
    onLoaded: root.parseThemeColors(text())
    onFileChanged: reload()
  }

  function barThicknessFor(screenName) {
    if (root.barHidden) return 0
    if (root.barState) {
      var sizes = root.barState.barSizes
      var key = String(screenName || "")
      if (sizes && Object.prototype.hasOwnProperty.call(sizes, key)) {
        var perScreen = Number(sizes[key])
        if (isFinite(perScreen) && perScreen > 0) return perScreen
      }
      var shared = Number(root.barState.barSize)
      if (isFinite(shared) && shared > 0) return shared
    }
    var vertical = root.barPosition === "left" || root.barPosition === "right"
    return vertical ? Style.bar.sizeVertical : Style.bar.sizeHorizontal
  }

  // Hyprland's toplevel list does not refresh fullscreen flags on its own.
  Connections {
    target: Hyprland
    function onRawEvent(event) {
      if (event && String(event.name) === "fullscreen") {
        Hyprland.refreshWorkspaces()
        Hyprland.refreshToplevels()
      }
    }
  }

  Variants {
    id: frameWindows
    model: Quickshell.screens

    delegate: Component {
      PanelWindow {
        id: frameWindow
        required property var modelData

        screen: modelData
        visible: true
        color: "transparent"
        surfaceFormat.opaque: false

        anchors {
          top: true
          bottom: true
          left: true
          right: true
        }

        // Top layer sits cleanly above tiled and floating windows alongside
        // omarchy-bar without fighting Overlay popups, menus, notifications,
        // OSD, or the lock screen.
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.namespace: "caelestia-frame"
        WlrLayershell.layer: WlrLayer.Top
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

        // Empty input mask: 100% click-through across the entire surface.
        mask: Region {}

        readonly property var monitor: Hyprland.monitorFor(screen)
        readonly property var workspace: monitor ? monitor.activeWorkspace : null
        readonly property int workspaceId: workspace ? workspace.id : -1

        // Hyprland fullscreen bitmask: 1 = maximized, 2 = fullscreen, 3 = both.
        readonly property bool hasFullscreen: {
          if (workspaceId < 0) return false
          var toplevels = Hyprland.toplevels.values
          for (var i = 0; i < toplevels.length; i++) {
            var toplevel = toplevels[i]
            if (!toplevel || !toplevel.workspace || toplevel.workspace.id !== workspaceId) continue
            var ipc = toplevel.lastIpcObject
            if (ipc && (Number(ipc.fullscreen) & 2) !== 0) return true
          }
          return false
        }

        readonly property int barThickness: root.barThicknessFor(screen ? screen.name : "")
        readonly property int bezel: 7

        // Leave the bar's own strip unpainted so we never cover bar widgets or
        // double-tint a glassy bar; the bezel and concave corners meet it flush.
        readonly property real outerLeft: (!root.barHidden && root.barPosition === "left") ? barThickness : 0
        readonly property real outerTop: (!root.barHidden && root.barPosition === "top") ? barThickness : 0
        readonly property real outerRight: width - ((!root.barHidden && root.barPosition === "right") ? barThickness : 0)
        readonly property real outerBottom: height - ((!root.barHidden && root.barPosition === "bottom") ? barThickness : 0)

        readonly property real innerLeft: (!root.barHidden && root.barPosition === "left") ? barThickness : bezel
        readonly property real innerTop: (!root.barHidden && root.barPosition === "top") ? barThickness : bezel
        readonly property real innerRight: width - ((!root.barHidden && root.barPosition === "right") ? barThickness : bezel)
        readonly property real innerBottom: height - ((!root.barHidden && root.barPosition === "bottom") ? barThickness : bezel)

        readonly property real innerWidth: Math.max(0, innerRight - innerLeft)
        readonly property real innerHeight: Math.max(0, innerBottom - innerTop)
        readonly property real cornerR: Math.max(0, Math.min(16, innerWidth / 2, innerHeight / 2))

        readonly property color bezelColor: {
          var base = Commons.Color.bar.background
          if (root.barBackgroundMode === "glassy")
            return Util.alpha(base, Math.min(base.a, 0.86))
          if (root.barBackgroundMode === "none" || root.barBackgroundMode === "transparent")
            return Util.alpha(Commons.Color.background, 0.72)
          return base
        }

        readonly property color innerAccentColor: Util.alpha(Commons.Color.accent, 0.18)

        Item {
          id: frameContent
          anchors.fill: parent
          opacity: frameWindow.hasFullscreen ? 0 : 1

          Behavior on opacity {
            NumberAnimation {
              duration: Style.duration(150)
              easing.type: Easing.OutCubic
            }
          }

          Shape {
            id: frameShape
            anchors.fill: parent
            visible: frameWindow.innerWidth > 2 && frameWindow.innerHeight > 2 && frameWindow.cornerR > 0
            antialiasing: true
            preferredRendererType: Shape.CurveRenderer

            // Outer bezel + concave inner corner fillets.
            ShapePath {
              fillRule: ShapePath.OddEvenFill
              strokeColor: "transparent"
              strokeWidth: 0
              fillColor: frameWindow.bezelColor

              Behavior on fillColor {
                ColorAnimation {
                  duration: Style.duration(250)
                  easing.type: Easing.OutCubic
                }
              }

              startX: frameWindow.outerLeft
              startY: frameWindow.outerTop
              PathLine { x: frameWindow.outerRight; y: frameWindow.outerTop }
              PathLine { x: frameWindow.outerRight; y: frameWindow.outerBottom }
              PathLine { x: frameWindow.outerLeft; y: frameWindow.outerBottom }
              PathLine { x: frameWindow.outerLeft; y: frameWindow.outerTop }

              PathMove { x: frameWindow.innerLeft + frameWindow.cornerR; y: frameWindow.innerTop }
              PathLine { x: frameWindow.innerRight - frameWindow.cornerR; y: frameWindow.innerTop }
              PathArc {
                x: frameWindow.innerRight
                y: frameWindow.innerTop + frameWindow.cornerR
                radiusX: frameWindow.cornerR
                radiusY: frameWindow.cornerR
                direction: PathArc.Clockwise
              }
              PathLine { x: frameWindow.innerRight; y: frameWindow.innerBottom - frameWindow.cornerR }
              PathArc {
                x: frameWindow.innerRight - frameWindow.cornerR
                y: frameWindow.innerBottom
                radiusX: frameWindow.cornerR
                radiusY: frameWindow.cornerR
                direction: PathArc.Clockwise
              }
              PathLine { x: frameWindow.innerLeft + frameWindow.cornerR; y: frameWindow.innerBottom }
              PathArc {
                x: frameWindow.innerLeft
                y: frameWindow.innerBottom - frameWindow.cornerR
                radiusX: frameWindow.cornerR
                radiusY: frameWindow.cornerR
                direction: PathArc.Clockwise
              }
              PathLine { x: frameWindow.innerLeft; y: frameWindow.innerTop + frameWindow.cornerR }
              PathArc {
                x: frameWindow.innerLeft + frameWindow.cornerR
                y: frameWindow.innerTop
                radiusX: frameWindow.cornerR
                radiusY: frameWindow.cornerR
                direction: PathArc.Clockwise
              }
            }

            // Crisp 2px dynamic wallpaper-colored gradient outline framing the curved viewport.
            ShapePath {
              id: accentPath
              fillRule: ShapePath.OddEvenFill
              strokeColor: "transparent"
              strokeWidth: 0

              fillGradient: LinearGradient {
                x1: frameWindow.innerLeft
                y1: frameWindow.innerTop
                x2: frameWindow.innerRight
                y2: frameWindow.innerBottom

                GradientStop {
                  position: 0.0
                  color: root.borderStartColor
                  Behavior on color {
                    ColorAnimation {
                      duration: Style.duration(280)
                      easing.type: Easing.OutCubic
                    }
                  }
                }
                GradientStop {
                  position: 1.0
                  color: root.borderEndColor
                  Behavior on color {
                    ColorAnimation {
                      duration: Style.duration(280)
                      easing.type: Easing.OutCubic
                    }
                  }
                }
              }

              readonly property real strokeT: 2.0
              readonly property real outerInset: -0.5
              readonly property real innerInset: outerInset + strokeT

              readonly property real oL: frameWindow.innerLeft + outerInset
              readonly property real oT: frameWindow.innerTop + outerInset
              readonly property real oR: frameWindow.innerRight - outerInset
              readonly property real oB: frameWindow.innerBottom - outerInset
              readonly property real oRad: Math.max(0, Math.min(frameWindow.cornerR - outerInset, (oR - oL) / 2, (oB - oT) / 2))

              readonly property real iL: frameWindow.innerLeft + innerInset
              readonly property real iT: frameWindow.innerTop + innerInset
              readonly property real iR: frameWindow.innerRight - innerInset
              readonly property real iB: frameWindow.innerBottom - innerInset
              readonly property real iRad: Math.max(0, Math.min(frameWindow.cornerR - innerInset, (iR - iL) / 2, (iB - iT) / 2))

              startX: accentPath.oL + accentPath.oRad
              startY: accentPath.oT
              PathLine { x: accentPath.oR - accentPath.oRad; y: accentPath.oT }
              PathArc {
                x: accentPath.oR
                y: accentPath.oT + accentPath.oRad
                radiusX: accentPath.oRad
                radiusY: accentPath.oRad
                direction: PathArc.Clockwise
              }
              PathLine { x: accentPath.oR; y: accentPath.oB - accentPath.oRad }
              PathArc {
                x: accentPath.oR - accentPath.oRad
                y: accentPath.oB
                radiusX: accentPath.oRad
                radiusY: accentPath.oRad
                direction: PathArc.Clockwise
              }
              PathLine { x: accentPath.oL + accentPath.oRad; y: accentPath.oB }
              PathArc {
                x: accentPath.oL
                y: accentPath.oB - accentPath.oRad
                radiusX: accentPath.oRad
                radiusY: accentPath.oRad
                direction: PathArc.Clockwise
              }
              PathLine { x: accentPath.oL; y: accentPath.oT + accentPath.oRad }
              PathArc {
                x: accentPath.oL + accentPath.oRad
                y: accentPath.oT
                radiusX: accentPath.oRad
                radiusY: accentPath.oRad
                direction: PathArc.Clockwise
              }

              PathMove { x: accentPath.iL + accentPath.iRad; y: accentPath.iT }
              PathLine { x: accentPath.iR - accentPath.iRad; y: accentPath.iT }
              PathArc {
                x: accentPath.iR
                y: accentPath.iT + accentPath.iRad
                radiusX: accentPath.iRad
                radiusY: accentPath.iRad
                direction: PathArc.Clockwise
              }
              PathLine { x: accentPath.iR; y: accentPath.iB - accentPath.iRad }
              PathArc {
                x: accentPath.iR - accentPath.iRad
                y: accentPath.iB
                radiusX: accentPath.iRad
                radiusY: accentPath.iRad
                direction: PathArc.Clockwise
              }
              PathLine { x: accentPath.iL + accentPath.iRad; y: accentPath.iB }
              PathArc {
                x: accentPath.iL
                y: accentPath.iB - accentPath.iRad
                radiusX: accentPath.iRad
                radiusY: accentPath.iRad
                direction: PathArc.Clockwise
              }
              PathLine { x: accentPath.iL; y: accentPath.iT + accentPath.iRad }
              PathArc {
                x: accentPath.iL + accentPath.iRad
                y: accentPath.iT
                radiusX: accentPath.iRad
                radiusY: accentPath.iRad
                direction: PathArc.Clockwise
              }
            }
          }
        }
      }
    }
  }
}
