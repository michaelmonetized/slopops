import QtQuick
import QtQuick.Layouts
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import "../lib.js" as Lib
import "../bits"

Item {
  id: t

  property var cfg: ({})
  property var bar: null
  property bool popupOpen: false
  property var rows: []
  property string err: ""
  property int selectedIndex: -1
  property real lastFetchedMs: 0
  property real backoffUntilMs: 0
  property string scriptPath: Lib.localPath(Qt.resolvedUrl("../scripts/vercel.sh"))
  readonly property int pinnedCount: rows.filter(function (r) { return r.pinned }).length
  signal badgeSync(var info)

  function stateColor(state) {
    var s = String(state || "").toUpperCase()
    if (s === "READY") return "#a6e3a1"
    if (s === "ERROR") return "#f38ba8"
    if (s === "CANCELED" || s === "DELETED") return "#585b70"
    return "#f9e2af"
  }

  function openUrl(url) {
    var u = String(url || "").trim()
    if (Lib.isHttpUrl(u)) Commons.Util.execArgv(["xdg-open", u])
  }

  function refresh(force) {
    if (proc.running) return
    var now = Date.now()
    if (!force) {
      if (now < backoffUntilMs) return
      if (lastFetchedMs > 0 && (now - lastFetchedMs) < 15000) return
    }
    var cmd = ["bash", scriptPath]
    if (String(cfg.vercelTeamId || "") !== "") cmd = cmd.concat(["--team-id", String(cfg.vercelTeamId)])
    proc.command = cmd
    proc.running = true
  }

  function moveSelection(dy) {
    if (rows.length === 0) { selectedIndex = -1; return }
    if (selectedIndex < 0) selectedIndex = dy > 0 ? 0 : rows.length - 1
    else selectedIndex = Math.max(0, Math.min(rows.length - 1, selectedIndex + dy))
    var delegate = rowRepeater.itemAt(selectedIndex)
    var y = delegate ? delegate.y : selectedIndex * 46
    var h = delegate ? delegate.height : 44
    var maxY = Math.max(0, flick.contentHeight - flick.height)
    if (y < flick.contentY) flick.contentY = Math.max(0, Math.min(maxY, y))
    else if (y + h > flick.contentY + flick.height) flick.contentY = Math.max(0, Math.min(maxY, y + h - flick.height))
  }

  function activateSelected(modifiers) {
    if (selectedIndex >= 0 && selectedIndex < rows.length) openUrl(rows[selectedIndex].url)
  }

  onCfgChanged: { lastFetchedMs = 0; backoffUntilMs = 0 }
  onPopupOpenChanged: if (!popupOpen) selectedIndex = -1

  ColumnLayout {
    anchors.fill: parent
    spacing: 4

    RowLayout {
      Layout.fillWidth: true
      spacing: 8

      Text {
        textFormat: Text.PlainText
        text: "vercel deployments"
        color: Commons.Color.popups.text
        font.family: Style.font.family
        font.pixelSize: 18
        font.bold: true
      }

      Text {
        visible: t.pinnedCount > 0
        textFormat: Text.PlainText
        text: t.pinnedCount + " failing since last good deploy"
        color: "#f38ba8"
        font.family: Style.font.family
        font.pixelSize: 17
      }

      Item { Layout.fillWidth: true }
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
          id: rowRepeater
          model: t.rows

          delegate: LineRow {
            required property int index
            required property var modelData

            width: parent.width
            pinnedRow: modelData.pinned
            keyboardSelected: t.selectedIndex === index
            title: (modelData.pinned ? "!  " : "") + modelData.name
            sub: modelData.url
            onActivated: t.openUrl(modelData.url)

            Row {
              spacing: 8

              Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: stateText.implicitWidth + 10
                height: 18
                radius: 9
                color: Qt.rgba(0, 0, 0, 0.001)
                border.color: t.stateColor(modelData.state)

                Text {
                  id: stateText
                  anchors.centerIn: parent
                  textFormat: Text.PlainText
                  text: modelData.state
                  color: t.stateColor(modelData.state)
                  font.family: Style.font.family
                  font.pixelSize: 14
                }
              }

              Text {
                anchors.verticalCenter: parent.verticalCenter
                visible: modelData.errs > 0
                textFormat: Text.PlainText
                text: modelData.errs + " err"
                color: "#f38ba8"
                font.family: Style.font.family
                font.pixelSize: 15
              }

              Text {
                anchors.verticalCenter: parent.verticalCenter
                textFormat: Text.PlainText
                text: modelData.when
                color: Commons.Color.muted
                font.family: Style.font.family
                font.pixelSize: 15
              }
            }
          }
        }

        Text {
          visible: t.rows.length === 0 && t.err === ""
          textFormat: Text.PlainText
          text: proc.running ? "loading…" : "no production deployments found"
          color: Commons.Color.muted
          font.family: Style.font.family
          font.pixelSize: 17
        }
      }
    }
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
          t.rows = d.rows || []
          if (typeof d.retryAfter === "number" && d.retryAfter > 0) {
            t.backoffUntilMs = Date.now() + d.retryAfter * 1000
          }
          var pinned = t.rows.filter(function (r) { return r.pinned }).length
          t.badgeSync({
            deployErrors: pinned,
            error: d.error || "",
            unconfigured: !!d.unconfigured,
            retryAfter: d.retryAfter || 0
          })
        } catch (e) {
          t.err = "bad output: " + e
          t.badgeSync({ deployErrors: 0, error: t.err, unconfigured: false, retryAfter: 0 })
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
            t.err = proc.lastStderr || ("vercel script failed (exit " + code + ")")
            t.badgeSync({ deployErrors: 0, error: t.err, unconfigured: false, retryAfter: 0 })
          }
        })
      }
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
  }
}
