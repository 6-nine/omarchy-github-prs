// Run: node tests/model.test.js
const fs = require("fs")
const path = require("path")
const vm = require("vm")
const assert = require("assert")

const src = fs.readFileSync(path.join(__dirname, "..", "Model.js"), "utf8").replace(/^\.pragma library\s*/, "")
const M = {}
vm.runInNewContext(src + "\nObject.assign(M, {validRepo, validNumber, validMethod, validUrl, cleanText, parseRepos, parsePrs, checksState, readiness, canAttemptMerge, parseRepoMeta, effectiveMethod, prListArgs, mergeArgs, errorLine, age, filterRepos, notificationText, isServerError, validSha})", { M })

let n = 0
const same = (a, b) => assert.strictEqual(JSON.stringify(a), JSON.stringify(b))
function t(name, fn) { fn(); n++ }

t("repo names", () => {
  assert.strictEqual(M.validRepo("6-nine/apex-os"), "6-nine/apex-os")
  assert.strictEqual(M.validRepo(" octo/hello.world "), "octo/hello.world")
  for (const bad of ["", "noslash", "a/b/c", "-x/y", "a/b;rm -rf ~", "a/$(id)", "a/..", "a/b c", "<b>/x", "--repo/x"])
    assert.strictEqual(M.validRepo(bad), "", bad)
})

t("numbers, methods, urls", () => {
  assert.strictEqual(M.validNumber(50), 50)
  assert.strictEqual(M.validNumber("12"), 12)
  for (const bad of [0, -1, 1.5, "x", "1; id", null]) assert.strictEqual(M.validNumber(bad), 0)
  assert.strictEqual(M.validMethod("SQUASH"), "squash")
  assert.strictEqual(M.validMethod("admin"), "merge")
  assert.strictEqual(M.validUrl("https://github.com/a/b/pull/1"), "https://github.com/a/b/pull/1")
  assert.strictEqual(M.validUrl("https://evil.example/a"), "")
  assert.strictEqual(M.validUrl("javascript:alert(1)"), "")
  assert.strictEqual(M.validUrl("https://github.com/a b"), "")
})

const SHA = "0123456789abcdef0123456789abcdef01234567"

t("merge argv never carries untrusted text", () => {
  same(M.mergeArgs("o/r", 7, "squash", true, SHA), ["gh", "pr", "merge", "7", "--repo", "o/r", "--squash", "--match-head-commit", SHA, "--delete-branch"])
  same(M.mergeArgs("o/r", 7, "--admin", false, SHA), ["gh", "pr", "merge", "7", "--repo", "o/r", "--merge", "--match-head-commit", SHA])
  assert.strictEqual(M.mergeArgs("o/r;id", 7, "merge", false, SHA), null)
  assert.strictEqual(M.mergeArgs("o/r", "7 --admin", "merge", false, SHA), null)
  assert.strictEqual(M.prListArgs("bad"), null)
  const list = M.prListArgs("o/r")
  assert.strictEqual(list[list.indexOf("--limit") + 1], "50")
  const small = M.prListArgs("o/r", 20)
  assert.strictEqual(small[small.indexOf("--limit") + 1], "20")
  const capped = M.prListArgs("o/r", "20; id")
  assert.strictEqual(capped[capped.indexOf("--limit") + 1], "50")
})

t("merges are pinned to the confirmed head commit", () => {
  assert.strictEqual(M.validSha(SHA.toUpperCase()), SHA)
  for (const bad of ["", "abc123", SHA + "0", SHA.slice(1) + "g", "--admin", null, undefined]) assert.strictEqual(M.validSha(bad), "", String(bad))
  // No head, or a malformed one, means no merge at all.
  assert.strictEqual(M.mergeArgs("o/r", 7, "merge", false), null)
  assert.strictEqual(M.mergeArgs("o/r", 7, "merge", false, "HEAD"), null)
  assert.strictEqual(M.mergeArgs("o/r", 7, "merge", false, SHA + " --admin"), null)
  assert.ok(M.prListArgs("o/r").join(" ").includes("headRefOid"))
  const prs = M.parsePrs(JSON.stringify([
    { number: 1, headRefOid: SHA, mergeable: "MERGEABLE", mergeStateStatus: "CLEAN" },
    { number: 2, headRefOid: "nope", mergeable: "MERGEABLE", mergeStateStatus: "CLEAN" }
  ]))
  assert.strictEqual(prs[0].headSha, SHA)
  assert.strictEqual(prs[1].headSha, "")
  assert.strictEqual(M.canAttemptMerge(prs[0]), true)
  assert.strictEqual(M.canAttemptMerge(prs[1]), false)
  assert.strictEqual(M.errorLine("GraphQL: Head branch was modified. Review and try the merge again. (mergePullRequest)"), "headChanged")
})

