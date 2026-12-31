#!/usr/bin/env bash
# The tests, as `make test' runs them: each test file in an Emacs of its own,
# JOBS at a time, each with a temp folder of its own (TEST_TMP); a line as
# each ends, then one summary of all, each unexpected result named with its
# file. The slowest start first, by their times in the last run (kept in
# .test-times, or the file TEST_TIMES names, which several checkouts may
# share; a file not timed yet, by its size), so each gets a job while
# the rest share the others. A file slower than its share of the run (the
# files' times over JOBS) runs in parts, its tests shared out by their
# times, so the run isn't as long as it.
#
#   scripts/test.sh EMACS [ARG...] -- FILE...
#
# EMACS and its ARGs run a test file (its load-path...); each FILE that isn't
# a test file (*-tests.el: the test helper) is loaded before each test file.
# JOBS (default: the number of CPUs): Emacs at once; JOBS=1, every file in
# one Emacs, one after the other. A file failing: its log shown, then the
# summary; the run's folder kept (its tests' temp folders, their logs).
#
# Out of reach of the user's Emacs server: Emacs puts a server's socket in
# a folder, XDG_RUNTIME_DIR's emacs/ (else TMPDIR's emacsUID/), where
# emacsclient looks for it. An Emacs that ever started a server stops, as
# it exits, the one its global `server-name' names there, and deletes its
# socket when it doesn't answer at once (an Emacs busy): in the user's
# folder, the user's. So each test Emacs runs with an XDG_RUNTIME_DIR and
# a TMPDIR of its own (in /tmp: a socket's path has at most about 104
# characters), without EMACS_SOCKET_NAME, and the user's folders given as
# TEST_USER_SOCKET_DIRS (a colon between two). The user's socket there
# (`server') deleted or made anew by the end, the run fails, saying so.
#
# Stopped (TERM, INT, HUP), it ends what it started, and exits with 130:
# each test Emacs (and the one compiling yaml.el), known by the pid it was
# started with, and what runs under it. KILL for what TERM doesn't end: an
# Emacs told to end as it starts can hang on macOS. (What a test leaves
# running, its Emacs ends as it exits: the test helper.)
# Exit status: 0 every test as expected, 1 not, or the user's socket changed.

set -o pipefail

case "${1:-}" in
  -h|--help) sed -n '2,/^$/{s/^# \{0,1\}//;p;}' "$0"; exit 0 ;;
esac

emacs=()
while [ $# -gt 0 ] && [ "$1" != -- ]; do emacs+=("$1"); shift; done
[ $# -gt 0 ] || { echo "test.sh: EMACS [ARG...] -- FILE..." >&2; exit 2; }
shift
helpers=() tests=()
for file in "$@"; do
  case "$file" in
    *-tests.el) tests+=("$file") ;;
    *) helpers+=("$file") ;;
  esac
done
[ ${#tests[@]} -gt 0 ] || { echo "test.sh: no test file (*-tests.el)" >&2; exit 2; }
loads=()
for file in "${helpers[@]}"; do loads+=(--load "$file"); done

JOBS=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)}

# ====== THE USER'S EMACS SERVER ======

# Their socket folders, as Emacs finds them: TMPDIR's, and XDG_RUNTIME_DIR's
# (Emacs's first, when set).
user_dirs=${TMPDIR:-/tmp}
user_dirs=${user_dirs%/}/emacs$(id -u)
[ -z "${XDG_RUNTIME_DIR:-}" ] || user_dirs=$user_dirs:${XDG_RUNTIME_DIR%/}/emacs

inode() { ls -di "$1" 2>/dev/null | awk '{ print $1 }'; }

# Their sockets: "INODE FILE" each, `server' in each folder that has it.
user_sockets() {
  local IFS=: dir
  for dir in $user_dirs; do
    if [ -e "$dir/server" ]; then echo "$(inode "$dir/server") $dir/server"; fi
  done
}

# Those of BEFORE (`user_sockets' lines) still as they were; else each
# deleted or made anew said, status 1.
user_sockets_kept() {
  local status=0 was file now
  while read -r was file; do
    [ -n "$file" ] || continue
    now=$(inode "$file")
    if [ -z "$now" ]; then
      echo "test.sh: the run deleted your Emacs server's socket, $file (or your Emacs stopped its server meanwhile): M-x server-start makes it again" >&2
      status=1
    elif [ "$now" != "$was" ]; then
      echo "test.sh: the run made your Emacs server's socket anew, $file (or your Emacs started its server again meanwhile)" >&2
      status=1
    fi
  done <<EOF
$1
EOF
  return "$status"
}

before=$(user_sockets)
own=$(mktemp -d /tmp/agent-workspace-tests.XXXXXX) || exit 2
trap 'rm -rf "$own"' EXIT
unset EMACS_SOCKET_NAME

