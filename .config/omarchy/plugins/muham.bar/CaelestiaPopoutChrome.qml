import QtQuick
import QtQuick.Shapes
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Seamless Caelestia bezel-bevel chrome + hover-to-open/switch/dismiss
// controller for every bar utility popup (KeyboardPanel & PopupCard).
Item {
  id: chrome

  required property var bar

  // Track caelestia.frame enabled state and bar surface mode from shell.json.
  property bool frameEnabled: true
  property string barBackgroundMode: "opaque"

  function parseShellConfig(raw) {
    try {
      var cfg = JSON.parse(raw || "{}")
      if (!cfg || typeof cfg !== "object") return
      if (cfg.bar && typeof cfg.bar === "object" && cfg.bar.background)
        chrome.barBackgroundMode = String(cfg.bar.background)
      var plugins = Array.isArray(cfg.plugins) ? cfg.plugins : []
      var disabled = Array.isArray(cfg.disabledPlugins) ? cfg.disabledPlugins : []
      var hasFrame = false
      for (var i = 0; i < plugins.length; i++) {
        var entry = plugins[i]
        var pid = (entry && typeof entry === "object") ? String(entry.id || "") : String(entry || "")
        if (pid === "caelestia.frame") { hasFrame = true; break }
      }
      if (hasFrame && disabled.indexOf("caelestia.frame") !== -1) hasFrame = false
      chrome.frameEnabled = hasFrame
    } catch (e) {}
  }

  FileView {
    id: shellCfgFile
    path: Quickshell.env("HOME") + "/.config/omarchy/shell.json"
    watchChanges: true
    printErrors: false
    onLoaded: chrome.parseShellConfig(text())
    onFileChanged: reload()
  }

  readonly property int frameBezel: chrome.frameEnabled ? 7 : 0
  readonly property bool isOpaqueBezel: barBackgroundMode !== "glassy" && barBackgroundMode !== "none" && barBackgroundMode !== "transparent"
  readonly property int opaqueBridge: isOpaqueBezel ? 2 : 0
  readonly property string barPos: bar ? String(bar.position || "left") : "left"

  readonly property color bezelFill: {
    var base = Commons.Color.bar.background
    if (barBackgroundMode === "glassy")
      return Util.alpha(base, Math.min(base.a, 0.86))
    if (barBackgroundMode === "none" || barBackgroundMode === "transparent")
      return Util.alpha(Commons.Color.background, 0.78)
    return base
  }
  readonly property color bezelHairline: Util.alpha(Commons.Color.accent, 0.90)

  // Active popout introspection references
  property var activeOwner: null
  property var activePanel: null
  property var activeCard: null
  property var activeDismissArea: null
  property var cardHoverHandler: null
  property bool cardHovered: false

  // Persistent per-KeyboardPanel slide drivers so open, close, mid-flight
  // re-hover, and same/cross-section switches animate seamlessly without blinks.
  readonly property var panelDrivers: new Map()

  // Motion tokens from caelestia-dots/shell (expressive spatial / effects).
  readonly property var spatialCurve: [0.38, 1.21, 0.22, 1.0, 1.0, 1.0]
  readonly property var emphasizedCurve: [0.05, 0.0, 0.1333, 0.06, 0.1667, 0.4, 0.2083, 0.82, 0.25, 1.0, 1.0, 1.0]
  readonly property var fadeInCurve: [0.34, 0.88, 0.34, 1.0, 1.0, 1.0]
  readonly property var fadeOutCurve: [0.34, 0.8, 0.34, 1.0, 1.0, 1.0]
  readonly property int spatialMs: 500
  readonly property int closeMs: 400
  readonly property int fadeInMs: 300
  readonly property int fadeOutMs: 200

  // One bezel shape shared by every panel. It glides between icons while the
  // panels' contents fade, so the outline is never torn down and redrawn.
  property real blobX: 0
  property real blobY: 0
  property real blobW: 0
  property real blobH: 0
  property real blobP: 0          // 0 = inside the bar, 1 = fully out
  property bool blobGlide: false

  readonly property bool blobShown: !!activePanel && activePanel.open
  readonly property rect blobTarget: {
    if (!activePanel) return Qt.rect(0, 0, 0, 0)
    var h = activePanel.drawnHeight
    var y = activePanel.cardOrigin.y
    // A card ending just short of the bottom bezel leaves a notch where its
    // bevel overlaps the screen corner: sit it flush instead.
    if (barPos === "left" || barPos === "right") {
      var floor = activePanel.screenH - frameBezel
      if (floor - (y + h) < 36) y = floor - h
    }
    return Qt.rect(activePanel.cardOrigin.x, y, activePanel.contentWidth, h)
  }

  onBlobTargetChanged: {
    if (!activePanel) return
    blobX = blobTarget.x
    blobY = blobTarget.y
    blobW = blobTarget.width
    blobH = blobTarget.height
  }

  Behavior on blobX { enabled: chrome.blobGlide; NumberAnimation { duration: Style.duration(chrome.spatialMs); easing.type: Easing.Bezier; easing.bezierCurve: chrome.spatialCurve } }
  Behavior on blobY { enabled: chrome.blobGlide; NumberAnimation { duration: Style.duration(chrome.spatialMs); easing.type: Easing.Bezier; easing.bezierCurve: chrome.spatialCurve } }
  Behavior on blobW { enabled: chrome.blobGlide; NumberAnimation { duration: Style.duration(chrome.spatialMs); easing.type: Easing.Bezier; easing.bezierCurve: chrome.spatialCurve } }
  Behavior on blobH { enabled: chrome.blobGlide; NumberAnimation { duration: Style.duration(chrome.spatialMs); easing.type: Easing.Bezier; easing.bezierCurve: chrome.spatialCurve } }

  NumberAnimation {
    id: blobSlide
    target: chrome
    property: "blobP"
    easing.type: Easing.Bezier
    onFinished: {
      if (!chrome.blobShown && (!chrome.bar || !chrome.bar.activePopout)) {
        chrome.blobGlide = false
        chrome.activePanel = null
        chrome.activeCard = null
      }
    }
  }

  onBlobShownChanged: {
    blobSlide.stop()
    blobSlide.from = blobP
    blobSlide.to = blobShown ? 1 : 0
    blobSlide.duration = Style.duration(blobShown ? spatialMs : closeMs)
    blobSlide.easing.bezierCurve = blobShown ? spatialCurve : emphasizedCurve
    blobSlide.start()
  }

  // Hover-to-open state
  property bool openedByHover: false
  property bool switchingByHover: false
  property var pendingHoverOwner: null
  property var pendingHoverSlot: null
  property bool pointerOnActiveBarSlot: false

  // Widgets that should NOT open on hover (workspaces, full menu, dashboard, passive indicators).
  readonly property var hoverExcludedModules: ({
    "omarchy.menu": true,
    "caelestia.dashboard": true,
    "omarchy.workspaces": true,
    "muham.workspaces": true,
    "omarchy.indicators": true,
    "omarchy.active-window": true,
    "omarchy.keyboard-layout": true,
    "omarchy.system-update": true,
    "omarchy.tray": true
  })

  // --------------------------------------------------- QML Tree Helpers
  function findChildMatching(obj, predicate, depth) {
    if (!obj || depth > 4) return null
    if (obj.item && obj.item !== obj) {
      if (predicate(obj.item)) return obj.item
      var fromLoader = findChildMatching(obj.item, predicate, depth + 1)
      if (fromLoader) return fromLoader
    }
    var lists = []
    if (obj.data) lists.push(obj.data)
    if (obj.children) lists.push(obj.children)
    if (obj.resources) lists.push(obj.resources)
    for (var l = 0; l < lists.length; l++) {
      var arr = lists[l]
      if (!arr || !arr.length) continue
      for (var i = 0; i < arr.length; i++) {
        var child = arr[i]
        if (!child) continue
        if (predicate(child)) return child
        var nested = findChildMatching(child, predicate, depth + 1)
        if (nested) return nested
      }
    }
    return null
  }

  function findKeyboardPanel(owner) {
    if (!owner) return null
    if ("cardOrigin" in owner && "gap" in owner && "borderSpec" in owner) return owner
    return findChildMatching(owner, function(c) {
      return ("cardOrigin" in c) && ("gap" in c) && ("borderSpec" in c)
    }, 0)
  }

  function findPopupCard(owner) {
    if (!owner) return null
    if ("anchorItem" in owner && "margin" in owner && "borderSpec" in owner && !("cardOrigin" in owner)) return owner
    return findChildMatching(owner, function(c) {
      return ("anchorItem" in c) && ("margin" in c) && ("borderSpec" in c) && !("cardOrigin" in c)
    }, 0)
  }

  function isCardItem(c) {
    return !!c && ("borderSpec" in c) && ("radius" in c) && ("padding" in c) && ("contentLeftInset" in c)
  }

  function isDismissAreaItem(c) {
    return !!c && ("hoveringBar" in c) && ("heldTarget" in c)
  }

  function findPanelCard(panel) {
    if (!panel) return null
    // KeyboardPanel shadows PanelWindow.contentItem with contentHolder.children,
    // so search panel.data directly first (where card & dismissArea live).
    var direct = findChildMatching(panel, isCardItem, 0)
    if (direct) return direct
    // Fallback: walk up from loadedContent or first content child -> contentHolder -> card.
    var probe = panel.loadedContent || (panel.contentItem && panel.contentItem.length > 0 ? panel.contentItem[0] : null)
    var guard = 0
    while (probe && guard < 8) {
      if (isCardItem(probe)) return probe
      probe = probe.parent
      guard++
    }
    return null
  }

  function findDismissArea(panel, cardHint) {
    if (!panel) return null
    var direct = findChildMatching(panel, isDismissAreaItem, 0)
    if (direct) return direct
    if (cardHint && cardHint.parent && cardHint.parent.children) {
      var siblings = cardHint.parent.children
      for (var i = 0; i < siblings.length; i++) {
        if (isDismissAreaItem(siblings[i])) return siblings[i]
      }
    }
    return null
  }

  function findContentHolder(panel, cardHint) {
    if (!cardHint) return null
    if (panel && panel.loadedContent && panel.loadedContent.parent && panel.loadedContent.parent.parent) {
      var candidate = panel.loadedContent.parent.parent
      if (candidate.parent === cardHint) return candidate
    }
    var kids = cardHint.children
    if (!kids) return null
    for (var i = 0; i < kids.length; i++) {
      var c = kids[i]
      if (!c) continue
      if ("acceptedButtons" in c) continue
      if ("sourceComponent" in c) continue
      if ("hovered" in c) continue
      if ("anchors" in c) return c
    }
    return null
  }

  Component {
    id: panelDriverComponent

    QtObject {
      id: drv
      property var kp: null
      property var card: null
      property var holder: null

      readonly property bool current: chrome.activePanel === drv.kp
      property real fade: 0
      property bool backed: false   // whether this card paints the background
      readonly property real p: chrome.blobP

      onCurrentChanged: apply()

      function apply() {
        fadeAnim.stop()
        fadeAnim.from = fade
        fadeAnim.to = current ? 1 : 0
        fadeAnim.duration = Style.duration(current ? chrome.fadeInMs : chrome.fadeOutMs)
        fadeAnim.easing.bezierCurve = current ? chrome.fadeInCurve : chrome.fadeOutCurve
        fadeAnim.start()
        if (current) {
          backingOff.stop()
          backed = true
        } else {
          backingOff.restart()
        }
      }

      property NumberAnimation fadeAnim: NumberAnimation {
        target: drv
        property: "fade"
        easing.type: Easing.Bezier
      }

      // The next panel's window takes a frame or two to map; stay opaque
      // until then so no hole shows through.
      property Timer backingOff: Timer {
        interval: 60
        onTriggered: drv.backed = false
      }

      function install() {
        if (!kp || !card) return
        holder = chrome.findContentHolder(kp, card)
        bezelComponent.createObject(card.parent, { drv: drv })

        card.color = Qt.binding(function() { return drv.backed ? chrome.bezelFill : "transparent" })
        card.radius = 18
        card.shown = 1
        card.opacity = Qt.binding(function() {
          return (drv.backed || drv.fade > 0.001) ? Math.min(1, drv.p * 4) : 0
        })
        card.x = Qt.binding(function() {
          return chrome.barPos === "right" ? chrome.blobX + chrome.blobW * (1 - drv.p) : chrome.blobX
        })
        card.y = Qt.binding(function() {
          return chrome.barPos === "bottom" ? chrome.blobY + chrome.blobH * (1 - drv.p) : chrome.blobY
        })
        card.width = Qt.binding(function() {
          return (chrome.barPos === "left" || chrome.barPos === "right")
            ? Math.max(0, chrome.blobW * drv.p) : chrome.blobW
        })
        card.height = Qt.binding(function() {
          return (chrome.barPos === "top" || chrome.barPos === "bottom")
            ? Math.max(0, chrome.blobH * drv.p) : chrome.blobH
        })
        card.clip = Qt.binding(function() {
          return !!drv.kp && (card.width < drv.kp.contentWidth - 0.5 || card.height < drv.kp.contentHeight - 0.5)
        })

        // Never let a closing/closed or hover-opened KeyboardPanel swallow
        // clicks across the rest of the screen.
        if (kp.mask) {
          function cardOnly() {
            return drv.kp.yielding || (chrome.openedByHover && chrome.activePanel === drv.kp)
          }
          kp.mask.item = Qt.binding(function() {
            return drv.kp && drv.kp.open && cardOnly() ? drv.card : null
          })
          kp.mask.width = Qt.binding(function() {
            return drv.kp && drv.kp.open && !cardOnly() ? drv.kp.screenW : 0
          })
          kp.mask.height = Qt.binding(function() {
            return drv.kp && drv.kp.open && !cardOnly() ? drv.kp.screenH : 0
          })
        }

        if (holder) {
          holder.opacity = Qt.binding(function() { return drv.fade })
          holder.anchors.leftMargin = Qt.binding(function() {
            var inset = drv.card.contentLeftInset
            return chrome.barPos === "left" ? inset - chrome.blobW * (1 - drv.p) : inset
          })
          holder.anchors.topMargin = Qt.binding(function() {
            var inset = drv.card.contentTopInset
            return chrome.barPos === "top" ? inset - chrome.blobH * (1 - drv.p) : inset
          })
        }
        apply()
      }
    }
  }

  function driverForPanel(kp, card) {
    if (!kp || !card) return null
    var existing = panelDrivers.get(kp)
    if (existing) return existing
    var drv = panelDriverComponent.createObject(chrome, { kp: kp, card: card })
    if (!drv) return null
    drv.install()
    panelDrivers.set(kp, drv)
    return drv
  }

  function isHoverUtilitySlot(slot) {
    if (!slot || !slot.activeItem) return false
    var mod = String(slot.moduleName || "")
    if (hoverExcludedModules[mod]) return false
    return isHoverUtilityOwner(slot.activeItem)
  }

  function isHoverUtilityOwner(owner) {
    if (!owner) return false
    if (typeof owner.open === "function" && typeof owner.close === "function") return true
    if ("popupOpen" in owner && typeof owner.close === "function") return true
    return !!findKeyboardPanel(owner) || !!findPopupCard(owner)
  }

  function openUtilityOwner(owner) {
    if (!owner) return
    if (typeof owner.open === "function") owner.open()
    else if ("popupOpen" in owner) owner.popupOpen = true
    else if (typeof owner.toggle === "function") owner.toggle()
  }

  function slotAtBarPoint(px, py) {
    if (!activeDismissArea || !activePanel || !activePanel.anchorWindow || !activePanel.anchorWindow.contentItem || !bar) return null
    var target = activeDismissArea.pressTargetAt(px, py)
    var slot = ownerForBarTarget(target)
    if (slot) return slot
    var p = activeDismissArea.barPoint(px, py)
    var slots = bar.moduleSlots || []
    for (var i = 0; i < slots.length; i++) {
      var s = slots[i]
      if (!s || !s.visible || !s.activeItem) continue
      if (Util.itemContainsPoint(s, activePanel.anchorWindow.contentItem, p.x, p.y)) return s
    }
    return null
  }

  function ownerForBarTarget(target) {
    if (!target || !bar || !bar.moduleSlots) return null
    var cur = target
    var guard = 0
    while (cur && guard < 12) {
      for (var i = 0; i < bar.moduleSlots.length; i++) {
        var slot = bar.moduleSlots[i]
        if (slot && (slot.activeItem === cur || slot === cur)) return slot
      }
      cur = cur.parent
      guard++
    }
    return null
  }

  function suppressTooltipFor(target) {
    var slot = ownerForBarTarget(target)
    return !!slot && isHoverUtilitySlot(slot)
  }

  function hasFocusedTextInput(item) {
    if (!item) return false
    if (item.activeFocus && ("cursorPosition" in item || "selectByMouse" in item)) return true
    var children = item.children
    if (!children) return false
    for (var i = 0; i < children.length; i++) {
      if (hasFocusedTextInput(children[i])) return true
    }
    return false
  }

  // --------------------------------------------------- Panel Styling & Attachment
  function detachCardHover() {
    if (cardHoverHandler) {
      try { cardHoverHandler.destroy() } catch (e) {}
      cardHoverHandler = null
    }
    cardHovered = false
  }

  function styleAndAttach(owner) {
    detachCardHover()
    activeOwner = owner || null
    activeDismissArea = null

    if (!owner) {
      if (!switchingByHover) {
        openedByHover = false
        pointerOnActiveBarSlot = false
      }
      hoverCloseTimer.stop()
      // The last panel stays attached while the shape slides back into the bar.
      return
    }
    switchingByHover = false

    var kp = findKeyboardPanel(owner)
    if (!kp) {
      var pc = findPopupCard(owner)
      if (pc) {
        try {
          pc.margin = 0
          pc.borderSpec = Border.none()
        } catch (e) {}
      }
      return
    }

    kp.gap = 0
    kp.margin = chrome.frameBezel
    kp.borderSpec = Border.none()

    var card = findPanelCard(kp)
    if (!card) return
    driverForPanel(kp, card)

    // Glide only from a shape that is on screen; a fresh open starts in place.
    var gliding = blobP > 0.05
    blobGlide = gliding
    activeCard = card
    activePanel = kp
    activeDismissArea = findDismissArea(kp, card)
    if (!gliding) Qt.callLater(function() { chrome.blobGlide = true })

    var hh = Qt.createQmlObject("import QtQuick; HoverHandler {}", card, "CaelestiaCardHover")
    if (hh) {
      cardHoverHandler = hh
      cardHovered = hh.hovered
    }
  }

  onFrameBezelChanged: {
    if (activePanel) {
      try { activePanel.margin = chrome.frameBezel } catch (e) {}
    }
  }

  Connections {
    target: chrome.bar
    function onActivePopoutChanged() {
      var next = chrome.bar ? chrome.bar.activePopout : null
      // Re-attach cleanly after popout updates
      chrome.styleAndAttach(next)
      if (next) {
        // Retry once next frame in case KeyboardPanel's contentItem wasn't ready yet
        Qt.callLater(function() {
          if (chrome.bar && chrome.bar.activePopout === next && chrome.activePanel !== chrome.findKeyboardPanel(next)) {
            chrome.styleAndAttach(next)
          }
        })
      }
    }
  }

  Connections {
    target: chrome.cardHoverHandler
    function onHoveredChanged() {
      chrome.cardHovered = !!(chrome.cardHoverHandler && chrome.cardHoverHandler.hovered)
      if (chrome.cardHovered) {
        hoverCloseTimer.stop()
      } else if (chrome.openedByHover && !chrome.pointerOnActiveBarSlot) {
        hoverCloseTimer.restart()
      }
    }
  }

  Connections {
    target: chrome.activeDismissArea
    function onEntered() {
      if (!chrome.activeDismissArea || !chrome.bar || !chrome.bar.activePopout) return
      var mx = chrome.activeDismissArea.mouseX
      var my = chrome.activeDismissArea.mouseY
      var inBar = typeof chrome.activeDismissArea.inBarRegion === "function"
        ? chrome.activeDismissArea.inBarRegion(mx, my)
        : chrome.activeDismissArea.hoveringBar
      if (inBar) {
        var slot = chrome.slotAtBarPoint(mx, my)
        if (slot && slot.activeItem === chrome.bar.activePopout) {
          chrome.pointerOnActiveBarSlot = true
          hoverCloseTimer.stop()
        }
      }
    }
    function onPositionChanged(mouse) {
      if (!chrome.activeDismissArea || !chrome.bar || !chrome.bar.activePopout) return
      var inBar = typeof chrome.activeDismissArea.inBarRegion === "function"
        ? chrome.activeDismissArea.inBarRegion(mouse.x, mouse.y)
        : chrome.activeDismissArea.hoveringBar
      if (inBar) {
        var slot = chrome.slotAtBarPoint(mouse.x, mouse.y)
        if (slot && slot.activeItem === chrome.bar.activePopout) {
          chrome.pointerOnActiveBarSlot = true
          hoverCloseTimer.stop()
        } else if (slot && slot.activeItem && chrome.isHoverUtilitySlot(slot)) {
          chrome.pointerOnActiveBarSlot = true
          hoverCloseTimer.stop()
          chrome.switchingByHover = true
          chrome.openedByHover = true
          if (typeof chrome.bar.clearTooltip === "function") chrome.bar.clearTooltip()
          chrome.openUtilityOwner(slot.activeItem)
          chrome.switchingByHover = false
        } else {
          chrome.pointerOnActiveBarSlot = false
          if (chrome.openedByHover && !chrome.cardHovered && !hoverCloseTimer.running) {
            hoverCloseTimer.restart()
          }
        }
      } else {
        chrome.pointerOnActiveBarSlot = false
        if (chrome.openedByHover && !chrome.cardHovered && !hoverCloseTimer.running) {
          hoverCloseTimer.restart()
        }
      }
    }
    function onExited() {
      Qt.callLater(function() {
        chrome.pointerOnActiveBarSlot = false
        if (chrome.openedByHover && chrome.bar && chrome.bar.activePopout
            && !chrome.cardHovered) {
          if (!hoverCloseTimer.running) hoverCloseTimer.restart()
        }
      })
    }
  }

  // --------------------------------------------------- Bar Slot Hover Hooks
  function onSlotHoverChanged(slot, hovered) {
    if (!slot || !bar || bar.barDragActive) return
    if (hovered) {
      if (!isHoverUtilitySlot(slot)) {
        pointerOnActiveBarSlot = false
        hoverOpenTimer.stop()
        pendingHoverOwner = null
        pendingHoverSlot = null
        if (openedByHover && bar.activePopout && !cardHovered && !hoverCloseTimer.running) {
          hoverCloseTimer.restart()
        }
        return
      }
      hoverCloseTimer.stop()
      if (bar.activePopout) {
        pointerOnActiveBarSlot = true
        // Already have a popout open: switch immediately when hovering a sibling utility
        if (bar.activePopout !== slot.activeItem) {
          switchingByHover = true
          openedByHover = true
          if (typeof bar.clearTooltip === "function") bar.clearTooltip()
          openUtilityOwner(slot.activeItem)
          switchingByHover = false
        }
        return
      }
      pendingHoverSlot = slot
      pendingHoverOwner = slot.activeItem
      hoverOpenTimer.restart()
    } else {
      if (pendingHoverSlot === slot) {
        hoverOpenTimer.stop()
        pendingHoverOwner = null
        pendingHoverSlot = null
      }
      if (bar.activePopout === slot.activeItem) {
        pointerOnActiveBarSlot = false
        if (openedByHover && !cardHovered) {
          hoverCloseTimer.restart()
        }
      }
    }
  }

  Timer {
    id: hoverOpenTimer
    interval: 110
    repeat: false
    onTriggered: {
      if (!chrome.bar || chrome.bar.barDragActive || chrome.bar.activePopout) return
      var owner = chrome.pendingHoverOwner
      var slot = chrome.pendingHoverSlot
      if (!owner || !slot || !slot.hovered) return
      chrome.openedByHover = true
      chrome.pointerOnActiveBarSlot = true
      if (typeof chrome.bar.clearTooltip === "function") chrome.bar.clearTooltip()
      chrome.openUtilityOwner(owner)
    }
  }

  Timer {
    id: hoverCloseTimer
    interval: 300
    repeat: false
    onTriggered: {
      if (!chrome.openedByHover || !chrome.bar || !chrome.bar.activePopout) return
      var liveCardHover = !!(chrome.cardHoverHandler && chrome.cardHoverHandler.hovered)
      chrome.cardHovered = liveCardHover
      var liveSlotHover = chrome.pointerOnActiveBarSlot
      if (!liveSlotHover && chrome.bar && chrome.bar.moduleSlots) {
        for (var i = 0; i < chrome.bar.moduleSlots.length; i++) {
          var s = chrome.bar.moduleSlots[i]
          if (s && s.activeItem === chrome.bar.activePopout && s.hovered) {
            liveSlotHover = true
            break
          }
        }
      }
      if (liveCardHover || liveSlotHover) return
      if (chrome.hasFocusedTextInput(chrome.activeCard)) {
        hoverCloseTimer.restart()
        return
      }
      var owner = chrome.bar.activePopout
      chrome.openedByHover = false
      chrome.pointerOnActiveBarSlot = false
      if (owner && typeof owner.close === "function") owner.close()
      else if (owner && "popupOpen" in owner) owner.popupOpen = false
    }
  }

  // --------------------------------------------------- Seamless GPU Bevel Chrome
  // Drawn inside the panel's own window: card and outline land in the same
  // frame, where two windows drift a frame apart while moving.
  Component {
    id: bezelComponent

      Item {
        id: chromeWin
        property var drv: null
        anchors.fill: parent
        z: 10

        readonly property bool onThisScreen: !!drv && drv.backed
        readonly property real cw: !onThisScreen ? 0
          : (chrome.barPos === "left" || chrome.barPos === "right") ? Math.max(0, chrome.blobW * chrome.blobP) : chrome.blobW
        readonly property real ch: !onThisScreen ? 0
          : (chrome.barPos === "top" || chrome.barPos === "bottom") ? Math.max(0, chrome.blobH * chrome.blobP) : chrome.blobH
        readonly property real cx: !onThisScreen ? 0
          : chrome.barPos === "right" ? chrome.blobX + chrome.blobW * (1 - chrome.blobP) : chrome.blobX
        readonly property real cy: !onThisScreen ? 0
          : chrome.barPos === "bottom" ? chrome.blobY + chrome.blobH * (1 - chrome.blobP) : chrome.blobY
        readonly property real cop: onThisScreen ? Math.min(1, chrome.blobP * 4) : 0
        readonly property real cardR: Math.min(18, cw / 2, ch / 2)
        readonly property real earR: Math.min(18, cw / 2, ch / 2)
        readonly property real b: chrome.opaqueBridge

        readonly property bool flushTop: cy <= chrome.frameBezel + 2
        readonly property bool flushBottom: (cy + ch) >= height - chrome.frameBezel - 2
        readonly property bool flushLeft: cx <= chrome.frameBezel + 2
        readonly property bool flushRight: (cx + cw) >= width - chrome.frameBezel - 2

        visible: onThisScreen && cop > 0.005 && cw > 0.5 && ch > 0.5

        // ============================================================
        // LEFT BAR: Seamless Concave Bevels & Corner-Flush Support
        // ============================================================
        Shape {
          id: leftShape
          anchors.fill: parent
          visible: chrome.barPos === "left"
          opacity: chromeWin.cop
          antialiasing: true
          preferredRendererType: Shape.CurveRenderer

          readonly property real cx: chromeWin.cx
          readonly property real cy: chromeWin.cy
          readonly property real cw: chromeWin.cw
          readonly property real ch: chromeWin.ch
          readonly property real cardR: chromeWin.cardR
          readonly property real earR: chromeWin.earR
          readonly property real b: chromeWin.b
          readonly property bool fT: chromeWin.flushTop
          readonly property bool fB: chromeWin.flushBottom
          readonly property real eR: Math.max(0.01, earR - 0.5)
          readonly property real bR: cardR + 0.5
          readonly property bool showHair: earR > 0.5

          // 1. Top-Left corner patch + concave ear (when not flush top)
          ShapePath {
            fillRule: ShapePath.WindingFill
            strokeWidth: 0
            strokeColor: "transparent"
            fillColor: !leftShape.fT ? chrome.bezelFill : "transparent"

            startX: leftShape.cx - leftShape.b
            startY: leftShape.cy - leftShape.earR
            PathLine { x: leftShape.cx; y: leftShape.cy - leftShape.earR }
            PathArc {
              x: leftShape.cx + leftShape.earR
              y: leftShape.cy
              radiusX: leftShape.earR
              radiusY: leftShape.earR
              direction: PathArc.Counterclockwise
            }
            PathLine { x: leftShape.cx + leftShape.cardR; y: leftShape.cy }
            PathArc {
              x: leftShape.cx
              y: leftShape.cy + leftShape.cardR
              radiusX: leftShape.cardR
              radiusY: leftShape.cardR
              direction: PathArc.Counterclockwise
            }
            PathLine { x: leftShape.cx - leftShape.b; y: leftShape.cy + leftShape.cardR }
            PathLine { x: leftShape.cx - leftShape.b; y: leftShape.cy - leftShape.earR }
          }

          // 1b. Flush-Top: solid top-left square wedge + top-right concave ear into top bezel
          ShapePath {
            fillRule: ShapePath.WindingFill
            strokeWidth: 0
            strokeColor: "transparent"
            fillColor: leftShape.fT ? chrome.bezelFill : "transparent"

            startX: leftShape.cx - leftShape.b
            startY: leftShape.cy - leftShape.b
            PathLine { x: leftShape.cx + leftShape.cardR; y: leftShape.cy - leftShape.b }
            PathLine { x: leftShape.cx + leftShape.cardR; y: leftShape.cy }
            PathArc {
              x: leftShape.cx
              y: leftShape.cy + leftShape.cardR
              radiusX: leftShape.cardR
              radiusY: leftShape.cardR
              direction: PathArc.Counterclockwise
            }
            PathLine { x: leftShape.cx - leftShape.b; y: leftShape.cy + leftShape.cardR }
            PathLine { x: leftShape.cx - leftShape.b; y: leftShape.cy - leftShape.b }

            PathMove { x: leftShape.cx + leftShape.cw - leftShape.cardR; y: leftShape.cy - leftShape.b }
            PathLine { x: leftShape.cx + leftShape.cw + leftShape.earR; y: leftShape.cy - leftShape.b }
            PathLine { x: leftShape.cx + leftShape.cw + leftShape.earR; y: leftShape.cy }
            PathArc {
              x: leftShape.cx + leftShape.cw
              y: leftShape.cy + leftShape.earR
              radiusX: leftShape.earR
              radiusY: leftShape.earR
              direction: PathArc.Counterclockwise
            }
            PathLine { x: leftShape.cx + leftShape.cw; y: leftShape.cy + leftShape.cardR }
            PathArc {
              x: leftShape.cx + leftShape.cw - leftShape.cardR
              y: leftShape.cy
              radiusX: leftShape.cardR
              radiusY: leftShape.cardR
              direction: PathArc.Counterclockwise
            }
            PathLine { x: leftShape.cx + leftShape.cw - leftShape.cardR; y: leftShape.cy - leftShape.b }
          }

          // 1c. Opaque flush-top seal behind card corners & fractional-scale seam
          ShapePath {
            fillRule: ShapePath.WindingFill
            strokeWidth: 0
            strokeColor: "transparent"
            fillColor: (chrome.isOpaqueBezel && leftShape.fT) ? chrome.bezelFill : "transparent"

            startX: leftShape.cx - leftShape.b
            startY: leftShape.cy - leftShape.b
            PathLine { x: leftShape.cx + leftShape.cw; y: leftShape.cy - leftShape.b }
            PathLine { x: leftShape.cx + leftShape.cw; y: leftShape.cy + leftShape.cardR + 1 }
            PathLine { x: leftShape.cx - leftShape.b; y: leftShape.cy + leftShape.cardR + 1 }
            PathLine { x: leftShape.cx - leftShape.b; y: leftShape.cy - leftShape.b }
          }

          // 2. Bottom-Left corner patch + concave ear (when not flush bottom)
          ShapePath {
            fillRule: ShapePath.WindingFill
            strokeWidth: 0
            strokeColor: "transparent"
            fillColor: !leftShape.fB ? chrome.bezelFill : "transparent"

            startX: leftShape.cx - leftShape.b
            startY: leftShape.cy + leftShape.ch - leftShape.cardR
            PathLine { x: leftShape.cx; y: leftShape.cy + leftShape.ch - leftShape.cardR }
            PathArc {
              x: leftShape.cx + leftShape.cardR
              y: leftShape.cy + leftShape.ch
              radiusX: leftShape.cardR
              radiusY: leftShape.cardR
              direction: PathArc.Counterclockwise
            }
            PathLine { x: leftShape.cx + leftShape.earR; y: leftShape.cy + leftShape.ch }
            PathArc {
              x: leftShape.cx
              y: leftShape.cy + leftShape.ch + leftShape.earR
              radiusX: leftShape.earR
              radiusY: leftShape.earR
              direction: PathArc.Counterclockwise
            }
            PathLine { x: leftShape.cx - leftShape.b; y: leftShape.cy + leftShape.ch + leftShape.earR }
            PathLine { x: leftShape.cx - leftShape.b; y: leftShape.cy + leftShape.ch - leftShape.cardR }
          }

          // 2b. Flush-Bottom: solid bottom-left square wedge + bottom-right concave ear into bottom bezel
          ShapePath {
            fillRule: ShapePath.WindingFill
            strokeWidth: 0
            strokeColor: "transparent"
            fillColor: leftShape.fB ? chrome.bezelFill : "transparent"

            startX: leftShape.cx - leftShape.b
            startY: leftShape.cy + leftShape.ch - leftShape.cardR
            PathLine { x: leftShape.cx; y: leftShape.cy + leftShape.ch - leftShape.cardR }
            PathArc {
              x: leftShape.cx + leftShape.cardR
              y: leftShape.cy + leftShape.ch
              radiusX: leftShape.cardR
              radiusY: leftShape.cardR
              direction: PathArc.Counterclockwise
            }
            PathLine { x: leftShape.cx + leftShape.cardR; y: leftShape.cy + leftShape.ch + leftShape.b }
            PathLine { x: leftShape.cx - leftShape.b; y: leftShape.cy + leftShape.ch + leftShape.b }
            PathLine { x: leftShape.cx - leftShape.b; y: leftShape.cy + leftShape.ch - leftShape.cardR }

            PathMove { x: leftShape.cx + leftShape.cw; y: leftShape.cy + leftShape.ch - leftShape.earR }
            PathArc {
              x: leftShape.cx + leftShape.cw + leftShape.earR
              y: leftShape.cy + leftShape.ch
              radiusX: leftShape.earR
              radiusY: leftShape.earR
              direction: PathArc.Counterclockwise
            }
            PathLine { x: leftShape.cx + leftShape.cw + leftShape.earR; y: leftShape.cy + leftShape.ch + leftShape.b }
            PathLine { x: leftShape.cx + leftShape.cw - leftShape.cardR; y: leftShape.cy + leftShape.ch + leftShape.b }
            PathLine { x: leftShape.cx + leftShape.cw - leftShape.cardR; y: leftShape.cy + leftShape.ch }
            PathArc {
              x: leftShape.cx + leftShape.cw
              y: leftShape.cy + leftShape.ch - leftShape.cardR
              radiusX: leftShape.cardR
              radiusY: leftShape.cardR
              direction: PathArc.Counterclockwise
            }
            PathLine { x: leftShape.cx + leftShape.cw; y: leftShape.cy + leftShape.ch - leftShape.earR }
          }

          // 2c. Opaque flush-bottom seal behind card corners & fractional-scale seam
          ShapePath {
            fillRule: ShapePath.WindingFill
            strokeWidth: 0
            strokeColor: "transparent"
            fillColor: (chrome.isOpaqueBezel && leftShape.fB) ? chrome.bezelFill : "transparent"

            startX: leftShape.cx - leftShape.b
            startY: leftShape.cy + leftShape.ch - leftShape.cardR - 1
            PathLine { x: leftShape.cx + leftShape.cw; y: leftShape.cy + leftShape.ch - leftShape.cardR - 1 }
            PathLine { x: leftShape.cx + leftShape.cw; y: leftShape.cy + leftShape.ch + leftShape.b }
            PathLine { x: leftShape.cx - leftShape.b; y: leftShape.cy + leftShape.ch + leftShape.b }
            PathLine { x: leftShape.cx - leftShape.b; y: leftShape.cy + leftShape.ch - leftShape.cardR - 1 }
          }

          // 3. Hairlines (split per edge state so zero degenerate 0-radius arcs are emitted)
          ShapePath {
            fillColor: "transparent"
            strokeColor: chrome.bezelHairline
            strokeWidth: (leftShape.showHair && !leftShape.fT && !leftShape.fB) ? 2 : 0
            startX: leftShape.cx + 0.5
            startY: leftShape.cy - leftShape.earR
            PathArc { x: leftShape.cx + leftShape.earR; y: leftShape.cy - 0.5; radiusX: leftShape.eR; radiusY: leftShape.eR; direction: PathArc.Counterclockwise }
            PathLine { x: leftShape.cx + leftShape.cw - leftShape.cardR; y: leftShape.cy - 0.5 }
            PathArc { x: leftShape.cx + leftShape.cw + 0.5; y: leftShape.cy + leftShape.cardR; radiusX: leftShape.bR; radiusY: leftShape.bR; direction: PathArc.Clockwise }
            PathLine { x: leftShape.cx + leftShape.cw + 0.5; y: leftShape.cy + leftShape.ch - leftShape.cardR }
            PathArc { x: leftShape.cx + leftShape.cw - leftShape.cardR; y: leftShape.cy + leftShape.ch + 0.5; radiusX: leftShape.bR; radiusY: leftShape.bR; direction: PathArc.Clockwise }
            PathLine { x: leftShape.cx + leftShape.earR; y: leftShape.cy + leftShape.ch + 0.5 }
            PathArc { x: leftShape.cx + 0.5; y: leftShape.cy + leftShape.ch + leftShape.earR; radiusX: leftShape.eR; radiusY: leftShape.eR; direction: PathArc.Counterclockwise }
          }
          ShapePath {
            fillColor: "transparent"
            strokeColor: chrome.bezelHairline
            strokeWidth: (leftShape.showHair && leftShape.fT && !leftShape.fB) ? 2 : 0
            startX: leftShape.cx + leftShape.cw + leftShape.earR
            startY: leftShape.cy + 0.5
            PathArc { x: leftShape.cx + leftShape.cw + 0.5; y: leftShape.cy + leftShape.earR; radiusX: leftShape.eR; radiusY: leftShape.eR; direction: PathArc.Counterclockwise }
            PathLine { x: leftShape.cx + leftShape.cw + 0.5; y: leftShape.cy + leftShape.ch - leftShape.cardR }
            PathArc { x: leftShape.cx + leftShape.cw - leftShape.cardR; y: leftShape.cy + leftShape.ch + 0.5; radiusX: leftShape.bR; radiusY: leftShape.bR; direction: PathArc.Clockwise }
            PathLine { x: leftShape.cx + leftShape.earR; y: leftShape.cy + leftShape.ch + 0.5 }
            PathArc { x: leftShape.cx + 0.5; y: leftShape.cy + leftShape.ch + leftShape.earR; radiusX: leftShape.eR; radiusY: leftShape.eR; direction: PathArc.Counterclockwise }
          }
          ShapePath {
            fillColor: "transparent"
            strokeColor: chrome.bezelHairline
            strokeWidth: (leftShape.showHair && !leftShape.fT && leftShape.fB) ? 2 : 0
            startX: leftShape.cx + 0.5
            startY: leftShape.cy - leftShape.earR
            PathArc { x: leftShape.cx + leftShape.earR; y: leftShape.cy - 0.5; radiusX: leftShape.eR; radiusY: leftShape.eR; direction: PathArc.Counterclockwise }
            PathLine { x: leftShape.cx + leftShape.cw - leftShape.cardR; y: leftShape.cy - 0.5 }
            PathArc { x: leftShape.cx + leftShape.cw + 0.5; y: leftShape.cy + leftShape.cardR; radiusX: leftShape.bR; radiusY: leftShape.bR; direction: PathArc.Clockwise }
            PathLine { x: leftShape.cx + leftShape.cw + 0.5; y: leftShape.cy + leftShape.ch - leftShape.earR }
            PathArc { x: leftShape.cx + leftShape.cw + leftShape.earR; y: leftShape.cy + leftShape.ch - 0.5; radiusX: leftShape.eR; radiusY: leftShape.eR; direction: PathArc.Counterclockwise }
          }
          ShapePath {
            fillColor: "transparent"
            strokeColor: chrome.bezelHairline
            strokeWidth: (leftShape.showHair && leftShape.fT && leftShape.fB) ? 2 : 0
            startX: leftShape.cx + leftShape.cw + leftShape.earR
            startY: leftShape.cy + 0.5
            PathArc { x: leftShape.cx + leftShape.cw + 0.5; y: leftShape.cy + leftShape.earR; radiusX: leftShape.eR; radiusY: leftShape.eR; direction: PathArc.Counterclockwise }
            PathLine { x: leftShape.cx + leftShape.cw + 0.5; y: leftShape.cy + leftShape.ch - leftShape.earR }
            PathArc { x: leftShape.cx + leftShape.cw + leftShape.earR; y: leftShape.cy + leftShape.ch - 0.5; radiusX: leftShape.eR; radiusY: leftShape.eR; direction: PathArc.Counterclockwise }
          }
        }

        // ============================================================
        // RIGHT BAR: Mirror of Left Bar with full corner-flush support
        // ============================================================
        Shape {
          id: rightShape
          anchors.fill: parent
          visible: chrome.barPos === "right"
          opacity: chromeWin.cop
          antialiasing: true
          preferredRendererType: Shape.CurveRenderer

          readonly property real cx: chromeWin.cx
          readonly property real cy: chromeWin.cy
          readonly property real cw: chromeWin.cw
          readonly property real ch: chromeWin.ch
          readonly property real rx: cx + cw
          readonly property real cardR: chromeWin.cardR
          readonly property real earR: chromeWin.earR
          readonly property real b: chromeWin.b
          readonly property bool fT: chromeWin.flushTop
          readonly property bool fB: chromeWin.flushBottom
          readonly property real eR: Math.max(0.01, earR - 0.5)
          readonly property real bR: cardR + 0.5
          readonly property bool showHair: earR > 0.5

          // 1. Top-Right corner patch + concave ear (when not flush top)
          ShapePath {
            fillRule: ShapePath.WindingFill
            strokeWidth: 0
            strokeColor: "transparent"
            fillColor: !rightShape.fT ? chrome.bezelFill : "transparent"

            startX: rightShape.rx + rightShape.b
            startY: rightShape.cy - rightShape.earR
            PathLine { x: rightShape.rx; y: rightShape.cy - rightShape.earR }
            PathArc { x: rightShape.rx - rightShape.earR; y: rightShape.cy; radiusX: rightShape.earR; radiusY: rightShape.earR; direction: PathArc.Clockwise }
            PathLine { x: rightShape.rx - rightShape.cardR; y: rightShape.cy }
            PathArc { x: rightShape.rx; y: rightShape.cy + rightShape.cardR; radiusX: rightShape.cardR; radiusY: rightShape.cardR; direction: PathArc.Clockwise }
            PathLine { x: rightShape.rx + rightShape.b; y: rightShape.cy + rightShape.cardR }
            PathLine { x: rightShape.rx + rightShape.b; y: rightShape.cy - rightShape.earR }
          }

          // 1b. Flush-Top: top-right square wedge + top-left concave ear into top bezel
          ShapePath {
            fillRule: ShapePath.WindingFill
            strokeWidth: 0
            strokeColor: "transparent"
            fillColor: rightShape.fT ? chrome.bezelFill : "transparent"

            startX: rightShape.rx + rightShape.b
            startY: rightShape.cy - rightShape.b
            PathLine { x: rightShape.rx - rightShape.cardR; y: rightShape.cy - rightShape.b }
            PathLine { x: rightShape.rx - rightShape.cardR; y: rightShape.cy }
            PathArc { x: rightShape.rx; y: rightShape.cy + rightShape.cardR; radiusX: rightShape.cardR; radiusY: rightShape.cardR; direction: PathArc.Clockwise }
            PathLine { x: rightShape.rx + rightShape.b; y: rightShape.cy + rightShape.cardR }
            PathLine { x: rightShape.rx + rightShape.b; y: rightShape.cy - rightShape.b }

            PathMove { x: rightShape.cx + rightShape.cardR; y: rightShape.cy - rightShape.b }
            PathLine { x: rightShape.cx - rightShape.earR; y: rightShape.cy - rightShape.b }
            PathLine { x: rightShape.cx - rightShape.earR; y: rightShape.cy }
            PathArc { x: rightShape.cx; y: rightShape.cy + rightShape.earR; radiusX: rightShape.earR; radiusY: rightShape.earR; direction: PathArc.Clockwise }
            PathLine { x: rightShape.cx; y: rightShape.cy + rightShape.cardR }
            PathArc { x: rightShape.cx + rightShape.cardR; y: rightShape.cy; radiusX: rightShape.cardR; radiusY: rightShape.cardR; direction: PathArc.Clockwise }
            PathLine { x: rightShape.cx + rightShape.cardR; y: rightShape.cy - rightShape.b }
          }

          // 1c. Opaque flush-top seal behind card corners & fractional-scale seam
          ShapePath {
            fillRule: ShapePath.WindingFill
            strokeWidth: 0
            strokeColor: "transparent"
            fillColor: (chrome.isOpaqueBezel && rightShape.fT) ? chrome.bezelFill : "transparent"

            startX: rightShape.cx
            startY: rightShape.cy - rightShape.b
            PathLine { x: rightShape.rx + rightShape.b; y: rightShape.cy - rightShape.b }
            PathLine { x: rightShape.rx + rightShape.b; y: rightShape.cy + rightShape.cardR + 1 }
            PathLine { x: rightShape.cx; y: rightShape.cy + rightShape.cardR + 1 }
            PathLine { x: rightShape.cx; y: rightShape.cy - rightShape.b }
          }

          // 2. Bottom-Right corner patch + concave ear (when not flush bottom)
          ShapePath {
            fillRule: ShapePath.WindingFill
            strokeWidth: 0
            strokeColor: "transparent"
            fillColor: !rightShape.fB ? chrome.bezelFill : "transparent"

            startX: rightShape.rx + rightShape.b
            startY: rightShape.cy + rightShape.ch - rightShape.cardR
            PathLine { x: rightShape.rx; y: rightShape.cy + rightShape.ch - rightShape.cardR }
            PathArc { x: rightShape.rx - rightShape.cardR; y: rightShape.cy + rightShape.ch; radiusX: rightShape.cardR; radiusY: rightShape.cardR; direction: PathArc.Clockwise }
            PathLine { x: rightShape.rx - rightShape.earR; y: rightShape.cy + rightShape.ch }
            PathArc { x: rightShape.rx; y: rightShape.cy + rightShape.ch + rightShape.earR; radiusX: rightShape.earR; radiusY: rightShape.earR; direction: PathArc.Clockwise }
            PathLine { x: rightShape.rx + rightShape.b; y: rightShape.cy + rightShape.ch + rightShape.earR }
            PathLine { x: rightShape.rx + rightShape.b; y: rightShape.cy + rightShape.ch - rightShape.cardR }
          }

          // 2b. Flush-Bottom: bottom-right square wedge + bottom-left concave ear into bottom bezel
          ShapePath {
            fillRule: ShapePath.WindingFill
            strokeWidth: 0
            strokeColor: "transparent"
            fillColor: rightShape.fB ? chrome.bezelFill : "transparent"

            startX: rightShape.rx + rightShape.b
            startY: rightShape.cy + rightShape.ch - rightShape.cardR
            PathLine { x: rightShape.rx; y: rightShape.cy + rightShape.ch - rightShape.cardR }
            PathArc { x: rightShape.rx - rightShape.cardR; y: rightShape.cy + rightShape.ch; radiusX: rightShape.cardR; radiusY: rightShape.cardR; direction: PathArc.Clockwise }
            PathLine { x: rightShape.rx - rightShape.cardR; y: rightShape.cy + rightShape.ch + rightShape.b }
            PathLine { x: rightShape.rx + rightShape.b; y: rightShape.cy + rightShape.ch + rightShape.b }
            PathLine { x: rightShape.rx + rightShape.b; y: rightShape.cy + rightShape.ch - rightShape.cardR }

            PathMove { x: rightShape.cx; y: rightShape.cy + rightShape.ch - rightShape.earR }
            PathArc { x: rightShape.cx - rightShape.earR; y: rightShape.cy + rightShape.ch; radiusX: rightShape.earR; radiusY: rightShape.earR; direction: PathArc.Clockwise }
            PathLine { x: rightShape.cx - rightShape.earR; y: rightShape.cy + rightShape.ch + rightShape.b }
            PathLine { x: rightShape.cx + rightShape.cardR; y: rightShape.cy + rightShape.ch + rightShape.b }
            PathLine { x: rightShape.cx + rightShape.cardR; y: rightShape.cy + rightShape.ch }
            PathArc { x: rightShape.cx; y: rightShape.cy + rightShape.ch - rightShape.cardR; radiusX: rightShape.cardR; radiusY: rightShape.cardR; direction: PathArc.Clockwise }
            PathLine { x: rightShape.cx; y: rightShape.cy + rightShape.ch - rightShape.earR }
          }

          // 2c. Opaque flush-bottom seal behind card corners & fractional-scale seam
          ShapePath {
            fillRule: ShapePath.WindingFill
            strokeWidth: 0
            strokeColor: "transparent"
            fillColor: (chrome.isOpaqueBezel && rightShape.fB) ? chrome.bezelFill : "transparent"

            startX: rightShape.cx
            startY: rightShape.cy + rightShape.ch - rightShape.cardR - 1
            PathLine { x: rightShape.rx + rightShape.b; y: rightShape.cy + rightShape.ch - rightShape.cardR - 1 }
            PathLine { x: rightShape.rx + rightShape.b; y: rightShape.cy + rightShape.ch + rightShape.b }
            PathLine { x: rightShape.cx; y: rightShape.cy + rightShape.ch + rightShape.b }
            PathLine { x: rightShape.cx; y: rightShape.cy + rightShape.ch - rightShape.cardR - 1 }
          }

          // 3. Hairlines
          ShapePath {
            fillColor: "transparent"
            strokeColor: chrome.bezelHairline
            strokeWidth: (rightShape.showHair && !rightShape.fT && !rightShape.fB) ? 2 : 0
            startX: rightShape.rx - 0.5
            startY: rightShape.cy - rightShape.earR
            PathArc { x: rightShape.rx - rightShape.earR; y: rightShape.cy - 0.5; radiusX: rightShape.eR; radiusY: rightShape.eR; direction: PathArc.Clockwise }
            PathLine { x: rightShape.cx + rightShape.cardR; y: rightShape.cy - 0.5 }
            PathArc { x: rightShape.cx - 0.5; y: rightShape.cy + rightShape.cardR; radiusX: rightShape.bR; radiusY: rightShape.bR; direction: PathArc.Counterclockwise }
            PathLine { x: rightShape.cx - 0.5; y: rightShape.cy + rightShape.ch - rightShape.cardR }
            PathArc { x: rightShape.cx + rightShape.cardR; y: rightShape.cy + rightShape.ch + 0.5; radiusX: rightShape.bR; radiusY: rightShape.bR; direction: PathArc.Counterclockwise }
            PathLine { x: rightShape.rx - rightShape.earR; y: rightShape.cy + rightShape.ch + 0.5 }
            PathArc { x: rightShape.rx - 0.5; y: rightShape.cy + rightShape.ch + rightShape.earR; radiusX: rightShape.eR; radiusY: rightShape.eR; direction: PathArc.Clockwise }
          }
          ShapePath {
            fillColor: "transparent"
            strokeColor: chrome.bezelHairline
            strokeWidth: (rightShape.showHair && rightShape.fT && !rightShape.fB) ? 2 : 0
            startX: rightShape.cx - rightShape.earR
            startY: rightShape.cy + 0.5
            PathArc { x: rightShape.cx - 0.5; y: rightShape.cy + rightShape.earR; radiusX: rightShape.eR; radiusY: rightShape.eR; direction: PathArc.Clockwise }
            PathLine { x: rightShape.cx - 0.5; y: rightShape.cy + rightShape.ch - rightShape.cardR }
            PathArc { x: rightShape.cx + rightShape.cardR; y: rightShape.cy + rightShape.ch + 0.5; radiusX: rightShape.bR; radiusY: rightShape.bR; direction: PathArc.Counterclockwise }
            PathLine { x: rightShape.rx - rightShape.earR; y: rightShape.cy + rightShape.ch + 0.5 }
            PathArc { x: rightShape.rx - 0.5; y: rightShape.cy + rightShape.ch + rightShape.earR; radiusX: rightShape.eR; radiusY: rightShape.eR; direction: PathArc.Clockwise }
          }
          ShapePath {
            fillColor: "transparent"
            strokeColor: chrome.bezelHairline
            strokeWidth: (rightShape.showHair && !rightShape.fT && rightShape.fB) ? 2 : 0
            startX: rightShape.rx - 0.5
            startY: rightShape.cy - rightShape.earR
            PathArc { x: rightShape.rx - rightShape.earR; y: rightShape.cy - 0.5; radiusX: rightShape.eR; radiusY: rightShape.eR; direction: PathArc.Clockwise }
            PathLine { x: rightShape.cx + rightShape.cardR; y: rightShape.cy - 0.5 }
            PathArc { x: rightShape.cx - 0.5; y: rightShape.cy + rightShape.cardR; radiusX: rightShape.bR; radiusY: rightShape.bR; direction: PathArc.Counterclockwise }
            PathLine { x: rightShape.cx - 0.5; y: rightShape.cy + rightShape.ch - rightShape.earR }
            PathArc { x: rightShape.cx - rightShape.earR; y: rightShape.cy + rightShape.ch - 0.5; radiusX: rightShape.eR; radiusY: rightShape.eR; direction: PathArc.Clockwise }
          }
          ShapePath {
            fillColor: "transparent"
            strokeColor: chrome.bezelHairline
            strokeWidth: (rightShape.showHair && rightShape.fT && rightShape.fB) ? 2 : 0
            startX: rightShape.cx - rightShape.earR
            startY: rightShape.cy + 0.5
            PathArc { x: rightShape.cx - 0.5; y: rightShape.cy + rightShape.earR; radiusX: rightShape.eR; radiusY: rightShape.eR; direction: PathArc.Clockwise }
            PathLine { x: rightShape.cx - 0.5; y: rightShape.cy + rightShape.ch - rightShape.earR }
            PathArc { x: rightShape.cx - rightShape.earR; y: rightShape.cy + rightShape.ch - 0.5; radiusX: rightShape.eR; radiusY: rightShape.eR; direction: PathArc.Clockwise }
          }
        }

        // ============================================================
        // TOP BAR: Seamless Top-Edge Concave Bevels & Corner-Flush
        // ============================================================
        Shape {
          id: topShape
          anchors.fill: parent
          visible: chrome.barPos === "top"
          opacity: chromeWin.cop
          antialiasing: true
          preferredRendererType: Shape.CurveRenderer

          readonly property real cx: chromeWin.cx
          readonly property real cy: chromeWin.cy
          readonly property real cw: chromeWin.cw
          readonly property real ch: chromeWin.ch
          readonly property real cardR: chromeWin.cardR
          readonly property real earR: chromeWin.earR
          readonly property real b: chromeWin.b
          readonly property bool fL: chromeWin.flushLeft
          readonly property bool fR: chromeWin.flushRight
          readonly property real eR: Math.max(0.01, earR - 0.5)
          readonly property real bR: cardR + 0.5
          readonly property bool showHair: earR > 0.5

          // Top-left concave ear (when not flush left)
          ShapePath {
            fillRule: ShapePath.WindingFill
            strokeWidth: 0
            strokeColor: "transparent"
            fillColor: !topShape.fL ? chrome.bezelFill : "transparent"

            startX: topShape.cx - topShape.earR
            startY: topShape.cy - topShape.b
            PathLine { x: topShape.cx - topShape.earR; y: topShape.cy }
            PathArc { x: topShape.cx; y: topShape.cy + topShape.earR; radiusX: topShape.earR; radiusY: topShape.earR; direction: PathArc.Clockwise }
            PathLine { x: topShape.cx; y: topShape.cy + topShape.cardR }
            PathArc { x: topShape.cx + topShape.cardR; y: topShape.cy; radiusX: topShape.cardR; radiusY: topShape.cardR; direction: PathArc.Clockwise }
            PathLine { x: topShape.cx + topShape.cardR; y: topShape.cy - topShape.b }
            PathLine { x: topShape.cx - topShape.earR; y: topShape.cy - topShape.b }
          }

          // Flush-Left: top-left square wedge + bottom-left concave ear into left bezel
          ShapePath {
            fillRule: ShapePath.WindingFill
            strokeWidth: 0
            strokeColor: "transparent"
            fillColor: topShape.fL ? chrome.bezelFill : "transparent"

            startX: topShape.cx - topShape.b
            startY: topShape.cy - topShape.b
            PathLine { x: topShape.cx + topShape.cardR; y: topShape.cy - topShape.b }
            PathLine { x: topShape.cx + topShape.cardR; y: topShape.cy }
            PathArc { x: topShape.cx; y: topShape.cy + topShape.cardR; radiusX: topShape.cardR; radiusY: topShape.cardR; direction: PathArc.Counterclockwise }
            PathLine { x: topShape.cx - topShape.b; y: topShape.cy + topShape.cardR }
            PathLine { x: topShape.cx - topShape.b; y: topShape.cy - topShape.b }

            PathMove { x: topShape.cx - topShape.b; y: topShape.cy + topShape.ch - topShape.cardR }
            PathLine { x: topShape.cx; y: topShape.cy + topShape.ch - topShape.cardR }
            PathArc { x: topShape.cx + topShape.cardR; y: topShape.cy + topShape.ch; radiusX: topShape.cardR; radiusY: topShape.cardR; direction: PathArc.Counterclockwise }
            PathLine { x: topShape.cx + topShape.earR; y: topShape.cy + topShape.ch }
            PathArc { x: topShape.cx; y: topShape.cy + topShape.ch + topShape.earR; radiusX: topShape.earR; radiusY: topShape.earR; direction: PathArc.Counterclockwise }
            PathLine { x: topShape.cx - topShape.b; y: topShape.cy + topShape.ch + topShape.earR }
            PathLine { x: topShape.cx - topShape.b; y: topShape.cy + topShape.ch - topShape.cardR }
          }

          // Flush-Left opaque seal behind card corners & fractional-scale seam
          ShapePath {
            fillRule: ShapePath.WindingFill
            strokeWidth: 0
            strokeColor: "transparent"
            fillColor: (chrome.isOpaqueBezel && topShape.fL) ? chrome.bezelFill : "transparent"

            startX: topShape.cx - topShape.b
            startY: topShape.cy - topShape.b
            PathLine { x: topShape.cx + topShape.cardR + 1; y: topShape.cy - topShape.b }
            PathLine { x: topShape.cx + topShape.cardR + 1; y: topShape.cy + topShape.ch }
            PathLine { x: topShape.cx - topShape.b; y: topShape.cy + topShape.ch }
            PathLine { x: topShape.cx - topShape.b; y: topShape.cy - topShape.b }
          }

          // Top-right concave ear (when not flush right)
          ShapePath {
            fillRule: ShapePath.WindingFill
            strokeWidth: 0
            strokeColor: "transparent"
            fillColor: !topShape.fR ? chrome.bezelFill : "transparent"

            startX: topShape.cx + topShape.cw - topShape.cardR
            startY: topShape.cy - topShape.b
            PathLine { x: topShape.cx + topShape.cw + topShape.earR; y: topShape.cy - topShape.b }
            PathLine { x: topShape.cx + topShape.cw + topShape.earR; y: topShape.cy }
            PathArc { x: topShape.cx + topShape.cw; y: topShape.cy + topShape.earR; radiusX: topShape.earR; radiusY: topShape.earR; direction: PathArc.Counterclockwise }
            PathLine { x: topShape.cx + topShape.cw; y: topShape.cy + topShape.cardR }
            PathArc { x: topShape.cx + topShape.cw - topShape.cardR; y: topShape.cy; radiusX: topShape.cardR; radiusY: topShape.cardR; direction: PathArc.Counterclockwise }
            PathLine { x: topShape.cx + topShape.cw - topShape.cardR; y: topShape.cy - topShape.b }
          }

          // Flush-Right: top-right square wedge + bottom-right concave ear into right bezel
          ShapePath {
            fillRule: ShapePath.WindingFill
            strokeWidth: 0
            strokeColor: "transparent"
            fillColor: topShape.fR ? chrome.bezelFill : "transparent"

            startX: topShape.cx + topShape.cw - topShape.cardR
            startY: topShape.cy - topShape.b
            PathLine { x: topShape.cx + topShape.cw + topShape.b; y: topShape.cy - topShape.b }
            PathLine { x: topShape.cx + topShape.cw + topShape.b; y: topShape.cy + topShape.cardR }
            PathLine { x: topShape.cx + topShape.cw; y: topShape.cy + topShape.cardR }
            PathArc { x: topShape.cx + topShape.cw - topShape.cardR; y: topShape.cy; radiusX: topShape.cardR; radiusY: topShape.cardR; direction: PathArc.Counterclockwise }
            PathLine { x: topShape.cx + topShape.cw - topShape.cardR; y: topShape.cy - topShape.b }

            PathMove { x: topShape.cx + topShape.cw + topShape.b; y: topShape.cy + topShape.ch - topShape.cardR }
            PathLine { x: topShape.cx + topShape.cw + topShape.b; y: topShape.cy + topShape.ch + topShape.earR }
            PathLine { x: topShape.cx + topShape.cw; y: topShape.cy + topShape.ch + topShape.earR }
            PathArc { x: topShape.cx + topShape.cw - topShape.earR; y: topShape.cy + topShape.ch; radiusX: topShape.earR; radiusY: topShape.earR; direction: PathArc.Counterclockwise }
            PathLine { x: topShape.cx + topShape.cw - topShape.cardR; y: topShape.cy + topShape.ch }
            PathArc { x: topShape.cx + topShape.cw; y: topShape.cy + topShape.ch - topShape.cardR; radiusX: topShape.cardR; radiusY: topShape.cardR; direction: PathArc.Counterclockwise }
            PathLine { x: topShape.cx + topShape.cw + topShape.b; y: topShape.cy + topShape.ch - topShape.cardR }
          }

          // Flush-Right opaque seal behind card corners & fractional-scale seam
          ShapePath {
            fillRule: ShapePath.WindingFill
            strokeWidth: 0
            strokeColor: "transparent"
            fillColor: (chrome.isOpaqueBezel && topShape.fR) ? chrome.bezelFill : "transparent"

            startX: topShape.cx + topShape.cw - topShape.cardR - 1
            startY: topShape.cy - topShape.b
            PathLine { x: topShape.cx + topShape.cw + topShape.b; y: topShape.cy - topShape.b }
            PathLine { x: topShape.cx + topShape.cw + topShape.b; y: topShape.cy + topShape.ch }
            PathLine { x: topShape.cx + topShape.cw - topShape.cardR - 1; y: topShape.cy + topShape.ch }
            PathLine { x: topShape.cx + topShape.cw - topShape.cardR - 1; y: topShape.cy - topShape.b }
          }

          // Hairlines
          ShapePath {
            fillColor: "transparent"
            strokeColor: chrome.bezelHairline
            strokeWidth: (topShape.showHair && !topShape.fL && !topShape.fR) ? 2 : 0
            startX: topShape.cx - topShape.earR
            startY: topShape.cy + 0.5
            PathArc { x: topShape.cx - 0.5; y: topShape.cy + topShape.earR; radiusX: topShape.eR; radiusY: topShape.eR; direction: PathArc.Clockwise }
            PathLine { x: topShape.cx - 0.5; y: topShape.cy + topShape.ch - topShape.cardR }
            PathArc { x: topShape.cx + topShape.cardR; y: topShape.cy + topShape.ch + 0.5; radiusX: topShape.bR; radiusY: topShape.bR; direction: PathArc.Counterclockwise }
            PathLine { x: topShape.cx + topShape.cw - topShape.cardR; y: topShape.cy + topShape.ch + 0.5 }
            PathArc { x: topShape.cx + topShape.cw + 0.5; y: topShape.cy + topShape.ch - topShape.cardR; radiusX: topShape.bR; radiusY: topShape.bR; direction: PathArc.Counterclockwise }
            PathLine { x: topShape.cx + topShape.cw + 0.5; y: topShape.cy + topShape.earR }
            PathArc { x: topShape.cx + topShape.cw + topShape.earR; y: topShape.cy + 0.5; radiusX: topShape.eR; radiusY: topShape.eR; direction: PathArc.Clockwise }
          }
          ShapePath {
            fillColor: "transparent"
            strokeColor: chrome.bezelHairline
            strokeWidth: (topShape.showHair && topShape.fL && !topShape.fR) ? 2 : 0
            startX: topShape.cx + 0.5
            startY: topShape.cy + topShape.ch + topShape.earR
            PathArc { x: topShape.cx + topShape.earR; y: topShape.cy + topShape.ch + 0.5; radiusX: topShape.eR; radiusY: topShape.eR; direction: PathArc.Clockwise }
            PathLine { x: topShape.cx + topShape.cw - topShape.cardR; y: topShape.cy + topShape.ch + 0.5 }
            PathArc { x: topShape.cx + topShape.cw + 0.5; y: topShape.cy + topShape.ch - topShape.cardR; radiusX: topShape.bR; radiusY: topShape.bR; direction: PathArc.Counterclockwise }
            PathLine { x: topShape.cx + topShape.cw + 0.5; y: topShape.cy + topShape.earR }
            PathArc { x: topShape.cx + topShape.cw + topShape.earR; y: topShape.cy + 0.5; radiusX: topShape.eR; radiusY: topShape.eR; direction: PathArc.Clockwise }
          }
          ShapePath {
            fillColor: "transparent"
            strokeColor: chrome.bezelHairline
            strokeWidth: (topShape.showHair && !topShape.fL && topShape.fR) ? 2 : 0
            startX: topShape.cx - topShape.earR
            startY: topShape.cy + 0.5
            PathArc { x: topShape.cx - 0.5; y: topShape.cy + topShape.earR; radiusX: topShape.eR; radiusY: topShape.eR; direction: PathArc.Clockwise }
            PathLine { x: topShape.cx - 0.5; y: topShape.cy + topShape.ch - topShape.cardR }
            PathArc { x: topShape.cx + topShape.cardR; y: topShape.cy + topShape.ch + 0.5; radiusX: topShape.bR; radiusY: topShape.bR; direction: PathArc.Counterclockwise }
            PathLine { x: topShape.cx + topShape.cw - topShape.earR; y: topShape.cy + topShape.ch + 0.5 }
            PathArc { x: topShape.cx + topShape.cw - 0.5; y: topShape.cy + topShape.ch + topShape.earR; radiusX: topShape.eR; radiusY: topShape.eR; direction: PathArc.Clockwise }
          }
          ShapePath {
            fillColor: "transparent"
            strokeColor: chrome.bezelHairline
            strokeWidth: (topShape.showHair && topShape.fL && topShape.fR) ? 2 : 0
            startX: topShape.cx + 0.5
            startY: topShape.cy + topShape.ch + topShape.earR
            PathArc { x: topShape.cx + topShape.earR; y: topShape.cy + topShape.ch + 0.5; radiusX: topShape.eR; radiusY: topShape.eR; direction: PathArc.Clockwise }
            PathLine { x: topShape.cx + topShape.cw - topShape.earR; y: topShape.cy + topShape.ch + 0.5 }
            PathArc { x: topShape.cx + topShape.cw - 0.5; y: topShape.cy + topShape.ch + topShape.earR; radiusX: topShape.eR; radiusY: topShape.eR; direction: PathArc.Clockwise }
          }
        }

        // ============================================================
        // BOTTOM BAR: Seamless Bottom-Edge Concave Bevels & Corner-Flush
        // ============================================================
        Shape {
          id: bottomShape
          anchors.fill: parent
          visible: chrome.barPos === "bottom"
          opacity: chromeWin.cop
          antialiasing: true
          preferredRendererType: Shape.CurveRenderer

          readonly property real cx: chromeWin.cx
          readonly property real cy: chromeWin.cy
          readonly property real cw: chromeWin.cw
          readonly property real ch: chromeWin.ch
          readonly property real by: cy + ch
          readonly property real cardR: chromeWin.cardR
          readonly property real earR: chromeWin.earR
          readonly property real b: chromeWin.b
          readonly property bool fL: chromeWin.flushLeft
          readonly property bool fR: chromeWin.flushRight
          readonly property real eR: Math.max(0.01, earR - 0.5)
          readonly property real bR: cardR + 0.5
          readonly property bool showHair: earR > 0.5

          // Bottom-left concave ear (when not flush left)
          ShapePath {
            fillRule: ShapePath.WindingFill
            strokeWidth: 0
            strokeColor: "transparent"
            fillColor: !bottomShape.fL ? chrome.bezelFill : "transparent"

            startX: bottomShape.cx - bottomShape.earR
            startY: bottomShape.by + bottomShape.b
            PathLine { x: bottomShape.cx - bottomShape.earR; y: bottomShape.by }
            PathArc { x: bottomShape.cx; y: bottomShape.by - bottomShape.earR; radiusX: bottomShape.earR; radiusY: bottomShape.earR; direction: PathArc.Counterclockwise }
            PathLine { x: bottomShape.cx; y: bottomShape.by - bottomShape.cardR }
            PathArc { x: bottomShape.cx + bottomShape.cardR; y: bottomShape.by; radiusX: bottomShape.cardR; radiusY: bottomShape.cardR; direction: PathArc.Counterclockwise }
            PathLine { x: bottomShape.cx + bottomShape.cardR; y: bottomShape.by + bottomShape.b }
            PathLine { x: bottomShape.cx - bottomShape.earR; y: bottomShape.by + bottomShape.b }
          }

          // Flush-Left: bottom-left square wedge + top-left concave ear into left bezel
          ShapePath {
            fillRule: ShapePath.WindingFill
            strokeWidth: 0
            strokeColor: "transparent"
            fillColor: bottomShape.fL ? chrome.bezelFill : "transparent"

            startX: bottomShape.cx - bottomShape.b
            startY: bottomShape.by + bottomShape.b
            PathLine { x: bottomShape.cx + bottomShape.cardR; y: bottomShape.by + bottomShape.b }
            PathLine { x: bottomShape.cx + bottomShape.cardR; y: bottomShape.by }
            PathArc { x: bottomShape.cx; y: bottomShape.by - bottomShape.cardR; radiusX: bottomShape.cardR; radiusY: bottomShape.cardR; direction: PathArc.Clockwise }
            PathLine { x: bottomShape.cx - bottomShape.b; y: bottomShape.by - bottomShape.cardR }
            PathLine { x: bottomShape.cx - bottomShape.b; y: bottomShape.by + bottomShape.b }

            PathMove { x: bottomShape.cx - bottomShape.b; y: bottomShape.cy - bottomShape.earR }
            PathLine { x: bottomShape.cx; y: bottomShape.cy - bottomShape.earR }
            PathArc { x: bottomShape.cx + bottomShape.earR; y: bottomShape.cy; radiusX: bottomShape.earR; radiusY: bottomShape.earR; direction: PathArc.Counterclockwise }
            PathLine { x: bottomShape.cx + bottomShape.cardR; y: bottomShape.cy }
            PathArc { x: bottomShape.cx; y: bottomShape.cy + bottomShape.cardR; radiusX: bottomShape.cardR; radiusY: bottomShape.cardR; direction: PathArc.Counterclockwise }
            PathLine { x: bottomShape.cx - bottomShape.b; y: bottomShape.cy + bottomShape.cardR }
            PathLine { x: bottomShape.cx - bottomShape.b; y: bottomShape.cy - bottomShape.earR }
          }

          // Flush-Left opaque seal behind card corners & fractional-scale seam
          ShapePath {
            fillRule: ShapePath.WindingFill
            strokeWidth: 0
            strokeColor: "transparent"
            fillColor: (chrome.isOpaqueBezel && bottomShape.fL) ? chrome.bezelFill : "transparent"

            startX: bottomShape.cx - bottomShape.b
            startY: bottomShape.cy
            PathLine { x: bottomShape.cx + bottomShape.cardR + 1; y: bottomShape.cy }
            PathLine { x: bottomShape.cx + bottomShape.cardR + 1; y: bottomShape.by + bottomShape.b }
            PathLine { x: bottomShape.cx - bottomShape.b; y: bottomShape.by + bottomShape.b }
            PathLine { x: bottomShape.cx - bottomShape.b; y: bottomShape.cy }
          }

          // Bottom-right concave ear (when not flush right)
          ShapePath {
            fillRule: ShapePath.WindingFill
            strokeWidth: 0
            strokeColor: "transparent"
            fillColor: !bottomShape.fR ? chrome.bezelFill : "transparent"

            startX: bottomShape.cx + bottomShape.cw - bottomShape.cardR
            startY: bottomShape.by + bottomShape.b
            PathLine { x: bottomShape.cx + bottomShape.cw + bottomShape.earR; y: bottomShape.by + bottomShape.b }
            PathLine { x: bottomShape.cx + bottomShape.cw + bottomShape.earR; y: bottomShape.by }
            PathArc { x: bottomShape.cx + bottomShape.cw; y: bottomShape.by - bottomShape.earR; radiusX: bottomShape.earR; radiusY: bottomShape.earR; direction: PathArc.Clockwise }
            PathLine { x: bottomShape.cx + bottomShape.cw; y: bottomShape.by - bottomShape.cardR }
            PathArc { x: bottomShape.cx + bottomShape.cw - bottomShape.cardR; y: bottomShape.by; radiusX: bottomShape.cardR; radiusY: bottomShape.cardR; direction: PathArc.Clockwise }
            PathLine { x: bottomShape.cx + bottomShape.cw - bottomShape.cardR; y: bottomShape.by + bottomShape.b }
          }

          // Flush-Right: bottom-right square wedge + top-right concave ear into right bezel
          ShapePath {
            fillRule: ShapePath.WindingFill
            strokeWidth: 0
            strokeColor: "transparent"
            fillColor: bottomShape.fR ? chrome.bezelFill : "transparent"

            startX: bottomShape.cx + bottomShape.cw + bottomShape.b
            startY: bottomShape.by + bottomShape.b
            PathLine { x: bottomShape.cx + bottomShape.cw - bottomShape.cardR; y: bottomShape.by + bottomShape.b }
            PathLine { x: bottomShape.cx + bottomShape.cw - bottomShape.cardR; y: bottomShape.by }
            PathArc { x: bottomShape.cx + bottomShape.cw; y: bottomShape.by - bottomShape.cardR; radiusX: bottomShape.cardR; radiusY: bottomShape.cardR; direction: PathArc.Counterclockwise }
            PathLine { x: bottomShape.cx + bottomShape.cw + bottomShape.b; y: bottomShape.by - bottomShape.cardR }
            PathLine { x: bottomShape.cx + bottomShape.cw + bottomShape.b; y: bottomShape.by + bottomShape.b }

            PathMove { x: bottomShape.cx + bottomShape.cw + bottomShape.b; y: bottomShape.cy - bottomShape.earR }
            PathLine { x: bottomShape.cx + bottomShape.cw; y: bottomShape.cy - bottomShape.earR }
            PathArc { x: bottomShape.cx + bottomShape.cw - bottomShape.earR; y: bottomShape.cy; radiusX: bottomShape.earR; radiusY: bottomShape.earR; direction: PathArc.Clockwise }
            PathLine { x: bottomShape.cx + bottomShape.cw - bottomShape.cardR; y: bottomShape.cy }
            PathArc { x: bottomShape.cx + bottomShape.cw; y: bottomShape.cy + bottomShape.cardR; radiusX: bottomShape.cardR; radiusY: bottomShape.cardR; direction: PathArc.Clockwise }
            PathLine { x: bottomShape.cx + bottomShape.cw + bottomShape.b; y: bottomShape.cy + bottomShape.cardR }
            PathLine { x: bottomShape.cx + bottomShape.cw + bottomShape.b; y: bottomShape.cy - bottomShape.earR }
          }

          // Flush-Right opaque seal behind card corners & fractional-scale seam
          ShapePath {
            fillRule: ShapePath.WindingFill
            strokeWidth: 0
            strokeColor: "transparent"
            fillColor: (chrome.isOpaqueBezel && bottomShape.fR) ? chrome.bezelFill : "transparent"

            startX: bottomShape.cx + bottomShape.cw - bottomShape.cardR - 1
            startY: bottomShape.cy
            PathLine { x: bottomShape.cx + bottomShape.cw + bottomShape.b; y: bottomShape.cy }
            PathLine { x: bottomShape.cx + bottomShape.cw + bottomShape.b; y: bottomShape.by + bottomShape.b }
            PathLine { x: bottomShape.cx + bottomShape.cw - bottomShape.cardR - 1; y: bottomShape.by + bottomShape.b }
            PathLine { x: bottomShape.cx + bottomShape.cw - bottomShape.cardR - 1; y: bottomShape.cy }
          }

          // Hairlines
          ShapePath {
            fillColor: "transparent"
            strokeColor: chrome.bezelHairline
            strokeWidth: (bottomShape.showHair && !bottomShape.fL && !bottomShape.fR) ? 2 : 0
            startX: bottomShape.cx - bottomShape.earR
            startY: bottomShape.by - 0.5
            PathArc { x: bottomShape.cx - 0.5; y: bottomShape.by - bottomShape.earR; radiusX: bottomShape.eR; radiusY: bottomShape.eR; direction: PathArc.Counterclockwise }
            PathLine { x: bottomShape.cx - 0.5; y: bottomShape.cy + bottomShape.cardR }
            PathArc { x: bottomShape.cx + bottomShape.cardR; y: bottomShape.cy - 0.5; radiusX: bottomShape.bR; radiusY: bottomShape.bR; direction: PathArc.Clockwise }
            PathLine { x: bottomShape.cx + bottomShape.cw - bottomShape.cardR; y: bottomShape.cy - 0.5 }
            PathArc { x: bottomShape.cx + bottomShape.cw + 0.5; y: bottomShape.cy + bottomShape.cardR; radiusX: bottomShape.bR; radiusY: bottomShape.bR; direction: PathArc.Clockwise }
            PathLine { x: bottomShape.cx + bottomShape.cw + 0.5; y: bottomShape.by - bottomShape.earR }
            PathArc { x: bottomShape.cx + bottomShape.cw + bottomShape.earR; y: bottomShape.by - 0.5; radiusX: bottomShape.eR; radiusY: bottomShape.eR; direction: PathArc.Counterclockwise }
          }
          ShapePath {
            fillColor: "transparent"
            strokeColor: chrome.bezelHairline
            strokeWidth: (bottomShape.showHair && bottomShape.fL && !bottomShape.fR) ? 2 : 0
            startX: bottomShape.cx + 0.5
            startY: bottomShape.cy - bottomShape.earR
            PathArc { x: bottomShape.cx + bottomShape.earR; y: bottomShape.cy - 0.5; radiusX: bottomShape.eR; radiusY: bottomShape.eR; direction: PathArc.Counterclockwise }
            PathLine { x: bottomShape.cx + bottomShape.cw - bottomShape.cardR; y: bottomShape.cy - 0.5 }
            PathArc { x: bottomShape.cx + bottomShape.cw + 0.5; y: bottomShape.cy + bottomShape.cardR; radiusX: bottomShape.bR; radiusY: bottomShape.bR; direction: PathArc.Clockwise }
            PathLine { x: bottomShape.cx + bottomShape.cw + 0.5; y: bottomShape.by - bottomShape.earR }
            PathArc { x: bottomShape.cx + bottomShape.cw + bottomShape.earR; y: bottomShape.by - 0.5; radiusX: bottomShape.eR; radiusY: bottomShape.eR; direction: PathArc.Counterclockwise }
          }
          ShapePath {
            fillColor: "transparent"
            strokeColor: chrome.bezelHairline
            strokeWidth: (bottomShape.showHair && !bottomShape.fL && bottomShape.fR) ? 2 : 0
            startX: bottomShape.cx - bottomShape.earR
            startY: bottomShape.by - 0.5
            PathArc { x: bottomShape.cx - 0.5; y: bottomShape.by - bottomShape.earR; radiusX: bottomShape.eR; radiusY: bottomShape.eR; direction: PathArc.Counterclockwise }
            PathLine { x: bottomShape.cx - 0.5; y: bottomShape.cy + bottomShape.cardR }
            PathArc { x: bottomShape.cx + bottomShape.cardR; y: bottomShape.cy - 0.5; radiusX: bottomShape.bR; radiusY: bottomShape.bR; direction: PathArc.Clockwise }
            PathLine { x: bottomShape.cx + bottomShape.cw - bottomShape.earR; y: bottomShape.cy - 0.5 }
            PathArc { x: bottomShape.cx + bottomShape.cw - 0.5; y: bottomShape.cy - bottomShape.earR; radiusX: bottomShape.eR; radiusY: bottomShape.eR; direction: PathArc.Counterclockwise }
          }
          ShapePath {
            fillColor: "transparent"
            strokeColor: chrome.bezelHairline
            strokeWidth: (bottomShape.showHair && bottomShape.fL && bottomShape.fR) ? 2 : 0
            startX: bottomShape.cx + 0.5
            startY: bottomShape.cy - bottomShape.earR
            PathArc { x: bottomShape.cx + bottomShape.earR; y: bottomShape.cy - 0.5; radiusX: bottomShape.eR; radiusY: bottomShape.eR; direction: PathArc.Counterclockwise }
            PathLine { x: bottomShape.cx + bottomShape.cw - bottomShape.earR; y: bottomShape.cy - 0.5 }
            PathArc { x: bottomShape.cx + bottomShape.cw - 0.5; y: bottomShape.cy - bottomShape.earR; radiusX: bottomShape.eR; radiusY: bottomShape.eR; direction: PathArc.Counterclockwise }
          }
        }
      }
  }
}
