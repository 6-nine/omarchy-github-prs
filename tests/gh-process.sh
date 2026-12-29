#!/bin/bash
# Checks GhProcess in an offscreen Quickshell: deadline, SIGKILL escalation,
# output cap, failed start, and a run queued behind a dying child.
set -uo pipefail
here=$(dirname "$(realpath "$0")")
# Quickshell only loads types from inside its config folder, so run the test
# from a temporary one holding the test and the component under test.
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
cp "$here/gh-process/shell.qml" "$here/../GhProcess.qml" "$dir/"
log=$(QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software timeout 30 qs -p "$dir" --no-color 2>&1)
result=$(grep -o 'GHPROCESS_[A-Z]*.*' <<<"$log" | tail -1)
if [[ $result == GHPROCESS_PASS ]]; then
  echo "ok gh-process"
else
  echo "${result:-GHPROCESS_FAIL no result}" >&2
  grep -i -E 'error|warn' <<<"$log" | grep -v -i wayland >&2
  exit 1
fi
