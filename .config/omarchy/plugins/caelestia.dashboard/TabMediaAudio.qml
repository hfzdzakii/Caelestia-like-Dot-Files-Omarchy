import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Services.Pipewire
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "DrawerHelpers.js" as Helpers

Item {
  id: tab

  required property var drawer
  property bool active: false

  // --------------------------------------------------- PipeWire Audio State
  readonly property var defaultSink: Pipewire.defaultAudioSink
  readonly property var defaultSource: Pipewire.defaultAudioSource
  readonly property var pwNodes: Pipewire.nodes ? Pipewire.nodes.values : []

  readonly property var nodeNames: {
    var out = []
    for (var i = 0; i < pwNodes.length; i++) {
      if (pwNodes[i] && pwNodes[i].name) out.push(String(pwNodes[i].name))
    }
    return out
  }

  function isHiddenNode(node) {
    if (!node) return true
    var name = String(node.name || "")
    if (!name || name === "quickshell") return true
    if (AudioNodes.isShellLevelMeter(name)) return true
    if (AudioNodes.platformHides(name, nodeNames)) return true
    return false
  }

  function isAudioSourceNode(node) {
    if (!node || node.isSink || node.isStream) return false
    if (node.audio) return true
    var t = String(node.type || "")
    return t.indexOf("Audio/Source") !== -1 || t.indexOf("AudioSource") !== -1
  }

  readonly property var candidateSinks: {
    var list = []
    for (var i = 0; i < pwNodes.length; i++) {
      var n = pwNodes[i]
      if (!n || !n.isSink || n.isStream || isHiddenNode(n)) continue
      list.push(n)
    }
    return list
  }

  readonly property var candidateSources: {
    var list = []
    for (var i = 0; i < pwNodes.length; i++) {
      var n = pwNodes[i]
      if (!isAudioSourceNode(n) || isHiddenNode(n)) continue
      list.push(n)
    }
    return list
  }

  // Bind PipeWire node properties safely
  PwObjectTracker { objects: tab.candidateSinks }
  PwObjectTracker { objects: tab.candidateSources }

  function labelForNode(node) {
    if (!node) return drawer.strings.t("media.unknownDevice")
    var props = (node.ready && node.properties) ? node.properties : ({})
    var nick = Helpers.friendlyDeviceLabel(node.nickname || node.nick || props["node.nick"] || props["device.profile.description"] || "")
    if (nick) return nick
    return Helpers.friendlyDeviceLabel(node.description || props["node.description"] || node.name || drawer.strings.t("media.unknownDevice"))
  }

  // Primitives-only snapshots so Repeater/ListView delegates never hold live PwNodes
  readonly property var sinkRows: {
    var out = []
    var defName = defaultSink ? String(defaultSink.name || "") : ""
    for (var i = 0; i < candidateSinks.length; i++) {
      var n = candidateSinks[i]
      if (!n || n.id === undefined) continue
      var nm = String(n.name || "")
      var lbl = labelForNode(n)
      var isHdmi = (nm + " " + lbl).toLowerCase().indexOf("hdmi") !== -1
      out.push({
        id: n.id,
        name: nm,
        label: lbl,
        icon: Helpers.sinkGlyphFor(nm, n.description || "", n.nickname || ""),
        isDefault: nm !== "" && nm === defName,
        rank: (nm !== "" && nm === defName) ? 0 : (isHdmi ? 2 : 1)
      })
    }
    out.sort(function(a, b) {
      if (a.rank !== b.rank) return a.rank - b.rank
      return a.label.localeCompare(b.label)
    })
    return out
  }

  readonly property var sourceRows: {
    var out = []
    var defName = defaultSource ? String(defaultSource.name || "") : ""
    for (var i = 0; i < candidateSources.length; i++) {
      var n = candidateSources[i]
      if (!n || n.id === undefined) continue
      var nm = String(n.name || "")
      out.push({
        id: n.id,
        name: nm,
        label: labelForNode(n),
        isDefault: nm !== "" && nm === defName
      })
    }
    out.sort(function(a, b) {
      if (a.isDefault !== b.isDefault) return a.isDefault ? -1 : 1
      return a.label.localeCompare(b.label)
    })
    return out
  }

  readonly property int outputVolPercent: {
    if (defaultSink && defaultSink.audio && isFinite(defaultSink.audio.volume))
      return Math.max(0, Math.min(100, Math.round(defaultSink.audio.volume * 100)))
    return drawer.volumePercent
  }
  readonly property bool outputMuted: {
    if (defaultSink && defaultSink.audio) return !!defaultSink.audio.muted
    return drawer.volumeMuted
  }

  readonly property int inputVolPercent: {
    if (UntypedInput.active) return Math.max(0, Math.min(100, Math.round(UntypedInput.volume * 100)))
    if (defaultSource && defaultSource.audio && isFinite(defaultSource.audio.volume))
      return Math.max(0, Math.min(100, Math.round(defaultSource.audio.volume * 100)))
    return drawer.micPercent
  }
  readonly property bool inputMuted: {
    if (UntypedInput.active) return !!UntypedInput.muted
    if (defaultSource && defaultSource.audio) return !!defaultSource.audio.muted
    return drawer.micMuted
  }

  function setOutputVolume(pct) {
    var clamped = Math.max(0, Math.min(100, Math.round(pct)))
    if (defaultSink && defaultSink.audio) {
      if (defaultSink.audio.muted && clamped > 0) defaultSink.audio.muted = false
      defaultSink.audio.volume = clamped / 100.0
    } else {
      drawer.applyVolume(clamped)
    }
  }

  function toggleOutputMute() {
    if (defaultSink && defaultSink.audio) {
      defaultSink.audio.muted = !defaultSink.audio.muted
    } else {
      drawer.toggleVolumeMute()
    }
  }

  function setInputVolume(pct) {
    var clamped = Math.max(0, Math.min(100, Math.round(pct)))
    if (!UntypedInput.active && defaultSource && defaultSource.audio) {
      if (defaultSource.audio.muted && clamped > 0) defaultSource.audio.muted = false
      defaultSource.audio.volume = clamped / 100.0
    } else {
      drawer.applyMicVolume(clamped)
    }
  }

  function toggleInputMute() {
    if (!UntypedInput.active && defaultSource && defaultSource.audio) {
      defaultSource.audio.muted = !defaultSource.audio.muted
    } else {
      drawer.toggleMicMute()
    }
  }

  function selectSink(row) {
    if (!row) return
    for (var i = 0; i < candidateSinks.length; i++) {
      if (candidateSinks[i] && String(candidateSinks[i].name) === row.name) {
        Pipewire.preferredDefaultAudioSink = candidateSinks[i]
        break
      }
    }
    Util.execArgv(["omarchy-audio-output-set-default", String(row.id), String(row.name)])
  }

  function selectSource(row) {
    if (!row) return
    for (var i = 0; i < candidateSources.length; i++) {
      if (candidateSources[i] && String(candidateSources[i].name) === row.name) {
        Pipewire.preferredDefaultAudioSource = candidateSources[i]
        break
      }
    }
    Util.execArgv(["omarchy-audio-input-set-default", String(row.id), String(row.name)])
  }

  // ------------------------------------------------ Media Position / Seek
  property real trackPosition: 0
  readonly property real trackLength: drawer.activePlayer && isFinite(drawer.activePlayer.length) ? Math.max(0, drawer.activePlayer.length) : 0
  readonly property bool canSeekTrack: !!drawer.activePlayer && !!drawer.activePlayer.canSeek && trackLength > 0

  function syncPosition() {
    if (drawer.activePlayer && isFinite(drawer.activePlayer.position)) {
      trackPosition = Math.max(0, drawer.activePlayer.position)
    } else {
      trackPosition = 0
    }
  }

  onActiveChanged: if (active) syncPosition()

  Timer {
    interval: lyrics.active ? 150 : 500
    running: tab.active && drawer.hasMedia
    repeat: true
    onTriggered: tab.syncPosition()
  }

  function seekTo(seconds) {
    if (!canSeekTrack) return
    drawer.activePlayer.position = seconds
    trackPosition = seconds
  }

  // Slider theme proxy
  QtObject {
    id: localSliderTheme
    property color background: drawer.cardSurface
    property color foreground: drawer.fgPrimary
  }

  Row {
    id: mediaSplit
    anchors.fill: parent
    spacing: Style.space(10)

    readonly property int leftW: Math.round((width - spacing) * 0.52)
    readonly property int rightW: width - spacing - leftW

    // =========================================================================
    // LEFT COLUMN: Full Media Player + Seek Bar + 22-Band PipeWire Visualizer
    // =========================================================================
    Rectangle {
      width: mediaSplit.leftW
      height: parent.height
      radius: drawer.cardRadius
      color: drawer.cardSurface
      border.width: 1
      border.color: drawer.outlineSubtle

      Column {
        anchors.fill: parent
        anchors.margins: Style.space(12)
        spacing: Style.space(10)

        // Top: Cover Art + Metadata + Player Switcher
        Item {
          width: parent.width
          height: Style.space(78)

          CircularImage {
            id: fullArt
            width: Style.space(74)
            height: Style.space(74)
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            sourceUrl: drawer.mediaArtUrl !== "" ? drawer.mediaArtUrl : ""
            fallbackText: "󰝚"
            fallbackBg: drawer.accentSoft
            fallbackFg: drawer.accent
            fallbackPixelSize: Style.space(28)
            fallbackBold: false
            borderColor: Util.alpha(drawer.accent, drawer.mediaPlaying ? 0.60 : 0.28)
            borderWidth: 1.5
          }

          Column {
            anchors.left: fullArt.right
            anchors.leftMargin: Style.space(12)
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(3)

            // Player chip (click to cycle active MPRIS players)
            Row {
              spacing: Style.space(6)

              Rectangle {
                height: Style.space(20)
                width: playerRow.implicitWidth + Style.space(12)
                radius: height / 2
                color: playerSwitchMouse.containsMouse && drawer.mprisPlayers.length > 1
                  ? drawer.accentSoftHover
                  : drawer.accentSoft

                Row {
                  id: playerRow
                  anchors.centerIn: parent
                  spacing: Style.space(5)

                  Rectangle {
                    width: Style.space(6)
                    height: Style.space(6)
                    radius: width / 2
                    anchors.verticalCenter: parent.verticalCenter
                    color: drawer.mediaPlaying ? drawer.accent : drawer.fgMuted
                  }

                  PlainText {
                    anchors.verticalCenter: parent.verticalCenter
                    text: drawer.hasMedia
                      ? (drawer.mediaIdentity + (drawer.mprisPlayers.length > 1 ? " 󰑐" : ""))
                      : drawer.strings.t("media.section")
                    color: drawer.hasMedia ? drawer.accent : drawer.fgMuted
                    font.pixelSize: Style.font.caption
                    font.bold: true
                  }
                }

                MouseArea {
                  id: playerSwitchMouse
                  anchors.fill: parent
                  hoverEnabled: true
                  enabled: drawer.mprisPlayers.length > 1
                  cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                  onClicked: drawer.cyclePlayer()
                }
              }

              Rectangle {
                height: Style.space(20)
                width: visStatusText.implicitWidth + Style.space(10)
                radius: height / 2
                color: drawer.spectrumLive ? drawer.accentSoft : drawer.cardSurfaceHigh

                PlainText {
                  id: visStatusText
                  anchors.centerIn: parent
                  text: drawer.spectrumLive ? drawer.strings.t("media.visLive") : drawer.strings.t("media.visIdle")
                  color: drawer.spectrumLive ? drawer.accent : drawer.fgMuted
                  font.pixelSize: Math.max(9, Style.font.caption - 1)
                  font.bold: true
                }
              }
            }

            PlainText {
              width: parent.width
              text: drawer.hasMedia ? drawer.mediaTitle : drawer.strings.t("media.noMedia")
              color: drawer.fgPrimary
              font.pixelSize: Style.font.subtitle
              font.bold: true
              elide: Text.ElideRight
            }

            PlainText {
              width: parent.width
              text: drawer.hasMedia
                ? ([drawer.mediaArtist, drawer.mediaAlbum].filter(function(x) { return !!x }).join(" · ")
                    || (drawer.mediaPlaying ? drawer.strings.t("media.playing") : drawer.strings.t("media.paused")))
                : drawer.strings.t("media.noMediaSubtitle")
              color: drawer.fgMuted
              font.pixelSize: Style.font.bodySmall
              elide: Text.ElideRight
            }
          }
        }

        // Middle: Seek Bar + Transport Controls
        Column {
          width: parent.width
          spacing: Style.space(6)

          // Interactive Progress / Seek Bar
          Item {
            width: parent.width
            height: Style.space(28)

            PanelSlider {
              id: seekSlider
              anchors.top: parent.top
              anchors.left: parent.left
              anchors.right: parent.right
              bar: localSliderTheme
              enabled: tab.canSeekTrack
              opacity: tab.trackLength > 0 ? 1.0 : 0.40
              minimum: 0
              maximum: Math.max(1, tab.trackLength)
              step: 5
              value: Math.min(Math.max(0, tab.trackPosition), Math.max(1, tab.trackLength))
              trackColor: drawer.trackFill
              fillColor: drawer.accent
              knobColor: drawer.accent
              knobSize: Style.space(11)
              trackHeight: Style.space(4)
              onReleased: function(v) {
                tab.seekTo(v)
              }
            }

            PlainText {
              anchors.left: parent.left
              anchors.bottom: parent.bottom
              text: tab.trackLength > 0 ? Helpers.formatDuration(tab.trackPosition) : "0:00"
              color: drawer.fgMuted
              font.pixelSize: Math.max(9, Style.font.caption - 1)
            }

            PlainText {
              anchors.right: parent.right
              anchors.bottom: parent.bottom
              text: tab.trackLength > 0 ? Helpers.formatDuration(tab.trackLength) : "--:--"
              color: drawer.fgMuted
              font.pixelSize: Math.max(9, Style.font.caption - 1)
            }
          }

          // Transport row
          Row {
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: Style.space(14)

            Rectangle {
              width: Style.space(32)
              height: Style.space(32)
              radius: width / 2
              anchors.verticalCenter: parent.verticalCenter
              color: fullPrevMouse.containsMouse ? drawer.cardSurfaceHigh : "transparent"

              PlainText {
                anchors.centerIn: parent
                text: "󰒮"
                color: drawer.hasMedia ? drawer.fgPrimary : drawer.fgMuted
                font.pixelSize: Style.font.icon
              }
              MouseArea {
                id: fullPrevMouse
                anchors.fill: parent
                hoverEnabled: true
                enabled: drawer.hasMedia
                cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                onClicked: drawer.mediaPrev()
              }
            }

            Rectangle {
              width: Style.space(40)
              height: Style.space(40)
              radius: width / 2
              anchors.verticalCenter: parent.verticalCenter
              color: fullPlayMouse.containsMouse ? Qt.lighter(drawer.accent, 1.08) : drawer.accent
              opacity: drawer.hasMedia ? 1.0 : 0.45
              scale: fullPlayMouse.pressed ? 0.94 : 1.0

              Behavior on scale { NumberAnimation { duration: Style.duration(90); easing.type: Easing.OutCubic } }

              PlainText {
                anchors.centerIn: parent
                text: drawer.mediaPlaying ? "󰏤" : "󰐊"
                color: drawer.onAccent
                font.pixelSize: Style.font.iconLarge
              }
              MouseArea {
                id: fullPlayMouse
                anchors.fill: parent
                hoverEnabled: true
                enabled: drawer.hasMedia
                cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                onClicked: drawer.mediaPlayPause()
              }
            }

            Rectangle {
              width: Style.space(32)
              height: Style.space(32)
              radius: width / 2
              anchors.verticalCenter: parent.verticalCenter
              color: fullNextMouse.containsMouse ? drawer.cardSurfaceHigh : "transparent"

              PlainText {
                anchors.centerIn: parent
                text: "󰒭"
                color: drawer.hasMedia ? drawer.fgPrimary : drawer.fgMuted
                font.pixelSize: Style.font.icon
              }
              MouseArea {
                id: fullNextMouse
                anchors.fill: parent
                hoverEnabled: true
                enabled: drawer.hasMedia
                cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                onClicked: drawer.mediaNext()
              }
            }
          }
        }

        // Bottom: Full 22-Band PipeWire FFT Visualizer
        Rectangle {
          width: parent.width
          height: Math.max(Style.space(84), parent.height - Style.space(184))
          radius: drawer.pillRadius
          color: drawer.cardSurfaceHigh
          border.width: 1
          border.color: drawer.outlineSubtle

          Row {
            id: visRow
            anchors.fill: parent
            anchors.margins: Style.space(10)
            spacing: Style.space(4)

            readonly property real barW: Math.max(3, (width - spacing * (drawer.barCount - 1)) / drawer.barCount)

            Repeater {
              model: drawer.barCount

              Item {
                required property int index
                width: visRow.barW
                height: visRow.height

                readonly property real level: {
                  var arr = drawer.spectrumBars
                  return (arr && index < arr.length) ? (Number(arr[index]) || 0) : 0
                }
                readonly property real idleH: 0.08 + 0.05 * Math.sin(index * 0.65)

                Rectangle {
                  width: parent.width
                  height: Math.max(Style.space(4), parent.height * (drawer.spectrumLive ? Math.max(0.08, parent.level) : parent.idleH))
                  anchors.bottom: parent.bottom
                  radius: Math.min(width / 2, Style.space(4))
                  color: drawer.spectrumLive
                    ? Util.alpha(drawer.accent, 0.45 + 0.55 * parent.level)
                    : Util.alpha(drawer.accent, 0.25)

                  Behavior on height {
                    NumberAnimation { duration: Style.duration(70); easing.type: Easing.OutCubic }
                  }
                }
              }
            }
          }
        }
      }
    }

    // =========================================================================
    // RIGHT COLUMN: Complete Audio Controls (Output + Input Device Pickers)
    // =========================================================================
    Item {
      width: mediaSplit.rightW
      height: parent.height

      Rectangle {
        id: sideSwitch
        width: parent.width
        height: Style.space(34)
        radius: height / 2
        color: drawer.cardSurface
        border.width: 1
        border.color: drawer.outlineSubtle

        Rectangle {
          x: Style.space(3) + (drawer.prefs.lyrics ? 0 : width)
          y: Style.space(3)
          width: (parent.width - Style.space(6)) / 2
          height: parent.height - Style.space(6)
          radius: height / 2
          color: drawer.accentSoftHover
          Behavior on x { NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic } }
        }

        Row {
          anchors.fill: parent
          Repeater {
            model: [{ on: true, icon: "󰎈", label: "media.lyrics" }, { on: false, icon: "󰕾", label: "media.sound" }]
            Item {
              id: side
              required property var modelData
              readonly property bool chosen: drawer.prefs.lyrics === modelData.on
              width: sideSwitch.width / 2
              height: sideSwitch.height

              Row {
                anchors.centerIn: parent
                spacing: Style.space(6)
                PlainText {
                  anchors.verticalCenter: parent.verticalCenter
                  text: side.modelData.icon
                  color: side.chosen ? drawer.accent : drawer.fgMuted
                  font.pixelSize: Style.font.body
                }
                PlainText {
                  anchors.verticalCenter: parent.verticalCenter
                  text: drawer.strings.t(side.modelData.label)
                  color: side.chosen ? drawer.fgPrimary : drawer.fgMuted
                  font.pixelSize: Style.font.caption
                  font.bold: true
                }
              }
              MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: drawer.setPref("lyrics", side.modelData.on)
              }
            }
          }
        }
      }

      LyricsView {
        id: lyrics
        anchors.top: sideSwitch.bottom
        anchors.topMargin: Style.space(10)
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        drawer: tab.drawer
        visible: drawer.prefs.lyrics
        active: tab.active && visible
        position: tab.trackPosition
        length: tab.trackLength
        canSeek: tab.canSeekTrack
        onSeek: function(seconds) { tab.seekTo(seconds) }
      }

    Column {
      id: audioCol
      visible: !drawer.prefs.lyrics
      width: parent.width
      anchors.top: sideSwitch.bottom
      anchors.topMargin: Style.space(10)
      anchors.bottom: parent.bottom
      spacing: Style.space(10)

      readonly property int halfHeight: Math.round((height - spacing) / 2)

      // ---- OUTPUT CARD ----
      Rectangle {
        width: parent.width
        height: audioCol.halfHeight
        radius: drawer.cardRadius
        color: drawer.cardSurface
        border.width: 1
        border.color: drawer.outlineSubtle

        Column {
          anchors.fill: parent
          anchors.margins: Style.space(10)
          spacing: Style.space(6)

          // Header + Slider Row
          Row {
            width: parent.width
            height: Style.space(26)
            spacing: Style.space(8)

            Rectangle {
              width: Style.space(26)
              height: Style.space(26)
              radius: width / 2
              anchors.verticalCenter: parent.verticalCenter
              color: tab.outputMuted
                ? drawer.urgentSoft
                : (outMuteMouse.containsMouse ? drawer.accentSoftHover : drawer.accentSoft)

              PlainText {
                anchors.centerIn: parent
                text: Helpers.volumeIconFor(tab.outputVolPercent, tab.outputMuted)
                color: tab.outputMuted ? drawer.urgent : drawer.accent
                font.pixelSize: Style.font.body
              }

              MouseArea {
                id: outMuteMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: tab.toggleOutputMute()
              }
            }

            Column {
              width: parent.width - Style.space(76)
              anchors.verticalCenter: parent.verticalCenter
              spacing: 0

              PlainText {
                text: drawer.strings.t("media.output")
                color: drawer.fgPrimary
                font.pixelSize: Style.font.caption
                font.bold: true
              }

              PanelSlider {
                id: outVolSlider
                width: parent.width
                height: Style.space(16)
                bar: localSliderTheme
                minimum: 0
                maximum: 100
                step: 5
                integer: true
                value: tab.outputVolPercent
                trackColor: drawer.trackFill
                fillColor: tab.outputMuted ? drawer.fgMuted : drawer.accent
                knobColor: tab.outputMuted ? drawer.fgMuted : drawer.accent
                knobSize: Style.space(12)
                trackHeight: Style.space(4)
                onMoved: function(v) { tab.setOutputVolume(v) }
                onRightClicked: tab.toggleOutputMute()
              }
            }

            PlainText {
              width: Style.space(34)
              horizontalAlignment: Text.AlignRight
              anchors.verticalCenter: parent.verticalCenter
              text: tab.outputMuted ? drawer.strings.t("media.muted") : (tab.outputVolPercent + "%")
              color: tab.outputMuted ? drawer.urgent : drawer.fgMuted
              font.pixelSize: Style.font.caption
              font.bold: true
            }
          }

          // Output Device Picker List
          ListView {
            width: parent.width
            height: Math.max(40, parent.height - Style.space(34))
            clip: true
            spacing: Style.space(4)
            boundsBehavior: Flickable.StopAtBounds
            model: tab.sinkRows

            delegate: Rectangle {
              required property var modelData
              width: ListView.view.width
              height: Style.space(28)
              radius: drawer.pillRadius
              color: modelData.isDefault
                ? drawer.accentSoft
                : (sinkItemMouse.containsMouse ? drawer.cardSurfaceHigh : "transparent")
              border.width: 1
              border.color: modelData.isDefault ? Util.alpha(drawer.accent, 0.45) : "transparent"

              Row {
                anchors.fill: parent
                anchors.leftMargin: Style.space(8)
                anchors.rightMargin: Style.space(8)
                spacing: Style.space(7)

                PlainText {
                  anchors.verticalCenter: parent.verticalCenter
                  text: modelData.icon
                  color: modelData.isDefault ? drawer.accent : drawer.fgMuted
                  font.pixelSize: Style.font.body
                }

                PlainText {
                  width: parent.width - Style.space(36)
                  anchors.verticalCenter: parent.verticalCenter
                  text: modelData.label
                  color: modelData.isDefault ? drawer.fgPrimary : drawer.fgMuted
                  font.pixelSize: Style.font.caption
                  font.bold: modelData.isDefault
                  elide: Text.ElideRight
                }

                PlainText {
                  anchors.verticalCenter: parent.verticalCenter
                  visible: modelData.isDefault
                  text: "󰄬"
                  color: drawer.accent
                  font.pixelSize: Style.font.body
                }
              }

              MouseArea {
                id: sinkItemMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: tab.selectSink(modelData)
              }
            }

            PlainText {
              anchors.centerIn: parent
              visible: tab.sinkRows.length === 0
              text: drawer.strings.t("media.noDevices")
              color: drawer.fgMuted
              font.pixelSize: Style.font.caption
            }
          }
        }
      }

      // ---- INPUT (MICROPHONE) CARD ----
      Rectangle {
        width: parent.width
        height: audioCol.height - audioCol.halfHeight - audioCol.spacing
        radius: drawer.cardRadius
        color: drawer.cardSurface
        border.width: 1
        border.color: drawer.outlineSubtle

        Column {
          anchors.fill: parent
          anchors.margins: Style.space(10)
          spacing: Style.space(6)

          Row {
            width: parent.width
            height: Style.space(26)
            spacing: Style.space(8)

            Rectangle {
              width: Style.space(26)
              height: Style.space(26)
              radius: width / 2
              anchors.verticalCenter: parent.verticalCenter
              color: tab.inputMuted
                ? drawer.urgentSoft
                : (inMuteMouse.containsMouse ? drawer.accentSoftHover : drawer.accentSoft)

              PlainText {
                anchors.centerIn: parent
                text: Helpers.micIconFor(tab.inputMuted)
                color: tab.inputMuted ? drawer.urgent : drawer.accent
                font.pixelSize: Style.font.body
              }

              MouseArea {
                id: inMuteMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: tab.toggleInputMute()
              }
            }

            Column {
              width: parent.width - Style.space(76)
              anchors.verticalCenter: parent.verticalCenter
              spacing: 0

              PlainText {
                text: drawer.strings.t("media.input")
                color: drawer.fgPrimary
                font.pixelSize: Style.font.caption
                font.bold: true
              }

              PanelSlider {
                id: inVolSlider
                width: parent.width
                height: Style.space(16)
                bar: localSliderTheme
                minimum: 0
                maximum: 100
                step: 5
                integer: true
                value: tab.inputVolPercent
                trackColor: drawer.trackFill
                fillColor: tab.inputMuted ? drawer.fgMuted : drawer.accent
                knobColor: tab.inputMuted ? drawer.fgMuted : drawer.accent
                knobSize: Style.space(12)
                trackHeight: Style.space(4)
                onMoved: function(v) { tab.setInputVolume(v) }
                onRightClicked: tab.toggleInputMute()
              }
            }

            PlainText {
              width: Style.space(34)
              horizontalAlignment: Text.AlignRight
              anchors.verticalCenter: parent.verticalCenter
              text: tab.inputMuted ? drawer.strings.t("media.muted") : (tab.inputVolPercent + "%")
              color: tab.inputMuted ? drawer.urgent : drawer.fgMuted
              font.pixelSize: Style.font.caption
              font.bold: true
            }
          }

          // Input Device Picker List
          ListView {
            width: parent.width
            height: Math.max(40, parent.height - Style.space(34))
            clip: true
            spacing: Style.space(4)
            boundsBehavior: Flickable.StopAtBounds
            model: tab.sourceRows

            delegate: Rectangle {
              required property var modelData
              width: ListView.view.width
              height: Style.space(28)
              radius: drawer.pillRadius
              color: modelData.isDefault
                ? drawer.accentSoft
                : (srcItemMouse.containsMouse ? drawer.cardSurfaceHigh : "transparent")
              border.width: 1
              border.color: modelData.isDefault ? Util.alpha(drawer.accent, 0.45) : "transparent"

              Row {
                anchors.fill: parent
                anchors.leftMargin: Style.space(8)
                anchors.rightMargin: Style.space(8)
                spacing: Style.space(7)

                PlainText {
                  anchors.verticalCenter: parent.verticalCenter
                  text: "󰍬"
                  color: modelData.isDefault ? drawer.accent : drawer.fgMuted
                  font.pixelSize: Style.font.body
                }

                PlainText {
                  width: parent.width - Style.space(36)
                  anchors.verticalCenter: parent.verticalCenter
                  text: modelData.label
                  color: modelData.isDefault ? drawer.fgPrimary : drawer.fgMuted
                  font.pixelSize: Style.font.caption
                  font.bold: modelData.isDefault
                  elide: Text.ElideRight
                }

                PlainText {
                  anchors.verticalCenter: parent.verticalCenter
                  visible: modelData.isDefault
                  text: "󰄬"
                  color: drawer.accent
                  font.pixelSize: Style.font.body
                }
              }

              MouseArea {
                id: srcItemMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: tab.selectSource(modelData)
              }
            }

            PlainText {
              anchors.centerIn: parent
              visible: tab.sourceRows.length === 0
              text: drawer.strings.t("media.noDevices")
              color: drawer.fgMuted
              font.pixelSize: Style.font.caption
            }
          }
        }
      }
    }
    }
  }
}
