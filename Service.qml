import QtQuick
import Quickshell
import Quickshell.Io
import "Model.js" as Model

// Everything that talks to GitHub, through the gh CLI the user is already
// signed in to. Every command is an argv built by Model.js from validated
// values, never a shell string, so a repository or branch name can't run
// anything.
//
// Network traffic: listing pull requests for the chosen repository when the
// panel opens and every refreshIntervalSec while the shell runs (0 turns the
// background refresh off), listing repositories only while the picker is
// open, and a merge only when the user confirms one.
Item {
  id: root

  property string repo: ""
  property int refreshIntervalSec: 180
  property bool panelOpen: false

  // Pull requests.
  property var prs: []
  property bool loading: false
  property bool loaded: false
  property string error: ""          // "", "auth", "network", "notfound", "missing", or a gh line
  property double lastUpdated: 0

  // What the repository lets a merge do.
  property var allowedMethods: ["merge", "squash", "rebase"]
  property bool canMerge: true

  // Repository picker.
  property var repos: []
  property bool reposLoading: false
  property string reposError: ""

  // Merge in flight and its outcome.
  property int mergingNumber: 0
  property int mergedNumber: 0
  property int mergeFailedNumber: 0
  property string mergeError: ""

  signal merged(int number, string title)

  readonly property var ghEnv: ({ GH_PROMPT_DISABLED: "1", GH_NO_UPDATE_NOTIFIER: "1", NO_COLOR: "1", CLICOLOR: "0" })

  // Results that come back for a repository the user has since left are
  // dropped: each run remembers the repository it was started for.
  property string prRunRepo: ""
  property string metaRunRepo: ""
  property bool prQueued: false

  onRepoChanged: {
    prs = []
    loaded = false
    error = ""
    lastUpdated = 0
    mergedNumber = 0
    mergeFailedNumber = 0
    mergeError = ""
    allowedMethods = ["merge", "squash", "rebase"]
    canMerge = true
    refresh()
  }

  function refresh(limit) {
    var args = Model.prListArgs(repo, limit)
    if (!args) { loading = false; return }
    if (prProc.running) { prQueued = true; return }
    loading = true
    prRunRepo = repo
    prProc.limit = limit || 0
    prProc.command = args
    prProc.running = true

    if (!metaProc.running && metaRunRepo !== repo) {
      var meta = Model.repoMetaArgs(repo)
      if (meta) {
        metaRunRepo = repo
        metaProc.command = meta
        metaProc.running = true
      }
    }
  }

  function loadRepos() {
    if (reposProc.running) return
    reposLoading = true
    reposError = ""
    reposProc.command = Model.repoListArgs()
    reposProc.running = true
  }

  // headSha is the head commit the user confirmed: GitHub refuses the merge
  // if the branch has moved since, so only the reviewed revision can land.
  function merge(number, method, deleteBranch, headSha) {
    if (mergeProc.running) return false
    var pr = findPr(number)
    if (!pr || !Model.canAttemptMerge(pr) || pr.headSha !== Model.validSha(headSha)) return false
    var args = Model.mergeArgs(repo, number, Model.effectiveMethod(method, allowedMethods), deleteBranch, headSha)
    if (!args) return false
    mergingNumber = number
    mergedNumber = 0
    mergeFailedNumber = 0
    mergeError = ""
    mergeProc.mergeTitle = pr.title
    mergeProc.mergeRepo = repo
    mergeProc.command = args
    mergeProc.running = true
    return true
  }

  function openUrl(url) {
    var safe = Model.validUrl(url)
    if (safe !== "") Quickshell.execDetached(["xdg-open", safe])
  }

  function findPr(number) {
    for (var i = 0; i < prs.length; i++) if (prs[i].number === number) return prs[i]
    return null
  }

  function classify(exitCode, proc) {
    if (proc.timedOut) return "timeout"
    if (proc.tooLarge) return "toolarge"
    if (exitCode === 127 || /No such file|not found: gh|command not found/i.test(proc.err)) return "missing"
    return Model.errorLine(proc.err) || "unknown"
  }

  // Deadlines: listing and metadata answer in seconds; the repository list
  // pages through everything the account can see; a merge can take GitHub a
  // while on a busy repository.
  GhProcess {
    id: prProc
    environment: root.ghEnv
    timeoutMs: 30000
    maxOutChars: 8 * 1024 * 1024
    property int limit: 0
    onFinished: function(exitCode) {
      var stale = root.prRunRepo !== root.repo
      if (!stale) {
        var parsed = exitCode === 0 ? Model.parsePrs(prProc.out) : null
        if (parsed) {
          root.prs = parsed
          root.error = ""
          root.loaded = true
          root.lastUpdated = Date.now()
        } else if (prProc.limit === 0 && (prProc.timedOut || prProc.tooLarge || Model.isServerError(prProc.err))) {
          // A smaller page is quicker and smaller; try once more with it.
          root.loading = false
          root.refresh(Model.RETRY_LIMIT)
          return
        } else {
          root.error = root.classify(exitCode, prProc)
        }
      }
      root.loading = false
      if (root.prQueued || stale) {
        root.prQueued = false
        root.refresh()
      }
    }
  }

  GhProcess {
    id: metaProc
    environment: root.ghEnv
    timeoutMs: 20000
    maxOutChars: 64 * 1024
    onFinished: function(exitCode) {
      if (root.metaRunRepo !== root.repo) { root.metaRunRepo = ""; return }
      var meta = exitCode === 0 ? Model.parseRepoMeta(metaProc.out) : null
      if (meta) {
        root.allowedMethods = meta.methods
        root.canMerge = meta.canMerge
      } else {
        // Try again on the next refresh.
        root.metaRunRepo = ""
      }
    }
  }

  GhProcess {
    id: reposProc
    environment: root.ghEnv
    timeoutMs: 60000
    maxOutChars: 2 * 1024 * 1024
    onFinished: function(exitCode) {
      root.reposLoading = false
      if (exitCode === 0) {
        root.repos = Model.parseRepos(reposProc.out)
        root.reposError = ""
      } else {
        root.reposError = root.classify(exitCode, reposProc)
      }
    }
  }

  GhProcess {
    id: mergeProc
    environment: root.ghEnv
    timeoutMs: 90000
    maxOutChars: 64 * 1024
    property string mergeTitle: ""
    property string mergeRepo: ""
    onFinished: function(exitCode) {
      var number = root.mergingNumber
      root.mergingNumber = 0
      if (mergeProc.mergeRepo !== root.repo) return
      if (exitCode === 0) {
        root.mergedNumber = number
        root.merged(number, mergeProc.mergeTitle)
        settleTimer.restart()
      } else {
        root.mergeFailedNumber = number
        // A stopped merge may still have landed on GitHub's side, and a moved
        // head means the list is out of date: either way, look again.
        root.mergeError = mergeProc.timedOut ? "mergeTimeout" : root.classify(exitCode, mergeProc)
        root.refresh()
      }
    }
  }

  // Let the merged row show its result for a moment before it leaves the list.
  Timer {
    id: settleTimer
    interval: 1400
    onTriggered: {
      root.refresh()
    }
  }

  // Background refresh keeps the bar count current. Opening the panel always
  // refreshes, so a long interval costs nothing in freshness where it counts.
  Timer {
    interval: Math.max(30, root.refreshIntervalSec) * 1000
    running: root.refreshIntervalSec > 0 && Model.validRepo(root.repo) !== ""
    repeat: true
    onTriggered: if (!root.panelOpen) root.refresh()
  }

  // While the panel is open, refresh a little faster so CI dots move.
  Timer {
    interval: 45000
    running: root.panelOpen && Model.validRepo(root.repo) !== ""
    repeat: true
    onTriggered: root.refresh()
  }

  onPanelOpenChanged: if (panelOpen) refresh()
  Component.onCompleted: refresh()
}
