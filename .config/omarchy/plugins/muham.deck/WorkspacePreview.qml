import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons

// Scaled-down picture of one Hyprland workspace: a dark monitor-shaped
// backdrop with every window drawn at its real relative geometry.
//
// Windows are filled with a LIVE screencopy of the window when possible
// (Hyprland HyprlandToplevel.wayland -> Quickshell.Wayland ScreencopyView),
// otherwise with a tinted tile holding the app icon and the title.
//
// Geometry comes from HyprlandToplevel.lastIpcObject (`at`, `size`, `floating`,
// `hidden`, `mapped`, `focusHistoryID`, `workspace`) and the monitor rect from
// HyprlandMonitor.lastIpcObject (`x`, `y`, `width`, `height`, `scale`).
// All of it is read in bindings, so it updates as Quickshell refreshes the IPC
// objects; `revision` forces an explicit refresh on top of that.
Item {
  id: root

  property int workspaceId: 0
  // Name used for special workspaces ("special:scratchpad"); empty for numbered ones.
  property string workspaceName: ""
  property string monitorName: ""
  property var chromeProfiles: ({})
  property bool hasTopRightBadge: false
  property real aspect: 16 / 9
  // false => never capture, icon/title tiles only (e.g. while the drawer is hidden).
  property bool live: true
  // The parent bumps this to force a re-read of Hyprland data.
  property int revision: 0

  function normAddr(addr) {
    return String(addr || "").trim().toLowerCase().replace(/^0x/, "")
  }

  readonly property int windowCount: wins.length
  // True while at least one window shows a live capture frame.
  readonly property bool capturing: capturingCount > 0
  property int capturingCount: 0

  implicitWidth: 240
  implicitHeight: Math.round(implicitWidth / aspect)

  // ---- Hyprland data ------------------------------------------------------

  onRevisionChanged: Hyprland.refreshToplevels()
  Component.onCompleted: Hyprland.refreshToplevels()

  readonly property var monitorRect: {
    root.revision
    const mons = Hyprland.monitors.values
    let m = null
    for (let i = 0; i < mons.length; i++) {
      if (mons[i].name === root.monitorName) { m = mons[i]; break }
    }
    if (!m) {
      // Unknown monitor: fall back to the focused one.
      m = Hyprland.focusedMonitor
    }
    const o = m ? m.lastIpcObject : null
    if (!o || !o.width || !o.height) return null
    const s = o.scale > 0 ? o.scale : 1
    return { x: o.x || 0, y: o.y || 0, w: o.width / s, h: o.height / s }
  }

  // The coordinate space the previewed windows live in. Without a known monitor
  // we derive it from the windows' bounding box so the preview still works.
  readonly property real spaceW: monitorRect ? monitorRect.w : 1200
  readonly property real spaceH: monitorRect ? monitorRect.h : Math.max(1, 1200 / root.aspect)
  readonly property real spaceX: monitorRect ? monitorRect.x : 0
  readonly property real spaceY: monitorRect ? monitorRect.y : 0

  function belongsHere(t, o) {
    const w = o.workspace
    if (!w) return false
    if (root.workspaceName.indexOf("special:") === 0) return w.name === root.workspaceName
    return w.id === root.workspaceId
  }

  // Sorted back-to-front: tiled first, floating on top, and within each group the
  // least recently focused first so the most recent window is drawn last.
  readonly property var wins: {
    root.revision
    const list = Hyprland.toplevels.values
    const out = []
    for (let i = 0; i < list.length; i++) {
      const t = list[i]
      const o = t.lastIpcObject
      if (!o || !o.at || !o.size) continue
      if (o.mapped === false || o.hidden === true) continue
      if (!root.belongsHere(t, o)) continue
      out.push({
        toplevel: t,
        address: t.address,
        x: o.at[0], y: o.at[1], w: o.size[0], h: o.size[1],
        floating: o.floating === true,
        cls: o.class || "",
        title: o.title || "",
        focusRank: o.focusHistoryID === undefined ? 1e6 : o.focusHistoryID
      })
    }
    out.sort(function (a, b) {
      if (a.floating !== b.floating) return a.floating ? 1 : -1
      return b.focusRank - a.focusRank
    })
    return out
  }
  // The most recently focused window of this workspace.
  readonly property string lastActiveAddress: {
    let best = null
    for (let i = 0; i < wins.length; i++) {
      if (best === null || wins[i].focusRank < best.focusRank) best = wins[i]
    }
    return best ? best.address : ""
  }

  // Distinct app/Chrome-profile badges ordered MRU-first for top-left overlay.
  readonly property var badgeSummary: {
    const mru = wins.slice().sort(function (a, b) {
      return a.focusRank - b.focusRank
    })
    const seen = ({})
    const items = []
    const profMap = root.chromeProfiles || ({})
    const maxItems = 5
    let overflow = 0
    for (let i = 0; i < mru.length; i++) {
      const w = mru[i]
      const prof = profMap[root.normAddr(w.address)] || null
      const key = prof
        ? (w.cls + "|" + (prof.profileDir || prof.profileName || ""))
        : w.cls
      if (seen[key]) continue
      seen[key] = true
      if (items.length < maxItems) {
        items.push({ cls: w.cls, chromeProfile: prof })
      } else {
        overflow++
      }
    }
    return { items: items, overflow: overflow }
  }

  // ---- visuals --------------------------------------------------------------

  readonly property real frameW: Math.max(1, Math.min(width, height * aspect))
  readonly property real frameH: frameW / aspect
  readonly property real k: Math.min(frameW / spaceW, frameH / spaceH)
  readonly property int frameRadius: Style.space(8)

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

      // Faint diagonal sheen so an empty workspace does not look like a hole.
      gradient: Gradient {
        orientation: Gradient.Vertical
        GradientStop { position: 0; color: Qt.rgba(0.11, 0.115, 0.14, 1) }
        GradientStop { position: 1; color: Qt.rgba(0.06, 0.065, 0.08, 1) }
      }
    }

    // Windows are clipped to the frame; the radius keeps them off the corners.
    Item {
      id: windowLayer
      anchors.fill: parent
      anchors.margins: 1
      clip: true

      Repeater {
        // ScriptModel keeps a delegate (and its screencopy session) alive across
        // Hyprland data refreshes as long as the window address is unchanged.
        model: ScriptModel {
          values: root.wins
          objectProp: "address"
        }

        delegate: Item {
          id: tile
          required property var modelData
          required property int index

          readonly property bool isLast: modelData.address === root.lastActiveAddress
          readonly property real rx: Math.round((modelData.x - root.spaceX) * root.k)
          readonly property real ry: Math.round((modelData.y - root.spaceY) * root.k)
          readonly property real rw: Math.max(4, Math.round(modelData.w * root.k))
          readonly property real rh: Math.max(4, Math.round(modelData.h * root.k))
          readonly property int rad: Math.min(4, Math.floor(Math.min(rw, rh) / 2))

          x: rx
          y: ry
          width: rw
          height: rh

          // Visible tile content; the live capture, when it has a frame, covers it.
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
              id: fallback
              anchors.fill: parent
              color: tile.tint(tile.modelData.cls)
            }

            WindowFallback {
              anchors.fill: parent
              cls: tile.modelData.cls
              title: tile.modelData.title
              visible: !capture.hasFrame
            }

            // Live capture. Hyprland occasionally ends a session (for example while
            // workspaces are being switched); retry a few times, then keep the tile.
            Loader {
              id: capture
              anchors.fill: parent
              property bool failed: false
              property int retries: 0
              readonly property bool hasFrame: !failed && item !== null && item.hasContent
              active: root.live && !failed && tile.modelData.toplevel.wayland !== null
              sourceComponent: ScreencopyView {
                captureSource: tile.modelData.toplevel.wayland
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
                onTriggered: { capture.retries++; capture.failed = false }
              }
            }
          }

          Item {
            id: maskShape
            anchors.fill: parent
            visible: false
            layer.enabled: true
            Rectangle { anchors.fill: parent; radius: tile.rad; color: "black" }
          }

          Rectangle {
            anchors.fill: parent
            radius: tile.rad
            color: "transparent"
            border.width: 1
            border.color: tile.isLast
              ? Qt.rgba(1, 1, 1, 0.55)
              : Qt.rgba(1, 1, 1, 0.2)
          }

          readonly property bool hasFrame: capture.hasFrame
          onHasFrameChanged: root.recount()
          Component.onCompleted: root.recount()
          Component.onDestruction: Qt.callLater(root.recount)

          function tint(cls) {
            let h = 0
            for (let i = 0; i < cls.length; i++) h = (h * 31 + cls.charCodeAt(i)) % 360
            return Qt.hsla(h / 360, 0.28, 0.2, 1)
          }
        }
      }
    }

    // Top-left detailed app & Chrome-profile badges (MRU-first), staying clear of
    // DeckStrip's top-right "active" pill when present.
    Flow {
      id: badgeFlow
      visible: root.badgeSummary.items.length > 0
      anchors.top: parent.top
      anchors.left: parent.left
      anchors.margins: Style.space(6)
      width: Math.max(
        Style.space(50),
        frame.width - Style.space(12) - (root.hasTopRightBadge ? Style.space(56) : 0)
      )
      spacing: Style.space(4)

      Repeater {
        model: root.badgeSummary.items
        delegate: DeckWindowBadge {
          required property var modelData
          windowClass: modelData.cls
          chromeProfile: modelData.chromeProfile
          pillHeight: Style.space(20)
          maxWidth: badgeFlow.width
        }
      }

      Rectangle {
        visible: root.badgeSummary.overflow > 0
        height: Style.space(20)
        width: Math.max(height, overflowText.implicitWidth + Style.space(10))
        radius: height / 2
        color: Qt.rgba(0.06, 0.065, 0.08, 0.84)
        border.width: 1
        border.color: Qt.rgba(1, 1, 1, 0.16)

        Text {
          id: overflowText
          textFormat: Text.PlainText
          anchors.centerIn: parent
          text: "+" + root.badgeSummary.overflow
          color: Qt.rgba(1, 1, 1, 0.9)
          font.family: Style.font.family
          font.pixelSize: Math.max(9, Style.font.caption - 1)
          font.weight: Font.Medium
        }
      }
    }
  }

  function recount() {
    let n = 0
    const items = windowLayer.children
    for (let i = 0; i < items.length; i++) if (items[i] && items[i].hasFrame === true) n++
    capturingCount = n
  }

  // Icon + title shown while a window has no live frame (unsupported capture,
  // inactive workspace, paused preview, or capture still starting).
  component WindowFallback: Item {
    id: fb
    property string cls: ""
    property string title: ""

    readonly property string iconName: {
      const entry = fb.cls ? DesktopEntries.heuristicLookup(fb.cls) : null
      return entry && entry.icon ? entry.icon : fb.cls
    }
    readonly property string iconSource: {
      if (!fb.iconName) return ""
      if (fb.iconName.charAt(0) === "/") return "file://" + fb.iconName
      return Quickshell.iconPath(fb.iconName, true)
    }
    readonly property real iconSize: Math.max(0, Math.min(Math.min(width, height) * 0.5, 48))
    readonly property bool showTitle: width >= 56 && height >= 40

    Image {
      id: iconImage
      visible: status === Image.Ready && fb.iconSize >= 10
      source: fb.iconSource
      width: fb.iconSize
      height: fb.iconSize
      sourceSize: Qt.size(96, 96)
      asynchronous: true
      fillMode: Image.PreserveAspectFit
      x: (fb.width - width) / 2
      y: (fb.showTitle ? (fb.height - height) / 2 - Style.font.caption : (fb.height - height) / 2)
    }
    // No icon in the theme: show the first letter of the class instead.
    Text {
      visible: !iconImage.visible && fb.iconSize >= 10
      anchors.centerIn: parent
      anchors.verticalCenterOffset: fb.showTitle ? -Style.font.caption : 0
      text: fb.cls ? fb.cls.replace(/^chrome-/, "").charAt(0).toUpperCase() : ""
      color: Qt.rgba(1, 1, 1, 0.7)
      font.family: Style.font.family
      font.pixelSize: Math.max(10, fb.iconSize * 0.7)
      font.bold: true
    }
    Text {
      visible: fb.showTitle
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.bottom: parent.bottom
      anchors.margins: 4
      horizontalAlignment: Text.AlignHCenter
      elide: Text.ElideRight
      maximumLineCount: 1
      text: fb.title
      color: Qt.rgba(1, 1, 1, 0.62)
      font.family: Style.font.family
      font.pixelSize: Math.max(8, Style.font.caption - 1)
    }
  }
}