# This process, one in the background, becomes COMMAND... with a socket
# folder of its own, ID in OWN: XDG_RUNTIME_DIR, its TMPDIR in it. Its pid
# is then COMMAND's, kept in OWN/pids while it runs (`stop').
in_own() {
  local dir=$own/$1
  shift
  mkdir -p "$dir/tmp"
  export XDG_RUNTIME_DIR=$dir TMPDIR=$dir/tmp/ TEST_USER_SOCKET_DIRS=$user_dirs
  exec "$@"
}

# The command just started in the background as ID waited for: its status.
wait_for() {
  local status=0
  echo "$!" >"$own/pids/$1"
  wait "$!" || status=$?
  rm -f "$own/pids/$1"
  return "$status"
}

# PID and what runs under it, now.
tree() {
  local child
  echo "$1"
  for child in $(pgrep -P "$1"); do tree "$child"; done
}

# Those of PID... still running.
running() {
  [ $# -eq 0 ] || ps -o pid=,stat= -p "$(IFS=,; echo "$*")" | awk '$2 !~ /^[ZX]/ { print $1 }'
}

# Stopped: its jobs too, their Emacs and what those run (not the processes
# that started it: make, a script running make). An Emacs is found by its
# own pid, its job maybe ended first by whoever stops them all. It has 8 s
# (TEST_STOP_SECONDS): as it ends it closes its crews, and waits for them.
stop() {
  local pids=() pid end=$((SECONDS + ${TEST_STOP_SECONDS:-8}))
  trap '' INT TERM HUP
  echo "test.sh: stopped; the run's folder: ${run:-none}" >&2
  for pid in $(jobs -p) $(cat "$own"/pids/* 2>/dev/null); do
    # shellcheck disable=SC2207 # pids
    pids+=($(tree "$pid"))
  done
  [ ${#pids[@]} -eq 0 ] || kill -TERM "${pids[@]}" 2>/dev/null
  while [ -n "$(running "${pids[@]+"${pids[@]}"}")" ]; do
    if [ "$SECONDS" -ge "$end" ]; then
      # shellcheck disable=SC2046 # pids
      kill -KILL $(running "${pids[@]}") 2>/dev/null
      break
    fi
    sleep 0.1
  done
  # Each by its pid: in a trap that interrupted a wait, bash 5.3's plain
  # `wait' can say "pid N is not a child of this shell" without end.
  for pid in $(jobs -p); do wait "$pid" 2>/dev/null; done
  exit 130
}
run=''
mkdir "$own/pids"
trap stop INT TERM HUP

# yaml.el, which reads a project's flows, compiled for this run where it's on
# the load-path from source: half a second, and a flow file is read about ten
# times as fast. By this Emacs, out of the dependency's folder: another one's
# .elc may not load. Not compiled: its source.
for i in "${!emacs[@]}"; do
  [ "${emacs[i]}" = -L ] || continue
  yaml=${emacs[i + 1]:-}/yaml.el
  { [ -f "$yaml" ] && [ ! -f "${yaml}c" ]; } || continue
  mkdir "$own/compiled"
  cp "$yaml" "$own/compiled/"
  in_own yaml "${emacs[0]}" -Q --batch -f batch-byte-compile "$own/compiled/yaml.el" >/dev/null 2>&1 </dev/null &
  if wait_for yaml; then
    emacs=("${emacs[0]}" -L "$own/compiled" "${emacs[@]:1}")
  fi
  break
done

# One Emacs, as before: its own output, its exit status.
if [ "$JOBS" -le 1 ]; then
  for file in "${tests[@]}"; do loads+=(--load "$file"); done
  in_own all "${emacs[@]}" --eval '(setq ert-load-file-name "test-results")' "${loads[@]}" \
         -f ert-run-tests-batch-and-exit </dev/null &
  wait_for all
  status=$?
  user_sockets_kept "$before" || status=1
  exit "$status"
fi

# The last run's times: "SECONDS FILE" a file's (all its tests), "SECONDS
# FILE TEST" a test's.
TIMES=${TEST_TIMES:-.test-times}
tmp=${TMPDIR:-/tmp}
run=$(mktemp -d "${tmp%/}/agent-workspace-tests.XXXXXX") || exit 2

# ====== THE JOBS ======

# A line each, slowest first: SECONDS FILE PART PARTS KIND TEST..., KIND
# `all' (its file's tests), `only' (these TESTs), `but' (all but these: the
# tests of its other parts; a test not timed yet runs there). A file not
# timed yet: its size for its seconds, so it starts before the timed ones.
plan() {
  local file
  for file in "${tests[@]}"; do
    printf '%s %s\n' "$file" "$(wc -c <"$file" | tr -d ' ')"
  done | awk -v jobs="$JOBS" -v times="$TIMES" '
    BEGIN {
      while ((getline line < times) > 0) {
        n = split(line, f, " ")
        if (n == 2) took[f[2]] = f[1]
        else if (n == 3) { k = ++count[f[2]]; name[f[2], k] = f[3]; secs[f[2], k] = f[1] }
      }
    }
    { files[++nf] = $1; size[$1] = $2; if ($1 in took) total += took[$1] }
    END {
      share = total / jobs
      for (i = 1; i <= nf; i++) {
        file = files[i]
        if (!(file in took)) { print size[file], file, 1, 1, "all"; continue }
        parts = 1
        if (share > 0 && took[file] > share) parts = int(took[file] / share + 0.999)
        if (parts > count[file]) parts = count[file]
        if (parts <= 1) { print took[file], file, 1, 1, "all"; continue }
        # Its tests, slowest first, each to the part with the least so far.
        n = count[file]
        for (a = 1; a <= n; a++) order[a] = a
        for (a = 1; a <= n; a++)
          for (b = a + 1; b <= n; b++)
            if (secs[file, order[b]] > secs[file, order[a]]) { t = order[a]; order[a] = order[b]; order[b] = t }
        for (p = 1; p <= parts; p++) { load[p] = 0; names[p] = "" }
        for (a = 1; a <= n; a++) {
          least = 1
          for (p = 2; p <= parts; p++) if (load[p] < load[least]) least = p
          load[least] += secs[file, order[a]]
          names[least] = names[least] " " name[file, order[a]]
        }
        others = ""
        for (p = 2; p <= parts; p++) others = others names[p]
        print load[1], file, 1, parts, "but" others
        for (p = 2; p <= parts; p++) print load[p], file, p, parts, "only" names[p]
      }
    }' | sort -rn -k1,1
}

# A job's id (its log, its temp folder) and its name in what's said.
job_id() { if [ "$4" = 1 ]; then basename "$2" .el; else echo "$(basename "$2" .el).$3"; fi; }
job_label() { if [ "$4" = 1 ]; then echo "$2"; else echo "$2 (part $3 of $4)"; fi; }

# The numbers of a job's run, from ERT's last line ("Ran 29 tests, 28
# results as expected, 1 unexpected, 0 skipped (..., 61.2 sec)"): TESTS
# EXPECTED UNEXPECTED SKIPPED SECONDS, or nothing (it ended before).
numbers() {
  sed -n -E '/^(Aborted: )?Ran [0-9]+ tests?, / {
    s/^Ran ([0-9]+) tests?, ([0-9]+) results? as expected, ([0-9]+) unexpected(, ([0-9]+) skipped)? \(.*, ([0-9.]+) sec\).*/\1 \2 \3 \5 \6/p
  }' "$1" | tail -n 1 | awk '{ if (NF == 4) print $1, $2, $3, 0, $4; else print }'
}

# ERT's own list of a job's unexpected (or skipped) results: their names.
listed() {
  awk -v kind="$2" '
    $0 ~ "^[0-9]+ " kind " results?:$" { on = 1; next }
    on && NF == 0 { on = 0 }
    on { print $2 }' "$1"
}

# Its tests' times, from ERT's line as each ends ("   passed  3/29  NAME
# (1.2 sec)"): "SECONDS FILE TEST" each.
test_times() {
  sed -n -E 's/^ *[A-Za-z]+ +[0-9]+\/[0-9]+ +([^ ]+) \(([0-9.]+) sec\).*/\2 \1/p' "$1" |
    awk -v file="$2" '{ print $1, file, $2 }'
}

# A job: its file's tests (KIND, TESTs: see `plan'), in an Emacs of its own.
run_job() {
  local file=$2 part=$3 parts=$4 kind=$5 id label status line select
  shift 5
  id=$(job_id - "$file" "$part" "$parts")
  label=$(job_label - "$file" "$part" "$parts")
  case "$kind" in
    all) select=t ;;
    only) select="(satisfies (lambda (test) (memq (ert-test-name test) '($*))))" ;;
    but) select="(satisfies (lambda (test) (not (memq (ert-test-name test) '($*)))))" ;;
  esac
  mkdir -p "$run/$id"
  TEST_TMP="$run/$id" in_own "$id" "${emacs[@]}" --eval "(setq ert-load-file-name \"test-results-$id\")" \
    "${loads[@]}" --load "$file" --eval "(ert-run-tests-batch-and-exit '$select)" \
    >"$run/$id.log" 2>&1 </dev/null &
  wait_for "$id"
  status=$?
  rm -rf "${own:?}/$id"
  echo "$status" >"$run/$id.status"
  line=$(numbers "$run/$id.log")
  if [ -z "$line" ]; then
    printf '  %-7s %s: no results, exit status %s\n' ENDED "$label" "$status"
  else
    # shellcheck disable=SC2086 # its numbers, a word each
    set -- $line
    if [ "$status" = 0 ]; then
      printf '  %-7s %s: %s tests%s, %.1f s\n' passed "$label" "$1" \
        "$([ "$4" = 0 ] || echo ", $4 skipped")" "$5"
    else
      printf '  %-7s %s: %s tests, %s unexpected, %.1f s\n' FAILED "$label" "$1" "$3" "$5"
    fi
  fi
}

