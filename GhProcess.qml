import QtQuick
import Quickshell.Io

// One gh run at a time, with a deadline and a cap on what it may print.
//
// A run is an operation, not a child process: start(argv) makes it busy and
// starts its deadline at once, and finished(exitCode) always ends it, exactly
// once, whatever the child does.
//
// - Normal exit: finished(exitCode) after the last output is in.
// - Deadline passed: finished(-1) with timedOut, right away. The child gets
//   SIGTERM, then SIGKILL if it is still alive after killGraceMs; the run does
//   not wait for either.
// - Output over the cap: the same, with tooLarge. Output is streamed in
//   chunks and counted as it arrives, so it never builds up past the cap.
// - Failed to start (gh not installed): Quickshell reports only a running
//   change, with no started or exited signal. That is caught and ends the run
//   with finished(-1) and startFailed.
//
// A run started while an earlier run's child is still being killed waits for
// that child to exit before launching; its deadline covers the wait.
//
// Use start() and busy, never running: running only says whether a child
// process exists.
Process {
  id: proc

  property int timeoutMs: 30000
  property int maxOutChars: 4 * 1024 * 1024
  property int maxErrChars: 64 * 1024
  property int killGraceMs: 2000

  readonly property bool busy: active
  property string out: ""
  property string err: ""
  property bool timedOut: false
  property bool tooLarge: false
  property bool startFailed: false

  signal finished(int exitCode)

  // Internal run state.
  property bool active: false     // a run is in flight, from the caller's side
  property bool launched: false   // this run's child has been asked to start
  property bool exitSeen: false   // this run's child has exited
  property var pendingCommand: null

  function start(argv) {
    if (active || !argv || !argv.length) return false
    out = ""
    err = ""
    timedOut = false
    tooLarge = false
    startFailed = false
    launched = false
    exitSeen = false
    active = true
    deadline.restart()
    pendingCommand = argv
    // An earlier child that outlived its run is still being killed: launch
    // once it exits.
    if (!running) launch()
    return true
  }

  function launch() {
    var argv = pendingCommand
    pendingCommand = null
    if (!active || !argv) return
    command = argv
    launched = true
    running = true
  }

  // End the run now. Safe to call more than once; only the first counts.
  function finish(exitCode) {
    if (!active) return
    active = false
    pendingCommand = null
    deadline.stop()
    startCheck.stop()
    finished(exitCode)
  }

  // Stop the child, escalating to SIGKILL if it ignores SIGTERM.
  function terminate() {
    if (!running) return
    running = false
    killTimer.restart()
  }

  function abort(reason) {
    if (!active) return
    if (reason === "timeout") timedOut = true
    else if (reason === "toolarge") tooLarge = true
    out = ""
    terminate()
    finish(-1)
  }

  stdout: SplitParser {
    splitMarker: ""
    onRead: function(data) {
      // Chunks from a stopped run, or from an earlier run's child, are dropped.
      if (!proc.active || !proc.launched) return
      if (proc.out.length + data.length > proc.maxOutChars) {
        proc.abort("toolarge")
        return
      }
      proc.out += data
    }
  }

  stderr: SplitParser {
    splitMarker: ""
    onRead: function(data) {
      if (!proc.active || !proc.launched) return
      var room = proc.maxErrChars - proc.err.length
      if (room > 0) proc.err += data.length > room ? data.slice(0, room) : data
    }
  }

  onRunningChanged: {
    if (running) return
    // No exit signal follows when the child failed to start; give a real exit
    // a moment to arrive before deciding that is what happened.
    if (active && launched && !exitSeen) startCheck.restart()
  }

  onExited: function(exitCode) {
    killTimer.stop()
    if (active && launched) {
      exitSeen = true
      startCheck.stop()
      // The parsers may deliver their last chunk just after exit.
      Qt.callLater(function() { proc.finish(exitCode) })
    } else if (active && pendingCommand) {
      // The earlier child is gone; this run can launch now.
      launch()
    }
  }

  property Timer deadline: Timer {
    interval: proc.timeoutMs
    onTriggered: proc.abort("timeout")
  }

  property Timer startCheck: Timer {
    interval: 500
    onTriggered: {
      if (!proc.active || !proc.launched || proc.exitSeen || proc.running) return
      proc.startFailed = true
      proc.finish(-1)
    }
  }

  property Timer killTimer: Timer {
    interval: proc.killGraceMs
    onTriggered: if (proc.running) proc.signal(9)
  }
}
