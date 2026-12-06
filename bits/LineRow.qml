import QtQuick
import qs.Commons
import qs.Commons as Commons

// One row in a tab list: main line with optional right-aligned extras.
Rectangle {
  id: row

  property string title: ""
  property string sub: ""
  property string meta: ""
  property bool pinnedRow: false
  property bool keyboardSelected: false
  signal activated
  default property alias content: extra.children

  height: Math.max(30, mainCol.implicitHeight + 10)
  radius: 6
  color: pinnedRow ? ((mouse.containsMouse || keyboardSelected) ? "#40f38ba8" : "#28f38ba8") : (mouse.containsMouse || keyboardSelected) ? "#14ffffff" : "transparent"

  // Declared first so right-aligned controls in `extra` sit above in z-order.
  MouseArea {
    id: mouse
    anchors.fill: parent
    hoverEnabled: true
    acceptedButtons: Qt.LeftButton
    cursorShape: Qt.PointingHandCursor
    onClicked: row.activated()
  }

  Column {
    id: mainCol
    anchors.left: parent.left
    anchors.right: parent.right
    anchors.rightMargin: extra.width > 0 ? extra.width + 12 : (metaText.visible ? metaText.implicitWidth + 16 : 8)
    anchors.verticalCenter: parent.verticalCenter
    spacing: 2

    Text {
      width: parent.width
      elide: Text.ElideRight
      textFormat: Text.PlainText
      text: row.title
      color: Commons.Color.popups.text
      font.pixelSize: 18
      font.family: Style.font.family
    }

    Text {
      visible: row.sub !== ""
      width: parent.width
      elide: Text.ElideRight
      textFormat: Text.PlainText
      text: row.sub
      color: Commons.Color.muted
      font.pixelSize: 15
      font.family: Style.font.family
    }
  }

  Item {
    id: extra
    anchors.right: parent.right
    anchors.rightMargin: 8
    anchors.verticalCenter: parent.verticalCenter
    width: childrenRect.width
    height: childrenRect.height
  }

  Text {
    id: metaText
    visible: row.meta !== "" && extra.width === 0
    anchors.right: parent.right
    anchors.rightMargin: 8
    anchors.verticalCenter: parent.verticalCenter
    textFormat: Text.PlainText
    text: row.meta
    color: Commons.Color.muted
    font.pixelSize: 15
    font.family: Style.font.family
  }
}
