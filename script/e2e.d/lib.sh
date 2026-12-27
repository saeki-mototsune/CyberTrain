# The mechanics the end-to-end scripts share (script/generators-e2e,
# script/test-command-e2e, script/static-e2e, script/cross-e2e,
# script/e2e-legs), sourced by each of them; not a script
# of its own. What a scenario checks stays in the script; what is here only
# runs, reports and cleans up. The scenarios of the packages
# cybertrain-authentication (script/application-e2e, which script/auth-e2e
# runs) and cybertrain-agent (script/served-e2e) source this file too:
#
#   e2e_init NAME         the name every line starts with; ROOT, the checkout
#   e2e_scenario NAME     the scenario a line names, and its clock (`+Ns`)
#   step MESSAGE          one line of progress, with the seconds elapsed
#   fail MESSAGE          the failure, the server log's tail when a server
#                         ran, where the app was left; exit 1
#   expect_equal WHAT EXPECTED ACTUAL
#   expect_contains WHAT NEEDLE HAYSTACK
#   expect_header WHAT REGEXP FILE (case-insensitive, like header names)
#   e2e_use_cli           `cybertrain` is this checkout's CLI, or with
#                         CYBERTRAIN_E2E_CLI=gem the one on PATH
#   without_spinel CMD... CMD with no Spinel to be had: `spin` and `spinel`
#                         on PATH only record the call, and CYBERTRAIN_HOME is
#                         empty. Fails when CMD called either; its status is
#                         CMD's
#   e2e_workdir NAME      a new scratch directory, in TMPDIR
#   free_port             a TCP port nothing listens on
#   start_server LOG CMD...  CMD in the background, its output in LOG
#   wait_for_up BASE PORT    until BASE/up.html answers (30 s at most, in all)
#   stop_server           the server and the SMTP receiver, if running (on
#                         EXIT too)
#   form_token PAGE       the authenticity_token of the first form in PAGE
#   post_status JAR URL FIELD...  a url-encoded POST with the cookie jar:
#                         prints the status and the redirect
#   same_tree WHAT A B [-x PATH | -r SED]...
#                         fails unless two directories hold the same files
#                         with the same bytes (links: the same targets,
#                         never followed), but for those named
#
# Every line a script prints carries the seconds since its scenario started,
# or since the script did when it has no scenarios, so a CI log shows where
# the minutes go. The first failure stops the script and leaves the
# scratch directory (E2E_LEFT) in place to look at.
#
# Bash only (arrays, `local`); the scripts set `set -euo pipefail`.

# shellcheck shell=bash

E2E_NAME=e2e
E2E_SCENARIO=""
E2E_STARTED=0
# The directory a failure names as left in place.
E2E_LEFT=""
# The running server's log, which a failure shows the end of.
SERVER_LOG=""
SERVER_PID=""
SMTP_PID=""
# Background compiles a scenario started (bg_started) and has not reaped yet:
# stopped on exit, a failure's included, children first.
E2E_BG_PIDS=""

e2e_init() {
  E2E_NAME=$1
  ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
  E2E_STARTED=$SECONDS
  trap stop_server EXIT
}

e2e_scenario() {
  E2E_SCENARIO=$1
  E2E_STARTED=$SECONDS
}

step() {
  if [ -n "$E2E_SCENARIO" ]; then
    echo "$E2E_NAME [$E2E_SCENARIO +$((SECONDS - E2E_STARTED))s]: $*"
  else
    echo "$E2E_NAME +$((SECONDS - E2E_STARTED))s: $*"
  fi
}

fail() {
  local who=$E2E_NAME
  [ -n "$E2E_SCENARIO" ] && who="$E2E_NAME [$E2E_SCENARIO]"
  echo "$who: FAIL: $*" >&2
  if [ -n "${SERVER_LOG:-}" ] && [ -f "$SERVER_LOG" ]; then
    echo "--- server log" >&2
    tail -n 40 "$SERVER_LOG" >&2
  fi
  [ -n "$E2E_LEFT" ] && echo "$who: the app is in $E2E_LEFT" >&2
  exit 1
}

# `expect_equal WHAT EXPECTED ACTUAL`
expect_equal() {
  [ "$2" = "$3" ] || fail "$1: expected '$2', got '$3'"
}

# `expect_contains WHAT NEEDLE HAYSTACK`
expect_contains() {
  case "$3" in
    *"$2"*) ;;
    *) fail "$1: no '$2' in: $(printf '%s' "$3" | head -c 400)" ;;
  esac
}

# `expect_header WHAT REGEXP FILE`
expect_header() {
  grep -qi "$2" "$3" || { cat "$3" >&2; fail "$1: no header matching $2"; }
}

