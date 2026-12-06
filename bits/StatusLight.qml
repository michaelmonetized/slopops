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
  color: status === "ok" ? "#a6e3a1" : status === "warn" ? "#f9e2af" : status === "down" ? "#f38ba8" : "#585b70"
  opacity: status === "na" ? 0.45 : 1.0

  HoverHandler {
    id: hover
  }

  PanelToolTip {
    visible: hover.hovered && light.tooltipText !== ""
    text: light.tooltipText
  }
}
