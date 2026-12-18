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
  property var projects: []
  property var series: []
  property real grandTotal: 0
  property int omittedProjects: 0
  property string err: ""
  property string hoverInfo: ""
  property int selectedDay: -1
  property real lastFetchedMs: 0
  property real backoffUntilMs: 0
  property string scriptPath: Lib.localPath(Qt.resolvedUrl("../scripts/posthog.sh"))
  readonly property var window30: series.slice(-30)
  readonly property real maxCount: {
    var m = 1
    for (var i = 0; i < window30.length; i++) {
      var c = Number(window30[i].count) || 0
      if (c > m) m = c
    }
    return m
  }

  function refresh(force) {
    if (proc.running) return
    var now = Date.now()
    if (!force) {
      if (now < backoffUntilMs) return
      if (lastFetchedMs > 0 && (now - lastFetchedMs) < 300000) return
    }
    var cmd = ["bash", scriptPath]
    if (String(cfg.posthogUrl || "") !== "") cmd = cmd.concat(["--url", String(cfg.posthogUrl)])
    proc.command = cmd
    proc.running = true
  }

  function moveSelection(dy) {
    var n = window30.length
    if (n === 0) { selectedDay = -1; hoverInfo = ""; return }
    if (selectedDay < 0) selectedDay = dy > 0 ? 0 : n - 1
    else selectedDay = Math.max(0, Math.min(n - 1, selectedDay + dy))
    var d = window30[selectedDay]
    hoverInfo = d.date + ": " + Lib.fmt(d.count)
  }

  function activateSelected(modifiers) {}

  onCfgChanged: { lastFetchedMs = 0; backoffUntilMs = 0 }
  onPopupOpenChanged: {
    if (!popupOpen) {
      selectedDay = -1
      hoverInfo = ""
    }
  }

  ColumnLayout {
    anchors.fill: parent
    spacing: 4

    RowLayout {
      Layout.fillWidth: true
      spacing: 8

      Text {
        textFormat: Text.PlainText
        text: "posthog traffic"
        color: Commons.Color.popups.text
        font.family: Style.font.family
        font.pixelSize: 18
        font.bold: true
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

    RowLayout {
      Layout.fillWidth: true
      Layout.fillHeight: true
      spacing: 12

      ColumnLayout {
        Layout.fillHeight: true
        Layout.preferredWidth: 360
        spacing: 4

        RowLayout {
          Layout.fillWidth: true

          Text {
            textFormat: Text.PlainText
            text: Lib.fmt(t.grandTotal)
            color: Commons.Color.popups.text
            font.family: Style.font.family
            font.pixelSize: 33
            font.bold: true
          }

          Text {
            textFormat: Text.PlainText
            text: "events all time"
            color: Commons.Color.muted
            font.family: Style.font.family
            font.pixelSize: 15
          }

          Item { Layout.fillWidth: true }

          Text {
            textFormat: Text.PlainText
            text: t.hoverInfo !== "" ? t.hoverInfo : (t.window30.length > 0 ? "last 30 days" : "")
            color: t.hoverInfo !== "" ? Commons.Color.popups.text : Commons.Color.muted
            font.family: Style.font.family
            font.pixelSize: 15
          }
        }

        Item {
          id: chart
          Layout.fillWidth: true
          Layout.fillHeight: true

          Row {
            id: barRow
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 16
            height: Math.max(2, parent.height - 20)
            spacing: 2

            Repeater {
              model: t.window30

              delegate: Rectangle {
                id: dayBar
                required property var modelData
                required property int index

                width: Math.max(1, (chart.width - Math.max(0, t.window30.length - 1) * 2) / Math.max(1, t.window30.length))
                height: Math.max(2, ((Number(dayBar.modelData.count) || 0) / t.maxCount) * barRow.height)
                anchors.bottom: parent.bottom
                radius: 1.5
                color: (barMouse.containsMouse || t.selectedDay === dayBar.index) ? "#b4befe" : "#89b4fa"
                opacity: 0.55 + 0.45 * (dayBar.index / Math.max(1, t.window30.length - 1))

                MouseArea {
                  id: barMouse
                  anchors.fill: parent
                  anchors.margins: -2
                  hoverEnabled: true
                  acceptedButtons: Qt.NoButton
                  onContainsMouseChanged: {
                    if (containsMouse) {
                      t.selectedDay = -1
                      t.hoverInfo = dayBar.modelData.date + ": " + Lib.fmt(dayBar.modelData.count)
                    } else if (t.selectedDay >= 0 && t.selectedDay < t.window30.length) {
                      var sel = t.window30[t.selectedDay]
                      t.hoverInfo = sel.date + ": " + Lib.fmt(sel.count)
                    } else {
                      t.hoverInfo = ""
                    }
                  }
                }
              }
            }
          }

          Text {
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            textFormat: Text.PlainText
            text: t.window30.length > 0 ? t.window30[0].date : ""
            color: Commons.Color.muted
            font.family: Style.font.family
            font.pixelSize: 14
          }

          Text {
            anchors.bottom: parent.bottom
            anchors.right: parent.right
            textFormat: Text.PlainText
            text: t.window30.length > 0 ? t.window30[t.window30.length - 1].date : ""
            color: Commons.Color.muted
            font.family: Style.font.family
            font.pixelSize: 14
          }
        }
      }

      Rectangle { Layout.fillHeight: true; Layout.preferredWidth: 1; color: "#20ffffff" }

      Flickable {
        Layout.fillWidth: true
        Layout.fillHeight: true
        clip: true
        contentHeight: projCol.height
        boundsBehavior: Flickable.StopAtBounds

        Column {
          id: projCol
          width: parent.width
          spacing: 2

          Repeater {
            model: t.projects

            delegate: LineRow {
              required property var modelData

              width: parent.width
              title: modelData.name
              meta: (modelData.error || modelData.total === null || modelData.total === undefined) ? "err" : Lib.fmt(modelData.total)
            }
          }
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
          var projErrs = (d.projects || []).filter(function (p) { return !!p.error })
              .map(function (p) { return p.name + ": " + p.error }).join("\n")
          var omitted = Number(d.omittedProjects) || 0
          var omittedMsg = omitted > 0 ? ("Showing top 12 projects (" + omitted + " omitted)") : ""
          t.omittedProjects = omitted
          t.err = [d.error || "", omittedMsg, projErrs].filter(Boolean).join("\n")
          t.projects = d.projects || []
          t.series = d.series || []
          t.selectedDay = -1
          t.hoverInfo = ""
          t.grandTotal = Number(d.total) || 0
          if (typeof d.retryAfter === "number" && d.retryAfter > 0) {
            t.backoffUntilMs = Date.now() + d.retryAfter * 1000
          }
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
            t.err = proc.lastStderr || ("posthog script failed (exit " + code + ")")
          }
        })
      }
    }
  }

  Timer {
    interval: Lib.clampRefreshSeconds(t.cfg.refreshSeconds, 300) * 1000
    running: t.popupOpen && t.visible
    repeat: true
    triggeredOnStart: false
    onTriggered: t.refresh(false)
  }

  Component.onDestruction: {
    proc.running = false
  }
}
