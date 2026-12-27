import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// macOS-style Mission Control overlay:
// Shows live shrunk previews of all open windows in the current workspace
// (or all workspaces via Tab / top strip), letting the user click or
// navigate with keyboard to focus or close any window.
Item {
  id: root

  property string omarchyPath: Quickshell.env("OMARCHY_PATH")
  property var shell: null
  property var manifest: null

  readonly property string home: Quickshell.env("HOME")
  readonly property bool sessionLocked: !!(shell && shell.sessionLocked === true)

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  component PT: Text {
    textFormat: Text.PlainText
    font.family: Style.font.family
  }

  // ------------------------------------------------------------------ State
  property bool opened: false
  property bool showAllWorkspaces: false
  property int viewingWorkspaceId: 1
  property string filterText: ""
  property int selectedIndex: 0
  property int revision: 0
  property bool instantClose: false
  property var pendingActivation: null
  property string closingAddress: ""
  property string armedAddress: ""  // waiting for the second Super+Q

  // Shell bar geometry awareness so content stays balanced around left/right bars
  property string shellBarPosition: "left"
  readonly property string barPosition: (shell && shell.barConfig && shell.barConfig.position)
    ? String(shell.barConfig.position)
    : shellBarPosition
  readonly property int leftBarReserve: barPosition === "left" ? Style.bar.sizeVertical : 0
  readonly property int rightBarReserve: barPosition === "right" ? Style.bar.sizeVertical : 0
  readonly property int topBarReserve: barPosition === "top" ? Style.bar.sizeHorizontal : 0
  readonly property int bottomBarReserve: barPosition === "bottom" ? Style.bar.sizeHorizontal : 0

  FileView {
    id: shellConfigFile
    path: root.home + "/.config/omarchy/shell.json"
    watchChanges: true
    printErrors: false
    onLoaded: {
      try {
        var cfg = JSON.parse(text() || "{}")
        if (cfg && cfg.bar && cfg.bar.position) root.shellBarPosition = String(cfg.bar.position)
      } catch (e) {}
    }
    onFileChanged: reload()
  }

  // ----------------------------------------------------------- Hyprland data
  function focusedWorkspaceId() {
    var mon = Hyprland.focusedMonitor
    if (mon && mon.activeWorkspace && mon.activeWorkspace.id > 0) return mon.activeWorkspace.id
    var wss = Hyprland.workspaces ? Hyprland.workspaces.values : []
    for (var i = 0; i < wss.length; i++) {
      if (wss[i].focused && wss[i].id > 0) return wss[i].id
    }
    return 1
  }

  readonly property string activeWindowAddress: {
    root.revision
    var tl = Hyprland.activeToplevel
    return tl && tl.address ? String(tl.address) : ""
  }

  // All normal mapped windows across workspaces, then the ones minimized with
  // Super+M (hypr/minimize.lua), which show on every workspace.
  readonly property var allWindows: {
    root.revision
    var list = Hyprland.toplevels ? Hyprland.toplevels.values : []
    var out = []
    for (var i = 0; i < list.length; i++) {
      var t = list[i]
      var o = t.lastIpcObject
      if (!o || !o.at || !o.size) continue
      if (o.mapped === false || o.hidden === true) continue
      var ws = o.workspace
      if (!ws) continue
      var wsName = String(ws.name || "")
      var minimized = wsName === "special:minimized"
      if (!minimized && (!(ws.id > 0) || wsName.indexOf("special:") === 0)) continue

      out.push({
        toplevel: t,
        address: String(t.address || o.address || ""),
        x: o.at[0],
        y: o.at[1],
        w: Math.max(1, o.size[0]),
        h: Math.max(1, o.size[1]),
        minimized: minimized,
        workspaceId: minimized ? 0 : ws.id,
        workspaceName: wsName || String(ws.id),
        floating: o.floating === true,
        cls: String(o.class || ""),
        title: String(o.title || ""),
        focusRank: o.focusHistoryID === undefined ? 1e6 : o.focusHistoryID
      })
    }

    // Sort by workspace, then most recently focused first
    out.sort(function(a, b) {
      if (a.minimized !== b.minimized) return a.minimized ? 1 : -1
      if (a.workspaceId !== b.workspaceId) return a.workspaceId - b.workspaceId
      return a.focusRank - b.focusRank
    })
    return out
  }

  // Available workspaces for the top strip (sorted, always includes viewingWorkspaceId)
  readonly property var workspaceTabs: {
    var counts = ({})
    for (var i = 0; i < allWindows.length; i++) {
      var id = allWindows[i].workspaceId
      counts[id] = (counts[id] || 0) + 1
    }
    var wss = Hyprland.workspaces ? Hyprland.workspaces.values : []
    for (var j = 0; j < wss.length; j++) {
      var wid = wss[j].id
      if (wid > 0 && counts[wid] === undefined) counts[wid] = 0
    }
    if (root.viewingWorkspaceId > 0 && counts[root.viewingWorkspaceId] === undefined) {
      counts[root.viewingWorkspaceId] = 0
    }

    var ids = Object.keys(counts).map(function(k) { return Number(k) }).filter(function(n) { return n > 0 })
    ids.sort(function(a, b) { return a - b })

    var tabs = []
    for (var k = 0; k < ids.length; k++) {
      tabs.push({ id: ids[k], count: counts[ids[k]] || 0 })
    }
    return tabs
  }

  // Filtered windows to display in the grid
  readonly property var visibleWindows: {
    var q = root.filterText.trim().toLowerCase()
    var out = []
    for (var i = 0; i < allWindows.length; i++) {
      var w = allWindows[i]
      if (!root.showAllWorkspaces && !w.minimized && w.workspaceId !== root.viewingWorkspaceId) continue
      if (q.length > 0) {
        var hay = (w.title + " " + w.cls).toLowerCase()
        if (hay.indexOf(q) === -1) continue
      }
      out.push(w)
    }
    return out
  }

  onVisibleWindowsChanged: {
    if (visibleWindows.length === 0) selectedIndex = 0
    else if (selectedIndex >= visibleWindows.length) selectedIndex = visibleWindows.length - 1
    else if (selectedIndex < 0) selectedIndex = 0
  }

  // ----------------------------------------------------------- Grid geometry
  readonly property int gridGap: Style.space(16)
  readonly property real availGridW: Math.max(320, container.width - Style.space(48))
  readonly property real availGridH: Math.max(200, container.height - topBar.height - hintBar.height - Style.space(44))

  readonly property var gridMetrics: {
    var count = visibleWindows.length
    var w = availGridW
    var h = availGridH
    var gap = gridGap
    if (count <= 0) return { cols: 1, rows: 1, cardW: Math.min(480, w), cardH: Math.min(300, h) }

    // Cap single-window preview so it visually shrinks like Mission Control
    if (count === 1) {
      var maxSingleW = Math.round(w * 0.66)
      var maxSingleH = Math.round(h * 0.70)
      var cw1 = Math.min(maxSingleW, Math.round(maxSingleH * 1.55))
      var ch1 = Math.min(maxSingleH, Math.round(cw1 / 1.55))
      return { cols: 1, rows: 1, cardW: Math.max(260, cw1), cardH: Math.max(180, ch1) }
    }

    var bestCols = 1
    var bestRows = count
    var bestW = 240
    var bestH = 160
    var bestArea = -1
    var maxCols = Math.min(count, 4)

    for (var c = 1; c <= maxCols; c++) {
      var r = Math.ceil(count / c)
      var cellW = Math.floor((w - gap * (c - 1)) / c)
      var cellH = Math.floor((h - gap * (r - 1)) / r)
      if (cellW < 180 || cellH < 130) continue

      // Keep cards pleasantly proportioned (~1.45 to 1.65 aspect)
      var cardW = Math.min(cellW, Math.round(cellH * 1.65))
      var cardH = Math.min(cellH, Math.round(cardW / 1.45))
      var area = cardW * cardH
      if (area > bestArea) {
        bestArea = area
        bestCols = c
        bestRows = r
        bestW = cardW
        bestH = cardH
      }
    }

    // Fallback when many windows exist (> 12): use 4 columns with scrollable grid
    if (bestArea < 0) {
      bestCols = Math.min(count, 4)
      bestRows = Math.ceil(count / bestCols)
      bestW = Math.max(200, Math.floor((w - gap * (bestCols - 1)) / bestCols))
      bestH = Math.max(150, Math.round(bestW * 0.65))
    }

    return {
      cols: bestCols,
      rows: bestRows,
      cardW: bestW,
      cardH: bestH
    }
  }

  // ------------------------------------------------------------- Lifecycle
  function open(payloadJson) {
    if (root.sessionLocked) return
    var payload = {}
    try { payload = JSON.parse(payloadJson || "{}") || {} } catch (e) {}
    // Sent by the Super+Q binding while the overview covers the desktop.
    if (payload.action === "closeSelected") {
      if (root.opened) root.confirmCloseSelected()
      return
    }
    closeCheckTimer.stop()
    root.armedAddress = ""
    Hyprland.refreshMonitors()
    Hyprland.refreshWorkspaces()
    Hyprland.refreshToplevels()

    activateTimer.stop()
    root.pendingActivation = null
    root.instantClose = false
    root.filterText = ""
    root.showAllWorkspaces = false
    root.viewingWorkspaceId = root.focusedWorkspaceId()
    root.disarmPointer()
    root.revision++
    root.opened = true
    refreshTimer.restart()

    Qt.callLater(function() {
      keyCatcher.forceActiveFocus()
      root.selectInitialWindow()
    })
  }

  function close() {
    root.opened = false
    refreshTimer.stop()
  }

  function dismiss() {
    root.opened = false
    refreshTimer.stop()
    if (root.shell && typeof root.shell.hide === "function") {
      root.shell.hide((root.manifest && root.manifest.id) || "muham.overview")
    }
  }

  function toggle() {
    if (root.opened) root.dismiss()
    else root.open("{}")
  }

  onSessionLockedChanged: {
    if (sessionLocked && root.opened) root.dismiss()
  }

  Timer {
    id: refreshTimer
    interval: 80
    repeat: false
    onTriggered: {
      if (!root.opened) return
      Hyprland.refreshToplevels()
      root.revision++
    }
  }

  Timer {
    id: afterCloseTimer
    interval: 120
    repeat: false
    onTriggered: {
      if (!root.opened) return
      Hyprland.refreshWorkspaces()
      Hyprland.refreshToplevels()
      root.revision++
    }
  }

  function selectInitialWindow() {
    var list = root.visibleWindows
    if (list.length === 0) {
      root.selectedIndex = 0
      return
    }
    var activeAddr = root.activeWindowAddress
    for (var i = 0; i < list.length; i++) {
      if (list[i].address === activeAddr) {
        root.selectedIndex = i
        return
      }
    }
    root.selectedIndex = 0
  }

  Timer {
    id: activateTimer
    interval: 35
    repeat: false
    onTriggered: root.flushPendingActivation()
  }

  function flushPendingActivation() {
    var pending = root.pendingActivation
    root.pendingActivation = null
    if (!pending) return
    if (/^0x[0-9a-f]+$/i.test(pending.addr)) {
      if (pending.minimized) {
        Hyprland.dispatch('function() o.minimize.restore("' + pending.addr + '") end')
        return
      }
      var target = 'window = "address:' + pending.addr + '"'
      Hyprland.dispatch("hl.dsp.focus({ " + target + " })")
      Hyprland.dispatch('hl.dsp.window.alter_zorder({ mode = "top", ' + target + " })")
    } else if (pending.toplevel && typeof pending.toplevel.activate === "function") {
      pending.toplevel.activate()
    }
  }

  function activateWindow(winData) {
    if (!winData) return
    var addr = String(winData.address || "").trim()
    if (addr && addr.indexOf("0x") !== 0) addr = "0x" + addr
    root.pendingActivation = {
      addr: addr,
      minimized: winData.minimized === true,
      toplevel: winData.toplevel || null
    }
    // Drop the exclusive layer-shell surface before dispatching focus; Hyprland
    // ignores hl.dsp.focus while an exclusive-focus layer surface is active.
    root.instantClose = true
    root.dismiss()
    activateTimer.restart()
  }

  function closeWindow(winData) {
    if (!winData) return
    var wayland = winData.toplevel ? winData.toplevel.wayland : null
    if (!wayland) return
    root.armedAddress = ""
    root.closingAddress = winData.address
    wayland.close()
    afterCloseTimer.restart()
    closeCheckTimer.restart()
  }

  function confirmCloseSelected() {
    var win = root.visibleWindows[root.selectedIndex]
    if (!win) return
    if (root.armedAddress === win.address) {
      root.closeWindow(win)
      return
    }
    root.armedAddress = win.address
    disarmTimer.restart()
  }

  Timer {
    id: disarmTimer
    interval: 2000
    onTriggered: root.armedAddress = ""
  }

  // A window that survives the close request is usually asking to save. Its
  // dialog is hidden under the overview, so leave and show that window.
  Timer {
    id: closeCheckTimer
    interval: 900
    onTriggered: {
      if (!root.opened) return
      for (var i = 0; i < root.allWindows.length; i++) {
        if (root.allWindows[i].address === root.closingAddress) {
          root.activateWindow(root.allWindows[i])
          return
        }
      }
    }
  }

  function disarmPointer() {
    pointerGate.reset()
  }

  function selectFromPointer(index, item, mouse) {
    if (!pointerGate.moved(item, mouse)) return
    root.selectedIndex = index
  }

  function stepWorkspace(delta) {
    var tabs = root.workspaceTabs
    if (tabs.length === 0) return
    var idx = -1
    for (var i = 0; i < tabs.length; i++) {
      if (tabs[i].id === root.viewingWorkspaceId) { idx = i; break }
    }
    if (idx === -1) idx = 0
    var next = (idx + delta + tabs.length) % tabs.length
    root.disarmPointer()
    root.showAllWorkspaces = false
    root.viewingWorkspaceId = tabs[next].id
    root.selectedIndex = 0
  }

  function moveSelection(dx, dy) {
    var list = root.visibleWindows
    if (list.length === 0) return
    root.disarmPointer()
    var cols = Math.max(1, root.gridMetrics.cols)
    var next = root.selectedIndex + dx + dy * cols
    if (next < 0) next = 0
    if (next >= list.length) next = list.length - 1
    root.selectedIndex = next
  }

  PointerMoveGate {
    id: pointerGate
    referenceItem: container
  }

  // -------------------------------------------------------------- Overlay UI
  OverlayWindow {
    id: panel
    shown: (root.opened && !root.sessionLocked) || (!root.instantClose && animState.progress > 0.001)
    shownKeyboardFocus: root.opened ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.namespace: "muham-overview"

    QtObject {
      id: animState
      property real progress: (root.opened && panel.contentRevealed) ? 1.0 : 0.0
      Behavior on progress {
        NumberAnimation {
          duration: root.instantClose ? 0 : Style.duration(root.opened ? 180 : 120)
          easing.type: Easing.Bezier
          easing.bezierCurve: Style.easeOut
        }
      }
    }

    // Dimmed desktop backdrop
    Rectangle {
      anchors.fill: parent
      color: Util.alpha(Commons.Color.background, 0.78 * animState.progress)
    }

    // Click empty space to dismiss
    MouseArea {
      anchors.fill: parent
      enabled: root.opened
      onClicked: root.dismiss()
    }

    // Keyboard input owner
    Item {
      id: keyCatcher
      anchors.fill: parent
      focus: root.opened

      Keys.onPressed: function(event) {
        if (!root.opened) return

        if (event.key === Qt.Key_Escape) {
          if (root.filterText.length > 0) {
            root.disarmPointer()
            root.filterText = ""
          } else {
            root.dismiss()
          }
          event.accepted = true
          return
        }

        if (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) {
          root.disarmPointer()
          root.showAllWorkspaces = !root.showAllWorkspaces
          root.selectedIndex = 0
          event.accepted = true
          return
        }

        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
          if (root.visibleWindows.length > 0) {
            root.activateWindow(root.visibleWindows[root.selectedIndex])
          }
          event.accepted = true
          return
        }

        if (event.key === Qt.Key_Space && root.filterText.length === 0) {
          if (root.visibleWindows.length > 0) {
            root.activateWindow(root.visibleWindows[root.selectedIndex])
          }
          event.accepted = true
          return
        }

        if (event.key === Qt.Key_Left) {
          root.moveSelection(-1, 0)
          event.accepted = true
          return
        }
        if (event.key === Qt.Key_Right) {
          root.moveSelection(1, 0)
          event.accepted = true
          return
        }
        if (event.key === Qt.Key_Up) {
          root.moveSelection(0, -1)
          event.accepted = true
          return
        }
        if (event.key === Qt.Key_Down) {
          root.moveSelection(0, 1)
          event.accepted = true
          return
        }

        if (event.key === Qt.Key_Delete || ((event.modifiers & Qt.ControlModifier) && (event.key === Qt.Key_W || event.key === Qt.Key_Q))) {
          if (root.visibleWindows.length > 0) {
            root.closeWindow(root.visibleWindows[root.selectedIndex])
          }
          event.accepted = true
          return
        }

        if (event.key === Qt.Key_Backspace) {
          if (root.filterText.length > 0) {
            root.disarmPointer()
            root.filterText = root.filterText.slice(0, -1)
          }
          event.accepted = true
          return
        }

        if (root.filterText.length === 0 && !(event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))) {
          if (event.key === Qt.Key_BracketLeft) {
            root.stepWorkspace(-1)
            event.accepted = true
            return
          }
          if (event.key === Qt.Key_BracketRight) {
            root.stepWorkspace(1)
            event.accepted = true
            return
          }
          if (event.key >= Qt.Key_1 && event.key <= Qt.Key_9) {
            var num = event.key - Qt.Key_0
            root.disarmPointer()
            root.showAllWorkspaces = false
            root.viewingWorkspaceId = num
            root.selectedIndex = 0
            event.accepted = true
            return
          }
        }

        // Plain typing filters open windows
        if (!(event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))
            && event.text && event.text.length === 1) {
          var ch = event.text
          if (ch.charCodeAt(0) >= 32) {
            root.disarmPointer()
            root.filterText += ch
            root.selectedIndex = 0
            event.accepted = true
          }
        }
      }
    }

    // Main padded container inside bar reserves
    Item {
      id: container
      anchors.fill: parent
      anchors.leftMargin: root.leftBarReserve + Style.space(20)
      anchors.rightMargin: root.rightBarReserve + Style.space(20)
      anchors.topMargin: root.topBarReserve + Style.space(18)
      anchors.bottomMargin: root.bottomBarReserve + Style.space(18)

      opacity: animState.progress
      scale: 0.97 + 0.03 * animState.progress

      // ---- Top Spaces / Workspace strip (macOS Mission Control style) ----
      Item {
        id: topBar
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: Style.space(42)

        Row {
          id: stripRow
          anchors.centerIn: parent
          spacing: Style.space(8)

          // "All Workspaces" toggle pill
          Rectangle {
            id: allPill
            height: Style.space(32)
            width: allRow.implicitWidth + Style.space(22)
            radius: height / 2
            color: root.showAllWorkspaces
              ? Commons.Color.accent
              : (allMouse.containsMouse
                ? Util.alpha(Commons.Color.foreground, 0.14)
                : Util.alpha(Commons.Color.menu.background, 0.85))
            border.width: 1
            border.color: root.showAllWorkspaces
              ? Commons.Color.accent
              : Util.alpha(Commons.Color.foreground, 0.18)

            Row {
              id: allRow
              anchors.centerIn: parent
              spacing: Style.space(6)

              PT {
                text: "󰕮"
                color: root.showAllWorkspaces ? Commons.Color.background : Commons.Color.menu.text
                font.pixelSize: Style.font.subtitle
                anchors.verticalCenter: parent.verticalCenter
              }

              PT {
                text: strings.t("allWorkspaces") + " (" + Commons.I18n.formatNumber(root.allWindows.length) + ")"
                color: root.showAllWorkspaces ? Commons.Color.background : Commons.Color.menu.text
                font.pixelSize: Style.font.bodySmall
                font.bold: root.showAllWorkspaces
                anchors.verticalCenter: parent.verticalCenter
              }
            }

            MouseArea {
              id: allMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: function(mouse) {
                mouse.accepted = true
                root.showAllWorkspaces = !root.showAllWorkspaces
                root.selectedIndex = 0
              }
            }
          }

          // Individual workspace pills
          Repeater {
            model: root.workspaceTabs

            delegate: Rectangle {
              id: wsPill
              required property var modelData
              readonly property bool activePill: !root.showAllWorkspaces && root.viewingWorkspaceId === modelData.id

              height: Style.space(32)
              width: wsPillRow.implicitWidth + Style.space(20)
              radius: height / 2
              color: activePill
                ? Commons.Color.accent
                : (wsMouse.containsMouse
                  ? Util.alpha(Commons.Color.foreground, 0.14)
                  : Util.alpha(Commons.Color.menu.background, 0.85))
              border.width: 1
              border.color: activePill
                ? Commons.Color.accent
                : Util.alpha(Commons.Color.foreground, 0.18)

              Row {
                id: wsPillRow
                anchors.centerIn: parent
                spacing: Style.space(5)

                PT {
                  text: strings.t("workspaceLabel").arg(Commons.I18n.formatNumber(modelData.id))
                  color: wsPill.activePill ? Commons.Color.background : Commons.Color.menu.text
                  font.pixelSize: Style.font.bodySmall
                  font.bold: wsPill.activePill
                  anchors.verticalCenter: parent.verticalCenter
                }

                PT {
                  text: "· " + Commons.I18n.formatNumber(modelData.count)
                  color: wsPill.activePill
                    ? Util.alpha(Commons.Color.background, 0.85)
                    : Util.alpha(Commons.Color.menu.text, 0.58)
                  font.pixelSize: Style.font.caption
                  anchors.verticalCenter: parent.verticalCenter
                }
              }

              MouseArea {
                id: wsMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: function(mouse) {
                  mouse.accepted = true
                  root.showAllWorkspaces = false
                  root.viewingWorkspaceId = modelData.id
                  root.selectedIndex = 0
                }
              }
            }
          }

          // Live filter pill (appears only when user types)
          Rectangle {
            visible: root.filterText.length > 0
            height: Style.space(32)
            width: filterRow.implicitWidth + Style.space(20)
            radius: height / 2
            color: Util.alpha(Commons.Color.menu.background, 0.94)
            border.width: 1
            border.color: Commons.Color.accent

            Row {
              id: filterRow
              anchors.centerIn: parent
              spacing: Style.space(6)

              PT {
                text: "󰍉"
                color: Commons.Color.accent
                font.pixelSize: Style.font.body
                anchors.verticalCenter: parent.verticalCenter
              }

              PT {
                text: strings.t("filterLabel").arg(root.filterText)
                color: Commons.Color.menu.text
                font.pixelSize: Style.font.bodySmall
                font.bold: true
                anchors.verticalCenter: parent.verticalCenter
              }
            }
          }
        }
      }

      // ---- Window Grid Stage ----
      Item {
        id: stage
        anchors.top: topBar.bottom
        anchors.bottom: hintBar.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.topMargin: Style.space(12)
        anchors.bottomMargin: Style.space(12)

        Flickable {
          id: flick
          anchors.fill: parent
          clip: true
          interactive: contentHeight > height
          contentWidth: width
          contentHeight: Math.max(height, gridFlow.implicitHeight)

          Item {
            width: flick.width
            height: Math.max(flick.height, gridFlow.implicitHeight)

            Grid {
              id: gridFlow
              anchors.centerIn: parent
              columns: root.gridMetrics.cols
              columnSpacing: root.gridGap
              rowSpacing: root.gridGap
              visible: root.visibleWindows.length > 0

              Repeater {
                model: root.visibleWindows

                delegate: WindowCard {
                  required property var modelData
                  required property int index

                  windowData: modelData
                  cardWidth: root.gridMetrics.cardW
                  cardHeight: root.gridMetrics.cardH
                  selected: index === root.selectedIndex
                  activeWindow: modelData.address === root.activeWindowAddress
                  liveCapture: root.opened
                  showWorkspaceBadge: root.showAllWorkspaces
                  minimizedLabel: strings.t("minimized")
                  closeTooltip: strings.t("closeWindowTooltip")
                  armed: modelData.address === root.armedAddress

                  onPointerMoved: function(item, mouse) { root.selectFromPointer(index, item, mouse) }
                  onActivated: function(w) { root.activateWindow(w) }
                  onCloseRequested: function(w) { root.closeWindow(w) }
                }
              }
            }

            // Empty state
            Column {
              anchors.centerIn: parent
              spacing: Style.space(10)
              visible: root.visibleWindows.length === 0

              PT {
                anchors.horizontalCenter: parent.horizontalCenter
                text: "󰖯"
                color: Util.alpha(Commons.Color.foreground, 0.35)
                font.pixelSize: Style.space(44)
              }

              PT {
                anchors.horizontalCenter: parent.horizontalCenter
                text: root.filterText.length > 0
                  ? strings.t("emptyFilter").arg(root.filterText)
                  : strings.t("emptyWorkspace")
                color: Util.alpha(Commons.Color.foreground, 0.72)
                font.pixelSize: Style.font.title
              }
            }
          }
        }
      }

      // ---- Bottom keyboard hint pill ----
      Item {
        id: hintBar
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        height: Style.space(32)

        Rectangle {
          anchors.centerIn: parent
          height: Style.space(28)
          width: hintRow.implicitWidth + Style.space(26)
          radius: height / 2
          color: Util.alpha(Commons.Color.menu.background, 0.78)
          border.width: 1
          border.color: Util.alpha(Commons.Color.foreground, 0.12)

          Row {
            id: hintRow
            anchors.centerIn: parent
            spacing: Style.space(14)

            PT {
              text: strings.t("hintFocus")
              color: Util.alpha(Commons.Color.menu.text, 0.72)
              font.pixelSize: Style.font.caption
            }
            PT {
              text: "·"
              color: Util.alpha(Commons.Color.menu.text, 0.35)
              font.pixelSize: Style.font.caption
            }
            PT {
              text: strings.t("hintAll")
              color: Util.alpha(Commons.Color.menu.text, 0.72)
              font.pixelSize: Style.font.caption
            }
            PT {
              text: "·"
              color: Util.alpha(Commons.Color.menu.text, 0.35)
              font.pixelSize: Style.font.caption
            }
            PT {
              text: strings.t("hintClose")
              color: Util.alpha(Commons.Color.menu.text, 0.72)
              font.pixelSize: Style.font.caption
            }
            PT {
              text: "·"
              color: Util.alpha(Commons.Color.menu.text, 0.35)
              font.pixelSize: Style.font.caption
            }
            PT {
              text: strings.t("hintFilter")
              color: Util.alpha(Commons.Color.menu.text, 0.72)
              font.pixelSize: Style.font.caption
            }
            PT {
              text: "·"
              color: Util.alpha(Commons.Color.menu.text, 0.35)
              font.pixelSize: Style.font.caption
            }
            PT {
              text: strings.t("hintDismiss")
              color: Util.alpha(Commons.Color.menu.text, 0.72)
              font.pixelSize: Style.font.caption
            }
          }
        }
      }
    }
  }
}
