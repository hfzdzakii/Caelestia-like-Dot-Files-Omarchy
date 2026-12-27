.pragma library

// Finds a date and a time in free text, Indonesian or English:
//   "bayar kos jumat jam 9", "call mum 6pm", "tea in 5 min", "rapat 5 januari 14.00"
// parse(text, now, baseDay) -> null, or { at: Date, hasTime, hasDate }
//   now      Date, the current moment
//   baseDay  Date, the day meant when the text names no day (default: today)
// The text itself is never changed.

var WEEKDAYS = {
  minggu: 0, ahad: 0, sunday: 0, sun: 0,
  senin: 1, monday: 1, mon: 1,
  selasa: 2, tuesday: 2, tue: 2, tues: 2,
  rabu: 3, wednesday: 3, wed: 3,
  kamis: 4, thursday: 4, thu: 4, thurs: 4,
  jumat: 5, friday: 5, fri: 5,
  sabtu: 6, saturday: 6, sat: 6
}
// Short English names are also ordinary words ("sun cream"), so they only count
// at the end of the text or right before a time.
var DAY_SHORT = "sun|mon|tues?|wed|thurs?|fri|sat"
var DAY_FULL = "minggu|ahad|senin|selasa|rabu|kamis|jumat|sabtu|sunday|monday|tuesday|wednesday|thursday|friday|saturday"
var DAY = "(?:" + DAY_FULL + "|(?:" + DAY_SHORT + ")(?=\\s*$|\\s+(?:at\\s|jam\\s|pukul\\s|\\d)))"

var MONTHS = {
  jan: 0, feb: 1, mar: 2, apr: 3, may: 4, mei: 4, jun: 5, jul: 6, aug: 7, agu: 7, ags: 7,
  sep: 8, oct: 9, okt: 9, nov: 10, dec: 11, des: 11
}
var MONTH = "(januari|january|jan|februari|february|feb|maret|march|mar|april|apr|mei|may|juni|june|jun|juli|july|jul|agustus|august|agu|ags|aug|september|sept|sep|oktober|october|okt|oct|november|nov|desember|december|des|dec)"

var UNITS = {
  detik: 1, second: 1, sec: 1, menit: 60, mnt: 60, minute: 60, min: 60, jam: 3600, hour: 3600, hr: 3600,
  hari: "d", day: "d", minggu: "w", pekan: "w", week: "w", wk: "w", bulan: "m", month: "m"
}
var UNIT = "(detik|seconds?|secs?|menit|mnt|minutes?|mins?|jam|hours?|hrs?|hari|days?|minggu|pekan|weeks?|wks?|bulan|months?)"
var AMOUNT = "(\\d+(?:[.,]\\d+)?|se|setengah|half an|an?|satu|one)\\s*" + UNIT

function startOfDay(date) { return new Date(date.getFullYear(), date.getMonth(), date.getDate()) }
function addDays(date, n) { return new Date(date.getFullYear(), date.getMonth(), date.getDate() + n) }

// A real calendar date, or null for things like 31/2.
function dateOf(year, month, day) {
  var date = new Date(year, month, day)
  return date.getMonth() === month && date.getDate() === day ? date : null
}

// Without a year: the next time that day comes round.
function upcoming(month, day, today) {
  var date = dateOf(today.getFullYear(), month, day)
  if (date && date >= today) return date
  return dateOf(today.getFullYear() + 1, month, day) || date
}