plan >"$run/jobs"
split=$(awk '$4 > 1 && $3 == 1 { printf "%s%s in %s parts", (n++ ? ", " : ""), $2, $4 }' "$run/jobs")
echo "Running ${#tests[@]} test files${split:+ ($split)}, ${JOBS} at a time ($run)"
# shellcheck disable=SC2086 # its tests, a word each
while read -r seconds file part parts kind names; do
  while [ "$(jobs -pr | wc -l | tr -d ' ')" -ge "$JOBS" ]; do sleep 0.1; done
  run_job "$seconds" "$file" "$part" "$parts" "$kind" $names &
done <"$run/jobs"
wait

# ====== SUMMARY ======

total=0 expected=0 unexpected=0 skipped=0 failed=()
: >"$run/times"
: >"$run/untimed"
while read -r seconds file part parts kind names; do
  id=$(job_id - "$file" "$part" "$parts")
  status=$(cat "$run/$id.status" 2>/dev/null || echo 1)
  line=$(numbers "$run/$id.log")
  if [ -n "$line" ]; then
    # shellcheck disable=SC2086 # its numbers, a word each
    set -- $line
    total=$((total + $1)) expected=$((expected + $2)) unexpected=$((unexpected + $3)) skipped=$((skipped + $4))
    test_times "$run/$id.log" "$file" >>"$run/times"
  else
    echo "$file" >>"$run/untimed"
  fi
  [ "$status" = 0 ] && [ -n "$line" ] || failed+=("$file $part $parts")
