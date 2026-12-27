.pragma library

// Pure helper routines for the Caelestia Top Drawer.

function weatherIconForWmo(code, isNight) {
  var c = parseInt(String(code), 10)
  if (isNaN(c)) return ""
  if (c === 0) return isNight ? "" : ""
  if (c === 1 || c === 2) return isNight ? "" : ""
  if (c === 3) return ""
  if (c === 45 || c === 48) return isNight ? "\ue346" : "\ue313"
  if (c === 51 || c === 53 || c === 55 || c === 56 || c === 57 || c === 61) return isNight ? "" : ""
  if (c === 63 || c === 65 || c === 66 || c === 67 || c === 80 || c === 81 || c === 82) return ""
  if (c === 71 || c === 73 || c === 75 || c === 77 || c === 85 || c === 86) return ""
  if (c === 95 || c === 96 || c === 99) return ""
  return ""
}

function weatherLabelForWmo(code) {
  var c = parseInt(String(code), 10)
  if (isNaN(c)) return "Cloudy"
  if (c === 0) return "Clear"
  if (c === 1) return "Mostly Clear"
  if (c === 2) return "Partly Cloudy"
  if (c === 3) return "Overcast"
  if (c === 45 || c === 48) return "Foggy"
  if (c === 51 || c === 53 || c === 55) return "Drizzle"
  if (c === 56 || c === 57) return "Freezing Drizzle"
  if (c === 61 || c === 63) return "Rain"
  if (c === 65) return "Heavy Rain"
  if (c === 66 || c === 67) return "Freezing Rain"
  if (c === 71 || c === 73 || c === 75 || c === 77) return "Snow"
  if (c === 80 || c === 81 || c === 82) return "Showers"
  if (c === 85 || c === 86) return "Snow Showers"
  if (c === 95 || c === 96 || c === 99) return "Thunderstorm"
  return "Cloudy"
}

// Build a 42-cell Monday-start calendar matrix for a given year and month (0-11).
function buildCalendarCells(year, month, todayDate) {
  var first = new Date(year, month, 1)
  var startDow = (first.getDay() + 6) % 7 // Monday = 0 .. Sunday = 6
  var daysInMonth = new Date(year, month + 1, 0).getDate()
  var prevMonthDays = new Date(year, month, 0).getDate()

  var tY = todayDate ? todayDate.getFullYear() : -1
  var tM = todayDate ? todayDate.getMonth() : -1
  var tD = todayDate ? todayDate.getDate() : -1

  var cells = []
  for (var i = 0; i < 42; i++) {
    var dayNum = i - startDow + 1
    var inMonth = true
    var cellYear = year
    var cellMonth = month

    if (dayNum <= 0) {
      dayNum = prevMonthDays + dayNum
      inMonth = false
      cellMonth = month - 1
      if (cellMonth < 0) { cellMonth = 11; cellYear = year - 1 }
    } else if (dayNum > daysInMonth) {
      dayNum = dayNum - daysInMonth
      inMonth = false
      cellMonth = month + 1
      if (cellMonth > 11) { cellMonth = 0; cellYear = year + 1 }
    }

    cells.push({
      key: cellYear + "-" + String(cellMonth + 1).padStart(2, "0") + "-" + String(dayNum).padStart(2, "0"),
      date: new Date(cellYear, cellMonth, dayNum),
      day: dayNum,
      inMonth: inMonth,
      isToday: inMonth && cellYear === tY && cellMonth === tM && dayNum === tD
    })
  }
  return cells
}

function monthName(year, month, locale) {
  var d = new Date(year, month, 1)
  if (locale) return d.toLocaleDateString(locale, "MMMM yyyy")
  var names = [
    "January", "February", "March", "April", "May", "June",
    "July", "August", "September", "October", "November", "December"
  ]
  return names[month % 12] + " " + year
}

function formatUptimeLong(seconds) {
  var s = Math.max(0, Math.floor(Number(seconds) || 0))
  var days = Math.floor(s / 86400)
  var hrs = Math.floor((s % 86400) / 3600)
  var mins = Math.floor((s % 3600) / 60)
  if (days > 0) return days + "d, " + hrs + "h " + mins + "m"
  if (hrs > 0) {
    var hWord = hrs === 1 ? "hour" : "hours"
    var mWord = mins === 1 ? "min" : "mins"
    return hrs + " " + hWord + ", " + mins + " " + mWord
  }
  var mm = Math.max(1, mins)
  return mm + (mm === 1 ? " minute" : " minutes")
}

