function batteryPercentage(device) {
  if (!device || !device.isPresent) return -1
  return Math.round(Number(device.percentage || 0) * 100)
}

// Read the battery's own state, not UPower.onBattery: a dock or charger that supplies less than
// the machine draws keeps onBattery false while the battery drains.
function isDischarging(device, onBatteryOrState, maybeDischargingState) {
  var dischargingState = maybeDischargingState !== undefined ? maybeDischargingState : onBatteryOrState
  return !!(device && device.isPresent && device.state === dischargingState)
}

function shouldWarnLowBattery(device, onBatteryOrState, dischargingOrThreshold, maybeThreshold, maybeAlreadyNotified) {
  var dischargingState = maybeAlreadyNotified !== undefined ? dischargingOrThreshold : onBatteryOrState
  var threshold = maybeAlreadyNotified !== undefined ? maybeThreshold : dischargingOrThreshold
  var alreadyNotified = maybeAlreadyNotified !== undefined ? maybeAlreadyNotified : maybeThreshold
  var level = batteryPercentage(device)
  if (level < 0) return { level: level, notify: false, notifiedLowBattery: !!alreadyNotified }

  var low = isDischarging(device, dischargingState) && level <= threshold
  return {
    level: level,
    notify: low && !alreadyNotified,
    notifiedLowBattery: level <= threshold && !!(alreadyNotified || low)
  }
}

function evaluateBatteryAlert(device, onBattery, dischargingState, prevState, thresholds) {
  var prev = prevState || {}
  var cfg = thresholds || {}
  var warningAt = isFinite(Number(cfg.warning)) ? Number(cfg.warning) : 20
  var criticalAt = isFinite(Number(cfg.critical)) ? Number(cfg.critical) : 10

  var level = batteryPercentage(device)
  var discharging = isDischarging(device, onBattery, dischargingState)

  // No battery present or power adapter connected -> immediately clear & re-arm
  if (level < 0 || !discharging) {
    return {
      level: level,
      discharging: false,
      activeTier: "",
      dismissedWarning: false,
      dismissedCritical: false,
      hookedCritical: false,
      runCriticalHook: false,
      tierChanged: String(prev.activeTier || "") !== ""
    }
  }

  var prevTier = String(prev.activeTier || "")
  var dismissedWarning = !!prev.dismissedWarning
  var dismissedCritical = !!prev.dismissedCritical
  var hookedCritical = !!prev.hookedCritical

  if (level <= criticalAt) {
    var nextTier = dismissedCritical ? "" : "critical"
    var shouldHook = !hookedCritical
    return {
      level: level,
      discharging: true,
      activeTier: nextTier,
      dismissedWarning: true,
      dismissedCritical: dismissedCritical,
      hookedCritical: true,
      runCriticalHook: shouldHook,
      tierChanged: prevTier !== nextTier
    }
  }

  if (level <= warningAt) {
    var warnTier = dismissedWarning ? "" : "warning"
    return {
      level: level,
      discharging: true,
      activeTier: warnTier,
      dismissedWarning: dismissedWarning,
      dismissedCritical: false,
      hookedCritical: false,
      runCriticalHook: false,
      tierChanged: prevTier !== warnTier
    }
  }

  // Above warning threshold -> clear & re-arm
  return {
    level: level,
    discharging: true,
    activeTier: "",
    dismissedWarning: false,
    dismissedCritical: false,
    hookedCritical: false,
    runCriticalHook: false,
    tierChanged: prevTier !== ""
  }
}

function dismissActiveAlert(prevState) {
  var prev = prevState || {}
  var tier = String(prev.activeTier || "")
  return {
    activeTier: "",
    dismissedWarning: tier === "warning" || tier === "critical" ? true : !!prev.dismissedWarning,
    dismissedCritical: tier === "critical" ? true : !!prev.dismissedCritical,
    hookedCritical: !!prev.hookedCritical
  }
}

