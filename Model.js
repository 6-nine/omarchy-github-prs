.pragma library

// Pure helpers for the GitHub pull request panel: validation of everything
// that ends up in a gh argv, and parsing of what gh prints back. Nothing here
// touches QML, so tests/model.test.js can run it under node.

var MAX_REPOS = 400
var MAX_PRS = 100
var MAX_TEXT = 300

var METHODS = ["merge", "squash", "rebase"]

// owner/name as GitHub allows them. Anything else never reaches gh.
function validRepo(value) {
  var s = String(value === undefined || value === null ? "" : value).trim()
  if (s.length > 140) return ""
  return /^[A-Za-z0-9](?:[A-Za-z0-9-]{0,38})\/[A-Za-z0-9._-]{1,100}$/.test(s) && s.indexOf("..") < 0 ? s : ""
}

function validNumber(value) {
  var n = Number(value)
  return Number.isInteger(n) && n > 0 && n < 100000000 ? n : 0
}

function validMethod(value) {
  var s = String(value || "").toLowerCase()
  return METHODS.indexOf(s) >= 0 ? s : "merge"
}

// A full commit SHA, as GitHub reports a pull request's head.
function validSha(value) {
  var s = String(value === undefined || value === null ? "" : value).trim().toLowerCase()
  return /^[0-9a-f]{40}$/.test(s) ? s : ""
}