function formatDuration(seconds) {
  var s = Math.max(0, Math.floor(Number(seconds) || 0))
  var hrs = Math.floor(s / 3600)
  var mins = Math.floor((s % 3600) / 60)
  var secs = s % 60
  var pad = function(n) { return n < 10 ? "0" + n : String(n) }
  if (hrs > 0) return hrs + ":" + pad(mins) + ":" + pad(secs)
  return mins + ":" + pad(secs)
}

function wifiIconFor(strength) {
  var s = Number(strength) || 0
  if (s >= 70) return "󰤨"
  if (s >= 50) return "󰤥"
  if (s >= 30) return "󰤢"
  if (s >= 12) return "󰤟"
  return "󰤯"
}

function batteryIconFor(percent, status) {
  var p = Math.max(0, Math.min(100, Number(percent) || 0))
  var st = String(status || "").toLowerCase()
  if (st === "charging") return "󰂄"
  if (st === "full") return "󰂅"
  if (p >= 90) return "󰁹"
  if (p >= 70) return "󰂀"
  if (p >= 50) return "󰁾"
  if (p >= 25) return "󰁼"
  return "󰁺"
}

function volumeIconFor(percent, muted) {
  if (muted || percent <= 0) return ""
  if (percent >= 67) return ""
  if (percent >= 34) return ""
  return ""
}

function micIconFor(muted) {
  return muted ? "󰍭" : "󰍬"
}

function brightnessIconFor(percent) {
  if (percent >= 67) return "󰃠"
  if (percent >= 34) return "󰃟"
  return "󰃞"
}

function friendlyDeviceLabel(text) {
  var label = String(text || "").trim()
  label = label.replace(/^sof-soundwire\s+/i, "")
  label = label.replace(/^built-?in audio\s+/i, "")
  label = label.replace(/\s+Output$/i, "")
  label = label.replace(/\s+Input$/i, "")
  label = label.replace(/\bMicrophones\b/g, "Microphone")
  return label
}

function isHeadphonesText(text) {
  var blob = String(text || "").toLowerCase()
  return blob.indexOf("headphone") !== -1
    || blob.indexOf("headset") !== -1
    || blob.indexOf("earbud") !== -1
    || blob.indexOf("earphone") !== -1
    || blob.indexOf("airpod") !== -1
}

function sinkGlyphFor(name, desc, nick) {
  var blob = [name, desc, nick].join(" ")
  if (isHeadphonesText(blob)) return "󰋋"
  if (blob.toLowerCase().indexOf("hdmi") !== -1 || blob.toLowerCase().indexOf("displayport") !== -1) return "󰍹"
  return "󰓃"
}

function bluetoothDeviceIcon(name) {
  var s = String(name || "").toLowerCase()
  if (s.indexOf("airpod") !== -1 || s.indexOf("buds") !== -1 || s.indexOf("headphone") !== -1 || s.indexOf("headset") !== -1 || s.indexOf("wh-") !== -1 || s.indexOf("wf-") !== -1)
    return "󰋋"
  if (s.indexOf("mouse") !== -1 || s.indexOf("mx ") !== -1 || s.indexOf("trackpad") !== -1)
    return "󰍽"
  if (s.indexOf("keyboard") !== -1 || s.indexOf("keychron") !== -1)
    return "󰌌"
  if (s.indexOf("speaker") !== -1 || s.indexOf("jbl") !== -1 || s.indexOf("bose") !== -1)
    return "󰓃"
  if (s.indexOf("phone") !== -1 || s.indexOf("iphone") !== -1 || s.indexOf("pixel") !== -1 || s.indexOf("galaxy") !== -1)
    return "󰏲"
  if (s.indexOf("controller") !== -1 || s.indexOf("dualsense") !== -1 || s.indexOf("xbox") !== -1)
    return "󰊴"
  return "󰂯"
}

// ------------------------------------------------------------ Display helpers
function normalizeScale(scale) {
  var n = parseFloat(String(scale || ""))
  if (!isFinite(n)) return ""
  return String(Math.round(n * 100) / 100)
}

