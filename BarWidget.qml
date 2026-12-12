import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "MoonModel.js" as Model

// MoonLens: Moonlight & Sunshine launcher, Wake-on-LAN, stream profiles, and PIN pairing.
// Reads Moonlight.conf strictly read-only (never touches client certs/keys) and passes
// stream settings via native Moonlight CLI flags.
BarWidget {
  id: root
  moduleName: "io.github.yanntalhouarne.moon-lens"

  // Public / previewable properties (`omarchy agent look plugin --set ...`)
  property bool popupOpen: false
  property string activeTab: "hosts" // "hosts" | "settings" | "pair"
  property bool demoMode: false
  property bool demoStreaming: false

  // Live persisted settings from shell.json
  property string previewBarDisplay: ""
  readonly property string barDisplayMode: previewBarDisplay || String(setting("barDisplay", "icon") || "icon")
  readonly property bool showStreamPill: barDisplayMode === "pill" && isStreaming && !vertical
  readonly property string activeProfile: Model.sanitizeEnum(setting("activeProfile", "gaming"), Model.PROFILES, "gaming")
  readonly property string favoriteAppsRaw: String(setting("favoriteApps", "") || "")
  readonly property var favoritesMap: Model.parseFavorites(favoriteAppsRaw)
  readonly property string lastHostUuid: String(setting("lastHostUuid", "") || "")
  readonly property string lastAppName: String(setting("lastAppName", "") || "")

  readonly property var customSettings: ({
    resolution:         setting("resolution", "match"),
    fps:                Number(setting("fps", 60)) || 60,
    bitrateMbps:        Number(setting("bitrateMbps", 40)) || 40,
    videoCodec:         setting("videoCodec", "auto"),
    videoDecoder:       setting("videoDecoder", "auto"),
    displayMode:        setting("displayMode", "borderless"),
    audioConfig:        setting("audioConfig", "stereo"),
    hdr:                Boolean(setting("hdr", false)),
    yuv444:             Boolean(setting("yuv444", false)),
    vsync:              Boolean(setting("vsync", true)),
    framePacing:        Boolean(setting("framePacing", false)),
    perfOverlay:        Boolean(setting("perfOverlay", false)),
    audioOnHost:        Boolean(setting("audioOnHost", false)),
    muteOnFocusLoss:    Boolean(setting("muteOnFocusLoss", false)),
    absoluteMouse:      Boolean(setting("absoluteMouse", false)),
    reverseScroll:      Boolean(setting("reverseScroll", false)),
    swapGamepadButtons: Boolean(setting("swapGamepadButtons", false)),
    gameOptimization:   Boolean(setting("gameOptimization", true)),
    quitAfter:          Boolean(setting("quitAfter", false)),
    keepAwake:          Boolean(setting("keepAwake", true)),
    captureSysKeys:     setting("captureSysKeys", "never")
  })

  // Runtime state
  property bool moonlightInstalled: true
  property string moonlightBin: "moonlight"
  property var moonlightCmd: ["moonlight"]
  property var hosts: []
  property var discoveredHosts: []
  property bool avahiAvailable: true
  property var displayInfo: ({ available: false, width: 1920, height: 1080, refreshHz: 60, name: "" })
  property var activeSession: ({ streaming: false, guiOpen: false, pid: 0, host: "", hostName: "", hostUuid: "", app: "" })
  property bool probingHosts: false
  property bool discovering: false
  property string refreshingAppsUuid: ""
  property string wakingHostUuid: ""
  property int wakePollsLeft: 0

  // Live pairing state
  property bool pairingActive: false
  property string pairingHost: ""
  property string pairingPin: ""
  property string pairingError: ""

  // Transient toast banner inside popup
  property string toastText: ""
  property bool toastIsError: false

  readonly property var _demoBundle: demoMode ? Model.buildDemoState() : null
  readonly property bool effectiveInstalled: (demoMode && _demoBundle) ? true : moonlightInstalled
  readonly property var effectiveHosts: (demoMode && _demoBundle) ? _demoBundle.hosts : hosts
  readonly property var effectiveDiscovered: (demoMode && _demoBundle) ? _demoBundle.discovered : discoveredHosts
  readonly property var effectiveDisplay: (demoMode && _demoBundle) ? _demoBundle.display : displayInfo
  readonly property var effectiveActive: {
    if (demoMode && demoStreaming) {
      return { streaming: true, guiOpen: false, pid: 1234, host: "192.168.1.42", hostName: "Gaming-Rig", hostUuid: "11111111-2222-3333-4444-555555555555", app: "Cyberpunk 2077" }
    }
    return (demoMode && _demoBundle) ? _demoBundle.active : activeSession
  }
  readonly property bool isStreaming: Boolean(effectiveActive && effectiveActive.streaming)

  readonly property var effectiveSettings: Model.resolveStreamSettings(activeProfile, customSettings, effectiveDisplay)

  readonly property string pluginDir: {
    var u = String(Qt.resolvedUrl("."))
    if (u.indexOf("file://") === 0) u = u.slice(7)
    return u.replace(/\/+$/, "")
  }
  readonly property string helperPath: pluginDir + "/helpers/moon_helper.py"

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  function close() {
    popupOpen = false
  }

  function _showToast(msg, isErr) {
    toastText = Model.truncateText(msg, 160)
    toastIsError = Boolean(isErr)
    toastTimer.restart()
  }

  function _persistPatch(patch) {
    var next = Model.mergeInlineSettings(root.settings, patch)
    next.id = root.moduleName
    root.settings = next
    if (root.bar && root.bar.shell && typeof root.bar.shell.updateEntryInline === "function") {
      root.bar.shell.updateEntryInline(root.moduleName, next)
    }
  }

  function selectProfile(profileId) {
    var pid = Model.sanitizeEnum(profileId, Model.PROFILES, "gaming")
    _persistPatch({ activeProfile: pid })
  }

  function setBarDisplay(mode) {
    var next = mode === "pill" ? "pill" : "icon"
    if (demoMode) {
      previewBarDisplay = next
      return
    }
    _persistPatch({ barDisplay: next })
  }

  function updateStreamOption(key, value) {
    // When tweaking an individual knob while on a preset, snapshot the preset
    // into custom settings first so the user's other choices stay intact.
    var patch = ({})
    if (root.activeProfile !== "custom") {
      var base = Model.resolveStreamSettings(root.activeProfile, root.customSettings, root.effectiveDisplay)
      var keys = Object.keys(base)
      for (var i = 0; i < keys.length; i++) patch[keys[i]] = base[keys[i]]
      patch.activeProfile = "custom"
    }
    patch[key] = value
    _persistPatch(patch)
  }

  function toggleFavoriteApp(hostUuid, appName) {
    var next = Model.toggleFavorite(root.favoriteAppsRaw, hostUuid, appName)
    _persistPatch({ favoriteApps: next })
  }

  function refreshStatus() {
    if (demoMode || statusProc.running) return
    statusProc.command = ["python3", helperPath, "status"]
    statusProc.running = true
  }

  function refreshHosts(doProbe) {
    if (demoMode) return
    if (hostsProc.running) return
    probingHosts = Boolean(doProbe)
    var args = ["python3", helperPath, "hosts"]
    if (doProbe) args.push("--probe")
    hostsProc.command = args
    hostsProc.running = true
  }

  function refreshHostApps(hostUuid) {
    if (demoMode || !hostUuid || listAppsProc.running) return
    refreshingAppsUuid = hostUuid
    listAppsProc.targetUuid = hostUuid
    listAppsProc.command = ["python3", helperPath, "list-apps", hostUuid]
    listAppsProc.running = true
  }

  function discoverLanHosts() {
    if (demoMode || discoverProc.running) return
    discovering = true
    discoverProc.command = ["python3", helperPath, "discover"]
    discoverProc.running = true
  }

  function wakeHost(hostUuid, hostName) {
    if (demoMode || !hostUuid || actionProc.running) return
    wakingHostUuid = hostUuid
    actionProc.actionKind = "wake"
    actionProc.actionLabel = hostName || ""
    actionProc.command = ["python3", helperPath, "wake", hostUuid]
    actionProc.running = true
  }

  function quitHostApp(hostUuid, hostName) {
    if (demoMode || !hostUuid || actionProc.running) return
    actionProc.actionKind = "quit"
    actionProc.actionLabel = hostName || ""
    actionProc.command = ["python3", helperPath, "quit", hostUuid]
    actionProc.running = true
  }

  function disconnectStream() {
    if (demoMode || actionProc.running) return
    actionProc.actionKind = "disconnect"
    actionProc.actionLabel = (root.activeSession && root.activeSession.hostName) ? root.activeSession.hostName : ""
    actionProc.command = ["python3", helperPath, "disconnect"]
    actionProc.running = true
  }

  function copyPairingPin(pin) {
    if (demoMode) return
    var clean = String(pin || "").replace(/[^0-9]/g, "")
    if (clean.length !== 4) return
    if (copyPinProc.running) copyPinProc.running = false
    copyPinProc.payload = clean
    copyPinProc.stdinEnabled = true
    copyPinProc.command = ["wl-copy", "--type", "text/plain;charset=utf-8"]
    copyPinProc.running = true
  }

  function launchStream(hostObj, appName) {
    if (demoMode || !hostObj) return
    if (!root.moonlightInstalled) {
      _showToast(strings.t("error.noMoonlight"), true)
      return
    }
    var target = hostObj.primaryAddress || hostObj.cliTarget || hostObj.uuid
    var cmdPrefix = (Model.isList(root.moonlightCmd) && root.moonlightCmd.length > 0) ? root.moonlightCmd : [root.moonlightBin || "moonlight"]
    var argv = Model.buildMoonlightStreamArgs(
      cmdPrefix,
      target,
      appName,
      root.effectiveSettings,
      root.effectiveDisplay
    )
    if (!argv || argv.length === 0) {
      _showToast(strings.t("error.invalidTarget"), true)
      return
    }
    var cleanApp = Model.sanitizeAppName(appName)
    if (hostObj.uuid && cleanApp) {
      _persistPatch({ lastHostUuid: String(hostObj.uuid), lastAppName: cleanApp })
    }
    root.close()
    Quickshell.execDetached(argv)
    postLaunchTimer.restart()
  }

  function openMoonlightGui() {
    if (demoMode) return
    if (!root.moonlightInstalled) {
      _showToast(strings.t("error.noMoonlight"), true)
      return
    }
    var cmdPrefix = (Model.isList(root.moonlightCmd) && root.moonlightCmd.length > 0) ? root.moonlightCmd : [root.moonlightBin || "moonlight"]
    root.close()
    Quickshell.execDetached(cmdPrefix)
  }

  function openSunshineWebUi(rawHost, httpPort, pinPage) {
    if (demoMode) return
    var url = Model.buildSunshineUrl(rawHost, httpPort, pinPage)
    if (!url) {
      _showToast(strings.t("error.invalidHost"), true)
      return
    }
    root.close()
    Qt.openUrlExternally(url)
  }

  function startPairing(rawHost) {
    if (demoMode) return
    if (!root.moonlightInstalled) {
      pairingError = strings.t("error.noMoonlight")
      return
    }
    var clean = Model.sanitizeHostTarget(rawHost)
    if (!clean) {
      pairingError = strings.t("error.invalidHost")
      return
    }
    cancelPairing()
    root.activeTab = "pair"
    pairingHost = clean
    pairingPin = ""
    pairingError = ""
    pairingActive = true
    pairProc.handledDone = false
    pairProc.lastErrorLine = ""
    pairProc.command = ["python3", helperPath, "pair", clean]
    pairProc.running = true
  }

  function cancelPairing() {
    if (pairProc.running) pairProc.running = false
    pairingActive = false
    pairingPin = ""
  }

  onUnderFullscreenChanged: {
    if (underFullscreen && popupOpen) close()
  }

  onPopupOpenChanged: {
    if (popupOpen && !demoMode) {
      refreshHosts(true)
      if (activeTab === "pair") discoverLanHosts()
    } else if (!popupOpen) {
      // Do NOT kill pairProc on popup close: `moonlight pair` opens Moonlight's
      // native PIN dialog window, which focuses and closes this bar popup while
      // the user enters the 4-digit PIN in Sunshine Web UI.
      wakePollTimer.stop()
      wakingHostUuid = ""
    }
  }

  onActiveTabChanged: {
    if (popupOpen && activeTab === "pair" && !demoMode) {
      discoverLanHosts()
    }
  }

  Component.onCompleted: {
    if (!demoMode) refreshStatus()
  }

  Component.onDestruction: {
    if (statusProc.running) statusProc.running = false
    if (hostsProc.running) hostsProc.running = false
    if (listAppsProc.running) listAppsProc.running = false
    if (discoverProc.running) discoverProc.running = false
    if (actionProc.running) actionProc.running = false
    if (pairProc.running) pairProc.running = false
    if (copyPinProc.running) copyPinProc.running = false
  }

  // Light local-only /proc check (zero network traffic while idle)
  Timer {
    interval: root.isStreaming ? 4000 : 15000
    running: !root.demoMode
    repeat: true
    onTriggered: root.refreshStatus()
  }

  Timer {
    id: postLaunchTimer
    interval: 1600
    onTriggered: root.refreshStatus()
  }

  Timer {
    id: wakePollTimer
    interval: 3000
    repeat: true
    onTriggered: {
      if (!root.popupOpen || root.wakePollsLeft <= 0 || !root.wakingHostUuid) {
        stop()
        root.wakingHostUuid = ""
        return
      }
      root.wakePollsLeft--
      root.refreshHosts(true)
    }
  }

  Timer {
    id: toastTimer
    interval: 4500
    onTriggered: root.toastText = ""
  }

  Process {
    id: statusProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var data = Model.parseJsonSafe(text)
        if (!data || !data.ok) return
        root.moonlightInstalled = Boolean(data.moonlightInstalled)
        if (data.moonlightBin) root.moonlightBin = String(data.moonlightBin)
        if (Array.isArray(data.moonlightCmd) && data.moonlightCmd.length > 0) root.moonlightCmd = data.moonlightCmd
        if (data.active) root.activeSession = data.active
      }
    }
  }

  Process {
    id: hostsProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        root.probingHosts = false
        var data = Model.parseJsonSafe(text)
        if (!data || !data.ok) return
        root.moonlightInstalled = Boolean(data.moonlightInstalled)
        if (data.moonlightBin) root.moonlightBin = String(data.moonlightBin)
        if (Array.isArray(data.moonlightCmd) && data.moonlightCmd.length > 0) root.moonlightCmd = data.moonlightCmd
        if (data.display) root.displayInfo = data.display
        if (data.active) root.activeSession = data.active
        var nextHosts = Array.isArray(data.hosts) ? data.hosts : []
        // Preserve freshly fetched apps if Moonlight.conf cache was empty
        var prevByUuid = ({})
        for (var i = 0; i < root.hosts.length; i++) {
          if (root.hosts[i] && root.hosts[i].uuid) prevByUuid[root.hosts[i].uuid] = root.hosts[i]
        }
        for (var j = 0; j < nextHosts.length; j++) {
          var nh = nextHosts[j]
          if (nh && (!nh.apps || nh.apps.length === 0) && prevByUuid[nh.uuid] && prevByUuid[nh.uuid].apps && prevByUuid[nh.uuid].apps.length > 0) {
            nh.apps = prevByUuid[nh.uuid].apps
          }
          if (root.wakingHostUuid && nh.uuid === root.wakingHostUuid && nh.online) {
            wakePollTimer.stop()
            root.wakingHostUuid = ""
            root._showToast(strings.t("toast.hostAwake").arg(nh.name), false)
          }
        }
        root.hosts = nextHosts
      }
    }
    onExited: {
      root.probingHosts = false
    }
  }

  Process {
    id: listAppsProc
    property string targetUuid: ""
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        root.refreshingAppsUuid = ""
        var data = Model.parseJsonSafe(text)
        if (!data || !data.ok) {
          root._showToast((data && data.error) ? data.error : strings.t("error.listApps"), true)
          return
        }
        var updated = []
        for (var i = 0; i < root.hosts.length; i++) {
          var h = root.hosts[i]
          if (h && h.uuid === data.hostUuid) {
            var clone = Model.mergeInlineSettings(h, { apps: data.apps || [], online: true })
            updated.push(clone)
          } else {
            updated.push(h)
          }
        }
        root.hosts = updated
        root._showToast(strings.t("toast.appsRefreshed").arg((data.apps || []).length), false)
      }
    }
    onExited: root.refreshingAppsUuid = ""
  }

  Process {
    id: discoverProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        root.discovering = false
        var data = Model.parseJsonSafe(text)
        if (!data) return
        root.avahiAvailable = data.avahiAvailable !== false
        if (Array.isArray(data.discovered)) root.discoveredHosts = data.discovered
      }
    }
    onExited: root.discovering = false
  }

  Process {
    id: actionProc
    property string actionKind: ""
    property string actionLabel: ""
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var data = Model.parseJsonSafe(text)
        if (!data || !data.ok) {
          root.wakingHostUuid = ""
          root._showToast((data && data.error) ? data.error : strings.t("error.actionFailed"), true)
          return
        }
        if (actionProc.actionKind === "wake") {
          root._showToast(strings.t("toast.wolSent").arg(actionProc.actionLabel || ""), false)
          root.wakePollsLeft = 10
          wakePollTimer.restart()
        } else if (actionProc.actionKind === "quit") {
          root._showToast(strings.t("toast.quitSent").arg(actionProc.actionLabel || ""), false)
          root.refreshStatus()
          root.refreshHosts(true)
        } else if (actionProc.actionKind === "disconnect") {
          root._showToast(strings.t("toast.disconnected"), false)
          postLaunchTimer.restart()
          root.refreshStatus()
        }
      }
    }
  }

  Process {
    id: copyPinProc
    property string payload: ""
    onStarted: {
      if (stdinEnabled) {
        write(payload)
        payload = ""
        stdinEnabled = false
      }
    }
    onExited: function(code) {
      payload = ""
      stdinEnabled = false
      if (code === 0) {
        root._showToast(strings.t("toast.pinCopied"), false)
      }
    }
  }

  // Native Moonlight pairing dialog via moon_helper.py (never passes any PIN in CLI argv)
  Process {
    id: pairProc
    property bool handledDone: false
    property string lastErrorLine: ""
    stdout: SplitParser {
      onRead: function(line) {
        var ev = Model.parseJsonSafe(line)
        if (ev && ev.event === "pin" && ev.pin) {
          root.pairingPin = String(ev.pin)
          return
        }
        if (ev && ev.event === "done") {
          pairProc.handledDone = true
          var pairedHost = ev.host || root.pairingHost
          root.pairingActive = false
          root.pairingPin = ""
          if (ev.ok) {
            root.pairingError = ""
            root._showToast(strings.t("toast.paired").arg(pairedHost), false)
            root.activeTab = "hosts"
            root.refreshHosts(true)
            root.discoverLanHosts()
          } else {
            root.pairingError = ev.error || strings.t("error.pairFailed")
          }
          return
        }
        var pin = Model.extractPairingPin(line)
        if (pin) root.pairingPin = pin
      }
    }
    stderr: SplitParser {
      onRead: function(line) {
        var s = String(line || "").trim()
        if (s && s.indexOf("SDL Info") === -1 && s.indexOf("Qt Info") === -1) {
          pairProc.lastErrorLine = Model.truncateText(s, 140)
        }
      }
    }
    onExited: function(code) {
      if (pairProc.handledDone) return
      var wasActive = root.pairingActive
      var pairedHost = root.pairingHost
      root.pairingActive = false
      root.pairingPin = ""
      if (!wasActive) return
      if (code === 0) {
        root.pairingError = ""
        root._showToast(strings.t("toast.paired").arg(pairedHost), false)
        root.activeTab = "hosts"
        root.refreshHosts(true)
        root.discoverLanHosts()
      } else {
        root.pairingError = pairProc.lastErrorLine || strings.t("error.pairFailed")
      }
    }
  }

  // ==================== BAR WIDGET ====================
  WidgetButton {
    id: button
    bar: root.bar
    text: ""
    labelVisible: false
    hasVisualContent: true
    fixedWidth: root.vertical ? -1 : Math.ceil(barContent.implicitWidth + (root.showStreamPill ? Style.spaceReal(12) : Style.spaceReal(9)))
    fixedHeight: root.vertical ? Math.ceil(barContent.implicitHeight + Style.spaceReal(7)) : -1
    tooltipText: Model.buildBarTooltip(root.effectiveActive, root.effectiveHosts, {
      title: strings.t("plugin.name"),
      streaming: strings.t("tooltip.streaming"),
      hostsOnline: strings.t("tooltip.hostsOnline"),
      hostsPaired: strings.t("tooltip.hostsPaired"),
      noHosts: strings.t("tooltip.noHosts"),
      hint: strings.t("tooltip.hint")
    })

    onPressed: function(mouseButton) {
      if (mouseButton === Qt.MiddleButton) {
        root.openMoonlightGui()
      } else if (mouseButton === Qt.RightButton) {
        if (root.popupOpen && root.activeTab === "settings") {
          root.close()
        } else {
          root.activeTab = "settings"
          root.popupOpen = true
        }
      } else {
        if (root.popupOpen) root.close()
        else root.popupOpen = true
      }
    }

    // Compact icon-only indicator (default) or detailed host pill while streaming
    Item {
      id: barContent
      anchors.centerIn: parent
      implicitWidth: root.showStreamPill ? streamPill.implicitWidth : barIcon.width
      implicitHeight: root.showStreamPill ? streamPill.implicitHeight : barIcon.height

      MoonlightIcon {
        id: barIcon
        visible: !root.showStreamPill
        anchors.centerIn: parent
        width: Math.max(15, Math.round(Style.font.body + 2))
        height: width
        iconColor: root.isStreaming
          ? Commons.Color.accent
          : (root.bar ? root.bar.barForeground : Commons.Color.foreground)
      }

      Rectangle {
        id: streamPill
        visible: root.showStreamPill
        anchors.centerIn: parent
        radius: Math.min(Style.cornerRadius > 0 ? Style.cornerRadius : Style.space(4), Style.space(6))
        color: Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.20)
        border.width: Style.spacing.hairline
        border.color: Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.65)
        implicitWidth: pillRow.implicitWidth + Style.space(10)
        implicitHeight: Style.space(20)

        Row {
          id: pillRow
          anchors.centerIn: parent
          spacing: Style.space(4)

          Rectangle {
            width: Style.space(6)
            height: Style.space(6)
            radius: width / 2
            color: Commons.Color.accent
            anchors.verticalCenter: parent.verticalCenter
          }

          MoonlightIcon {
            width: Math.max(13, Math.round(Style.font.bodySmall + 2))
            height: width
            iconColor: Commons.Color.accent
            anchors.verticalCenter: parent.verticalCenter
          }

          PlainText {
            text: Model.truncateText(
              (root.effectiveActive && (root.effectiveActive.hostName || root.effectiveActive.host)) || "Stream",
              16
            )
            color: root.bar ? root.bar.barForeground : Commons.Color.foreground
            font.family: root.bar ? root.bar.fontFamily : Style.font.family
            font.pixelSize: Math.max(10, Math.round(Style.font.bodySmall))
            font.bold: true
            anchors.verticalCenter: parent.verticalCenter
          }
        }
      }
    }
  }

  // ==================== 3-TAB POPUP DASHBOARD ====================
  PopupCard {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    contentWidth: popup.fittedContentWidth(Style.space(516))
    contentHeight: popup.fittedContentHeight(panel.implicitHeight)

    MoonPanelContent {
      id: panel
      width: parent.width
      open: root.popupOpen
      strings: strings
      activeTab: root.activeTab
      barDisplayMode: root.barDisplayMode
      moonlightInstalled: root.effectiveInstalled
      hosts: root.effectiveHosts
      discoveredHosts: root.effectiveDiscovered
      avahiAvailable: root.avahiAvailable
      displayInfo: root.effectiveDisplay
      activeSession: root.effectiveActive
      activeProfile: root.activeProfile
      effectiveSettings: root.effectiveSettings
      favoritesMap: root.favoritesMap
      lastHostUuid: root.lastHostUuid
      lastAppName: root.lastAppName
      probingHosts: root.probingHosts
      discovering: root.discovering
      refreshingAppsUuid: root.refreshingAppsUuid
      wakingHostUuid: root.wakingHostUuid
      pairingActive: root.pairingActive
      pairingHost: root.pairingHost
      pairingPin: root.pairingPin
      pairingError: root.pairingError
      toastText: root.toastText
      toastIsError: root.toastIsError

      onTabSelected: function(tab) { root.activeTab = tab }
      onCloseRequested: root.close()
      onRefreshRequested: {
        if (root.activeTab === "pair") root.discoverLanHosts()
        else root.refreshHosts(true)
      }
      onOpenGuiRequested: root.openMoonlightGui()
      onOpenSunshineRequested: function(rawHost, httpPort, pinPage) { root.openSunshineWebUi(rawHost, httpPort, pinPage) }
      onProfileSelected: function(pid) { root.selectProfile(pid) }
      onBarDisplayChanged: function(mode) { root.setBarDisplay(mode) }
      onOptionChanged: function(k, v) { root.updateStreamOption(k, v) }
      onStreamRequested: function(hostObj, appName) { root.launchStream(hostObj, appName) }
      onFavoriteToggled: function(hostUuid, appName) { root.toggleFavoriteApp(hostUuid, appName) }
      onRefreshAppsRequested: function(hostUuid) { root.refreshHostApps(hostUuid) }
      onWakeRequested: function(hostUuid, hostName) { root.wakeHost(hostUuid, hostName) }
      onQuitAppRequested: function(hostUuid, hostName) { root.quitHostApp(hostUuid, hostName) }
      onDisconnectRequested: root.disconnectStream()
      onCopyPinRequested: function(pin) { root.copyPairingPin(pin) }
      onDiscoverRequested: root.discoverLanHosts()
      onPairRequested: function(rawHost) { root.startPairing(rawHost) }
      onCancelPairRequested: root.cancelPairing()
    }
  }
}
