import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower
import qs.Commons
import "BatteryModel.js" as BatteryModel

Item {
  id: root

  property var shell: null
  property string omarchyPath: Quickshell.env("OMARCHY_PATH")

  readonly property int warningThreshold: 20
  readonly property int criticalThreshold: 10
  readonly property int batteryThreshold: 10

  property string pendingPowerSource: ""
  // Follows power-profiles-daemon's change signals, so nothing polls it.
  // Quickshell never attaches that listener if the daemon failed when the
  // shell started, so a one-off read on startup, on a power source change and
  // after omarchy-powerprofiles-set (which asks for it over IPC) recovers.
  property string activePowerProfile: ""
  property bool powerProfileReadPending: false
  property int powerProfileSignals: 0
  property int powerProfileReadSignals: 0
  property int chargeLimitSignals: 0
  property bool lastOnBattery: UPower.onBattery

  readonly property string stateDir: {
    var stateHome = Quickshell.env("XDG_STATE_HOME")
    if (!stateHome) stateHome = Quickshell.env("HOME") + "/.local/state"
    return stateHome + "/omarchy/battery"
  }
  readonly property string topUpOncePath: stateDir + "/top-up-once"
  readonly property bool topUpOnce: topUpOnceFile.text.trim().length > 0
  onTopUpOnceChanged: if (topUpOnce) checkTopUpOnceRearm()

  // ------------------------------------------------------- alert state
  PersistentProperties {
    id: persisted
    reloadableId: "omarchy-battery"
    property bool notifiedLowBattery: false
    property string activeTier: ""
    property bool dismissedWarning: false
    property bool dismissedCritical: false
    property bool hookedCritical: false
  }

  WatchedFile {
    id: topUpOnceFile
    path: root.topUpOncePath
  }

  // Hourly screen-on, plugged-in and battery level tallies for the power
  // panel's last 24 hours (BatteryModel.recordUsage). Tallied in memory on the
  // battery check below and saved when the hour, the power source or the
  // screen changes, so the disk is written a few times an hour at most.
  // omarchy-brightness-display reports the screen turning off and on.
  property var usage: ({})
  property var usageHeld: null
  property bool screenOn: true

  FileView {
    id: usageFile
    path: root.stateDir + "/usage.json"
    blockLoading: true
    atomicWrites: true
    printErrors: false
  }

  function recordUsage(save) {
    if (batteryPercentage() < 0) return
    var level = Math.round(UPower.displayDevice.percentage * 1000) / 10
    if (!usageHeld) usage = BatteryModel.parseUsage(usageFile.text())

    var now = { at: Math.floor(Date.now() / 1000), plugged: !UPower.onBattery, screenOn: screenOn, level: level }
    var newHour = !usageHeld || Math.floor(now.at / 3600) !== Math.floor(usageHeld.at / 3600)
    usage = BatteryModel.recordUsage(usage, usageHeld, now, 90)
    usageHeld = now
    if (save || newHour) usageFile.setText(JSON.stringify(usage) + "\n")
  }

  function setScreenOn(on) {
    if (screenOn === on) return
    screenOn = on
    recordUsage(true)
  }

  // Live reactive battery readings from UPower.
  readonly property int livePercentage: BatteryModel.batteryPercentage(UPower.displayDevice)
  readonly property bool liveDischarging: BatteryModel.isDischarging(UPower.displayDevice, UPower.onBattery, UPowerDeviceState.Discharging)

  // Preview state for manual testing via `omarchy-shell battery preview20|preview10`.
  property bool previewActive: false
  property string previewTier: ""
  property int previewLevel: 20

  // Last alert payload pushed to the native notification stack (avoids redundant IPC).
  property string sentTier: ""
  property int sentLevel: -1
  property var pendingAlertCmd: null

  // ------------------------------------------------------- notification IPC bridge
  // Routes battery alerts straight into Omarchy's native notification stack
  // (`muham.notifications`) so they stack seamlessly alongside other
  // notifications without ever overlapping them.
  Process {
    id: alertIpcProcess
    onExited: function(exitCode) {
      if (exitCode !== 0) {
        // Notifications service may still be starting up; clear cached state and retry.
        root.sentTier = ""
        root.sentLevel = -1
        retrySyncTimer.restart()
      }
      if (root.pendingAlertCmd) {
        var nextCmd = root.pendingAlertCmd
        root.pendingAlertCmd = null
        alertIpcProcess.command = nextCmd
        alertIpcProcess.running = true
      }
    }
  }

  Timer {
    id: retrySyncTimer
    interval: 1200
    repeat: false
    onTriggered: {
      if (root.previewActive) {
        root.showAlertInStack(root.previewTier, root.previewLevel, true)
      } else if (persisted.activeTier !== "") {
        root.showAlertInStack(persisted.activeTier, root.livePercentage, true)
      }
    }
  }

  function sendAlertIpc(argv) {
    if (alertIpcProcess.running) {
      pendingAlertCmd = argv
      return
    }
    alertIpcProcess.command = argv
    alertIpcProcess.running = true
  }

  function showAlertInStack(tier, level, force) {
    var cleanTier = String(tier || "") === "critical" ? "critical" : "warning"
    var cleanLevel = Math.max(0, Math.min(100, Math.round(Number(level || 0))))
    if (!force && sentTier === cleanTier && sentLevel === cleanLevel) return
    sentTier = cleanTier
    sentLevel = cleanLevel
    sendAlertIpc(["omarchy-shell", "notifications", "showBatteryAlert", cleanTier, String(cleanLevel)])
  }

  function hideAlertInStack(force) {
    if (!force && sentTier === "") return
    sentTier = ""
    sentLevel = -1
    sendAlertIpc(["omarchy-shell", "notifications", "dismissBatteryAlert"])
  }

  // Called by `muham.notifications` when the user clicks X on the battery card.
  function recordUserDismiss() {
    sentTier = ""
    sentLevel = -1
    if (previewActive) {
      previewActive = false
      previewTier = ""
      return
    }
    var next = BatteryModel.dismissActiveAlert({
      activeTier: persisted.activeTier,
      dismissedWarning: persisted.dismissedWarning,
      dismissedCritical: persisted.dismissedCritical,
      hookedCritical: persisted.hookedCritical
    })
    persisted.activeTier = next.activeTier
    persisted.dismissedWarning = next.dismissedWarning
    persisted.dismissedCritical = next.dismissedCritical
    persisted.hookedCritical = next.hookedCritical
  }

  function dismissByUser() {
    recordUserDismiss()
    hideAlertInStack(true)
  }

  // ------------------------------------------------------- battery logic
  function batteryPercentage() {
    return BatteryModel.batteryPercentage(UPower.displayDevice)
  }

  function isDischarging() {
    return BatteryModel.isDischarging(UPower.displayDevice, UPower.onBattery, UPowerDeviceState.Discharging)
  }

  function checkBattery() {
    var next = BatteryModel.evaluateBatteryAlert(
      UPower.displayDevice,
      UPower.onBattery,
      UPowerDeviceState.Discharging,
      {
        activeTier: persisted.activeTier,
        dismissedWarning: persisted.dismissedWarning,
        dismissedCritical: persisted.dismissedCritical,
        hookedCritical: persisted.hookedCritical
      },
      {
        warning: warningThreshold,
        critical: criticalThreshold
      }
    )

    persisted.activeTier = next.activeTier
    persisted.dismissedWarning = next.dismissedWarning
    persisted.dismissedCritical = next.dismissedCritical
    persisted.hookedCritical = next.hookedCritical
    persisted.notifiedLowBattery = next.hookedCritical

    if (next.runCriticalHook) runBatteryLowHook(next.level)

    if (previewActive) return

    if (next.activeTier !== "") {
      showAlertInStack(next.activeTier, next.level, false)
    } else {
      hideAlertInStack(false)
    }
  }

  function runBatteryLowHook(level) {
    if (hookProcess.running) return
    hookProcess.command = ["omarchy-hook", "battery-low", String(level)]
    hookProcess.running = true
  }

  onLivePercentageChanged: root.checkBattery()
  onLiveDischargingChanged: {
    if (!liveDischarging && previewActive) {
      previewActive = false
      previewTier = ""
    }
    root.checkBattery()
  }

  // ------------------------------------------------------- power profiles
  function applyPowerProfile() {
    pendingPowerSource = UPower.onBattery ? "battery" : "ac"
    if (!powerProfileProcess.running) runPendingPowerProfile()
  }

  function runPendingPowerProfile() {
    powerProfileProcess.command = ["omarchy-powerprofiles-set", pendingPowerSource]
    pendingPowerSource = ""
    powerProfileProcess.running = true
  }

  function refreshPowerProfile() {
    if (powerProfileReadProcess.running) {
      powerProfileReadPending = true
      return
    }
    powerProfileReadPending = false
    powerProfileReadSignals = powerProfileSignals
    powerProfileReadProcess.running = true
  }

  function refreshChargeLimit() {
    topUpOnceFile.reread()
    chargeLimitSignals++
    checkTopUpOnceRearm()
  }

  function rearmChargeLimit() {
    if (chargeLimitProcess.running) return
    chargeLimitProcess.command = ["omarchy-battery-limit", "on"]
    chargeLimitProcess.running = true
  }

  function checkTopUpOnceRearm() {
    if (!topUpOnce) return
    if (BatteryModel.shouldRearmChargeLimit(topUpOnce, UPower.displayDevice, UPower.onBattery, UPower.onBattery, UPowerDeviceState.FullyCharged))
      rearmChargeLimit()
  }

  function profileName(profile) {
    switch (profile) {
      case PowerProfile.PowerSaver: return "power-saver"
      case PowerProfile.Performance: return "performance"
      default: return "balanced"
    }
  }

  Process { id: hookProcess }

  Process {
    id: chargeLimitProcess
    onExited: root.refreshChargeLimit()
  }

  // Wait briefly on unplug before re-arming a one-time top-up so USB-C PD
  // power-role renegotiation glitches don't cancel a charge early.
  Timer {
    id: topUpRearmDebounce
    interval: 2000
    onTriggered: {
      if (root.topUpOnce && UPower.onBattery) root.rearmChargeLimit()
    }
  }

  Process {
    id: powerProfileProcess
    onExited: {
      if (root.pendingPowerSource !== "") root.runPendingPowerProfile()
      root.refreshPowerProfile()
    }
  }

  Process {
    id: powerProfileReadProcess
    command: ["busctl", "--json=short", "get-property", "net.hadess.PowerProfiles", "/net/hadess/PowerProfiles", "net.hadess.PowerProfiles", "ActiveProfile"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.activePowerProfile = BatteryModel.profileAfterRead(root.activePowerProfile, text, root.powerProfileReadSignals, root.powerProfileSignals)
    }
    onExited: {
      if (root.powerProfileReadPending) Qt.callLater(root.refreshPowerProfile)
    }
  }

  Connections {
    target: PowerProfiles
    function onProfileChanged() {
      root.powerProfileSignals++
      root.activePowerProfile = root.profileName(PowerProfiles.profile)
    }
  }

  // ------------------------------------------------------- IPC
  ShellIpc {
    target: "battery"

    function refreshPowerProfile(): void { root.refreshPowerProfile() }
    function refreshChargeLimit(): void { root.refreshChargeLimit() }
    function screen(state: string): void { root.setScreenOn(state !== "off") }

    function preview20(): string {
      root.previewActive = true
      root.previewTier = "warning"
      root.previewLevel = 20
      root.showAlertInStack("warning", 20, true)
      return "ok"
    }

    function preview10(): string {
      root.previewActive = true
      root.previewTier = "critical"
      root.previewLevel = 10
      root.showAlertInStack("critical", 10, true)
      return "ok"
    }

    function dismiss(): string {
      root.dismissByUser()
      return "ok"
    }

    function markDismissed(): string {
      root.recordUserDismiss()
      return "ok"
    }

    function status(): string {
      return JSON.stringify({
        percentage: root.livePercentage,
        discharging: root.liveDischarging,
        onBattery: UPower.onBattery,
        activeTier: root.previewActive ? root.previewTier : persisted.activeTier,
        sentTier: root.sentTier,
        previewActive: root.previewActive,
        dismissedWarning: persisted.dismissedWarning,
        dismissedCritical: persisted.dismissedCritical
      })
    }
  }

  Timer {
    interval: 30000
    running: true
    repeat: true
    triggeredOnStart: true
    onTriggered: {
      root.checkBattery()
      root.recordUsage(false)
    }
  }

  Connections {
    target: UPower
    function onOnBatteryChanged() {
      var wasOnBattery = root.lastOnBattery
      root.lastOnBattery = UPower.onBattery
      root.recordUsage(true)
      root.checkBattery()
      root.applyPowerProfile()
      root.refreshPowerProfile()
      if (root.topUpOnce) {
        if (!wasOnBattery && UPower.onBattery) topUpRearmDebounce.restart()
        else if (!UPower.onBattery) {
          topUpRearmDebounce.stop()
          root.checkTopUpOnceRearm()
        }
      }
    }
  }

  Connections {
    target: UPower.displayDevice
    function onStateChanged() { root.checkTopUpOnceRearm() }
    function onPercentageChanged() {
      root.checkTopUpOnceRearm()
      root.recordUsage(false)
    }
  }

  Component.onCompleted: {
    root.refreshPowerProfile()
    root.checkTopUpOnceRearm()
    root.checkBattery()
  }

  Component.onDestruction: root.recordUsage(true)
}