// Only github.com links are opened from the panel.
function validUrl(value) {
  var s = String(value || "")
  return /^https:\/\/github\.com\/[A-Za-z0-9._\/#?=&%-]{1,400}$/.test(s) ? s : ""
}

// Single line, bounded, with control characters dropped. Display sinks are
// PlainText anyway; this keeps one odd title from blowing up a row.
function cleanText(value, max) {
  var s = String(value === undefined || value === null ? "" : value)
  s = s.replace(/[\u0000-\u001f\u007f-\u009f\u2028\u2029]+/g, " ").replace(/\s+/g, " ").trim()
  var limit = max || MAX_TEXT
  return s.length > limit ? s.slice(0, limit - 1) + "…" : s
}

function parseJson(text) {
  try { return JSON.parse(String(text || "")) } catch (e) { return null }
}

// gh api --jq prints one compact object per line.
function parseRepos(text) {
  var lines = String(text || "").split("\n")
  var out = []
  var seen = {}
  for (var i = 0; i < lines.length && out.length < MAX_REPOS; i++) {
    var line = lines[i].trim()
    if (line === "") continue
    var o = parseJson(line)
    if (!o || typeof o !== "object") continue
    var name = validRepo(o.n)
    if (name === "" || seen[name]) continue
    seen[name] = true
    out.push({
      name: name,
      owner: name.split("/")[0],
      repo: name.split("/")[1],
      isPrivate: o.p === true,
      description: cleanText(o.d, 140),
      pushedAt: cleanText(o.u, 40)
    })
  }
  return out
}

// Reduce GitHub's statusCheckRollup to one of: none, pending, passing, failing.
function checksState(rollup) {
  if (!Array.isArray(rollup) || rollup.length === 0) return { state: "none", passed: 0, total: 0 }
  var failing = 0, pending = 0, passed = 0
  for (var i = 0; i < rollup.length; i++) {
    var c = rollup[i] || {}
    if (c.__typename === "StatusContext" || c.state !== undefined && c.conclusion === undefined) {
      var st = String(c.state || "").toUpperCase()
      if (st === "SUCCESS") passed++
      else if (st === "PENDING" || st === "EXPECTED") pending++
      else failing++
      continue
    }
    var status = String(c.status || "").toUpperCase()
    var conclusion = String(c.conclusion || "").toUpperCase()
    if (status !== "COMPLETED") pending++
    else if (conclusion === "SUCCESS" || conclusion === "NEUTRAL" || conclusion === "SKIPPED") passed++
    else failing++
  }
  var total = rollup.length
  var state = failing > 0 ? "failing" : pending > 0 ? "pending" : "passing"
  return { state: state, passed: passed, total: total }
}

// One word for where a pull request stands, in order of what blocks it.
function readiness(pr) {
  if (pr.isDraft) return "draft"
  if (pr.mergeable === "CONFLICTING" || pr.mergeState === "DIRTY") return "conflict"
  if (pr.checks.state === "failing") return "failing"
  if (pr.reviewDecision === "CHANGES_REQUESTED") return "changes"
  // Required checks still running also read as BLOCKED; say what's happening.
  if (pr.checks.state === "pending") return "pending"
  if (pr.mergeState === "BLOCKED") return "blocked"
  if (pr.mergeState === "BEHIND") return "behind"
  if (pr.mergeable === "UNKNOWN" || pr.mergeState === "UNKNOWN") return "unknown"
  return "ready"
}

// Whether the merge button is worth offering. GitHub has the final say: a
// blocked PR may still merge for an admin, so only hard stops disable it.
function canAttemptMerge(pr) {
  if (!pr) return false
  return !pr.isDraft && pr.mergeable !== "CONFLICTING" && pr.mergeState !== "DIRTY" && validSha(pr.headSha) !== ""
}

function parsePrs(text) {
  var data = parseJson(text)
  if (!Array.isArray(data)) return null
  var out = []
  for (var i = 0; i < data.length && out.length < MAX_PRS; i++) {
    var p = data[i] || {}
    var number = validNumber(p.number)
    if (!number) continue
    var author = p.author && typeof p.author === "object" ? p.author : {}
    var pr = {
      number: number,
      title: cleanText(p.title, 200) || ("#" + number),
      author: cleanText(author.login, 40),
      isBot: author.is_bot === true,
      head: cleanText(p.headRefName, 80),
      headSha: validSha(p.headRefOid),
      base: cleanText(p.baseRefName, 80),
      isDraft: p.isDraft === true,
      mergeable: cleanText(p.mergeable, 20).toUpperCase(),
      mergeState: cleanText(p.mergeStateStatus, 20).toUpperCase(),
      reviewDecision: cleanText(p.reviewDecision, 30).toUpperCase(),
      checks: checksState(p.statusCheckRollup),
      updatedAt: cleanText(p.updatedAt, 40),
      url: validUrl(p.url),
      additions: Math.max(0, Number(p.additions) || 0),
      deletions: Math.max(0, Number(p.deletions) || 0),
      changedFiles: Math.max(0, Number(p.changedFiles) || 0)
    }
    pr.readiness = readiness(pr)
    out.push(pr)
  }
  return out
}

function parseRepoMeta(text) {
  var o = parseJson(text)
  if (!o || typeof o !== "object") return null
  var methods = []
  if (o.mergeCommitAllowed !== false) methods.push("merge")
  if (o.squashMergeAllowed !== false) methods.push("squash")
  if (o.rebaseMergeAllowed !== false) methods.push("rebase")
  var perm = cleanText(o.viewerPermission, 20).toUpperCase()
  return {
    methods: methods.length ? methods : METHODS.slice(),
    canMerge: perm === "ADMIN" || perm === "MAINTAIN" || perm === "WRITE",
    deleteBranchOnMerge: o.deleteBranchOnMerge === true
  }
}

// The merge method to use: the preferred one when the repo allows it, else
// the first one the repo does allow.
function effectiveMethod(preferred, allowed) {
  var p = validMethod(preferred)
  if (!Array.isArray(allowed) || allowed.length === 0) return p
  return allowed.indexOf(p) >= 0 ? p : allowed[0]
}

// 50 at a time: asking a busy repository for more, with every PR's check
// rollup, can time out on GitHub's side (HTTP 502).
var LIST_LIMIT = 50
var RETRY_LIMIT = 20

function prListArgs(repo, limit) {
  var r = validRepo(repo)
  if (r === "") return null
  var n = Math.max(1, Math.min(MAX_PRS, validNumber(limit) || LIST_LIMIT))
  return ["gh", "pr", "list", "--repo", r, "--state", "open", "--limit", String(n), "--json",
    "number,title,author,headRefName,headRefOid,baseRefName,isDraft,mergeable,mergeStateStatus,reviewDecision,statusCheckRollup,updatedAt,url,additions,deletions,changedFiles"]
}

function repoMetaArgs(repo) {
  var r = validRepo(repo)
  if (r === "") return null
  return ["gh", "repo", "view", r, "--json", "mergeCommitAllowed,squashMergeAllowed,rebaseMergeAllowed,viewerPermission,deleteBranchOnMerge"]
}

function repoListArgs() {
  return ["gh", "api", "--paginate", "--cache", "5m",
    "user/repos?per_page=100&sort=pushed&affiliation=owner,collaborator,organization_member",
    "--jq", ".[] | {n: .full_name, p: .private, d: .description, u: .pushed_at}"]
}

// headSha pins the merge to the revision the user confirmed: GitHub refuses
// it if the branch has moved since. Without one there is no merge.
function mergeArgs(repo, number, method, deleteBranch, headSha) {
  var r = validRepo(repo)
  var n = validNumber(number)
  var sha = validSha(headSha)
  if (r === "" || !n || sha === "") return null
  var args = ["gh", "pr", "merge", String(n), "--repo", r, "--" + validMethod(method), "--match-head-commit", sha]
  if (deleteBranch === true) args.push("--delete-branch")
  return args
}

// Turn gh's stderr into one short line a person can act on.
function errorLine(stderr) {
  var s = String(stderr || "")
  if (/gh auth login|not logged in|authentication/i.test(s)) return "auth"
  if (/head branch was modified|expected head|head (sha|oid|commit)[^\n]*(match|changed)/i.test(s)) return "headChanged"
  if (/could not resolve host|network is unreachable|timeout|dial tcp/i.test(s)) return "network"
  if (/Could not resolve to a Repository|HTTP 404/i.test(s)) return "notfound"
  if (/HTTP 50[234]|Bad Gateway|Gateway Timeout|something went wrong while executing your query/i.test(s)) return "server"
  var lines = s.split("\n").map(function(l) { return cleanText(l, 200) }).filter(function(l) { return l !== "" })
  // gh puts the useful part last, after "X Pull request ... is not mergeable:".
  return lines.length ? lines.slice(-2).join(" ") : ""
}

// "3m", "5h", "2d", "4w": the age of an ISO time against now (ms).
function age(iso, nowMs) {
  var t = Date.parse(String(iso || ""))
  if (isNaN(t)) return null
  var s = Math.max(0, Math.floor(((nowMs || Date.now()) - t) / 1000))
  if (s < 60) return { unit: "now", value: 0 }
  if (s < 3600) return { unit: "m", value: Math.floor(s / 60) }
  if (s < 86400) return { unit: "h", value: Math.floor(s / 3600) }
  if (s < 86400 * 7) return { unit: "d", value: Math.floor(s / 86400) }
  if (s < 86400 * 365) return { unit: "w", value: Math.floor(s / (86400 * 7)) }
  return { unit: "y", value: Math.floor(s / (86400 * 365)) }
}

function filterRepos(repos, query) {
  var q = String(query || "").toLowerCase().trim()
  if (q === "") return repos
  var words = q.split(/\s+/)
  return repos.filter(function(r) {
    var hay = (r.name + " " + r.description).toLowerCase()
    for (var i = 0; i < words.length; i++) if (hay.indexOf(words[i]) < 0) return false
    return true
  })
}

// The notification daemon may read its body as markup; a PR title like
// "<b>fix</b>" should arrive as text, so the markup characters are swapped
// for look-alikes that carry no meaning.
function notificationText(value) {
  return cleanText(value, 160).replace(/&/g, "＆").replace(/</g, "‹").replace(/>/g, "›")
}

// A GitHub-side timeout, worth one retry with a smaller page.
function isServerError(stderr) {
  return errorLine(stderr) === "server"
}
