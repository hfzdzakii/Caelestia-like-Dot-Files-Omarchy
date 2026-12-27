import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower
import qs.Commons
import qs.Commons as Commons
import qs.Ui

import "NotifModel.js" as NotifModel

Panel {
  id: root
  moduleName: "caelestia.notif-center"
  ipcTarget: "caelestia.notif-center"

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  readonly property string stateDir: Quickshell.env("HOME") + "/.local/state/omarchy/notifications"
  readonly property string historyPath: stateDir + "/history.json"
  readonly property string quietPath: stateDir + "/quiet.json"

  property bool dndActive: false
  property var historyEntries: []
  property var collapsedGroups: ({})
  property double nowMs: Date.now()
  property bool clearAllPending: false
  property var pendingMutation: null

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  // ----------------------------------------------------------------- Theme
  // Derived from Commons.Color.popups so inner tonal cards match the native
  // Omarchy KeyboardPanel surface seamlessly in both dark and light themes.
  readonly property color popupBg: Commons.Color.popups.background
  readonly property bool isLightTheme: (0.2126 * popupBg.r + 0.7152 * popupBg.g + 0.0722 * popupBg.b) > 0.5
  readonly property color fgPrimary: Commons.Color.popups.text
  readonly property color fgSecondary: Util.alpha(fgPrimary, isLightTheme ? 0.78 : 0.80)
  readonly property color fgMuted: Util.alpha(fgPrimary, isLightTheme ? 0.56 : 0.60)
  readonly property color accent: Commons.Color.accent
  readonly property color urgent: Commons.Color.urgent

  readonly property color cardSurface: root.bar && root.bar.glassy
    ? Util.alpha(accent, 0.10)
    : Qt.tint(popupBg, Util.alpha(accent, isLightTheme ? 0.06 : 0.07))
  readonly property color cardSurfaceHigh: root.bar && root.bar.glassy
    ? Util.alpha(accent, 0.18)
    : Qt.tint(popupBg, Util.alpha(accent, isLightTheme ? 0.12 : 0.13))
  readonly property color accentSoft: Util.alpha(accent, isLightTheme ? 0.18 : 0.17)
  readonly property color accentSoftHover: Util.alpha(accent, isLightTheme ? 0.28 : 0.26)
  readonly property color urgentSoft: Util.alpha(urgent, isLightTheme ? 0.16 : 0.19)
  readonly property color outlineSubtle: Util.alpha(fgPrimary, isLightTheme ? 0.12 : 0.10)
  readonly property color onAccent: {
    var a = Commons.Color.accent
    var lum = 0.2126 * a.r + 0.7152 * a.g + 0.0722 * a.b
    return lum > 0.48 ? "#14100d" : "#f8f4f0"
  }
  readonly property color onUrgent: {
    var u = Commons.Color.urgent
    var lum = 0.299 * u.r + 0.587 * u.g + 0.114 * u.b
    return lum > 0.56 ? "#101315" : "#f8fafc"
  }

  readonly property int cardRadius: Math.max(10, Style.cornerRadius)
  readonly property int pillRadius: Math.max(8, Style.cornerRadius - 2)
  readonly property var activeLocale: Qt.locale(Commons.I18n.formatLocale)

  // ------------------------------------------------ Battery Alert Awareness
  // Mirrors muham.battery's 20% / 10% discharging thresholds reactively
  // without interfering with muham.notifications's live alert toast.
  readonly property var batteryDevice: UPower.displayDevice
  readonly property int batteryLevel: batteryDevice && batteryDevice.isPresent
    ? Math.max(0, Math.min(100, Math.round(Number(batteryDevice.percentage || 0) * 100)))
    : -1
  readonly property bool batteryDischarging: !!(batteryDevice && batteryDevice.isPresent
    && UPower.onBattery && batteryDevice.state === UPowerDeviceState.Discharging)
  readonly property bool batteryCritical: batteryDischarging && batteryLevel >= 0 && batteryLevel <= 10
  readonly property bool batteryWarning: batteryDischarging && batteryLevel > 10 && batteryLevel <= 20
  readonly property bool batteryAlertActive: batteryCritical || batteryWarning
  readonly property color batteryAccent: batteryCritical ? root.urgent : root.accent
  readonly property string batteryPercentText: Commons.I18n.formatNumber(Math.max(0, batteryLevel))

  readonly property int totalCount: historyEntries.length
  readonly property bool showBadge: batteryAlertActive || (!dndActive && totalCount > 0)
  readonly property color badgeColor: batteryCritical ? Commons.Color.urgent : Commons.Color.accent

  // ------------------------------------------------ Grouped History Model
  readonly property var groupLabels: ({
    system: strings.t("group.system"),
    omarchy: strings.t("group.omarchy"),
    sleepGuard: strings.t("group.sleepGuard"),
    screenshots: strings.t("group.screenshots")
  })
  // Only group & flatten history while the panel is open so background
  // notification updates do zero layout work while the bar drawer is closed.
  readonly property var groupedEntries: root.opened ? NotifModel.buildGroups(historyEntries, groupLabels) : []
  readonly property var flatRows: root.opened ? NotifModel.flattenGroups(groupedEntries, collapsedGroups) : []

  // Estimate visible height from at most the first screenful of rows so
  // KeyboardPanel sizes instantly without forcing ListView to instantiate
  // off-screen delegates.
  function estimateRowsHeight(rows, cap) {
    if (!rows || rows.length === 0) return 0
    var gap = Style.space(5)
    var total = 0
    for (var i = 0; i < rows.length && total < cap; i++) {
      var r = rows[i]
      if (i > 0) total += gap
      if (r && r.rowType === "group") {
        total += Style.space(32) + (r.isFirst ? 0 : Style.space(6))
      } else {
        var hasBody = r && String(r.body || "") !== ""
        total += hasBody ? Style.space(74) : Style.space(54)
      }
    }
    return Math.min(cap, total)
  }

  // ------------------------------------------------------------- Lifecycle
  onOpenedChanged: {
    if (opened) {
      root.nowMs = Date.now()
      historyFile.reload()
      quietFile.reload()
    }
  }

  // --------------------------------------------------------------- Actions
  function toggleDnd() {
    root.dndActive = !root.dndActive
    Util.execArgv(["omarchy-shell", "notifications", "toggleDnd"])
  }

  function toggleGroup(groupId) {
    var next = {}
    for (var k in collapsedGroups) next[k] = collapsedGroups[k]
    next[groupId] = !next[groupId]
    collapsedGroups = next
  }

  function removeKeys(keys) {
    var clean = NotifModel.validKeys(keys)
    if (clean.length === 0) return
    var dropMap = Object.create(null)
    for (var i = 0; i < clean.length; i++) dropMap[clean[i]] = true
    historyEntries = historyEntries.filter(function(entry) { return !dropMap[entry.key] })
    enqueueHistoryMutation("drop", clean)
  }

  function removeGroup(groupId, keys) {
    var clean = NotifModel.validKeys(keys)
    if (clean.length === 0 && groupId) {
      for (var i = 0; i < groupedEntries.length; i++) {
        if (groupedEntries[i].id === groupId) {
          clean = NotifModel.validKeys(groupedEntries[i].keys)
          break
        }
      }
    }
    if (clean.length === 0) return
    if (groupId && collapsedGroups[groupId]) {
      var next = {}
      for (var k in collapsedGroups) {
        if (k !== groupId) next[k] = collapsedGroups[k]
      }
      collapsedGroups = next
    }
    removeKeys(clean)
  }

  function clearAll() {
    clearAllPending = true
    historyEntries = []
    collapsedGroups = ({})
    enqueueHistoryMutation("clear", [])
  }

  function enqueueHistoryMutation(mode, keys) {
    if (mutateHistoryProc.running) {
      if (mode === "clear") {
        pendingMutation = { mode: "clear", keys: [] }
      } else if (pendingMutation && pendingMutation.mode === "clear") {
        return
      } else {
        var merged = pendingMutation ? pendingMutation.keys.concat(keys) : keys
        pendingMutation = { mode: "drop", keys: NotifModel.validKeys(merged) }
      }
      return
    }
    if (mode === "clear") {
      mutateHistoryProc.command = ["omarchy-shell", "notifications", "clearHistory"]
    } else {
      mutateHistoryProc.command = ["omarchy-shell", "notifications", "removeHistory", JSON.stringify(keys)]
    }
    mutateHistoryProc.running = true
  }

  function formatTimestamp(epochSec) {
    return NotifModel.formatRelativeTime(
      epochSec,
      root.nowMs,
      root.activeLocale,
      strings.t("time.justNow"),
      strings.t("time.minutesAgo"),
      strings.t("time.hoursAgo"),
      function(n) { return Commons.I18n.formatNumber(n) }
    )
  }

  // ------------------------------------------------------- File Watchers
  FileView {
    id: quietFile
    path: root.quietPath
    watchChanges: true
    printErrors: false
    onLoaded: root.dndActive = NotifModel.parseQuiet(text()).dnd
    onLoadFailed: root.dndActive = false
    onFileChanged: reload()
  }

  FileView {
    id: historyFile
    path: root.historyPath
    watchChanges: true
    printErrors: false
    onLoaded: {
      if (root.clearAllPending || mutateHistoryProc.running || root.pendingMutation) return
      root.historyEntries = NotifModel.parseHistory(text())
    }
    onLoadFailed: {
      if (!root.clearAllPending && !mutateHistoryProc.running && !root.pendingMutation) root.historyEntries = []
    }
    onFileChanged: reload()
  }

  Process {
    id: mutateHistoryProc
    onExited: function(exitCode) {
      if (exitCode !== 0) {
        console.warn("caelestia.notif-center: history IPC failed with exit code " + exitCode)
      }
      if (root.pendingMutation) {
        var next = root.pendingMutation
        root.pendingMutation = null
        root.enqueueHistoryMutation(next.mode, next.keys)
        return
      }
      root.clearAllPending = false
      historyFile.reload()
    }
  }

  // Refresh relative timestamps ONLY while the panel is open.
  Timer {
    id: relativeTimeTimer
    interval: 30000
    running: root.opened
    repeat: true
    triggeredOnStart: true
    onTriggered: root.nowMs = Date.now()
  }

  // ----------------------------------------------------------- Bar Button
  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.dndActive ? "󰂛" : "󰂚"
    dimmed: root.dndActive && !root.batteryAlertActive
    active: root.batteryCritical
    activeColor: Commons.Color.urgent
    tooltipText: {
      if (root.opened) return ""
      if (root.batteryCritical) {
        return strings.t("widget.tooltipBatteryCritical").arg(Commons.I18n.formatNumber(root.batteryLevel))
      }
      if (root.batteryWarning) {
        return strings.t("widget.tooltipBatteryWarning").arg(Commons.I18n.formatNumber(root.batteryLevel))
      }
      if (root.dndActive) {
        return strings.t("widget.tooltipDnd")
      }
      if (root.totalCount > 0) {
        return strings.tn("widget.tooltipCount", root.totalCount)
          .arg(Commons.I18n.formatNumber(root.totalCount))
      }
      return strings.t("widget.tooltipEmpty")
    }
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.RightButton) {
        root.toggleDnd()
        return
      }
      root.toggle()
    }
  }

  // Subtle corner indicator dot (accent for unread/warning, urgent for critical).
  Rectangle {
    id: statusDot
    enabled: false
    visible: root.showBadge
    width: root.batteryAlertActive ? Style.space(7) : Style.space(6)
    height: width
    radius: width / 2
    x: Math.round((button.width + Style.bar.iconCanvas) / 2 - width / 2)
    y: Math.round((button.height - Style.bar.iconCanvas) / 2 - width / 2 + 1)
    color: root.badgeColor
    border.width: 1
    border.color: root.bar ? root.bar.background : Commons.Color.background
    scale: visible ? 1 : 0.95
    opacity: visible ? 1 : 0

    Behavior on opacity {
      NumberAnimation { duration: Style.duration(160); easing.type: Easing.OutCubic }
    }
    Behavior on color {
      ColorAnimation { duration: Style.duration(160) }
    }
  }

  // ------------------------------------------------------- Keyboard Panel
  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: panel.loadedContent
    contentWidth: panel.fittedContentWidth(Style.space(380))
    contentHeight: panel.fittedContentHeight(panel.loadedContentHeight, Math.round(Style.space(560)))

    content: PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }

      readonly property real maxOuterHeight: Math.min(
        Math.round(Style.space(560)),
        panel.availableCardHeight > 0 ? panel.availableCardHeight : Math.round(Style.space(560))
      )
      readonly property real maxInnerHeight: Math.max(Style.space(220), maxOuterHeight - panel.verticalContentInset)
      readonly property real chromeHeight: headerBlock.implicitHeight
        + (batteryCard.visible ? (batteryCard.height + Style.space(10)) : 0)
        + Style.space(10)
      readonly property real maxListHeight: Math.max(Style.space(120), maxInnerHeight - chromeHeight)
      readonly property real estimatedListHeight: root.estimateRowsHeight(root.flatRows, maxListHeight)
      readonly property real desiredBodyHeight: root.totalCount === 0
        ? Math.max(Style.space(148), emptyStateCol.implicitHeight + Style.space(24))
        : Math.min(
            maxListHeight,
            Math.max(
              Style.space(76),
              root.flatRows.length <= 8 && notifList.contentHeight > 0
                ? notifList.contentHeight
                : estimatedListHeight
            )
          )

      implicitHeight: Math.round(chromeHeight + desiredBodyHeight)

      // ============================================================
      // HEADER: Title + Count Pill + DND Pill + Clear All
      // ============================================================
      Column {
        id: headerBlock
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        spacing: Style.space(10)

        // Hero Row
        Item {
          width: parent.width
          height: Style.space(28)

          Row {
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(8)

            PlainText {
              anchors.verticalCenter: parent.verticalCenter
              text: root.dndActive ? "󰂛" : "󰂚"
              color: root.dndActive ? root.fgMuted : root.accent
              font.pixelSize: Style.font.iconLarge
            }

            PlainText {
              anchors.verticalCenter: parent.verticalCenter
              text: strings.t("header.title")
              color: root.fgPrimary
              font.pixelSize: Style.font.heading
              font.bold: true
            }

            Rectangle {
              visible: root.totalCount > 0
              anchors.verticalCenter: parent.verticalCenter
              height: Style.space(20)
              width: Math.max(height, countText.implicitWidth + Style.space(12))
              radius: height / 2
              color: root.accentSoft

              PlainText {
                id: countText
                anchors.centerIn: parent
                text: Commons.I18n.formatNumber(root.totalCount)
                color: root.accent
                font.pixelSize: Style.font.caption
                font.bold: true
              }
            }
          }
        }

        // Action Bar Row: DND Toggle Pill + Clear All Pill
        Item {
          width: parent.width
          height: Style.space(30)

          // DND Toggle Pill
          Rectangle {
            id: dndPill
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            height: Style.space(30)
            width: dndRow.implicitWidth + Style.space(22)
            radius: height / 2
            color: root.dndActive
              ? (dndArea.pressed ? Util.alpha(root.accent, 0.85) : root.accent)
              : (dndArea.pressed
                  ? root.accentSoftHover
                  : (dndArea.containsMouse ? root.cardSurfaceHigh : root.cardSurface))
            border.width: 1
            border.color: root.dndActive ? root.accent : root.outlineSubtle

            Behavior on color { ColorAnimation { duration: Style.duration(140) } }

            Row {
              id: dndRow
              anchors.centerIn: parent
              spacing: Style.space(6)

              PlainText {
                anchors.verticalCenter: parent.verticalCenter
                text: root.dndActive ? "󰂛" : "󰂚"
                color: root.dndActive ? root.onAccent : (dndArea.containsMouse ? root.fgPrimary : root.fgSecondary)
                font.pixelSize: Style.font.body
              }

              PlainText {
                anchors.verticalCenter: parent.verticalCenter
                text: root.dndActive ? strings.t("header.dndOn") : strings.t("header.dndOff")
                color: root.dndActive ? root.onAccent : (dndArea.containsMouse ? root.fgPrimary : root.fgSecondary)
                font.pixelSize: Style.font.bodySmall
                font.bold: true
              }
            }

            MouseArea {
              id: dndArea
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: root.toggleDnd()
            }
          }

          // Clear All Button
          Rectangle {
            id: clearAllBtn
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            height: Style.space(30)
            width: clearRow.implicitWidth + Style.space(20)
            radius: height / 2
            enabled: root.totalCount > 0
            opacity: enabled ? 1.0 : 0.42
            color: clearArea.pressed
              ? root.accentSoftHover
              : (clearArea.containsMouse && enabled ? root.cardSurfaceHigh : root.cardSurface)
            border.width: 1
            border.color: root.outlineSubtle

            Behavior on color { ColorAnimation { duration: Style.duration(120) } }
            Behavior on opacity { NumberAnimation { duration: Style.duration(140) } }

            Row {
              id: clearRow
              anchors.centerIn: parent
              spacing: Style.space(5)

              PlainText {
                anchors.verticalCenter: parent.verticalCenter
                text: "󰎟"
                color: clearArea.containsMouse && clearAllBtn.enabled ? root.fgPrimary : root.fgMuted
                font.pixelSize: Style.font.body
              }

              PlainText {
                anchors.verticalCenter: parent.verticalCenter
                text: strings.t("header.clearAll")
                color: clearArea.containsMouse && clearAllBtn.enabled ? root.fgPrimary : root.fgSecondary
                font.pixelSize: Style.font.bodySmall
                font.bold: true
              }
            }

            MouseArea {
              id: clearArea
              anchors.fill: parent
              hoverEnabled: true
              enabled: clearAllBtn.enabled
              cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
              onClicked: root.clearAll()
            }
          }
        }

        // Subtle header divider
        Rectangle {
          width: parent.width
          height: 1
          color: root.outlineSubtle
        }
      }

      // ============================================================
      // PINNED BATTERY ALERT CARD (20% Warning / 10% Critical)
      // ============================================================
      Rectangle {
        id: batteryCard
        visible: root.batteryAlertActive
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: headerBlock.bottom
        anchors.topMargin: visible ? Style.space(10) : 0
        height: visible ? (batCol.implicitHeight + Style.space(22)) : 0
        radius: root.cardRadius
        color: root.cardSurface
        border.width: root.batteryCritical ? 1.5 : 1
        border.color: root.batteryCritical
          ? Util.alpha(root.urgent, 0.72)
          : Util.alpha(root.accent, 0.55)
        clip: true

        Rectangle {
          anchors.fill: parent
          anchors.margins: 1
          radius: Math.max(0, batteryCard.radius - 1)
          visible: root.batteryCritical
          gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0.0; color: Util.alpha(root.urgent, 0.20) }
            GradientStop { position: 0.5; color: Util.alpha(root.urgent, 0.10) }
            GradientStop { position: 1.0; color: Util.alpha(root.urgent, 0.04) }
          }
        }

        Rectangle {
          id: batStripe
          anchors.left: parent.left
          anchors.top: parent.top
          anchors.bottom: parent.bottom
          anchors.leftMargin: Style.space(5)
          anchors.topMargin: Style.space(9)
          anchors.bottomMargin: Style.space(9)
          width: root.batteryCritical ? Style.space(4) : Style.space(3)
          radius: width / 2
          color: root.batteryAccent
        }

        Column {
          id: batCol
          anchors.left: batStripe.right
          anchors.right: parent.right
          anchors.top: parent.top
          anchors.leftMargin: Style.space(10)
          anchors.rightMargin: Style.space(12)
          anchors.topMargin: Style.space(11)
          spacing: Style.space(8)

          Row {
            id: batRow
            width: parent.width
            spacing: Style.space(10)

            Rectangle {
              id: batIconBox
              width: Style.space(36)
              height: Style.space(36)
              radius: width / 2
              anchors.verticalCenter: parent.verticalCenter
              color: Util.alpha(root.batteryAccent, root.batteryCritical ? 0.22 : 0.16)
              border.width: root.batteryCritical ? 1 : 0
              border.color: Util.alpha(root.batteryAccent, 0.45)

              PlainText {
                anchors.centerIn: parent
                text: root.batteryCritical ? "\u{f0083}" : "\u{f007b}"
                color: root.batteryAccent
                font.pixelSize: Style.font.iconLarge
              }
            }

            Column {
              width: batRow.width - batIconBox.width - batRow.spacing
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.space(2)

              Item {
                width: parent.width
                height: root.batteryCritical ? critBadgePill.implicitHeight : warnBadgeLabel.implicitHeight

                PlainText {
                  id: warnBadgeLabel
                  visible: !root.batteryCritical
                  anchors.left: parent.left
                  anchors.verticalCenter: parent.verticalCenter
                  text: strings.t("battery.warningBadge")
                  color: root.batteryAccent
                  font.pixelSize: Style.font.caption
                  font.bold: true
                  font.letterSpacing: 0.8
                }

                Rectangle {
                  id: critBadgePill
                  visible: root.batteryCritical
                  anchors.left: parent.left
                  anchors.verticalCenter: parent.verticalCenter
                  implicitWidth: critBadgeRow.implicitWidth + Style.space(10)
                  implicitHeight: critBadgeRow.implicitHeight + Style.space(4)
                  radius: implicitHeight / 2
                  color: root.urgent

                  Row {
                    id: critBadgeRow
                    anchors.centerIn: parent
                    spacing: Style.space(4)

                    PlainText {
                      anchors.verticalCenter: parent.verticalCenter
                      text: "\u{f140b}"
                      color: root.onUrgent
                      font.pixelSize: Style.font.caption
                    }

                    PlainText {
                      anchors.verticalCenter: parent.verticalCenter
                      text: strings.t("battery.criticalBadge").arg(root.batteryPercentText)
                      color: root.onUrgent
                      font.pixelSize: Style.font.caption
                      font.bold: true
                      font.letterSpacing: 0.7
                    }
                  }
                }
              }

              PlainText {
                width: parent.width
                text: root.batteryCritical
                  ? strings.t("battery.criticalTitle")
                  : strings.t("battery.warningTitle").arg(root.batteryPercentText)
                color: root.fgPrimary
                font.pixelSize: Style.font.subtitle
                font.bold: true
                elide: Text.ElideRight
              }

              PlainText {
                width: parent.width
                text: root.batteryCritical
                  ? strings.t("battery.criticalBody")
                  : strings.t("battery.warningBody")
                color: root.fgSecondary
                font.pixelSize: Style.font.bodySmall
                wrapMode: Text.Wrap
                maximumLineCount: 2
                elide: Text.ElideRight
              }
            }
          }

          Rectangle {
            width: parent.width
            height: root.batteryCritical ? Style.space(4) : Style.space(3)
            radius: height / 2
            color: Util.alpha(root.fgPrimary, 0.12)
            clip: true

            Rectangle {
              anchors.left: parent.left
              anchors.top: parent.top
              anchors.bottom: parent.bottom
              width: Math.max(Style.space(8), Math.round(parent.width * (Math.max(0, root.batteryLevel) / 100.0)))
              radius: parent.radius
              color: root.batteryAccent

              Behavior on width {
                NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic }
              }
            }
          }
        }
      }

      // ============================================================
      // BODY: Scrollable Grouped History List + Empty State
      // ============================================================
      Item {
        id: bodyContainer
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: batteryCard.visible ? batteryCard.bottom : headerBlock.bottom
        anchors.bottom: parent.bottom
        anchors.topMargin: Style.space(10)

        // Virtualized ListView: only instantiates rows currently visible in
        // the viewport (+ a tiny cacheBuffer) instead of building all history
        // notifications at once when the bar icon opens.
        ListView {
          id: notifList
          anchors.fill: parent
          visible: root.totalCount > 0
          clip: true
          spacing: Style.space(5)
          boundsBehavior: Flickable.StopAtBounds
          interactive: contentHeight > height
          cacheBuffer: Math.round(Style.space(80))
          model: root.flatRows

          ScrollBar.vertical: ScrollBar {
            id: vbar
            policy: notifList.contentHeight > notifList.height ? ScrollBar.AsNeeded : ScrollBar.AlwaysOff
            width: Style.space(4)
            contentItem: Rectangle {
              implicitWidth: Style.space(4)
              radius: width / 2
              color: vbar.pressed
                ? Util.alpha(root.accent, 0.7)
                : Util.alpha(root.fgPrimary, 0.24)
            }
          }

          Connections {
            target: root
            function onOpenedChanged() {
              if (root.opened) notifList.positionViewAtBeginning()
            }
          }

          // Only build the single component needed for each row type instead
          // of keeping both a group header and an item card alive per row.
          Component {
            id: groupRowComponent

            Item {
              id: groupShell
              readonly property var rowData: parent ? parent.rowData : ({})
              width: parent ? parent.width : 0
              implicitHeight: groupHeaderCard.height + (rowData && rowData.isFirst ? 0 : Style.space(6))
              height: implicitHeight

              Rectangle {
                id: groupHeaderCard
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                height: Style.space(32)
                radius: root.pillRadius
                color: (groupHeaderArea.containsMouse || groupClearArea.containsMouse)
                  ? root.cardSurfaceHigh
                  : root.cardSurface
                border.width: 1
                border.color: root.outlineSubtle

                Behavior on color { ColorAnimation { duration: Style.duration(120) } }

                MouseArea {
                  id: groupHeaderArea
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.toggleGroup(groupShell.rowData.groupId)
                }

                Row {
                  anchors.left: parent.left
                  anchors.leftMargin: Style.space(10)
                  anchors.right: groupClearBtn.left
                  anchors.rightMargin: Style.space(6)
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: Style.space(7)

                  PlainText {
                    id: chevronGlyph
                    anchors.verticalCenter: parent.verticalCenter
                    text: groupShell.rowData.collapsed
                      ? (Commons.I18n.rightToLeft ? "󰅁" : "󰅂")
                      : "󰅀"
                    color: root.fgMuted
                    font.pixelSize: Style.font.body
                  }

                  PlainText {
                    id: groupGlyph
                    anchors.verticalCenter: parent.verticalCenter
                    text: groupShell.rowData.glyph || "󰂚"
                    color: groupShell.rowData.hasCritical ? root.urgent : root.accent
                    font.pixelSize: Style.font.body
                  }

                  PlainText {
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.min(implicitWidth, Math.max(40, parent.width - chevronGlyph.width - groupGlyph.width - groupCountPill.width - Style.space(26)))
                    text: groupShell.rowData.name || ""
                    color: root.fgPrimary
                    font.pixelSize: Style.font.bodySmall
                    font.bold: true
                    elide: Text.ElideRight
                  }

                  Rectangle {
                    id: groupCountPill
                    anchors.verticalCenter: parent.verticalCenter
                    height: Style.space(18)
                    width: Math.max(height, groupCountLabel.implicitWidth + Style.space(10))
                    radius: height / 2
                    color: groupShell.rowData.hasCritical ? root.urgentSoft : root.accentSoft

                    PlainText {
                      id: groupCountLabel
                      anchors.centerIn: parent
                      text: Commons.I18n.formatNumber(groupShell.rowData.count || 0)
                      color: groupShell.rowData.hasCritical ? root.urgent : root.accent
                      font.pixelSize: Style.font.caption
                      font.bold: true
                    }
                  }
                }

                // Group Clear button
                Rectangle {
                  id: groupClearBtn
                  z: 1
                  anchors.right: parent.right
                  anchors.rightMargin: Style.space(6)
                  anchors.verticalCenter: parent.verticalCenter
                  width: Style.space(22)
                  height: Style.space(22)
                  radius: width / 2
                  color: groupClearArea.pressed
                    ? root.accentSoftHover
                    : (groupClearArea.containsMouse ? Util.alpha(root.fgPrimary, 0.12) : "transparent")

                  Behavior on color { ColorAnimation { duration: Style.duration(110) } }

                  PlainText {
                    anchors.centerIn: parent
                    text: "×"
                    color: groupClearArea.containsMouse ? root.fgPrimary : root.fgMuted
                    font.pixelSize: Style.font.body
                    font.bold: true
                  }

                  MouseArea {
                    id: groupClearArea
                    anchors.fill: parent
                    anchors.margins: -Style.space(2)
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: function(mouse) {
                      mouse.accepted = true
                      root.removeGroup(groupShell.rowData.groupId, groupShell.rowData.keys)
                    }
                  }
                }
              }
            }
          }

          Component {
            id: itemRowComponent

            Rectangle {
              id: itemCard
              readonly property var rowData: parent ? parent.rowData : ({})
              readonly property bool isCritical: rowData && rowData.isCritical === true
              readonly property bool hovered: itemHover.hovered || itemRemoveArea.containsMouse

              width: parent ? parent.width : 0
              implicitHeight: itemRow.implicitHeight + Style.space(20)
              height: implicitHeight
              radius: root.cardRadius

              color: isCritical
                ? (hovered ? Qt.tint(root.cardSurfaceHigh, Util.alpha(root.urgent, 0.14)) : Qt.tint(root.cardSurface, Util.alpha(root.urgent, 0.10)))
                : (hovered ? root.cardSurfaceHigh : root.cardSurface)
              border.width: isCritical ? 1.5 : 1
              border.color: isCritical
                ? Util.alpha(root.urgent, 0.58)
                : (hovered ? Util.alpha(root.accent, 0.28) : root.outlineSubtle)

              Behavior on color { ColorAnimation { duration: Style.duration(120) } }
              Behavior on border.color { ColorAnimation { duration: Style.duration(120) } }

              HoverHandler {
                id: itemHover
              }

              Row {
                id: itemRow
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.leftMargin: Style.space(10)
                anchors.rightMargin: Style.space(10)
                anchors.topMargin: Style.space(10)
                spacing: Style.space(10)

                Rectangle {
                  id: itemBadge
                  width: Style.space(32)
                  height: Style.space(32)
                  radius: width / 2
                  anchors.top: parent.top
                  anchors.topMargin: Style.space(1)
                  color: itemCard.isCritical ? root.urgentSoft : root.accentSoft
                  border.width: itemCard.isCritical ? 1 : 0
                  border.color: Util.alpha(root.urgent, 0.45)

                  PlainText {
                    anchors.centerIn: parent
                    text: itemCard.rowData.glyph || "󰂚"
                    color: itemCard.isCritical ? root.urgent : root.accent
                    font.pixelSize: Style.font.icon
                  }
                }

                Column {
                  id: itemTextCol
                  width: itemRow.width - itemBadge.width - itemRow.spacing
                  spacing: Style.space(3)

                  Item {
                    width: parent.width
                    height: Math.max(summaryText.implicitHeight, Style.space(18))

                    PlainText {
                      id: summaryText
                      anchors.left: parent.left
                      anchors.right: metaSlot.left
                      anchors.rightMargin: Style.space(6)
                      anchors.verticalCenter: parent.verticalCenter
                      text: itemCard.rowData.summary || strings.t("item.noSummary")
                      color: root.fgPrimary
                      font.pixelSize: Style.font.body
                      font.bold: true
                      elide: Text.ElideRight
                    }

                    Item {
                      id: metaSlot
                      anchors.right: parent.right
                      anchors.verticalCenter: parent.verticalCenter
                      width: Math.max(timeLabel.implicitWidth, itemRemoveBtn.width)
                      height: Style.space(20)

                      PlainText {
                        id: timeLabel
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        opacity: itemCard.hovered ? 0 : 1
                        text: root.formatTimestamp(itemCard.rowData.sortTs || itemCard.rowData.ts || 0)
                        color: itemCard.isCritical ? root.urgent : root.fgMuted
                        font.pixelSize: Style.font.caption

                        Behavior on opacity {
                          NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic }
                        }
                      }

                      Rectangle {
                        id: itemRemoveBtn
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        width: Style.space(20)
                        height: Style.space(20)
                        radius: width / 2
                        opacity: itemCard.hovered ? 1 : 0
                        scale: itemCard.hovered ? 1 : 0.95
                        color: itemRemoveArea.pressed
                          ? root.accentSoftHover
                          : (itemRemoveArea.containsMouse ? Util.alpha(root.fgPrimary, 0.14) : Util.alpha(root.fgPrimary, 0.06))

                        Behavior on opacity {
                          NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic }
                        }
                        Behavior on scale {
                          NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic }
                        }

                        PlainText {
                          anchors.centerIn: parent
                          text: "×"
                          color: itemRemoveArea.containsMouse ? root.fgPrimary : root.fgSecondary
                          font.pixelSize: Style.font.body
                          font.bold: true
                        }

                        MouseArea {
                          id: itemRemoveArea
                          anchors.fill: parent
                          anchors.margins: -Style.space(2)
                          hoverEnabled: true
                          enabled: itemCard.hovered
                          cursorShape: Qt.PointingHandCursor
                          onClicked: root.removeKeys([itemCard.rowData.key])
                        }
                      }
                    }
                  }

                  PlainText {
                    visible: String(itemCard.rowData.body || "") !== ""
                    width: parent.width
                    text: itemCard.rowData.body || ""
                    color: root.fgSecondary
                    font.pixelSize: Style.font.bodySmall
                    wrapMode: Text.Wrap
                    maximumLineCount: 3
                    elide: Text.ElideRight
                    lineHeight: 1.22
                  }
                }
              }
            }
          }

          delegate: Loader {
            id: rowLoader
            required property var modelData
            readonly property var rowData: modelData
            readonly property bool isGroup: modelData && modelData.rowType === "group"

            width: ListView.view ? ListView.view.width : 0
            height: item
              ? item.implicitHeight
              : (isGroup
                  ? (Style.space(32) + (modelData && modelData.isFirst ? 0 : Style.space(6)))
                  : ((modelData && String(modelData.body || "") !== "") ? Style.space(74) : Style.space(54)))
            sourceComponent: isGroup ? groupRowComponent : itemRowComponent
          }
        }

        // ---------------- Empty State ----------------
        Column {
          id: emptyStateCol
          visible: root.totalCount === 0
          anchors.centerIn: parent
          width: parent.width - Style.space(24)
          spacing: Style.space(8)

          Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            width: Style.space(48)
            height: Style.space(48)
            radius: width / 2
            color: root.accentSoft
            border.width: 1
            border.color: Util.alpha(root.accent, 0.28)

            PlainText {
              anchors.centerIn: parent
              text: root.dndActive ? "󰂛" : "󰂜"
              color: root.accent
              font.pixelSize: Style.font.heading
            }
          }

          PlainText {
            anchors.horizontalCenter: parent.horizontalCenter
            text: strings.t("empty.title")
            color: root.fgPrimary
            font.pixelSize: Style.font.subtitle
            font.bold: true
          }

          PlainText {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: root.dndActive ? strings.t("empty.subtitleDnd") : strings.t("empty.subtitle")
            color: root.fgMuted
            font.pixelSize: Style.font.bodySmall
            wrapMode: Text.Wrap
          }
        }
      }
    }
  }
}
