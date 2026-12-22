import QtQuick
import Quickshell
import Quickshell.Io

Item {
  id: root

  property var shell: null
  property var manifest: null

  readonly property var barState: shell && shell.bar ? shell.bar : null
  readonly property string barPosition: {
    if (barState && barState.position) return String(barState.position)
    if (shell && shell.shellConfig && shell.shellConfig.bar && shell.shellConfig.bar.position) {
      return String(shell.shellConfig.bar.position)
    }
    return "top"
  }
  readonly property string targetStyle: (barPosition === "left" || barPosition === "right")
    ? "slidevert"
    : "slide"

  property string appliedStyle: ""
  property string pendingStyle: ""

  function syncWorkspaceAnimation(style) {
    if (style !== "slide" && style !== "slidevert") return
    if (style === appliedStyle && !applyProc.running && pendingStyle === "") return

    if (applyProc.running) {
      pendingStyle = style
      return
    }

    pendingStyle = ""
    applyProc.styleToApply = style
    applyProc.command = [
      "hyprctl",
      "eval",
      "hl.animation({ leaf = \"workspaces\", enabled = true, speed = 4.0, bezier = \"materialEmphasized\", style = \"" + style + "\" })"
    ]
    applyProc.running = true
  }

  onTargetStyleChanged: syncWorkspaceAnimation(targetStyle)

  Component.onCompleted: syncWorkspaceAnimation(targetStyle)

  Process {
    id: applyProc
    property string styleToApply: ""
    onExited: function(exitCode) {
      if (exitCode === 0) {
        root.appliedStyle = styleToApply
      }
      if (root.pendingStyle !== "") {
        var next = root.pendingStyle
        root.pendingStyle = ""
        root.syncWorkspaceAnimation(next)
      }
    }
  }
}