function parse(text, now, baseDay) {
  var s = " " + String(text || "").toLowerCase().replace(/jum['’]at/g, "jumat").replace(/\s+/g, " ") + " "
  var today = startOfDay(now)

  // Takes the first match out of `s`, so its digits are not read twice.
  function take(pattern) {
    var m = new RegExp("(^|[^\\w/.:-])(?:" + pattern + ")(?![\\w/:-])").exec(s)
    if (!m) return null
    s = s.slice(0, m.index) + m[1] + " " + s.slice(m.index + m[0].length)
    return m.slice(2)
  }

  // ---- "in 5 min", "2 jam 30 menit lagi", "sejam lagi"
  var span = take("(?:in|dalam)\\s+(" + AMOUNT + "(?:\\s*(?:and|dan)?\\s*" + AMOUNT + ")?)")
    || take("(" + AMOUNT + "(?:\\s*(?:dan)?\\s*" + AMOUNT + ")?)\\s+(?:lagi|from now)")
  if (span) return fromSpan(span, now, finishWithTime)

  // ---- the day
  var day = null
  var nightBefore = false
  var m
  if ((m = take("(\\d{4})-(\\d{1,2})-(\\d{1,2})"))) {
    day = dateOf(Number(m[0]), Number(m[1]) - 1, Number(m[2]))
  } else if ((m = take("(\\d{1,2})[/-](\\d{1,2})(?:[/-](\\d{2}|\\d{4}))?"))) {
    var month = Number(m[1]) - 1
    if (month >= 0 && month < 12) {
      day = m[2] ? dateOf(Number(m[2]) + (m[2].length === 2 ? 2000 : 0), month, Number(m[0]))
                 : upcoming(month, Number(m[0]), today)
    }
  } else if ((m = take("(?:tanggal |tgl |on )?(\\d{1,2})(?:st|nd|rd|th)?(?: of)? " + MONTH + "(?: (\\d{4}))?"))) {
    day = namedDate(m[0], m[1], m[2])
  } else if ((m = take(MONTH + " (\\d{1,2})(?:st|nd|rd|th)?(?:,? (\\d{4}))?"))) {
    day = namedDate(m[1], m[0], m[2])
  } else if ((m = take("(?:tanggal|tgl) (\\d{1,2})"))) {
    var dom = Number(m[0])
    for (var i = 0; i < 12 && !day; i++) {
      var candidate = dateOf(today.getFullYear(), today.getMonth() + i, dom)
        || dateOf(today.getFullYear() + 1, (today.getMonth() + i) % 12, dom)
      if (candidate && candidate >= today) day = candidate
    }
  } else if (take("besok lusa|lusa|day after tomorrow")) {
    day = addDays(today, 2)
  } else if (take("besok|besuk|tomorrow|tmrw|tmr")) {
    day = addDays(today, 1)
  } else if ((m = take("malam (" + DAY_FULL + ")"))) {
    // "malam minggu" is Saturday night; "jam 7 malam minggu" is Sunday 7pm
    var hourBefore = /(?:jam|pukul) ?\d{1,2}(?:[.:]\d{2})? *$/.test(s.split("  ")[0])
    day = nextWeekday(WEEKDAYS[m[0]], false)
    if (hourBefore) {
      s += " malam "
      s = s.replace(/((?:jam|pukul) ?\d{1,2}(?:[.:]\d{2})?)/, "$1 malam")
    } else {
      day = addDays(day, -1)
      if (day < today) day = addDays(day, 7)
      nightBefore = true
    }
  } else if (take("minggu depan|pekan depan|next week")) {
    day = addDays(today, 7)
  } else if (take("bulan depan|next month")) {
    day = new Date(today.getFullYear(), today.getMonth() + 1, 1)
    day = dateOf(day.getFullYear(), day.getMonth(), today.getDate()) || new Date(day.getFullYear(), day.getMonth() + 1, 0)
  } else if ((m = take("(?:hari |on |this )?(" + DAY + ")( ini)?( depan)?"))) {
    day = nextWeekday(WEEKDAYS[m[0]], !!m[2])
  } else if ((m = take("next (" + DAY_FULL + "|" + DAY_SHORT + ")"))) {
    day = nextWeekday(WEEKDAYS[m[0]], true)
  } else if (take("hari ini|today")) {
    day = today
  }
  var tonight = !day && !!take("nanti malam|malam ini|tonight")
  if (tonight) day = today

  return finishWithTime(day)

  function namedDate(dayText, monthText, yearText) {
    var monthIndex = MONTHS[monthText.slice(0, 3)]
    return yearText ? dateOf(Number(yearText), monthIndex, Number(dayText)) : upcoming(monthIndex, Number(dayText), today)
  }

  // `skip`: "jumat depan" / "next friday" means the one in the next Monday-Sunday week.
  function nextWeekday(target, skip) {
    if (skip) {
      var monday = addDays(today, 7 - (today.getDay() + 6) % 7)
      return addDays(monday, (target + 6) % 7)
    }
    return addDays(today, (target - today.getDay() + 7) % 7)
  }

  function finishWithTime(foundDay) {
    var time = readTime()
    if (!time && (tonight || nightBefore)) time = { h: 19, m: 0 }
    if (!foundDay && !time) return null
    var onDay = foundDay || startOfDay(baseDay || now)
    var at = new Date(onDay.getFullYear(), onDay.getMonth(), onDay.getDate(), time ? time.h : 9, time ? time.m : 0)
    if (time && time.nextDay) at = new Date(at.getTime() + 86400000)
    // A time that has passed today means tomorrow, or next week for a named weekday.
    if (time && at <= now && !foundDay && onDay.getTime() === today.getTime()) at.setDate(at.getDate() + 1)
    else if (at <= now && m && WEEKDAYS[m[0]] !== undefined) at.setDate(at.getDate() + 7)
    return { at: at, hasTime: !!time, hasDate: !!foundDay }
  }

  function readTime() {
    var part = "(pagi|siang|sore|petang|malam|in the morning|in the afternoon|in the evening|at night)"
    var t
    if ((t = take("(?:jam |pukul )?setengah (\\d{1,2})(?: " + part + ")?"))) {
      var before = Number(t[0]) - 1
      return before >= 0 && before < 24 ? withPart(before === 0 ? 12 : before, 30, t[1]) : null
    }
    if ((t = take("(?:at |jam |pukul )?(\\d{1,2})(?:[.:](\\d{2}))? ?(am|pm|a\\.m\\.|p\\.m\\.)"))) {
      var h = Number(t[0])
      if (h < 1 || h > 12) return null
      return clock((h % 12) + (t[2].charAt(0) === "p" ? 12 : 0), Number(t[1] || 0))
    }
    if ((t = take("(?:at |jam |pukul )(\\d{1,2})(?:[.:](\\d{2}))?(?: " + part + ")?"))
      || (t = take("(\\d{1,2})[.:](\\d{2})(?: " + part + ")?"))
      || (t = take("(\\d{1,2})()(?: " + part + ")")))
      return withPart(Number(t[0]), Number(t[1] || 0), t[2])
    if (take("noon")) return clock(12, 0)
    if (take("midnight|tengah malam")) return { h: 0, m: 0, nextDay: true }
    if ((t = take(part + "|(morning|afternoon|evening|night)")) && (day || tonight)) {
      var word = t[0] || t[1]
      if (/pagi|morning/.test(word)) return clock(8, 0)
      if (/siang/.test(word)) return clock(12, 0)
      if (/sore|petang|afternoon/.test(word)) return clock(16, 0)
      return clock(19, 0)
    }
    return null
  }

  function withPart(h, min, word) {
    if (word && h <= 12) {
      if (/pagi|morning/.test(word)) h = h % 12
      else if (/siang/.test(word)) h = h < 6 ? h + 12 : h
      else if (/sore|petang|afternoon/.test(word)) h = (h % 12) + 12
      else if (h === 12) return { h: 0, m: min, nextDay: true }
      else if (h >= 5) h += 12
    }
    return clock(h, min)
  }

  function clock(h, min) { return h < 24 && min < 60 ? { h: h, m: min } : null }
}

function fromSpan(m, now, finishWithTime) {
  var at = new Date(now.getTime())
  var exact = true
  for (var i = 1; i < 5; i += 2) {
    if (!m[i]) continue
    var amount = m[i] === "setengah" || m[i] === "half an" ? 0.5 : (/^\d/.test(m[i]) ? Number(m[i].replace(",", ".")) : 1)
    var unit = UNITS[m[i + 1]] || UNITS[m[i + 1].replace(/s$/, "")]
    if (typeof unit === "number") {
      at = new Date(at.getTime() + amount * unit * 1000)
    } else {
      exact = false
      if (unit === "m") at.setMonth(at.getMonth() + Math.round(amount))
      else at.setDate(at.getDate() + Math.round(amount * (unit === "w" ? 7 : 1)))
    }
  }
  // "3 hari lagi jam 9": the day comes from the span, the time from the rest
  if (!exact) return finishWithTime(startOfDay(at))
  return { at: at, hasTime: true, hasDate: true }
}
