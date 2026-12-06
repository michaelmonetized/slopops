import QtQuick
import qs.Ui

// Small round status light. status: "ok" | "warn" | "down" | "na"
Rectangle {
  id: light

  property string status: "na"
  property string tooltipText: ""

  width: 9
  height: 9
  radius: 5
  anchors.verticalCenter: parent ? parent.verticalCenter : undefined
  color: status === "ok" ? "#a6e3a1" : status === "warn" ? "#f9e2af" : status === "down" ? "#f38ba8" : "#7f849c"
  opacity: 1.0
  border.width: 1
  border.color: status === "na" ? "#9399b2" : Qt.darker(color, 1.35)

  HoverHandler {
    id: hover
  }

  PanelToolTip {
    visible: hover.hovered && light.tooltipText !== ""
    text: light.tooltipText
  }
}
