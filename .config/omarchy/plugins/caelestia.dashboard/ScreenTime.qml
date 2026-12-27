import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons

// Adds up how long each app is the focused window. Only app names and seconds
// are kept: no window titles, no addresses. Thirty days, on this laptop only.
Item {
  id: recorder

  required property string stateDir   // exists by the time `begin` is called
  property bool locked: false

  readonly property int idleSeconds: 150
  readonly property int keepDays: 30

  property bool paused: false
  property var days: ({})             // "2026-12-27" -> { appId: seconds }
  property bool ready: false

  readonly property string focusedApp: {
    var top = ToplevelManager.activeToplevel
    return top && top.activated && top.appId ? String(top.appId) : ""
  }
  readonly property bool counting: ready && !paused && !locked && !idle.isIdle && focusedApp !== ""

  // What the seconds since `since` belong to
  property string app: ""
  property double since: 0
  property var pending: ({})          // counted, not in `days` yet
  property double savedAt: 0

  onFocusedAppChanged: turn()
  onCountingChanged: turn()

  function dayKey(date) {
    return date.getFullYear() + "-" + String(date.getMonth() + 1).padStart(2, "0") + "-" + String(date.getDate()).padStart(2, "0")
  }

  // Close the running stretch and start the next one
  function turn() {
    var now = Date.now()
    var seconds = (now - since) / 1000
    // A longer gap than the timer allows means the laptop was asleep
    if (app !== "" && seconds > 0 && seconds < 20) {
      pending[app] = (pending[app] || 0) + seconds
    }
    since = now
    app = counting ? focusedApp : ""
  }

  // Move what was counted into the day it was counted on
  function settle() {
    turn()
    var names = Object.keys(pending)
    if (names.length === 0) return
    var key = dayKey(new Date())
    var today = Object.assign({}, days[key])
    names.forEach(function(name) { today[name] = Math.round(((today[name] || 0) + pending[name]) * 10) / 10 })
    pending = {}
    var next = {}
    var oldest = new Date()
    oldest.setDate(oldest.getDate() - keepDays + 1)
    var oldestKey = dayKey(oldest)
    Object.keys(days).forEach(function(day) { if (day >= oldestKey) next[day] = days[day] })
    next[key] = today
    days = next
  }

  function save() {
    if (!ready) return
    savedAt = Date.now()
    store.setText(JSON.stringify({ version: 1, paused: paused, days: days }) + "\n")
  }

  function setPaused(value) {
    settle()
    paused = value
    save()
  }
  function erase() {
    pending = {}
    since = Date.now()
    days = ({})
    save()
  }

  function begin() { store.path = stateDir + "/screentime.json" }

  Timer {
    interval: 10000
    running: recorder.ready
    repeat: true
    onTriggered: {
      recorder.settle()
      if (!recorder.paused && Date.now() - recorder.savedAt > 60000) recorder.save()
    }
  }

  IdleMonitor {
    id: idle
    enabled: recorder.ready && !recorder.paused
    timeout: recorder.idleSeconds
    respectInhibitors: true // a film playing is not an empty chair
  }

  FileView {
    id: store
    printErrors: false
    atomicWrites: true
    blockWrites: true
    onLoaded: {
      if (recorder.ready) return
      try {
        var data = JSON.parse(text())
        recorder.days = data.days || {}
        recorder.paused = data.paused === true
      } catch (e) {
        console.warn("caelestia.dashboard: screentime.json is damaged, starting over:", e)
        Util.execArgv(["cp", "--backup=numbered", store.path, store.path + ".damaged"])
      }
      recorder.since = Date.now()
      recorder.ready = true
    }
    onLoadFailed: function(error) {
      if (error !== FileViewError.FileNotFound) {
        console.warn("caelestia.dashboard: cannot read screentime.json:", error)
        return
      }
      recorder.since = Date.now()
      recorder.ready = true
    }
  }

  Component.onDestruction: { settle(); if (!paused) save() }
}
