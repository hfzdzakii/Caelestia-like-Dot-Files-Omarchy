import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Power icon placed at the bottom of the vertical bar with a thin horizontal
// rule separating it from the widgets above. Clicking toggles the right-edge
// power drawer (caelestia.session overlay).
BarWidget {
  id: root
  moduleName: "caelestia.session"

  implicitWidth: layout.implicitWidth
  implicitHeight: layout.implicitHeight

  readonly property bool sessionOpen: !!(root.bar && root.bar.shell && root.bar.shell.isPluginOpen("caelestia.session"))
  readonly property color dividerColor: Util.alpha(root.bar ? root.bar.barForeground : Commons.Color.foreground, 0.22)

  Column {
    id: layout
    width: root.vertical ? root.barSize : button.implicitWidth
    spacing: Style.space(4)

    Item {
      visible: root.vertical
      width: parent.width
      height: Style.space(5)

      Rectangle {
        anchors.centerIn: parent
        width: Style.space(18)
        height: 1
        radius: 0.5
        color: root.dividerColor
      }
    }

    BarIconButton {
      id: button
      width: root.vertical ? parent.width : implicitWidth
      bar: root.bar
      text: "󰐥"
      active: root.sessionOpen
      activeColor: Commons.Color.accent
      tooltipText: root.sessionOpen ? "" : "Power"
      onPressed: function(mouseButton) {
        if (mouseButton === Qt.LeftButton && root.bar && root.bar.shell) {
          root.bar.shell.toggle("caelestia.session", "")
        }
      }
    }
  }
}
