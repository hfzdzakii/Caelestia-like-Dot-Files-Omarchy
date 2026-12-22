// Pure parsing, sanitization, grouping, and formatting logic for
// ~/.local/state/omarchy/notifications/history.json and quiet.json.
.pragma library

var MAX_HISTORY_CHARS = 1048576
var MAX_QUIET_CHARS = 65536
var MAX_ENTRIES = 100
var MAX_APP = 120
var MAX_SUMMARY = 280
var MAX_BODY = 1200
var KEY_RE = /^[A-Za-z0-9_-]{1,120}$/

function stripControl(text, keepNewlines) {
  var s = String(text === undefined || text === null ? "" : text)
  if (keepNewlines) {
    return s.replace(/\r\n/g, "\n").replace(/\r/g, "\n").replace(/[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f]/g, "")
  }
  return s.replace(/[\u0000-\u001f\u007f]/g, " ")
}

function boundedText(value, limit, keepNewlines) {
  var clean = stripControl(value, keepNewlines)
  if (keepNewlines) {
    // Normalize literal escaped \n sequences emitted by some shell scripts.
    clean = clean.replace(/\\n/g, "\n").replace(/\n{3,}/g, "\n\n").trim()
  } else {
    clean = clean.replace(/\s+/g, " ").trim()
  }
  if (clean.length > limit) return clean.slice(0, limit)
  return clean
}

function safeGlyph(value) {
  var s = stripControl(value, false).trim()
  if (!s || s.length > 8 || /\s/.test(s)) return ""
  return s
}

function isValidKey(key) {
  return typeof key === "string" && KEY_RE.test(key)
}

function validKeys(keys) {
  var out = []
  var seen = Object.create(null)
  if (!keys || typeof keys !== "object") return out
  var len = Number(keys.length)
  if (!isFinite(len) || len <= 0) return out
  for (var i = 0; i < len; i++) {
    var k = String(keys[i] || "")
    if (KEY_RE.test(k) && !seen[k]) {
      seen[k] = true
      out.push(k)
    }
  }
  return out
}

function parseQuiet(text) {
  var raw = String(text || "")
  if (!raw.trim() || raw.length > MAX_QUIET_CHARS) return { dnd: false }
  var parsed
  try {
    parsed = JSON.parse(raw)
  } catch (e) {
    return { dnd: false }
  }
  if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) return { dnd: false }
  return { dnd: parsed.dnd === true }
}

function parseHistory(text) {
  var raw = String(text || "")
  if (!raw.trim() || raw.length > MAX_HISTORY_CHARS) return []
  var parsed
  try {
    parsed = JSON.parse(raw)
  } catch (e) {
    return []
  }
  if (!Array.isArray(parsed)) return []

  var out = []
  var seen = Object.create(null)
  for (var i = 0; i < parsed.length && out.length < MAX_ENTRIES; i++) {
    var item = parsed[i]
    if (!item || typeof item !== "object" || Array.isArray(item)) continue
    if (!isValidKey(item.key) || seen[item.key]) continue
    seen[item.key] = true

    var ts = Number(item.ts)
    if (!isFinite(ts) || ts < 0) ts = 0
    var closedTs = Number(item.closed_ts)
    if (!isFinite(closedTs) || closedTs < 0) closedTs = 0
    var urgency = Number(item.urgency)
    if (!isFinite(urgency)) urgency = 1
    urgency = Math.max(0, Math.min(2, Math.round(urgency)))

    out.push({
      key: item.key,
      app: boundedText(item.app, MAX_APP, false),
      source: boundedText(item.source, MAX_APP, false),
      appIcon: boundedText(item.appIcon, 120, false),
      glyph: safeGlyph(item.glyph),
      summary: boundedText(item.summary, MAX_SUMMARY, false),
      body: boundedText(item.body, MAX_BODY, true),
      urgency: urgency,
      isCritical: urgency === 2,
      ts: ts,
      closedTs: closedTs,
      sortTs: closedTs > 0 ? closedTs : ts
    })
  }

  out.sort(function(a, b) {
    return b.sortTs - a.sortTs
  })
  return out
}

function titleCaseWord(word) {
  if (!word) return ""
  return word.charAt(0).toUpperCase() + word.slice(1)
}

