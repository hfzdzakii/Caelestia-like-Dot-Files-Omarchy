import QtQuick
import qs.Commons

Item {
  id: root

  property bool active: false
  property var memeFiles: []
  property int currentIndex: 0
  property real spriteOpacity: 1.0

  signal wakeRequested()

  readonly property string currentSource: {
    if (!active || !memeFiles || currentIndex < 0 || currentIndex >= memeFiles.length) return ""
    var path = String(memeFiles[currentIndex] || "").trim()
    return path.length > 0 ? ("file://" + path) : ""
  }

  property bool armed: false
  property bool hasAnchorPos: false
  property real anchorX: 0
  property real anchorY: 0

  visible: opacity > 0.001
  opacity: active ? 1.0 : 0.0
  focus: active

  Behavior on opacity {
    NumberAnimation {
      duration: Style.duration(180)
      easing.type: Easing.OutCubic
    }
  }

  function armForActivation() {
    armed = false
    hasAnchorPos = false
    armTimer.restart()
    Qt.callLater(function() {
      if (root.active) root.forceActiveFocus()
    })
  }

  onActiveChanged: {
    if (active) {
      armForActivation()
    } else {
      armed = false
      hasAnchorPos = false
      armTimer.stop()
    }
  }

  Component.onCompleted: {
    if (active) armForActivation()
  }

  Timer {
    id: armTimer
    interval: 500
    repeat: false
    onTriggered: {
      if (root.active) root.armed = true
    }
  }

  Keys.onPressed: function(event) {
    if (!root.active) return
    event.accepted = true
    if (root.armed) root.wakeRequested()
  }

  Rectangle {
    anchors.fill: parent
    color: "#000000"

    AnimatedImage {
      id: sprite
      anchors.centerIn: parent
      source: root.currentSource
      playing: root.active && root.currentSource.length > 0
      paused: false
      smooth: false
      mipmap: false
      cache: false
      asynchronous: false
      fillMode: Image.PreserveAspectFit

      readonly property real srcW: sourceSize.width > 0 ? sourceSize.width : 96
      readonly property real srcH: sourceSize.height > 0 ? sourceSize.height : 54
      readonly property int intScale: Math.max(
        1,
        Math.floor(Math.min((parent.width * 0.92) / srcW, (parent.height * 0.92) / srcH))
      )

      width: srcW * intScale
      height: srcH * intScale
      opacity: root.spriteOpacity

      Behavior on opacity {
        NumberAnimation {
          duration: Style.duration(240)
          easing.type: Easing.OutCubic
        }
      }
    }

    MouseArea {
      anchors.fill: parent
      enabled: root.active
      hoverEnabled: root.active
      acceptedButtons: Qt.AllButtons
      cursorShape: root.active ? Qt.BlankCursor : Qt.ArrowCursor

      onPressed: function(mouse) {
        mouse.accepted = true
        if (root.armed) root.wakeRequested()
      }

      onWheel: function(wheel) {
        wheel.accepted = true
        if (root.armed) root.wakeRequested()
      }

      onPositionChanged: function(mouse) {
        if (!root.armed) {
          root.hasAnchorPos = true
          root.anchorX = mouse.x
          root.anchorY = mouse.y
          return
        }
        if (!root.hasAnchorPos) {
          root.hasAnchorPos = true
          root.anchorX = mouse.x
          root.anchorY = mouse.y
          return
        }
        var dx = mouse.x - root.anchorX
        var dy = mouse.y - root.anchorY
        if (dx * dx + dy * dy >= 196) {
          root.wakeRequested()
        }
      }
    }
  }
}