function parseThemeAccentColors(raw) {
  var lines = String(raw || "").split("\n")
  var found = {}
  for (var i = 0; i < lines.length; i++) {
    var match = lines[i].match(/^\s*([A-Za-z0-9_-]+)\s*=\s*["']?(#[0-9A-Fa-f]{6})/)
    if (match) found[match[1]] = match[2]
  }
  return {
    yellow: found.yellow || found.orange || found.color3 || "",
    orange: found.orange || found.yellow || found.color3 || "",
    red: found.red || found.color1 || "",
    accent: found.accent || found.color4 || ""
  }
}

function isLightHex(hex) {
  var m = String(hex || "").match(/^#([0-9A-Fa-f]{2})([0-9A-Fa-f]{2})([0-9A-Fa-f]{2})$/)
  if (!m) return false
  var r = parseInt(m[1], 16) / 255
  var g = parseInt(m[2], 16) / 255
  var b = parseInt(m[3], 16) / 255
  var luma = 0.299 * r + 0.587 * g + 0.114 * b
  return luma > 0.56
}

function batteryGlyph(tier) {
  if (tier === "critical") return "\u{f0083}" // 󰂃 mdi-battery-alert
  return "\u{f007b}"                         // 󰁻 mdi-battery-20
}

function alertMargins(bar, screenName, defaultBarSize, gap) {
  var position = bar ? String(bar.position || "top") : "top"
  var edge = isFinite(Number(gap)) ? Number(gap) : 5
  var thickness = 0
  if (!bar) {
    thickness = isFinite(Number(defaultBarSize)) ? Number(defaultBarSize) : 26
  } else if (!bar.barHidden) {
    var size = Number(typeof bar.barSizeFor === "function" ? bar.barSizeFor(screenName) : bar.barSize)
    if (!isFinite(size) || size <= 0) size = Number(defaultBarSize) || 26
    thickness = Math.max(0, size)
  }
  return {
    top: (position === "top" ? thickness : 0) + edge,
    right: (position === "right" ? thickness : 0) + edge
  }
}

function parseActiveProfile(text) {
  // busctl --json=short prints {"type":"s","data":"balanced"}; an empty or
  // malformed reply (daemon not running) reads as no active profile.
  try {
    return String(JSON.parse(text).data || "").trim()
  } catch (e) {
    return ""
  }
}

function profileAfterRead(current, replyText, signalsAtStart, signalsNow) {
  // A change signal that arrived during the read is newer than its reply.
  return signalsAtStart === signalsNow ? parseActiveProfile(replyText) : current
}

// Re-arm the hardware charge limit after a one-time top-up to 100% once the
// battery finishes charging or external power is unplugged.
function shouldRearmChargeLimit(topUpOnce, device, onBattery, wasOnBattery, fullyChargedState) {
  if (!topUpOnce) return false
  if (wasOnBattery === false && onBattery === true) return true
  if (onBattery || !device || !device.isPresent) return false
  return device.state === fullyChargedState || batteryPercentage(device) >= 100
}

// Usage history for the power panel: one tally per hour the shell saw, keyed
// by the hour's start in epoch seconds (hours of UTC, so a zone offset by half
// an hour sees them run 14:30 to 15:30), holding the seconds the screen was
// on, the seconds on external power, the battery used (every drop between
// records, so a dip that is charged back within the hour still counts), and
// the last battery level.
function parseUsage(text) {
  try {
    var parsed = JSON.parse(text)
    return parsed && typeof parsed === "object" && !Array.isArray(parsed) ? parsed : {}
  } catch (e) {
    return {}
  }
}

// `held` is what has been true since the last record and `now` what is true at
// this one: { at, plugged, screenOn, level }, at in epoch seconds.
// Records further apart than maxGap span a suspend: the screen was off for
// it, and it was on external power only if it was at both ends.
function recordUsage(hours, held, now, maxGap) {
  var current = now.at - now.at % 3600
  var oldest = current - 23 * 3600
  var next = {}
  for (var key in hours) if (Number(key) >= oldest && Number(key) <= current) next[key] = hours[key]

  var slept = held && now.at - held.at > maxGap
  var plugged = held && held.plugged && (!slept || now.plugged)
  var screenOn = held && held.screenOn && !slept
  if (plugged || screenOn) {
    var end
    for (var t = Math.max(held.at, oldest); t < now.at; t = end) {
      var start = t - t % 3600
      end = Math.min(start + 3600, now.at)
      var hour = next[start] || { screen: 0, plugged: 0 }
      next[start] = {
        screen: hour.screen + (screenOn ? end - t : 0),
        plugged: hour.plugged + (plugged ? end - t : 0),
        used: hour.used,
        level: hour.level
      }
    }
  }

  var last = next[current] || { screen: 0, plugged: 0 }
  next[current] = {
    screen: last.screen,
    plugged: last.plugged,
    // A drop since a record older than the window is mostly older drain.
    used: (last.used || 0) + (held && held.at >= oldest ? Math.max(0, held.level - now.level) : 0),
    level: now.level
  }
  return next
}

if (typeof module !== "undefined") {
  module.exports = {
    batteryPercentage: batteryPercentage,
    isDischarging: isDischarging,
    shouldWarnLowBattery: shouldWarnLowBattery,
    evaluateBatteryAlert: evaluateBatteryAlert,
    dismissActiveAlert: dismissActiveAlert,
    parseThemeAccentColors: parseThemeAccentColors,
    isLightHex: isLightHex,
    batteryGlyph: batteryGlyph,
    alertMargins: alertMargins,
    parseActiveProfile: parseActiveProfile,
    profileAfterRead: profileAfterRead,
    shouldRearmChargeLimit: shouldRearmChargeLimit,
    parseUsage: parseUsage,
    recordUsage: recordUsage
  }
}