function cleanDisplayName(rawName) {
  var name = String(rawName || "").trim()
  if (!name) return ""
  var lower = name.toLowerCase()

  // Reverse-DNS desktop identifiers like "org.gnome.Nautilus" or "com.spotify.Client"
  if (/^(org|com|io|net|dev|app)\.[a-z0-9_-]+\.[a-z0-9_.-]+$/i.test(name)) {
    var parts = name.split(".")
    var last = parts[parts.length - 1]
    if (/^(client|desktop|app|application|gui)$/i.test(last) && parts.length >= 3) {
      return titleCaseWord(parts[parts.length - 2])
    }
    return titleCaseWord(last)
  }

  // Strip leading www. on web origins
  if (lower.indexOf("www.") === 0 && name.length > 4) {
    return name.slice(4)
  }
  return name
}

function defaultGlyphFor(groupId, displayName) {
  var needle = (String(groupId || "") + " " + String(displayName || "")).toLowerCase()
  if (needle.indexOf("sleep-guard") >= 0) return "󰒲"
  if (needle.indexOf("omasnap") >= 0 || needle.indexOf("screenshot") >= 0) return ""
  if (needle.indexOf("omarchy") >= 0) return "󰀻"
  if (/(chrome|chromium|brave|firefox|zen|vivaldi|edge)/.test(needle)) return "󰖟"
  if (/(t3|code|cursor|zed|neovim|nvim|vscode|plain)/.test(needle)) return "󰨞"
  if (/(slack|discord|telegram|signal|element|whatsapp)/.test(needle)) return "󰭹"
  if (/(foot|alacritty|kitty|ghostty|terminal|wezterm)/.test(needle)) return "󰆍"
  if (/(folio|nautilus|dolphin|thunar|files)/.test(needle)) return "󰉋"
  if (/(papers|evince|pdf|document)/.test(needle)) return "󰈙"
  if (/(omaview|fantasi|image|photo)/.test(needle)) return "󰋩"
  if (/(flowtunes|spotify|music|mpd|player|vlc|cliamp)/.test(needle)) return "󰝚"
  if (/(battery|power|upower)/.test(needle)) return "󰁹"
  if (/(network|wifi|bluetooth)/.test(needle)) return "󰖩"
  return "󰂚"
}

function classifyGroup(entry, labels) {
  var lbl = labels || {}
  var appRaw = String(entry.app || "").trim()
  var sourceRaw = String(entry.source || "").trim()
  var appLower = appRaw.toLowerCase()
  var sourceLower = sourceRaw.toLowerCase()
  var summary = String(entry.summary || "")
  var glyph = String(entry.glyph || "")

  var isSleepGuard = appLower === "omarchy-sleep-guard"
    || sourceLower === "omarchy-sleep-guard"
    || ((appLower === "omarchy-action" || sourceLower === "omarchy-action")
        && (glyph === "󰒲" || glyph === "󰤄" || glyph === "󰤁" || /\b(hibernate|suspend)\b/i.test(summary)))

  if (isSleepGuard) {
    return {
      id: "sleep-guard",
      name: lbl.sleepGuard || "Sleep Guard",
      fallbackGlyph: "󰒲"
    }
  }

  if (appLower === "omasnap" || sourceLower === "omasnap") {
    return {
      id: "omasnap",
      name: lbl.screenshots || "Screenshots",
      fallbackGlyph: ""
    }
  }

  if (appLower === "omarchy-action" || sourceLower === "omarchy-action") {
    return {
      id: "omarchy",
      name: lbl.omarchy || "Omarchy",
      fallbackGlyph: "󰀻"
    }
  }

  var rawLabel = sourceRaw || appRaw
  if (!rawLabel) {
    return {
      id: "system",
      name: lbl.system || "System",
      fallbackGlyph: "󰂚"
    }
  }

  var displayName = cleanDisplayName(rawLabel)
  var slug = displayName.toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-+|-+$/g, "")
  var groupId = "app:" + (slug || "unknown")
  return {
    id: groupId,
    name: displayName,
    fallbackGlyph: defaultGlyphFor(groupId, displayName)
  }
}