function gcd(a, b) {
  while (b) {
    var remainder = a % b
    a = b
    b = remainder
  }
  return a
}

// Hyprland accepts scales in 1/120 increments that divide the mode cleanly.
function cleanScale(scale, width, height) {
  var requested = Number(scale)
  var modeWidth = Number(width)
  var modeHeight = Number(height)
  if (!isFinite(requested) || !isFinite(modeWidth) || !isFinite(modeHeight)
      || requested <= 0 || modeWidth <= 0 || modeHeight <= 0) return ""

  var divisor = gcd(Math.round(modeWidth * 120), Math.round(modeHeight * 120))
  var scaleUnits = Math.round(requested * 120)
  if (scaleUnits > divisor) scaleUnits = divisor
  while (divisor % scaleUnits !== 0) scaleUnits++
  return normalizeScale(scaleUnits / 120)
}

function availableScales(scales, width, height) {
  if (!Array.isArray(scales) || Number(width) <= 0 || Number(height) <= 0) return scales || []

  var byEffective = {}
  for (var i = 0; i < scales.length; i++) {
    var requested = Number(scales[i])
    var effective = Number(cleanScale(requested, width, height))
    if (!isFinite(requested) || !isFinite(effective)) continue

    var key = normalizeScale(effective)
    var existing = byEffective[key]
    if (!existing || Math.abs(requested - effective) < existing.distance) {
      byEffective[key] = {
        value: String(scales[i]),
        index: i,
        distance: Math.abs(requested - effective)
      }
    }
  }

  return Object.keys(byEffective)
    .map(function(k) { return byEffective[k] })
    .sort(function(a, b) { return a.index - b.index })
    .map(function(c) { return c.value })
}

function matchingScaleIndex(scales, currentScale, width, height) {
  var current = Number(currentScale)
  if (!Array.isArray(scales) || !isFinite(current)) return -1

  var bestIndex = -1
  var bestDistance = Infinity
  var normalizedCurrent = normalizeScale(current)
  for (var i = 0; i < scales.length; i++) {
    if (cleanScale(scales[i], width, height) !== normalizedCurrent) continue
    var distance = Math.abs(Number(scales[i]) - current)
    if (distance < bestDistance) {
      bestIndex = i
      bestDistance = distance
    }
  }
  return bestIndex
}

function resolutionOptions(availableModes, width, height) {
  if (!Array.isArray(availableModes)) return []

  var sizes = {}
  for (var i = 0; i < availableModes.length; i++) {
    var match = /^(\d+)x(\d+)@/.exec(String(availableModes[i]))
    if (!match) continue
    var w = Number(match[1])
    var h = Number(match[2])
    if (w > 0 && h > 0) sizes[w + "x" + h] = { w: w, h: h }
  }

  var all = Object.keys(sizes).map(function(k) { return sizes[k] })
  if (all.length === 0) return []
  all.sort(function(a, b) { return b.w * b.h - a.w * a.h || b.w - a.w })

  var native = all[0]
  var aspect = native.w / native.h
  var options = all.filter(function(size) {
    return size.h >= 1080 && Math.abs(size.w / size.h - aspect) < 0.01
  }).slice(0, 5).map(function(size) { return size.w + "x" + size.h })

  var current = Number(width) + "x" + Number(height)
  if (sizes[current] && options.indexOf(current) < 0) {
    options.push(current)
    options.sort(function(a, b) { return sizes[b].w * sizes[b].h - sizes[a].w * sizes[a].h })
  }
  return options.reverse()
}

function resolutionLabel(resolution) {
  var match = /^(\d+)x(\d+)$/.exec(String(resolution))
  if (!match) return String(resolution)
  var w = Number(match[1])
  var h = Number(match[2])
  if (h >= 4320) return "8K"
  if (w >= 6000) return "6K"
  if (w >= 5120 && h >= 2880) return "5K"
  if (w >= 5120 && h >= 2160) return "5K2K"
  if (w >= 3840 && h >= 2160) return "4K"
  return h + "p"
}

