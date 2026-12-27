import QtQuick
import QtQuick.Shapes
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "ClipboardHistory.js" as ClipboardHistory
import "EmojiSearch.js" as EmojiSearch
import "../caelestia.frame" as CaelestiaFrame

// Deck: one bottom-docked bezel drawer shared by several modes.
// Modes: "wallpaper", "clipboard", "theme", "emoji". A new mode is one
// entry in `modes` (title, icon, items(), activate(), optional onOpen/onKey/hints)
// plus its own data provider; the drawer, pill and keyboard handling stay shared.
Item {
  id: root

  // Injected by omarchy-shell overlay loader
  property string omarchyPath: Quickshell.env("OMARCHY_PATH")
  property var shell: null
  property var manifest: null

  readonly property string home: Quickshell.env("HOME")
  readonly property string pluginDir: {
    var resolved = String(Qt.resolvedUrl("."))
    if (resolved.indexOf("file://") === 0) resolved = decodeURIComponent(resolved.slice(7))
    return resolved.replace(/\/$/, "")
  }
  readonly property string wallpaperScript: pluginDir + "/scripts/wallpapers.py"
  readonly property string applyScript: pluginDir + "/scripts/apply-wallpaper.sh"
  readonly property string clipboardScript: pluginDir + "/scripts/clipboard.py"
  readonly property string themeScript: pluginDir + "/scripts/themes.py"
  readonly property string emojiScript: pluginDir + "/scripts/emoji.sh"
  readonly property string chromeProfilesScript: pluginDir + "/scripts/chrome-profiles.py"
  readonly property string emojiDataPath: (omarchyPath !== "" ? omarchyPath : "/usr/share/omarchy") + "/shell/plugins/emojis/emojis.json"

  readonly property bool sessionLocked: !!(shell && shell.sessionLocked === true)

  // ------------------------------------------------------------------ State
  property bool opened: false
  property string modeId: "wallpaper"
  property string queryText: ""
  // Items currently shown (already filtered). The active view owns currentIndex.
  property var items: []
  readonly property bool isGridMode: modeId === "emoji"
  readonly property int currentIndex: isGridMode ? emojiGrid.currentIndex : strip.currentIndex
  readonly property var currentItem: (currentIndex >= 0 && currentIndex < items.length) ? items[currentIndex] : null
  readonly property var mode: modes[modeId] || modes.wallpaper
  // Tests: pass '{"dryRun":true}' as the open payload (or export DECK_DRY_RUN=1) so
  // nothing is ever applied for real.
  property bool dryRun: Quickshell.env("DECK_DRY_RUN") === "1"

  // ----------------------------------------------------------- Mode registry
  // id, title (pill prefix chip), icon, placeholder, hints [{key,label,run}],
  // onOpen(), items() -> [{id,name,subtitle,thumb,badge,icon,...}],
  // activate(item), onKey(event) -> bool, preferActive (select the "active" card on open).
  readonly property var modes: ({
    "wallpaper": {
      id: "wallpaper",
      title: "wallpaper",
      icon: "󰸉",
      placeholder: "Search wallpapers",
      emptyText: "No wallpapers found",
      loadingText: "Loading wallpapers",
      preferActive: true,
      hints: [
        { key: "Ctrl+D", label: "dark", run: function() { root.applyMode("dark") } },
        { key: "Ctrl+L", label: "light", run: function() { root.applyMode("light") } }
      ],
      onOpen: function() { root.loadWallpapers() },
      items: function() { return root.wallItems },
      activate: function(item) { root.applyWallpaper(item) },
      onKey: function(event) {
        if (!(event.modifiers & Qt.ControlModifier)) return false
        if (event.key === Qt.Key_D) { root.applyMode("dark"); return true }
        if (event.key === Qt.Key_L) { root.applyMode("light"); return true }
        return false
      }
    },
    "clipboard": {
      id: "clipboard",
      title: "clipboard",
      icon: "\uDB80\uDD4D",
      placeholder: "Search clipboard history",
      emptyText: "Clipboard history is empty",
      loadingText: "Loading clipboard",
      preferActive: false,
      defaultIndex: function(out) {
        for (var i = 0; i < out.length; i++) if (out[i].pinned !== true) return i
        return 0
      },
      hints: [
        { key: "Del", label: "delete", run: function() { root.clipDeleteCurrent() } },
        { key: "Tab", label: "pin", run: function() { root.clipTogglePin() } },
        { key: "Shift+Del", label: "clear", run: function() { root.clipBeginClear() } }
      ],
      onOpen: function() { root.clipCancelConfirm(); root.loadClipboard() },
      items: function() { return root.clipItems },
      activate: function(item) { root.clipPaste(item) },
      onKey: function(event) { return root.clipHandleKey(event) }
    },
    "theme": {
      id: "theme",
      title: "theme",
      icon: "󰏘",
      placeholder: "Search themes",
      emptyText: "No themes found",
      loadingText: "Loading themes",
      preferActive: true,
      hints: [
        { key: "Enter", label: "apply", run: function() { root.activateCurrent() } }
      ],
      onOpen: function() { root.loadThemes() },
      items: function() { return root.themeItems },
      activate: function(item) { root.applyTheme(item) }
    },
    "emoji": {
      id: "emoji",
      title: "emoji",
      icon: "󰞅",
      placeholder: "Search emojis",
      emptyText: "No emojis found",
      loadingText: "Loading emojis",
      preferActive: false,
      hints: [
        { key: "Enter", label: "paste", run: function() { root.activateCurrent() } }
      ],
      onOpen: function() { root.loadEmojis() },
      items: function() { return root.emojiData },
      activate: function(item) { root.applyEmoji(item) },
      onKey: function(event) { return root.emojiHandleKey(event) }
    }
  })

  // ---------------------------------------------------------- Shell metrics
  property string shellBarPosition: "left"
  property string shellBarBackground: "opaque"
  property bool frameEnabled: true

  readonly property string barPosition: (shell && shell.barConfig && shell.barConfig.position)
    ? String(shell.barConfig.position)
    : shellBarPosition
  readonly property string barBackgroundMode: (shell && shell.barConfig && shell.barConfig.background)
    ? String(shell.barConfig.background)
    : shellBarBackground

  readonly property int frameBezel: 7
  readonly property int leftReserve: (barPosition === "left") ? Style.bar.sizeVertical : (frameEnabled ? frameBezel : 0)
  readonly property int rightReserve: (barPosition === "right") ? Style.bar.sizeVertical : (frameEnabled ? frameBezel : 0)
  readonly property int bottomBarThickness: (barPosition === "bottom") ? Style.bar.sizeHorizontal : 0
  readonly property int bottomEdgeInset: bottomBarThickness > 0 ? bottomBarThickness : (frameEnabled ? frameBezel : 0)
  // Opaque and glass surfaces can reach over the bezel without darkening it:
  // the blur behind glass (hypr/glass.lua) replaces what is under it.
  readonly property bool overlapsBezel: barBackgroundMode !== "none" && barBackgroundMode !== "transparent"
  CaelestiaFrame.FrameLine { id: frameLine }
  readonly property real bottomBridge: overlapsBezel ? frameLine.overlap(bottomEdgeInset) : 0

  function parseShellConfig(raw) {
    try {
      var cfg = JSON.parse(raw || "{}")
      if (!cfg || typeof cfg !== "object") return
      if (cfg.bar && typeof cfg.bar === "object") {
        if (cfg.bar.position) root.shellBarPosition = String(cfg.bar.position)
        if (cfg.bar.background) root.shellBarBackground = String(cfg.bar.background)
      }
      var plugins = Array.isArray(cfg.plugins) ? cfg.plugins : []
      var disabled = Array.isArray(cfg.disabledPlugins) ? cfg.disabledPlugins : []
      var hasFrame = false
      for (var i = 0; i < plugins.length; i++) {
        var entry = plugins[i]
        var pid = (entry && typeof entry === "object") ? String(entry.id || "") : String(entry || "")
        if (pid === "caelestia.frame") { hasFrame = true; break }
      }
      if (hasFrame && disabled.indexOf("caelestia.frame") !== -1) hasFrame = false
      root.frameEnabled = hasFrame
    } catch (e) {}
  }

  FileView {
    id: shellConfigFile
    path: root.home + "/.config/omarchy/shell.json"
    watchChanges: true
    printErrors: false
    onLoaded: root.parseShellConfig(text())
    onFileChanged: reload()
  }

  // ----------------------------------------------------------------- Theme
  readonly property bool isLightTheme: {
    var bg = Commons.Color.bar.background
    return (0.2126 * bg.r + 0.7152 * bg.g + 0.0722 * bg.b) > 0.5
  }
  readonly property color bgBase: Commons.Color.bar.background
  readonly property color fgPrimary: Commons.Color.foreground
  readonly property color fgMuted: Util.alpha(Commons.Color.foreground, isLightTheme ? 0.60 : 0.64)
  readonly property color accent: Commons.Color.accent

  readonly property color bezelFill: {
    var base = Commons.Color.bar.background
    if (root.barBackgroundMode === "glassy")
      return Util.alpha(base, Math.min(base.a, 0.68))
    if (root.barBackgroundMode === "none" || root.barBackgroundMode === "transparent")
      return Util.alpha(Commons.Color.background, 0.78)
    return base
  }
  readonly property color bezelHairline: frameLine.bottomColor

  readonly property color cardSurface: root.barBackgroundMode === "glassy"
    ? Util.alpha(accent, 0.10)
    : Qt.tint(bgBase, Util.alpha(accent, isLightTheme ? 0.07 : 0.08))
  readonly property color cardSurfaceHigh: root.barBackgroundMode === "glassy"
    ? Util.alpha(accent, 0.18)
    : Qt.tint(bgBase, Util.alpha(accent, isLightTheme ? 0.13 : 0.14))
  readonly property color accentSoft: Util.alpha(accent, isLightTheme ? 0.17 : 0.16)
  readonly property color accentSoftHover: Util.alpha(accent, isLightTheme ? 0.27 : 0.25)
  readonly property color outlineSubtle: Util.alpha(fgPrimary, isLightTheme ? 0.12 : 0.10)
  readonly property color onAccent: {
    var a = Commons.Color.accent
    var lum = 0.2126 * a.r + 0.7152 * a.g + 0.0722 * a.b
    return lum > 0.48 ? "#14100d" : "#f8f4f0"
  }

  readonly property real bevelEarRadius: 22
  readonly property real bevelBodyRadius: 22

  // ---------------------------------------------------------------- Geometry
  readonly property int viewportWidth: panel.screen && panel.screen.width > 0 ? panel.screen.width : 1200
  readonly property int viewportHeight: panel.screen && panel.screen.height > 0 ? panel.screen.height : 675
  readonly property int deckWidth: Math.max(360, Math.min(
    Math.min(920, Math.max(520, Math.round(viewportWidth * 0.60))),
    viewportWidth - root.leftReserve - root.rightReserve - Style.space(56)))
  readonly property int stripHeight: Style.space(210)
  readonly property int pillHeight: Style.space(46)
  readonly property int deckHeight: Style.space(14) + stripHeight + Style.space(8) + pillHeight + Style.space(10)

  // ------------------------------------------------------- Wallpaper provider
  property var wallData: []
  property var thumbMap: ({})
  property var wallItems: []
  property bool wallLoading: false

  function buildWallItems() {
    var out = [{
      id: "__random__",
      name: "Random",
      subtitle: "Random wallpaper",
      thumb: "",
      badge: "",
      icon: "󰒟",
      kind: "random"
    }]
    for (var i = 0; i < wallData.length; i++) {
      var w = wallData[i]
      var thumb = thumbMap[w.id] || (w.thumbReady ? w.thumb : "")
      out.push({
        id: w.id,
        name: String(w.name || ""),
        subtitle: String(w.subtitle || ""),
        thumb: thumb || "",
        badge: w.active ? "active" : "",
        icon: "",
        path: w.path,
        kind: "wallpaper"
      })
    }
    wallItems = out
  }

  function loadWallpapers() {
    if (!listProc.running) {
      wallLoading = wallData.length === 0
      listProc.running = true
    }
  }

  function wallListFinished(raw) {
    wallLoading = false
    var parsed = []
    try { parsed = JSON.parse(String(raw || "[]")) } catch (e) { parsed = [] }
    if (!Array.isArray(parsed)) parsed = []
    wallData = parsed
    var missing = false
    for (var i = 0; i < parsed.length; i++) if (!parsed[i].thumbReady) { missing = true; break }
    buildWallItems()
    refilter(!hadSelection)
    hadSelection = true
    if (missing && !thumbsProc.running) thumbsProc.running = true
  }

  // True once the user (or the first load) has a meaningful selection to keep.
  property bool hadSelection: false

  Process {
    id: listProc
    command: ["python3", root.wallpaperScript, "list"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.wallListFinished(text)
    }
  }

  // Generates only the missing thumbnails; one JSON line per finished thumb.
  Process {
    id: thumbsProc
    command: ["python3", root.wallpaperScript, "thumbs"]
    stdout: SplitParser {
      onRead: function(line) {
        try {
          var rec = JSON.parse(line)
          if (rec && rec.id && rec.thumb) {
            root.thumbMap[rec.id] = rec.thumb
            thumbRefreshTimer.pending = true
            if (!thumbRefreshTimer.running) thumbRefreshTimer.start()
          }
        } catch (e) {}
      }
    }
    onExited: {
      thumbRefreshTimer.stop()
      if (thumbRefreshTimer.pending) thumbRefreshTimer.triggered()
    }
  }

  // Throttle: thumbs can arrive in bursts; rebuild the model at most every 200 ms.
  Timer {
    id: thumbRefreshTimer
    property bool pending: false
    interval: 200
    repeat: false
    onTriggered: {
      if (!pending) return
      pending = false
      root.buildWallItems()
      root.refilter(false)
    }
  }

  // ------------------------------------------------------- Clipboard provider
  // Data comes from scripts/clipboard.py (see its header): the display list is the
  // Omarchy history file minus entries deleted from Deck, with pinned entries first.
  // Every helper call prints the fresh list; calls are numbered and only the newest
  // answer is applied, so fast key presses never show an older state.
  property var clipData: []
  property var clipItems: []
  property bool clipLoading: false
  property bool clipConfirm: false
  property bool clipPinnedDirty: false
  property int clipSeq: 0
  readonly property int clipPinnedCount: {
    var n = 0
    for (var i = 0; i < clipData.length; i++) if (clipData[i].pinned === true) n++
    return n
  }
  readonly property bool clipConfirmActive: modeId === "clipboard" && clipConfirm && opened
  readonly property string clipConfirmText: clipPinnedCount > 0
    ? "Clear all? Enter = yes, Esc = cancel. Pinned items stay saved."
    : "Clear all? Enter = yes, Esc = cancel."
  readonly property var clipConfirmHints: [
    { key: "Enter", label: "yes", run: function() { root.clipConfirmClear() } },
    { key: "Esc", label: "cancel", run: function() { root.clipCancelConfirm() } }
  ]
  // Hints shown in the pill: the mode's own, or yes/no while confirming a clear-all.
  readonly property var pillHints: clipConfirmActive ? clipConfirmHints : (mode.hints || [])
  readonly property bool modeLoading: (modeId === "wallpaper" && wallLoading)
    || (modeId === "clipboard" && clipLoading)
    || (modeId === "theme" && themeLoading)
    || (modeId === "emoji" && emojiLoading)

  function clipLines(text) {
    return String(text || "").replace(/^(?:[ \t]*\r?\n)+/, "").replace(/\t/g, "  ")
  }

  function clipItemOf(row) {
    var key = String(row.key || "")
    var pinned = row.pinned === true
    var item = {
      id: key,
      key: key,
      pinned: pinned,
      badge: pinned ? "\uDB81\uDC03 pinned" : "",
      icon: "",
      thumb: "",
      name: "",
      subtitle: "",
      kind: "text",
      excerpt: "",
      previewImage: "",
      fileName: "",
      searchLower: ""
    }
    if (row.type === "image") {
      var imageEntry = { type: "image", mime: String(row.mime || "image/png"), capturedAt: row.capturedAt ? String(row.capturedAt) : "" }
      item.kind = "image"
      item.name = "Image"
      item.subtitle = imageEntry.capturedAt !== "" ? imageEntry.capturedAt : imageEntry.mime
      item.previewImage = String(row.path || "")
      item.searchLower = ClipboardHistory.searchableText(imageEntry).toLowerCase()
      return item
    }
    var text = String(row.text || "")
    var entry = { type: "text", text: text }
    var paths = ClipboardHistory.filePaths(entry)
    item.searchLower = ClipboardHistory.searchableText(entry).toLowerCase()
    if (paths.length > 0) {
      item.kind = "file"
      item.fileName = paths.length === 1 ? ClipboardHistory.fileName(paths[0]) : (paths.length + " files")
      item.name = item.fileName
      if (paths.length === 1) {
        var slash = paths[0].lastIndexOf("/")
        item.subtitle = slash > 0 ? paths[0].slice(0, slash) : "/"
        if (ClipboardHistory.isImagePath(paths[0])) item.previewImage = paths[0]
      } else {
        item.subtitle = ClipboardHistory.fileName(paths[0]) + ", ..."
      }
      return item
    }
    var lines = Number(row.lines) || 1
    var length = Number(row.length) || text.length
    var cleaned = clipLines(text)
    item.kind = "text"
    item.name = "Text"
    item.subtitle = (lines > 1 ? (lines + " lines, ") : "") + length + (length === 1 ? " char" : " chars")
    item.excerpt = cleaned.length > 600 ? (cleaned.slice(0, 600) + "...") : cleaned
    return item
  }

  function buildClipItems() {
    var out = []
    for (var i = 0; i < clipData.length; i++) out.push(clipItemOf(clipData[i]))
    clipItems = out
  }

  function clipListFinished(raw, seq) {
    if (seq !== clipSeq) return
    clipLoading = false
    var parsed = null
    try { parsed = JSON.parse(String(raw || "")) } catch (e) { parsed = null }
    if (!parsed || !Array.isArray(parsed.entries)) {
      console.warn("muham.deck clipboard: unreadable list from helper:", String(raw || "").slice(0, 200))
      return
    }
    var entries = parsed.entries
    // While the drawer stays open after the initial load, keep the user's current
    // card positions intact (pinning/unpinning stays in place until close & reopen).
    if (hadSelection && root.opened && modeId === "clipboard") {
      var byKey = {}
      for (var j = 0; j < entries.length; j++) byKey[String(entries[j].key || "")] = entries[j]
      var preserved = []
      var seenKeys = {}
      for (var k = 0; k < clipData.length; k++) {
        var ck = String(clipData[k].key || "")
        if (byKey[ck]) {
          preserved.push(byKey[ck])
          seenKeys[ck] = true
        }
      }
      for (var m = 0; m < entries.length; m++) {
        var ek = String(entries[m].key || "")
        if (!seenKeys[ek]) preserved.push(entries[m])
      }
      entries = preserved
    }
    var sameRows = entries.length === clipData.length
    if (sameRows) {
      for (var i = 0; i < entries.length; i++) {
        if (String(entries[i].key || "") !== String(clipData[i].key || "")
            || (entries[i].pinned === true) !== (clipData[i].pinned === true)) {
          sameRows = false
          break
        }
      }
    }
    clipData = entries
    if (sameRows && clipItems.length === entries.length) {
      hadSelection = true
      return
    }
    buildClipItems()
    if (modeId !== "clipboard") return
    refilter(!hadSelection)
    hadSelection = true
  }

  // One helper call (list / delete / pin / clear). The Process object is created per
  // call so overlapping calls cannot clobber each other's output.
  function clipRun(args) {
    var seq = ++clipSeq
    clipProcComponent.createObject(root, { command: ["python3", root.clipboardScript].concat(args), seq: seq })
  }

  function loadClipboard() {
    if (clipPinnedDirty) {
      clipPinnedDirty = false
      clipData = []
      clipItems = []
      items = []
    }
    clipLoading = clipData.length === 0
    clipRun(["list"])
  }

  function clipDeleteCurrent() {
    var it = currentItem
    if (!it) return
    var idx = currentIndex
    clipData = clipData.filter(function(r) { return r.key !== it.key })
    buildClipItems()
    var nextItems = filterBaseItems(mode.items(), queryText)
    var nextIdx = Math.max(0, Math.min(idx, nextItems.length - 1))
    items = nextItems
    viewSetIndex(nextIdx)
    clipRun(["delete", it.key])
  }

  function clipTogglePin() {
    var it = currentItem
    if (!it) return
    clipPinnedDirty = true
    var nextPinned = !it.pinned
    var updated = []
    for (var i = 0; i < clipData.length; i++) {
      var r = clipData[i]
      if (r.key === it.key) {
        var copy = Object.assign({}, r, { pinned: nextPinned })
        updated.push(copy)
      } else {
        updated.push(r)
      }
    }
    clipData = updated
    buildClipItems()
    refilter(false)
    clipRun(["pin", it.key])
  }

  function clipBeginClear() {
    if (clipData.length === clipPinnedCount) return
    clipConfirm = true
    clipConfirmTimer.restart()
  }

  function clipCancelConfirm() {
    clipConfirm = false
    clipConfirmTimer.stop()
  }

  function clipConfirmClear() {
    clipCancelConfirm()
    clipData = clipData.filter(function(r) { return r.pinned === true })
    buildClipItems()
    refilter(true)
    clipRun(["clear"])
  }

  // Paste goes to the window that was focused before the Deck opened: close the
  // drawer first (drops the exclusive keyboard focus), the helper resolves the
  // entry's CURRENT history index by key and only then types Shift+Insert.
  function clipPaste(item) {
    if (!item || !item.key) return
    var argv = [root.clipboardScript]
    if (root.dryRun) argv.push("--dry-run")
    argv.push("paste", String(item.key))
    console.log("muham.deck clipboard paste:", JSON.stringify(argv))
    root.dismiss()
    Util.execArgv(argv)
  }

  function clipModifierOnly(key) {
    return key === Qt.Key_Shift || key === Qt.Key_Control || key === Qt.Key_Alt
      || key === Qt.Key_Meta || key === Qt.Key_AltGr || key === Qt.Key_CapsLock
      || key === Qt.Key_NumLock || key === Qt.Key_ScrollLock
  }

  function clipHandleKey(event) {
    var key = event.key
    var mods = event.modifiers & ~Qt.KeypadModifier
    if (root.clipConfirm) {
      if (root.clipModifierOnly(key)) return true
      if ((key === Qt.Key_Return || key === Qt.Key_Enter) && !event.isAutoRepeat) root.clipConfirmClear()
      else root.clipCancelConfirm()
      return true
    }
    if (key === Qt.Key_Delete) {
      if (mods === Qt.ShiftModifier) {
        if (!event.isAutoRepeat) root.clipBeginClear()
        return true
      }
      if (mods === Qt.NoModifier) {
        if (!event.isAutoRepeat) root.clipDeleteCurrent()
        return true
      }
      return false
    }
    if (key === Qt.Key_Tab && mods === Qt.NoModifier) {
      if (!event.isAutoRepeat) root.clipTogglePin()
      return true
    }
    if (key === Qt.Key_Backtab) return true
    return false
  }

  onOpenedChanged: if (!opened) clipCancelConfirm()

  Timer {
    id: clipConfirmTimer
    interval: 3000
    repeat: false
    onTriggered: root.clipConfirm = false
  }

  Component {
    id: clipProcComponent

    QtObject {
      id: clipCall
      property int seq: 0
      property var command: []

      property Process proc: Process {
        command: clipCall.command
        running: true

        stdout: StdioCollector {
          waitForEnd: true
          onStreamFinished: root.clipListFinished(text, clipCall.seq)
        }
        stderr: StdioCollector {
          waitForEnd: true
          onStreamFinished: if (text.trim() !== "") console.warn("muham.deck clipboard:", text.trim())
        }
        onExited: function(exitCode) {
          if (exitCode !== 0) console.warn("muham.deck clipboard: helper exited with code", exitCode)
          reapTimer.start()
        }
      }

      // Destroyed late so the collectors above have delivered their text.
      property Timer reaper: Timer {
        id: reapTimer
        interval: 3000
        repeat: false
        onTriggered: clipCall.destroy()
      }
    }
  }

  Component {
    id: clipCardComponent
    ClipboardCard {}
  }

  Component {
    id: themeCardComponent
    ThemeCard {}
  }

  // ----------------------------------------------------------- Theme provider
  property var themeData: []
  property var themeThumbMap: ({})
  property var themeItems: []
  property bool themeLoading: false

  function buildThemeItems() {
    var out = []
    for (var i = 0; i < themeData.length; i++) {
      var t = themeData[i]
      var thumb = themeThumbMap[t.id] || (t.thumbReady ? t.thumb : "")
      out.push({
        id: String(t.id || ""),
        slug: String(t.slug || t.id || ""),
        name: String(t.name || ""),
        subtitle: String(t.subtitle || ""),
        thumb: thumb || "",
        preview: String(t.preview || ""),
        badge: t.active ? "active" : "",
        bg: String(t.bg || ""),
        accent: String(t.accent || ""),
        fg: String(t.fg || ""),
        swatches: Array.isArray(t.swatches) ? t.swatches : [],
        searchLower: (String(t.name || "") + " " + String(t.slug || "") + " " + String(t.subtitle || "")).toLowerCase()
      })
    }
    themeItems = out
  }

  function loadThemes() {
    if (!themeListProc.running) {
      themeLoading = themeData.length === 0
      themeListProc.running = true
    }
  }

  function themeListFinished(raw) {
    themeLoading = false
    var parsed = []
    try { parsed = JSON.parse(String(raw || "[]")) } catch (e) { parsed = [] }
    if (!Array.isArray(parsed)) parsed = []
    themeData = parsed
    var missing = false
    for (var i = 0; i < parsed.length; i++) {
      if (parsed[i].preview && !parsed[i].thumbReady) { missing = true; break }
    }
    buildThemeItems()
    if (modeId !== "theme") return
    refilter(!hadSelection)
    hadSelection = true
    if (missing && !themeThumbsProc.running) themeThumbsProc.running = true
  }

  Process {
    id: themeListProc
    command: ["python3", root.themeScript, "list"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.themeListFinished(text)
    }
  }

  Process {
    id: themeThumbsProc
    command: ["python3", root.themeScript, "thumbs"]
    stdout: SplitParser {
      onRead: function(line) {
        try {
          var rec = JSON.parse(line)
          if (rec && rec.id && rec.thumb) {
            root.themeThumbMap[rec.id] = rec.thumb
            themeThumbRefreshTimer.pending = true
            if (!themeThumbRefreshTimer.running) themeThumbRefreshTimer.start()
          }
        } catch (e) {}
      }
    }
    onExited: {
      themeThumbRefreshTimer.stop()
      if (themeThumbRefreshTimer.pending) themeThumbRefreshTimer.triggered()
    }
  }

  Timer {
    id: themeThumbRefreshTimer
    property bool pending: false
    interval: 200
    repeat: false
    onTriggered: {
      if (!pending) return
      pending = false
      root.buildThemeItems()
      if (root.modeId === "theme") root.refilter(false)
    }
  }

  function applyTheme(item) {
    if (!item || !item.slug) return
    var argv = ["python3", root.themeScript]
    if (root.dryRun) argv.push("--dry-run")
    argv.push("apply", String(item.slug))
    console.log("muham.deck theme apply:", JSON.stringify(argv))
    root.dismiss()
    Util.execArgv(argv)
  }

  // ----------------------------------------------------------- Emoji provider
  property var emojiData: []
  property bool emojiLoaded: false
  property bool emojiLoading: false

  function parseEmojiCatalog(raw) {
    var parsed = EmojiSearch.parseEmojis(raw)
    var out = []
    for (var i = 0; i < parsed.length; i++) {
      var item = parsed[i]
      if (!item || !item.e) continue
      var kw = String(item.k || "")
      out.push({
        id: String(i) + ":" + String(item.e),
        e: String(item.e),
        k: kw,
        name: kw,
        searchLower: kw.toLowerCase()
      })
    }
    emojiData = out
    emojiLoaded = true
    emojiLoading = false
    if (modeId === "emoji") {
      refilter(!hadSelection)
      hadSelection = true
    }
  }

  function loadEmojis() {
    if (emojiLoaded) return
    emojiLoading = emojiData.length === 0
    emojiFile.reload()
  }

  FileView {
    id: emojiFile
    path: root.emojiDataPath
    printErrors: false
    onLoaded: root.parseEmojiCatalog(text())
    onLoadFailed: {
      root.emojiLoading = false
      console.warn("muham.deck emoji: failed to load", root.emojiDataPath)
    }
  }

  function applyEmoji(item) {
    if (!item || !item.e) return
    var argv = [root.emojiScript]
    if (root.dryRun) argv.push("--dry-run")
    argv.push("--", String(item.e))
    console.log("muham.deck emoji insert:", JSON.stringify(argv))
    root.dismiss()
    Util.execArgv(argv)
  }

  function emojiHandleKey(event) {
    switch (event.key) {
    case Qt.Key_Up:
      emojiGrid.up()
      return true
    case Qt.Key_Down:
      emojiGrid.down()
      return true
    case Qt.Key_PageUp:
      emojiGrid.pageUp()
      return true
    case Qt.Key_PageDown:
      emojiGrid.pageDown()
      return true
    default:
      return false
    }
  }

  // ----------------------------------------------------------- View helpers
  function viewNext() {
    if (isGridMode) emojiGrid.next()
    else strip.next()
  }
  function viewPrevious() {
    if (isGridMode) emojiGrid.previous()
    else strip.previous()
  }
  function viewFirst() {
    if (isGridMode) emojiGrid.first()
    else strip.first()
  }
  function viewLast() {
    if (isGridMode) emojiGrid.last()
    else strip.last()
  }
  function viewSetIndex(idx) {
    if (isGridMode) emojiGrid.currentIndex = idx
    else strip.currentIndex = idx
  }

  // -------------------------------------------------------------- Filtering
  function filterBaseItems(base, query) {
    var q = String(query || "").trim().toLowerCase()
    if (q === "") return base
    var out = []
    for (var i = 0; i < base.length; i++) {
      var hay = base[i].searchLower !== undefined
        ? base[i].searchLower
        : (String(base[i].name || "") + " " + String(base[i].subtitle || "")).toLowerCase()
      if (hay.indexOf(q) !== -1) out.push(base[i])
    }
    return out
  }

  function refilter(resetSelection) {
    var base = mode.items()
    var q = queryText.trim().toLowerCase()
    var out = filterBaseItems(base, q)
    var keepId = (!resetSelection && currentItem) ? currentItem.id : ""
    items = out
    var idx = 0
    if (keepId !== "") {
      for (var k = 0; k < out.length; k++) if (out[k].id === keepId) { idx = k; break }
    } else if (resetSelection && q === "") {
      if (mode.defaultIndex) idx = mode.defaultIndex(out)
      else if (mode.preferActive) {
        for (var j = 0; j < out.length; j++) if (out[j].badge === "active") { idx = j; break }
      }
    }
    viewSetIndex(Math.max(0, Math.min(idx, out.length - 1)))
  }

  property bool suppressQueryRefilter: false
  onQueryTextChanged: if (!suppressQueryRefilter) refilter(true)

  // ----------------------------------------------------------------- Actions
  function applyArgv(extra) {
    var argv = [root.applyScript]
    if (root.dryRun) argv.push("--dry-run")
    argv = argv.concat(extra)
    console.log("muham.deck apply:", JSON.stringify(argv))
    Util.execArgv(argv)
  }

  function applyWallpaper(item) {
    if (!item) return
    if (item.kind === "random" || item.id === "__random__") root.applyArgv(["--random"])
    else if (item.path) root.applyArgv([String(item.path)])
    else return
    root.dismiss()
  }

  function applyMode(which) {
    root.applyArgv(["--mode", which])
    root.dismiss()
  }

  function activateCurrent() {
    if (currentItem) mode.activate(currentItem)
  }

  // --------------------------------------------------------------- Lifecycle
  function open(modeName, payloadJson) {
    if (root.sessionLocked) return
    var name = String(modeName || "wallpaper")
    if (!modes[name]) name = "wallpaper"
    var query = ""
    var dry = Quickshell.env("DECK_DRY_RUN") === "1"
    if (payloadJson) {
      try {
        var parsed = JSON.parse(String(payloadJson))
        if (parsed && typeof parsed.query === "string") query = parsed.query.slice(0, 120)
        if (parsed && parsed.dryRun === true) dry = true
      } catch (e) {}
    }
    root.dryRun = dry
    var changedMode = root.modeId !== name
    root.modeId = name
    suppressQueryRefilter = true
    searchInput.text = query
    root.queryText = query
    suppressQueryRefilter = false
    hadSelection = false
    if (name === "clipboard" && clipPinnedDirty) {
      clipPinnedDirty = false
      clipData = []
      clipItems = []
    }
    var snapStrip = !isGridMode && (!root.opened || changedMode)
    if (snapStrip) strip.suppressPosAnim = true
    try {
      root.refilter(true)
    } finally {
      if (snapStrip) strip.setCurrentIndexImmediate(strip.currentIndex)
    }
    root.mode.onOpen()
    root.opened = true
    Qt.callLater(function() {
      searchInput.forceActiveFocus()
      searchInput.cursorPosition = searchInput.text.length
    })
  }

  function close() {
    root.opened = false
  }

  function dismiss() {
    root.opened = false
    if (root.shell && typeof root.shell.hide === "function")
      root.shell.hide((root.manifest && root.manifest.id) || "muham.deck")
  }

  function toggle(modeName, payloadJson) {
    var name = String(modeName || "wallpaper")
    if (root.opened && root.modeId === name) root.dismiss()
    else root.open(name, payloadJson)
  }

  onSessionLockedChanged: {
    if (sessionLocked && root.opened) root.dismiss()
  }

  // `open` and `toggle` take both arguments because the shell socket matches the
  // exact argument count; the *Mode variants cover the payload-less form.
  ShellIpc {
    target: "muham-deck"

    function open(mode: string, payloadJson: string): string {
      root.open(mode, payloadJson)
      return "ok"
    }

    function openMode(mode: string): string {
      root.open(mode, "")
      return "ok"
    }

    function toggle(mode: string, payloadJson: string): string {
      root.toggle(mode, payloadJson)
      return "ok"
    }

    function toggleMode(mode: string): string {
      root.toggle(mode, "")
      return "ok"
    }

    function close(): string {
      root.dismiss()
      return "ok"
    }

    function state(): string {
      return root.opened ? ("open " + root.modeId) : "closed"
    }

    // Dev only: what the clipboard strip currently shows.
    function clipState(): string {
      var it = root.currentItem
      return JSON.stringify({
        opened: root.opened, mode: root.modeId, query: root.queryText, shown: root.items.length,
        total: root.clipData.length, pinned: root.clipPinnedCount, index: root.currentIndex,
        key: it ? it.key : "", kind: it ? it.kind : "", confirm: root.clipConfirmActive, dryRun: root.dryRun
      })
    }

    // Dev only: inspect any Deck mode state.
    function deckState(): string {
      var it = root.currentItem
      return JSON.stringify({
        opened: root.opened, mode: root.modeId, query: root.queryText, shown: root.items.length,
        index: root.currentIndex, itemId: it ? String(it.id || "") : "",
        itemName: it ? String(it.name || it.e || "") : "",
        dryRun: root.dryRun
      })
    }

    // Dev only: fake a workspace cycle (no keys held) and stop it again.
    function previewStack(listCsv: string, index: string): string {
      root.devPreviewStack(listCsv, index)
      return "ok"
    }

    // Dev only: fake a window cycle on the focused monitor without holding any key.
    function previewWindowStack(): string {
      root.devPreviewWindowStack()
      return "ok"
    }

    function previewStop(): string {
      root.endStackCycle()
      return "ok"
    }

    // Dev only: forget the last seen seq (after hand-written test files).
    function stackReset(): string {
      root.endStackCycle()
      root.stackLastSeq = -1
      root.winStackLastSeq = -1
      stackFile.reload()
      winStackFile.reload()
      return "ok"
    }

    function stackState(): string {
      return JSON.stringify({
        kind: root.stackKind, cycling: root.stackCycling, revealed: root.stackRevealed, visible: root.stackVisible,
        monitor: root.stackMonitor, list: root.stackList, index: root.stackIndex,
        seq: root.stackKind === "window" ? root.winStackLastSeq : root.stackLastSeq, fake: root.stackFake
      })
    }
  }

  // -------------------------------------- Workspace & Window cycle (SUPER/ALT+TAB)
  // workspace-stack.lua publishes to $XDG_RUNTIME_DIR/omarchy-deck-stack.json.
  // window-stack.lua publishes to $XDG_RUNTIME_DIR/omarchy-deck-window-stack.json.
  // While a cycle lasts longer than stackRevealMs, a second, input-less overlay
  // window (stackPanel) shows one preview card per workspace or window of the
  // snapshot. The Lua side stays the brain: this only mirrors its selection.
  readonly property string stackPath: Quickshell.env("XDG_RUNTIME_DIR") + "/omarchy-deck-stack.json"
  readonly property string winStackPath: Quickshell.env("XDG_RUNTIME_DIR") + "/omarchy-deck-window-stack.json"
  readonly property int stackRevealMs: 150
  readonly property int stackStaleMs: 10000
  property string stackKind: "workspace"
  property real stackLastSeq: -1
  property real winStackLastSeq: -1
  property bool stackCycling: false
  property bool stackRevealed: false
  // Set by the dev-only previewStack() IPC; any real state write takes over.
  property bool stackFake: false
  property string stackMonitor: ""
  property var stackList: []
  property var winStackMeta: []
  property string stackStart: ""
  property int stackIndex: 0
  property var stackItems: []
  property string stackKey: ""
  property real stackAspect: 16 / 9
  property int stackRevision: 0
  property var chromeProfiles: ({})

  function refreshChromeProfiles() {
    if (!chromeProfilesProc.running) chromeProfilesProc.running = true
  }

  function chromeProfilesFinished(raw) {
    var parsed = null
    try { parsed = JSON.parse(String(raw || "{}")) } catch (e) { parsed = null }
    if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) {
      root.chromeProfiles = parsed
    }
  }

  Process {
    id: chromeProfilesProc
    command: ["python3", root.chromeProfilesScript]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.chromeProfilesFinished(text)
    }
  }

  readonly property bool stackVisible: stackCycling && stackRevealed && !opened && !sessionLocked

  readonly property var stackScreen: {
    for (var i = 0; i < Quickshell.screens.length; i++)
      if (Quickshell.screens[i].name === stackMonitor) return Quickshell.screens[i]
    return null
  }

  function normAddr(addr) {
    return String(addr || "").trim().toLowerCase().replace(/^0x/, "")
  }

  function appDisplayName(cls) {
    var appId = String(cls || "").trim()
    if (appId === "") return ""
    var _rev = DesktopEntries.applications.values.length
    var entry = DesktopEntries.heuristicLookup(appId)
    if (entry && entry.name) return String(entry.name)
    var tail = appId.split(".").pop() || appId
    return tail.charAt(0).toUpperCase() + tail.slice(1)
  }

  function monitorAspect(name) {
    var mons = Hyprland.monitors.values
    var m = null
    for (var i = 0; i < mons.length; i++) if (mons[i].name === name) { m = mons[i]; break }
    if (!m) m = Hyprland.focusedMonitor
    var o = m ? m.lastIpcObject : null
    var a = (o && o.width > 0 && o.height > 0) ? o.width / o.height : 16 / 9
    return Math.max(1.0, Math.min(2.4, a))
  }

  function workspaceLabel(id) {
    var wss = Hyprland.workspaces.values
    for (var i = 0; i < wss.length; i++) if (wss[i].id === id) return String(wss[i].name || id)
    return String(id)
  }

  // Label of the workspace's most recently focused window. The wording follows
  // displayText in caelestia.active-window (the left bar); keep the two in step.
  function workspaceActiveLabel(id) {
    var tls = Hyprland.toplevels.values
    var best = null
    var bestRank = Infinity
    for (var i = 0; i < tls.length; i++) {
      var o = tls[i].lastIpcObject
      if (!o || !o.workspace || o.workspace.id !== id || o.mapped === false || o.hidden === true) continue
      var rank = o.focusHistoryID === undefined ? 1e6 : o.focusHistoryID
      if (rank < bestRank) { best = tls[i]; bestRank = rank }
    }
    if (!best) return "Desktop"

    var appId = String(best.lastIpcObject["class"] || "").trim()
    var title = String(best.title || best.lastIpcObject.title || "").trim()
    var appName = appDisplayName(appId)
    if (title !== "" && appName !== "")
      return title.toLowerCase().indexOf(appName.toLowerCase()) !== -1 ? title : appName + " — " + title
    return title || appName || "Window"
  }

  function windowSubtitle(item) {
    if (!item) return ""
    var target = normAddr(item.windowAddress)
    if (target !== "") {
      var tls = Hyprland.toplevels.values
      for (var i = 0; i < tls.length; i++) {
        var t = tls[i]
        if (!t) continue
        var o = t.lastIpcObject
        if (normAddr(t.address) === target || (o && normAddr(o.address) === target)) {
          var liveTitle = String(t.title || (o && o.title) || "").trim()
          if (liveTitle !== "") return liveTitle
          break
        }
      }
    }
    return String(item.fallbackTitle || "")
  }

  function buildStackItems() {
    var asp = monitorAspect(stackMonitor)
    var out = []
    var startNum = Number(stackStart)
    for (var i = 0; i < stackList.length; i++) {
      var id = stackList[i]
      out.push({
        id: "ws" + id,
        name: workspaceLabel(id),
        badge: id === startNum ? "active" : "",
        workspaceId: id,
        monitorName: stackMonitor,
        aspect: asp
      })
    }
    stackAspect = asp
    stackItems = out
  }

  function buildWindowStackItems() {
    var asp = monitorAspect(stackMonitor)
    var startNorm = normAddr(stackStart)
    var tls = Hyprland.toplevels.values
    var byAddr = ({})
    for (var k = 0; k < tls.length; k++) {
      var t = tls[k]
      if (!t) continue
      var na = normAddr(t.address)
      if (na !== "") byAddr[na] = t
    }
    var out = []
    for (var i = 0; i < winStackMeta.length; i++) {
      var m = winStackMeta[i]
      var addr = String(m.address || "")
      var nAddr = normAddr(addr)
      var liveTl = byAddr[nAddr]
      var o = liveTl ? liveTl.lastIpcObject : null
      var cls = (o && o["class"]) ? String(o["class"]) : String(m.cls || "")
      var title = (liveTl && liveTl.title) ? String(liveTl.title)
        : ((o && o.title) ? String(o.title) : String(m.title || ""))
      var name = appDisplayName(cls) || title || "Window"
      out.push({
        id: "win:" + nAddr,
        name: name,
        badge: (startNorm !== "" && nAddr === startNorm) ? "active" : "",
        windowAddress: addr,
        windowClass: cls,
        fallbackTitle: title,
        aspect: asp
      })
    }
    stackAspect = asp
    stackItems = out
  }

  // Rebuilds the model only when the frozen snapshot changed; plain steps just
  // move the selection so the preview cards are not recreated on every Tab.
  function setStackState(monitor, list, index, start, snapImmediate) {
    var key = "ws|" + monitor + "|" + list.join(",") + "|" + start
    stackMonitor = monitor
    stackList = list
    stackStart = String(start)
    if (key !== stackKey) {
      stackKey = key
      buildStackItems()
    }
    stackKind = "workspace"
    stackIndex = Math.max(0, Math.min(list.length - 1, index))
    if (snapImmediate) stackStrip.setCurrentIndexImmediate(stackIndex)
    else stackStrip.currentIndex = stackIndex
  }

  function setWindowStackState(monitor, metaList, index, startAddr, snapImmediate) {
    var addrs = []
    for (var i = 0; i < metaList.length; i++) addrs.push(normAddr(metaList[i].address))
    var key = "win|" + monitor + "|" + addrs.join(",") + "|" + normAddr(startAddr)
    stackMonitor = monitor
    stackList = addrs
    winStackMeta = metaList
    stackStart = String(startAddr || "")
    if (key !== stackKey) {
      stackKey = key
      buildWindowStackItems()
    }
    stackKind = "window"
    stackIndex = Math.max(0, Math.min(metaList.length - 1, index))
    if (snapImmediate) stackStrip.setCurrentIndexImmediate(stackIndex)
    else stackStrip.currentIndex = stackIndex
  }

  function endStackCycle() {
    stackRevealTimer.stop()
    stackCycling = false
    stackRevealed = false
    stackFake = false
  }

  function handleStackText(raw, sourceKind) {
    var kind = sourceKind === "window" ? "window" : "workspace"
    var st = null
    try { st = JSON.parse(String(raw || "")) } catch (e) { st = null }
    if (!st || typeof st !== "object" || typeof st.seq !== "number") {
      if (!stackFake && root.stackKind === kind) endStackCycle()
      return
    }
    if (kind === "window") {
      if (st.seq <= winStackLastSeq) return
      winStackLastSeq = st.seq
    } else {
      if (st.seq <= stackLastSeq) return
      stackLastSeq = st.seq
    }

    var stale = typeof st.ts === "number" && st.ts > 0 && (Date.now() - st.ts) > stackStaleMs
    if (st.phase !== "cycling" || stale) {
      if (root.stackKind === kind || !root.stackCycling) endStackCycle()
      return
    }

    if (kind === "window") {
      var meta = []
      if (Array.isArray(st.items) && st.items.length > 0) {
        for (var i = 0; i < st.items.length; i++) {
          var it = st.items[i]
          if (it && it.address) {
            meta.push({
              address: String(it.address),
              cls: String(it.cls || ""),
              title: String(it.title || "")
            })
          }
        }
      } else if (Array.isArray(st.list)) {
        for (var j = 0; j < st.list.length; j++) {
          var a = String(st.list[j] || "")
          if (a !== "") meta.push({ address: a, cls: "", title: "" })
        }
      }
      if (meta.length === 0) {
        if (root.stackKind === "window") endStackCycle()
        return
      }
      var wasWinCycling = root.stackCycling && root.stackKind === "window"
      stackFake = false
      if (!wasWinCycling) {
        Hyprland.refreshToplevels()
        root.refreshChromeProfiles()
        stackCycling = true
        stackRevealed = false
        stackRevision++
        stackRevealTimer.restart()
      }
      var startAddr = st.startWindow ? String(st.startWindow) : meta[0].address
      setWindowStackState(String(st.monitor || ""), meta, Math.round(Number(st.index) || 0), startAddr, !wasWinCycling)
      return
    }

    var list = []
    if (Array.isArray(st.list))
      for (var k = 0; k < st.list.length; k++) {
        var n = Number(st.list[k])
        if (isFinite(n)) list.push(n)
      }
    if (list.length === 0) {
      if (root.stackKind === "workspace") endStackCycle()
      return
    }
    var wasWsCycling = root.stackCycling && root.stackKind === "workspace"
    stackFake = false
    if (!wasWsCycling) {
      root.refreshChromeProfiles()
      stackCycling = true
      stackRevealed = false
      stackRevision++
      stackRevealTimer.restart()
    }
    setStackState(String(st.monitor || ""), list, Math.round(Number(st.index) || 0), Math.round(Number(st.startWorkspace) || list[0]), !wasWsCycling)
  }

  // Dev hook: fake a workspace cycle on the focused monitor without holding any key.
  function devPreviewStack(listCsv, index) {
    var list = []
    var parts = String(listCsv || "").split(",")
    for (var i = 0; i < parts.length; i++) {
      var n = parseInt(parts[i], 10)
      if (isFinite(n)) list.push(n)
    }
    if (list.length === 0) return
    var mon = Hyprland.focusedMonitor ? String(Hyprland.focusedMonitor.name) : ""
    var wasWs = stackCycling && stackKind === "workspace"
    if (!wasWs) stackRevision++
    refreshChromeProfiles()
    stackFake = true
    stackCycling = true
    stackRevealTimer.stop()
    stackRevealed = true
    setStackState(mon, list, parseInt(index, 10) || 0, list[0], !wasWs)
  }

  // Dev hook: fake a window cycle on the active workspace without holding any key.
  function devPreviewWindowStack() {
    Hyprland.refreshToplevels()
    var mon = Hyprland.focusedMonitor
    var monName = mon ? String(mon.name) : ""
    var wsId = mon && mon.activeWorkspace ? mon.activeWorkspace.id : -1
    var tls = Hyprland.toplevels.values
    var meta = []
    for (var i = 0; i < tls.length; i++) {
      var t = tls[i]
      var o = t ? t.lastIpcObject : null
      if (!o || !o.workspace || o.mapped === false || o.hidden === true) continue
      if (wsId > 0 && o.workspace.id !== wsId) continue
      meta.push({
        address: String(t.address || ""),
        cls: String(o["class"] || ""),
        title: String(t.title || o.title || ""),
        rank: o.focusHistoryID === undefined ? 1e6 : o.focusHistoryID
      })
    }
    meta.sort(function(a, b) { return a.rank - b.rank })
    if (meta.length === 0) return
    var wasWin = stackCycling && stackKind === "window"
    if (!wasWin) stackRevision++
    refreshChromeProfiles()
    stackFake = true
    stackCycling = true
    stackRevealTimer.stop()
    stackRevealed = true
    setWindowStackState(monName, meta, meta.length > 1 ? 1 : 0, meta[0].address, !wasWin)
  }

  Timer {
    id: stackRevealTimer
    interval: root.stackRevealMs
    repeat: false
    onTriggered: if (root.stackCycling) root.stackRevealed = true
  }

  FileView {
    id: stackFile
    path: root.stackPath
    watchChanges: true
    printErrors: false
    onLoaded: root.handleStackText(text(), "workspace")
    onLoadFailed: if (!root.stackFake && root.stackKind === "workspace") root.endStackCycle()
    // Atomic rename replacement and first creation are both reported by the
    // watcher (verified); the poll below is only a safety net during a cycle.
    onFileChanged: reload()
  }

  FileView {
    id: winStackFile
    path: root.winStackPath
    watchChanges: true
    printErrors: false
    onLoaded: root.handleStackText(text(), "window")
    onLoadFailed: if (!root.stackFake && root.stackKind === "window") root.endStackCycle()
    onFileChanged: reload()
  }

  Timer {
    interval: 100
    repeat: true
    running: root.stackCycling && root.stackKind === "workspace" && !root.stackFake
    onTriggered: stackFile.reload()
  }

  Timer {
    interval: 100
    repeat: true
    running: root.stackCycling && root.stackKind === "window" && !root.stackFake
    onTriggered: winStackFile.reload()
  }

  Component {
    id: stackCardComponent

    Item {
      id: stackCard
      required property var modelData
      required property int index
      required property bool isCurrent
      required property real cardWidth
      required property real cardHeight

      WorkspacePreview {
        id: stackPreview
        anchors.fill: parent
        workspaceId: (stackCard.modelData && stackCard.modelData.workspaceId !== undefined) ? stackCard.modelData.workspaceId : 0
        monitorName: (stackCard.modelData && stackCard.modelData.monitorName) ? String(stackCard.modelData.monitorName) : ""
        chromeProfiles: root.chromeProfiles
        hasTopRightBadge: (stackCard.modelData && stackCard.modelData.badge) ? String(stackCard.modelData.badge) !== "" : false
        aspect: (stackCard.modelData && stackCard.modelData.aspect) ? stackCard.modelData.aspect : (16 / 9)
        live: stackPanel.shown
        revision: root.stackRevision
      }

      Text {
        textFormat: Text.PlainText
        anchors.centerIn: parent
        visible: stackPreview.windowCount === 0
        text: (stackCard.modelData && stackCard.modelData.workspaceId !== undefined) ? String(stackCard.modelData.workspaceId) : ""
        font.family: Style.font.family
        font.pixelSize: Math.round(stackCard.cardHeight * 0.5)
        font.weight: Font.DemiBold
        color: Util.alpha(root.fgPrimary, 0.30)
      }
    }
  }

  Component {
    id: winCardComponent

    Item {
      id: winCard
      required property var modelData
      required property int index
      required property bool isCurrent
      required property real cardWidth
      required property real cardHeight

      WindowPreview {
        anchors.fill: parent
        windowAddress: winCard.modelData ? String(winCard.modelData.windowAddress || "") : ""
        windowClass: winCard.modelData ? String(winCard.modelData.windowClass || "") : ""
        windowTitle: winCard.modelData ? String(winCard.modelData.fallbackTitle || "") : ""
        chromeProfiles: root.chromeProfiles
        hasTopRightBadge: (winCard.modelData && winCard.modelData.badge) ? String(winCard.modelData.badge) !== "" : false
        aspect: winCard.modelData ? winCard.modelData.aspect : 16 / 9
        live: stackPanel.shown
        revision: root.stackRevision
      }
    }
  }

  // Bezel-matched drawer body with concave ears that merge into a bottom bezel,
  // plus the 1px inner accent hairline matching caelestia.frame. Shared by the
  // search drawer and the workspace-cycle drawer.
  component BezelShape: Shape {
    id: sh
    property real yPad: 1
    property real earRadius: 22
    property real bodyRadius: 22
    property real bodyW: 0
    property real bodyH: 0
    property real bridge: 0
    property real slideProgress: 1.0
    property color bezelColor: "black"
    property color hairColor: "transparent"
    readonly property real totalW: bodyW + earRadius * 2

    antialiasing: true
    preferredRendererType: Shape.CurveRenderer

    readonly property real visH: Math.max(0, bodyH * slideProgress)
    readonly property real yEdge: yPad + bodyH
    readonly property real yTop: yEdge - visH
    readonly property real yBottom: yEdge + bridge
    readonly property real xLeft: earRadius
    readonly property real xRight: earRadius + bodyW

    readonly property real maxE: earRadius
    readonly property real maxB: Math.min(bodyRadius, bodyW / 2)
    readonly property real s: Math.min(1.0, Math.max(0.0, visH / Math.max(1.0, maxE + maxB)))
    readonly property real u: s * s * (3.0 - 2.0 * s)
    readonly property real earH: s < 1.0 ? (visH * maxE / Math.max(1.0, maxE + maxB)) : maxE
    readonly property real bodyHCur: s < 1.0 ? (visH * maxB / Math.max(1.0, maxE + maxB)) : maxB
    readonly property real yEarEnd: yEdge - earH
    readonly property real yBodyStart: yTop + bodyHCur

    readonly property real kd: 0.05228475
    readonly property real c1Ratio: 0.5 + kd * u
    readonly property real c2Off: 0.25 * (1.0 - u)
    readonly property real c2Along: 0.5 - kd * u
    readonly property real eDx1: maxE * (1.0 - c1Ratio)
    readonly property real eDx2: maxE * c2Off
    readonly property real eDy2: earH * c2Along
    readonly property real bDx1: maxB * c2Off
    readonly property real bDy1: bodyHCur * c2Along
    readonly property real bDx2: maxB * (1.0 - c1Ratio)
    readonly property real hairNx: 0.5 * u
    readonly property real hairNyMid: 0.5 * (1.0 - u)

    // Bezel-matched body with liquid concave ears pinned to the bottom bezel
    ShapePath {
      fillRule: ShapePath.WindingFill
      strokeColor: "transparent"
      strokeWidth: 0
      fillColor: bezelColor

      Behavior on fillColor {
        ColorAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic }
      }

      startX: sh.xLeft - sh.maxE
      startY: sh.yBottom
      PathLine { x: sh.xLeft - sh.maxE; y: sh.yEdge }
      PathCubic {
        control1X: sh.xLeft - sh.eDx1
        control1Y: sh.yEdge
        control2X: sh.xLeft - sh.eDx2
        control2Y: sh.yEdge - sh.eDy2
        x: sh.xLeft
        y: sh.yEarEnd
      }
      PathLine { x: sh.xLeft; y: sh.yBodyStart }
      PathCubic {
        control1X: sh.xLeft + sh.bDx1
        control1Y: sh.yTop + sh.bDy1
        control2X: sh.xLeft + sh.bDx2
        control2Y: sh.yTop
        x: sh.xLeft + sh.maxB
        y: sh.yTop
      }
      PathLine { x: sh.xRight - sh.maxB; y: sh.yTop }
      PathCubic {
        control1X: sh.xRight - sh.bDx2
        control1Y: sh.yTop
        control2X: sh.xRight - sh.bDx1
        control2Y: sh.yTop + sh.bDy1
        x: sh.xRight
        y: sh.yBodyStart
      }
      PathLine { x: sh.xRight; y: sh.yEarEnd }
      PathCubic {
        control1X: sh.xRight + sh.eDx2
        control1Y: sh.yEdge - sh.eDy2
        control2X: sh.xRight + sh.eDx1
        control2Y: sh.yEdge
        x: sh.xRight + sh.maxE
        y: sh.yEdge
      }
      PathLine { x: sh.xRight + sh.maxE; y: sh.yBottom }
      PathLine { x: sh.xLeft - sh.maxE; y: sh.yBottom }
    }

    // 2px dynamic wallpaper-colored outline matching caelestia.frame
    ShapePath {
      id: hairPath
      fillColor: "transparent"
      strokeColor: hairColor
      strokeWidth: sh.visH > 0.5 ? 2 : 0

      Behavior on strokeColor {
        ColorAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic }
      }

      startX: sh.xLeft - sh.maxE
      startY: sh.yEdge - 0.5
      PathCubic {
        control1X: sh.xLeft - sh.eDx1
        control1Y: sh.yEdge - 0.5
        control2X: sh.xLeft - sh.eDx2 - sh.hairNx
        control2Y: sh.yEdge - sh.eDy2 - sh.hairNyMid
        x: sh.xLeft - sh.hairNx
        y: sh.yEarEnd - sh.hairNyMid
      }
      PathLine { x: sh.xLeft - sh.hairNx; y: sh.yBodyStart - sh.hairNyMid }
      PathCubic {
        control1X: sh.xLeft + sh.bDx1 - sh.hairNx
        control1Y: sh.yTop + sh.bDy1 - sh.hairNyMid
        control2X: sh.xLeft + sh.bDx2
        control2Y: sh.yTop - 0.5
        x: sh.xLeft + sh.maxB
        y: sh.yTop - 0.5
      }
      PathLine { x: sh.xRight - sh.maxB; y: sh.yTop - 0.5 }
      PathCubic {
        control1X: sh.xRight - sh.bDx2
        control1Y: sh.yTop - 0.5
        control2X: sh.xRight - sh.bDx1 + sh.hairNx
        control2Y: sh.yTop + sh.bDy1 - sh.hairNyMid
        x: sh.xRight + sh.hairNx
        y: sh.yBodyStart - sh.hairNyMid
      }
      PathLine { x: sh.xRight + sh.hairNx; y: sh.yEarEnd - sh.hairNyMid }
      PathCubic {
        control1X: sh.xRight + sh.eDx2 + sh.hairNx
        control1Y: sh.yEdge - sh.eDy2 - sh.hairNyMid
        control2X: sh.xRight + sh.eDx1
        control2Y: sh.yEdge - 0.5
        x: sh.xRight + sh.maxE
        y: sh.yEdge - 0.5
      }
    }
  }

  component PT: Text {
    textFormat: Text.PlainText
    font.family: Style.font.family
  }

  // -------------------------------------------------------------- Overlay UI
  OverlayWindow {
    id: panel
    shown: (root.opened && !root.sessionLocked) || deckDrawer.slideProgress > 0.001
    shownKeyboardFocus: root.opened ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.namespace: "muham-deck"

    // Transparent click-outside catcher keeps desktop & bezel crisp.
    MouseArea {
      anchors.fill: parent
      enabled: root.opened
      onClicked: root.dismiss()
    }

    Item {
      id: deckClip
      readonly property real yPad: 1
      readonly property real earR: root.bevelEarRadius
      readonly property real bodyR: root.bevelBodyRadius
      readonly property real bodyW: root.deckWidth
      readonly property real bodyH: root.deckHeight
      readonly property real totalW: bodyW + earR * 2

      anchors.horizontalCenter: parent.horizontalCenter
      anchors.horizontalCenterOffset: Math.round((root.leftReserve - root.rightReserve) / 2)
      anchors.bottom: parent.bottom
      anchors.bottomMargin: Math.max(0, root.bottomEdgeInset - root.bottomBridge)
      width: totalW
      height: yPad + bodyH + root.bottomBridge
      clip: false
      visible: deckDrawer.slideProgress > 0.001

      Item {
        id: deckDrawer
        width: deckClip.width
        height: deckClip.height

        property real slideProgress: root.opened && panel.contentRevealed ? 1.0 : 0.0
        Behavior on slideProgress {
          NumberAnimation {
            duration: Style.duration(root.opened ? 380 : 300)
            easing.type: Easing.Bezier
            easing.bezierCurve: root.opened
              ? [0.18, 0.90, 0.24, 1.0, 1.0, 1.0]
              : [0.40, 0.0, 0.20, 1.0, 1.0, 1.0]
          }
        }

        BezelShape {
          id: deckShape
          anchors.fill: parent
          yPad: deckClip.yPad
          earRadius: deckClip.earR
          bodyRadius: deckClip.bodyR
          bodyW: deckClip.bodyW
          bodyH: deckClip.bodyH
          bridge: root.bottomBridge
          slideProgress: deckDrawer.slideProgress
          bezelColor: root.bezelFill
          hairColor: root.bezelHairline
        }

        Item {
          id: deckContentClip
          x: deckClip.earR
          y: deckShape.yTop
          width: deckClip.bodyW
          height: deckShape.visH
          clip: true

        // Clicks inside the drawer never reach the outside catcher.
        MouseArea {
          anchors.fill: parent
          onClicked: searchInput.forceActiveFocus()
        }

        Item {
          id: contentFrame
          x: Style.space(14)
          y: Style.space(14)
          width: deckClip.bodyW - Style.space(28)
          height: deckClip.bodyH - Style.space(24)

          // ----------------------------------------------------- Card strip
          Item {
            id: stripArea
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            height: root.stripHeight

            DeckStrip {
              id: strip
              anchors.fill: parent
              visible: !root.isGridMode
              model: root.isGridMode ? [] : root.items
              active: root.opened && !root.isGridMode
              cardWidth: root.modeId === "clipboard" ? Style.space(200) : Style.space(176)
              cardAspect: root.modeId === "clipboard" ? 1.5 : 16 / 9
              cardContent: root.modeId === "clipboard" ? clipCardComponent
                : (root.modeId === "theme" ? themeCardComponent : null)
              onActivated: function(index) { root.activateCurrent() }
            }

            EmojiGrid {
              id: emojiGrid
              anchors.fill: parent
              visible: root.isGridMode
              model: root.isGridMode ? root.items : []
              active: root.opened && root.isGridMode
              onActivated: function(index) { root.activateCurrent() }
            }

            PT {
              anchors.centerIn: parent
              visible: root.items.length === 0
              text: root.modeLoading ? root.mode.loadingText
                : ((root.queryText.trim() !== "" || (root.modeId === "clipboard" && root.clipData.length > 0)) ? "No matches" : root.mode.emptyText)
              color: root.fgMuted
              font.pixelSize: Style.font.title
            }
          }

          // --------------------------------------------------- Search pill
          Rectangle {
            id: searchPill
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: root.pillHeight
            radius: height / 2
            color: root.cardSurface
            border.width: 1
            border.color: searchInput.activeFocus ? Util.alpha(root.accent, 0.50) : root.outlineSubtle

            Behavior on border.color { ColorAnimation { duration: Style.duration(120) } }

            // Prefix chip: mode icon + title
            Rectangle {
              id: prefixChip
              anchors.left: parent.left
              anchors.leftMargin: Style.space(7)
              anchors.verticalCenter: parent.verticalCenter
              height: Style.space(32)
              width: prefixRow.implicitWidth + Style.space(22)
              radius: height / 2
              color: root.accent

              Row {
                id: prefixRow
                anchors.centerIn: parent
                spacing: Style.space(6)

                PT {
                  anchors.verticalCenter: parent.verticalCenter
                  text: root.mode.icon
                  color: root.onAccent
                  font.pixelSize: Style.font.icon
                }

                PT {
                  anchors.verticalCenter: parent.verticalCenter
                  text: root.mode.title
                  color: root.onAccent
                  font.pixelSize: Style.font.body
                  font.bold: true
                }
              }
            }

            // Right side: hints, counter, clear
            Row {
              id: pillRight
              anchors.right: parent.right
              anchors.rightMargin: Style.space(8)
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.space(6)

              Repeater {
                model: root.pillHints

                Rectangle {
                  required property var modelData
                  height: Style.space(24)
                  width: hintRow.implicitWidth + Style.space(14)
                  radius: height / 2
                  anchors.verticalCenter: parent.verticalCenter
                  color: hintArea.containsMouse ? root.accentSoftHover : root.accentSoft

                  Behavior on color { ColorAnimation { duration: Style.duration(110) } }

                  Row {
                    id: hintRow
                    anchors.centerIn: parent
                    spacing: Style.space(5)

                    PT {
                      anchors.verticalCenter: parent.verticalCenter
                      text: modelData.key
                      color: root.accent
                      font.pixelSize: Style.font.caption
                      font.bold: true
                    }

                    PT {
                      anchors.verticalCenter: parent.verticalCenter
                      text: modelData.label
                      color: root.fgMuted
                      font.pixelSize: Style.font.caption
                    }
                  }

                  MouseArea {
                    id: hintArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: modelData.run()
                  }
                }
              }

              // Fixed width so the hint chips do not shift while the count changes.
              PT {
                anchors.verticalCenter: parent.verticalCenter
                width: counterMetrics.width
                horizontalAlignment: Text.AlignRight
                visible: root.items.length > 0
                text: (root.currentIndex + 1) + "/" + root.items.length
                color: root.fgMuted
                font.pixelSize: Style.font.caption

                TextMetrics {
                  id: counterMetrics
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                  text: "888/888"
                }
              }

              Rectangle {
                width: Style.space(24)
                height: Style.space(24)
                radius: width / 2
                anchors.verticalCenter: parent.verticalCenter
                color: clearArea.containsMouse ? root.cardSurfaceHigh : "transparent"

                Behavior on color { ColorAnimation { duration: Style.duration(110) } }

                PT {
                  anchors.centerIn: parent
                  text: "󰅖"
                  color: clearArea.containsMouse ? root.fgPrimary : root.fgMuted
                  font.pixelSize: Style.font.iconSmall
                }

                MouseArea {
                  id: clearArea
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: {
                    if (searchInput.text.length > 0) {
                      searchInput.text = ""
                      searchInput.forceActiveFocus()
                    } else {
                      root.dismiss()
                    }
                  }
                }
              }
            }

            // Filter field
            Item {
              anchors.left: prefixChip.right
              anchors.leftMargin: Style.space(12)
              anchors.right: pillRight.left
              anchors.rightMargin: Style.space(8)
              anchors.top: parent.top
              anchors.bottom: parent.bottom
              clip: true

              PT {
                anchors.verticalCenter: parent.verticalCenter
                anchors.left: parent.left
                anchors.right: parent.right
                visible: searchInput.text.length === 0
                text: root.mode.placeholder
                color: root.fgMuted
                font.pixelSize: Style.font.title
                elide: Text.ElideRight
              }

              TextInput {
                id: searchInput
                anchors.fill: parent
                verticalAlignment: TextInput.AlignVCenter
                color: root.fgPrimary
                selectionColor: root.accentSoftHover
                selectedTextColor: root.fgPrimary
                font.family: Style.font.family
                font.pixelSize: Style.font.title
                selectByMouse: true
                maximumLength: 120
                focus: true

                onTextChanged: root.queryText = text

                Keys.onPressed: function(event) {
                  if (root.mode.onKey && root.mode.onKey(event)) {
                    event.accepted = true
                    return
                  }
                  var ctrl = (event.modifiers & Qt.ControlModifier) !== 0
                  switch (event.key) {
                  case Qt.Key_Escape:
                    root.dismiss()
                    break
                  case Qt.Key_Left:
                    root.viewPrevious()
                    break
                  case Qt.Key_Right:
                    root.viewNext()
                    break
                  case Qt.Key_Backtab:
                    root.viewPrevious()
                    break
                  case Qt.Key_Tab:
                    root.viewNext()
                    break
                  case Qt.Key_Home:
                    root.viewFirst()
                    break
                  case Qt.Key_End:
                    root.viewLast()
                    break
                  case Qt.Key_Return:
                  case Qt.Key_Enter:
                    root.activateCurrent()
                    break
                  case Qt.Key_U:
                    if (!ctrl) return
                    searchInput.text = ""
                    break
                  default:
                    return
                  }
                  event.accepted = true
                }
              }

              // Clear-all confirmation replaces the field text while it waits.
              Rectangle {
                anchors.fill: parent
                visible: root.clipConfirmActive
                color: root.cardSurface

                PT {
                  anchors.verticalCenter: parent.verticalCenter
                  anchors.left: parent.left
                  anchors.right: parent.right
                  text: root.clipConfirmText
                  color: Commons.Color.warning
                  font.pixelSize: Style.font.body
                  font.bold: true
                  elide: Text.ElideRight
                }
              }
            }
          }
        }
        }
      }
    }
  }

  // ------------------------------------------- Workspace-cycle overlay window
  // Separate from `panel` so the exclusive-focus search window is untouched:
  // no keyboard focus and an empty input region, because SUPER is physically
  // held while this is visible and every key/click must reach the compositor.
  OverlayWindow {
    id: stackPanel
    shown: root.stackVisible || stackDrawer.slideProgress > 0.001
    shownKeyboardFocus: WlrKeyboardFocus.None
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.namespace: "muham-deck-stack"
    mask: Region {}

    // Retarget the output before the window maps (the compositor otherwise
    // picks the focused one, which is the same monitor in practice).
    Binding {
      target: stackPanel
      property: "screen"
      value: root.stackScreen
      when: root.stackScreen !== null && !stackPanel.shown
    }

    Item {
      id: stackClip
      readonly property real yPad: 1
      readonly property real earR: root.bevelEarRadius
      readonly property real bodyR: root.bevelBodyRadius
      readonly property int viewW: stackPanel.screen && stackPanel.screen.width > 0 ? stackPanel.screen.width : 1200
      readonly property real bodyW: Math.max(360, Math.min(
        Math.min(920, Math.max(520, Math.round(viewW * 0.60))),
        viewW - root.leftReserve - root.rightReserve - Style.space(56)))
      readonly property real bodyH: stackStrip.implicitHeight + Style.space(18)
      readonly property real totalW: bodyW + earR * 2

      anchors.horizontalCenter: parent.horizontalCenter
      anchors.horizontalCenterOffset: Math.round((root.leftReserve - root.rightReserve) / 2)
      anchors.bottom: parent.bottom
      anchors.bottomMargin: Math.max(0, root.bottomEdgeInset - root.bottomBridge)
      width: totalW
      height: yPad + bodyH + root.bottomBridge
      clip: false
      visible: stackDrawer.slideProgress > 0.001

      Item {
        id: stackDrawer
        width: stackClip.width
        height: stackClip.height

        property real slideProgress: root.stackVisible && stackPanel.contentRevealed ? 1.0 : 0.0
        Behavior on slideProgress {
          NumberAnimation {
            duration: Style.duration(root.stackVisible ? 380 : 300)
            easing.type: Easing.Bezier
            easing.bezierCurve: root.stackVisible
              ? [0.18, 0.90, 0.24, 1.0, 1.0, 1.0]
              : [0.40, 0.0, 0.20, 1.0, 1.0, 1.0]
          }
        }

        BezelShape {
          id: stackShape
          anchors.fill: parent
          yPad: stackClip.yPad
          earRadius: stackClip.earR
          bodyRadius: stackClip.bodyR
          bodyW: stackClip.bodyW
          bodyH: stackClip.bodyH
          bridge: root.bottomBridge
          slideProgress: stackDrawer.slideProgress
          bezelColor: root.bezelFill
          hairColor: root.bezelHairline
        }

        Item {
          id: stackContentClip
          x: stackClip.earR
          y: stackShape.yTop
          width: stackClip.bodyW
          height: stackShape.visH
          clip: true

          Item {
            x: Style.space(14)
            y: Style.space(6)
            width: stackClip.bodyW - Style.space(28)
            height: stackStrip.implicitHeight

            DeckStrip {
              id: stackStrip
              subtitleProvider: item => root.stackKind === "window"
                ? root.windowSubtitle(item)
                : root.workspaceActiveLabel(item.workspaceId)
              anchors.fill: parent
              model: root.stackItems
              active: stackPanel.shown
              cardAspect: root.stackAspect
              cardWidth: Math.round(Style.space(100) * root.stackAspect)
              cardContent: root.stackKind === "window" ? winCardComponent : stackCardComponent
            }
          }
        }
      }
    }
  }
}