function buildGroups(entries, labels) {
  var byId = Object.create(null)
  var groups = []

  for (var i = 0; i < entries.length; i++) {
    var entry = entries[i]
    var meta = classifyGroup(entry, labels)
    var g = byId[meta.id]
    if (!g) {
      g = {
        id: meta.id,
        name: meta.name,
        glyph: entry.glyph || meta.fallbackGlyph,
        fallbackGlyph: meta.fallbackGlyph,
        newestTs: entry.sortTs,
        hasCritical: entry.isCritical,
        keys: [],
        items: []
      }
      byId[meta.id] = g
      groups.push(g)
    }
    if (!g.glyph && entry.glyph) g.glyph = entry.glyph
    if (entry.sortTs > g.newestTs) g.newestTs = entry.sortTs
    if (entry.isCritical) g.hasCritical = true
    g.keys.push(entry.key)
    g.items.push({
      key: entry.key,
      groupId: meta.id,
      summary: entry.summary,
      body: entry.body,
      glyph: entry.glyph || meta.fallbackGlyph,
      urgency: entry.urgency,
      isCritical: entry.isCritical,
      ts: entry.ts,
      closedTs: entry.closedTs,
      sortTs: entry.sortTs
    })
  }

  groups.sort(function(a, b) {
    return b.newestTs - a.newestTs
  })
  return groups
}

function flattenGroups(groups, collapsedMap) {
  var collapsed = collapsedMap || {}
  var rows = []
  for (var i = 0; i < groups.length; i++) {
    var g = groups[i]
    var isCollapsed = collapsed[g.id] === true
    rows.push({
      rowType: "group",
      groupId: g.id,
      name: g.name,
      glyph: g.glyph || g.fallbackGlyph || "󰂚",
      count: g.items.length,
      hasCritical: g.hasCritical,
      collapsed: isCollapsed,
      keys: g.keys,
      isFirst: i === 0
    })
    if (!isCollapsed) {
      for (var j = 0; j < g.items.length; j++) {
        var it = g.items[j]
        rows.push({
          rowType: "item",
          groupId: g.id,
          key: it.key,
          summary: it.summary,
          body: it.body,
          glyph: it.glyph,
          urgency: it.urgency,
          isCritical: it.isCritical,
          ts: it.ts,
          closedTs: it.closedTs,
          sortTs: it.sortTs,
          isLastInGroup: j === g.items.length - 1
        })
      }
    }
  }
  return rows
}

function formatRelativeTime(epochSec, nowMs, locale, justNowText, minutesTemplate, hoursTemplate, formatNumberFn) {
  var ts = Number(epochSec || 0)
  if (!isFinite(ts) || ts <= 0) return ""
  var nowSec = Math.floor(Number(nowMs || Date.now()) / 1000)
  var diff = Math.max(0, nowSec - Math.floor(ts))

  if (diff < 60) return justNowText || "Just now"

  var fmtNum = typeof formatNumberFn === "function"
    ? formatNumberFn
    : function(n) { return String(n) }

  if (diff < 3600) {
    var mins = Math.floor(diff / 60)
    return String(minutesTemplate || "%1m ago").replace("%1", fmtNum(mins))
  }

  if (diff < 43200) {
    var hours = Math.floor(diff / 3600)
    return String(hoursTemplate || "%1h ago").replace("%1", fmtNum(hours))
  }

  var d = new Date(ts * 1000)
  if (locale && typeof d.toLocaleTimeString === "function") {
    try {
      return d.toLocaleTimeString(locale, "HH:mm")
    } catch (e) {
      // Fallback for non-Qt JS runtimes (e.g. Node unit tests)
    }
  }
  var hh = String(d.getHours())
  var mm = String(d.getMinutes())
  if (hh.length < 2) hh = "0" + hh
  if (mm.length < 2) mm = "0" + mm
  return hh + ":" + mm
}

if (typeof module !== "undefined") {
  module.exports = {
    parseQuiet: parseQuiet,
    parseHistory: parseHistory,
    classifyGroup: classifyGroup,
    buildGroups: buildGroups,
    flattenGroups: flattenGroups,
    formatRelativeTime: formatRelativeTime,
    validKeys: validKeys
  }
}
