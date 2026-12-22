import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Services.Mpris
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Minimalist editorial desktop clock + date + subtle MPRIS now-playing line
// rendered strictly behind all application windows and above the wallpaper.
Item {
  id: root

  property var shell: null
  property var manifest: null

  readonly property var barState: shell && shell.bar ? shell.bar : null
  readonly property string barPosition: barState && barState.position ? String(barState.position) : "left"
  readonly property bool barHidden: !!(barState && barState.barHidden === true)

  // Minute-precision system clock: wakes only once per minute (~0% idle CPU).
  SystemClock {
    id: clock
    precision: SystemClock.Minutes
  }

  // Follow Omarchy's live language selection rather than the process locale.
  readonly property var formatLocale: Qt.locale(Commons.I18n.formatLocale)
  readonly property string hourText: clock.date.toLocaleString(formatLocale, "HH")
  readonly property string minuteText: clock.date.toLocaleString(formatLocale, "mm")
  readonly property string dateText: clock.date.toLocaleString(formatLocale, "dddd, d MMMM").toUpperCase()

  readonly property var players: Mpris.players ? Mpris.players.values : []

  function cleanTrackField(value) {
    var text = String(value || "").replace(/\s+/g, " ").trim()
    return text.length > 100 ? text.slice(0, 100) : text
  }

  readonly property var activePlayer: {
    var list = root.players
    if (!list || list.length === 0) return null
    for (var i = 0; i < list.length; i++) {
      var p = list[i]
      if (!p || !p.isPlaying) continue
      if (cleanTrackField(p.trackTitle) || cleanTrackField(p.trackArtist)) return p
    }
    return null
  }

  readonly property string nowPlayingText: {
    var p = root.activePlayer
    if (!p) return ""
    var title = cleanTrackField(p.trackTitle)
    var artist = cleanTrackField(p.trackArtist)
    if (title && artist) return title + " — " + artist
    return title || artist
  }

  readonly property bool hasNowPlaying: nowPlayingText.length > 0

  function barThicknessFor(screenName) {
    if (root.barHidden) return 0
    if (root.barState) {
      var sizes = root.barState.barSizes
      var key = String(screenName || "")
      if (sizes && Object.prototype.hasOwnProperty.call(sizes, key)) {
        var perScreen = Number(sizes[key])
        if (isFinite(perScreen) && perScreen > 0) return perScreen
      }
      var shared = Number(root.barState.barSize)
      if (isFinite(shared) && shared > 0) return shared
    }
    var vertical = root.barPosition === "left" || root.barPosition === "right"
    return vertical ? Style.bar.sizeVertical : Style.bar.sizeHorizontal
  }

  Variants {
    id: clockWindows
    model: Quickshell.screens

    delegate: Component {
      PanelWindow {
        id: clockWindow
        required property var modelData

        screen: modelData
        visible: true
        color: "transparent"
        surfaceFormat.opaque: false
        updatesEnabled: true

        anchors {
          top: true
          bottom: true
          left: true
          right: true
        }

        // Bottom layer sits strictly ABOVE omarchy-background (WlrLayer.Background)
        // so wallpaper remaps or video wallpapers never cover the clock, while
        // remaining strictly BEHIND every tiled, floating, and fullscreen window.
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.namespace: "caelestia-ambient-clock"
        WlrLayershell.layer: WlrLayer.Bottom
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

        // Empty input mask: 100% click-through (even desktop double-click reaches
        // omarchy-background beneath it).
        mask: Region {}

        Binding { target: clockWindow.contentItem; property: "LayoutMirroring.enabled"; value: Commons.I18n.rightToLeft }
        Binding { target: clockWindow.contentItem; property: "LayoutMirroring.childrenInherit"; value: true }

        readonly property int barThickness: root.barThicknessFor(screen ? screen.name : "")
        readonly property int bezelInset: 7
        readonly property int topClearance: (!root.barHidden && root.barPosition === "top") ? barThickness : bezelInset
        readonly property int rightClearance: (!root.barHidden && root.barPosition === "right") ? barThickness : bezelInset
        readonly property int leftClearance: (!root.barHidden && root.barPosition === "left") ? barThickness : bezelInset

        // Editorial upper-right placement with generous breathing room, safely
        // proportioned for 1200x675 logical screens and larger monitors alike.
        Rectangle {
          id: pill
          anchors.top: parent.top
          anchors.right: parent.right
          anchors.topMargin: clockWindow.topClearance + 32
          anchors.rightMargin: clockWindow.rightClearance + 38

          readonly property real mediaNaturalWidth: musicGlyph.implicitWidth + 6 + trackLabel.implicitWidth
          readonly property real contentWidth: Math.min(
            296,
            Math.max(
              timeRow.implicitWidth,
              dateLabel.implicitWidth,
              root.hasNowPlaying ? mediaNaturalWidth : 0
            )
          )

          width: Math.max(contentWidth + 44, 210)
          height: contentColumn.implicitHeight + 32
          radius: 20
          color: Util.alpha(Commons.Color.background, 0.48)
          border.width: 1
          border.color: Util.alpha(Commons.Color.accent, 0.22)

          layer.enabled: true
          layer.smooth: true
          layer.effect: MultiEffect {
            shadowEnabled: true
            shadowColor: Commons.Color.background
            shadowBlur: 0.7
            shadowOpacity: 0.45
            shadowVerticalOffset: 4
            shadowHorizontalOffset: 0
            autoPaddingEnabled: true
          }

          Behavior on color {
            ColorAnimation {
              duration: Style.duration(250)
              easing.type: Easing.OutCubic
            }
          }

          Behavior on border.color {
            ColorAnimation {
              duration: Style.duration(250)
              easing.type: Easing.OutCubic
            }
          }

          Behavior on height {
            NumberAnimation {
              duration: Style.duration(180)
              easing.type: Easing.OutCubic
            }
          }

          Column {
            id: contentColumn
            anchors.centerIn: parent
            width: pill.contentWidth
            spacing: 6

            // Time readout (HH:mm) — stays LTR even in mirrored RTL layouts.
            Row {
              id: timeRow
              LayoutMirroring.enabled: false
              LayoutMirroring.childrenInherit: true
              anchors.right: parent.right
              spacing: 2

              Text {
                textFormat: Text.PlainText
                text: root.hourText
                color: Commons.Color.foreground
                font.family: Style.font.family
                font.pixelSize: 58
                font.weight: Font.DemiBold
                font.letterSpacing: -1.5

                Behavior on color {
                  ColorAnimation {
                    duration: Style.duration(250)
                    easing.type: Easing.OutCubic
                  }
                }
              }

              Text {
                textFormat: Text.PlainText
                text: ":"
                color: Commons.Color.accent
                font.family: Style.font.family
                font.pixelSize: 54
                font.weight: Font.Light
                anchors.verticalCenter: parent.verticalCenter
                anchors.verticalCenterOffset: -3

                Behavior on color {
                  ColorAnimation {
                    duration: Style.duration(250)
                    easing.type: Easing.OutCubic
                  }
                }
              }

              Text {
                textFormat: Text.PlainText
                text: root.minuteText
                color: Util.alpha(Commons.Color.foreground, 0.88)
                font.family: Style.font.family
                font.pixelSize: 58
                font.weight: Font.Light
                font.letterSpacing: -1.5

                Behavior on color {
                  ColorAnimation {
                    duration: Style.duration(250)
                    easing.type: Easing.OutCubic
                  }
                }
              }
            }

            // Crisp uppercase date line.
            Text {
              id: dateLabel
              width: pill.contentWidth
              horizontalAlignment: Text.AlignRight
              textFormat: Text.PlainText
              text: root.dateText
              elide: Text.ElideRight
              maximumLineCount: 1
              color: Commons.Color.accent
              font.family: Style.font.family
              font.pixelSize: 11
              font.weight: Font.Medium
              font.letterSpacing: 1.8

              Behavior on color {
                ColorAnimation {
                  duration: Style.duration(250)
                  easing.type: Easing.OutCubic
                }
              }
            }

            // Subtle accent hairline + MPRIS now-playing readout.
            Item {
              id: mediaBlock
              width: pill.contentWidth
              height: root.hasNowPlaying ? mediaRow.implicitHeight + 12 : 0
              opacity: root.hasNowPlaying ? 1 : 0
              clip: true

              Behavior on height {
                NumberAnimation {
                  duration: Style.duration(root.hasNowPlaying ? 180 : 120)
                  easing.type: Easing.OutCubic
                }
              }

              Behavior on opacity {
                NumberAnimation {
                  duration: Style.duration(root.hasNowPlaying ? 180 : 120)
                  easing.type: Easing.OutCubic
                }
              }

              Rectangle {
                anchors.top: parent.top
                anchors.topMargin: 4
                anchors.right: parent.right
                width: 32
                height: 1
                radius: 1
                color: Util.alpha(Commons.Color.accent, 0.45)
              }

              Row {
                id: mediaRow
                anchors.bottom: parent.bottom
                anchors.right: parent.right
                spacing: 6

                Text {
                  id: musicGlyph
                  anchors.verticalCenter: parent.verticalCenter
                  textFormat: Text.PlainText
                  text: "♪"
                  color: Commons.Color.accent
                  font.family: Style.font.family
                  font.pixelSize: 12
                  font.weight: Font.Medium
                }

                Text {
                  id: trackLabel
                  anchors.verticalCenter: parent.verticalCenter
                  width: Math.min(implicitWidth, Math.max(0, pill.contentWidth - musicGlyph.implicitWidth - mediaRow.spacing))
                  textFormat: Text.PlainText
                  text: root.nowPlayingText
                  elide: Text.ElideRight
                  maximumLineCount: 1
                  color: Util.alpha(Commons.Color.foreground, 0.84)
                  font.family: Style.font.family
                  font.pixelSize: 11
                  font.weight: Font.Normal
                }
              }
            }
          }
        }
      }
    }
  }
}
