import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// GitHub pull requests in the bar: the count of open pull requests on one
// repository, and a panel to look them over and merge them.
//
// The repository is chosen once in the panel and kept in shell.json, so it
// stays put across restarts until the user switches it. Merging goes through
// `gh pr merge` with the method picked in the panel (the default comes from
// the mergeMethod setting) and asks for a second press before it runs.
Panel {
  id: root
  moduleName: "io.github.6-nine.github-prs"
  ipcTarget: "io.github.6-nine.github-prs"
  manageIpc: false

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  // ---- Settings (kept in this widget's shell.json entry) -------------------

  readonly property string repo: Model.validRepo(setting("repo", ""))
  readonly property string defaultMethod: Model.validMethod(setting("mergeMethod", "merge"))
  readonly property bool deleteBranch: setting("deleteBranch", false) === true
  readonly property int refreshIntervalSec: Math.max(0, Number(setting("refreshIntervalSec", 180)) || 0)

  function saveSetting(key, value) {
    var entry = { id: root.moduleName }
    for (var k in root.settings) if (k !== "id") entry[k] = root.settings[k]
    entry[key] = value
    // Applied locally first so the panel changes on the click itself; the
    // shell.json write comes back through the bar as the same value.
    root.settings = entry
    if (root.bar && root.bar.shell && typeof root.bar.shell.updateEntryInline === "function")
      root.bar.shell.updateEntryInline(root.moduleName, entry)
  }

  // ---- Look ---------------------------------------------------------------

  readonly property color foreground: bar ? bar.foreground : Commons.Color.foreground
  readonly property color dim: Qt.darker(foreground, 1.45)
  readonly property color faint: Qt.alpha(foreground, 0.08)
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family

  // Status colors come from the theme's own palette, so a passing check is
  // that theme's green rather than one picked here.
  property var palette: ({})
  readonly property color green: palette.green || Commons.Color.accent
  readonly property color red: palette.red || Commons.Color.urgent
  readonly property color yellow: palette.yellow || Commons.Color.warning
  readonly property color purple: palette.magenta || Commons.Color.accent

  FileView {
    path: Commons.Color.currentThemePath + "/colors.toml"
    watchChanges: true
    onFileChanged: reload()
    onLoaded: {
      var next = {}
      var lines = String(text()).split("\n")
      for (var i = 0; i < lines.length; i++) {
        var m = lines[i].match(/^\s*(green|red|yellow|magenta)\s*=\s*"(#[0-9A-Fa-f]{6}(?:[0-9A-Fa-f]{2})?)"/)
        if (m) next[m[1]] = m[2]
      }
      root.palette = next
    }
  }

  readonly property var glyph: ({
    pull: "\u{F04C2}",
    merge: "\u{F062D}",
    branch: "\u{F062C}",
    github: "\u{F02A4}",
    refresh: "\u{F0450}",
    open: "\u{F03CC}",
    check: "\u{F012C}",
    checkCircle: "\u{F05E0}",
    closeCircle: "\u{F0159}",
    alert: "\u{F0028}",
    lock: "\u{F033E}",
    repo: "\u{F0CCF}",
    swap: "\u{F04E1}",
    search: "\u{F0349}",
    back: "\u{F004D}",
    draft: "\u{F0CB6}",
    sand: "\u{F051F}",
    circle: "\u{F0766}",
    minus: "\u{F0377}",
    reviewer: "\u{F0008}",
    file: "\u{F09EE}"
  })

  function statusOf(pr) {
    if (!pr) return { color: dim, icon: glyph.circle, label: "" }
    if (service.mergedNumber === pr.number) return { color: purple, icon: glyph.merge, label: strings.t("status.merged") }
    switch (pr.readiness) {
      case "ready":    return { color: green,  icon: glyph.checkCircle, label: strings.t("status.ready") }
      case "pending":  return { color: yellow, icon: glyph.sand,        label: strings.t("status.pending") }
      case "failing":  return { color: red,    icon: glyph.closeCircle, label: strings.t("status.failing") }
      case "conflict": return { color: red,    icon: glyph.alert,       label: strings.t("status.conflict") }
      case "changes":  return { color: red,    icon: glyph.minus,       label: strings.t("status.changes") }
      case "blocked":  return { color: yellow, icon: glyph.minus,       label: strings.t("status.blocked") }
      case "behind":   return { color: yellow, icon: glyph.branch,      label: strings.t("status.behind") }
      case "draft":    return { color: dim,    icon: glyph.draft,       label: strings.t("status.draft") }
      default:         return { color: dim,    icon: glyph.circle,      label: strings.t("status.unknown") }
    }
  }

  function checksLabel(pr) {
    var c = pr.checks
    if (c.state === "none") return strings.t("checks.none")
    return strings.t("checks.count").arg(Commons.I18n.formatNumber(c.passed)).arg(Commons.I18n.formatNumber(c.total))
  }

  function checksColor(pr) {
    var s = pr.checks.state
    return s === "passing" ? green : s === "failing" ? red : s === "pending" ? yellow : dim
  }

  function reviewLabel(pr) {
    if (pr.reviewDecision === "APPROVED") return strings.t("review.approved")
    if (pr.reviewDecision === "CHANGES_REQUESTED") return strings.t("review.changes")
    if (pr.reviewDecision === "REVIEW_REQUIRED") return strings.t("review.required")
    return strings.t("review.none")
  }

  function reviewColor(pr) {
    if (pr.reviewDecision === "APPROVED") return green
    if (pr.reviewDecision === "CHANGES_REQUESTED") return red
    if (pr.reviewDecision === "REVIEW_REQUIRED") return yellow
    return dim
  }

  function ageText(iso) {
    // Read nowTick so the labels move on while the panel stays open.
    var a = Model.age(iso, root.nowTick)
    if (!a) return ""
    if (a.unit === "now") return strings.t("age.now")
    return strings.t("age." + a.unit).arg(Commons.I18n.formatNumber(a.value))
  }

  function methodLabel(m) { return strings.t("method." + m) }

  readonly property var errorCodes: ["auth", "network", "notfound", "missing", "server", "timeout", "toolarge", "headChanged", "mergeTimeout", "unknown"]
  readonly property var hintCodes: ["auth", "network", "notfound", "missing", "server", "timeout", "toolarge"]

  function errorText(code) {
    return errorCodes.indexOf(code) >= 0 ? strings.t("error." + code) : code
  }

  function errorHint(code) {
    return hintCodes.indexOf(code) >= 0 ? strings.t("error." + code + "Hint") : ""
  }

  // ---- Panel state --------------------------------------------------------

  property string view: "prs"            // "prs" or "repos"
  property int cursorIndex: 0
  property bool cursorActive: false
  property int expandedNumber: 0
  property int armedNumber: 0             // merge pressed once, waiting for confirm
  property string armedSha: ""            // the head commit shown when it was armed
  property string chosenMethod: defaultMethod
  property double nowTick: Date.now()
  property string repoQuery: ""
  property int repoCursor: 0

  readonly property var prs: service.prs
  readonly property int openCount: prs.length
  // The list stops at one page; a full page means there are probably more.
  readonly property bool countCapped: openCount >= Model.LIST_LIMIT
  readonly property string countText: Commons.I18n.formatNumber(openCount) + (countCapped ? "+" : "")
  readonly property var filteredRepos: Model.filterRepos(service.repos, repoQuery).slice(0, 80)
  readonly property bool hasRepo: repo !== ""
  readonly property string repoShort: hasRepo ? repo.split("/")[1] : ""

  // What a merge will actually use: the chosen method if the repository
  // allows it, else the first one it does.
  readonly property string effectiveMethod: Model.effectiveMethod(chosenMethod, service.allowedMethods)

  readonly property Item panelFlick: panel.loadedContent ? panel.loadedContent.panelFlick : null
  readonly property Item prColumn: panel.loadedContent ? panel.loadedContent.prColumn : null
  readonly property Item repoColumn: panel.loadedContent ? panel.loadedContent.repoColumn : null
  readonly property Item repoFilter: panel.loadedContent ? panel.loadedContent.repoFilter : null

  function cursorPr() {
    return cursorIndex >= 0 && cursorIndex < prs.length ? prs[cursorIndex] : null
  }

  function setView(next) {
    view = next
    armedNumber = 0
    if (next === "repos") {
      repoQuery = ""
      repoCursor = 0
      if (repoFilter) repoFilter.text = ""
      service.loadRepos()
      Qt.callLater(function() { if (root.repoFilter) root.repoFilter.forceActiveFocus() })
    } else {
      Qt.callLater(function() { if (panel.loadedContent) panel.loadedContent.forceActiveFocus() })
    }
    if (panelFlick) panelFlick.contentY = 0
  }

  function chooseRepo(name) {
    var valid = Model.validRepo(name)
    if (valid === "") return
    expandedNumber = 0
    armedNumber = 0
    cursorIndex = 0
    if (valid !== repo) saveSetting("repo", valid)
    setView("prs")
  }

  function toggleExpanded(number) {
    armedNumber = 0
    if (expandedNumber === number) { expandedNumber = 0; return }
    expandedNumber = number
    chosenMethod = defaultMethod
    for (var i = 0; i < prs.length; i++) if (prs[i].number === number) { cursorIndex = i; break }
    scrollCursorIntoView()
  }

  function requestMerge(number) {
    var pr = service.findPr(number)
    if (!pr || service.mergingNumber !== 0 || !Model.canAttemptMerge(pr) || !service.canMerge) return
    if (expandedNumber !== number) { toggleExpanded(number); return }
    if (armedNumber !== number) {
      armedNumber = number
      armedSha = pr.headSha
      disarmTimer.restart()
      return
    }
    armedNumber = 0
    // The confirm press merges exactly the head that was on screen when the
    // button was armed; a branch that moved in between disarms it instead.
    if (pr.headSha !== armedSha) return
    service.merge(number, effectiveMethod, deleteBranch, armedSha)
  }

  function cycleMethod(step) {
    var list = service.allowedMethods
    if (!list.length) return
    var i = list.indexOf(effectiveMethod)
    chosenMethod = list[(i + step + list.length) % list.length]
    armedNumber = 0
  }

  function moveCursor(dx, dy) {
    if (view !== "prs") return
    if (dx !== 0 && expandedNumber !== 0) { cycleMethod(dx); return }
    if (dy === 0 || prs.length === 0) return
    cursorActive = true
    cursorIndex = Math.max(0, Math.min(prs.length - 1, cursorIndex + dy))
    armedNumber = 0
    scrollCursorIntoView()
  }

  function activateCursor() {
    var pr = cursorPr()
    if (pr) toggleExpanded(pr.number)
    else if (!hasRepo) setView("repos")
  }

  function scrollCursorIntoView() {
    var column = view === "prs" ? prColumn : repoColumn
    var index = view === "prs" ? cursorIndex : repoCursor
    if (!panelFlick || !column || index < 0 || index >= column.children.length) return
    var item = column.children[index]
    Qt.callLater(function() {
      if (!item || !root.panelFlick) return
      var f = root.panelFlick
      var margin = Style.space(8)
      var p = item.mapToItem(f.contentItem, 0, 0)
      var maxY = Math.max(0, f.contentHeight - f.height)
      if (p.y < f.contentY + margin) f.contentY = Math.max(0, p.y - margin)
      else if (p.y + item.height > f.contentY + f.height - margin)
        f.contentY = Math.min(maxY, p.y + item.height + margin - f.height)
    })
  }

  function moveRepoCursor(dy) {
    if (filteredRepos.length === 0) return
    repoCursor = Math.max(0, Math.min(filteredRepos.length - 1, repoCursor + dy))
    scrollCursorIntoView()
  }

  onRepoQueryChanged: repoCursor = 0

  onOpenedChanged: {
    if (!opened) {
      armedNumber = 0
      return
    }
    nowTick = Date.now()
    cursorActive = false
    if (!hasRepo) setView("repos")
    else setView("prs")
  }

  onPrsChanged: {
    if (cursorIndex >= prs.length) cursorIndex = Math.max(0, prs.length - 1)
    if (expandedNumber !== 0 && !service.findPr(expandedNumber)) expandedNumber = 0
    // New commits on an armed pull request: make the user look again.
    if (armedNumber !== 0) {
      var armed = service.findPr(armedNumber)
      if (!armed || armed.headSha !== armedSha) armedNumber = 0
    }
  }

  Timer {
    id: disarmTimer
    interval: 4000
    onTriggered: root.armedNumber = 0
  }

  Timer {
    interval: 30000
    running: root.opened
    repeat: true
    onTriggered: root.nowTick = Date.now()
  }

  Service {
    id: service
    repo: root.repo
    refreshIntervalSec: root.refreshIntervalSec
    panelOpen: root.opened
    onMerged: function(number, title) {
      Quickshell.execDetached(["omarchy-notification-send", "--app-name", "GitHub", "-g", root.glyph.merge,
        strings.t("notify.merged").arg(Commons.I18n.formatNumber(number)).arg(root.repoShort),
        Model.notificationText(title)])
    }
  }

  ShellIpc {
    target: root.ipcTarget
    function open(): void { root.open() }
    function close(): void { root.close() }
    function show(): void { root.open() }
    function hide(): void { root.close() }
    function toggle(): void { root.toggle() }
    function refresh(): string { service.refresh(); return "ok" }
    function count(): string { return String(root.openCount) }
    function repository(): string { return root.repo }
    function setRepository(name: string): string {
      if (Model.validRepo(name) === "") return "invalid repository: use owner/name"
      root.chooseRepo(name)
      return Model.validRepo(name)
    }
  }

  // ---- Bar button ---------------------------------------------------------

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.glyph.pull
    labelText: root.hasRepo && service.loaded && root.openCount > 0 ? root.countText : ""
    opacity: root.hasRepo && service.error === "" ? 1 : 0.6
    tooltipText: !root.hasRepo ? strings.t("tooltip.noRepo")
      : service.error !== "" ? root.repo + " · " + root.errorText(service.error)
      : root.repo + " · " + strings.tn("tooltip.count", root.openCount).arg(root.countText)
    onPressed: function(b) {
      if (b === Qt.RightButton) service.refresh()
      else if (b === Qt.MiddleButton) { if (root.hasRepo) service.openUrl("https://github.com/" + root.repo + "/pulls") }
      else root.toggle()
    }
  }

  // ---- Panel --------------------------------------------------------------

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: root.view === "repos" ? root.repoFilter : panel.loadedContent
    contentWidth: panel.fittedContentWidth(Style.space(440))
    contentHeight: panel.fittedContentHeight(panel.loadedContentHeight, Style.space(640))

    content: PanelKeyCatcher {
      id: keyCatcher
      property alias panelFlick: panelFlick
      property alias prColumn: prColumn
      property alias repoColumn: repoColumn
      property alias repoFilter: repoFilter
      implicitHeight: body.implicitHeight
      anchors.fill: parent
      blocked: root.view === "repos"

      onMoveRequested: function(dx, dy) {
        if (!root.cursorActive && dy !== 0) { root.cursorActive = true; return }
        root.moveCursor(dx, dy)
      }
      onActivateRequested: root.activateCursor()
      onCloseRequested: {
        if (root.expandedNumber !== 0) { root.expandedNumber = 0; root.armedNumber = 0 }
        else root.close()
      }
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onTextKey: function(t) {
        var pr = root.cursorPr()
        if (t === "r" || t === "R") service.refresh()
        else if (t === "s" || t === "S" || t === "/") root.setView("repos")
        else if ((t === "m" || t === "M") && pr) root.requestMerge(pr.number)
        else if ((t === "o" || t === "O") && pr) service.openUrl(pr.url)
        else if (t === "d" || t === "D") root.saveSetting("deleteBranch", !root.deleteBranch)
      }

      Column {
        id: body
        width: parent.width
        spacing: Style.space(12)

        // ---- Hero ----
        PanelHero {
          id: hero
          width: parent.width
          title: root.view === "repos" ? strings.t("repos.title") : strings.t("title")
          meta: root.view === "repos"
            ? (root.hasRepo ? strings.t("repos.current").arg(root.repo) : strings.t("repos.intro"))
            : root.repo
          detail: root.view === "prs" && service.loaded ? root.countText : ""
          foreground: root.foreground
          fontFamily: root.fontFamily
          iconComponent: Component {
            Text {
              textFormat: Text.PlainText
              text: root.glyph.github
              color: root.foreground
              font.family: root.fontFamily
              font.pixelSize: Style.font.display
            }
          }
          trailingControl: Component {
            Row {
              spacing: Style.space(4)
              PanelActionButton {
                visible: root.view === "repos" && root.hasRepo
                iconText: root.glyph.back
                tooltipText: strings.t("action.back")
                foreground: root.foreground
                fontFamily: root.fontFamily
                onClicked: root.setView("prs")
              }
              PanelActionButton {
                visible: root.view === "prs" && root.hasRepo
                iconText: root.glyph.refresh
                tooltipText: strings.t("action.refresh")
                foreground: root.foreground
                fontFamily: root.fontFamily
                opacity: service.loading ? 0.5 : 1
                onClicked: service.refresh()
              }
              PanelActionButton {
                visible: root.view === "prs"
                iconText: root.glyph.swap
                tooltipText: strings.t("action.switchRepo")
                foreground: root.foreground
                fontFamily: root.fontFamily
                onClicked: root.setView("repos")
              }
            }
          }
        }

        // Thin progress line under the hero while gh is working.
        Item {
          width: parent.width
          height: Math.max(1, Style.space(2))

          Rectangle {
            anchors.fill: parent
            color: root.faint
          }
          Rectangle {
            id: sweep
            visible: service.loading || service.reposLoading
            width: parent.width * 0.28
            height: parent.height
            radius: height / 2
            color: Commons.Color.accent
            NumberAnimation on x {
              running: sweep.visible && !Style.reduceMotion
              from: -sweep.width
              to: sweep.parent.width
              duration: 1100
              loops: Animation.Infinite
            }
          }
        }

        Flickable {
          id: panelFlick
          width: parent.width
          height: Math.min(contentHeight, Style.space(520))
          contentWidth: width
          contentHeight: root.view === "prs" ? prView.implicitHeight : repoView.implicitHeight
          clip: true
          boundsBehavior: Flickable.StopAtBounds
          flickableDirection: Flickable.VerticalFlick
          interactive: contentHeight > height
          ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

          // ---- Pull request list ----
          Column {
            id: prView
            visible: root.view === "prs"
            width: panelFlick.width
            spacing: Style.space(10)

            // Errors
            StateCard {
              visible: service.error !== "" && !(service.loaded && service.prs.length > 0)
              icon: root.glyph.alert
              iconColor: root.red
              heading: root.errorText(service.error)
              body: root.errorHint(service.error)
            }

            // Loading placeholders, only before the first answer.
            Column {
              visible: service.loading && !service.loaded && service.error === ""
              width: parent.width
              spacing: Style.space(6)
              Repeater {
                model: 3
                SkeletonRow { width: prView.width; delay: index * 120 }
              }
            }

            // Nothing open
            StateCard {
              visible: service.loaded && service.error === "" && root.openCount === 0
              icon: root.glyph.checkCircle
              iconColor: root.green
              heading: strings.t("empty.title")
              body: strings.t("empty.body").arg(root.repo)
            }

            Column {
              id: prColumn
              visible: root.openCount > 0
              width: parent.width
              spacing: Style.space(4)

              Repeater {
                model: root.prs
                PrRow {
                  required property var modelData
                  required property int index
                  width: prColumn.width
                  pr: modelData
                  rowIndex: index
                }
              }
            }
          }

          // ---- Repository picker ----
          Column {
            id: repoView
            visible: root.view === "repos"
            width: panelFlick.width
            spacing: Style.space(10)

            TextField {
              id: repoFilter
              width: parent.width
              placeholderText: strings.t("repos.search")
              foreground: root.foreground
              font.family: root.fontFamily
              onTextChanged: root.repoQuery = text
              Keys.priority: Keys.BeforeItem
              Keys.onPressed: function(event) {
                if (event.key === Qt.Key_Down || (event.key === Qt.Key_J && (event.modifiers & Qt.ControlModifier))) {
                  root.moveRepoCursor(1); event.accepted = true
                } else if (event.key === Qt.Key_Up || (event.key === Qt.Key_K && (event.modifiers & Qt.ControlModifier))) {
                  root.moveRepoCursor(-1); event.accepted = true
                } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                  var r = root.filteredRepos[root.repoCursor]
                  if (r) root.chooseRepo(r.name)
                  event.accepted = true
                } else if (event.key === Qt.Key_Escape) {
                  if (text !== "") text = ""
                  else if (root.hasRepo) root.setView("prs")
                  else root.close()
                  event.accepted = true
                } else if (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) {
                  event.accepted = true
                }
              }
            }

            StateCard {
              visible: service.reposError !== ""
              icon: root.glyph.alert
              iconColor: root.red
              heading: root.errorText(service.reposError)
              body: root.errorHint(service.reposError)
            }

            Column {
              visible: service.reposLoading && service.repos.length === 0
              width: parent.width
              spacing: Style.space(6)
              Repeater {
                model: 4
                SkeletonRow { width: repoView.width; delay: index * 120; compact: true }
              }
            }

            Text {
              visible: !service.reposLoading && service.reposError === "" && root.filteredRepos.length === 0
              width: parent.width
              topPadding: Style.space(12)
              bottomPadding: Style.space(12)
              textFormat: Text.PlainText
              text: root.repoQuery !== "" ? strings.t("repos.noMatch") : strings.t("repos.none")
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
              horizontalAlignment: Text.AlignHCenter
            }

            Column {
              id: repoColumn
              width: parent.width
              spacing: Style.space(2)

              Repeater {
                model: root.filteredRepos
                RepoRow {
                  required property var modelData
                  required property int index
                  width: repoColumn.width
                  item: modelData
                  rowIndex: index
                }
              }
            }
          }
        }

        // ---- Footer ----
        PanelSeparator { foreground: root.foreground }

        RowLayout {
          width: parent.width
          spacing: Style.space(12)

          Text {
            Layout.fillWidth: true
            textFormat: Text.PlainText
            text: root.view === "repos"
              ? (root.repoQuery !== ""
                ? strings.t("repos.filtered").arg(Commons.I18n.formatNumber(root.filteredRepos.length)).arg(Commons.I18n.formatNumber(service.repos.length))
                : strings.tn("repos.count", service.repos.length).arg(Commons.I18n.formatNumber(service.repos.length)))
              : service.lastUpdated > 0 ? strings.t("footer.updated").arg(root.ageText(new Date(service.lastUpdated).toISOString())) : ""
            color: root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            elide: Text.ElideRight
          }

          Text {
            textFormat: Text.PlainText
            text: root.view === "repos" ? strings.t("footer.reposKeys") : strings.t("footer.keys")
            color: root.dim
            opacity: 0.8
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
          }
        }
      }
    }
  }

  // =========================================================================
  // Components
  // =========================================================================

  component PlainText: Text {
    textFormat: Text.PlainText
    color: root.foreground
    font.family: root.fontFamily
    font.pixelSize: Style.font.body
  }

  // Small rounded label with a colored dot or glyph, used for check, review,
  // and mergeability state in an expanded row.
  component Chip: BorderSurface {
    id: chip
    property string icon: ""
    property string label: ""
    property color tint: root.foreground
    implicitWidth: chipRow.implicitWidth + Style.space(14)
    implicitHeight: chipRow.implicitHeight + Style.space(6)
    radius: Math.max(Style.cornerRadius, height / 2) * (Style.cornerRadius > 0 ? 1 : 0)
    color: Qt.alpha(tint, 0.12)
    borderSpec: Border.none()

    Row {
      id: chipRow
      anchors.centerIn: parent
      spacing: Style.space(5)
      PlainText {
        text: chip.icon
        color: chip.tint
        font.pixelSize: Style.font.bodySmall
        anchors.verticalCenter: parent.verticalCenter
      }
      PlainText {
        text: chip.label
        color: chip.tint
        font.pixelSize: Style.font.caption
        font.bold: true
        anchors.verticalCenter: parent.verticalCenter
      }
    }
  }

  // Centered message for empty and error states.
  component StateCard: Column {
    id: card
    property string icon: ""
    property color iconColor: root.foreground
    property string heading: ""
    property string body: ""
    width: parent ? parent.width : 0
    spacing: Style.space(6)
    topPadding: Style.space(18)
    bottomPadding: Style.space(18)

    PlainText {
      width: parent.width
      horizontalAlignment: Text.AlignHCenter
      text: card.icon
      color: card.iconColor
      font.pixelSize: Style.font.displayLarge
    }
    PlainText {
      width: parent.width
      horizontalAlignment: Text.AlignHCenter
      text: card.heading
      font.pixelSize: Style.font.subtitle
      font.bold: true
      wrapMode: Text.Wrap
    }
    PlainText {
      visible: card.body !== ""
      width: parent.width
      horizontalAlignment: Text.AlignHCenter
      text: card.body
      color: root.dim
      font.pixelSize: Style.font.bodySmall
      wrapMode: Text.Wrap
    }
  }

  // Placeholder row that breathes while the first list loads.
  component SkeletonRow: Item {
    id: skel
    property int delay: 0
    property bool compact: false
    implicitHeight: compact ? Style.space(34) : Style.space(48)
    height: implicitHeight
    opacity: 0.5

    SequentialAnimation on opacity {
      running: skel.visible && !Style.reduceMotion
      loops: Animation.Infinite
      PauseAnimation { duration: skel.delay }
      NumberAnimation { to: 1; duration: 650; easing.type: Easing.InOutSine }
      NumberAnimation { to: 0.5; duration: 650; easing.type: Easing.InOutSine }
    }

    Rectangle {
      x: Style.space(10)
      anchors.verticalCenter: parent.verticalCenter
      width: Style.space(14); height: width; radius: width / 2
      color: root.faint
    }
    Column {
      x: Style.space(34)
      anchors.verticalCenter: parent.verticalCenter
      spacing: Style.space(6)
      Rectangle { width: skel.width * 0.62; height: Style.space(9); radius: height / 2; color: root.faint }
      Rectangle { visible: !skel.compact; width: skel.width * 0.38; height: Style.space(7); radius: height / 2; color: root.faint }
    }
  }

  component PrRow: CursorSurface {
    id: row
    property var pr: null
    property int rowIndex: 0
    readonly property bool expanded: pr && root.expandedNumber === pr.number
    readonly property bool merging: pr && service.mergingNumber === pr.number
    readonly property bool justMerged: pr && service.mergedNumber === pr.number
    readonly property bool armed: pr && root.armedNumber === pr.number
    readonly property var status: root.statusOf(pr)
    readonly property bool mergeable: Model.canAttemptMerge(pr) && service.canMerge && !justMerged

    hasCursor: (root.cursorActive && root.cursorIndex === rowIndex) && !expanded
    current: expanded
    foreground: root.foreground
    implicitHeight: rowContent.implicitHeight + Style.space(16)
    clip: true

    Behavior on implicitHeight {
      NumberAnimation { duration: Style.duration(180); easing.type: Easing.Bezier; easing.bezierCurve: Style.easeOut }
    }

    MouseArea {
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onEntered: { root.cursorActive = true; root.cursorIndex = row.rowIndex }
      onClicked: root.toggleExpanded(row.pr.number)
    }

    Column {
      id: rowContent
      x: Style.space(10)
      y: Style.space(8)
      width: parent.width - Style.space(20)
      spacing: Style.space(10)

      // Summary line
      RowLayout {
        width: parent.width
        spacing: Style.space(10)

        PlainText {
          text: row.status.icon
          color: row.status.color
          font.pixelSize: Style.font.heading
          // Glyphs differ in width (an hourglass is narrower than a circle):
          // a fixed column keeps every title on the same line.
          Layout.preferredWidth: Math.round(Style.font.heading * 1.25)
          horizontalAlignment: Text.AlignHCenter
          Layout.alignment: Qt.AlignTop
          Layout.topMargin: Style.space(1)
          Behavior on color { ColorAnimation { duration: Style.duration(160) } }
        }

        ColumnLayout {
          Layout.fillWidth: true
          spacing: Style.space(3)

          PlainText {
            Layout.fillWidth: true
            text: row.pr ? row.pr.title : ""
            font.bold: true
            elide: row.expanded ? Text.ElideNone : Text.ElideRight
            wrapMode: row.expanded ? Text.Wrap : Text.NoWrap
            maximumLineCount: row.expanded ? 3 : 1
          }

          PlainText {
            Layout.fillWidth: true
            text: row.pr
              ? strings.t("pr.meta").arg(Commons.I18n.formatNumber(row.pr.number)).arg(row.pr.author || "?").arg(root.ageText(row.pr.updatedAt))
              : ""
            color: root.dim
            font.pixelSize: Style.font.caption
            elide: Text.ElideRight
          }
        }

        Column {
          Layout.alignment: Qt.AlignTop
          spacing: Style.space(3)
          Row {
            anchors.right: parent.right
            spacing: Style.space(6)
            PlainText {
              text: "+" + Commons.I18n.formatNumber(row.pr ? row.pr.additions : 0)
              color: root.green
              font.pixelSize: Style.font.caption
              font.bold: true
            }
            PlainText {
              text: "−" + Commons.I18n.formatNumber(row.pr ? row.pr.deletions : 0)
              color: root.red
              font.pixelSize: Style.font.caption
              font.bold: true
            }
          }
          // Diff size as a five-block bar, like GitHub's.
          Row {
            anchors.right: parent.right
            spacing: Style.space(2)
            Repeater {
              model: 5
              Rectangle {
                required property int index
                readonly property real total: row.pr ? row.pr.additions + row.pr.deletions : 0
                readonly property int greens: total > 0 ? Math.round(5 * row.pr.additions / total) : 0
                width: Style.space(6); height: width
                radius: Style.cornerRadius > 0 ? Style.space(1) : 0
                color: total === 0 ? root.faint : index < greens ? root.green : root.red
                opacity: total === 0 ? 1 : 0.85
              }
            }
          }
        }
      }

      // Details, once expanded
      Column {
        id: details
        visible: row.expanded
        width: parent.width
        spacing: Style.space(12)
        opacity: row.expanded ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic } }

        // Branch line: head → base
        Row {
          spacing: Style.space(6)
          width: parent.width
          PlainText { text: root.glyph.branch; color: root.dim; font.pixelSize: Style.font.bodySmall; anchors.verticalCenter: parent.verticalCenter }
          BranchTag { text: row.pr ? row.pr.head : ""; maxWidth: (row.width - Style.space(80)) / 2 }
          PlainText { text: Commons.I18n.rightToLeft ? "←" : "→"; color: root.dim; font.pixelSize: Style.font.bodySmall; anchors.verticalCenter: parent.verticalCenter }
          BranchTag { text: row.pr ? row.pr.base : ""; maxWidth: (row.width - Style.space(80)) / 2 }
        }

        // Where it stands
        Flow {
          width: parent.width
          spacing: Style.space(6)
          Chip { icon: row.status.icon; label: row.status.label; tint: row.status.color }
          Chip { icon: root.glyph.check; label: row.pr ? root.checksLabel(row.pr) : ""; tint: row.pr ? root.checksColor(row.pr) : root.dim }
          Chip { icon: root.glyph.reviewer; label: row.pr ? root.reviewLabel(row.pr) : ""; tint: row.pr ? root.reviewColor(row.pr) : root.dim }
          Chip {
            icon: root.glyph.file
            label: row.pr ? strings.tn("pr.files", row.pr.changedFiles).arg(Commons.I18n.formatNumber(row.pr.changedFiles)) : ""
            tint: root.dim
          }
        }

        // Merge method
        Column {
          visible: row.mergeable
          width: parent.width
          spacing: Style.space(6)

          PanelSectionHeader {
            text: strings.t("merge.method")
            foreground: root.foreground
            fontFamily: root.fontFamily
          }

          ButtonGroup {
            id: methods
            options: service.allowedMethods.map(function(m) {
              return { value: m, label: root.methodLabel(m), tooltip: strings.t("method." + m + "Hint") }
            })
            value: root.effectiveMethod
            foreground: root.foreground
            fontFamily: root.fontFamily
            fontSize: Style.font.bodySmall
            focusable: false
            onChanged: function(v) { root.chosenMethod = v; root.armedNumber = 0 }
          }
        }

        // Delete branch afterwards
        RowLayout {
          visible: row.mergeable
          width: parent.width
          spacing: Style.space(10)

          ColumnLayout {
            Layout.fillWidth: true
            spacing: Style.space(1)
            PlainText { Layout.fillWidth: true; text: strings.t("merge.deleteBranch"); font.pixelSize: Style.font.bodySmall }
            PlainText {
              Layout.fillWidth: true
              text: strings.t("merge.deleteBranchHint")
              color: root.dim
              font.pixelSize: Style.font.caption
              elide: Text.ElideMiddle
            }
          }

          ToggleSwitch {
            checked: root.deleteBranch
            foreground: root.foreground
            onToggled: root.saveSetting("deleteBranch", !root.deleteBranch)
          }
        }

        // Why it can't merge
        PlainText {
          visible: !row.mergeable && !row.justMerged
          width: parent.width
          wrapMode: Text.Wrap
          color: root.dim
          font.pixelSize: Style.font.bodySmall
          text: !service.canMerge ? strings.t("merge.noPermission")
            : row.pr && row.pr.isDraft ? strings.t("merge.isDraft")
            : strings.t("merge.hasConflicts")
        }

        // Merge failure, straight from GitHub
        Rectangle {
          visible: row.pr && service.mergeFailedNumber === row.pr.number && service.mergeError !== ""
          width: parent.width
          height: failText.implicitHeight + Style.space(14)
          radius: Style.cornerRadius
          color: Qt.alpha(root.red, 0.12)
          PlainText {
            id: failText
            anchors.fill: parent
            anchors.margins: Style.space(7)
            text: root.errorText(service.mergeError)
            color: root.red
            font.pixelSize: Style.font.bodySmall
            wrapMode: Text.Wrap
          }
        }

        // Actions
        RowLayout {
          width: parent.width
          spacing: Style.space(8)

          Button {
            Layout.fillWidth: true
            text: strings.t("action.open")
            iconText: root.glyph.open
            foreground: root.foreground
            fontFamily: root.fontFamily
            fontSize: Style.font.bodySmall
            bordered: true
            onClicked: service.openUrl(row.pr.url)
          }

          Button {
            id: mergeButton
            Layout.fillWidth: true
            visible: row.mergeable || row.justMerged
            enabled: row.mergeable && service.mergingNumber === 0
            readonly property color tint: row.justMerged ? root.purple : row.armed ? root.red : root.green
            text: row.justMerged ? strings.t("merge.done")
              : row.merging ? strings.t("merge.running")
              : row.armed ? strings.t("merge.confirm").arg(root.methodLabel(root.effectiveMethod).toLowerCase())
              : strings.t("merge.button")
            iconText: row.justMerged ? root.glyph.check : root.glyph.merge
            iconSpinning: row.merging
            foreground: tint
            background: Qt.alpha(tint, row.armed ? 0.22 : 0.14)
            accent: tint
            fontFamily: root.fontFamily
            fontSize: Style.font.bodySmall
            bordered: row.armed
            onClicked: root.requestMerge(row.pr.number)
          }
        }
      }
    }
  }

  component BranchTag: Rectangle {
    id: tag
    property string text: ""
    property real maxWidth: Style.space(160)
    width: Math.min(tagText.implicitWidth + Style.space(12), maxWidth)
    height: tagText.implicitHeight + Style.space(4)
    radius: Style.cornerRadius > 0 ? Style.space(3) : 0
    color: Qt.alpha(Commons.Color.accent, 0.12)
    anchors.verticalCenter: parent ? parent.verticalCenter : undefined
    PlainText {
      id: tagText
      anchors.centerIn: parent
      width: Math.min(implicitWidth, tag.maxWidth - Style.space(12))
      text: tag.text
      color: Commons.Color.accent
      font.pixelSize: Style.font.caption
      elide: Text.ElideMiddle
    }
  }

  component RepoRow: CursorSurface {
    id: repoRow
    property var item: null
    property int rowIndex: 0
    readonly property bool isCurrent: item && item.name === root.repo

    hasCursor: root.repoCursor === rowIndex
    foreground: root.foreground
    implicitHeight: repoContent.implicitHeight + Style.space(12)

    MouseArea {
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onEntered: root.repoCursor = repoRow.rowIndex
      onClicked: root.chooseRepo(repoRow.item.name)
    }

    RowLayout {
      id: repoContent
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      anchors.leftMargin: Style.space(10)
      anchors.rightMargin: Style.space(10)
      spacing: Style.space(10)

      PlainText {
        text: repoRow.item && repoRow.item.isPrivate ? root.glyph.lock : root.glyph.repo
        color: repoRow.isCurrent ? Commons.Color.accent : root.dim
        font.pixelSize: Style.font.title
        Layout.alignment: Qt.AlignVCenter
      }

      ColumnLayout {
        Layout.fillWidth: true
        spacing: Style.space(2)

        Row {
          Layout.fillWidth: true
          PlainText {
            text: repoRow.item ? repoRow.item.owner + "/" : ""
            color: root.dim
          }
          PlainText {
            text: repoRow.item ? repoRow.item.repo : ""
            font.bold: true
            color: repoRow.isCurrent ? Commons.Color.accent : root.foreground
          }
        }

        PlainText {
          Layout.fillWidth: true
          visible: text !== ""
          text: repoRow.item ? repoRow.item.description : ""
          color: root.dim
          font.pixelSize: Style.font.caption
          elide: Text.ElideRight
        }
      }

      PlainText {
        visible: repoRow.isCurrent
        text: root.glyph.check
        color: Commons.Color.accent
        font.pixelSize: Style.font.title
        Layout.alignment: Qt.AlignVCenter
      }
    }
  }
}
