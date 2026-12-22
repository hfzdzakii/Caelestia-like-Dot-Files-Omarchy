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
  property var activeDriver: null
  property var activeDismissArea: null
  property var cardHoverHandler: null
  property bool cardHovered: false

  // Persistent per-KeyboardPanel slide drivers so open, close, mid-flight
  // re-hover, and same/cross-section switches animate seamlessly without blinks.
  readonly property var panelDrivers: new Map()

  // Silky Caelestia motion curves (expressive decelerate in, smooth glide out)
  readonly property var enterCurve: [0.18, 0.90, 0.24, 1.0, 1.0, 1.0]
  readonly property var exitCurve: [0.40, 0.0, 0.20, 1.0, 1.0, 1.0]
  readonly property var morphCurve: [0.22, 0.90, 0.28, 1.0, 1.0, 1.0]
  readonly property int enterDurationMs: 360
  readonly property int exitDurationMs: 280
  readonly property int morphDurationMs: 320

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

  function tunePanelMorph(panel) {
    if (!panel || !panel.data) return
    for (var i = 0; i < panel.data.length; i++) {
      var item = panel.data[i]
      if (!item) continue
      try {
        if ("property" in item && item.property === "morph" && "duration" in item) {
          item.duration = Qt.binding(function() { return Style.duration(chrome.morphDurationMs) })
          if (item.easing) {
            item.easing.type = Easing.Bezier
            item.easing.bezierCurve = chrome.morphCurve
          }
        } else if ("interval" in item && "repeat" in item && item.interval === 250) {
          item.interval = chrome.morphDurationMs + 40
        }
      } catch (e) {}
    }
  }

  Component {
    id: panelSlideDriverComponent

    QtObject {
      id: drv
      property var kp: null
      property var card: null
      property var holder: null

      property real progress: 0.0
      property bool quickHide: false
      property bool closing: false
      property bool bound: false

      readonly property real pGeo: quickHide ? 1.0 : progress
      readonly property real cardOpacity: quickHide
        ? progress
        : (progress <= 0.001 ? 0.0 : Math.min(1.0, progress * 4.0))

      property NumberAnimation slideAnim: NumberAnimation {
        id: drvAnim
        target: drv
        property: "progress"
        duration: Style.duration(chrome.enterDurationMs)
        easing.type: Easing.Bezier
        easing.bezierCurve: chrome.enterCurve
        onFinished: {
          if (drv.kp && !drv.kp.open && drv.progress > 0.001) {
            drv.progress = 0.0
          }
          if (drv.progress <= 0.001) {
            closeGuard.stop()
            drv.quickHide = false
            drv.closing = false
            if (chrome.activeDriver === drv && (!chrome.bar || !chrome.bar.activePopout)) {
              chrome.activePanel = null
              chrome.activeCard = null
              chrome.activeDriver = null
            }
          }
        }
      }

      // Hard safety watchdog: a closed KeyboardPanel must never remain visible
      // or hold progress > 0 if an animation is interrupted or races a switch.
      property Timer closeGuard: Timer {
        id: closeGuard
        interval: Math.max(120, Style.duration(chrome.exitDurationMs) + 140)
        repeat: false
        onTriggered: {
          if (!drv.kp || !drv.kp.open) {
            drvAnim.stop()
            drv.progress = 0.0
            drv.quickHide = false
            drv.closing = false
            if (chrome.activeDriver === drv && (!chrome.bar || !chrome.bar.activePopout)) {
              chrome.activePanel = null
              chrome.activeCard = null
              chrome.activeDriver = null
            }
          }
        }
      }

      property Connections kpConn: Connections {
        target: drv.kp
        function onOpenChanged() {
          if (!drv.kp) return
          if (drv.kp.open) {
            closeGuard.stop()
            drv.closing = false
            drv.quickHide = false
            if (drv.kp.morph < 0.999) {
              drv.snapOpen()
            } else {
              drv.slideIn()
            }
          } else {
            // Stop any in-flight open animation immediately so it can never drive
            // progress toward 1.0 after open has already flipped to false.
            if (drvAnim.running && drvAnim.to > 0.5) {
              drvAnim.stop()
            }
            if (drv.progress > 0.001 || drvAnim.running) {
              closeGuard.restart()
            }
            // Normal close (hover-out, outside click, Esc, toggle) slides out immediately.
            // Switch closes wait one beat for onActivePopoutChanged to decide morph vs slide.
            if (!drv.kp.popoutSwitchClosing) {
              drv.slideOut()
            } else {
              Qt.callLater(function() {
                if (drv.kp && !drv.kp.open && !drv.closing && (drv.progress > 0.001 || drvAnim.running)) {
                  drv.slideOut()
                }
              })
            }
          }
        }
      }

      function ensureHolder() {
        if (!holder && card) holder = chrome.findContentHolder(kp, card)
        return holder
      }

      function installBindings() {
        if (bound || !kp || !card) return
        bound = true
        ensureHolder()
        chrome.tunePanelMorph(kp)

        try {
          card.color = Qt.binding(function() { return chrome.bezelFill })
          card.radius = 18
          // Keep KeyboardPanel's internal Scale locked at 1.0 so only our smooth drawer slide runs.
          card.shown = 1
          card.opacity = Qt.binding(function() { return drv.cardOpacity })
          card.clip = Qt.binding(function() {
            return drv.pGeo < 0.999 || (drv.kp && (drv.kp.morph < 1 || drv.kp.drawnHeight < drv.kp.contentHeight - 0.5))
          })
          card.x = Qt.binding(function() {
            if (!drv.kp) return 0
            var baseX = drv.kp.morphed(drv.kp.morphFrom.x, drv.kp.cardOrigin.x)
            if (chrome.barPos === "right") {
              var baseW = drv.kp.morphed(drv.kp.morphFrom.width, drv.kp.contentWidth)
              return baseX + baseW * (1.0 - drv.pGeo)
            }
            return baseX
          })
          card.y = Qt.binding(function() {
            if (!drv.kp) return 0
            var baseY = drv.kp.morphed(drv.kp.morphFrom.y, drv.kp.cardOrigin.y)
            if (chrome.barPos === "bottom") {
              var baseH = drv.kp.morphed(drv.kp.morphFrom.height, drv.kp.drawnHeight)
              return baseY + baseH * (1.0 - drv.pGeo)
            }
            return baseY
          })
          card.width = Qt.binding(function() {
            if (!drv.kp) return 0
            var baseW = drv.kp.morphed(drv.kp.morphFrom.width, drv.kp.contentWidth)
            return (chrome.barPos === "left" || chrome.barPos === "right")
              ? Math.max(0, baseW * drv.pGeo)
              : baseW
          })
          card.height = Qt.binding(function() {
            if (!drv.kp) return 0
            var baseH = drv.kp.morphed(drv.kp.morphFrom.height, drv.kp.drawnHeight)
            return (chrome.barPos === "top" || chrome.barPos === "bottom")
              ? Math.max(0, baseH * drv.pGeo)
              : baseH
          })
          // Never let a closing/closed or hover-opened KeyboardPanel swallow
          // clicks across the rest of the screen.
          if (kp.mask) {
            kp.mask.item = Qt.binding(function() {
              if (!drv.kp || !drv.kp.open) return null
              if (drv.kp.yielding) return drv.card
              if (chrome.openedByHover && chrome.activePanel === drv.kp) return drv.card
              return null
            })
            kp.mask.width = Qt.binding(function() {
              if (!drv.kp || !drv.kp.open) return 0
              if (drv.kp.yielding) return 0
              if (chrome.openedByHover && chrome.activePanel === drv.kp) return 0
              return drv.kp.screenW
            })
            kp.mask.height = Qt.binding(function() {
              if (!drv.kp || !drv.kp.open) return 0
              if (drv.kp.yielding) return 0
              if (chrome.openedByHover && chrome.activePanel === drv.kp) return 0
              return drv.kp.screenH
            })
          }
        } catch (e) {}

        if (holder) {
          try {
            holder.anchors.leftMargin = Qt.binding(function() {
              if (!drv.kp || !drv.card) return 0
              var inset = drv.card.contentLeftInset
              if (chrome.barPos === "left") {
                var baseW = drv.kp.morphed(drv.kp.morphFrom.width, drv.kp.contentWidth)
                return inset - baseW * (1.0 - drv.pGeo)
              }
              return inset
            })
            holder.anchors.topMargin = Qt.binding(function() {
              if (!drv.kp || !drv.card) return 0
              var inset = drv.card.contentTopInset
              if (chrome.barPos === "top") {
                var baseH = drv.kp.morphed(drv.kp.morphFrom.height, drv.kp.drawnHeight)
                return inset - baseH * (1.0 - drv.pGeo)
              }
              return inset
            })
          } catch (e) {}
        }
      }

      function animateTo(targetVal, ms, curve) {
        drvAnim.stop()
        var dur = Style.duration(ms)
        if (dur <= 0 || Math.abs(drv.progress - targetVal) < 0.0005) {
          drv.progress = targetVal
          if (targetVal <= 0.001) {
            closeGuard.stop()
            drv.quickHide = false
            drv.closing = false
            if (chrome.activeDriver === drv && (!chrome.bar || !chrome.bar.activePopout)) {
              chrome.activePanel = null
              chrome.activeCard = null
              chrome.activeDriver = null
            }
          }
          return
        }
        drvAnim.from = drv.progress
        drvAnim.to = targetVal
        drvAnim.duration = dur
        drvAnim.easing.type = Easing.Bezier
        drvAnim.easing.bezierCurve = curve
        drvAnim.start()
      }

      function snapOpen() {
        if (!drv.kp || !drv.kp.open) {
          slideOut()
          return
        }
        closeGuard.stop()
        drvAnim.stop()
        quickHide = false
        closing = false
        progress = 1.0
      }

      function slideIn() {
        if (!drv.kp || !drv.kp.open) {
          slideOut()
          return
        }
        closeGuard.stop()
        quickHide = false
        closing = false
        animateTo(1.0, chrome.enterDurationMs, chrome.enterCurve)
      }

      function slideOut() {
        if (closing && !quickHide && drvAnim.running && drvAnim.to <= 0.001) return
        quickHide = false
        closing = true
        if (drv.progress > 0.001) closeGuard.restart()
        animateTo(0.0, chrome.exitDurationMs, chrome.exitCurve)
      }

      function hideForMorph() {
        quickHide = true
        closing = true
        if (drv.progress > 0.001) closeGuard.restart()
        animateTo(0.0, 90, [0.25, 0.1, 0.25, 1.0, 1.0, 1.0])
      }
    }
  }

  function driverForPanel(kp, card) {
    if (!kp || !card) return null
    var existing = panelDrivers.get(kp)
    if (existing) {
      if (!existing.holder) existing.ensureHolder()
      return existing
    }
    var drv = panelSlideDriverComponent.createObject(chrome, {
      kp: kp,
      card: card,
      holder: findContentHolder(kp, card)
    })
    if (!drv) return null
    drv.installBindings()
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

  function sweepClosedDrivers(exceptPanel, preferQuickHide) {
    panelDrivers.forEach(function(drv, panel) {
      if (!drv || !panel || panel === exceptPanel) return
      if (!panel.open && (drv.progress > 0.001 || drv.slideAnim.running)) {
        if (preferQuickHide) drv.hideForMorph()
        else drv.slideOut()
      }
    })
  }

  function styleAndAttach(owner) {
    var prevDriver = activeDriver
    var prevPanel = activePanel

    detachCardHover()
    activeOwner = owner || null
    activeDismissArea = null

    if (!owner) {
      if (!switchingByHover) {
        openedByHover = false
        pointerOnActiveBarSlot = false
      }
      hoverCloseTimer.stop()
      sweepClosedDrivers(null, false)
      // Keep activePanel / activeCard / activeDriver attached while sliding out
      // so the concave bevels glide smoothly back into the bar edge without blinking.
      if (prevDriver && prevDriver.progress > 0.001) {
        if (!prevDriver.closing) prevDriver.slideOut()
      } else {
        activePanel = null
        activeCard = null
        activeDriver = null
      }
      return
    }
    switchingByHover = false

    var kp = findKeyboardPanel(owner)
    if (kp) {
      try {
        kp.gap = 0
        kp.margin = chrome.frameBezel
        kp.borderSpec = Border.none()
      } catch (e) {}

      var card = findPanelCard(kp)
      var dismiss = findDismissArea(kp, card)
      var drv = card ? driverForPanel(kp, card) : null
      var isSameSectionMorph = kp.morph < 0.999

      if (prevDriver && prevPanel && prevPanel !== kp) {
        if (isSameSectionMorph) prevDriver.hideForMorph()
        else prevDriver.slideOut()
      }
      sweepClosedDrivers(kp, isSameSectionMorph)

      if (card) {
        if (drv) {
          if (!kp.open) drv.slideOut()
          else if (isSameSectionMorph) drv.snapOpen()
          else drv.slideIn()
        } else {
          try {
            card.color = Qt.binding(function() { return chrome.bezelFill })
            card.radius = 18
          } catch (e) {}
        }
        try {
          var hh = Qt.createQmlObject("import QtQuick; HoverHandler {}", card, "CaelestiaCardHover")
          if (hh) {
            cardHoverHandler = hh
            cardHovered = hh.hovered
          }
        } catch (e) {}
      }
      activePanel = kp
      activeCard = card
      activeDriver = drv
      activeDismissArea = dismiss
      return
    }

    sweepClosedDrivers(null, false)
    if (prevDriver && prevDriver.progress > 0.001) {
      prevDriver.slideOut()
    }
    activePanel = null
    activeCard = null
    activeDriver = null

    var pc = findPopupCard(owner)
    if (pc) {
      try {
        pc.margin = 0
        pc.borderSpec = Border.none()
      } catch (e) {}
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
          if (chrome.bar && chrome.bar.activePopout === next && !chrome.activeCard) {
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
  Variants {
    model: Quickshell.screens

    delegate: Component {
      PanelWindow {
        id: chromeWin
        required property var modelData

        screen: modelData
        color: "transparent"
        surfaceFormat.opaque: false
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.namespace: "caelestia-popout-chrome"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        mask: Region {}

        anchors { top: true; bottom: true; left: true; right: true }

        readonly property var card: chrome.activeCard
        readonly property var panel: chrome.activePanel
        readonly property bool onThisScreen: !!card && !!panel && !!panel.screen && panel.screen.name === modelData.name
        readonly property real cx: onThisScreen ? card.x : 0
        readonly property real cy: onThisScreen ? card.y : 0
        readonly property real cw: onThisScreen ? card.width : 0
        readonly property real ch: onThisScreen ? card.height : 0
        readonly property real cop: onThisScreen ? card.opacity : 0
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
}
