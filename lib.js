.pragma library

function ago(iso) {
  if (!iso) return ""
  var t = Date.parse(iso)
  if (isNaN(t)) return String(iso)
  var s = Math.max(0, (Date.now() - t) / 1000)
  if (s < 60) return Math.floor(s) + "s"
  if (s < 3600) return Math.floor(s / 60) + "m"
  if (s < 86400) return Math.floor(s / 3600) + "h"
  return Math.floor(s / 86400) + "d"
}

function fmt(n) {
  n = Number(n) || 0
  if (n >= 1e9) return (n / 1e9).toFixed(1) + "B"
  if (n >= 1e6) return (n / 1e6).toFixed(1) + "M"
  if (n >= 1e3) return (n / 1e3).toFixed(1) + "k"
  return String(n)
}

function levelColor(level) {
  var l = String(level || "").toLowerCase()
  if (l === "error" || l === "fatal") return "#f38ba8"
  if (l === "warning") return "#f9e2af"
  return "#89b4fa"
}

function localPath(url) {
  var s = String(url || "").replace(/^file:\/\//, "")
  try {
    return decodeURIComponent(s)
  } catch (e) {
    return s
  }
}

function isHttpUrl(url) {
  var s = String(url || "")
  return /^https?:\/\/[^\/\s"\x00-\x1f\x7f]+(?:[\/?#][^\s"\x00-\x1f\x7f]*)?$/i.test(s)
}

function parsePorts(csv) {
  var out = []
  var seen = {}
  var parts = String(csv || "").split(",")
  for (var i = 0; i < parts.length; i++) {
    var p = parts[i].trim()
    if (!/^[0-9]+$/.test(p)) continue
    var n = parseInt(p, 10)
    if (n >= 1 && n <= 65535 && !seen[n]) {
      seen[n] = true
      out.push(String(n))
    }
  }
  return out
}

function clampRefreshSeconds(val, minSeconds) {
  var floor = Number(minSeconds) || 30
  var n = Number(val)
  if (!Number.isFinite(n) || n <= 0) n = 90
  return Math.max(floor, Math.min(86400, Math.floor(n)))
}

function badgeColorFor(badge) {
  if (!badge || (!badge.creds && !badge.pollError)) return "#f9e2af"
  if (badge.pollError) return "#f9e2af"
  var d = Number(badge.deployErrors) || 0
  var s = Number(badge.sentryErrors) || 0
  if (d > 0 || s > 0) return "#f38ba8"

  var errs = badge.errors || {}
  if (errs.vercel || errs.sentry) return "#f9e2af"
  if ((Number(badge.offlinePeers) || 0) > 0) return "#f9e2af"

  var c = badge.creds || {}
  var fleetPeers = Number(badge.fleetPeers) || 0
  if (!c.vercel && !c.sentry && !c.posthog && fleetPeers <= 0) return "#f9e2af"
  return "#a6e3a1"
}

function badgeTipFor(badge) {
  if (!badge || (!badge.creds && !badge.pollError)) return "ops: checking..."
  if (badge.pollError) return "ops: warning - status check failed (" + String(badge.pollError) + ")"

  var d = Number(badge.deployErrors) || 0
  var s = Number(badge.sentryErrors) || 0
  var sTrunc = !!badge.sentryTruncated
  var offline = Number(badge.offlinePeers) || 0
  var fleetPeers = Number(badge.fleetPeers) || 0
  var c = badge.creds || {}
  var errs = badge.errors || {}

  var alertParts = []
  if (d > 0) alertParts.push(d + " deploy project" + (d === 1 ? "" : "s") + " failing")
  if (s > 0) alertParts.push(fmt(s) + (sTrunc ? "+" : "") + " sentry event" + (s === 1 ? "" : "s"))

  var warnParts = []
  if (errs.vercel) warnParts.push(String(errs.vercel))
  if (errs.sentry) warnParts.push(String(errs.sentry))
  if (offline > 0) warnParts.push(offline + " offline peer" + (offline === 1 ? "" : "s"))

  var anyActive = !!(c.vercel || c.sentry || c.posthog || fleetPeers > 0)
  if (!anyActive && warnParts.length === 0) warnParts.push("no services configured")

  if (alertParts.length > 0) {
    var msg = "ops: alert - " + alertParts.join(" · ")
    if (warnParts.length > 0) msg += " · " + warnParts.join(" · ")
    return msg
  }
  if (warnParts.length > 0) return "ops: warning - " + warnParts.join(" · ")
  return "ops: nominal"
}
