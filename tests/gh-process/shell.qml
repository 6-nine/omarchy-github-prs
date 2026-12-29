import QtQuick
import Quickshell

// Run: tests/gh-process.sh (it copies ../../GhProcess.qml next to this file)
//
// Drives GhProcess through every way a run can end and checks that each one
// finishes exactly once, on time, and leaves the operation not busy.
ShellRoot {
  id: root

  property double t0: Date.now()
  property var failures: []
  property int pending: 6

  function elapsed() { return Date.now() - t0 }
  function expect(name, ok, detail) {
    if (!ok) failures.push(name + (detail ? " (" + detail + ")" : ""))
  }
  function done() {
    if (--pending > 0) return
    // Leave the killed child time to be reaped before reporting.
    report.start()
  }

  Timer {
    id: report
    interval: 800
    onTriggered: {
      root.expect("stubborn child killed", !stubborn.running)
      console.log(root.failures.length === 0 ? "GHPROCESS_PASS" : "GHPROCESS_FAIL " + root.failures.join("; "))
      Qt.quit()
    }
  }

  // gh not installed: Quickshell sends no started or exited signal.
  GhProcess {
    id: missing
    onFinished: function(code) {
      root.expect("missing: code", code === -1, code)
      root.expect("missing: startFailed", startFailed)
      root.expect("missing: not busy", !busy)
      root.done()
    }
  }

  // A child that ignores SIGTERM: the run ends at its deadline anyway, the
  // child is killed, and a run started meanwhile launches after it is gone.
  GhProcess {
    id: stubborn
    timeoutMs: 1000
    killGraceMs: 300
    property int round: 0
    onFinished: function(code) {
      round++
      if (round === 1) {
        root.expect("deadline: code", code === -1, code)
        root.expect("deadline: timedOut", timedOut)
        root.expect("deadline: on time", root.elapsed() < 1500, root.elapsed() + "ms")
        root.expect("deadline: not busy", !busy)
        root.expect("queued: accepted", start(["bash", "-c", "echo second"]))
        root.expect("queued: busy", busy)
      } else {
        root.expect("queued: code", code === 0, code)
        root.expect("queued: own output only", out.trim() === "second", out.trim())
        root.expect("queued: not busy", !busy)
      }
      root.done()
    }
  }

  // Output over the cap is cut off as it arrives.
  GhProcess {
    id: big
    maxOutChars: 100000
    onFinished: function(code) {
      root.expect("cap: code", code === -1, code)
      root.expect("cap: tooLarge", tooLarge)
      root.expect("cap: output dropped", out === "")
      root.expect("cap: not busy", !busy)
      root.done()
    }
  }

  // A normal run, with its exit code, output and error text.
  GhProcess {
    id: normal
    onFinished: function(code) {
      root.expect("normal: code", code === 3, code)
      root.expect("normal: out", out.trim() === "[1,2]", out.trim())
      root.expect("normal: err", err.trim() === "oops", err.trim())
      root.expect("normal: flags clear", !timedOut && !tooLarge && !startFailed)
      root.done()
    }
  }

  Component.onCompleted: {
    root.expect("missing: busy at start", missing.start(["/nonexistent/gh", "pr", "list"]) && missing.busy)
    stubborn.start(["bash", "-c", "trap '' TERM; echo first; exec sleep 60"])
    big.start(["bash", "-c", "head -c 5000000 /dev/zero | tr '\\0' x; sleep 60"])
    normal.start(["bash", "-c", "echo '[1,2]'; echo oops >&2; exit 3"])
    root.expect("second start while busy is refused", !normal.start(["true"]))
    root.done()
  }

  Timer {
    interval: 15000
    running: true
    onTriggered: {
      console.log("GHPROCESS_FAIL hung: " + root.pending + " runs never finished")
      Qt.quit()
    }
  }
}
