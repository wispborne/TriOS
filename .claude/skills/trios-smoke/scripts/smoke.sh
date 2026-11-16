#!/usr/bin/env bash
# Runs TriOS smoke tests in a sandbox. Run from the TriOS repo root.
#
#   smoke.sh sandbox <dir> --game <game folder> [--mod <id>]... [--set key=value]...
#   smoke.sh test    <dir> <integration_test file> [flutter test options]
#   smoke.sh live    <dir>                  start a live session (returns when it is ready)
#   smoke.sh do      <dir> <command> [key=value]...   send one command to the live session
#   smoke.sh run     <dir> <command> [key=value]... -- <command> ...   send several, stopping at the first that fails
#   smoke.sh stop    <dir>                  end the live session
#   smoke.sh sheets  <dir>                  put the pictures in out/ on a few sheets, four to a sheet
#   smoke.sh destroy <dir>                  remove the sandbox
#
# <dir> is the sandbox folder. `sandbox` options are those of sandbox.dart.
set -u

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(pwd)"

die() { echo "smoke: $*" >&2; exit 1; }

[ -f "$ROOT/pubspec.yaml" ] && grep -q '^name: trios$' "$ROOT/pubspec.yaml" \
  || die "run this from the TriOS repo root"

if command -v fvm >/dev/null 2>&1; then FLUTTER=(fvm flutter); DART=(fvm dart)
else FLUTTER=(flutter); DART=(dart); fi

case "$(uname -s)" in
  MINGW*|MSYS*|CYGWIN*) DEVICE=windows ;;
  Darwin) DEVICE=macos ;;
  *) DEVICE=linux ;;
esac

# Windows programs need Windows paths.
native() { if command -v cygpath >/dev/null 2>&1; then cygpath -w "$1"; else echo "$1"; fi; }

