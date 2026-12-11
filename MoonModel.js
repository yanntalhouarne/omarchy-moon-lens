.pragma library

var PROFILES = ["gaming", "desktop", "travel", "custom"]
var RESOLUTIONS = ["match", "720p", "1080p", "1440p", "4k"]
var FPS_OPTIONS = [30, 60, 90, 120, 144]
var BITRATE_PRESETS = [10, 20, 40, 60, 80, 120]
var CODECS = ["auto", "AV1", "HEVC", "H.264"]
var DECODERS = ["auto", "hardware", "software"]
var DISPLAY_MODES = ["fullscreen", "borderless", "windowed"]
var AUDIO_CONFIGS = ["stereo", "5.1-surround", "7.1-surround"]
var CAPTURE_KEYS = ["never", "fullscreen", "always"]
var HOST_TARGET_RE = /^[A-Za-z0-9][A-Za-z0-9._:-]{0,127}$/

function clamp(v, lo, hi) {
  var n = Number(v)
  if (!isFinite(n)) return lo
  return Math.max(lo, Math.min(hi, n))
}

function truncateText(raw, maxLen) {
  var limit = maxLen > 0 ? maxLen : 120
  var s = String(raw === undefined || raw === null ? "" : raw)
    .replace(/[\x00-\x1f\x7f]+/g, " ")
    .trim()
  if (s.length <= limit) return s
  return s.slice(0, Math.max(1, limit - 1)) + "…"
}