t("markup-shaped input stays inert text", () => {
  const evil = '<img src="https://example.invalid/tracker"><b>x</b>'
  const prs = M.parsePrs(JSON.stringify([{ number: 1, title: evil, author: { login: "<i>me</i>" }, url: "https://github.com/o/r/pull/1" }]))
  assert.strictEqual(prs[0].title, evil) // shown through PlainText sinks only
  const note = M.notificationText(evil + " & more")
  assert.ok(!/[<>&]/.test(note), note)
  assert.ok(!/[\n\r\u2028]/.test(M.cleanText("a\nb\u2028c\u0007d")))
  assert.ok(M.cleanText("x".repeat(1000), 50).length <= 50)
})

t("pull request parsing and readiness", () => {
  const raw = JSON.stringify([
    { number: 1, title: "ok", headRefOid: SHA, isDraft: false, mergeable: "MERGEABLE", mergeStateStatus: "CLEAN", statusCheckRollup: [{ __typename: "CheckRun", status: "COMPLETED", conclusion: "SUCCESS" }] },
    { number: 2, title: "ci", mergeable: "MERGEABLE", mergeStateStatus: "UNSTABLE", statusCheckRollup: [{ status: "COMPLETED", conclusion: "FAILURE" }, { status: "COMPLETED", conclusion: "SUCCESS" }] },
    { number: 3, title: "run", mergeable: "MERGEABLE", mergeStateStatus: "BLOCKED", statusCheckRollup: [{ status: "IN_PROGRESS" }] },
    { number: 4, title: "draft", isDraft: true },
    { number: 5, title: "conflict", mergeable: "CONFLICTING", mergeStateStatus: "DIRTY" },
    { number: 6, title: "ctx", mergeable: "MERGEABLE", mergeStateStatus: "CLEAN", statusCheckRollup: [{ __typename: "StatusContext", state: "PENDING" }] },
    { number: "x", title: "dropped" }
  ])
  const prs = M.parsePrs(raw)
  same(prs.map(p => p.readiness), ["ready", "failing", "pending", "draft", "conflict", "pending"])
  same(prs[1].checks, { state: "failing", passed: 1, total: 2 })
  assert.strictEqual(M.canAttemptMerge(prs[0]), true)
  assert.strictEqual(M.canAttemptMerge(prs[3]), false)
  assert.strictEqual(M.canAttemptMerge(prs[4]), false)
  assert.strictEqual(M.parsePrs("not json"), null)
  assert.strictEqual(M.parsePrs(JSON.stringify(new Array(500).fill(0).map((_, i) => ({ number: i + 1 })))).length, 100)
})

t("repos, meta, methods, filter", () => {
  const repos = M.parseRepos('{"n":"a/one","p":true,"d":"First"}\n{"n":"a/one"}\nbad\n{"n":"b/two;x"}\n{"n":"b/two","d":null}\n')
  same(repos.map(r => r.name), ["a/one", "b/two"])
  assert.strictEqual(repos[0].isPrivate, true)
  same(M.filterRepos(repos, "first").map(r => r.name), ["a/one"])
  const meta = M.parseRepoMeta('{"mergeCommitAllowed":false,"squashMergeAllowed":true,"rebaseMergeAllowed":true,"viewerPermission":"READ"}')
  same(meta.methods, ["squash", "rebase"])
  assert.strictEqual(meta.canMerge, false)
  assert.strictEqual(M.effectiveMethod("merge", meta.methods), "squash")
  assert.strictEqual(M.effectiveMethod("rebase", meta.methods), "rebase")
})

t("errors and ages", () => {
  assert.strictEqual(M.errorLine("To get started with GitHub CLI, please run:  gh auth login"), "auth")
  assert.strictEqual(M.errorLine("GraphQL: Could not resolve to a Repository with the name 'a/b'."), "notfound")
  assert.strictEqual(M.errorLine("X Pull request a/b#1 is not mergeable: the base branch policy prohibits the merge."), "X Pull request a/b#1 is not mergeable: the base branch policy prohibits the merge.")
  assert.strictEqual(M.isServerError("HTTP 502: 502 Bad Gateway (https://api.github.com/graphql)"), true)
  assert.strictEqual(M.isServerError("HTTP 404: Not Found"), false)
  const now = Date.parse("2026-12-28T12:00:00Z")
  same(M.age("2026-12-28T11:57:00Z", now), { unit: "m", value: 3 })
  same(M.age("2026-12-26T12:00:00Z", now), { unit: "d", value: 2 })
  assert.strictEqual(M.age("garbage", now), null)
})

console.log(`ok ${n} groups`)
