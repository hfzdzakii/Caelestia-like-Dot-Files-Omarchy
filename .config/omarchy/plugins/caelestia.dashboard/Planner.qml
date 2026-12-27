import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import "When.js" as When

// Todos, reminders, the countdown timer and holidays. Lives as long as the
// shell, so reminders fire with the drawer closed. Everything is in one JSON
// file outside the dotfiles; a reminder that came due while the laptop was off
// shows at the next start.
Item {
  id: planner

  required property var strings
  property var locale: Qt.locale()

  readonly property string stateDir: Quickshell.env("CAELESTIA_DASHBOARD_STATE")
    || (Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state") + "/caelestia-dashboard"
  readonly property string placeScript: decodeURIComponent(String(Qt.resolvedUrl("scripts/place.py")).replace(/^file:\/\//, ""))
  readonly property int keepDoneMs: 24 * 3600 * 1000
  readonly property int snoozeMinutes: 10

  // { id, text, due (ms, 0 = none), hasTime, done (ms, 0 = open), created }
  property var todos: []
  // { id, text, at (ms), fired (ms), done (ms) }
  property var reminders: []
  // Paths of the files on the shelf; the files themselves stay put
  property var shelf: []
  // Countdown: running while timerEndsAt > 0, paused while timerLeft > 0
  property double timerEndsAt: 0
  property double timerLeft: 0
  property double timerTotal: 0

  // Choices made in the drawer that have no better home
  property var prefs: ({ lyrics: true })

  property double nowMs: Date.now()
  property bool ready: false // the file has been read; nothing is saved before that

  property string placeName: ""
  property var location: null
  property var holidays: ({}) // "2027-01-01" -> [{ name, kind }]
  property double holidaysFetchedAt: 0
  property string holidaysCountry: ""

  signal locationFound()
  signal stateDirReady()

  // ------------------------------------------------------------- Dates
  function dayKey(date) {
    return date.getFullYear() + "-" + String(date.getMonth() + 1).padStart(2, "0") + "-" + String(date.getDate()).padStart(2, "0")
  }
  function keyOf(ms) { return dayKey(new Date(ms)) }
  function parse(text, baseDay) { return When.parse(text, new Date(), baseDay || null) }

  function dayLabel(ms) {
    var date = new Date(ms)
    var today = new Date()
    var gap = Math.round((new Date(date.getFullYear(), date.getMonth(), date.getDate())
      - new Date(today.getFullYear(), today.getMonth(), today.getDate())) / 86400000)
    if (gap === 0) return strings.t("plan.today")
    if (gap === 1) return strings.t("plan.tomorrow")
    if (gap === -1) return strings.t("plan.yesterday")
    return date.toLocaleDateString(locale, Math.abs(gap) < 180 ? "ddd d MMM" : "ddd d MMM yyyy")
  }
  function timeLabel(ms) { return Qt.formatTime(new Date(ms), "HH:mm") }
  function whenLabel(ms, hasTime) { return dayLabel(ms) + (hasTime ? ", " + timeLabel(ms) : "") }

  // ------------------------------------------------------------- Lookups
  readonly property var byDay: {
    var map = {}
    function slot(key) { return map[key] || (map[key] = { reminders: [], todos: [] }) }
    for (var i = 0; i < reminders.length; i++) slot(keyOf(reminders[i].at)).reminders.push(reminders[i])
    for (var j = 0; j < todos.length; j++) if (todos[j].due) slot(keyOf(todos[j].due)).todos.push(todos[j])
    return map
  }
  function hasOpenItems(key) {
    var day = byDay[key]
    return !!day && (day.reminders.some(function(r) { return !r.done }) || day.todos.some(function(t) { return !t.done }))
  }
  function isWaiting(reminder) { return reminder.fired > 0 && !reminder.done }
  function isOverdue(todo) {
    if (todo.done || !todo.due) return false
    return todo.hasTime ? todo.due < nowMs : keyOf(todo.due) < keyOf(nowMs)
  }

  // ------------------------------------------------------------- Changes
  function newId() { return Date.now().toString(36) + Math.floor(Math.random() * 1679616).toString(36) }

  function edit(list, id, change) {
    return list.map(function(item) { return item.id === id ? Object.assign({}, item, change) : item })
  }

  function addReminder(text, at) {
    reminders = reminders.concat([{ id: newId(), text: text, at: at, fired: 0, done: 0 }])
    save()
  }
  function setReminderDone(id, done) {
    reminders = edit(reminders, id, { done: done ? Date.now() : 0 })
    save()
  }
  function snoozeReminder(id) {
    reminders = edit(reminders, id, { at: Date.now() + snoozeMinutes * 60000, fired: 0, done: 0 })
    save()
  }
  function removeReminder(id) {
    reminders = reminders.filter(function(r) { return r.id !== id })
    save()
  }

  function addTodo(text, baseDay) {
    var when = parse(text, baseDay)
    var due = when ? when.at.getTime() : (baseDay ? baseDay.getTime() : 0)
    todos = todos.concat([{ id: newId(), text: text, due: due, hasTime: !!when && when.hasTime, done: 0, created: Date.now() }])
    save()
  }
  // New wording with a date moves the todo; without one it keeps the date it had.
  function rewordTodo(id, text) {
    var when = parse(text)
    var change = { text: text }
    if (when) { change.due = when.at.getTime(); change.hasTime = when.hasTime }
    todos = edit(todos, id, change)
    save()
  }
  function setTodoDone(id, done) {
    todos = edit(todos, id, { done: done ? Date.now() : 0 })
    save()
  }
  function removeTodo(id) {
    todos = todos.filter(function(t) { return t.id !== id })
    save()
  }

  function addToShelf(paths) {
    var added = paths.filter(function(path) { return shelf.indexOf(path) === -1 })
    if (added.length === 0) return
    shelf = added.concat(shelf)
    save()
  }
  function removeFromShelf(paths) {
    shelf = shelf.filter(function(path) { return paths.indexOf(path) === -1 })
    save()
  }

  function setPref(name, value) {
    var change = {}
    change[name] = value
    prefs = Object.assign({}, prefs, change)
    save()
  }

  // ------------------------------------------------------------- Timer
  readonly property bool timerRunning: timerEndsAt > 0
  readonly property bool timerActive: timerRunning || timerLeft > 0
  readonly property double timerRemaining: timerRunning ? Math.max(0, timerEndsAt - nowMs) : timerLeft

  function startTimer(minutes) {
    nowMs = Date.now()
    timerTotal = minutes * 60000
    timerLeft = 0
    timerEndsAt = nowMs + timerTotal
    save()
  }
  function extendTimer(minutes) {
    timerTotal += minutes * 60000
    if (timerRunning) timerEndsAt += minutes * 60000
    else timerLeft += minutes * 60000
    save()
  }
  function toggleTimer() {
    nowMs = Date.now()
    if (timerRunning) {
      timerLeft = Math.max(1, timerEndsAt - nowMs)
      timerEndsAt = 0
    } else if (timerLeft > 0) {
      timerEndsAt = nowMs + timerLeft
      timerLeft = 0
    }
    save()
  }
  function resetTimer() {
    timerEndsAt = 0
    timerLeft = 0
    timerTotal = 0
    save()
  }

  // ------------------------------------------------------------- Clockwork
  // Compared with the wall clock on every tick, so sleep and clock changes
  // cannot make a reminder late by more than one tick.
  Timer {
    interval: planner.timerRunning ? 500 : 5000
    running: planner.ready
    repeat: true
    onTriggered: planner.tick()
  }

  function tick() {
    var now = Date.now()
    nowMs = now
    if (timerRunning && now >= timerEndsAt) {
      var minutes = Math.round(timerTotal / 60000)
      resetTimer()
      notify(strings.t("plan.timerDone"), strings.t("plan.timerMinutes").arg(minutes), "󰔛", [])
    }

    for (var i = 0; i < reminders.length; i++) {
      var reminder = reminders[i]
      if (reminder.fired || reminder.done || reminder.at > now) continue
      reminders = edit(reminders, reminder.id, { fired: now })
      save()
      var late = now - reminder.at > 5 * 60000
      notify(reminder.text, late ? strings.t("plan.wasDue").arg(whenLabel(reminder.at, true)) : strings.t("plan.reminder"), "󰂚", [
        "--action", strings.t("plan.done"), "omarchy-shell", "caelestia-dashboard", "reminderDone",
        "--action", strings.t("plan.snooze").arg(snoozeMinutes), "omarchy-shell", "caelestia-dashboard", "reminderSnooze",
        "--with", reminder.id])
    }

    // Finished things go a day after they were ticked off
    function keep(item) { return !item.done || now - item.done < keepDoneMs }
    if (!todos.every(keep) || !reminders.every(keep)) {
      todos = todos.filter(keep)
      reminders = reminders.filter(keep)
      save()
    }
  }

  function notify(title, body, glyph, actions) {
    // Without this a text starting with a dash would be read as an option
    var headline = title.charAt(0) === "-" ? "\u200b" + title : title
    Util.execArgv(["omarchy-notification-send", "-g", glyph, "--sticky", headline, body].concat(actions))
    Util.execArgv(["pw-play", "/usr/share/sounds/freedesktop/stereo/alarm-clock-elapsed.oga"])
  }

  // ------------------------------------------------------------- Storage
  function save() {
    if (!ready) return
    store.setText(JSON.stringify({
      version: 1, todos: todos, reminders: reminders, shelf: shelf, prefs: prefs,
      timer: { endsAt: timerEndsAt, left: timerLeft, total: timerTotal }
    }, null, 2) + "\n")
  }

  FileView {
    id: store
    printErrors: false
    atomicWrites: true
    onLoaded: {
      if (planner.ready) return
      try {
        var data = JSON.parse(text())
        planner.todos = Array.isArray(data.todos) ? data.todos : []
        planner.reminders = Array.isArray(data.reminders) ? data.reminders : []
        planner.shelf = Array.isArray(data.shelf) ? data.shelf : []
        planner.prefs = Object.assign({}, planner.prefs, data.prefs)
        if (data.timer) {
          planner.timerEndsAt = Number(data.timer.endsAt) || 0
          planner.timerLeft = Number(data.timer.left) || 0
          planner.timerTotal = Number(data.timer.total) || 0
        }
      } catch (e) {
        // Keep the unreadable file instead of writing over it
        console.warn("caelestia.dashboard: planner.json is damaged, moved aside:", e)
        Util.execArgv(["cp", "--backup=numbered", store.path, store.path + ".damaged"])
      }
      planner.ready = true
      planner.tick()
    }
    onLoadFailed: function(error) {
      if (error === FileViewError.FileNotFound) planner.ready = true
      else console.warn("caelestia.dashboard: cannot read planner.json:", error)
    }
    onSaveFailed: function(error) { console.warn("caelestia.dashboard: cannot save planner.json:", error) }
  }

  Process {
    id: prepare
    running: true
    command: ["mkdir", "-p", "-m", "700", planner.stateDir]
    onExited: {
      store.path = planner.stateDir + "/planner.json"
      holidayStore.path = planner.stateDir + "/holidays.json"
      planner.stateDirReady()
      locationProc.running = true
    }
  }

  // ------------------------------------------------------------- Holidays
  FileView {
    id: holidayStore
    printErrors: false
    atomicWrites: true
    onLoaded: planner.applyHolidays(text())
  }

  function applyHolidays(raw) {
    try {
      var data = JSON.parse(raw)
      if (!data.days) return false
      holidays = data.days
      holidaysCountry = String(data.country)
      holidaysFetchedAt = Number(data.fetchedAt) || 0
      return true
    } catch (e) {
      return false
    }
  }

  function refreshPlace() {
    if (!locationProc.running) locationProc.running = true
  }

  Process {
    id: locationProc
    command: [planner.placeScript, "location"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          planner.location = JSON.parse(text)
        } catch (e) {
          return
        }
        planner.placeName = planner.location.name
        planner.locationFound()
        var stale = Date.now() - planner.holidaysFetchedAt > 7 * 86400000
        if (stale || planner.holidaysCountry !== planner.location.country) holidayProc.running = true
      }
    }
  }

  Process {
    id: holidayProc
    command: [planner.placeScript, "holidays", planner.location ? planner.location.country : "ID"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: if (planner.applyHolidays(text)) holidayStore.setText(text)
    }
  }
}