// Neutralize HTML/Qt rich-text markup before passing dynamic host/app strings
// into shared shell sinks (WidgetButton tooltip, Button tooltip, notifications).
function neutralizeMarkup(raw, maxLen) {
  var clean = truncateText(raw, maxLen || 160)
  return clean
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;")
    .replace(/'/g, "&#39;")
}

function sanitizeEnum(raw, allowed, fallback) {
  var s = String(raw === undefined || raw === null ? "" : raw).trim()
  for (var i = 0; i < allowed.length; i++) {
    if (allowed[i] === s) return s
  }
  var low = s.toLowerCase()
  for (var j = 0; j < allowed.length; j++) {
    if (allowed[j].toLowerCase() === low) return allowed[j]
  }
  return fallback
}

function sanitizeHostTarget(raw) {
  var s = String(raw === undefined || raw === null ? "" : raw).trim()
  if (!s || s.charAt(0) === "-" || s.length > 128) return ""
  return HOST_TARGET_RE.test(s) ? s : ""
}

function sanitizeAppName(raw) {
  var s = String(raw === undefined || raw === null ? "" : raw)
    .replace(/[\x00-\x1f\x7f]+/g, " ")
    .trim()
  if (!s || s.length > 120) return ""
  return s
}

function mergeInlineSettings(current, patch) {
  var out = {}
  if (current && typeof current === "object") {
    var keys = Object.keys(current)
    for (var i = 0; i < keys.length; i++) out[keys[i]] = current[keys[i]]
  }
  if (patch && typeof patch === "object") {
    var pkeys = Object.keys(patch)
    for (var j = 0; j < pkeys.length; j++) out[pkeys[j]] = patch[pkeys[j]]
  }
  return out
}

function profilePreset(profileId, displayInfo) {
  var disp = displayInfo || {}
  var hz = Number(disp.refreshHz) >= 90 ? 120 : 60
  var id = sanitizeEnum(profileId, PROFILES, "gaming")
  if (id === "desktop") {
    return {
      resolution: "match",
      fps: 60,
      bitrateMbps: 40,
      videoCodec: "auto",
      videoDecoder: "auto",
      displayMode: "borderless",
      audioConfig: "stereo",
      hdr: false,
      yuv444: true,
      vsync: true,
      framePacing: false,
      perfOverlay: false,
      audioOnHost: false,
      muteOnFocusLoss: false,
      absoluteMouse: true,
      reverseScroll: false,
      swapGamepadButtons: false,
      gameOptimization: false,
      quitAfter: false,
      keepAwake: true,
      captureSysKeys: "never"
    }
  }
  if (id === "travel") {
    return {
      resolution: "1080p",
      fps: 60,
      bitrateMbps: 15,
      videoCodec: "HEVC",
      videoDecoder: "auto",
      displayMode: "borderless",
      audioConfig: "stereo",
      hdr: false,
      yuv444: false,
      vsync: true,
      framePacing: true,
      perfOverlay: false,
      audioOnHost: false,
      muteOnFocusLoss: true,
      absoluteMouse: false,
      reverseScroll: false,
      swapGamepadButtons: false,
      gameOptimization: true,
      quitAfter: false,
      keepAwake: true,
      captureSysKeys: "never"
    }
  }
  // Default: "gaming"
  return {
    resolution: "match",
    fps: hz,
    bitrateMbps: 80,
    videoCodec: "HEVC",
    videoDecoder: "auto",
    displayMode: "borderless",
    audioConfig: "stereo",
    hdr: false,
    yuv444: false,
    vsync: true,
    framePacing: false,
    perfOverlay: false,
    audioOnHost: false,
    muteOnFocusLoss: false,
    absoluteMouse: false,
    reverseScroll: false,
    swapGamepadButtons: false,
    gameOptimization: true,
    quitAfter: false,
    keepAwake: true,
    captureSysKeys: "never"
  }
}

function resolveStreamSettings(profileId, customOpts, displayInfo) {
  var pid = sanitizeEnum(profileId, PROFILES, "gaming")
  if (pid !== "custom") {
    return profilePreset(pid, displayInfo)
  }
  var c = customOpts || {}
  return {
    resolution: sanitizeEnum(c.resolution, RESOLUTIONS, "match"),
    fps: Math.round(clamp(c.fps !== undefined ? c.fps : 60, 30, 144)),
    bitrateMbps: Math.round(clamp(c.bitrateMbps !== undefined ? c.bitrateMbps : 40, 5, 150)),
    videoCodec: sanitizeEnum(c.videoCodec, CODECS, "auto"),
    videoDecoder: sanitizeEnum(c.videoDecoder, DECODERS, "auto"),
    displayMode: sanitizeEnum(c.displayMode, DISPLAY_MODES, "borderless"),
    audioConfig: sanitizeEnum(c.audioConfig, AUDIO_CONFIGS, "stereo"),
    hdr: Boolean(c.hdr),
    yuv444: Boolean(c.yuv444),
    vsync: c.vsync !== undefined ? Boolean(c.vsync) : true,
    framePacing: Boolean(c.framePacing),
    perfOverlay: Boolean(c.perfOverlay),
    audioOnHost: Boolean(c.audioOnHost),
    muteOnFocusLoss: Boolean(c.muteOnFocusLoss),
    absoluteMouse: Boolean(c.absoluteMouse),
    reverseScroll: Boolean(c.reverseScroll),
    swapGamepadButtons: Boolean(c.swapGamepadButtons),
    gameOptimization: c.gameOptimization !== undefined ? Boolean(c.gameOptimization) : true,
    quitAfter: Boolean(c.quitAfter),
    keepAwake: c.keepAwake !== undefined ? Boolean(c.keepAwake) : true,
    captureSysKeys: sanitizeEnum(c.captureSysKeys, CAPTURE_KEYS, "never")
  }
}

function resolveDimensions(resolutionKey, displayInfo) {
  var r = sanitizeEnum(resolutionKey, RESOLUTIONS, "match")
  if (r === "720p") return { width: 1280, height: 720, label: "720p" }
  if (r === "1080p") return { width: 1920, height: 1080, label: "1080p" }
  if (r === "1440p") return { width: 2560, height: 1440, label: "1440p" }
  if (r === "4k") return { width: 3840, height: 2160, label: "4K" }
  var d = displayInfo || {}
  var w = Math.round(clamp(d.width || 1920, 640, 7680))
  var h = Math.round(clamp(d.height || 1080, 480, 4320))
  return { width: w, height: h, label: w + "×" + h }
}

function formatProfileSummary(settings, displayInfo) {
  var s = settings || profilePreset("gaming", displayInfo)
  var dims = resolveDimensions(s.resolution, displayInfo)
  var parts = [
    dims.label,
    s.fps + "fps",
    s.bitrateMbps + " Mbps"
  ]
  if (s.videoCodec && s.videoCodec !== "auto") parts.push(s.videoCodec)
  if (s.yuv444) parts.push("4:4:4")
  if (s.hdr) parts.push("HDR")
  parts.push(s.displayMode === "borderless" ? "Borderless" : (s.displayMode === "windowed" ? "Windowed" : "Fullscreen"))
  return parts.join(" · ")
}

// Build strict argv array for `moonlight [options] stream <host> <app>` (or Flatpak prefix).
// Never mutates Moonlight.conf; passes all settings safely as native CLI flags.
function buildMoonlightStreamArgs(moonlightCmdOrBin, hostTarget, appName, settings, displayInfo) {
  var prefix = []
  if (isList(moonlightCmdOrBin) && moonlightCmdOrBin.length > 0) {
    for (var i = 0; i < moonlightCmdOrBin.length; i++) {
      var tok = String(moonlightCmdOrBin[i] || "").trim()
      if (tok) prefix.push(tok)
    }
  } else {
    var bin = String(moonlightCmdOrBin || "moonlight").trim() || "moonlight"
    prefix = [bin]
  }
  var host = sanitizeHostTarget(hostTarget)
  var app = sanitizeAppName(appName)
  if (prefix.length === 0 || !host || !app) return []

  var s = settings || profilePreset("gaming", displayInfo)
  var dims = resolveDimensions(s.resolution, displayInfo)
  var flags = [
    "--resolution", dims.width + "x" + dims.height,
    "--fps", String(Math.round(clamp(s.fps, 30, 144))),
    "--bitrate", String(Math.round(clamp(s.bitrateMbps, 5, 150)) * 1000),
    "--video-codec", sanitizeEnum(s.videoCodec, CODECS, "auto"),
    "--video-decoder", sanitizeEnum(s.videoDecoder, DECODERS, "auto"),
    "--display-mode", sanitizeEnum(s.displayMode, DISPLAY_MODES, "borderless"),
    "--audio-config", sanitizeEnum(s.audioConfig, AUDIO_CONFIGS, "stereo"),
    "--capture-system-keys", sanitizeEnum(s.captureSysKeys, CAPTURE_KEYS, "never"),
    s.hdr ? "--hdr" : "--no-hdr",
    s.yuv444 ? "--yuv444" : "--no-yuv444",
    s.vsync ? "--vsync" : "--no-vsync",
    s.framePacing ? "--frame-pacing" : "--no-frame-pacing",
    s.perfOverlay ? "--performance-overlay" : "--no-performance-overlay",
    s.audioOnHost ? "--audio-on-host" : "--no-audio-on-host",
    s.muteOnFocusLoss ? "--mute-on-focus-loss" : "--no-mute-on-focus-loss",
    s.absoluteMouse ? "--absolute-mouse" : "--no-absolute-mouse",
    s.reverseScroll ? "--reverse-scroll-direction" : "--no-reverse-scroll-direction",
    s.swapGamepadButtons ? "--swap-gamepad-buttons" : "--no-swap-gamepad-buttons",
    s.gameOptimization ? "--game-optimization" : "--no-game-optimization",
    s.quitAfter ? "--quit-after" : "--no-quit-after",
    s.keepAwake ? "--keep-awake" : "--no-keep-awake",
    "stream",
    host,
    app
  ]
  return prefix.concat(flags)
}

function resolveResumeTarget(lastHostUuid, lastAppName, hosts) {
  var uid = String(lastHostUuid || "").trim()
  var app = sanitizeAppName(lastAppName)
  if (!uid || !app || !isList(hosts)) return null
  for (var i = 0; i < hosts.length; i++) {
    var h = hosts[i]
    if (h && h.uuid === uid && h.paired !== false) {
      return { host: h, appName: app, online: Boolean(h.online) }
    }
  }
  return null
}

// Parse pipe-separated favorite entries ("hostUuid::appName|...")
function parseFavorites(raw) {
  var out = {}
  var parts = String(raw || "").split("|")
  for (var i = 0; i < parts.length; i++) {
    var entry = parts[i].trim()
    if (!entry || entry.indexOf("::") === -1) continue
    out[entry] = true
  }
  return out
}

function favoriteKey(hostUuid, appName) {
  return String(hostUuid || "").replace(/[|]/g, "") + "::" + String(appName || "").replace(/[|]/g, "")
}

function toggleFavorite(raw, hostUuid, appName) {
  var map = parseFavorites(raw)
  var key = favoriteKey(hostUuid, appName)
  if (map[key]) delete map[key]
  else map[key] = true
  var keys = Object.keys(map).slice(0, 64)
  return keys.join("|")
}

function isList(v) {
  return Boolean(v && typeof v === "object" && typeof v.length === "number")
}

function sortAppsWithFavorites(apps, hostUuid, favoritesMap) {
  if (!isList(apps)) return []
  var favs = favoritesMap || {}
  var pinned = []
  var rest = []
  for (var i = 0; i < apps.length; i++) {
    var a = apps[i]
    if (!a || !a.name) continue
    var isFav = Boolean(favs[favoriteKey(hostUuid, a.name)])
    var item = { id: a.id || "", name: a.name, hdr: Boolean(a.hdr), favorite: isFav }
    if (isFav) pinned.push(item)
    else rest.push(item)
  }
  return pinned.concat(rest)
}

function appGlyph(appName) {
  var low = String(appName || "").toLowerCase()
  if (low.indexOf("desktop") !== -1 || low.indexOf("remote") !== -1 || low.indexOf("screen") !== -1) return "󰍹"
  if (low.indexOf("steam") !== -1) return "󰓓"
  if (low.indexOf("code") !== -1 || low.indexOf("terminal") !== -1) return "󰟀"
  return "󰊗"
}

function extractPairingPin(line) {
  var s = String(line || "")
  // Matches either "Please enter '4829' on Host" or "PIN: 4829"
  var m = s.match(/Please enter\s+['"]?(\d{4})['"]?\b/i) || s.match(/PIN[^0-9]{1,32}(\d{4})\b/i)
  return m ? m[1] : ""
}

// Build a strict HTTPS Sunshine Web UI URL for a validated host target.
// Sunshine serves its Web UI at basePort + 1 (default 47989 + 1 = 47990).
function buildSunshineUrl(rawHost, httpPort, pinPage) {
  var host = sanitizeHostTarget(rawHost)
  if (!host) return ""
  var hostPart = host.indexOf(":") !== -1 ? ("[" + host + "]") : host
  var p = Number(httpPort)
  var webPort = (isFinite(p) && p >= 1 && p < 65535) ? (Math.round(p) + 1) : 47990
  var path = pinPage ? "/pin" : "/"
  return "https://" + hostPart + ":" + webPort + path
}

function parseJsonSafe(raw) {
  if (!raw || typeof raw !== "string") return null
  var s = raw.trim()
  if (!s || s.length > 524288) return null
  try {
    return JSON.parse(s)
  } catch (e) {
    return null
  }
}

function buildBarTooltip(active, hosts, labels) {
  var l = labels || {}
  var title = neutralizeMarkup(l.title || "MoonLens", 48)
  var lines = [title]
  if (active && active.streaming) {
    var hName = active.hostName || active.host || "Host"
    var aName = active.app ? (" — " + active.app) : ""
    lines.push(neutralizeMarkup((l.streaming || "Streaming: %1").replace("%1", hName + aName), 140))
  } else if (isList(hosts) && hosts.length > 0) {
    var onlineCount = 0
    for (var i = 0; i < hosts.length; i++) {
      if (hosts[i] && hosts[i].online) onlineCount++
    }
    var summary = onlineCount > 0
      ? (l.hostsOnline || "%1 of %2 hosts online").replace("%1", String(onlineCount)).replace("%2", String(hosts.length))
      : (l.hostsPaired || "%1 paired hosts").replace("%1", String(hosts.length))
    lines.push(neutralizeMarkup(summary, 140))
  } else {
    lines.push(neutralizeMarkup(l.noHosts || "Click to connect or pair a Sunshine host", 120))
  }
  if (l.hint) lines.push(neutralizeMarkup(l.hint, 140))
  return lines.join("\n")
}

// Rich realistic demo dataset for `omarchy agent look plugin --set demoMode=true` & preview.png
function buildDemoState() {
  return {
    moonlightInstalled: true,
    moonlightBin: "/usr/bin/moonlight",
    confFound: true,
    display: { available: true, width: 1920, height: 1200, refreshHz: 60, name: "eDP-1" },
    active: { streaming: false, guiOpen: false, pid: 0, host: "", hostName: "", hostUuid: "", app: "" },
    hosts: [
      {
        index: 1,
        uuid: "11111111-2222-3333-4444-555555555555",
        name: "Gaming-Rig",
        hostname: "Gaming-Rig",
        cliTarget: "192.168.1.42",
        primaryAddress: "192.168.1.42",
        networkKind: "lan",
        port: 47989,
        endpoints: [{ address: "192.168.1.42", port: 47989, source: "local" }],
        hasMac: true,
        macMasked: "A4:BB:6D:••:••:••",
        online: true,
        latencyMs: 2,
        apps: [
          { id: "1", name: "Desktop", hdr: false },
          { id: "2", name: "Steam Big Picture", hdr: true },
          { id: "3", name: "Cyberpunk 2077", hdr: true },
          { id: "4", name: "Elden Ring", hdr: false }
        ]
      },
      {
        index: 2,
        uuid: "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee",
        name: "Workstation-PC",
        hostname: "Workstation-PC",
        cliTarget: "100.88.12.5",
        primaryAddress: "100.88.12.5",
        networkKind: "vpn",
        port: 47989,
        endpoints: [{ address: "100.88.12.5", port: 47989, source: "manual" }],
        hasMac: false,
        macMasked: "",
        online: true,
        latencyMs: 14,
        apps: [
          { id: "1", name: "Desktop", hdr: false },
          { id: "2", name: "VS Code Studio", hdr: false }
        ]
      },
      {
        index: 3,
        uuid: "99999999-8888-7777-6666-555555555555",
        name: "LivingRoom-HTPC",
        hostname: "LivingRoom-HTPC",
        cliTarget: "192.168.1.77",
        primaryAddress: "192.168.1.77",
        networkKind: "lan",
        port: 47989,
        endpoints: [{ address: "192.168.1.77", port: 47989, source: "local" }],
        hasMac: true,
        macMasked: "D8:5E:D3:••:••:••",
        online: false,
        latencyMs: -1,
        apps: [
          { id: "1", name: "Desktop", hdr: false },
          { id: "2", name: "Steam Big Picture", hdr: false }
        ]
      }
    ],
    discovered: [
      { name: "Studio-Sunshine", hostname: "studio.local", address: "192.168.1.88", port: 47989, paired: false },
      { name: "Gaming-Rig", hostname: "gaming.local", address: "192.168.1.42", port: 47989, paired: true }
    ]
  }
}
