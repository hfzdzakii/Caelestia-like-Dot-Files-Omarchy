import QtQuick
import QtQuick.Effects
import qs.Commons
import qs.Commons as Commons

// Flat carousel of cards for the Deck drawer. The selected card sits in the
// middle at full size, its neighbours are smaller and dimmer, and the strip
// glides when currentIndex changes. Scale, dimming and the accent outline are
// all functions of the card's distance to the animated centre (`pos`), so the
// effect is continuous while moving. Only the cards near the centre exist.
//
// model: array of { id, name, subtitle?, thumb, badge, icon? }
// Enter/keys are the parent's job; this item never takes keyboard focus.
//
// cardContent (optional): replaces the thumbnail/skeleton inside each card with
// a custom Component. Rounded-corner mask, outline, badge, labels, dimming and
// scale still apply to it. Each card creates its own instance with
// Component.createObject() and live bindings (not copies) for exactly these
// five properties, so the component's root item MUST declare all of them:
//   required property var modelData     // the model entry (same as the delegate's)
//   required property int index         // position in the model
//   required property bool isCurrent    // true while this card is the selected one
//   required property real cardWidth    // the strip's cardWidth (unscaled)
//   required property real cardHeight   // the strip's cardHeight (unscaled)
// The instance is anchored to fill the card. Loader is not used because
// Loader cannot satisfy `required property` for a sourceComponent.
// cardAspect only changes the default cardHeight (width / aspect).
Item {
  id: root

  property var model: []
  property int currentIndex: 0
  property bool active: true
  property int cardWidth: Style.space(176)
  property real cardAspect: 16 / 9
  // The 16:9 branch keeps the exact stage-1 rounding.
  property int cardHeight: cardAspect === 16 / 9 ? Math.round(cardWidth * 9 / 16) : Math.round(cardWidth / cardAspect)
  property Component cardContent: null
  // Optional function(item) -> string. Unlike model.subtitle it stays reactive.
  property var subtitleProvider: null

  signal activated(int index)

  focus: false
  activeFocusOnTab: false

  readonly property int count: stripModel.count
  // Animated, fractional position of the strip centre in card units.
  property real pos: 0

  NumberAnimation {
    id: posAnim
    target: root
    property: "pos"
    duration: Style.duration(180)
    easing.type: Easing.OutCubic
  }

  property var itemMap: ({})
  property var currentIds: []
  property int modelRev: 0

  function itemFor(keyId) {
    var _rev = modelRev
    return (keyId !== undefined && itemMap[keyId] !== undefined) ? itemMap[keyId] : null
  }

  function itemKeyOf(item, index) {
    if (item && item.id !== undefined && item.id !== null && String(item.id) !== "")
      return String(item.id)
    return "__idx_" + index
  }

  // Returns index of single removed item if nextIds === prevIds minus 1 item, else -1.
  function findSingleRemoval(prevIds, nextIds) {
    if (prevIds.length !== nextIds.length + 1 || nextIds.length === 0) return -1
    var remIdx = -1
    var i = 0
    var j = 0
    while (i < prevIds.length && j < nextIds.length) {
      if (prevIds[i] === nextIds[j]) {
        i++
        j++
      } else if (remIdx === -1) {
        remIdx = i
        i++
      } else {
        return -1
      }
    }
    if (remIdx === -1) remIdx = prevIds.length - 1
    return remIdx
  }

  function sameIds(a, b) {
    if (a.length !== b.length) return false
    for (var i = 0; i < a.length; i++) if (a[i] !== b[i]) return false
    return true
  }

  function syncModel() {
    var src = root.model
    var n = modelLength()
    var nextIds = []
    var nextMap = {}
    for (var i = 0; i < n; i++) {
      var it = src[i]
      var k = itemKeyOf(it, i)
      nextIds.push(k)
      nextMap[k] = it
    }

    if (sameIds(currentIds, nextIds)) {
      itemMap = nextMap
      modelRev++
      return
    }

    var remIdx = root.active ? findSingleRemoval(currentIds, nextIds) : -1
    if (remIdx !== -1) {
      // Keep removed item's data in itemMap while its remove transition fades out.
      var merged = {}
      for (var ok in itemMap) merged[ok] = itemMap[ok]
      for (var nk in nextMap) merged[nk] = nextMap[nk]
      itemMap = merged
      currentIds = nextIds
      stripModel.remove(remIdx, 1)
      modelRev++
      syncScroll()
      return
    }

    stripModel.clear()
    if (nextIds.length > 0 && root.pos > nextIds.length - 1) {
      posAnim.stop()
      root.pos = clampIndex(root.currentIndex)
    }
    list.contentX = list.originX + root.pos * root.pitch - list.leftMargin
    itemMap = nextMap
    currentIds = nextIds
    var batch = []
    for (var m = 0; m < nextIds.length; m++) {
      batch.push({ keyId: nextIds[m] })
    }
    if (batch.length > 0) stripModel.append(batch)
    modelRev++
    syncScroll()
    Qt.callLater(syncScroll)
  }

  ListModel {
    id: stripModel
  }

  readonly property real sideScale: 0.82
  readonly property real sideDim: 0.72
  readonly property int cardGap: Style.space(14)
  readonly property int centerExtra: Style.space(16)
  readonly property int pitch: Math.round(cardWidth * sideScale) + cardGap
  readonly property int labelGap: Style.space(8)
  readonly property int labelAreaHeight: Math.round(Style.font.body * 1.5 + Style.font.caption * 1.5)
  readonly property int cardRadius: Style.space(12)
  readonly property int blockHeight: cardHeight + labelGap + labelAreaHeight

  implicitWidth: cardWidth * 4
  implicitHeight: blockHeight + Style.space(24)

  // Read straight from the model: `count` may not have re-evaluated yet inside change handlers.
  function modelLength() {
    return model ? (model.length !== undefined ? model.length : (model.count || 0)) : 0
  }
  function clampIndex(i) {
    return Math.max(0, Math.min(Math.max(0, modelLength() - 1), i))
  }
  function next() { currentIndex = clampIndex(currentIndex + 1) }
  function previous() { currentIndex = clampIndex(currentIndex - 1) }
  function first() { currentIndex = 0 }
  function last() { currentIndex = clampIndex(modelLength() - 1) }

  function fileUrl(path) {
    if (!path) return ""
    return "file://" + String(path).split("/").map(encodeURIComponent).join("/")
  }

  function syncScroll() {
    list.contentX = list.originX + root.pos * root.pitch - list.leftMargin
  }

  function setCurrentIndexImmediate(idx) {
    var clamped = clampIndex(idx)
    suppressPosAnim = true
    posAnim.stop()
    currentIndex = clamped
    pos = clamped
    suppressPosAnim = false
    syncScroll()
    Qt.callLater(syncScroll)
  }

  onPosChanged: syncScroll()
  onPitchChanged: syncScroll()
  onWidthChanged: syncScroll()
  onActiveChanged: if (active) { syncScroll(); Qt.callLater(syncScroll) }
  Component.onCompleted: {
    syncModel()
    posAnim.stop()
    pos = clampIndex(currentIndex)
    syncScroll()
  }

  // Not clamped while the model is empty: a parent may assign currentIndex
  // before its model binding has been evaluated.
  onCurrentIndexChanged: {
    if (modelLength() === 0) return
    var c = clampIndex(currentIndex)
    if (c !== currentIndex) {
      currentIndex = c
      return
    }
    if (suppressPosAnim || !active) {
      posAnim.stop()
      pos = c
    } else {
      posAnim.stop()
      posAnim.from = pos
      posAnim.to = c
      posAnim.start()
    }
  }
  // Emptying a populated model resets the selection; an empty->empty change
  // (initial default assignment) leaves it alone.
  property int lastModelLength: 0
  onModelChanged: {
    var n = modelLength()
    if (n === 0) {
      if (lastModelLength > 0) currentIndex = 0
      posAnim.stop()
      pos = 0
    } else {
      var c = clampIndex(currentIndex)
      if (c !== currentIndex) currentIndex = c
    }
    lastModelLength = n
    syncModel()
  }

  property bool suppressPosAnim: false

  property real wheelRemainder: 0
  WheelHandler {
    acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
    onWheel: function(event) {
      var d = Math.abs(event.angleDelta.y) >= Math.abs(event.angleDelta.x) ? event.angleDelta.y : event.angleDelta.x
      if (d === 0) return
      // Wheel up / left goes back, like scrolling a horizontal list.
      if (root.wheelRemainder * d < 0) root.wheelRemainder = 0
      root.wheelRemainder += d
      while (Math.abs(root.wheelRemainder) >= 100) {
        if (root.wheelRemainder > 0) { root.previous(); root.wheelRemainder -= 120 }
        else { root.next(); root.wheelRemainder += 120 }
        if (Math.abs(root.wheelRemainder) < 100) break
      }
      event.accepted = true
    }
  }

  ListView {
    id: list
    anchors.fill: parent
    orientation: ListView.Horizontal
    interactive: false
    clip: true
    focus: false
    activeFocusOnTab: false
    snapMode: ListView.NoSnap
    boundsBehavior: Flickable.StopAtBounds
    leftMargin: Math.max(0, (width - root.pitch) / 2)
    rightMargin: leftMargin
    cacheBuffer: root.pitch * 2
    model: stripModel

    onWidthChanged: root.syncScroll()
    onLeftMarginChanged: root.syncScroll()
    onContentWidthChanged: root.syncScroll()
    onOriginXChanged: root.syncScroll()

    remove: Transition {
      ParallelAnimation {
        PropertyAction { property: "z"; value: -1 }
        NumberAnimation { property: "opacity"; to: 0; duration: Style.duration(120); easing.type: Easing.OutCubic }
        NumberAnimation { property: "scale"; to: 0.88; duration: Style.duration(120); easing.type: Easing.OutCubic }
      }
    }

    displaced: Transition {
      NumberAnimation { properties: "x"; duration: Style.duration(200); easing.type: Easing.OutCubic }
    }

    delegate: Item {
      id: cell

      required property string keyId
      required property int index

      readonly property var modelData: root.itemFor(keyId)
      readonly property real dist: (x - list.contentX - list.leftMargin) / root.pitch
      readonly property real ad: Math.min(1, Math.abs(dist))
      readonly property real closeness: 1 - ad
      readonly property real cardScale: 1 - (1 - root.sideScale) * ad
      readonly property real shift: (dist < 0 ? -1 : 1) * ad * root.centerExtra
      // Room left between the card's outer edge and the strip edge drives the edge fade.
      readonly property real centreX: list.width / 2 + dist * root.pitch + shift
      readonly property real edgeRoom: list.width / 2 - Math.abs(centreX - list.width / 2) - root.cardWidth * root.sideScale / 2
      readonly property real fade: {
        var t = Math.max(0, Math.min(1, (edgeRoom + root.cardWidth * 0.3) / (root.pitch * 0.8)))
        return t * t * (3 - 2 * t)
      }
      readonly property real level: (root.sideDim + (1 - root.sideDim) * closeness) * fade

      readonly property string itemName: modelData && modelData.name ? String(modelData.name) : ""
      readonly property string itemSubtitle: {
        if (!modelData) return ""
        if (root.subtitleProvider) return String(root.subtitleProvider(modelData))
        return modelData.subtitle ? String(modelData.subtitle) : ""
      }
      readonly property string itemBadge: modelData && modelData.badge ? String(modelData.badge) : ""
      readonly property string itemIcon: modelData && modelData.icon ? String(modelData.icon) : ""
      readonly property string thumbPath: modelData && modelData.thumb ? String(modelData.thumb) : ""
      readonly property bool isCurrent: index === root.currentIndex
      property Item slotItem: null

      function buildSlot() {
        if (slotItem) { slotItem.destroy(); slotItem = null }
        if (!root.cardContent) return
        var o = root.cardContent.createObject(slotHost, {
          modelData: Qt.binding(function() { return cell.modelData }),
          index: Qt.binding(function() { return cell.index }),
          isCurrent: Qt.binding(function() { return cell.isCurrent }),
          cardWidth: Qt.binding(function() { return root.cardWidth }),
          cardHeight: Qt.binding(function() { return root.cardHeight })
        })
        if (!o) return
        o.anchors.fill = slotHost
        slotItem = o
      }
      Component.onCompleted: buildSlot()
      Connections {
        target: root
        function onCardContentChanged() { cell.buildSlot() }
      }

      width: root.pitch
      height: list.height
      z: closeness

      Item {
        id: block
        width: root.cardWidth
        height: root.blockHeight
        x: (cell.width - width) / 2 + cell.shift
        y: Math.round((cell.height - height) / 2)
        opacity: cell.level

        Item {
          id: card
          width: root.cardWidth
          height: root.cardHeight
          scale: cell.cardScale

          Item {
            id: maskShape
            anchors.fill: parent
            visible: false
            layer.enabled: true
            layer.smooth: true
            Rectangle { anchors.fill: parent; radius: root.cardRadius; color: "black" }
          }

          Item {
            id: face
            anchors.fill: parent
            layer.enabled: true
            layer.smooth: true
            layer.effect: MultiEffect {
              maskEnabled: true
              maskSource: maskShape
            }

            Rectangle {
              id: skeleton
              anchors.fill: parent
              visible: !cell.slotItem
              color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.09)

              Rectangle {
                id: shimmer
                visible: !cell.slotItem && thumb.status === Image.Loading
                width: parent.width * 0.5
                height: parent.height
                rotation: 0
                gradient: Gradient {
                  orientation: Gradient.Horizontal
                  GradientStop { position: 0.0; color: "transparent" }
                  GradientStop { position: 0.5; color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.10) }
                  GradientStop { position: 1.0; color: "transparent" }
                }
                NumberAnimation on x {
                  running: shimmer.visible && root.visible
                  from: -shimmer.width
                  to: skeleton.width
                  duration: 1100
                  loops: Animation.Infinite
                }
              }

              Text {
                textFormat: Text.PlainText
                anchors.centerIn: parent
                visible: !cell.slotItem && thumb.status !== Image.Ready
                text: cell.itemIcon !== "" ? cell.itemIcon : cell.itemName.charAt(0).toUpperCase()
                font.family: Style.font.family
                font.pixelSize: cell.itemIcon !== "" ? Style.font.display : Style.font.displayLarge
                color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.45)
              }
            }

            Image {
              id: thumb
              anchors.fill: parent
              asynchronous: true
              cache: false
              smooth: true
              fillMode: Image.PreserveAspectCrop
              sourceSize.width: root.cardWidth * 2
              source: root.active && !root.cardContent ? root.fileUrl(cell.thumbPath) : ""
              opacity: status === Image.Ready ? 1 : 0
              Behavior on opacity { NumberAnimation { duration: Style.duration(160) } }
            }

            // Host for the cardContent instance; empty (and free) in the default path.
            Item {
              id: slotHost
              anchors.fill: parent
            }
          }

          // Hairline on every card, accent outline on the selected one.
          Rectangle {
            anchors.fill: parent
            radius: root.cardRadius
            color: "transparent"
            border.width: 1
            border.color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.12)
          }
          Rectangle {
            anchors.fill: parent
            radius: root.cardRadius
            color: "transparent"
            border.width: 2
            border.color: Commons.Color.accent
            opacity: cell.closeness
            visible: opacity > 0.01
          }

          Rectangle {
            id: chip
            visible: cell.itemBadge !== ""
            anchors.top: parent.top
            anchors.right: parent.right
            anchors.margins: Style.space(8)
            height: chipText.implicitHeight + Style.space(4)
            width: Math.max(height, chipText.implicitWidth + Style.space(12))
            radius: height / 2
            color: Commons.Color.accent

            Text {
              id: chipText
              textFormat: Text.PlainText
              anchors.centerIn: parent
              text: cell.itemBadge
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.weight: Font.DemiBold
              color: Commons.Color.background
            }
          }
        }

        // Labels hug the card's scaled bottom edge.
        Text {
          id: nameLabel
          textFormat: Text.PlainText
          width: root.pitch + root.centerExtra - Style.space(6)
          x: (parent.width - width) / 2
          y: card.y + card.height / 2 + card.height * cell.cardScale / 2 + root.labelGap
          horizontalAlignment: Text.AlignHCenter
          elide: Text.ElideRight
          maximumLineCount: 1
          text: cell.itemName
          font.family: Style.font.family
          font.pixelSize: Style.font.body
          font.weight: Font.Medium
          color: Commons.Color.foreground
          opacity: 0.7 + 0.3 * cell.closeness
          scale: 0.86 + 0.14 * cell.closeness
          transformOrigin: Item.Top
        }

        Text {
          textFormat: Text.PlainText
          visible: cell.itemSubtitle !== "" && cell.closeness > 0.02
          // Window titles are long; only the centred card shows one, so it can spread out.
          width: root.subtitleProvider ? Math.max(nameLabel.width, Style.space(320)) : nameLabel.width
          x: (parent.width - width) / 2
          y: nameLabel.y + nameLabel.implicitHeight + Style.space(1)
          horizontalAlignment: Text.AlignHCenter
          elide: Text.ElideRight
          maximumLineCount: 1
          text: cell.itemSubtitle
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
          color: Commons.Color.muted
          opacity: cell.closeness * cell.closeness
        }

        MouseArea {
          // Hit area follows the scaled card so neighbouring cells never overlap.
          width: root.cardWidth * cell.cardScale
          height: card.height * cell.cardScale + root.labelGap + root.labelAreaHeight
          x: (parent.width - width) / 2
          y: card.y + (card.height - card.height * cell.cardScale) / 2
          acceptedButtons: Qt.LeftButton
          cursorShape: Qt.PointingHandCursor
          onClicked: {
            if (cell.index === root.currentIndex) root.activated(cell.index)
            else root.currentIndex = cell.index
          }
        }
      }
    }
  }
}
