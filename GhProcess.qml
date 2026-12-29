import QtQuick
import Quickshell.Io

// One gh run with a deadline and a cap on what it may print. Output is
// streamed in chunks and counted as it arrives, so a huge response is cut off
// (and the process stopped) before it can fill the shell's memory, and a
// request that never answers is killed instead of leaving its operation busy.
//
// finished(exitCode) fires once per run, after all output is in. timedOut or
// tooLarge tell why a run was stopped; exitCode is -1 then.
Process {
  id: proc

  property int timeoutMs: 30000
  property int maxOutChars: 4 * 1024 * 1024
  property int maxErrChars: 64 * 1024

  property string out: ""
  property string err: ""
  property bool timedOut: false
  property bool tooLarge: false

  signal finished(int exitCode)

  stdout: SplitParser {
    splitMarker: ""
    onRead: function(data) {
      // Chunks already in the pipe still arrive after a stop: drop them.
      if (proc.tooLarge || proc.timedOut) return
      if (proc.out.length + data.length > proc.maxOutChars) {
        proc.tooLarge = true
        proc.out = ""
        proc.running = false
        return
      }
      proc.out += data
    }
  }

  stderr: SplitParser {
    splitMarker: ""
    onRead: function(data) {
      var room = proc.maxErrChars - proc.err.length
      if (room > 0) proc.err += data.length > room ? data.slice(0, room) : data
    }
  }

  onStarted: {
    out = ""
    err = ""
    timedOut = false
    tooLarge = false
    deadline.restart()
  }

  onExited: function(exitCode) {
    deadline.stop()
    // The parsers may deliver their last chunk just after exit.
    Qt.callLater(function() { proc.finished(proc.timedOut || proc.tooLarge ? -1 : exitCode) })
  }

  property Timer deadline: Timer {
    interval: proc.timeoutMs
    onTriggered: {
      if (!proc.running) return
      proc.timedOut = true
      proc.running = false
    }
  }
}
