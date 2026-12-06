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
  property var groups: []
  property real totalEvents: 0
  property bool truncated: false
  property string err: ""
  property int selectedIndex: -1
  property real lastFetchedMs: 0
  property real backoffUntilMs: 0
  property var promotedKeys: ({})
  property string promotingKey: ""
  property string scriptPath: Lib.localPath(Qt.resolvedUrl("../scripts/sentry.sh"))
  property string promoteScript: Lib.localPath(Qt.resolvedUrl("../scripts/promote.sh"))
  signal badgeSync(var info)

  readonly property var flatIssues: {
    var out = []
    for (var g = 0; g < groups.length; g++) {
      var list = (groups[g] && groups[g].issues) || []
      for (var i = 0; i < list.length; i++) out.push(list[i])
    }
    return out
  }

  function promoKey(url) {
    return String(cfg.issueRepo || "").trim() + "\0" + String(url || "").trim()
  }

  function flatIndex(groupIdx, issueIdx) {
    var offset = 0
    for (var g = 0; g < groupIdx && g < groups.length; g++) {
      var list = (groups[g] && groups[g].issues) || []
      offset += list.length
    }
    return offset + issueIdx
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
    if (String(cfg.sentryOrg || "") !== "") cmd = cmd.concat(["--org", String(cfg.sentryOrg)])
    if (String(cfg.sentryUrl || "") !== "") cmd = cmd.concat(["--url", String(cfg.sentryUrl)])
    proc.command = cmd
    proc.running = true
  }

  function promote(issue) {
    if (!issue) return
    var repo = String(cfg.issueRepo || "").trim()
    if (repo === "") {
      t.err = "Set issueRepo first: omarchy bar set slopops issueRepo owner/repo"
      if (t.bar) {
        t.bar.run("if command -v omarchy-notification-send >/dev/null 2>&1; then omarchy-notification-send --app-name Ops Promote 'Set issueRepo (owner/repo) in widget settings first'; elif command -v notify-send >/dev/null 2>&1; then notify-send -a Ops -- Promote 'Set issueRepo (owner/repo) in widget settings first'; fi")
      }
      return
    }
    var url = String(issue.url || "").trim()
    if (!Lib.isHttpUrl(url)) {
      t.err = "Cannot promote issue without a valid Sentry URL"
      return
    }
    var key = repo + "\0" + url
    if (promoteProc.running || promotedKeys[key]) return
    promotingKey = key
    promoteProc.command = [
      "bash", promoteScript, repo,
      "[sentry] " + String(issue.title || "unknown"),
      url,
      String(issue.culprit || ""),
      String(issue.level || ""),
      String(issue.count || 0)
    ]
    promoteProc.running = true
  }

  function findDelegateForFlatIndex(targetIdx) {
    var rem = targetIdx
    for (var g = 0; g < groupRepeater.count; g++) {
      var gItem = groupRepeater.itemAt(g)
      if (!gItem || !gItem.issueRepeater) continue
      if (rem < gItem.issueRepeater.count) return gItem.issueRepeater.itemAt(rem)
      rem -= gItem.issueRepeater.count
    }
    return null
  }

  function moveSelection(dy) {
    var n = flatIssues.length
    if (n === 0) { selectedIndex = -1; return }
    if (selectedIndex < 0) selectedIndex = dy > 0 ? 0 : n - 1
    else selectedIndex = Math.max(0, Math.min(n - 1, selectedIndex + dy))
    var delegate = findDelegateForFlatIndex(selectedIndex)
    var y = delegate ? delegate.mapToItem(listCol, 0, 0).y : selectedIndex * 54
    var h = delegate ? delegate.height : 48
    var maxY = Math.max(0, flick.contentHeight - flick.height)
    if (y < flick.contentY) flick.contentY = Math.max(0, Math.min(maxY, y))
    else if (y + h > flick.contentY + flick.height) flick.contentY = Math.max(0, Math.min(maxY, y + h - flick.height))
  }

  function activateSelected(modifiers) {
    if (selectedIndex < 0 || selectedIndex >= flatIssues.length) return
    var issue = flatIssues[selectedIndex]
    if ((modifiers & Qt.ShiftModifier) !== 0) promote(issue)
    else openUrl(issue.url)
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
        text: "sentry · unresolved 24h"
        color: Commons.Color.popups.text
        font.family: Style.font.family
        font.pixelSize: 18
        font.bold: true
      }

      Text {
        visible: t.totalEvents > 0
        textFormat: Text.PlainText
        text: Lib.fmt(t.totalEvents) + (t.truncated ? "+ events" : " events")
        color: "#f38ba8"
        font.family: Style.font.family
        font.pixelSize: 17
      }

      Item { Layout.fillWidth: true }

      Text {
        textFormat: Text.PlainText
        text: "promotes to an issue in " + (String(t.cfg.issueRepo || "") !== "" ? t.cfg.issueRepo : "(set issueRepo)")
        color: Commons.Color.muted
        font.family: Style.font.family
        font.pixelSize: 15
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
        spacing: 3

        Repeater {
          id: groupRepeater
          model: t.groups

          delegate: Column {
            id: groupCol
            required property int index
            required property var modelData
            property alias issueRepeater: issueRep

            width: parent.width
            spacing: 2

            Text {
              textFormat: Text.PlainText
              text: groupCol.modelData.project
              color: Commons.Color.accent
              font.family: Style.font.family
              font.pixelSize: 17
              font.bold: true
              leftPadding: 4
            }

            Repeater {
              id: issueRep
              model: groupCol.modelData.issues

              delegate: LineRow {
                id: issueRow
                required property int index
                required property var modelData

                width: parent.width
                keyboardSelected: t.selectedIndex === t.flatIndex(groupCol.index, issueRow.index)
                title: modelData.title
                sub: (modelData.culprit || "") + " · last seen " + Lib.ago(modelData.lastSeen) + " ago"
                onActivated: t.openUrl(modelData.url)

                Row {
                  spacing: 8

                  Rectangle {
                    width: promoteLabel.implicitWidth + 14
                    height: 20
                    radius: 10
                    border.color: "#40ffffff"
                    color: promoteMouse.containsMouse ? "#20ffffff" : "transparent"

                    Text {
                      id: promoteLabel
                      anchors.centerIn: parent
                      textFormat: Text.PlainText
                      text: "+ issue"
                      color: Commons.Color.popups.text
                      font.family: Style.font.family
                      font.pixelSize: 14
                    }

                    MouseArea {
                      id: promoteMouse
                      anchors.fill: parent
                      hoverEnabled: true
                      cursorShape: Qt.PointingHandCursor
                      onClicked: t.promote(issueRow.modelData)
                    }

                    PanelToolTip {
                      visible: promoteMouse.containsMouse
                      text: t.promotedKeys[t.promoKey(issueRow.modelData.url)]
                            ? "Already promoted to GitHub"
                            : (t.promotingKey === t.promoKey(issueRow.modelData.url)
                               ? "Promoting to GitHub..."
                               : (String(t.cfg.issueRepo || "") !== ""
                                  ? "Create GitHub issue in " + t.cfg.issueRepo
                                  : "Set issueRepo in widget settings first"))
                    }
                  }

                  Text {
                    anchors.verticalCenter: parent.verticalCenter
                    textFormat: Text.PlainText
                    text: "x" + Lib.fmt(modelData.count)
                    color: Lib.levelColor(modelData.level)
                    font.family: Style.font.family
                    font.pixelSize: 15
                    font.bold: true

                    HoverHandler { id: countHover }
                    PanelToolTip {
                      visible: countHover.hovered
                      text: (String(issueRow.modelData.level || "info")) + " · " + String(issueRow.modelData.count || 0) + (Number(issueRow.modelData.count) === 1 ? " event" : " events")
                    }
                  }
                }
              }
            }
          }
        }

        Text {
          visible: t.groups.length === 0 && t.err === ""
          textFormat: Text.PlainText
          text: proc.running ? "loading…" : "no unresolved issues in the last 24h 🎉"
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
          t.groups = d.groups || []
          t.totalEvents = Number(d.total) || 0
          t.truncated = !!d.truncated
          if (typeof d.retryAfter === "number" && d.retryAfter > 0) {
            t.backoffUntilMs = Date.now() + d.retryAfter * 1000
          }
          t.badgeSync({
            sentryErrors: t.totalEvents,
            sentryTruncated: t.truncated,
            error: d.error || "",
            unconfigured: !!d.unconfigured,
            halfConfigured: !!d.halfConfigured,
            retryAfter: d.retryAfter || 0
          })
        } catch (e) {
          t.err = "bad output: " + e
          t.badgeSync({ sentryErrors: 0, sentryTruncated: false, error: t.err, unconfigured: false, halfConfigured: false, retryAfter: 0 })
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
            t.err = proc.lastStderr || ("sentry script failed (exit " + code + ")")
            t.badgeSync({ sentryErrors: 0, sentryTruncated: false, error: t.err, unconfigured: false, halfConfigured: false, retryAfter: 0 })
          }
        })
      }
    }
  }

  Process {
    id: promoteProc
    property string lastStderr: ""

    stderr: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var s = String(text || "").trim()
        if (s !== "") promoteProc.lastStderr = s.split("\n").pop()
      }
    }

    onRunningChanged: if (running) lastStderr = ""

    onExited: function(exitCode) {
      var key = t.promotingKey
      t.promotingKey = ""
      if (exitCode === 0 && key !== "") {
        var next = Object.assign({}, t.promotedKeys)
        next[key] = true
        t.promotedKeys = next
      } else if (exitCode !== 0) {
        Qt.callLater(function() {
          if (!promoteProc.running) {
            t.err = promoteProc.lastStderr || ("Promote failed (exit " + exitCode + ")")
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
    promoteProc.running = false
  }
}
