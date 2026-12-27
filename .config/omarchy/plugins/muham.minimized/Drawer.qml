import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "../caelestia.frame" as CaelestiaFrame

// Drawer of minimized windows, docked to the bottom bezel. hypr/minimize.lua
// moves windows to special:minimized; this shows what waits there and brings
// it back. Opens from the bottom hot edge (only while something is minimized)
// or with SUPER + CTRL + M.
Item {
  id: root

  property var shell: null
  property var manifest: null

  readonly property string minimizedWorkspace: "special:minimized"
  readonly property bool sessionLocked: !!(shell && shell.sessionLocked === true)

  property bool opened: false
  property bool openedByHover: false
  property int currentIndex: 0
  property string armedAddress: ""
  property int hyprRevision: 0

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  // ------------------------------------------------------------ Bar & frame
  readonly property var barState: shell && shell.bar ? shell.bar : null
  readonly property var barConfig: shell && shell.barConfig ? shell.barConfig : ({})
  readonly property string barPosition: barConfig.position ? String(barConfig.position) : "left"
  readonly property string barBackgroundMode: barConfig.background ? String(barConfig.background) : "opaque"
  readonly property bool barHidden: !!(barState && barState.barHidden === true)
  readonly property int frameBezel: 7
  readonly property int leftReserve: barPosition === "left" && !barHidden ? Style.bar.sizeVertical : frameBezel
  readonly property int rightReserve: barPosition === "right" && !barHidden ? Style.bar.sizeVertical : frameBezel
  readonly property int bottomInset: barPosition === "bottom" && !barHidden ? Style.bar.sizeHorizontal : frameBezel
  readonly property int centerOffset: Math.round((leftReserve - rightReserve) / 2)
  readonly property real bridge: ["none", "transparent"].indexOf(barBackgroundMode) < 0 ? frameLine.overlap(bottomInset) : 0
  CaelestiaFrame.FrameLine { id: frameLine }

  readonly property color bezelFill: {
    var base = Commons.Color.bar.background
    if (barBackgroundMode === "glassy") return Util.alpha(base, Math.min(base.a, 0.68))
    if (bridge === 0) return Util.alpha(Commons.Color.background, 0.78)
    return base
  }

  // ---------------------------------------------------------------- Windows
  function norm(address) {
    return String(address || "").toLowerCase().replace(/^0x/, "")
  }

  readonly property var minimized: {
    var list = Hyprland.toplevels.values
    var out = []
    for (var i = 0; i < list.length; i++) {
      var t = list[i]
      if (t && t.address && t.workspace && t.workspace.name === minimizedWorkspace) out.push(t)
    }
    return out
  }
  readonly property int count: tiles.count

  // Kept in the order the windows were minimized.
  ListModel { id: tiles }

  function toplevelFor(address) {
    for (var i = 0; i < minimized.length; i++)
      if (norm(minimized[i].address) === address) return minimized[i]
    return null
  }

  function syncTiles() {
    for (var i = tiles.count - 1; i >= 0; i--)
      if (!toplevelFor(tiles.get(i).address)) tiles.remove(i)
    for (var j = 0; j < minimized.length; j++) {
      var address = norm(minimized[j].address)
      var known = false
      for (var k = 0; k < tiles.count && !known; k++) known = tiles.get(k).address === address
      if (!known) tiles.append({ address: address })
    }
    currentIndex = Math.max(0, Math.min(currentIndex, tiles.count - 1))
    if (tiles.count === 0 && opened) dismiss()
  }

  onMinimizedChanged: syncTiles()
  Component.onCompleted: syncTiles()

  function restore(address) {
    if (!/^[0-9a-f]+$/.test(address)) return
    restoreTimer.address = address
    dismiss()
    restoreTimer.restart()
  }

  // Hyprland ignores a focus request while a layer holds the keyboard, so let
  // the drawer give it up first.
  Timer {
    id: restoreTimer
    property string address: ""
    interval: 50
    onTriggered: Hyprland.dispatch("function() o.minimize.restore(\"0x" + address + "\") end")
  }

  // When the drawer unmaps, Hyprland focuses whatever is under the pointer.
  Timer {
    id: refocusTimer
    interval: 30
    onTriggered: {
      Hyprland.dispatch("function() o.minimize.focus(\"0x" + restoreTimer.address + "\") end")
      restoreTimer.address = ""
    }
  }

  function closeWindow(address) {
    armedAddress = ""
    var t = toplevelFor(address)
    if (t && t.wayland) t.wayland.close()
  }

  // From the keyboard, closing takes a second press like SUPER + Q does.
  function closeCurrent() {
    if (currentIndex >= tiles.count) return
    var address = tiles.get(currentIndex).address
    if (armedAddress === address) { closeWindow(address); return }
    armedAddress = address
    disarmTimer.restart()
  }

  Timer { id: disarmTimer; interval: 2000; onTriggered: root.armedAddress = "" }

  function step(delta) {
    if (tiles.count === 0) return
    armedAddress = ""
    currentIndex = (currentIndex + delta + tiles.count) % tiles.count
    list.positionViewAtIndex(currentIndex, ListView.Contain)
  }

  // -------------------------------------------------------------- Lifecycle
  function show(fromHover) {
    if (sessionLocked) return
    if (tiles.count === 0) {
      if (!fromHover) Util.execArgv(["omarchy-osd", "-i", "󰖰", "-m", strings.t("empty")])
      return
    }
    restoreTimer.address = ""
    // The most recently minimized window is the one most likely wanted back.
    currentIndex = tiles.count - 1
    openedByHover = fromHover
    opened = true
    Hyprland.refreshToplevels()
    Qt.callLater(function() {
      list.positionViewAtEnd()
      keys.forceActiveFocus()
    })
    if (fromHover) leaveTimer.restart()
  }

  function open(payloadJson) { show(false) }

  function close() {
    opened = false
    armedAddress = ""
    leaveTimer.stop()
  }

  function dismiss() {
    close()
    if (shell && typeof shell.hide === "function") shell.hide("muham.minimized")
  }

  onSessionLockedChanged: if (sessionLocked && opened) dismiss()

  ShellIpc {
    target: "muham-minimized"
    function toggle(): void {
      if (root.opened && !root.openedByHover) root.dismiss()
      else root.show(false)
    }
  }

  // Opened by hover, it leaves with the pointer.
  Timer {
    id: leaveTimer
    interval: 500
    onTriggered: if (root.opened && root.openedByHover && !pointer.hovered) root.dismiss()
  }

  // ------------------------------------------------------- Fullscreen check
  function fullscreenOn(screen) {
    var revision = hyprRevision
    var monitor = screen ? Hyprland.monitorFor(screen) : null
    var ws = monitor ? monitor.activeWorkspace : null
    if (!ws || !ws.hasFullscreen) return false
    var windows = ws.toplevels ? ws.toplevels.values : []
    for (var i = 0; i < windows.length; i++) {
      var ipc = windows[i].lastIpcObject || {}
      if ((Number(ipc.fullscreen) & 2) !== 0) return true
    }
    return false
  }

  Connections {
    target: Hyprland
    function onRawEvent(event) {
      var name = String(event.name || "")
      if (root.count > 0 && (name === "fullscreen" || name === "workspacev2" || name === "focusedmonv2"))
        refreshTimer.restart()
    }
  }

  onCountChanged: if (count > 0) refreshTimer.restart()

  Timer {
    id: refreshTimer
    interval: 100
    onTriggered: {
      Hyprland.refreshWorkspaces()
      Hyprland.refreshToplevels()
      settleTimer.restart()
    }
  }
  Timer { id: settleTimer; interval: 200; onTriggered: root.hyprRevision++ }

  // --------------------------------------------------------------- Hot edge
  Variants {
    model: Quickshell.screens

    delegate: Component {
      PanelWindow {
        id: edge
        required property var modelData

        screen: modelData
        visible: root.count > 0 && !root.sessionLocked && !root.fullscreenOn(modelData) && !panel.shown
        color: "transparent"
        surfaceFormat.opaque: false
        implicitHeight: root.frameBezel
        anchors { bottom: true; left: true; right: true }
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.namespace: "muham-minimized-hotedge"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

        mask: Region { item: zone }

        Item {
          id: zone
          width: Math.max(240, Math.round(edge.width * 0.40))
          height: parent.height
          anchors.horizontalCenter: parent.horizontalCenter
          anchors.horizontalCenterOffset: root.centerOffset

          HoverHandler {
            id: edgeHover
            onHoveredChanged: hovered ? edgeTimer.restart() : edgeTimer.stop()
          }

          // One dot per waiting window, sitting in the bezel.
          Row {
            anchors.centerIn: parent
            anchors.verticalCenterOffset: 1
            spacing: 4
            Repeater {
              model: Math.min(root.count, 8)
              Rectangle { width: 3; height: 3; radius: 1.5; color: Commons.Color.accent }
            }
          }
        }

        Timer {
          id: edgeTimer
          interval: 200
          onTriggered: if (edge.visible && edgeHover.hovered) root.show(true)
        }
      }
    }
  }

  // ----------------------------------------------------------------- Drawer
  OverlayWindow {
    id: panel
    shown: (root.opened && !root.sessionLocked) || drawer.progress > 0.001
    shownKeyboardFocus: root.opened && !root.openedByHover ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.namespace: "muham-minimized"
    onVisibleChanged: if (!visible && restoreTimer.address !== "") refocusTimer.restart()

    // Opened by hover, everything outside the drawer stays clickable.
    mask: Region { item: !root.opened ? nothing : root.openedByHover ? envelope : everything }

    Item { id: nothing }

    MouseArea {
      id: everything
      anchors.fill: parent
      enabled: root.opened
      onClicked: root.dismiss()
    }

    // Drawer plus the bezel strip below it. Holds the hover sensor as an
    // ancestor, so the tiles' own mouse areas never end the hover.
    Item {
      id: envelope
      anchors.bottom: parent.bottom
      anchors.horizontalCenter: parent.horizontalCenter
      anchors.horizontalCenterOffset: root.centerOffset
      width: drawer.bodyW + drawer.ear * 2
      height: drawer.height + root.bottomInset - root.bridge

      HoverHandler {
        id: pointer
        onHoveredChanged: {
          if (!root.opened || !root.openedByHover) return
          if (hovered) leaveTimer.stop()
          else leaveTimer.restart()
        }
      }

      Item {
        id: drawer
        readonly property int ear: 22
        readonly property int pad: Style.space(12)
        readonly property int gap: Style.space(10)
        readonly property int tileW: Style.space(158)
        readonly property int previewH: Style.space(92)
        readonly property int listH: previewH + Style.space(26)
        readonly property int fitW: tiles.count * tileW + Math.max(0, tiles.count - 1) * gap + pad * 2
        readonly property int maxW: Math.round(panel.width - root.leftReserve - root.rightReserve - ear * 2 - Style.space(40))
        // Holds its last size while sliding away empty.
        property int heldW: tileW + pad * 2
        readonly property int bodyH: listH + pad + Style.space(6)
        property real bodyW: heldW

        Binding on heldW {
          when: tiles.count > 0
          value: Math.min(drawer.fitW, Math.max(drawer.tileW + drawer.pad * 2, drawer.maxW))
          restoreMode: Binding.RestoreNone
        }
        Behavior on bodyW {
          enabled: root.opened && drawer.progress > 0.5
          NumberAnimation { duration: Style.duration(200); easing.type: Easing.OutCubic }
        }

        property real progress: root.opened && panel.contentRevealed ? 1 : 0
        Behavior on progress {
          NumberAnimation {
            duration: Style.duration(root.opened ? 340 : 240)
            easing.type: Easing.Bezier
            easing.bezierCurve: root.opened
              ? [0.18, 0.90, 0.24, 1.0, 1.0, 1.0]
              : [0.40, 0.0, 0.20, 1.0, 1.0, 1.0]
          }
        }

        width: parent.width
        height: 1 + bodyH + root.bridge
        visible: progress > 0.001

        BezelShape {
          id: shape
          anchors.fill: parent
          earRadius: drawer.ear
          bodyW: drawer.bodyW
          bodyH: drawer.bodyH
          bridge: root.bridge
          slideProgress: drawer.progress
          bezelColor: root.bezelFill
          hairColor: frameLine.bottomColor
        }

        Item {
          id: keys
          x: drawer.ear
          y: shape.yTop
          width: drawer.bodyW
          height: shape.visH
          clip: true
          focus: true

          Keys.onPressed: function(event) {
            switch (event.key) {
            case Qt.Key_Escape: root.dismiss(); break
            case Qt.Key_Left: case Qt.Key_Backtab: root.step(-1); break
            case Qt.Key_Right: case Qt.Key_Tab: root.step(1); break
            case Qt.Key_Return: case Qt.Key_Enter: case Qt.Key_Space:
              if (root.currentIndex < tiles.count) root.restore(tiles.get(root.currentIndex).address)
              break
            case Qt.Key_Delete: root.closeCurrent(); break
            default: return
            }
            event.accepted = true
          }

          // Clicks between tiles must not reach the outside catcher.
          MouseArea {
            anchors.fill: parent
            onWheel: function(wheel) {
              var delta = wheel.angleDelta.y || wheel.angleDelta.x
              var end = Math.max(0, list.contentWidth - list.width)
              list.contentX = Math.max(0, Math.min(end, list.contentX - delta))
            }
          }

          ListView {
            id: list
            x: drawer.pad
            y: drawer.pad - Style.space(3)
            width: parent.width - drawer.pad * 2
            height: drawer.listH + Style.space(3)
            topMargin: Style.space(3)
            orientation: ListView.Horizontal
            spacing: drawer.gap
            clip: contentWidth > width + 1
            interactive: false
            model: tiles

            removeDisplaced: Transition {
              NumberAnimation { property: "x"; duration: Style.duration(200); easing.type: Easing.OutCubic }
            }
            remove: Transition {
              NumberAnimation { property: "opacity"; to: 0; duration: Style.duration(120); easing.type: Easing.OutCubic }
            }

            delegate: WindowTile {
              required property int index
              required property string address

              width: drawer.tileW
              y: Style.space(3)
              height: drawer.listH
              previewHeight: drawer.previewH
              surfaceColor: Qt.tint(Commons.Color.bar.background, Util.alpha(Commons.Color.accent, 0.08))
              toplevel: root.toplevelFor(address)
              fallbackTitle: strings.t("untitled")
              selected: root.currentIndex === index
              armed: root.armedAddress === address
              live: panel.shown
              // A drawer sliding in under a resting pointer keeps the keyboard's choice.
              onPointerMoved: if (root.openedByHover || drawer.progress === 1) root.currentIndex = index
              onActivated: root.restore(address)
              onCloseRequested: root.closeWindow(address)
            }
          }
        }
      }
    }
  }
}