done <"$run/jobs"

# Kept for the next run: a file's tests' times, and their sum, its own; a
# file not run this time, or a part of it without results (its times not
# whole), keeps what it had. Written aside, under a name of this run's own,
# then moved: of two runs ending at once, one's file is there, whole.
awk 'FILENAME == ARGV[1] { untimed[$1] = 1; next } !($2 in untimed)' \
    "$run/untimed" "$run/times" >"$run/timed"
if [ -s "$run/timed" ]; then
  mkdir -p "$(dirname "$TIMES")"
  if new=$(mktemp "$TIMES.XXXXXX"); then
    {
      cat "$run/timed"
      awk '{ sum[$2] += $1 } END { for (file in sum) print sum[file], file }' "$run/timed"
      if [ -f "$TIMES" ]; then
        awk 'NR == FNR { ran[$2] = 1; next } !($2 in ran)' "$run/timed" "$TIMES"
      fi
    } | sort -k2,2 -k1,1rn >"$new" && mv -f "$new" "$TIMES"
    rm -f "$new" # moved, or not written whole
  fi
fi

for job in "${failed[@]+"${failed[@]}"}"; do
  # shellcheck disable=SC2086 # its file, part and parts
  set -- - $job
  printf '\n====== %s ======\n\n' "$(job_label "$@")"
  cat "$run/$(job_id "$@").log"
done

echo
echo "Ran ${total} tests in ${#tests[@]} files, ${expected} results as expected, ${unexpected} unexpected, ${skipped} skipped (${SECONDS} s, ${JOBS} at a time)"
if [ "$skipped" -gt 0 ]; then
  echo
  echo "${skipped} skipped:"
  while read -r seconds file part parts kind names; do
    for test in $(listed "$run/$(job_id - "$file" "$part" "$parts").log" skipped); do
      printf '  SKIPPED  %s (%s)\n' "$test" "$file"
    done
  done <"$run/jobs"
fi
if [ ${#failed[@]} -gt 0 ]; then
  echo
  echo "Unexpected:"
  for job in "${failed[@]}"; do
    # shellcheck disable=SC2086 # its file, part and parts
    set -- - $job
    names=$(listed "$run/$(job_id "$@").log" unexpected)
    if [ -z "$names" ]; then
      printf '   ENDED  %s: no results, exit status %s\n' "$(job_label "$@")" \
        "$(cat "$run/$(job_id "$@").status" 2>/dev/null || echo '?')"
    fi
    for test in $names; do
      printf '   FAILED  %s (%s)\n' "$test" "$2"
    done
  done
  echo
  echo "Its logs and temp folders: $run"
  user_sockets_kept "$before"
  exit 1
fi
rm -rf "${run:?}"
user_sockets_kept "$before" || exit 1
