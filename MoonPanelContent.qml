import QtQuick
import QtQuick.Layouts
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "MoonModel.js" as Model

// 3-tab MoonLens dashboard content (hosted inside PopupCard in BarWidget.qml):
//   1. Hosts    — paired Sunshine/Apollo PCs, live latency, Wake-on-LAN, pinned apps, 2-click Quit
//   2. Settings — 1-click stream profiles + Video/Audio/Input overrides (Moonlight CLI flags)
//   3. Pair     — manual host/IP entry, live stdout 4-digit PIN display, and LAN mDNS discovery
Item {
  id: popup

  required property var strings
  property bool open: false
  property string activeTab: "hosts"
  property string barDisplayMode: "icon"
  property bool moonlightInstalled: true
  property var hosts: []
  property var discoveredHosts: []
  property bool avahiAvailable: true
  property var displayInfo: ({ available: false, width: 1920, height: 1080, refreshHz: 60, name: "" })
  property var activeSession: ({ streaming: false, guiOpen: false, pid: 0, host: "", hostName: "", hostUuid: "", app: "" })
  property string activeProfile: "gaming"
  property var effectiveSettings: Model.profilePreset("gaming", displayInfo)
  property var favoritesMap: ({})
  property string lastHostUuid: ""
  property string lastAppName: ""
  property bool probingHosts: false
  property bool discovering: false
  property string refreshingAppsUuid: ""
  property string wakingHostUuid: ""
  property bool pairingActive: false
  property string pairingHost: ""
  property string pairingPin: ""
  property string pairingError: ""
  property string toastText: ""
  property bool toastIsError: false

  // Local transient UI state
  property string expandedHostUuid: ""
  property string confirmQuitUuid: ""
  property string confirmQuitName: ""

  signal tabSelected(string tab)
  signal closeRequested()
  signal refreshRequested()
  signal openGuiRequested()
  signal openSunshineRequested(string rawHost, int httpPort, bool pinPage)
  signal profileSelected(string pid)
  signal barDisplayChanged(string mode)
  signal optionChanged(string key, var value)
  signal streamRequested(var hostObj, string appName)
  signal favoriteToggled(string hostUuid, string appName)
  signal refreshAppsRequested(string hostUuid)
  signal wakeRequested(string hostUuid, string hostName)
  signal quitAppRequested(string hostUuid, string hostName)
  signal disconnectRequested()
  signal copyPinRequested(string pin)
  signal discoverRequested()
  signal pairRequested(string rawHost)
  signal cancelPairRequested()

  implicitWidth: Style.space(516)
  implicitHeight: mainColumn.implicitHeight

  readonly property color fg: Commons.Color.popups.text
  readonly property color muted: Commons.Color.muted
  readonly property color accent: Commons.Color.accent
  readonly property color warnCol: Commons.Color.warning
  readonly property color critCol: Commons.Color.urgent
  readonly property color cardBg: Qt.rgba(fg.r, fg.g, fg.b, 0.04)
  readonly property color cardBorder: Qt.rgba(fg.r, fg.g, fg.b, 0.11)
  readonly property color subtleBg: Qt.rgba(fg.r, fg.g, fg.b, 0.07)
  readonly property bool isStreaming: Boolean(activeSession && activeSession.streaming)
  readonly property var resumeTarget: Model.resolveResumeTarget(lastHostUuid, lastAppName, hosts)

  readonly property string effectiveExpandedUuid: {
    if (expandedHostUuid === "__none__") return ""
    var list = Model.isList(hosts) ? hosts : []
    if (expandedHostUuid) {
      for (var i = 0; i < list.length; i++) {
        if (list[i] && list[i].uuid === expandedHostUuid) return expandedHostUuid
      }
    }
    for (var j = 0; j < list.length; j++) {
      if (list[j] && list[j].online) return list[j].uuid
    }
    return list.length > 0 && list[0] ? list[0].uuid : ""
  }

  function _cardRadius() {
    var cr = Style.cornerRadius
    if (cr <= 0) return Style.space(4)
    return Math.min(cr, Style.space(8))
  }

  function _profileLabel(pid) {
    return strings.t("profile." + pid)
  }

  function _profileDesc(pid) {
    return strings.t("profile." + pid + "Desc")
  }

  function _networkBadge(kind) {
    if (kind === "vpn") return strings.t("status.vpn")
    if (kind === "wan") return strings.t("status.wan")
    return strings.t("status.lan")
  }

  function _networkGlyph(kind) {
    if (kind === "vpn") return "󰴳"
    if (kind === "wan") return "󰖩"
    return "󰌗"
  }

  function _resolutionLabel(resKey) {
    if (resKey === "match") {
      var dims = Model.resolveDimensions("match", displayInfo)
      return strings.t("settings.resMatch").arg(dims.label)
    }
    if (resKey === "4k") return "4K"
    return resKey
  }

  function _armQuitConfirm(uuid, name) {
    confirmQuitUuid = String(uuid || "")
    confirmQuitName = String(name || "")
  }

  function _clearQuitConfirm() {
    confirmQuitUuid = ""
    confirmQuitName = ""
  }

  function _toggleHostExpand(uuid) {
    if (effectiveExpandedUuid === uuid) expandedHostUuid = "__none__"
    else expandedHostUuid = uuid
  }

  onOpenChanged: {
    _clearQuitConfirm()
    if (open) {
      expandedHostUuid = ""
      keySink.forceActiveFocus()
    }
  }

  onActiveTabChanged: {
    _clearQuitConfirm()
    if (open && activeTab !== "pair" && hostInput.activeFocus) {
      keySink.forceActiveFocus()
    }
  }

  Item {
    id: keySink
    width: parent.width
    height: mainColumn.implicitHeight
    focus: popup.open

    Keys.onPressed: function(event) {
      if (hostInput.activeFocus && event.key !== Qt.Key_Escape) return
      if (event.key === Qt.Key_Escape) {
        if (hostInput.activeFocus) {
          keySink.forceActiveFocus()
        } else if (popup.confirmQuitUuid !== "") {
          popup._clearQuitConfirm()
        } else {
          popup.closeRequested()
        }
        event.accepted = true
      } else if (event.key === Qt.Key_1) {
        popup.tabSelected("hosts")
        event.accepted = true
      } else if (event.key === Qt.Key_2) {
        popup.tabSelected("settings")
        event.accepted = true
      } else if (event.key === Qt.Key_3) {
        popup.tabSelected("pair")
        event.accepted = true
      } else if (event.key === Qt.Key_R) {
        popup.refreshRequested()
        event.accepted = true
      } else if (event.key === Qt.Key_M) {
        popup.openGuiRequested()
        event.accepted = true
      }
    }

    Column {
      id: mainColumn
      width: parent.width
      spacing: Style.space(8)

      // ===================== HEADER =====================
      RowLayout {
        width: parent.width
        spacing: Style.space(6)

        Column {
          Layout.fillWidth: true
          spacing: Style.space(1)

          Row {
            spacing: Style.space(6)
            MoonlightIcon {
              width: Style.space(18)
              height: Style.space(18)
              iconColor: popup.isStreaming ? popup.accent : popup.fg
              anchors.verticalCenter: parent.verticalCenter
            }
            PlainText {
              text: strings.t("plugin.name")
              color: popup.fg
              font.family: Style.font.family
              font.pixelSize: Style.font.subtitle
              font.bold: true
              anchors.verticalCenter: parent.verticalCenter
            }
          }

          PlainText {
            width: parent.width
            elide: Text.ElideRight
            color: popup.isStreaming ? popup.accent : popup.muted
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            text: {
              if (popup.isStreaming) {
                var h = popup.activeSession.hostName || popup.activeSession.host || ""
                var a = popup.activeSession.app ? (" — " + popup.activeSession.app) : ""
                return strings.t("header.streaming").arg(h + a)
              }
              return popup._profileLabel(popup.activeProfile) + " · " + Model.formatProfileSummary(popup.effectiveSettings, popup.displayInfo)
            }
          }
        }

        // Segmented 3-tab switcher
        Rectangle {
          radius: popup._cardRadius()
          color: popup.cardBg
          border.width: Style.spacing.hairline
          border.color: popup.cardBorder
          implicitWidth: tabRow.implicitWidth + Style.space(4)
          implicitHeight: Style.space(26)
          Layout.alignment: Qt.AlignVCenter

          Row {
            id: tabRow
            anchors.centerIn: parent
            spacing: Style.space(2)

            Repeater {
              model: [
                { id: "hosts",    glyph: "󰒍", label: strings.t("tab.hosts") },
                { id: "settings", glyph: "󰘮", label: strings.t("tab.settings") },
                { id: "pair",     glyph: "󰐷", label: strings.t("tab.pair") }
              ]
              delegate: Rectangle {
                id: tabBtn
                required property var modelData
                readonly property bool isCurrent: popup.activeTab === modelData.id
                radius: Math.max(1, popup._cardRadius() - 2)
                implicitWidth: tabBtnRow.implicitWidth + Style.space(10)
                implicitHeight: Style.space(22)
                color: isCurrent
                  ? Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.22)
                  : (tabHover.hovered ? Qt.rgba(popup.fg.r, popup.fg.g, popup.fg.b, 0.08) : "transparent")
                border.width: isCurrent ? Style.spacing.hairline : 0
                border.color: Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.55)

                Behavior on color { ColorAnimation { duration: Style.duration(110) } }

                Row {
                  id: tabBtnRow
                  anchors.centerIn: parent
                  spacing: Style.space(4)
                  PlainText {
                    text: tabBtn.modelData.glyph
                    color: tabBtn.isCurrent ? popup.accent : popup.muted
                    font.family: Style.font.family
                    font.pixelSize: Style.font.caption
                    anchors.verticalCenter: parent.verticalCenter
                  }
                  PlainText {
                    text: tabBtn.modelData.label
                    color: tabBtn.isCurrent ? popup.fg : popup.muted
                    font.family: Style.font.family
                    font.pixelSize: Style.font.caption
                    font.bold: tabBtn.isCurrent
                    anchors.verticalCenter: parent.verticalCenter
                  }
                }

                HoverHandler {
                  id: tabHover
                  acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad | PointerDevice.Stylus
                }
                MouseArea {
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  onClicked: popup.tabSelected(tabBtn.modelData.id)
                }
              }
            }
          }
        }

        Button {
          iconText: "󰑐"
          iconSize: Style.font.bodySmall
          tooltipText: Model.neutralizeMarkup(strings.t("action.refresh"), 64)
          horizontalPadding: Style.space(5)
          verticalPadding: Style.space(4)
          foreground: popup.probingHosts || popup.discovering ? popup.accent : popup.muted
          Layout.alignment: Qt.AlignVCenter
          onClicked: popup.refreshRequested()
        }

        Button {
          iconText: "󰏌"
          iconSize: Style.font.bodySmall
          tooltipText: Model.neutralizeMarkup(strings.t("action.openGui"), 64)
          horizontalPadding: Style.space(5)
          verticalPadding: Style.space(4)
          foreground: popup.muted
          Layout.alignment: Qt.AlignVCenter
          onClicked: popup.openGuiRequested()
        }
      }

      // ===================== MISSING MOONLIGHT BANNER =====================
      Rectangle {
        visible: !popup.moonlightInstalled
        width: parent.width
        radius: popup._cardRadius()
        color: Qt.rgba(popup.warnCol.r, popup.warnCol.g, popup.warnCol.b, 0.14)
        border.width: Style.spacing.hairline
        border.color: Qt.rgba(popup.warnCol.r, popup.warnCol.g, popup.warnCol.b, 0.50)
        implicitHeight: missingRow.implicitHeight + Style.space(12)

        RowLayout {
          id: missingRow
          anchors.fill: parent
          anchors.margins: Style.space(8)
          spacing: Style.space(8)

          PlainText {
            text: "󰀪"
            color: popup.warnCol
            font.family: Style.font.family
            font.pixelSize: Style.font.body
            Layout.alignment: Qt.AlignVCenter
          }
          PlainText {
            Layout.fillWidth: true
            wrapMode: Text.WordWrap
            text: strings.t("banner.missingMoonlight")
            color: popup.fg
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
          }
        }
      }

      // ===================== TAB 1: HOSTS =====================
      Column {
        visible: popup.activeTab === "hosts"
        width: parent.width
        spacing: Style.space(8)

        // Active Stream Session Banner
        Rectangle {
          visible: popup.isStreaming
          width: parent.width
          radius: popup._cardRadius()
          color: Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.15)
          border.width: Style.spacing.hairline
          border.color: Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.55)
          implicitHeight: activeRow.implicitHeight + Style.space(14)

          RowLayout {
            id: activeRow
            anchors.fill: parent
            anchors.leftMargin: Style.space(10)
            anchors.rightMargin: Style.space(8)
            anchors.topMargin: Style.space(7)
            anchors.bottomMargin: Style.space(7)
            spacing: Style.space(8)

            Rectangle {
              width: Style.space(8)
              height: Style.space(8)
              radius: width / 2
              color: popup.accent
              Layout.alignment: Qt.AlignVCenter
            }

            Column {
              Layout.fillWidth: true
              spacing: Style.space(1)

              PlainText {
                width: parent.width
                elide: Text.ElideRight
                text: strings.t("banner.activeStream").arg(popup.activeSession.hostName || popup.activeSession.host || "")
                color: popup.fg
                font.family: Style.font.family
                font.pixelSize: Style.font.bodySmall
                font.bold: true
              }

              PlainText {
                visible: Boolean(popup.activeSession.app)
                width: parent.width
                elide: Text.ElideRight
                text: popup.activeSession.app || ""
                color: popup.accent
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
              }
            }

            // Calm local Disconnect button (closes local Moonlight stream, leaves host app running)
            Rectangle {
              radius: Math.max(2, popup._cardRadius() - 2)
              color: discStreamHover.hovered ? Qt.rgba(popup.fg.r, popup.fg.g, popup.fg.b, 0.14) : popup.cardBg
              border.width: Style.spacing.hairline
              border.color: popup.cardBorder
              implicitWidth: discStreamRow.implicitWidth + Style.space(10)
              implicitHeight: Style.space(24)
              Layout.alignment: Qt.AlignVCenter

              Behavior on color { ColorAnimation { duration: Style.duration(110) } }

              Row {
                id: discStreamRow
                anchors.centerIn: parent
                spacing: Style.space(4)
                PlainText {
                  text: "󰅖"
                  color: popup.muted
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                  anchors.verticalCenter: parent.verticalCenter
                }
                PlainText {
                  text: strings.t("action.disconnect")
                  color: popup.fg
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                  anchors.verticalCenter: parent.verticalCenter
                }
              }

              HoverHandler {
                id: discStreamHover
                acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad | PointerDevice.Stylus
              }
              MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: popup.disconnectRequested()
              }
            }

            Rectangle {
              visible: Boolean(popup.activeSession.hostUuid)
              radius: Math.max(2, popup._cardRadius() - 2)
              color: quitActiveHover.hovered
                ? Qt.rgba(popup.critCol.r, popup.critCol.g, popup.critCol.b, 0.28)
                : Qt.rgba(popup.critCol.r, popup.critCol.g, popup.critCol.b, 0.16)
              border.width: Style.spacing.hairline
              border.color: Qt.rgba(popup.critCol.r, popup.critCol.g, popup.critCol.b, 0.55)
              implicitWidth: quitActiveRow.implicitWidth + Style.space(12)
              implicitHeight: Style.space(24)
              Layout.alignment: Qt.AlignVCenter

              Behavior on color { ColorAnimation { duration: Style.duration(110) } }

              Row {
                id: quitActiveRow
                anchors.centerIn: parent
                spacing: Style.space(4)
                PlainText {
                  text: "󰓛"
                  color: popup.critCol
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                  anchors.verticalCenter: parent.verticalCenter
                }
                PlainText {
                  text: strings.t("action.quit")
                  color: popup.fg
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                  font.bold: true
                  anchors.verticalCenter: parent.verticalCenter
                }
              }

              HoverHandler {
                id: quitActiveHover
                acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad | PointerDevice.Stylus
              }
              MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: popup._armQuitConfirm(
                  popup.activeSession.hostUuid,
                  popup.activeSession.hostName || popup.activeSession.host
                )
              }
            }
          }
        }

        // 1-Click Resume Last Stream Bar (shown when idle and last target is still paired)
        Rectangle {
          visible: !popup.isStreaming && popup.resumeTarget !== null
          width: parent.width
          radius: popup._cardRadius()
          color: resumeHover.hovered
            ? Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.18)
            : Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.09)
          border.width: Style.spacing.hairline
          border.color: resumeHover.hovered
            ? Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.62)
            : Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.34)
          implicitHeight: Style.space(30)

          Behavior on color { ColorAnimation { duration: Style.duration(110) } }

          RowLayout {
            anchors.fill: parent
            anchors.leftMargin: Style.space(10)
            anchors.rightMargin: Style.space(10)
            spacing: Style.space(7)

            PlainText {
              text: "󰐊"
              color: popup.accent
              font.family: Style.font.family
              font.pixelSize: Style.font.bodySmall
              Layout.alignment: Qt.AlignVCenter
            }

            PlainText {
              Layout.fillWidth: true
              elide: Text.ElideRight
              text: popup.resumeTarget
                ? strings.t("action.resumeLast").arg(popup.resumeTarget.appName).arg(popup.resumeTarget.host.name)
                : ""
              color: popup.fg
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
              Layout.alignment: Qt.AlignVCenter
            }

            PlainText {
              visible: popup.resumeTarget !== null
              text: (popup.resumeTarget && popup.resumeTarget.online && popup.resumeTarget.host.latencyMs >= 0)
                ? strings.t("status.onlineMs").arg(popup.resumeTarget.host.latencyMs)
                : (popup.resumeTarget && popup.resumeTarget.online ? strings.t("status.online") : strings.t("status.sleeping"))
              color: (popup.resumeTarget && popup.resumeTarget.online) ? popup.accent : popup.muted
              font.family: Style.font.family
              font.pixelSize: Math.max(9, Style.font.caption - 1)
              Layout.alignment: Qt.AlignVCenter
            }
          }

          HoverHandler {
            id: resumeHover
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad | PointerDevice.Stylus
          }
          MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: {
              if (popup.resumeTarget) {
                popup.streamRequested(popup.resumeTarget.host, popup.resumeTarget.appName)
              }
            }
          }
        }

        // Inline 2-click Quit Confirmation Strip
        Rectangle {
          visible: popup.confirmQuitUuid !== ""
          width: parent.width
          radius: popup._cardRadius()
          color: Qt.rgba(popup.critCol.r, popup.critCol.g, popup.critCol.b, 0.15)
          border.width: Style.spacing.hairline
          border.color: Qt.rgba(popup.critCol.r, popup.critCol.g, popup.critCol.b, 0.65)
          implicitHeight: confirmRow.implicitHeight + Style.space(12)

          RowLayout {
            id: confirmRow
            anchors.fill: parent
            anchors.leftMargin: Style.space(10)
            anchors.rightMargin: Style.space(8)
            anchors.topMargin: Style.space(6)
            anchors.bottomMargin: Style.space(6)
            spacing: Style.space(8)

            PlainText {
              text: "󰀪"
              color: popup.critCol
              font.family: Style.font.family
              font.pixelSize: Style.font.bodySmall
              Layout.alignment: Qt.AlignVCenter
            }

            PlainText {
              Layout.fillWidth: true
              elide: Text.ElideRight
              text: strings.t("action.confirmQuit").arg(popup.confirmQuitName)
              color: popup.fg
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
              Layout.alignment: Qt.AlignVCenter
            }

            Rectangle {
              radius: Math.max(2, popup._cardRadius() - 2)
              color: cancelQuitHover.hovered ? Qt.rgba(popup.fg.r, popup.fg.g, popup.fg.b, 0.12) : popup.cardBg
              border.width: Style.spacing.hairline
              border.color: popup.cardBorder
              implicitWidth: cancelQuitLbl.implicitWidth + Style.space(12)
              implicitHeight: Style.space(22)
              Layout.alignment: Qt.AlignVCenter

              PlainText {
                id: cancelQuitLbl
                anchors.centerIn: parent
                text: strings.t("action.cancel")
                color: popup.fg
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
              }
              HoverHandler {
                id: cancelQuitHover
                acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad | PointerDevice.Stylus
              }
              MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: popup._clearQuitConfirm()
              }
            }

            Rectangle {
              radius: Math.max(2, popup._cardRadius() - 2)
              color: confirmQuitHover.hovered
                ? Qt.rgba(popup.critCol.r, popup.critCol.g, popup.critCol.b, 0.88)
                : Qt.rgba(popup.critCol.r, popup.critCol.g, popup.critCol.b, 0.72)
              implicitWidth: confirmQuitLbl.implicitWidth + Style.space(12)
              implicitHeight: Style.space(22)
              Layout.alignment: Qt.AlignVCenter

              PlainText {
                id: confirmQuitLbl
                anchors.centerIn: parent
                text: strings.t("action.quit")
                color: Commons.Color.background
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
                font.bold: true
              }
              HoverHandler {
                id: confirmQuitHover
                acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad | PointerDevice.Stylus
              }
              MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                  var u = popup.confirmQuitUuid
                  var n = popup.confirmQuitName
                  popup._clearQuitConfirm()
                  popup.quitAppRequested(u, n)
                }
              }
            }
          }
        }

        // Quick Profile Switcher Strip
        Rectangle {
          width: parent.width
          radius: popup._cardRadius()
          color: popup.cardBg
          border.width: Style.spacing.hairline
          border.color: popup.cardBorder
          implicitHeight: quickProfileCol.implicitHeight + Style.space(12)

          Column {
            id: quickProfileCol
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: Style.space(6)
            spacing: Style.space(5)

            RowLayout {
              width: parent.width
              spacing: Style.space(4)

              Repeater {
                model: Model.PROFILES
                delegate: Rectangle {
                  id: qpPill
                  required property string modelData
                  readonly property bool selected: popup.activeProfile === modelData
                  Layout.fillWidth: true
                  implicitHeight: Style.space(24)
                  radius: Math.max(2, popup._cardRadius() - 2)
                  color: selected
                    ? Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.22)
                    : (qpHover.hovered ? Qt.rgba(popup.fg.r, popup.fg.g, popup.fg.b, 0.08) : "transparent")
                  border.width: Style.spacing.hairline
                  border.color: selected
                    ? Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.65)
                    : Qt.rgba(popup.fg.r, popup.fg.g, popup.fg.b, 0.08)

                  Behavior on color { ColorAnimation { duration: Style.duration(110) } }

                  PlainText {
                    anchors.centerIn: parent
                    width: parent.width - Style.space(6)
                    horizontalAlignment: Text.AlignHCenter
                    elide: Text.ElideRight
                    text: popup._profileLabel(qpPill.modelData)
                    color: qpPill.selected ? popup.fg : popup.muted
                    font.family: Style.font.family
                    font.pixelSize: Style.font.caption
                    font.bold: qpPill.selected
                  }

                  HoverHandler {
                    id: qpHover
                    acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad | PointerDevice.Stylus
                  }
                  MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: popup.profileSelected(qpPill.modelData)
                  }
                }
              }
            }
          }
        }

        // Empty State when no paired hosts exist
        Rectangle {
          visible: !Model.isList(popup.hosts) || popup.hosts.length === 0
          width: parent.width
          radius: popup._cardRadius()
          color: popup.cardBg
          border.width: Style.spacing.hairline
          border.color: popup.cardBorder
          implicitHeight: emptyCol.implicitHeight + Style.space(28)

          Column {
            id: emptyCol
            anchors.centerIn: parent
            width: parent.width - Style.space(32)
            spacing: Style.space(6)

            MoonlightIcon {
              anchors.horizontalCenter: parent.horizontalCenter
              width: Style.space(28)
              height: Style.space(28)
              iconColor: popup.muted
            }
            PlainText {
              width: parent.width
              horizontalAlignment: Text.AlignHCenter
              text: popup.probingHosts ? strings.t("status.probing") : strings.t("hosts.emptyTitle")
              color: popup.fg
              font.family: Style.font.family
              font.pixelSize: Style.font.bodySmall
              font.bold: true
            }
            PlainText {
              width: parent.width
              horizontalAlignment: Text.AlignHCenter
              wrapMode: Text.WordWrap
              text: strings.t("hosts.emptyHint")
              color: popup.muted
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
            }
            Rectangle {
              anchors.horizontalCenter: parent.horizontalCenter
              radius: Math.max(2, popup._cardRadius() - 1)
              color: emptyPairHover.hovered
                ? Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.30)
                : Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.20)
              border.width: Style.spacing.hairline
              border.color: Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.60)
              implicitWidth: emptyPairRow.implicitWidth + Style.space(18)
              implicitHeight: Style.space(26)

              Row {
                id: emptyPairRow
                anchors.centerIn: parent
                spacing: Style.space(6)
                PlainText {
                  text: "󰐷"
                  color: popup.accent
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                  anchors.verticalCenter: parent.verticalCenter
                }
                PlainText {
                  text: strings.t("action.pairNewHost")
                  color: popup.fg
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                  font.bold: true
                  anchors.verticalCenter: parent.verticalCenter
                }
              }

              HoverHandler {
                id: emptyPairHover
                acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad | PointerDevice.Stylus
              }
              MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: popup.tabSelected("pair")
              }
            }
          }
        }

        // Scrollable Paired Host Cards
        Flickable {
          visible: Model.isList(popup.hosts) && popup.hosts.length > 0
          width: parent.width
          height: Math.min(hostsCol.implicitHeight, Style.space(336))
          contentWidth: width
          contentHeight: hostsCol.implicitHeight
          clip: true
          boundsBehavior: Flickable.StopAtBounds

          Column {
            id: hostsCol
            width: parent.width
            spacing: Style.space(6)

            Repeater {
              model: popup.hosts
              delegate: Rectangle {
                id: hostCard
                required property var modelData
                readonly property bool isOnline: Boolean(modelData.online)
                readonly property bool isPaired: modelData.paired !== false
                readonly property bool isExpanded: popup.effectiveExpandedUuid === modelData.uuid
                readonly property bool isRefreshing: popup.refreshingAppsUuid === modelData.uuid
                readonly property bool isWaking: popup.wakingHostUuid === modelData.uuid
                readonly property var sortedApps: Model.sortAppsWithFavorites(modelData.apps || [], modelData.uuid, popup.favoritesMap)

                width: hostsCol.width
                radius: popup._cardRadius()
                color: isExpanded
                  ? Qt.rgba(popup.fg.r, popup.fg.g, popup.fg.b, 0.055)
                  : popup.cardBg
                border.width: Style.spacing.hairline
                border.color: isExpanded && isOnline
                  ? Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.35)
                  : popup.cardBorder
                implicitHeight: hostInner.implicitHeight + Style.space(14)

                Column {
                  id: hostInner
                  anchors.left: parent.left
                  anchors.right: parent.right
                  anchors.top: parent.top
                  anchors.margins: Style.space(7)
                  spacing: Style.space(7)

                  // Host Card Header Row (HoverHandler + non-overlapping click zones)
                  Rectangle {
                    width: parent.width
                    radius: Math.max(2, popup._cardRadius() - 2)
                    color: hostHdrHover.hovered ? Qt.rgba(popup.fg.r, popup.fg.g, popup.fg.b, 0.05) : "transparent"
                    implicitHeight: Style.space(32)

                    HoverHandler {
                      id: hostHdrHover
                      acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad | PointerDevice.Stylus
                    }

                    RowLayout {
                      anchors.fill: parent
                      anchors.leftMargin: Style.space(4)
                      anchors.rightMargin: Style.space(2)
                      spacing: Style.space(6)

                      // Left clickable expand/collapse region
                      Item {
                        Layout.fillWidth: true
                        Layout.fillHeight: true

                        RowLayout {
                          anchors.fill: parent
                          spacing: Style.space(7)

                          // Status dot
                          Rectangle {
                            width: Style.space(8)
                            height: Style.space(8)
                            radius: width / 2
                            color: hostCard.isOnline
                              ? popup.accent
                              : (hostCard.isWaking ? popup.warnCol : Qt.rgba(popup.muted.r, popup.muted.g, popup.muted.b, 0.45))
                            Layout.alignment: Qt.AlignVCenter
                          }

                          Column {
                            Layout.fillWidth: true
                            Layout.alignment: Qt.AlignVCenter
                            spacing: Style.space(1)

                            Row {
                              spacing: Style.space(6)
                              width: parent.width

                              PlainText {
                                text: hostCard.modelData.name || hostCard.modelData.hostname || "Host"
                                color: hostCard.isOnline ? popup.fg : popup.muted
                                font.family: Style.font.family
                                font.pixelSize: Style.font.bodySmall
                                font.bold: true
                                elide: Text.ElideRight
                                width: Math.min(implicitWidth, parent.width - Style.space(68))
                                anchors.verticalCenter: parent.verticalCenter
                              }

                              // Unpaired badge (discovered by Moonlight but not paired yet)
                              Rectangle {
                                visible: !hostCard.isPaired
                                radius: Style.space(3)
                                color: Qt.rgba(popup.warnCol.r, popup.warnCol.g, popup.warnCol.b, 0.16)
                                border.width: Style.spacing.hairline
                                border.color: Qt.rgba(popup.warnCol.r, popup.warnCol.g, popup.warnCol.b, 0.45)
                                implicitWidth: unpairedLbl.implicitWidth + Style.space(8)
                                implicitHeight: Style.space(15)
                                anchors.verticalCenter: parent.verticalCenter

                                PlainText {
                                  id: unpairedLbl
                                  anchors.centerIn: parent
                                  text: strings.t("status.unpaired")
                                  color: popup.warnCol
                                  font.family: Style.font.family
                                  font.pixelSize: Math.max(9, Style.font.caption - 1)
                                  font.bold: true
                                }
                              }

                              // Network badge (LAN / VPN / WAN)
                              Rectangle {
                                visible: Boolean(hostCard.modelData.primaryAddress)
                                radius: Style.space(3)
                                color: Qt.rgba(popup.fg.r, popup.fg.g, popup.fg.b, 0.07)
                                implicitWidth: netBadgeRow.implicitWidth + Style.space(8)
                                implicitHeight: Style.space(15)
                                anchors.verticalCenter: parent.verticalCenter

                                Row {
                                  id: netBadgeRow
                                  anchors.centerIn: parent
                                  spacing: Style.space(3)
                                  PlainText {
                                    text: popup._networkGlyph(hostCard.modelData.networkKind)
                                    color: popup.muted
                                    font.family: Style.font.family
                                    font.pixelSize: Math.max(9, Style.font.caption - 1)
                                    anchors.verticalCenter: parent.verticalCenter
                                  }
                                  PlainText {
                                    text: popup._networkBadge(hostCard.modelData.networkKind)
                                    color: popup.muted
                                    font.family: Style.font.family
                                    font.pixelSize: Math.max(9, Style.font.caption - 1)
                                    anchors.verticalCenter: parent.verticalCenter
                                  }
                                }
                              }
                            }

                            PlainText {
                              width: parent.width
                              elide: Text.ElideRight
                              color: hostCard.isOnline ? popup.accent : (hostCard.isWaking ? popup.warnCol : popup.muted)
                              font.family: Style.font.family
                              font.pixelSize: Math.max(9, Style.font.caption - 1)
                              text: {
                                var addr = hostCard.modelData.primaryAddress || ""
                                if (hostCard.isWaking) {
                                  return strings.t("action.waking") + (addr ? (" · " + addr) : "")
                                }
                                if (hostCard.isOnline) {
                                  var lat = hostCard.modelData.latencyMs >= 0
                                    ? strings.t("status.onlineMs").arg(hostCard.modelData.latencyMs)
                                    : strings.t("status.online")
                                  return addr ? (lat + " · " + addr) : lat
                                }
                                return addr ? (strings.t("status.sleeping") + " · " + addr) : strings.t("status.sleeping")
                              }
                            }
                          }
                        }

                        MouseArea {
                          anchors.fill: parent
                          cursorShape: Qt.PointingHandCursor
                          onClicked: popup._toggleHostExpand(hostCard.modelData.uuid)
                        }
                      }

                      // 1-Click Pair pill button (when host is unpaired)
                      Rectangle {
                        visible: !hostCard.isPaired
                        radius: Math.max(2, popup._cardRadius() - 2)
                        color: hostPairHover.hovered
                          ? Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.30)
                          : Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.18)
                        border.width: Style.spacing.hairline
                        border.color: Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.55)
                        implicitWidth: hostPairRow.implicitWidth + Style.space(12)
                        implicitHeight: Style.space(23)
                        Layout.alignment: Qt.AlignVCenter

                        Behavior on color { ColorAnimation { duration: Style.duration(110) } }

                        Row {
                          id: hostPairRow
                          anchors.centerIn: parent
                          spacing: Style.space(4)
                          PlainText {
                            text: "󰌋"
                            color: popup.accent
                            font.family: Style.font.family
                            font.pixelSize: Style.font.caption
                            anchors.verticalCenter: parent.verticalCenter
                          }
                          PlainText {
                            text: strings.t("action.pair")
                            color: popup.fg
                            font.family: Style.font.family
                            font.pixelSize: Style.font.caption
                            font.bold: true
                            anchors.verticalCenter: parent.verticalCenter
                          }
                        }

                        HoverHandler {
                          id: hostPairHover
                          acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad | PointerDevice.Stylus
                        }
                        MouseArea {
                          anchors.fill: parent
                          cursorShape: Qt.PointingHandCursor
                          onClicked: popup.pairRequested(hostCard.modelData.primaryAddress || hostCard.modelData.name)
                        }
                      }

                      // Wake-on-LAN pill button (when sleeping & MAC saved)
                      Rectangle {
                        visible: hostCard.isPaired && !hostCard.isOnline && Boolean(hostCard.modelData.hasMac)
                        radius: Math.max(2, popup._cardRadius() - 2)
                        color: hostCard.isWaking
                          ? Qt.rgba(popup.warnCol.r, popup.warnCol.g, popup.warnCol.b, 0.22)
                          : (wolHover.hovered
                            ? Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.28)
                            : Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.16))
                        border.width: Style.spacing.hairline
                        border.color: hostCard.isWaking
                          ? Qt.rgba(popup.warnCol.r, popup.warnCol.g, popup.warnCol.b, 0.55)
                          : Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.50)
                        implicitWidth: wolRow.implicitWidth + Style.space(12)
                        implicitHeight: Style.space(23)
                        Layout.alignment: Qt.AlignVCenter

                        Behavior on color { ColorAnimation { duration: Style.duration(110) } }

                        Row {
                          id: wolRow
                          anchors.centerIn: parent
                          spacing: Style.space(4)
                          PlainText {
                            text: "󱐋"
                            color: hostCard.isWaking ? popup.warnCol : popup.accent
                            font.family: Style.font.family
                            font.pixelSize: Style.font.caption
                            anchors.verticalCenter: parent.verticalCenter
                          }
                          PlainText {
                            text: hostCard.isWaking ? strings.t("action.waking") : strings.t("action.wake")
                            color: popup.fg
                            font.family: Style.font.family
                            font.pixelSize: Style.font.caption
                            font.bold: true
                            anchors.verticalCenter: parent.verticalCenter
                          }
                        }

                        HoverHandler {
                          id: wolHover
                          acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad | PointerDevice.Stylus
                        }
                        MouseArea {
                          anchors.fill: parent
                          cursorShape: hostCard.isWaking ? Qt.ArrowCursor : Qt.PointingHandCursor
                          enabled: !hostCard.isWaking
                          onClicked: popup.wakeRequested(hostCard.modelData.uuid, hostCard.modelData.name)
                        }
                      }

                      // Open Sunshine Web UI icon button (opens /pin if unpaired, / if paired)
                      Button {
                        visible: Boolean(hostCard.modelData.primaryAddress)
                        iconText: "󰖨"
                        iconSize: Style.font.caption
                        tooltipText: Model.neutralizeMarkup(
                          (hostCard.isPaired ? strings.t("action.openSunshine") : strings.t("action.openSunshinePin"))
                            + " (" + Model.buildSunshineUrl(hostCard.modelData.primaryAddress, hostCard.modelData.port || 47989, !hostCard.isPaired) + ")",
                          120
                        )
                        horizontalPadding: Style.space(5)
                        verticalPadding: Style.space(3)
                        foreground: popup.muted
                        Layout.alignment: Qt.AlignVCenter
                        onClicked: popup.openSunshineRequested(
                          hostCard.modelData.primaryAddress,
                          hostCard.modelData.port || 47989,
                          !hostCard.isPaired
                        )
                      }

                      // Refresh Apps icon button (when paired & online)
                      Button {
                        visible: hostCard.isPaired && hostCard.isOnline
                        iconText: "󰑐"
                        iconSize: Style.font.caption
                        tooltipText: Model.neutralizeMarkup(strings.t("action.refreshApps"), 64)
                        horizontalPadding: Style.space(5)
                        verticalPadding: Style.space(3)
                        foreground: hostCard.isRefreshing ? popup.accent : popup.muted
                        Layout.alignment: Qt.AlignVCenter
                        onClicked: popup.refreshAppsRequested(hostCard.modelData.uuid)
                      }

                      // Quit Host App icon button (when paired & online -> arms 2-click confirm)
                      Button {
                        visible: hostCard.isPaired && hostCard.isOnline
                        iconText: "󰓛"
                        iconSize: Style.font.caption
                        tooltipText: Model.neutralizeMarkup(
                          strings.t("action.quitTooltip").arg(hostCard.modelData.name || ""),
                          80
                        )
                        horizontalPadding: Style.space(5)
                        verticalPadding: Style.space(3)
                        foreground: popup.confirmQuitUuid === hostCard.modelData.uuid ? popup.critCol : popup.muted
                        Layout.alignment: Qt.AlignVCenter
                        onClicked: popup._armQuitConfirm(hostCard.modelData.uuid, hostCard.modelData.name)
                      }

                      // Expand/Collapse chevron
                      PlainText {
                        text: hostCard.isExpanded ? "󰅀" : "󰅂"
                        color: popup.muted
                        font.family: Style.font.family
                        font.pixelSize: Style.font.bodySmall
                        Layout.alignment: Qt.AlignVCenter
                        Layout.rightMargin: Style.space(2)

                        MouseArea {
                          anchors.fill: parent
                          anchors.margins: -Style.space(4)
                          cursorShape: Qt.PointingHandCursor
                          onClicked: popup._toggleHostExpand(hostCard.modelData.uuid)
                        }
                      }
                    }
                  }

                  // Expanded Apps Area
                  Column {
                    visible: hostCard.isExpanded
                    width: parent.width
                    spacing: Style.space(6)

                    // Subtle divider
                    Rectangle {
                      width: parent.width
                      height: Style.spacing.hairline
                      color: popup.cardBorder
                    }

                    // Unpaired host prompt
                    RowLayout {
                      visible: !hostCard.isPaired
                      width: parent.width
                      spacing: Style.space(8)

                      PlainText {
                        Layout.fillWidth: true
                        wrapMode: Text.WordWrap
                        text: strings.t("hosts.unpairedHint")
                        color: popup.muted
                        font.family: Style.font.family
                        font.pixelSize: Style.font.caption
                      }

                      Rectangle {
                        radius: Math.max(2, popup._cardRadius() - 2)
                        color: expPairHover.hovered
                          ? Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.28)
                          : Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.16)
                        border.width: Style.spacing.hairline
                        border.color: Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.50)
                        implicitWidth: expPairLbl.implicitWidth + Style.space(14)
                        implicitHeight: Style.space(23)

                        PlainText {
                          id: expPairLbl
                          anchors.centerIn: parent
                          text: strings.t("action.pair")
                          color: popup.fg
                          font.family: Style.font.family
                          font.pixelSize: Style.font.caption
                          font.bold: true
                        }
                        HoverHandler {
                          id: expPairHover
                          acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad | PointerDevice.Stylus
                        }
                        MouseArea {
                          anchors.fill: parent
                          cursorShape: Qt.PointingHandCursor
                          onClicked: popup.pairRequested(hostCard.modelData.primaryAddress || hostCard.modelData.name)
                        }
                      }

                      Rectangle {
                        visible: Boolean(hostCard.modelData.primaryAddress)
                        radius: Math.max(2, popup._cardRadius() - 2)
                        color: expSunHover.hovered ? Qt.rgba(popup.fg.r, popup.fg.g, popup.fg.b, 0.12) : popup.cardBg
                        border.width: Style.spacing.hairline
                        border.color: popup.cardBorder
                        implicitWidth: expSunRow.implicitWidth + Style.space(12)
                        implicitHeight: Style.space(23)

                        Row {
                          id: expSunRow
                          anchors.centerIn: parent
                          spacing: Style.space(4)
                          PlainText {
                            text: "󰖨"
                            color: popup.accent
                            font.family: Style.font.family
                            font.pixelSize: Style.font.caption
                            anchors.verticalCenter: parent.verticalCenter
                          }
                          PlainText {
                            text: strings.t("action.sunshinePinShort")
                            color: popup.fg
                            font.family: Style.font.family
                            font.pixelSize: Style.font.caption
                            anchors.verticalCenter: parent.verticalCenter
                          }
                        }
                        HoverHandler {
                          id: expSunHover
                          acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad | PointerDevice.Stylus
                        }
                        MouseArea {
                          anchors.fill: parent
                          cursorShape: Qt.PointingHandCursor
                          onClicked: popup.openSunshineRequested(
                            hostCard.modelData.primaryAddress,
                            hostCard.modelData.port || 47989,
                            true
                          )
                        }
                      }
                    }

                    // Offline / Sleeping hint
                    PlainText {
                      visible: hostCard.isPaired && !hostCard.isOnline && hostCard.sortedApps.length === 0
                      width: parent.width
                      wrapMode: Text.WordWrap
                      text: hostCard.modelData.hasMac ? strings.t("hosts.sleepingHint") : strings.t("hosts.offlineHint")
                      color: popup.muted
                      font.family: Style.font.family
                      font.pixelSize: Style.font.caption
                    }

                    // Empty apps cache row (when paired & online)
                    RowLayout {
                      visible: hostCard.isPaired && hostCard.isOnline && hostCard.sortedApps.length === 0
                      width: parent.width
                      spacing: Style.space(8)

                      PlainText {
                        Layout.fillWidth: true
                        text: strings.t("hosts.noApps")
                        color: popup.muted
                        font.family: Style.font.family
                        font.pixelSize: Style.font.caption
                      }

                      Rectangle {
                        radius: Math.max(2, popup._cardRadius() - 2)
                        color: fetchHover.hovered
                          ? Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.28)
                          : Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.16)
                        border.width: Style.spacing.hairline
                        border.color: Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.50)
                        implicitWidth: fetchLbl.implicitWidth + Style.space(14)
                        implicitHeight: Style.space(23)

                        PlainText {
                          id: fetchLbl
                          anchors.centerIn: parent
                          text: strings.t("action.fetchApps")
                          color: popup.fg
                          font.family: Style.font.family
                          font.pixelSize: Style.font.caption
                          font.bold: true
                        }
                        HoverHandler {
                          id: fetchHover
                          acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad | PointerDevice.Stylus
                        }
                        MouseArea {
                          anchors.fill: parent
                          cursorShape: Qt.PointingHandCursor
                          onClicked: popup.refreshAppsRequested(hostCard.modelData.uuid)
                        }
                      }
                    }

                    // 2-column App Tiles Grid
                    GridLayout {
                      visible: hostCard.sortedApps.length > 0
                      width: parent.width
                      columns: 2
                      columnSpacing: Style.space(6)
                      rowSpacing: Style.space(6)

                      Repeater {
                        model: hostCard.sortedApps
                        delegate: Rectangle {
                          id: appTile
                          required property var modelData
                          Layout.fillWidth: true
                          Layout.preferredWidth: 1
                          implicitHeight: Style.space(32)
                          radius: Math.max(2, popup._cardRadius() - 2)
                          opacity: hostCard.isOnline ? 1.0 : 0.62
                          color: appTileHover.hovered
                            ? Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.18)
                            : Qt.rgba(popup.fg.r, popup.fg.g, popup.fg.b, 0.045)
                          border.width: Style.spacing.hairline
                          border.color: appTileHover.hovered
                            ? Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.58)
                            : (modelData.favorite
                              ? Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.28)
                              : popup.cardBorder)

                          Behavior on color { ColorAnimation { duration: Style.duration(100) } }

                          HoverHandler {
                            id: appTileHover
                            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad | PointerDevice.Stylus
                          }

                          RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: Style.space(8)
                            anchors.rightMargin: Style.space(4)
                            spacing: Style.space(5)

                            // Launch click region (does not overlap star button)
                            Item {
                              Layout.fillWidth: true
                              Layout.fillHeight: true

                              RowLayout {
                                anchors.fill: parent
                                spacing: Style.space(6)

                                PlainText {
                                  text: appTileHover.hovered ? "󰐊" : Model.appGlyph(appTile.modelData.name)
                                  color: appTileHover.hovered || appTile.modelData.favorite ? popup.accent : popup.muted
                                  font.family: Style.font.family
                                  font.pixelSize: Style.font.bodySmall
                                  Layout.alignment: Qt.AlignVCenter
                                }

                                PlainText {
                                  Layout.fillWidth: true
                                  elide: Text.ElideRight
                                  text: appTile.modelData.name
                                  color: popup.fg
                                  font.family: Style.font.family
                                  font.pixelSize: Style.font.caption
                                  font.bold: appTile.modelData.favorite || appTileHover.hovered
                                  Layout.alignment: Qt.AlignVCenter
                                }

                                Rectangle {
                                  visible: Boolean(appTile.modelData.hdr)
                                  radius: Style.space(2)
                                  color: Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.18)
                                  implicitWidth: hdrBadgeLbl.implicitWidth + Style.space(6)
                                  implicitHeight: Style.space(14)
                                  Layout.alignment: Qt.AlignVCenter

                                  PlainText {
                                    id: hdrBadgeLbl
                                    anchors.centerIn: parent
                                    text: "HDR"
                                    color: popup.accent
                                    font.family: Style.font.family
                                    font.pixelSize: Math.max(8, Style.font.caption - 2)
                                    font.bold: true
                                  }
                                }
                              }

                              MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: popup.streamRequested(hostCard.modelData, appTile.modelData.name)
                              }
                            }

                            // Favorite star button (fixed width slot -> zero layout shift/flicker)
                            Item {
                              Layout.preferredWidth: Style.space(22)
                              Layout.preferredHeight: Style.space(22)
                              Layout.alignment: Qt.AlignVCenter

                              PlainText {
                                anchors.centerIn: parent
                                text: appTile.modelData.favorite ? "󰓎" : "󰓒"
                                opacity: appTile.modelData.favorite || appTileHover.hovered || starHover.hovered ? 1.0 : 0.35
                                color: appTile.modelData.favorite ? popup.warnCol : (starHover.hovered ? popup.fg : popup.muted)
                                font.family: Style.font.family
                                font.pixelSize: Style.font.caption
                              }

                              HoverHandler {
                                id: starHover
                                acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad | PointerDevice.Stylus
                              }
                              MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: popup.favoriteToggled(hostCard.modelData.uuid, appTile.modelData.name)
                              }
                            }
                          }
                        }
                      }
                    }
                  }
                }
              }
            }
          }
        }
      }

      // ===================== TAB 2: SETTINGS =====================
      Flickable {
        visible: popup.activeTab === "settings"
        width: parent.width
        height: Math.min(settingsCol.implicitHeight, Style.space(410))
        contentWidth: width
        contentHeight: settingsCol.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds

        Column {
          id: settingsCol
          width: parent.width
          spacing: Style.space(8)

          // Profile Selector Cards (2x2 grid)
          Rectangle {
            width: parent.width
            radius: popup._cardRadius()
            color: popup.cardBg
            border.width: Style.spacing.hairline
            border.color: popup.cardBorder
            implicitHeight: profCardCol.implicitHeight + Style.space(14)

            Column {
              id: profCardCol
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.top: parent.top
              anchors.margins: Style.space(7)
              spacing: Style.space(6)

              PlainText {
                text: strings.t("settings.profiles")
                color: popup.muted
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
                font.bold: true
              }

              GridLayout {
                width: parent.width
                columns: 4
                columnSpacing: Style.space(5)
                rowSpacing: Style.space(5)

                Repeater {
                  model: Model.PROFILES
                  delegate: Rectangle {
                    id: profCard
                    required property string modelData
                    readonly property bool selected: popup.activeProfile === modelData
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    implicitHeight: profLblCol.implicitHeight + Style.space(10)
                    radius: Math.max(2, popup._cardRadius() - 2)
                    color: selected
                      ? Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.20)
                      : (profHover.hovered ? Qt.rgba(popup.fg.r, popup.fg.g, popup.fg.b, 0.08) : Qt.rgba(popup.fg.r, popup.fg.g, popup.fg.b, 0.03))
                    border.width: Style.spacing.hairline
                    border.color: selected
                      ? Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.65)
                      : popup.cardBorder

                    Behavior on color { ColorAnimation { duration: Style.duration(110) } }

                    Column {
                      id: profLblCol
                      anchors.left: parent.left
                      anchors.right: parent.right
                      anchors.verticalCenter: parent.verticalCenter
                      anchors.margins: Style.space(5)
                      spacing: Style.space(1)

                      PlainText {
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        elide: Text.ElideRight
                        text: popup._profileLabel(profCard.modelData)
                        color: profCard.selected ? popup.fg : popup.muted
                        font.family: Style.font.family
                        font.pixelSize: Style.font.caption
                        font.bold: profCard.selected
                      }
                      PlainText {
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        elide: Text.ElideRight
                        text: popup._profileDesc(profCard.modelData)
                        color: profCard.selected ? popup.accent : popup.muted
                        font.family: Style.font.family
                        font.pixelSize: Math.max(8, Style.font.caption - 2)
                      }
                    }

                    HoverHandler {
                      id: profHover
                      acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad | PointerDevice.Stylus
                    }
                    MouseArea {
                      anchors.fill: parent
                      cursorShape: Qt.PointingHandCursor
                      onClicked: popup.profileSelected(profCard.modelData)
                    }
                  }
                }
              }
            }
          }

          // Video & Stream Card
          Rectangle {
            width: parent.width
            radius: popup._cardRadius()
            color: popup.cardBg
            border.width: Style.spacing.hairline
            border.color: popup.cardBorder
            implicitHeight: videoCol.implicitHeight + Style.space(14)

            Column {
              id: videoCol
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.top: parent.top
              anchors.margins: Style.space(7)
              spacing: Style.space(6)

              PlainText {
                text: strings.t("settings.video")
                color: popup.muted
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
                font.bold: true
              }

              // Resolution
              RowLayout {
                width: parent.width
                spacing: Style.space(6)

                PlainText {
                  Layout.preferredWidth: Style.space(68)
                  text: strings.t("settings.resolution")
                  color: popup.muted
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                }

                Flow {
                  Layout.fillWidth: true
                  spacing: Style.space(4)

                  Repeater {
                    model: Model.RESOLUTIONS
                    delegate: Rectangle {
                      id: resPill
                      required property string modelData
                      readonly property bool selected: popup.effectiveSettings.resolution === modelData
                      radius: Math.max(2, popup._cardRadius() - 3)
                      implicitWidth: resLbl.implicitWidth + Style.space(12)
                      implicitHeight: Style.space(21)
                      color: selected
                        ? Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.22)
                        : (resHover.hovered ? Qt.rgba(popup.fg.r, popup.fg.g, popup.fg.b, 0.08) : Qt.rgba(popup.fg.r, popup.fg.g, popup.fg.b, 0.04))
                      border.width: Style.spacing.hairline
                      border.color: selected ? Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.65) : popup.cardBorder

                      PlainText {
                        id: resLbl
                        anchors.centerIn: parent
                        text: popup._resolutionLabel(resPill.modelData)
                        color: resPill.selected ? popup.fg : popup.muted
                        font.family: Style.font.family
                        font.pixelSize: Style.font.caption
                        font.bold: resPill.selected
                      }
                      HoverHandler {
                        id: resHover
                        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad | PointerDevice.Stylus
                      }
                      MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: popup.optionChanged("resolution", resPill.modelData)
                      }
                    }
                  }
                }
              }

              // Frame Rate (FPS)
              RowLayout {
                width: parent.width
                spacing: Style.space(6)

                PlainText {
                  Layout.preferredWidth: Style.space(68)
                  text: strings.t("settings.fps")
                  color: popup.muted
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                }

                Row {
                  Layout.fillWidth: true
                  spacing: Style.space(4)

                  Repeater {
                    model: Model.FPS_OPTIONS
                    delegate: Rectangle {
                      id: fpsPill
                      required property int modelData
                      readonly property bool selected: Number(popup.effectiveSettings.fps) === modelData
                      radius: Math.max(2, popup._cardRadius() - 3)
                      implicitWidth: fpsLbl.implicitWidth + Style.space(12)
                      implicitHeight: Style.space(21)
                      color: selected
                        ? Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.22)
                        : (fpsHover.hovered ? Qt.rgba(popup.fg.r, popup.fg.g, popup.fg.b, 0.08) : Qt.rgba(popup.fg.r, popup.fg.g, popup.fg.b, 0.04))
                      border.width: Style.spacing.hairline
                      border.color: selected ? Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.65) : popup.cardBorder

                      PlainText {
                        id: fpsLbl
                        anchors.centerIn: parent
                        text: fpsPill.modelData + " fps"
                        color: fpsPill.selected ? popup.fg : popup.muted
                        font.family: Style.font.family
                        font.pixelSize: Style.font.caption
                        font.bold: fpsPill.selected
                      }
                      HoverHandler {
                        id: fpsHover
                        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad | PointerDevice.Stylus
                      }
                      MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: popup.optionChanged("fps", fpsPill.modelData)
                      }
                    }
                  }
                }
              }

              // Bitrate (Mbps presets + fine -/+ 5 Mbps step)
              RowLayout {
                width: parent.width
                spacing: Style.space(6)

                PlainText {
                  Layout.preferredWidth: Style.space(68)
                  text: strings.t("settings.bitrate")
                  color: popup.muted
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                }

                RowLayout {
                  Layout.fillWidth: true
                  spacing: Style.space(4)

                  Repeater {
                    model: Model.BITRATE_PRESETS
                    delegate: Rectangle {
                      id: brPill
                      required property int modelData
                      readonly property bool selected: Number(popup.effectiveSettings.bitrateMbps) === modelData
                      radius: Math.max(2, popup._cardRadius() - 3)
                      implicitWidth: brLbl.implicitWidth + Style.space(10)
                      implicitHeight: Style.space(21)
                      color: selected
                        ? Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.22)
                        : (brHover.hovered ? Qt.rgba(popup.fg.r, popup.fg.g, popup.fg.b, 0.08) : Qt.rgba(popup.fg.r, popup.fg.g, popup.fg.b, 0.04))
                      border.width: Style.spacing.hairline
                      border.color: selected ? Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.65) : popup.cardBorder

                      PlainText {
                        id: brLbl
                        anchors.centerIn: parent
                        text: String(brPill.modelData)
                        color: brPill.selected ? popup.fg : popup.muted
                        font.family: Style.font.family
                        font.pixelSize: Style.font.caption
                        font.bold: brPill.selected
                      }
                      HoverHandler {
                        id: brHover
                        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad | PointerDevice.Stylus
                      }
                      MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: popup.optionChanged("bitrateMbps", brPill.modelData)
                      }
                    }
                  }

                  Item { Layout.fillWidth: true }

                  // Fine stepper: - [XX Mbps] +
                  Rectangle {
                    radius: Math.max(2, popup._cardRadius() - 3)
                    color: brDecHover.hovered ? Qt.rgba(popup.fg.r, popup.fg.g, popup.fg.b, 0.12) : Qt.rgba(popup.fg.r, popup.fg.g, popup.fg.b, 0.05)
                    border.width: Style.spacing.hairline
                    border.color: popup.cardBorder
                    implicitWidth: Style.space(20)
                    implicitHeight: Style.space(21)

                    PlainText {
                      anchors.centerIn: parent
                      text: "−"
                      color: popup.fg
                      font.family: Style.font.family
                      font.pixelSize: Style.font.caption
                      font.bold: true
                    }
                    HoverHandler { id: brDecHover; acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad | PointerDevice.Stylus }
                    MouseArea {
                      anchors.fill: parent
                      cursorShape: Qt.PointingHandCursor
                      onClicked: popup.optionChanged("bitrateMbps", Model.clamp(Number(popup.effectiveSettings.bitrateMbps) - 5, 5, 150))
                    }
                  }

                  PlainText {
                    text: popup.effectiveSettings.bitrateMbps + " Mbps"
                    color: popup.accent
                    font.family: Style.font.family
                    font.pixelSize: Style.font.caption
                    font.bold: true
                  }

                  Rectangle {
                    radius: Math.max(2, popup._cardRadius() - 3)
                    color: brIncHover.hovered ? Qt.rgba(popup.fg.r, popup.fg.g, popup.fg.b, 0.12) : Qt.rgba(popup.fg.r, popup.fg.g, popup.fg.b, 0.05)
                    border.width: Style.spacing.hairline
                    border.color: popup.cardBorder
                    implicitWidth: Style.space(20)
                    implicitHeight: Style.space(21)

                    PlainText {
                      anchors.centerIn: parent
                      text: "+"
                      color: popup.fg
                      font.family: Style.font.family
                      font.pixelSize: Style.font.caption
                      font.bold: true
                    }
                    HoverHandler { id: brIncHover; acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad | PointerDevice.Stylus }
                    MouseArea {
                      anchors.fill: parent
                      cursorShape: Qt.PointingHandCursor
                      onClicked: popup.optionChanged("bitrateMbps", Model.clamp(Number(popup.effectiveSettings.bitrateMbps) + 5, 5, 150))
                    }
                  }
                }
              }

              // Codec & Decoder
              RowLayout {
                width: parent.width
                spacing: Style.space(6)

                PlainText {
                  Layout.preferredWidth: Style.space(68)
                  text: strings.t("settings.codec")
                  color: popup.muted
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                }

                Row {
                  spacing: Style.space(4)
                  Repeater {
                    model: Model.CODECS
                    delegate: Rectangle {
                      id: codecPill
                      required property string modelData
                      readonly property bool selected: popup.effectiveSettings.videoCodec === modelData
                      radius: Math.max(2, popup._cardRadius() - 3)
                      implicitWidth: codecLbl.implicitWidth + Style.space(10)
                      implicitHeight: Style.space(21)
                      color: selected
                        ? Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.22)
                        : (codecHover.hovered ? Qt.rgba(popup.fg.r, popup.fg.g, popup.fg.b, 0.08) : Qt.rgba(popup.fg.r, popup.fg.g, popup.fg.b, 0.04))
                      border.width: Style.spacing.hairline
                      border.color: selected ? Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.65) : popup.cardBorder

                      PlainText {
                        id: codecLbl
                        anchors.centerIn: parent
                        text: codecPill.modelData === "auto" ? strings.t("settings.decoderAuto") : codecPill.modelData
                        color: codecPill.selected ? popup.fg : popup.muted
                        font.family: Style.font.family
                        font.pixelSize: Style.font.caption
                        font.bold: codecPill.selected
                      }
                      HoverHandler { id: codecHover; acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad | PointerDevice.Stylus }
                      MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: popup.optionChanged("videoCodec", codecPill.modelData)
                      }
                    }
                  }
                }

                Item { Layout.fillWidth: true }

                PlainText {
                  text: strings.t("settings.decoder")
                  color: popup.muted
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                }

                Row {
                  spacing: Style.space(3)
                  Repeater {
                    model: [
                      { id: "auto",     label: strings.t("settings.decoderAuto") },
                      { id: "hardware", label: strings.t("settings.decoderHw") },
                      { id: "software", label: strings.t("settings.decoderSw") }
                    ]
                    delegate: Rectangle {
                      id: decPill
                      required property var modelData
                      readonly property bool selected: popup.effectiveSettings.videoDecoder === modelData.id
                      radius: Math.max(2, popup._cardRadius() - 3)
                      implicitWidth: decLbl.implicitWidth + Style.space(9)
                      implicitHeight: Style.space(21)
                      color: selected
                        ? Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.22)
                        : (decHover.hovered ? Qt.rgba(popup.fg.r, popup.fg.g, popup.fg.b, 0.08) : Qt.rgba(popup.fg.r, popup.fg.g, popup.fg.b, 0.04))
                      border.width: Style.spacing.hairline
                      border.color: selected ? Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.65) : popup.cardBorder

                      PlainText {
                        id: decLbl
                        anchors.centerIn: parent
                        text: decPill.modelData.label
                        color: decPill.selected ? popup.fg : popup.muted
                        font.family: Style.font.family
                        font.pixelSize: Style.font.caption
                        font.bold: decPill.selected
                      }
                      HoverHandler { id: decHover; acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad | PointerDevice.Stylus }
                      MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: popup.optionChanged("videoDecoder", decPill.modelData.id)
                      }
                    }
                  }
                }
              }

              // Display Mode
              RowLayout {
                width: parent.width
                spacing: Style.space(6)

                PlainText {
                  Layout.preferredWidth: Style.space(68)
                  text: strings.t("settings.displayMode")
                  color: popup.muted
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                }

                Row {
                  spacing: Style.space(4)
                  Repeater {
                    model: [
                      { id: "fullscreen", label: strings.t("settings.modeFullscreen") },
                      { id: "borderless", label: strings.t("settings.modeBorderless") },
                      { id: "windowed",   label: strings.t("settings.modeWindowed") }
                    ]
                    delegate: Rectangle {
                      id: dmPill
                      required property var modelData
                      readonly property bool selected: popup.effectiveSettings.displayMode === modelData.id
                      radius: Math.max(2, popup._cardRadius() - 3)
                      implicitWidth: dmLbl.implicitWidth + Style.space(12)
                      implicitHeight: Style.space(21)
                      color: selected
                        ? Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.22)
                        : (dmHover.hovered ? Qt.rgba(popup.fg.r, popup.fg.g, popup.fg.b, 0.08) : Qt.rgba(popup.fg.r, popup.fg.g, popup.fg.b, 0.04))
                      border.width: Style.spacing.hairline
                      border.color: selected ? Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.65) : popup.cardBorder

                      PlainText {
                        id: dmLbl
                        anchors.centerIn: parent
                        text: dmPill.modelData.label
                        color: dmPill.selected ? popup.fg : popup.muted
                        font.family: Style.font.family
                        font.pixelSize: Style.font.caption
                        font.bold: dmPill.selected
                      }
                      HoverHandler { id: dmHover; acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad | PointerDevice.Stylus }
                      MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: popup.optionChanged("displayMode", dmPill.modelData.id)
                      }
                    }
                  }
                }

                Item { Layout.fillWidth: true }
              }

              // Video feature toggle chips
              Flow {
                width: parent.width
                spacing: Style.space(5)

                Repeater {
                  model: [
                    { key: "hdr",         label: strings.t("settings.hdr") },
                    { key: "yuv444",      label: strings.t("settings.yuv444") },
                    { key: "vsync",       label: strings.t("settings.vsync") },
                    { key: "framePacing", label: strings.t("settings.framePacing") },
                    { key: "perfOverlay", label: strings.t("settings.perfOverlay") }
                  ]
                  delegate: Rectangle {
                    id: vtChip
                    required property var modelData
                    readonly property bool isOn: Boolean(popup.effectiveSettings[modelData.key])
                    radius: Math.max(2, popup._cardRadius() - 3)
                    implicitWidth: vtRow.implicitWidth + Style.space(12)
                    implicitHeight: Style.space(22)
                    color: isOn
                      ? Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.20)
                      : (vtHover.hovered ? Qt.rgba(popup.fg.r, popup.fg.g, popup.fg.b, 0.08) : Qt.rgba(popup.fg.r, popup.fg.g, popup.fg.b, 0.03))
                    border.width: Style.spacing.hairline
                    border.color: isOn ? Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.60) : popup.cardBorder

                    Row {
                      id: vtRow
                      anchors.centerIn: parent
                      spacing: Style.space(4)
                      PlainText {
                        visible: vtChip.isOn
                        text: "󰄬"
                        color: popup.accent
                        font.family: Style.font.family
                        font.pixelSize: Math.max(9, Style.font.caption - 1)
                        anchors.verticalCenter: parent.verticalCenter
                      }
                      PlainText {
                        text: vtChip.modelData.label
                        color: vtChip.isOn ? popup.fg : popup.muted
                        font.family: Style.font.family
                        font.pixelSize: Style.font.caption
                        font.bold: vtChip.isOn
                        anchors.verticalCenter: parent.verticalCenter
                      }
                    }

                    HoverHandler { id: vtHover; acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad | PointerDevice.Stylus }
                    MouseArea {
                      anchors.fill: parent
                      cursorShape: Qt.PointingHandCursor
                      onClicked: popup.optionChanged(vtChip.modelData.key, !vtChip.isOn)
                    }
                  }
                }
              }
            }
          }

          // Audio & Input Card
          Rectangle {
            width: parent.width
            radius: popup._cardRadius()
            color: popup.cardBg
            border.width: Style.spacing.hairline
            border.color: popup.cardBorder
            implicitHeight: audioCol.implicitHeight + Style.space(14)

            Column {
              id: audioCol
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.top: parent.top
              anchors.margins: Style.space(7)
              spacing: Style.space(6)

              PlainText {
                text: strings.t("settings.audioInput")
                color: popup.muted
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
                font.bold: true
              }

              // Audio Channels & Capture System Keys on one crisp row
              RowLayout {
                width: parent.width
                spacing: Style.space(6)

                PlainText {
                  text: strings.t("settings.audio")
                  color: popup.muted
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                }

                Row {
                  spacing: Style.space(3)
                  Repeater {
                    model: [
                      { id: "stereo",       label: strings.t("settings.audioStereo") },
                      { id: "5.1-surround", label: strings.t("settings.audio51") },
                      { id: "7.1-surround", label: strings.t("settings.audio71") }
                    ]
                    delegate: Rectangle {
                      id: audPill
                      required property var modelData
                      readonly property bool selected: popup.effectiveSettings.audioConfig === modelData.id
                      radius: Math.max(2, popup._cardRadius() - 3)
                      implicitWidth: audLbl.implicitWidth + Style.space(10)
                      implicitHeight: Style.space(21)
                      color: selected
                        ? Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.22)
                        : (audHover.hovered ? Qt.rgba(popup.fg.r, popup.fg.g, popup.fg.b, 0.08) : Qt.rgba(popup.fg.r, popup.fg.g, popup.fg.b, 0.04))
                      border.width: Style.spacing.hairline
                      border.color: selected ? Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.65) : popup.cardBorder

                      PlainText {
                        id: audLbl
                        anchors.centerIn: parent
                        text: audPill.modelData.label
                        color: audPill.selected ? popup.fg : popup.muted
                        font.family: Style.font.family
                        font.pixelSize: Style.font.caption
                        font.bold: audPill.selected
                      }
                      HoverHandler { id: audHover; acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad | PointerDevice.Stylus }
                      MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: popup.optionChanged("audioConfig", audPill.modelData.id)
                      }
                    }
                  }
                }

                Item { Layout.fillWidth: true }

                PlainText {
                  text: strings.t("settings.sysKeys")
                  color: popup.muted
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                }

                Row {
                  spacing: Style.space(3)
                  Repeater {
                    model: [
                      { id: "never",      label: strings.t("settings.keysNever") },
                      { id: "fullscreen", label: strings.t("settings.keysFullscreen") },
                      { id: "always",     label: strings.t("settings.keysAlways") }
                    ]
                    delegate: Rectangle {
                      id: keyPill
                      required property var modelData
                      readonly property bool selected: popup.effectiveSettings.captureSysKeys === modelData.id
                      radius: Math.max(2, popup._cardRadius() - 3)
                      implicitWidth: keyLbl.implicitWidth + Style.space(9)
                      implicitHeight: Style.space(21)
                      color: selected
                        ? Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.22)
                        : (keyHover.hovered ? Qt.rgba(popup.fg.r, popup.fg.g, popup.fg.b, 0.08) : Qt.rgba(popup.fg.r, popup.fg.g, popup.fg.b, 0.04))
                      border.width: Style.spacing.hairline
                      border.color: selected ? Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.65) : popup.cardBorder

                      PlainText {
                        id: keyLbl
                        anchors.centerIn: parent
                        text: keyPill.modelData.label
                        color: keyPill.selected ? popup.fg : popup.muted
                        font.family: Style.font.family
                        font.pixelSize: Style.font.caption
                        font.bold: keyPill.selected
                      }
                      HoverHandler { id: keyHover; acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad | PointerDevice.Stylus }
                      MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: popup.optionChanged("captureSysKeys", keyPill.modelData.id)
                      }
                    }
                  }
                }
              }

              // Audio, Input & Session toggle chips
              Flow {
                width: parent.width
                spacing: Style.space(5)

                Repeater {
                  model: [
                    { key: "audioOnHost",        label: strings.t("settings.audioOnHost") },
                    { key: "muteOnFocusLoss",    label: strings.t("settings.muteFocus") },
                    { key: "absoluteMouse",      label: strings.t("settings.absMouse") },
                    { key: "reverseScroll",      label: strings.t("settings.revScroll") },
                    { key: "quitAfter",          label: strings.t("settings.quitAfter") },
                    { key: "keepAwake",          label: strings.t("settings.keepAwake") },
                    { key: "gameOptimization",   label: strings.t("settings.gameOpts") },
                    { key: "swapGamepadButtons", label: strings.t("settings.swapGamepad") }
                  ]
                  delegate: Rectangle {
                    id: aiChip
                    required property var modelData
                    readonly property bool isOn: Boolean(popup.effectiveSettings[modelData.key])
                    radius: Math.max(2, popup._cardRadius() - 3)
                    implicitWidth: aiRow.implicitWidth + Style.space(12)
                    implicitHeight: Style.space(22)
                    color: isOn
                      ? Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.20)
                      : (aiHover.hovered ? Qt.rgba(popup.fg.r, popup.fg.g, popup.fg.b, 0.08) : Qt.rgba(popup.fg.r, popup.fg.g, popup.fg.b, 0.03))
                    border.width: Style.spacing.hairline
                    border.color: isOn ? Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.60) : popup.cardBorder

                    Row {
                      id: aiRow
                      anchors.centerIn: parent
                      spacing: Style.space(4)
                      PlainText {
                        visible: aiChip.isOn
                        text: "󰄬"
                        color: popup.accent
                        font.family: Style.font.family
                        font.pixelSize: Math.max(9, Style.font.caption - 1)
                        anchors.verticalCenter: parent.verticalCenter
                      }
                      PlainText {
                        text: aiChip.modelData.label
                        color: aiChip.isOn ? popup.fg : popup.muted
                        font.family: Style.font.family
                        font.pixelSize: Style.font.caption
                        font.bold: aiChip.isOn
                        anchors.verticalCenter: parent.verticalCenter
                      }
                    }

                    HoverHandler { id: aiHover; acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad | PointerDevice.Stylus }
                    MouseArea {
                      anchors.fill: parent
                      cursorShape: Qt.PointingHandCursor
                      onClicked: popup.optionChanged(aiChip.modelData.key, !aiChip.isOn)
                    }
                  }
                }
              }
            }
          }

          // Bar Indicator Style Card (Compact Icon vs Detailed Streaming Pill)
          Rectangle {
            width: parent.width
            radius: popup._cardRadius()
            color: popup.cardBg
            border.width: Style.spacing.hairline
            border.color: popup.cardBorder
            implicitHeight: barStyleRow.implicitHeight + Style.space(12)

            RowLayout {
              id: barStyleRow
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              anchors.leftMargin: Style.space(8)
              anchors.rightMargin: Style.space(8)
              spacing: Style.space(8)

              PlainText {
                text: strings.t("settings.barDisplay")
                color: popup.muted
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
                font.bold: true
                Layout.fillWidth: true
              }

              Row {
                spacing: Style.space(4)
                Repeater {
                  model: [
                    { id: "icon", label: strings.t("settings.barIcon") },
                    { id: "pill", label: strings.t("settings.barPill") }
                  ]
                  delegate: Rectangle {
                    id: bdPill
                    required property var modelData
                    readonly property bool selected: popup.barDisplayMode === modelData.id
                    radius: Math.max(2, popup._cardRadius() - 3)
                    implicitWidth: bdLbl.implicitWidth + Style.space(12)
                    implicitHeight: Style.space(22)
                    color: selected
                      ? Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.22)
                      : (bdHover.hovered ? Qt.rgba(popup.fg.r, popup.fg.g, popup.fg.b, 0.08) : Qt.rgba(popup.fg.r, popup.fg.g, popup.fg.b, 0.04))
                    border.width: Style.spacing.hairline
                    border.color: selected ? Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.65) : popup.cardBorder

                    PlainText {
                      id: bdLbl
                      anchors.centerIn: parent
                      text: bdPill.modelData.label
                      color: bdPill.selected ? popup.fg : popup.muted
                      font.family: Style.font.family
                      font.pixelSize: Style.font.caption
                      font.bold: bdPill.selected
                    }
                    HoverHandler { id: bdHover; acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad | PointerDevice.Stylus }
                    MouseArea {
                      anchors.fill: parent
                      cursorShape: Qt.PointingHandCursor
                      onClicked: popup.barDisplayChanged(bdPill.modelData.id)
                    }
                  }
                }
              }
            }
          }

          PlainText {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: strings.t("settings.cliNote")
            color: popup.muted
            font.family: Style.font.family
            font.pixelSize: Math.max(9, Style.font.caption - 1)
          }
        }
      }

      // ===================== TAB 3: PAIR =====================
      Column {
        visible: popup.activeTab === "pair"
        width: parent.width
        spacing: Style.space(8)

        // Manual Hostname / IP Entry Card
        Rectangle {
          width: parent.width
          radius: popup._cardRadius()
          color: popup.cardBg
          border.width: Style.spacing.hairline
          border.color: popup.cardBorder
          implicitHeight: manualCol.implicitHeight + Style.space(14)

          Column {
            id: manualCol
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: Style.space(7)
            spacing: Style.space(6)

            PlainText {
              text: strings.t("pair.manualTitle")
              color: popup.muted
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
            }

            RowLayout {
              width: parent.width
              spacing: Style.space(6)

              Rectangle {
                Layout.fillWidth: true
                implicitHeight: Style.space(28)
                radius: Math.max(2, popup._cardRadius() - 2)
                color: Qt.rgba(popup.fg.r, popup.fg.g, popup.fg.b, 0.05)
                border.width: Style.spacing.hairline
                border.color: hostInput.activeFocus
                  ? Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.80)
                  : popup.cardBorder
                clip: true

                PlainText {
                  visible: hostInput.text.length === 0
                  anchors.verticalCenter: parent.verticalCenter
                  anchors.left: parent.left
                  anchors.right: parent.right
                  anchors.leftMargin: Style.space(8)
                  anchors.rightMargin: Style.space(8)
                  elide: Text.ElideRight
                  text: strings.t("pair.placeholder")
                  color: Qt.rgba(popup.muted.r, popup.muted.g, popup.muted.b, 0.72)
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                }

                TextInput {
                  id: hostInput
                  anchors.verticalCenter: parent.verticalCenter
                  anchors.left: parent.left
                  anchors.right: parent.right
                  anchors.leftMargin: Style.space(8)
                  anchors.rightMargin: Style.space(8)
                  color: popup.fg
                  selectionColor: Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.35)
                  selectedTextColor: popup.fg
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                  selectByMouse: true
                  maximumLength: 128
                  onAccepted: {
                    if (text.trim().length > 0) popup.pairRequested(text.trim())
                  }
                }
              }

              Rectangle {
                radius: Math.max(2, popup._cardRadius() - 2)
                color: pairBtnHover.hovered
                  ? Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.32)
                  : Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.22)
                border.width: Style.spacing.hairline
                border.color: Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.65)
                implicitWidth: pairBtnRow.implicitWidth + Style.space(16)
                implicitHeight: Style.space(28)

                Row {
                  id: pairBtnRow
                  anchors.centerIn: parent
                  spacing: Style.space(5)
                  PlainText {
                    text: "󰌋"
                    color: popup.accent
                    font.family: Style.font.family
                    font.pixelSize: Style.font.caption
                    anchors.verticalCenter: parent.verticalCenter
                  }
                  PlainText {
                    text: popup.pairingActive ? strings.t("action.pairing") : strings.t("action.pair")
                    color: popup.fg
                    font.family: Style.font.family
                    font.pixelSize: Style.font.caption
                    font.bold: true
                    anchors.verticalCenter: parent.verticalCenter
                  }
                }

                HoverHandler { id: pairBtnHover; acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad | PointerDevice.Stylus }
                MouseArea {
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  onClicked: popup.pairRequested(hostInput.text.trim())
                }
              }
            }
          }
        }

        // Live 4-Digit PIN Pairing Card (streamed from `moonlight pair` stdout)
        Rectangle {
          visible: popup.pairingActive
          width: parent.width
          radius: popup._cardRadius()
          color: Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.14)
          border.width: Style.spacing.hairline
          border.color: Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.65)
          implicitHeight: pinCol.implicitHeight + Style.space(18)

          Column {
            id: pinCol
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: Style.space(9)
            spacing: Style.space(7)

            RowLayout {
              width: parent.width
              spacing: Style.space(6)

              PlainText {
                text: "󰌋"
                color: popup.accent
                font.family: Style.font.family
                font.pixelSize: Style.font.bodySmall
              }

              PlainText {
                Layout.fillWidth: true
                elide: Text.ElideRight
                text: popup.pairingPin
                  ? strings.t("pair.pinTitle").arg(popup.pairingHost)
                  : strings.t("pair.pinWaiting").arg(popup.pairingHost)
                color: popup.fg
                font.family: Style.font.family
                font.pixelSize: Style.font.bodySmall
                font.bold: true
              }

              Rectangle {
                visible: Boolean(popup.pairingHost)
                radius: Math.max(2, popup._cardRadius() - 2)
                color: pinSunHover.hovered
                  ? Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.30)
                  : Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.18)
                border.width: Style.spacing.hairline
                border.color: Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.55)
                implicitWidth: pinSunRow.implicitWidth + Style.space(12)
                implicitHeight: Style.space(22)

                Row {
                  id: pinSunRow
                  anchors.centerIn: parent
                  spacing: Style.space(4)
                  PlainText {
                    text: "󰖨"
                    color: popup.accent
                    font.family: Style.font.family
                    font.pixelSize: Style.font.caption
                    anchors.verticalCenter: parent.verticalCenter
                  }
                  PlainText {
                    text: strings.t("action.sunshinePinShort")
                    color: popup.fg
                    font.family: Style.font.family
                    font.pixelSize: Style.font.caption
                    font.bold: true
                    anchors.verticalCenter: parent.verticalCenter
                  }
                }
                HoverHandler { id: pinSunHover; acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad | PointerDevice.Stylus }
                MouseArea {
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  onClicked: popup.openSunshineRequested(popup.pairingHost, 47989, true)
                }
              }

              Rectangle {
                radius: Math.max(2, popup._cardRadius() - 2)
                color: cancelPairHover.hovered ? Qt.rgba(popup.fg.r, popup.fg.g, popup.fg.b, 0.14) : popup.cardBg
                border.width: Style.spacing.hairline
                border.color: popup.cardBorder
                implicitWidth: cancelPairLbl.implicitWidth + Style.space(12)
                implicitHeight: Style.space(22)

                PlainText {
                  id: cancelPairLbl
                  anchors.centerIn: parent
                  text: strings.t("action.cancel")
                  color: popup.fg
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                }
                HoverHandler { id: cancelPairHover; acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad | PointerDevice.Stylus }
                MouseArea {
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  onClicked: popup.cancelPairRequested()
                }
              }
            }

            // Big spaced 4-digit PIN display (click to copy via wl-copy stdin)
            Rectangle {
              visible: popup.pairingPin.length > 0
              anchors.horizontalCenter: parent.horizontalCenter
              radius: popup._cardRadius()
              color: pinBoxHover.hovered
                ? Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.22)
                : Qt.rgba(Commons.Color.background.r, Commons.Color.background.g, Commons.Color.background.b, 0.55)
              border.width: Style.spacing.hairline
              border.color: pinBoxHover.hovered
                ? popup.accent
                : Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.75)
              implicitWidth: pinBoxRow.implicitWidth + Style.space(28)
              implicitHeight: Style.space(42)

              Behavior on color { ColorAnimation { duration: Style.duration(110) } }

              Row {
                id: pinBoxRow
                anchors.centerIn: parent
                spacing: Style.space(12)

                PlainText {
                  text: popup.pairingPin.split("").join("   ")
                  color: popup.accent
                  font.family: Style.font.family
                  font.pixelSize: Math.max(20, Style.font.title + 4)
                  font.bold: true
                  anchors.verticalCenter: parent.verticalCenter
                }

                PlainText {
                  text: "󰆏"
                  color: pinBoxHover.hovered ? popup.fg : popup.muted
                  font.family: Style.font.family
                  font.pixelSize: Style.font.bodySmall
                  anchors.verticalCenter: parent.verticalCenter
                }
              }

              HoverHandler {
                id: pinBoxHover
                acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad | PointerDevice.Stylus
              }
              MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: popup.copyPinRequested(popup.pairingPin)
              }
            }

            PlainText {
              width: parent.width
              wrapMode: Text.WordWrap
              horizontalAlignment: Text.AlignHCenter
              text: popup.pairingPin
                ? strings.t("pair.pinHint").arg(popup.pairingHost)
                : strings.t("pair.pinDialogHint").arg(popup.pairingHost)
              color: popup.muted
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
            }
          }
        }

        // Pairing Error Banner
        Rectangle {
          visible: !popup.pairingActive && popup.pairingError.length > 0
          width: parent.width
          radius: popup._cardRadius()
          color: Qt.rgba(popup.critCol.r, popup.critCol.g, popup.critCol.b, 0.14)
          border.width: Style.spacing.hairline
          border.color: Qt.rgba(popup.critCol.r, popup.critCol.g, popup.critCol.b, 0.55)
          implicitHeight: pairErrRow.implicitHeight + Style.space(12)

          RowLayout {
            id: pairErrRow
            anchors.fill: parent
            anchors.margins: Style.space(8)
            spacing: Style.space(8)

            PlainText {
              text: "󰀪"
              color: popup.critCol
              font.family: Style.font.family
              font.pixelSize: Style.font.bodySmall
            }
            PlainText {
              Layout.fillWidth: true
              wrapMode: Text.WordWrap
              text: popup.pairingError
              color: popup.fg
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
            }
          }
        }

        // LAN mDNS Discovery Card
        Rectangle {
          width: parent.width
          radius: popup._cardRadius()
          color: popup.cardBg
          border.width: Style.spacing.hairline
          border.color: popup.cardBorder
          implicitHeight: discCol.implicitHeight + Style.space(14)

          Column {
            id: discCol
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: Style.space(7)
            spacing: Style.space(6)

            RowLayout {
              width: parent.width
              spacing: Style.space(6)

              PlainText {
                Layout.fillWidth: true
                text: strings.t("pair.lanTitle")
                color: popup.muted
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
                font.bold: true
              }

              Rectangle {
                visible: popup.avahiAvailable
                radius: Math.max(2, popup._cardRadius() - 2)
                color: scanHover.hovered ? Qt.rgba(popup.fg.r, popup.fg.g, popup.fg.b, 0.10) : Qt.rgba(popup.fg.r, popup.fg.g, popup.fg.b, 0.05)
                border.width: Style.spacing.hairline
                border.color: popup.cardBorder
                implicitWidth: scanRow.implicitWidth + Style.space(12)
                implicitHeight: Style.space(22)

                Row {
                  id: scanRow
                  anchors.centerIn: parent
                  spacing: Style.space(4)
                  PlainText {
                    text: "󰐷"
                    color: popup.discovering ? popup.accent : popup.muted
                    font.family: Style.font.family
                    font.pixelSize: Style.font.caption
                    anchors.verticalCenter: parent.verticalCenter
                  }
                  PlainText {
                    text: popup.discovering ? strings.t("action.scanning") : strings.t("action.scanLan")
                    color: popup.fg
                    font.family: Style.font.family
                    font.pixelSize: Style.font.caption
                    anchors.verticalCenter: parent.verticalCenter
                  }
                }

                HoverHandler { id: scanHover; acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad | PointerDevice.Stylus }
                MouseArea {
                  anchors.fill: parent
                  cursorShape: popup.discovering ? Qt.ArrowCursor : Qt.PointingHandCursor
                  enabled: !popup.discovering
                  onClicked: popup.discoverRequested()
                }
              }
            }

            PlainText {
              visible: !popup.avahiAvailable
              width: parent.width
              wrapMode: Text.WordWrap
              text: strings.t("pair.noAvahi")
              color: popup.muted
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
            }

            PlainText {
              visible: popup.avahiAvailable && (!Model.isList(popup.discoveredHosts) || popup.discoveredHosts.length === 0)
              width: parent.width
              wrapMode: Text.WordWrap
              text: popup.discovering ? strings.t("action.scanning") : strings.t("pair.lanEmpty")
              color: popup.muted
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
            }

            Repeater {
              model: popup.discoveredHosts
              delegate: Rectangle {
                id: discRow
                required property var modelData
                width: discCol.width
                implicitHeight: Style.space(34)
                radius: Math.max(2, popup._cardRadius() - 2)
                color: discHover.hovered ? Qt.rgba(popup.fg.r, popup.fg.g, popup.fg.b, 0.07) : Qt.rgba(popup.fg.r, popup.fg.g, popup.fg.b, 0.03)
                border.width: Style.spacing.hairline
                border.color: popup.cardBorder

                HoverHandler { id: discHover; acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad | PointerDevice.Stylus }

                RowLayout {
                  anchors.fill: parent
                  anchors.leftMargin: Style.space(8)
                  anchors.rightMargin: Style.space(6)
                  spacing: Style.space(8)

                  PlainText {
                    text: "󰒍"
                    color: discRow.modelData.paired ? popup.muted : popup.accent
                    font.family: Style.font.family
                    font.pixelSize: Style.font.bodySmall
                  }

                  Column {
                    Layout.fillWidth: true
                    spacing: Style.space(1)

                    PlainText {
                      width: parent.width
                      elide: Text.ElideRight
                      text: discRow.modelData.name || discRow.modelData.address
                      color: popup.fg
                      font.family: Style.font.family
                      font.pixelSize: Style.font.caption
                      font.bold: true
                    }
                    PlainText {
                      width: parent.width
                      elide: Text.ElideRight
                      text: discRow.modelData.address + (discRow.modelData.hostname ? (" · " + discRow.modelData.hostname) : "")
                      color: popup.muted
                      font.family: Style.font.family
                      font.pixelSize: Math.max(9, Style.font.caption - 1)
                    }
                  }

                  // Open Sunshine Web UI button for discovered host
                  Button {
                    visible: Boolean(discRow.modelData.address)
                    iconText: "󰖨"
                    iconSize: Style.font.caption
                    tooltipText: Model.neutralizeMarkup(
                      (discRow.modelData.paired ? strings.t("action.openSunshine") : strings.t("action.openSunshinePin"))
                        + " (" + Model.buildSunshineUrl(discRow.modelData.address, discRow.modelData.port || 47989, !discRow.modelData.paired) + ")",
                      120
                    )
                    horizontalPadding: Style.space(5)
                    verticalPadding: Style.space(3)
                    foreground: popup.muted
                    Layout.alignment: Qt.AlignVCenter
                    onClicked: popup.openSunshineRequested(
                      discRow.modelData.address,
                      discRow.modelData.port || 47989,
                      !discRow.modelData.paired
                    )
                  }

                  // Paired badge OR 1-click Pair button
                  Rectangle {
                    visible: Boolean(discRow.modelData.paired)
                    radius: Style.space(3)
                    color: Qt.rgba(popup.fg.r, popup.fg.g, popup.fg.b, 0.07)
                    implicitWidth: pairedRow.implicitWidth + Style.space(10)
                    implicitHeight: Style.space(20)

                    Row {
                      id: pairedRow
                      anchors.centerIn: parent
                      spacing: Style.space(3)
                      PlainText {
                        text: "󰄬"
                        color: popup.accent
                        font.family: Style.font.family
                        font.pixelSize: Math.max(9, Style.font.caption - 1)
                        anchors.verticalCenter: parent.verticalCenter
                      }
                      PlainText {
                        text: strings.t("status.paired")
                        color: popup.muted
                        font.family: Style.font.family
                        font.pixelSize: Math.max(9, Style.font.caption - 1)
                        anchors.verticalCenter: parent.verticalCenter
                      }
                    }
                  }

                  Rectangle {
                    visible: !discRow.modelData.paired
                    radius: Math.max(2, popup._cardRadius() - 2)
                    color: discPairHover.hovered
                      ? Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.30)
                      : Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.18)
                    border.width: Style.spacing.hairline
                    border.color: Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.55)
                    implicitWidth: discPairLbl.implicitWidth + Style.space(14)
                    implicitHeight: Style.space(22)

                    PlainText {
                      id: discPairLbl
                      anchors.centerIn: parent
                      text: strings.t("action.pair")
                      color: popup.fg
                      font.family: Style.font.family
                      font.pixelSize: Style.font.caption
                      font.bold: true
                    }
                    HoverHandler { id: discPairHover; acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad | PointerDevice.Stylus }
                    MouseArea {
                      anchors.fill: parent
                      cursorShape: Qt.PointingHandCursor
                      onClicked: {
                        hostInput.text = discRow.modelData.address
                        popup.pairRequested(discRow.modelData.address)
                      }
                    }
                  }
                }
              }
            }
          }
        }

        // Fallback Footer: Open Moonlight GUI
        RowLayout {
          width: parent.width
          spacing: Style.space(8)

          PlainText {
            Layout.fillWidth: true
            text: strings.t("pair.fallbackHint")
            color: popup.muted
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
          }

          Rectangle {
            radius: Math.max(2, popup._cardRadius() - 2)
            color: guiFootHover.hovered ? Qt.rgba(popup.fg.r, popup.fg.g, popup.fg.b, 0.10) : popup.cardBg
            border.width: Style.spacing.hairline
            border.color: popup.cardBorder
            implicitWidth: guiFootRow.implicitWidth + Style.space(14)
            implicitHeight: Style.space(24)

            Row {
              id: guiFootRow
              anchors.centerIn: parent
              spacing: Style.space(5)
              PlainText {
                text: "󰏌"
                color: popup.accent
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
                anchors.verticalCenter: parent.verticalCenter
              }
              PlainText {
                text: strings.t("action.openGui")
                color: popup.fg
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
                anchors.verticalCenter: parent.verticalCenter
              }
            }
            HoverHandler { id: guiFootHover; acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad | PointerDevice.Stylus }
            MouseArea {
              anchors.fill: parent
              cursorShape: Qt.PointingHandCursor
              onClicked: popup.openGuiRequested()
            }
          }
        }
      }

      // ===================== TRANSIENT TOAST STRIP =====================
      Rectangle {
        visible: popup.toastText.length > 0
        width: parent.width
        radius: Math.max(2, popup._cardRadius() - 1)
        color: popup.toastIsError
          ? Qt.rgba(popup.critCol.r, popup.critCol.g, popup.critCol.b, 0.16)
          : Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.16)
        border.width: Style.spacing.hairline
        border.color: popup.toastIsError
          ? Qt.rgba(popup.critCol.r, popup.critCol.g, popup.critCol.b, 0.55)
          : Qt.rgba(popup.accent.r, popup.accent.g, popup.accent.b, 0.50)
        implicitHeight: toastLbl.implicitHeight + Style.space(10)

        PlainText {
          id: toastLbl
          anchors.fill: parent
          anchors.margins: Style.space(5)
          horizontalAlignment: Text.AlignHCenter
          wrapMode: Text.WordWrap
          text: popup.toastText
          color: popup.fg
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
          font.bold: true
        }
      }
    }
  }
}