function refreshOptions(availableModes, width, height) {
  if (!Array.isArray(availableModes)) return []

  var prefix = Number(width) + "x" + Number(height) + "@"
  var rates = {}
  for (var i = 0; i < availableModes.length; i++) {
    var mode = String(availableModes[i])
    if (mode.indexOf(prefix) !== 0) continue
    var rate = parseFloat(mode.slice(prefix.length))
    if (!(rate >= 59.5)) continue
    var whole = Math.round(rate)
    if (!rates[whole] || rate > rates[whole]) rates[whole] = rate
  }

  var wholes = Object.keys(rates).map(Number).sort(function(a, b) { return a - b })
  return wholes.map(function(whole) {
    return { label: whole + " Hz", whole: whole, rate: String(Number(rates[whole].toFixed(2))) }
  })
}

function displayTitle(display, builtInLabel) {
  var name = String((display && display.name) || "")
  if (/^(eDP|LVDS|DSI)-/.test(name)) return builtInLabel || "Built-in"
  var model = String((display && display.model) || "").trim()
  if (model && !/^(0x)?[0-9a-f]+$/i.test(model)) return model
  return String((display && display.make) || "").trim() || name
}

function logicalRect(display) {
  var scale = Number(display.scale) || 1
  var w = Math.round(Number(display.width) / scale)
  var h = Math.round(Number(display.height) / scale)
  if (Number(display.transform) % 2 === 1) {
    var turned = w
    w = h
    h = turned
  }
  return { name: String(display.name), x: Number(display.x) || 0, y: Number(display.y) || 0, w: w, h: h }
}

function overlaps(a, b) {
  return a.x < b.x + b.w && b.x < a.x + a.w && a.y < b.y + b.h && b.y < a.y + a.h
}

function layoutBounds(rects) {
  var bounds = { x: Infinity, y: Infinity, right: -Infinity, bottom: -Infinity }
  for (var i = 0; i < rects.length; i++) {
    bounds.x = Math.min(bounds.x, rects[i].x)
    bounds.y = Math.min(bounds.y, rects[i].y)
    bounds.right = Math.max(bounds.right, rects[i].x + rects[i].w)
    bounds.bottom = Math.max(bounds.bottom, rects[i].y + rects[i].h)
  }
  bounds.w = bounds.right - bounds.x
  bounds.h = bounds.bottom - bounds.y
  return bounds
}

function placeDisplay(displays, targetName, side) {
  var rects = []
  var moving = null
  var others = []
  for (var i = 0; i < displays.length; i++) {
    var d = displays[i]
    if (!d || !d.enabled || !(d.width > 0)) continue
    if (d.mirrorOf && d.mirrorOf !== "none") continue
    var r = logicalRect(d)
    rects.push(r)
    if (r.name === targetName) moving = r
    else others.push(r)
  }
  if (!moving || others.length === 0) return null

  var bounds = layoutBounds(others)
  var centerX = Math.round(bounds.x + (bounds.w - moving.w) / 2)
  var centerY = Math.round(bounds.y + (bounds.h - moving.h) / 2)
  var placed = {
    name: moving.name,
    x: side === "left" ? (bounds.x - moving.w) : (side === "right" ? bounds.right : centerX),
    y: side === "above" ? (bounds.y - moving.h) : (side === "below" ? bounds.bottom : centerY),
    w: moving.w,
    h: moving.h
  }
  // Fall back to shifting clear of any overlap along the chosen axis
  for (var k = 0; k < others.length; k++) {
    if (overlaps(placed, others[k])) {
      if (side === "left") placed.x = Math.min(placed.x, others[k].x - moving.w)
      else if (side === "right") placed.x = Math.max(placed.x, others[k].x + others[k].w)
      else if (side === "above") placed.y = Math.min(placed.y, others[k].y - moving.h)
      else placed.y = Math.max(placed.y, others[k].y + others[k].h)
    }
  }

  var combined = others.concat([placed])
  var finalBounds = layoutBounds(combined)
  return combined.map(function(rect) {
    return { name: rect.name, x: rect.x - finalBounds.x, y: rect.y - finalBounds.y }
  })
}

// 1:05:09, 25:00 (milliseconds in, rounded up so a fresh timer shows its full length)
function formatCountdown(ms) {
  var total = Math.ceil(Math.max(0, ms) / 1000)
  var hours = Math.floor(total / 3600)
  var minutes = Math.floor(total / 60) % 60
  var text = String(minutes).padStart(2, "0") + ":" + String(total % 60).padStart(2, "0")
  return hours > 0 ? hours + ":" + text : text
}
