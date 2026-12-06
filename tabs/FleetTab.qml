import QtQuick
import QtQuick.Layouts
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "../lib.js" as Lib
import "../bits"

Item {
  id: t

  property var cfg: ({})
  property var bar: null
  property bool popupOpen: false
  property var peers: []
  property string err: ""
  property int selectedIndex: -1
  property real lastFetchedMs: 0
  property string scriptPath: Lib.localPath(Qt.resolvedUrl("../scripts/t3envs"))

  readonly property var cols: {
    var c = ["ts"]
    var ports = Lib.parsePorts(cfg.fleetPorts)
    for (var i = 0; i < ports.length; i++) c.push(ports[i])
    if ((cfg.t3Port || 0) > 0) c.push("t3")
    return c
  }

  function lightState(peer, col) {
    if (!peer.online) return "na"
    if (col === "ts") return "ok"
    if (col === "t3") {
      if (peer.t3 === "ok") return peer.active > 0 ? "warn" : "ok"
      if (peer.t3 === "auth") return "warn"
      if (peer.t3 === "absent" || peer.t3 === "na") return "na"
      return "down"
    }
    var v = (peer.services || {})[col]
    return v === true ? "ok" : v === false ? "down" : "na"
  }

  function lightTip(peer, col) {
    if (!peer.online) return col + ": offline"
    if (col === "ts") return "ts: online"
    if (col === "t3") {
      var summary = t3Summary(peer)
      if (summary === "") return "t3: n/a"
      return summary.toLowerCase().indexOf("t3") === 0 ? summary : ("t3: " + summary)
    }
    var v = (peer.services || {})[col]
    return "port " + col + ": " + (v === true ? "reachable" : v === false ? "closed" : "n/a")
  }

  function headerTip(col) {
    if (col === "ts") return "Tailscale status (green = online, grey = offline)"
    if (col === "t3") return "T3 Code status (green = idle, yellow = active or needs credential, red = down, grey = n/a)"
    return "TCP port " + col + " reachability (green = open, red = closed, grey = offline)"
  }

  // One line about T3 Code on that machine, from its own MCP server.
  function t3Summary(peer) {
    if (!peer.online) return "offline"
    switch (peer.t3) {
    case "ok":
      return (peer.active > 0 ? peer.active + " running" : "idle") + " · " + (peer.projectCount || 0) + " projects"
    case "auth": return "t3: needs credential"
    case "down": return "t3 down" + (peer.error ? " · " + peer.error : "")
    case "absent": return "no t3"
    case "unreachable": return "ssh unreachable"
    default: return ""
    }
  }

  function refresh(force) {
    if (proc.running) return
    var now = Date.now()
    if (!force && lastFetchedMs > 0 && (now - lastFetchedMs) < 15000) return
    var cmd = ["python3", "-B", scriptPath, "list", "--json", "--ports", String(cfg.fleetPorts || "")]
    if ((cfg.t3Port || 0) <= 0) cmd.push("--no-t3")
    proc.command = cmd
    proc.running = true
  }

  function moveSelection(dy) {
    if (peers.length === 0) { selectedIndex = -1; return }
    if (selectedIndex < 0) selectedIndex = dy > 0 ? 0 : peers.length - 1
    else selectedIndex = Math.max(0, Math.min(peers.length - 1, selectedIndex + dy))
    var delegate = peerRepeater.itemAt(selectedIndex)
    var y = delegate ? delegate.y : selectedIndex * 32
    var h = delegate ? delegate.height : 30
    var maxY = Math.max(0, flick.contentHeight - flick.height)
    if (y < flick.contentY) flick.contentY = Math.max(0, Math.min(maxY, y))
    else if (y + h > flick.contentY + flick.height) flick.contentY = Math.max(0, Math.min(maxY, y + h - flick.height))
  }

  function activateSelected(modifiers) {
    if (selectedIndex >= 0 && selectedIndex < peers.length) openShell(peers[selectedIndex])
  }

  // Quick shell: a terminal on that machine (ssh, or a local shell for this one).
  function openShell(peer) {
    if (!peer || !peer.online || opener.running) return
    opener.command = ["python3", "-B", scriptPath, "open", "--", String(peer.name || "")]
    opener.running = true
  }

  onCfgChanged: lastFetchedMs = 0
  onPopupOpenChanged: if (!popupOpen) selectedIndex = -1

  ColumnLayout {
    anchors.fill: parent
    spacing: 4

    RowLayout {
      Layout.fillWidth: true
      spacing: 8

      Text {
        textFormat: Text.PlainText
        text: "fleet"
        color: Commons.Color.popups.text
        font.family: Style.font.family
        font.pixelSize: 18
        font.bold: true
      }

      Text {
        property int onlineCount: t.peers.filter(function (p) { return p.online }).length
        textFormat: Text.PlainText
        text: t.peers.length > 0 ? onlineCount + "/" + t.peers.length + " online" : ""
        color: Commons.Color.muted
        font.family: Style.font.family
        font.pixelSize: 17
      }

      Item { Layout.fillWidth: true }

      Repeater {
        model: t.cols

        Row {
          id: legendChip
          required property string modelData
          spacing: 4

          HoverHandler { id: legendHover }
          PanelToolTip {
            visible: legendHover.hovered
            text: t.headerTip(legendChip.modelData)
          }

          StatusLight { status: "ok" }
          Text {
            textFormat: Text.PlainText
            text: legendChip.modelData
            color: Commons.Color.muted
            font.family: Style.font.family
            font.pixelSize: 15
            anchors.verticalCenter: parent.verticalCenter
          }
        }
      }
    }

    Text {
      Layout.fillWidth: true
      visible: t.err !== ""
      textFormat: Text.PlainText
      text: t.err
      color: "#f9e2af"
      font.family: Style.font.family
      font.pixelSize: 17
      wrapMode: Text.Wrap
    }

    Flickable {
      id: flick
      Layout.fillWidth: true
      Layout.fillHeight: true
      clip: true
      contentHeight: listCol.height
      boundsBehavior: Flickable.StopAtBounds

      Column {
        id: listCol
        width: t.width
        spacing: 2

        Repeater {
          id: peerRepeater
          model: t.peers

          delegate: Rectangle {
            id: peerRow
            required property int index
            required property var modelData

            width: parent.width
            height: 30
            radius: 6
            color: ((rowMouse.containsMouse && peerRow.modelData.online) || t.selectedIndex === peerRow.index) ? "#14ffffff" : "#08ffffff"

            MouseArea {
              id: rowMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: peerRow.modelData.online ? Qt.PointingHandCursor : Qt.ArrowCursor
              onClicked: t.openShell(peerRow.modelData)
            }

            Rectangle {
              id: onlineDot
              anchors.left: parent.left
              anchors.leftMargin: 8
              anchors.verticalCenter: parent.verticalCenter
              width: 8
              height: 8
              radius: 4
              color: peerRow.modelData.online ? "#a6e3a1" : "#585b70"

              HoverHandler { id: onlineDotHover }
              PanelToolTip {
                visible: onlineDotHover.hovered
                text: peerRow.modelData.online ? "online" : "offline"
              }
            }

            Text {
              anchors.left: parent.left
              anchors.leftMargin: 24
              anchors.verticalCenter: parent.verticalCenter
              textFormat: Text.PlainText
              text: peerRow.modelData.name + (peerRow.modelData.self ? "  (this machine)" : "")
              color: Commons.Color.popups.text
              font.family: Style.font.family
              font.pixelSize: 18
              elide: Text.ElideRight
              width: Math.min(implicitWidth, parent.width * 0.4)
            }

            Text {
              id: t3Line
              anchors.left: parent.left
              anchors.leftMargin: 24 + parent.width * 0.4 + 8
              anchors.right: ipText.left
              anchors.rightMargin: 10
              anchors.verticalCenter: parent.verticalCenter
              textFormat: Text.PlainText
              text: t.t3Summary(peerRow.modelData)
              color: peerRow.modelData.t3 === "ok" && peerRow.modelData.active > 0 ? "#f9e2af" : Commons.Color.muted
              font.family: Style.font.family
              font.pixelSize: 15
              elide: Text.ElideRight
            }

            Text {
              id: ipText
              anchors.right: lightsRow.left
              anchors.rightMargin: 14
              anchors.verticalCenter: parent.verticalCenter
              textFormat: Text.PlainText
              text: peerRow.modelData.ip
              color: Commons.Color.muted
              font.family: Style.font.family
              font.pixelSize: 15
            }

            Row {
              id: lightsRow
              anchors.right: parent.right
              anchors.rightMargin: 10
              anchors.verticalCenter: parent.verticalCenter
              spacing: 10

              Repeater {
                model: t.cols

                StatusLight {
                  required property string modelData
                  status: t.lightState(peerRow.modelData, modelData)
                  tooltipText: t.lightTip(peerRow.modelData, modelData)
                }
              }
            }
          }
        }

        Text {
          visible: t.peers.length > 0
          textFormat: Text.PlainText
          text: "click a machine for a quick shell"
          color: Commons.Color.muted
          font.family: Style.font.family
          font.pixelSize: 14
          topPadding: 4
        }

        Text {
          visible: t.peers.length === 0 && t.err === "" && !fetching.visible
          textFormat: Text.PlainText
          text: "no devices yet — waiting for first scan"
          color: Commons.Color.muted
          font.family: Style.font.family
          font.pixelSize: 17
        }
      }
    }
  }

  Text {
    id: fetching
    visible: proc.running
    anchors.centerIn: parent
    textFormat: Text.PlainText
    text: "probing…"
    color: Commons.Color.muted
    font.family: Style.font.family
    font.pixelSize: 17
  }

  Process {
    id: proc
    property bool handledStdout: false
    property string lastStderr: ""

    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var raw = String(text || "").trim()
        if (raw === "") return
        proc.handledStdout = true
        t.lastFetchedMs = Date.now()
        try {
          var d = JSON.parse(raw)
          t.err = d.error || ""
          t.peers = d.envs || d.peers || []
        } catch (e) {
          t.err = "bad output: " + e
        }
      }
    }

    stderr: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var s = String(text || "").trim()
        if (s !== "") proc.lastStderr = s.split("\n").pop()
      }
    }

    onRunningChanged: if (running) { handledStdout = false; lastStderr = "" }
    onExited: function(code) {
      if (code !== 0 && !handledStdout) {
        Qt.callLater(function() {
          if (!proc.running && !proc.handledStdout) {
            t.err = proc.lastStderr || ("fleet script failed (exit " + code + ")")
          }
        })
      }
    }
  }

  Process {
    id: opener
    stderr: StdioCollector {
      waitForEnd: true
      onStreamFinished: if (String(text || "").trim() !== "") t.err = String(text || "").trim()
    }
  }

  Timer {
    interval: Lib.clampRefreshSeconds(t.cfg.refreshSeconds, 30) * 1000
    running: t.popupOpen && t.visible
    repeat: true
    triggeredOnStart: false
    onTriggered: t.refresh(false)
  }

  Component.onDestruction: {
    proc.running = false
    opener.running = false
  }
}
