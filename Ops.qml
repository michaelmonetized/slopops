import QtQuick
import QtQuick.Layouts
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "lib.js" as Lib

Panel {
  id: root

  moduleName: "slopops"
  ipcTarget: "slopops"
  manageIpc: false

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  readonly property var cfg: {
    var rawT3 = setting("t3Port", 3773)
    var parsedT3 = (rawT3 === "" || rawT3 === undefined || rawT3 === null) ? 3773 : Number(rawT3)
    if (!Number.isFinite(parsedT3)) parsedT3 = 3773
    return {
      refreshSeconds: Lib.clampRefreshSeconds(setting("refreshSeconds", 90), 30),
      fleetPorts: String(setting("fleetPorts", "22,5900")),
      t3Port: Math.max(0, Math.floor(parsedT3)),
      vercelTeamId: String(setting("vercelTeamId", "")),
      sentryOrg: String(setting("sentryOrg", "")),
      sentryUrl: String(setting("sentryUrl", "")),
      posthogUrl: String(setting("posthogUrl", "")),
      issueRepo: String(setting("issueRepo", "")),
      ghOwner: String(setting("ghOwner", ""))
    }
  }
  readonly property string scriptDir: Lib.localPath(Qt.resolvedUrl("scripts/"))

  property var badge: ({})
  property int tabIndex: 0
  property int tabVisitedMask: 0
  property bool pollPending: false
  property bool pendingNoCache: false
  property bool pendingSkipVercel: false
  property bool pendingSkipSentry: false
  property real badgeBackoffUntilMs: 0
  readonly property var tabs: ["Fleet", "Deploys", "Sentry", "Traffic", "Issues"]

  readonly property string badgeColor: Lib.badgeColorFor(root.badge)
  readonly property string badgeTip: Lib.badgeTipFor(root.badge)
  readonly property color secondaryText: Qt.alpha(Commons.Color.popups.text, 0.74)
  readonly property color activeChipText: (Commons.Color.accent.r * 0.299 + Commons.Color.accent.g * 0.587 + Commons.Color.accent.b * 0.114) > 0.5 ? "#11111b" : "#ffffff"

  function activeLoader() {
    switch (tabIndex) {
    case 0: return fleetTab
    case 1: return deployTab
    case 2: return sentryTab
    case 3: return trafficTab
    case 4: return issueTab
    default: return null
    }
  }

  function activeTabItem() {
    var loader = activeLoader()
    return loader ? loader.item : null
  }

  function ensureVisited(idx) {
    var bit = 1 << idx
    if ((tabVisitedMask & bit) === 0) tabVisitedMask = tabVisitedMask | bit
  }

  function selectTab(idx) {
    if (idx < 0 || idx >= tabs.length) return
    tabIndex = idx
    ensureVisited(idx)
    if (root.opened) {
      var item = activeTabItem()
      if (item && item.refresh) item.refresh(false)
    }
  }

  function manualRefresh() {
    if (!root.opened) {
      poll(true, false, false)
      return
    }
    ensureVisited(tabIndex)
    var item = activeTabItem()
    if (item && item.refresh) item.refresh(true)
    var hasBadge = !!(root.badge && root.badge.creds)
    var skipV = hasBadge && item !== null && (tabIndex === 1)
    var skipS = hasBadge && item !== null && (tabIndex === 2)
    poll(true, skipV, skipS)
  }

  function refreshAll() {
    manualRefresh()
  }

  function applyDeploySync(info) {
    if (typeof info.retryAfter === "number" && info.retryAfter > 0) {
      root.badgeBackoffUntilMs = Math.max(root.badgeBackoffUntilMs, Date.now() + info.retryAfter * 1000)
    }
    if (!root.badge || !root.badge.creds) return
    var next = Object.assign({}, root.badge)
    var creds = Object.assign({ vercel: false, sentry: false, posthog: false }, next.creds)
    var errs = Object.assign({}, next.errors || {})
    if (info.unconfigured) {
      creds.vercel = false
      delete errs.vercel
      next.deployErrors = 0
    } else if (info.error) {
      creds.vercel = true
      errs.vercel = String(info.error)
      next.deployErrors = 0
    } else {
      creds.vercel = true
      delete errs.vercel
      next.deployErrors = Number(info.deployErrors) || 0
    }
    next.creds = creds
    next.errors = errs
    delete next.pollError
    root.badge = next
  }

  function applySentrySync(info) {
    if (typeof info.retryAfter === "number" && info.retryAfter > 0) {
      root.badgeBackoffUntilMs = Math.max(root.badgeBackoffUntilMs, Date.now() + info.retryAfter * 1000)
    }
    if (!root.badge || !root.badge.creds) return
    var next = Object.assign({}, root.badge)
    var creds = Object.assign({ vercel: false, sentry: false, posthog: false }, next.creds)
    var errs = Object.assign({}, next.errors || {})
    if (info.unconfigured) {
      creds.sentry = false
      delete errs.sentry
      next.sentryErrors = 0
      next.sentryTruncated = false
    } else if (info.halfConfigured) {
      creds.sentry = false
      errs.sentry = String(info.error || "Sentry is only partially configured")
      next.sentryErrors = 0
      next.sentryTruncated = false
    } else if (info.error) {
      creds.sentry = true
      errs.sentry = String(info.error)
      next.sentryErrors = 0
      next.sentryTruncated = false
    } else {
      creds.sentry = true
      delete errs.sentry
      next.sentryErrors = Number(info.sentryErrors) || 0
      next.sentryTruncated = !!info.sentryTruncated
    }
    next.creds = creds
    next.errors = errs
    delete next.pollError
    root.badge = next
  }

  function mergeBadgeResult(d) {
    var skipped = Array.isArray(d.skipped) ? d.skipped : []
    var skipV = skipped.indexOf("vercel") !== -1
    var skipS = skipped.indexOf("sentry") !== -1
    var prev = root.badge || {}
    var prevErrs = prev.errors || {}
    var nextErrs = Object.assign({}, d.errors || {})

    var merged = {
      offlinePeers: Number(d.offlinePeers) || 0,
      fleetPeers: Number(d.fleetPeers) || 0,
      creds: Object.assign({ vercel: false, sentry: false, posthog: false }, d.creds || {}),
      deployErrors: skipV ? (Number(prev.deployErrors) || 0) : (Number(d.deployErrors) || 0),
      sentryErrors: skipS ? (Number(prev.sentryErrors) || 0) : (Number(d.sentryErrors) || 0),
      sentryTruncated: skipS ? !!prev.sentryTruncated : !!d.sentryTruncated,
      errors: nextErrs
    }
    if (skipV && prevErrs.vercel) merged.errors.vercel = prevErrs.vercel
    if (skipS && prevErrs.sentry) merged.errors.sentry = prevErrs.sentry
    if (typeof d.retryAfter === "number" && d.retryAfter > 0) {
      root.badgeBackoffUntilMs = Math.max(root.badgeBackoffUntilMs, Date.now() + d.retryAfter * 1000)
    }
    root.badge = merged
  }

  function poll(noCache, skipVercel, skipSentry) {
    if (!noCache && Date.now() < root.badgeBackoffUntilMs) return
    if (badgeProc.running) {
      if (!root.pollPending) {
        root.pollPending = true
        root.pendingNoCache = !!noCache
        root.pendingSkipVercel = !!skipVercel
        root.pendingSkipSentry = !!skipSentry
      } else {
        root.pendingNoCache = root.pendingNoCache || !!noCache
        root.pendingSkipVercel = root.pendingSkipVercel && !!skipVercel
        root.pendingSkipSentry = root.pendingSkipSentry && !!skipSentry
      }
      return
    }
    var cmd = ["bash", scriptDir + "status.sh"]
    if (cfg.sentryOrg !== "") cmd = cmd.concat(["--org", cfg.sentryOrg])
    if (cfg.sentryUrl !== "") cmd = cmd.concat(["--url", cfg.sentryUrl])
    if (cfg.vercelTeamId !== "") cmd = cmd.concat(["--team-id", cfg.vercelTeamId])
    if (noCache) cmd.push("--no-cache")
    if (skipVercel) cmd.push("--skip-vercel")
    if (skipSentry) cmd.push("--skip-sentry")
    badgeProc.command = cmd
    badgeProc.running = true
  }

  ShellIpc {
    target: root.ipcTarget

    function open(): void { root.open() }
    function close(): void { root.close() }
    function show(): void { root.open() }
    function hide(): void { root.close() }
    function toggle(): void { root.toggle() }
    function refresh(): void { root.manualRefresh() }
    function tab(name: string): string {
      var q = String(name || "").trim().toLowerCase()
      if (/^[0-4]$/.test(q)) {
        root.selectTab(parseInt(q, 10))
        root.open()
        return "ok"
      }
      for (var i = 0; i < root.tabs.length; i++) {
        if (root.tabs[i].toLowerCase() === q) {
          root.selectTab(i)
          root.open()
          return "ok"
        }
      }
      return "unknown tab: " + name
    }
    function status(): string { return root.badgeTip }
  }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: "\uf233"
    tooltipText: root.badgeTip
    onPressed: function(b) {
      if (b === Qt.RightButton) root.manualRefresh()
      else root.toggle()
    }
  }

  Rectangle {
    anchors.right: parent.right
    anchors.top: parent.top
    anchors.margins: 3
    width: 7
    height: 7
    radius: 3.5
    color: root.badgeColor
    border.color: "#11111b"
    border.width: 1
  }

  KeyboardPanel {
    id: card
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: keyCatcher
    contentWidth: Style.space(620)
    contentHeight: Style.space(450)

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      onCloseRequested: root.close()
      onTabRequested: function(direction) {
        root.selectTab((root.tabIndex + direction + root.tabs.length) % root.tabs.length)
      }
      onMoveRequested: function(dx, dy) {
        if (dx !== 0) {
          root.selectTab((root.tabIndex + (dx > 0 ? 1 : -1) + root.tabs.length) % root.tabs.length)
        } else if (dy !== 0) {
          var item = root.activeTabItem()
          if (item && item.moveSelection) item.moveSelection(dy)
        }
      }
      onActivateRequested: function(modifiers) {
        var item = root.activeTabItem()
        if (item && item.activateSelected) item.activateSelected(modifiers)
      }
      onTextKey: function(text, modifiers) {
        if (text >= "1" && text <= "5") {
          root.selectTab(parseInt(text, 10) - 1)
        } else if (text === "r" || text === "R") {
          root.manualRefresh()
        }
      }

      ColumnLayout {
        anchors.fill: parent
        spacing: Style.space(3)

        RowLayout {
          Layout.fillWidth: true
          spacing: Style.space(3)

          Text {
            textFormat: Text.PlainText
            text: "ops"
            color: Commons.Color.popups.text
            font.family: Style.font.family
            font.pixelSize: 23
            font.bold: true
          }

          Item { Layout.fillWidth: true }

          Repeater {
            model: root.tabs

            Rectangle {
              id: tabChip
              required property int index
              required property string modelData

              Layout.preferredWidth: chipText.implicitWidth + 18
              Layout.preferredHeight: 24
              radius: 12
              color: root.tabIndex === tabChip.index ? Commons.Color.accent : mouse.containsMouse ? Qt.alpha(Commons.Color.popups.text, 0.10) : "transparent"

              Text {
                id: chipText
                anchors.centerIn: parent
                textFormat: Text.PlainText
                text: parent.modelData
                color: root.tabIndex === parent.index ? root.activeChipText : root.secondaryText
                font.family: Style.font.family
                font.pixelSize: 17
              }

              MouseArea {
                id: mouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.selectTab(parent.index)
              }
            }
          }

          Text {
            id: refreshBtn
            textFormat: Text.PlainText
            text: "\u27f3"
            color: root.secondaryText
            font.family: Style.font.family
            font.pixelSize: 20

            MouseArea {
              id: refreshMouse
              anchors.fill: parent
              anchors.margins: -6
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: root.manualRefresh()
            }

            PanelToolTip {
              visible: refreshMouse.containsMouse
              text: "Refresh active tab and status"
            }
          }
        }

        Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: Qt.alpha(Commons.Color.popups.text, 0.16) }

        StackLayout {
          Layout.fillWidth: true
          Layout.fillHeight: true
          currentIndex: root.tabIndex

          Loader {
            id: fleetTab
            active: (root.tabVisitedMask & 1) !== 0
            source: "tabs/FleetTab.qml"
            onLoaded: {
              item.cfg = Qt.binding(function() { return root.cfg })
              item.bar = Qt.binding(function() { return root.bar })
              item.popupOpen = Qt.binding(function() { return root.opened })
              if (root.opened && root.tabIndex === 0) item.refresh(false)
            }
          }

          Loader {
            id: deployTab
            active: (root.tabVisitedMask & 2) !== 0
            source: "tabs/DeploymentsTab.qml"
            onLoaded: {
              item.cfg = Qt.binding(function() { return root.cfg })
              item.bar = Qt.binding(function() { return root.bar })
              item.popupOpen = Qt.binding(function() { return root.opened })
              item.badgeSync.connect(root.applyDeploySync)
              if (root.opened && root.tabIndex === 1) item.refresh(false)
            }
          }

          Loader {
            id: sentryTab
            active: (root.tabVisitedMask & 4) !== 0
            source: "tabs/SentryTab.qml"
            onLoaded: {
              item.cfg = Qt.binding(function() { return root.cfg })
              item.bar = Qt.binding(function() { return root.bar })
              item.popupOpen = Qt.binding(function() { return root.opened })
              item.badgeSync.connect(root.applySentrySync)
              if (root.opened && root.tabIndex === 2) item.refresh(false)
            }
          }

          Loader {
            id: trafficTab
            active: (root.tabVisitedMask & 8) !== 0
            source: "tabs/TrafficTab.qml"
            onLoaded: {
              item.cfg = Qt.binding(function() { return root.cfg })
              item.bar = Qt.binding(function() { return root.bar })
              item.popupOpen = Qt.binding(function() { return root.opened })
              if (root.opened && root.tabIndex === 3) item.refresh(false)
            }
          }

          Loader {
            id: issueTab
            active: (root.tabVisitedMask & 16) !== 0
            source: "tabs/IssuesTab.qml"
            onLoaded: {
              item.cfg = Qt.binding(function() { return root.cfg })
              item.bar = Qt.binding(function() { return root.bar })
              item.popupOpen = Qt.binding(function() { return root.opened })
              if (root.opened && root.tabIndex === 4) item.refresh(false)
            }
          }
        }
      }
    }
  }

  Timer {
    id: settingsDebounce
    interval: 250
    repeat: false
    onTriggered: {
      var item = root.opened ? root.activeTabItem() : null
      var hasBadge = !!(root.badge && root.badge.creds)
      var skipV = hasBadge && item !== null && root.tabIndex === 1
      var skipS = hasBadge && item !== null && root.tabIndex === 2
      root.poll(true, skipV, skipS)
      if (item && item.refresh) item.refresh(true)
    }
  }

  Timer {
    id: pollTimer
    interval: root.cfg.refreshSeconds * 1000
    running: root.bar !== null
    repeat: true
    triggeredOnStart: false
    onTriggered: {
      var item = root.opened ? root.activeTabItem() : null
      var hasBadge = !!(root.badge && root.badge.creds)
      var skipV = hasBadge && item !== null && root.tabIndex === 1
      var skipS = hasBadge && item !== null && root.tabIndex === 2
      root.poll(false, skipV, skipS)
    }
  }

  onBarChanged: if (root.bar !== null) settingsDebounce.restart()
  onSettingsChanged: {
    root.badgeBackoffUntilMs = 0
    if (root.bar !== null) settingsDebounce.restart()
  }

  onOpenedChanged: {
    if (opened) {
      ensureVisited(tabIndex)
      var item = activeTabItem()
      if (item && item.refresh) item.refresh(false)
    }
  }

  Process {
    id: badgeProc
    property bool handledStdout: false
    property string lastStderr: ""

    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var raw = String(text || "").trim()
        if (raw === "") return
        badgeProc.handledStdout = true
        try {
          var parsed = JSON.parse(raw)
          if (parsed && typeof parsed === "object" && parsed.creds) {
            root.mergeBadgeResult(parsed)
          } else {
            root.badge = { pollError: "unexpected status payload" }
          }
        } catch (e) {
          root.badge = { pollError: "invalid status JSON" }
        }
      }
    }

    stderr: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var errText = String(text || "").trim()
        if (errText !== "") badgeProc.lastStderr = errText.split("\n").pop()
      }
    }

    onRunningChanged: {
      if (running) {
        handledStdout = false
        lastStderr = ""
      }
    }

    onExited: function(exitCode) {
      if (exitCode !== 0 && !handledStdout) {
        Qt.callLater(function() {
          if (!badgeProc.running && !badgeProc.handledStdout) {
            root.badge = { pollError: badgeProc.lastStderr || ("exit " + exitCode) }
          }
        })
      } else if (!handledStdout && exitCode === 0) {
        // Defer one tick in case stdout EOF arrives right after SIGCHLD.
        Qt.callLater(function() {
          if (!badgeProc.running && !badgeProc.handledStdout) {
            root.badge = { pollError: badgeProc.lastStderr || "empty status output" }
          }
        })
      }
      if (root.pollPending) {
        var nc = root.pendingNoCache
        var sv = root.pendingSkipVercel
        var ss = root.pendingSkipSentry
        root.pollPending = false
        root.pendingNoCache = false
        root.pendingSkipVercel = false
        root.pendingSkipSentry = false
        Qt.callLater(function() { root.poll(nc, sv, ss) })
      }
    }
  }

  Component.onDestruction: {
    badgeProc.running = false
  }
}
