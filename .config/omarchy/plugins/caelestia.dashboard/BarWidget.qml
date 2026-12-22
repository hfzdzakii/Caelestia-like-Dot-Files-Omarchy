import QtQuick
import Quickshell
import qs.Ui as Ui
import qs.Commons
import qs.Commons as Commons

Ui.BarWidget {
  id: root
  moduleName: "caelestia.dashboard"

  readonly property string home: Quickshell.env("HOME")

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  Ui.BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: "󰕮"
    tooltipText: strings.t("widget.tooltip")
    onPressed: function(mouseButton) {
      if (!root.bar) return
      if (mouseButton === Qt.RightButton) {
        Util.execArgv([root.home + "/.local/bin/omarchy-material-wallpaper"])
        return
      }
      if (root.bar.shell && typeof root.bar.shell.toggle === "function") {
        root.bar.shell.toggle("caelestia.dashboard", "{}")
      } else {
        root.bar.run("omarchy-shell shell toggle caelestia.dashboard '{}'")
      }
    }
  }
}
