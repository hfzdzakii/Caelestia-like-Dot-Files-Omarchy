import QtQuick
import qs.Commons
import qs.Commons as Commons

// Custom minimalist Omarchy battery alert card rendered natively inside the
// Omarchy notification stack. Shares deck positioning, animations, and width
// with standard Toast cards so notifications stack cleanly without overlap.
Item {
  id: card

  property var row: ({})
  property var place: ({ y: 0, scale: 1, opacity: 1, z: 1, front: true, hidden: false })
  property var scene: null
  property real cardWidth: Style.space(380)
  property bool hovered: false
  property bool selected: false
  property real hoverX: -1
  property real hoverY: -1
  property color warningColor: Commons.Color.accent
  property color criticalColor: Commons.Color.urgent
  property var strings: null

  signal dismissed()

  readonly property string tier: String(row.batteryTier || "warning")
  readonly property int batteryLevel: Math.max(0, Math.min(100, Math.round(Number(row.batteryLevel || 0))))
  readonly property bool isCritical: tier === "critical"

  readonly property color accentColor: isCritical ? criticalColor : warningColor
  readonly property color bgColor: Commons.Color.notifications.background
  readonly property color fgColor: Commons.Color.notifications.text
  readonly property color subColor: Util.alpha(fgColor, isCritical ? 0.86 : 0.72)
  readonly property color mutedColor: Util.alpha(fgColor, 0.56)
  readonly property color badgeFgColor: (0.299 * criticalColor.r + 0.587 * criticalColor.g + 0.114 * criticalColor.b) > 0.56 ? "#101315" : "#f8fafc"
  readonly property real cardRadius: Style.cornerRadius
  readonly property real innerRadius: cardRadius > 0 ? Math.max(2, cardRadius - Style.space(2)) : 0
  readonly property string formattedPercent: Commons.I18n.formatNumber(batteryLevel)
  readonly property string batteryGlyph: isCritical ? "\u{f0083}" : "\u{f007b}"

  function tr(key, fallback) {
    return strings ? strings.t(key, fallback) : fallback
  }

  readonly property real localHoverX: hoverX - x
  readonly property real localHoverY: hoverY - y

  function pointerOver(item) {
    if (!hovered) return false
    var origin = item.mapToItem(card, 0, 0)
    return localHoverX >= origin.x && localHoverX <= origin.x + item.width
        && localHoverY >= origin.y && localHoverY <= origin.y + item.height
  }

  readonly property real targetHeight: surface.implicitHeight
  property real drawnHeight: targetHeight

  width: cardWidth
  height: Math.max(1, drawnHeight)

  y: scene ? scene.at(row.key, "y") : 0
  z: place.z
  scale: scene ? scene.at(row.key, "scale") : 1
  opacity: place.hidden ? 0 : (scene ? scene.at(row.key, "opacity") : 1)
  transformOrigin: Item.Top
  enabled: !place.hidden && !place.leaving

  LayoutMirroring.enabled: Commons.I18n.rightToLeft
  LayoutMirroring.childrenInherit: true

  // Horizontal slide-in from the right screen edge on arrival & escalation,
  // and slide-out to the right on dismissal.
  property real slideProgress: 0.0
  readonly property bool leavingCard: place.leaving === true

  onLeavingCardChanged: {
    if (leavingCard) slideProgress = 0.0
    else slideProgress = 1.0
  }

  onTierChanged: {
    if (tier === "critical" && !leavingCard) {
      slideAnim.enabled = false
      slideProgress = 0.0
      slideAnim.enabled = true
      Qt.callLater(function() { if (!card.leavingCard) card.slideProgress = 1.0 })
    }
  }

  Component.onCompleted: {
    Qt.callLater(function() { if (!card.leavingCard) card.slideProgress = 1.0 })
  }

  Behavior on slideProgress {
    id: slideAnim
    NumberAnimation {
      duration: card.leavingCard ? Style.duration(170) : Style.duration(230)
      easing.type: card.leavingCard ? Easing.OutCubic : Easing.Bezier
      easing.bezierCurve: Style.easeOut
    }
  }

  // Subtle breathing pulse for the 10% critical state (off when reduceMotion).
  property real pulseBorderAlpha: 1.0
  property real pulseRingScale: 1.0
  property real pulseRingOpacity: 0.0
  readonly property bool pulseActive: isCritical && !leavingCard && !place.hidden && !Style.reduceMotion

  SequentialAnimation on pulseBorderAlpha {
    running: card.pulseActive
    loops: Animation.Infinite
    NumberAnimation { to: 0.42; duration: 1050; easing.type: Easing.InOutSine }
    NumberAnimation { to: 1.0; duration: 1050; easing.type: Easing.InOutSine }
    onRunningChanged: if (!running) card.pulseBorderAlpha = 1.0
  }

  SequentialAnimation {
    running: card.pulseActive
    loops: Animation.Infinite
    ParallelAnimation {
      NumberAnimation {
        target: card; property: "pulseRingScale"
        from: 1.0; to: 1.24; duration: 1350; easing.type: Easing.OutCubic
      }
      SequentialAnimation {
        NumberAnimation {
          target: card; property: "pulseRingOpacity"
          from: 0.0; to: 0.65; duration: 180; easing.type: Easing.OutCubic
        }
        NumberAnimation {
          target: card; property: "pulseRingOpacity"
          to: 0.0; duration: 1170; easing.type: Easing.OutCubic
        }
      }
    }
    PauseAnimation { duration: 450 }
    onRunningChanged: if (!running) { card.pulseRingScale = 1.0; card.pulseRingOpacity = 0.0 }
  }

  Rectangle {
    id: surface
    width: card.cardWidth
    implicitHeight: contentColumn.implicitHeight + Style.space(24)
    height: card.drawnHeight > 0 ? card.drawnHeight : implicitHeight

    x: (card.LayoutMirroring.enabled ? -1 : 1) * (1.0 - card.slideProgress) * (card.cardWidth + Style.space(24))

    radius: card.cardRadius
    color: card.bgColor
    border.width: card.isCritical ? Math.max(2, Style.space(2)) : Math.max(1, Style.space(1.5))
    border.color: card.isCritical
      ? Util.alpha(card.accentColor, card.pulseBorderAlpha)
      : Util.alpha(card.accentColor, 0.58)
    clip: true

    // Urgent tint wash on the 10% critical card.
    Rectangle {
      anchors.fill: parent
      anchors.margins: surface.border.width
      radius: Math.max(0, surface.radius - surface.border.width)
      visible: card.isCritical
      gradient: Gradient {
        orientation: Gradient.Horizontal
        GradientStop { position: 0.0; color: Util.alpha(card.accentColor, 0.20) }
        GradientStop { position: 0.45; color: Util.alpha(card.accentColor, 0.11) }
        GradientStop { position: 1.0; color: Util.alpha(card.accentColor, 0.05) }
      }
    }

    // Keyboard selection highlight matching Omarchy Toast.
    Rectangle {
      anchors.fill: parent
      anchors.margins: surface.border.width
      radius: Math.max(0, surface.radius - surface.border.width)
      visible: card.selected
      color: Style.hoverFillFor(card.fgColor, Commons.Color.accent)
    }

    // Minimalist vertical left accent stripe.
    Rectangle {
      id: accentStripe
      anchors.left: parent.left
      anchors.top: parent.top
      anchors.bottom: parent.bottom
      anchors.leftMargin: surface.border.width + Style.space(4)
      anchors.topMargin: Style.space(10)
      anchors.bottomMargin: Style.space(10)
      width: card.isCritical ? Style.space(4) : Style.space(3)
      radius: width / 2
      color: card.accentColor
      opacity: card.isCritical ? (0.75 + 0.25 * card.pulseBorderAlpha) : 0.92
    }

    Column {
      id: contentColumn
      anchors.left: accentStripe.right
      anchors.right: parent.right
      anchors.top: parent.top
      anchors.leftMargin: Style.space(11)
      anchors.rightMargin: Style.space(12)
      anchors.topMargin: Style.space(12)
      spacing: Style.space(10)

      Row {
        id: headerRow
        width: parent.width
        spacing: Style.space(11)

        // Signature Omarchy Nerd Font battery glyph badge.
        Item {
          id: iconSlot
          width: card.isCritical ? Style.space(42) : Style.space(38)
          height: width
          anchors.verticalCenter: parent.verticalCenter

          Rectangle {
            anchors.centerIn: parent
            width: parent.width
            height: parent.height
            radius: card.innerRadius
            visible: card.isCritical && card.pulseRingOpacity > 0.01
            scale: card.pulseRingScale
            opacity: card.pulseRingOpacity
            color: "transparent"
            border.width: Math.max(1, Style.space(1.5))
            border.color: card.accentColor
          }

          Rectangle {
            anchors.fill: parent
            radius: card.innerRadius
            color: Util.alpha(card.accentColor, card.isCritical ? 0.22 : 0.14)
            border.width: card.isCritical ? 1 : 0
            border.color: Util.alpha(card.accentColor, 0.45)

            Text {
              anchors.centerIn: parent
              textFormat: Text.PlainText
              text: card.batteryGlyph
              color: card.accentColor
              font.family: Style.font.family
              font.pixelSize: card.isCritical ? (Style.font.iconLarge + Style.space(4)) : (Style.font.iconLarge + Style.space(2))
            }
          }
        }

        Column {
          id: textColumn
          width: headerRow.width - iconSlot.width - closeButton.width - headerRow.spacing * 2
          anchors.verticalCenter: parent.verticalCenter
          spacing: Style.space(3)

          Item {
            width: parent.width
            height: card.isCritical ? criticalPill.implicitHeight : warningTag.implicitHeight

            Text {
              id: warningTag
              visible: !card.isCritical
              anchors.left: parent.left
              anchors.verticalCenter: parent.verticalCenter
              textFormat: Text.PlainText
              text: card.tr("warning.badge", "LOW BATTERY")
              color: card.accentColor
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.weight: Font.Bold
              font.letterSpacing: 0.9
            }

            Rectangle {
              id: criticalPill
              visible: card.isCritical
              anchors.left: parent.left
              anchors.verticalCenter: parent.verticalCenter
              implicitWidth: pillRow.implicitWidth + Style.space(12)
              implicitHeight: pillRow.implicitHeight + Style.space(4)
              radius: card.cardRadius > 0 ? Math.max(2, Math.min(card.innerRadius, implicitHeight / 2)) : 0
              color: card.accentColor

              Row {
                id: pillRow
                anchors.centerIn: parent
                spacing: Style.space(5)

                Text {
                  textFormat: Text.PlainText
                  anchors.verticalCenter: parent.verticalCenter
                  text: "\u{f140b}"
                  color: card.badgeFgColor
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                }

                Text {
                  textFormat: Text.PlainText
                  anchors.verticalCenter: parent.verticalCenter
                  text: card.tr("critical.badge", "CRITICAL · %1%").arg(card.formattedPercent)
                  color: card.badgeFgColor
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                  font.weight: Font.Bold
                  font.letterSpacing: 0.8
                }
              }
            }
          }

          Text {
            width: parent.width
            textFormat: Text.PlainText
            text: card.isCritical
              ? card.tr("critical.title", "Battery critically low")
              : card.tr("warning.title", "Battery at %1%").arg(card.formattedPercent)
            color: card.fgColor
            font.family: Style.font.family
            font.pixelSize: Style.font.title
            font.weight: Font.Bold
            elide: Text.ElideRight
          }

          Text {
            width: parent.width
            textFormat: Text.PlainText
            text: card.isCritical
              ? card.tr("critical.body", "Connect power adapter immediately.")
              : card.tr("warning.body", "Plug in your power adapter soon.")
            color: card.subColor
            font.family: Style.font.family
            font.pixelSize: Style.font.bodySmall
            wrapMode: Text.Wrap
            maximumLineCount: 2
            elide: Text.ElideRight
          }
        }

        // Always-visible close (x) button — sole manual dismiss control.
        Rectangle {
          id: closeButton
          width: Style.space(24)
          height: Style.space(24)
          anchors.top: parent.top
          radius: card.innerRadius
          readonly property bool hot: card.pointerOver(closeButton) || closeMouse.containsMouse
          color: closeMouse.pressed
            ? Style.pressedFillFor(card.fgColor, card.accentColor, card.criticalColor)
            : (hot
              ? Style.hoverFillFor(card.fgColor, card.accentColor, card.criticalColor)
              : "transparent")

          Behavior on color {
            ColorAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic }
          }

          Text {
            anchors.centerIn: parent
            textFormat: Text.PlainText
            text: "✕"
            color: closeButton.hot ? card.fgColor : card.mutedColor
            font.family: Style.font.family
            font.pixelSize: Style.font.body
          }

          MouseArea {
            id: closeMouse
            anchors.fill: parent
            anchors.margins: -Style.space(3)
            cursorShape: Qt.PointingHandCursor
            onClicked: card.dismissed()
          }
        }
      }

      // Minimalist battery level meter along the bottom.
      Rectangle {
        width: parent.width
        height: card.isCritical ? Style.space(4) : Style.space(3)
        radius: height / 2
        color: Util.alpha(card.fgColor, 0.12)
        clip: true

        Rectangle {
          anchors.left: parent.left
          anchors.top: parent.top
          anchors.bottom: parent.bottom
          width: Math.max(
            card.isCritical ? Style.space(10) : Style.space(6),
            Math.round(parent.width * (card.batteryLevel / 100.0))
          )
          radius: parent.radius
          color: card.accentColor
          opacity: card.isCritical ? (0.72 + 0.28 * card.pulseBorderAlpha) : 0.95

          Behavior on width {
            NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic }
          }
        }
      }
    }
  }
}