# The functions are defined here and called by the scripts.
# shellcheck disable=SC2317
e2e_use_cli() {
  case "${CYBERTRAIN_E2E_CLI:-checkout}" in
    checkout)
      cybertrain() {
        ruby -I"$ROOT" "$ROOT/exe/cybertrain" "$@"
      }
      ;;
    gem)
      command -v cybertrain > /dev/null || { echo "$E2E_NAME: CYBERTRAIN_E2E_CLI=gem, but no cybertrain on PATH" >&2; exit 2; }
      echo "$E2E_NAME: the installed gem's CLI, $(command -v cybertrain)"
      cybertrain() {
        command cybertrain "$@"
      }
      ;;
    *)
      echo "$E2E_NAME: CYBERTRAIN_E2E_CLI is checkout or gem, not $CYBERTRAIN_E2E_CLI" >&2
      exit 2
      ;;
  esac
}

# `without_spinel CMD...`: what an application's pull request runs (`cybertrain
# test`, `cybertrain check`) must not need, nor quietly use, a Spinel that
# happens to be installed here (docs/design.md D228).
without_spinel() {
  local dir got=0
  dir=$(e2e_workdir no-spinel)
  mkdir "$dir/bin"
  printf '#!/bin/sh\necho "$0 $*" >> "%s/called"\nexit 97\n' "$dir" > "$dir/bin/spin"
  cp "$dir/bin/spin" "$dir/bin/spinel"
  chmod +x "$dir/bin/spin" "$dir/bin/spinel"
  (
    export PATH="$dir/bin:$PATH" CYBERTRAIN_HOME="$dir/home"
    "$@"
  ) || got=$?
  if [ -e "$dir/called" ]; then
    cat "$dir/called" >&2
    fail "$*: ran Spinel"
  fi
  rm -rf "$dir"
  return "$got"
}

# `e2e_workdir NAME`: prints the new directory's path.
e2e_workdir() {
  mktemp -d "${TMPDIR:-/tmp}/$1.XXXXXX"
}

free_port() {
  ruby -rsocket -e 'server = TCPServer.new("127.0.0.1", 0); puts server.addr[1]; server.close'
}

start_server() {
  SERVER_LOG=$1
  shift
  "$@" > "$SERVER_LOG" 2>&1 &
  SERVER_PID=$!
}

# `wait_for_up BASE PORT`: probes BASE/up.html every half second while the
# server starts, until it answers or 30 seconds have gone by in all (SECONDS,
# whole seconds: 29 to 30). Each probe and each pause is capped to what
# remains, so a server that accepts the connection and never answers ends
# the wait at the deadline as well, with the failure and the server's log.
wait_for_up() {
  local deadline=$((SECONDS + 30)) left
  while left=$((deadline - SECONDS)); [ "$left" -gt 0 ]; do
    if curl -fsS --max-time "$left" -o /dev/null "$1/up.html" 2>/dev/null; then
      return 0
    fi
    left=$((deadline - SECONDS))
    [ "$left" -gt 0 ] || break
    # left is a whole number of seconds, at least 1: half a second fits.
    sleep 0.5
  done
  fail "the server did not answer on port $2 within 30 seconds"
}

# `kill_tree PID`: PID and every process under it (pgrep -P: Linux and
# macOS), children first; killing a shell alone leaves the compiler it
# started running.
kill_tree() {
  local child
  for child in $(pgrep -P "$1" 2>/dev/null); do
    kill_tree "$child"
  done
  kill "$1" 2>/dev/null || true
}

# `bg_started PID` records a background job for stop_server; `bg_wait PID`
# waits for it, returns its status, and forgets it.
bg_started() {
  E2E_BG_PIDS="$E2E_BG_PIDS $1"
}

bg_wait() {
  local rc=0
  wait "$1" || rc=$?
  E2E_BG_PIDS=$(printf '%s\n' $E2E_BG_PIDS | grep -vx "$1" | tr '\n' ' ' || true)
  return "$rc"
}

stop_server() {
  local pid
  for pid in $E2E_BG_PIDS; do
    kill_tree "$pid"
    wait "$pid" 2>/dev/null || true
  done
  E2E_BG_PIDS=""
  if [ -n "$SERVER_PID" ]; then
    kill "$SERVER_PID" 2>/dev/null || true
    wait "$SERVER_PID" 2>/dev/null || true
    SERVER_PID=""
  fi
  if [ -n "$SMTP_PID" ]; then
    kill "$SMTP_PID" 2>/dev/null || true
    wait "$SMTP_PID" 2>/dev/null || true
    SMTP_PID=""
  fi
}

# The authenticity_token of the first form in a page.
form_token() {
  printf '%s' "$1" | sed -n 's/.*name="authenticity_token" value="\([^"]*\)".*/\1/p' | head -n 1
}