cmd="${1:-}"; [ $# -gt 0 ] && shift
[ -n "$cmd" ] || die "usage: smoke.sh sandbox|test|live|do|run|stop|sheets|destroy <dir> ..."
[ $# -gt 0 ] || die "$cmd needs the sandbox folder"
mkdir -p "$(dirname "$1")" 2>/dev/null
BOX="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"; shift
OUT="$BOX/out"

need_box() { [ -f "$BOX/data/.trios-smoke-sandbox" ] || die "$BOX is not a sandbox. Make one with: smoke.sh sandbox $BOX --game <game folder>"; }

# Windows cannot replace a program that is running, so the build fails after
# a long wait when a debug TriOS from this checkout is open.
need_free_build() {
  local exe="$ROOT/build/windows/x64/runner/Debug/TriOS.exe"
  [ "$DEVICE" = windows ] && [ -f "$exe" ] || return 0
  # Opening for append changes nothing in the file, and fails while it runs.
  ( : >> "$exe" ) 2>/dev/null \
    || die "a debug TriOS from this checkout is running (started from the IDE, or another smoke run). Close it first; do not stop it yourself."
}

# Starts flutter test on one file with the sandbox in its environment.
run_flutter_test() {
  TRIOS_DATA_DIR="$(native "$BOX/data")" TRIOS_SMOKE_OUT="$(native "$OUT")" \
    "${FLUTTER[@]}" test "$@" -d "$DEVICE"
}

# Percent-encodes every byte of a value for a URL. Left to curl, Git Bash
# rewrites a value that starts with / into a Windows path (`key name=/`), and
# Windows curl mangles characters outside ASCII (`text="Show…"`).
urlencode() { printf '%s' "$1" | od -An -v -tx1 | tr -d ' \n' | sed 's/\(..\)/%\1/g'; }

live_port() { sed -n 's/.*"port": *\([0-9]*\).*/\1/p' "$OUT/live.json" 2>/dev/null; }
live_pid() { sed -n 's/.*"pid": *\([0-9]*\).*/\1/p' "$OUT/live.json" 2>/dev/null; }

# True while the TriOS that a live session started is still running.
pid_is_trios() {
  [ -n "$1" ] || return 1
  if [ "$DEVICE" = windows ]; then
    tasklist //FI "PID eq $1" //NH 2>/dev/null | grep -qi '^TriOS\.exe'
  else
    kill -0 "$1" 2>/dev/null
  fi
}

# True when a live session is using the sandbox. A live.json left behind by a
# session that died is removed, so it does not block the next run.
live_in_use() {
  [ -f "$OUT/live.json" ] || return 1
  pid_is_trios "$(live_pid)" && return 0
  rm -f "$OUT/live.json"
  return 1
}

case "$cmd" in
  sandbox)
    "${DART[@]}" "$(native "$HERE/sandbox.dart")" create "$(native "$BOX")" "$@"
    ;;

  destroy)
    live_in_use && die "a live session is using $BOX. Run: smoke.sh stop $BOX"
    "${DART[@]}" "$(native "$HERE/sandbox.dart")" destroy "$(native "$BOX")"
    ;;

  test)
    need_box
    [ $# -gt 0 ] || die "test needs a file, such as integration_test/smoke_test.dart"
    live_in_use && die "a live session is using $BOX. Run: smoke.sh stop $BOX"
    need_free_build
    # Pictures from an earlier run would pass for this run's.
    rm -f "$OUT/result.json" "$OUT"/*.png
    # Everything goes to run.log. Only the build and the steps are shown here.
    began=$(date +%s)
    run_flutter_test "$@" 2>&1 | tee "$OUT/run.log" \
      | grep -a --line-buffered '^TRIOS_SMOKE \(started\|step\)\|Building .* application\|Built '
    status=${PIPESTATUS[0]}
    echo
    echo "---- result ----"
    echo "whole run: $(( $(date +%s) - began )) s, build and start included"
    if grep -aq '^TRIOS_SMOKE time:' "$OUT/run.log"; then
      echo "slowest steps:"
      grep -a '^TRIOS_SMOKE time:' "$OUT/run.log" | sed 's/^TRIOS_SMOKE time: *//' | sort -rn | head -n 5 | sed 's/^/  /'
    fi
    if grep -aq 'error MSB\|Build process failed\|Compilation failed\|Error: ' "$OUT/run.log" && ! grep -aq 'TRIOS_SMOKE started' "$OUT/run.log"; then
      echo "The build failed, so TriOS never started:"
      grep -a 'error MSB\|Build process failed\|Compilation failed\|Error: ' "$OUT/run.log" | cut -c1-400 | head -n 10
    fi
    grep -a 'TRIOS_SMOKE \(FAIL\|COMPLETE\|FAILED\)' "$OUT/run.log" || echo "No TRIOS_SMOKE result line: TriOS did not get to the end. Read $OUT/run.log"
    echo "pictures: $(ls "$OUT"/*.png 2>/dev/null | wc -l) in $OUT"
    echo "full output: $OUT/run.log"
    echo "TriOS log: $BOX/data/TriOS-log.log"
    if grep -aq 'TRIOS_SMOKE COMPLETE' "$OUT/run.log" && [ "$status" -eq 0 ]; then exit 0; fi
    [ "$status" -ne 0 ] && exit "$status"
    exit 1
    ;;

  live)
    need_box
    live_in_use && die "a live session is already running in $BOX (port $(live_port))"
    need_free_build
    : > "$OUT/live.log"
    # Fully detached, so this command can return while TriOS stays open.
    ( run_flutter_test integration_test/live_test.dart "$@" >> "$OUT/live.log" 2>&1; rm -f "$OUT/live.json" ) \
      < /dev/null > /dev/null 2>&1 &
    runner=$!
    disown "$runner" 2>/dev/null
    echo "Building and starting TriOS. This takes a few minutes the first time."
    for _ in $(seq 1 600); do
      [ -f "$OUT/live.json" ] && break
      kill -0 "$runner" 2>/dev/null || { tail -n 40 "$OUT/live.log"; die "TriOS did not start. Full output: $OUT/live.log"; }
      sleep 1
    done
    [ -f "$OUT/live.json" ] || die "TriOS did not start within 10 minutes. Output: $OUT/live.log"
    echo "live session ready on port $(live_port). Send commands with: smoke.sh do $BOX help"
    ;;

  do)
    need_box
    port="$(live_port)"
    [ -n "$port" ] || die "no live session in $BOX. Start one with: smoke.sh live $BOX"
    [ $# -gt 0 ] || set -- help
    name="$1"; shift
    query=""
    for pair in "$@"; do
      key="${pair%%=*}"; value=""
      [ "$pair" != "$key" ] && value="${pair#*=}"
      query="$query${query:+&}$key=$(urlencode "$value")"
    done
    answer="$(curl -sS --max-time 180 "http://127.0.0.1:$port/$name?$query")" \
      || die "the live session did not answer. Output: $OUT/live.log"
    echo "$answer"
    # A command that failed is a failed exit code, so `a && b` stops at it.
    case "$answer" in FAILED*) exit 1 ;; esac
    ;;

  run)
    # Several commands in one call, with -- between them:
    #   smoke.sh run <dir> tap text=Tool -- wait ms=300 -- screen kind=field
    # They run in order and stop at the first that fails. One call costs one
    # start of bash and curl, where `do` costs that for every command.
    need_box
    port="$(live_port)"
    [ -n "$port" ] || die "no live session in $BOX. Start one with: smoke.sh live $BOX"
    [ $# -gt 0 ] || die "run needs commands, with -- between them"
    query=""; number=0; first=1
    for arg in "$@"; do
      if [ "$arg" = "--" ]; then number=$((number + 1)); first=1; continue; fi
      if [ "$first" = 1 ]; then
        # The command's own name. `_` cannot clash with something it takes.
        key="_"; value="$arg"; first=0
      else
        key="${arg%%=*}"; value=""
        [ "$arg" != "$key" ] && value="${arg#*=}"
      fi
      query="$query${query:+&}$number.$key=$(urlencode "$value")"
    done
    answer="$(curl -sS --max-time 900 "http://127.0.0.1:$port/batch?$query")" \
      || die "the live session did not answer. Output: $OUT/live.log"
    echo "$answer"
    case "$answer" in *$'\n'FAILED*|FAILED*) exit 1 ;; esac
    ;;

  stop)
    live_in_use || { echo "no live session in $BOX"; exit 0; }
    port="$(live_port)"; pid="$(live_pid)"
    # Ask it to close, then wait until TriOS is gone, so the next run can
    # rebuild the program.
    if curl -sS --max-time 10 "http://127.0.0.1:$port/quit" >/dev/null 2>&1; then
      for _ in $(seq 1 30); do pid_is_trios "$pid" || break; sleep 1; done
    fi
    if pid_is_trios "$pid"; then
      # It did not quit on its own. Stop the one TriOS this session started.
      if [ "$DEVICE" = windows ]; then taskkill //PID "$pid" //F >/dev/null 2>&1; else kill "$pid" 2>/dev/null; fi
      for _ in $(seq 1 10); do pid_is_trios "$pid" || break; sleep 1; done
    fi
    rm -f "$OUT/live.json"
    # The test run ends without TriOS's own shutdown, so its lock file stays
    # and the next start would report a crash. This was a normal stop.
    rm -f "$BOX/data/running.lock"
    echo "live session stopped"
    ;;

  sheets)
    # Four pictures to a sheet, each with its file name.
    "${DART[@]}" "$(native "$HERE/sheets.dart")" "$(native "$OUT")"
    ;;

  *) die "unknown command $cmd" ;;
esac
