import QtQuick
import QtQuick.Layouts
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import Quickshell.Services.Mpris
import Quickshell.Services.UPower
import qs.Commons
import qs.Commons as Commons
import qs.Ui

Item {
  id: root

  // --------------------------------------------------- Service.qml contract
  property string backgroundPath: ""
  property string videoPosterPath: ""
  property int backgroundVersion: 0
  property string backgroundVersionPrefix: "v"
  property size wallpaperDecodeSize: Qt.size(0, 0)
  property bool fingerprintConfigured: false
  property bool fingerprintUnavailable: false
  property bool authenticatingPassword: false
  property string failureMessage: ""
  property int failedAttempts: 0
  property bool inputEnabled: true
  property bool loadBackground: true
  property string passwordText: ""
  property bool syncingPasswordText: false

  signal submitPassword(string password)
  signal passwordTextEdited(string password)
  signal clearFailureRequested()
  signal wakeRequested()

  // --------------------------------------------------------- Curtain state
  property bool curtainActive: false
  property bool forceLogin: false  // preview only
  readonly property bool showCurtainLogin: root.curtainActive
    || root.forceLogin
    || root.passwordText.length > 0
    || root.authenticatingPassword
    || root.errorState
    || root.failedAttempts > 0

  function liftCurtain() {
    if (!root.curtainActive) root.curtainActive = true
    root.wakeRequested()
    root.forcePasswordFocus()
  }

  function lowerCurtain() {
    if (root.authenticatingPassword) return
    if (passwordInput.text.length > 0 || root.failureMessage.length > 0) return
    root.curtainActive = false
  }

  // ----------------------------------------------------------------- Style
  // Text sits on a dimmed wallpaper, so it stays white in every theme.
  readonly property color ink: "#ffffff"
  readonly property color inkSoft: Qt.rgba(1, 1, 1, 0.72)
  readonly property color inkFaint: Qt.rgba(1, 1, 1, 0.48)
  readonly property color danger: "#ff8a80"
  readonly property string uiFont: "Adwaita Sans"
  readonly property string iconFont: Style.font.family
  readonly property real uiScale: height > 0 ? Math.max(0.85, Math.min(1.35, height / 720.0)) : 1.0
  function px(value) { return Math.round(value * root.uiScale) }

  readonly property int fieldWidth: Math.min(px(220), Math.max(180, width - px(48)))
  readonly property int fieldHeight: px(34)
  readonly property int fieldFontSize: px(12)
  readonly property int passwordDotFontSize: px(11)
  readonly property int passwordDotLetterSpacing: px(3)
  readonly property string placeholderText: Commons.I18n.t("lock.enterPassword")
  readonly property real fingerprintReserve: fingerprintConfigured ? px(18) : 0
  readonly property real passwordDotScale: dotMetrics.advanceWidth > 0
    ? Math.min(1, (passwordInput.width - 4) / dotMetrics.advanceWidth)
    : 1
  readonly property bool showPasswordCursor: inputEnabled && !authenticatingPassword && failureMessage.length === 0
  readonly property bool errorState: failureMessage.length > 0
  readonly property bool video: Util.isVideoPath(root.backgroundPath)
  readonly property string userName: Quickshell.env("USER") || Quickshell.env("LOGNAME") || "user"

  // ----------------------------------------------------------------- Clock
  property date nowDate: new Date()
  readonly property var activeLocale: Qt.locale(Commons.I18n.formatLocale)
  readonly property string timeText: nowDate.toLocaleTimeString(activeLocale, "HH:mm")
  readonly property string dateText: nowDate.toLocaleDateString(activeLocale, "dddd, d MMMM")

  Timer {
    interval: 1000
    running: root.loadBackground
    repeat: true
    triggeredOnStart: true
    onTriggered: root.nowDate = new Date()
  }

  // ------------------------------------------------------- Live Battery UI
  readonly property bool batteryPresent: !!(UPower.displayDevice && UPower.displayDevice.isPresent)
  readonly property int batteryPercent: batteryPresent
    ? Math.max(0, Math.min(100, Math.round(Number(UPower.displayDevice.percentage || 0) * 100)))
    : -1
  readonly property bool batteryCharging: batteryPresent
    && UPower.displayDevice.state === UPowerDeviceState.Charging
  readonly property bool batteryFull: batteryPresent
    && (UPower.displayDevice.state === UPowerDeviceState.FullyCharged || batteryPercent >= 99)
  readonly property bool batteryLow: batteryPresent && !batteryCharging && batteryPercent <= 20
  readonly property string batteryIcon: {
    if (!batteryPresent) return "󰚥"
    if (batteryCharging) return "󰂄"
    if (batteryPercent >= 90) return "󰁹"
    if (batteryPercent >= 70) return "󰂀"
    if (batteryPercent >= 50) return "󰁾"
    if (batteryPercent >= 30) return "󰁼"
    if (batteryPercent >= 15) return "󰁻"
    return "󰂃"
  }
  readonly property string batteryLabel: batteryPresent
    ? (Commons.I18n.formatNumber(batteryPercent) + "%")
    : "AC"

  // ------------------------------------------------------- MPRIS Media UI
  readonly property var activePlayer: {
    var list = (Mpris.players && Mpris.players.values) ? Mpris.players.values : []
    var firstPlaying = null
    var firstAny = null
    for (var i = 0; i < list.length; i++) {
      var p = list[i]
      if (!p) continue
      if (!firstAny) firstAny = p
      if (p.playbackState === MprisPlaybackState.Playing) {
        firstPlaying = p
        break
      }
    }
    return firstPlaying || firstAny
  }
  readonly property bool hasMedia: !!activePlayer && (
    String(activePlayer.trackTitle || "").trim().length > 0
    || activePlayer.playbackState === MprisPlaybackState.Playing
  )
  readonly property bool mediaPlaying: !!activePlayer && activePlayer.playbackState === MprisPlaybackState.Playing
  readonly property string mediaTitle: {
    if (!activePlayer) return ""
    var t = String(activePlayer.trackTitle || "").trim()
    return t.length > 0 ? t : "Unknown track"
  }
  readonly property string mediaArtist: {
    if (!activePlayer) return ""
    var a = String(activePlayer.trackArtist || "").trim()
    if (a.length > 0) return a
    var id = String(activePlayer.identity || "").trim()
    return id.length > 0 ? id : "Media player"
  }

  component Label: Text {
    textFormat: Text.PlainText
    font.family: root.uiFont
    font.pixelSize: root.px(12)
    color: root.inkSoft
  }

  component Glyph: Text {
    textFormat: Text.PlainText
    font.family: root.iconFont
    font.pixelSize: root.px(12)
    color: root.inkSoft
  }

  // Bare text or icon that brightens under the pointer.
  component Action: Item {
    id: action
    property string label: ""
    property bool icon: false
    signal triggered()
    implicitWidth: actionText.implicitWidth + root.px(12)
    implicitHeight: root.px(24)

    Text {
      id: actionText
      anchors.centerIn: parent
      textFormat: Text.PlainText
      text: action.label
      font.family: action.icon ? root.iconFont : root.uiFont
      font.pixelSize: root.px(action.icon ? 13 : 12)
      color: actionMouse.containsMouse ? root.ink : root.inkFaint
    }

    MouseArea {
      id: actionMouse
      anchors.fill: parent
      enabled: root.showCurtainLogin
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: {
        action.triggered()
        root.wakeRequested()
        root.forcePasswordFocus()
      }
    }
  }

  // ----------------------------------------- Password & Focus Preservation
  function forcePasswordFocus() {
    passwordInput.forceActiveFocus()
  }

  function clearPassword() {
    passwordTextEdited("")
  }

  function dropsAutoRepeat(key) {
    return key !== Qt.Key_Backspace && key !== Qt.Key_Delete
  }

  function syncPasswordText() {
    if (passwordInput.text === passwordText) return
    syncingPasswordText = true
    passwordInput.text = passwordText
    syncingPasswordText = false
  }

  function restorePasswordFocus() {
    if (inputEnabled && passwordInput.enabled && !passwordInput.activeFocus) forcePasswordFocus()
  }

  onPasswordTextChanged: {
    syncPasswordText()
    if (passwordText.length > 0 && !curtainActive) curtainActive = true
  }
  onInputEnabledChanged: {
    if (inputEnabled) Qt.callLater(forcePasswordFocus)
  }
  onFailedAttemptsChanged: {
    if (failedAttempts > 0) {
      curtainActive = true
      shakeAnim.restart()
    }
  }
  onLoadBackgroundChanged: {
    if (loadBackground) {
      root.nowDate = new Date()
      if (passwordText.length === 0 && !authenticatingPassword && failureMessage.length === 0) {
        curtainActive = false
      }
    } else {
      curtainActive = false
    }
  }

  Window.onActiveFocusItemChanged: Qt.callLater(restorePasswordFocus)
  Component.onCompleted: {
    syncPasswordText()
    if (inputEnabled) Qt.callLater(forcePasswordFocus)
  }

  TextMetrics {
    id: dotMetrics
    font.family: root.uiFont
    font.pixelSize: root.passwordDotFontSize
    font.letterSpacing: root.passwordDotLetterSpacing
    text: "●".repeat(passwordInput.text.length)
  }

  // ========================================================== ROOT SURFACE
  Rectangle {
    anchors.fill: parent
    color: "#101114"

    BackgroundMedia {
      id: wallpaper
      objectName: "lockWallpaper"
      anchors.fill: parent
      path: root.loadBackground ? (root.video ? root.videoPosterPath : root.backgroundPath) : ""
      version: root.backgroundVersion
      versionPrefix: root.backgroundVersionPrefix
      cached: true
      constrainDecode: true
      decodeSize: root.wallpaperDecodeSize.width > 0 && root.wallpaperDecodeSize.height > 0
        ? root.wallpaperDecodeSize
        : Qt.size(width, height)
    }

    // Sharp at rest, softened once the password field is up.
    MultiEffect {
      anchors.fill: wallpaper
      source: wallpaper
      autoPaddingEnabled: false
      blurEnabled: root.loadBackground && wallpaper.ready
      blur: root.showCurtainLogin ? 0.8 : 0.0
      blurMax: 64
      Behavior on blur {
        NumberAnimation { duration: Style.duration(320); easing.type: Easing.OutCubic }
      }
    }

    // Darkest behind the clock and the bottom row.
    Rectangle {
      anchors.fill: parent
      gradient: Gradient {
        GradientStop { position: 0.0; color: Qt.rgba(0, 0, 0, 0.46) }
        GradientStop { position: 0.45; color: Qt.rgba(0, 0, 0, 0.22) }
        GradientStop { position: 1.0; color: Qt.rgba(0, 0, 0, 0.50) }
      }
    }

    Rectangle {
      anchors.fill: parent
      color: Qt.rgba(0, 0, 0, 0.18)
      opacity: root.showCurtainLogin ? 1 : 0
      Behavior on opacity { NumberAnimation { duration: Style.duration(320) } }
    }

    // Surface wake & lift-curtain catcher
    MouseArea {
      anchors.fill: parent
      hoverEnabled: true
      onClicked: {
        if (!root.showCurtainLogin) {
          root.liftCurtain()
        } else {
          root.wakeRequested()
          root.forcePasswordFocus()
        }
      }
      onPositionChanged: root.wakeRequested()
    }

    // Date and time: the one element that never moves.
    Column {
      anchors.horizontalCenter: parent.horizontalCenter
      y: Math.round(parent.height * 0.11)
      spacing: -root.px(2)
      layer.enabled: true
      layer.effect: MultiEffect {
        shadowEnabled: true
        shadowColor: "#000000"
        shadowOpacity: 0.28
        shadowBlur: 0.8
        shadowVerticalOffset: 1
      }

      Label {
        anchors.horizontalCenter: parent.horizontalCenter
        text: root.dateText
        font.pixelSize: root.px(14)
        font.weight: Font.Medium
      }

      Label {
        anchors.horizontalCenter: parent.horizontalCenter
        text: root.timeText
        color: root.ink
        font.pixelSize: root.px(64)
        font.weight: Font.Light
        font.features: { "tnum": 1 }
      }
    }

    Label {
      anchors.horizontalCenter: parent.horizontalCenter
      anchors.bottom: parent.bottom
      anchors.bottomMargin: root.px(24)
      text: "Press any key to unlock"
      font.pixelSize: root.px(11)
      color: root.inkFaint
      opacity: root.showCurtainLogin ? 0 : 1
      Behavior on opacity { NumberAnimation { duration: Style.duration(200) } }
    }

    // Kept visible (opacity only) so passwordInput holds keyboard focus and
    // receives the very first keystroke.
    Item {
      anchors.fill: parent
      opacity: root.showCurtainLogin ? 1 : 0
      Behavior on opacity {
        NumberAnimation { duration: Style.duration(220); easing.type: Easing.OutCubic }
      }

      Column {
        anchors.horizontalCenter: parent.horizontalCenter
        y: Math.round(parent.height * 0.70) + (root.showCurtainLogin ? 0 : root.px(8))
        spacing: root.px(9)
        Behavior on y {
          NumberAnimation { duration: Style.duration(260); easing.type: Easing.OutCubic }
        }

        Label {
          anchors.horizontalCenter: parent.horizontalCenter
          text: root.userName
          color: root.ink
          font.pixelSize: root.px(13)
          font.weight: Font.Medium
        }

        Item {
          anchors.horizontalCenter: parent.horizontalCenter
          width: root.fieldWidth
          height: root.fieldHeight

          Rectangle {
            id: inputField
            width: parent.width
            height: parent.height
            radius: height / 2
            color: Qt.rgba(1, 1, 1, 0.14)
            border.width: 1
            border.color: root.errorState ? root.danger
              : Qt.rgba(1, 1, 1, passwordInput.text.length > 0 ? 0.34 : 0.18)
            clip: true
            Behavior on border.color { ColorAnimation { duration: Style.duration(150) } }

            SequentialAnimation {
              id: shakeAnim
              NumberAnimation { target: inputField; property: "x"; to: -8; duration: Style.duration(45) }
              NumberAnimation { target: inputField; property: "x"; to: 8; duration: Style.duration(45) }
              NumberAnimation { target: inputField; property: "x"; to: -4; duration: Style.duration(40) }
              NumberAnimation { target: inputField; property: "x"; to: 4; duration: Style.duration(40) }
              NumberAnimation { target: inputField; property: "x"; to: 0; duration: Style.duration(40) }
            }

            TextInput {
              id: passwordInput
              anchors.fill: parent
              anchors.leftMargin: root.px(14) + root.fingerprintReserve
              anchors.rightMargin: root.px(14) + root.fingerprintReserve
              verticalAlignment: TextInput.AlignVCenter
              horizontalAlignment: TextInput.AlignHCenter
              activeFocusOnPress: true
              clip: true
              enabled: root.inputEnabled && !root.authenticatingPassword
              readOnly: root.authenticatingPassword
              echoMode: TextInput.Password
              passwordCharacter: "\u25CF"
              passwordMaskDelay: 0
              color: root.ink
              selectionColor: Qt.rgba(1, 1, 1, 0.3)
              selectedTextColor: root.ink
              font.family: root.uiFont
              font.pixelSize: text.length > 0
                ? Math.max(1, Math.floor(root.passwordDotFontSize * root.passwordDotScale))
                : root.fieldFontSize
              font.letterSpacing: text.length > 0 ? root.passwordDotLetterSpacing * root.passwordDotScale : 0
              cursorVisible: activeFocus && root.showPasswordCursor && text.length > 0
              cursorDelegate: Rectangle {
                width: 1
                color: root.ink
                visible: passwordInput.cursorVisible
              }

          onTextChanged: {
            if (!root.syncingPasswordText) root.passwordTextEdited(text)
            if (text.length > 0) {
              if (!root.curtainActive) root.curtainActive = true
              root.wakeRequested()
            }
            if (text.length > 0 && root.failureMessage.length > 0) root.clearFailureRequested()
          }

          onAccepted: {
            if (!root.showCurtainLogin) {
              root.liftCurtain()
              return
            }
            var submitted = root.passwordText
            root.passwordTextEdited("")
            if (submitted.length > 0) root.submitPassword(submitted)
          }

          Keys.onPressed: function(event) {
            root.wakeRequested()
            if (event.isAutoRepeat && root.dropsAutoRepeat(event.key)) {
              event.accepted = true
              return
            }
            if (!root.showCurtainLogin) {
              if (event.key === Qt.Key_Space || event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                  || event.key === Qt.Key_Up || event.key === Qt.Key_Down
                  || event.key === Qt.Key_Left || event.key === Qt.Key_Right
                  || event.key === Qt.Key_Tab) {
                root.liftCurtain()
                event.accepted = true
                return
              }
            }
            if (event.key === Qt.Key_Escape) {
              if (root.passwordText.length > 0) {
                root.passwordTextEdited("")
              } else if (root.failureMessage.length > 0) {
                root.clearFailureRequested()
              } else if (root.showCurtainLogin) {
                root.lowerCurtain()
              }
              event.accepted = true
              return
            }
            if (event.modifiers & Qt.ControlModifier && event.key === Qt.Key_U) {
              root.passwordTextEdited("")
              event.accepted = true
            }
          }
            }

            Label {
              anchors.fill: passwordInput
              visible: passwordInput.text.length === 0
              text: root.authenticatingPassword
                ? Commons.I18n.t("lock.checking")
                : (root.errorState ? root.failureMessage : root.placeholderText)
              color: root.errorState ? root.danger : root.inkFaint
              font.pixelSize: root.fieldFontSize
              horizontalAlignment: Text.AlignHCenter
              verticalAlignment: Text.AlignVCenter
              elide: Text.ElideRight
            }

            Glyph {
              objectName: "fingerprintIndicator"
              anchors.right: parent.right
              anchors.rightMargin: root.px(12)
              anchors.verticalCenter: parent.verticalCenter
              visible: root.fingerprintConfigured
              text: root.fingerprintUnavailable ? "󰺱" : "󰈷"
              color: root.fingerprintUnavailable ? root.danger : root.inkSoft
            }
          }
        }

        Label {
          objectName: "fingerprintUnavailableNotice"
          anchors.horizontalCenter: parent.horizontalCenter
          height: root.px(16)
          text: !root.fingerprintConfigured ? ""
            : (root.fingerprintUnavailable
              ? Commons.I18n.t("lock.fingerprintUnavailable")
              : "or touch the fingerprint sensor")
          color: root.fingerprintUnavailable ? root.danger : root.inkFaint
          font.pixelSize: root.px(11)
        }
      }

      Row {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: root.px(18)
        spacing: root.px(14)

        Action { label: "Suspend"; onTriggered: Util.execArgv(["omarchy-sleep-guard", "suspend"]) }
        Action { label: "Hibernate"; onTriggered: Util.execArgv(["omarchy-sleep-guard", "hibernate"]) }
      }
    }

    // Now playing, bottom left. Controls appear with the password field.
    Row {
      anchors.left: parent.left
      anchors.bottom: parent.bottom
      anchors.leftMargin: root.px(28)
      anchors.bottomMargin: root.px(18)
      height: root.px(24)
      spacing: root.px(10)
      visible: root.hasMedia

      Column {
        anchors.verticalCenter: parent.verticalCenter
        width: Math.min(implicitWidth, root.px(180))

        Label {
          width: Math.min(implicitWidth, root.px(180))
          text: root.mediaTitle
          color: root.ink
          font.pixelSize: root.px(11)
          font.weight: Font.Medium
          elide: Text.ElideRight
        }
        Label {
          width: Math.min(implicitWidth, root.px(180))
          text: root.mediaArtist
          color: root.inkFaint
          font.pixelSize: root.px(10)
          elide: Text.ElideRight
        }
      }

      Row {
        anchors.verticalCenter: parent.verticalCenter
        visible: root.showCurtainLogin
        Action {
          icon: true; label: "󰒮"
          onTriggered: if (root.activePlayer && root.activePlayer.canGoPrevious) root.activePlayer.previous()
        }
        Action {
          icon: true; label: root.mediaPlaying ? "󰏤" : "󰐊"
          onTriggered: if (root.activePlayer && root.activePlayer.canTogglePlaying) root.activePlayer.togglePlaying()
        }
        Action {
          icon: true; label: "󰒭"
          onTriggered: if (root.activePlayer && root.activePlayer.canGoNext) root.activePlayer.next()
        }
      }
    }

    Row {
      anchors.right: parent.right
      anchors.bottom: parent.bottom
      anchors.rightMargin: root.px(28)
      anchors.bottomMargin: root.px(18)
      height: root.px(24)
      spacing: root.px(6)

      Glyph {
        anchors.verticalCenter: parent.verticalCenter
        text: root.batteryIcon
        color: root.batteryLow ? root.danger : root.inkSoft
      }
      Label {
        anchors.verticalCenter: parent.verticalCenter
        text: root.batteryLabel
        color: root.batteryLow ? root.danger : root.inkSoft
        font.pixelSize: root.px(11)
      }
    }
  }
}