# `post_status JAR URL FIELD...`: POSTs the url-encoded fields with the
# cookie jar, and prints the status and the redirect.
post_status() {
  local jar=$1 url=$2
  shift 2
  local args=()
  for field in "$@"; do
    args+=(--data-urlencode "$field")
  done
  curl -sS -o /dev/null -w '%{http_code} %{redirect_url}' -c "$jar" -b "$jar" "${args[@]}" "$url"
}

# `same_tree WHAT A B [-x PATH | -r SED]...`: directories A and B must hold
# the same files (regular files and symbolic links, by their path relative
# to the directory, `./...`), each of the same kind on both sides: two
# regular files with the same bytes, two symbolic links with the same
# target (`readlink`, never followed, so two identical dangling links are
# the same and a link is not the file it points to). Directories
# themselves, empty ones included, are not compared. `-x PATH` leaves that
# path out of both; `-r SED` rewrites every path through the sed
# expression before the two lists are matched (for a name that differs by
# design, such as a timestamp), and each rewritten name must stand for one
# file on each side. Every difference is listed before the failure: the
# paths only one side has, then the pairs that are a link on one side and
# a regular file on the other, the links whose targets differ and the
# files whose bytes differ, each with a diff.
same_tree() {
  local what=$1 a=$2 b=$3
  shift 3
  local excludes=(-e "") renames=(-e "")
  while [ $# -gt 0 ]; do
    case "$1" in
      -x) excludes+=(-e "$2") ;;
      -r) renames+=(-e "$2") ;;
      *) fail "same_tree: $1 is not -x or -r" ;;
    esac
    shift 2
  done
  local tab index_a index_b joined
  tab=$(printf '\t')
  index_a=$(mktemp)
  index_b=$(mktemp)
  joined=$(mktemp)
  tree_index "$a" > "$index_a"
  tree_index "$b" > "$index_b"
  local problems="" dup only name pa pb
  dup=$(cut -f 1 "$index_a" | uniq -d)
  [ -z "$dup" ] || problems+="more than one file in $a is named: $dup"$'\n'
  dup=$(cut -f 1 "$index_b" | uniq -d)
  [ -z "$dup" ] || problems+="more than one file in $b is named: $dup"$'\n'
  only=$(LC_ALL=C comm -3 <(cut -f 1 "$index_a") <(cut -f 1 "$index_b"))
  [ -z "$only" ] || problems+="only in $a (flush left) or in $b (indented):"$'\n'"$only"$'\n'
  # The pairs to a file, not a process substitution: a join that failed
  # part-way would end the loop early and the trees would pass.
  if ! LC_ALL=C join -t "$tab" "$index_a" "$index_b" > "$joined"; then
    rm -f "$index_a" "$index_b" "$joined"
    fail "$what: same_tree: join failed on the two lists of files"
  fi
  local ta tb
  while IFS=$'\t' read -r name pa pb; do
    ta="regular file" tb="regular file"
    if [ -L "$a/$pa" ]; then ta="symbolic link"; fi
    if [ -L "$b/$pb" ]; then tb="symbolic link"; fi
    if [ "$ta" != "$tb" ]; then
      problems+="differs: $name ($pa, $pb): a $ta in $a, a $tb in $b"$'\n'
    elif [ "$ta" = "symbolic link" ]; then
      if [ "$(readlink "$a/$pa")" != "$(readlink "$b/$pb")" ]; then
        problems+="differs: $name ($pa, $pb): links to $(readlink "$a/$pa") and to $(readlink "$b/$pb")"$'\n'
      fi
    elif ! cmp -s "$a/$pa" "$b/$pb"; then
      # diff exits 1 on a difference: `|| true`, or set -e would end the
      # script here, before fail.
      problems+="differs: $name ($pa, $pb):"$'\n'"$(diff -u "$a/$pa" "$b/$pb" | head -n 40 || true)"$'\n'
    fi
  done < "$joined"
  rm -f "$index_a" "$index_b" "$joined"
  if [ -n "$problems" ]; then
    printf '%s' "$problems" >&2
    fail "$what: the trees differ (above)"
  fi
}

# same_tree's list of one directory: NAME<TAB>PATH a line, sorted by NAME,
# the path after the renames (excludes and renames are same_tree's locals;
# the empty -e of each matches nothing and changes nothing).
tree_index() {
  local path
  (cd "$1" && find . \( -type f -o -type l \)) | { grep -vxF "${excludes[@]}" || true; } |
    while IFS= read -r path; do
      printf '%s\t%s\n' "$(printf '%s\n' "$path" | sed "${renames[@]}")" "$path"
    done | LC_ALL=C sort -t "$(printf '\t')" -k 1,1
}
