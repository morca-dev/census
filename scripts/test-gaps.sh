#!/bin/sh
# Hours the archive hasn't published (#323), against an archive this script
# serves from a directory (tests/fake_archive.py), with yesterday's hours, so
# none is overdue:
#   - a missing hour with a later one published is skipped and recorded,
#   - gharchive_gaps defers while it is missing, and once it is there loads
#     the day again: the same rows as a day that had every hour,
#   - it gives up on an hour past GHARCHIVE_GAP_DAYS,
#   - the day fails when no later hour is published, or when more than three
#     hours are missing.
#
#   pixi run test-gaps     # needs `pixi run build` (or build-gharchive and
#                          # build-gharchive-gaps) first
set -eu
cd "$(dirname "$0")/.."
W=$(mktemp -d "${TMPDIR:-/tmp}/census-test-gaps.XXXXXX")
server=""
trap '[ -z "$server" ] || { kill "$server"; wait "$server" || :; } 2>/dev/null; rm -rf "$W"' EXIT
fail() {
    echo "FAIL: $*" >&2
    for l in "$W"/*.log; do echo "--- $l" >&2; tail -n 25 "$l" >&2; done
    exit 1
}

DAY=$(python3 -c 'import datetime as d; print((d.datetime.now(d.timezone.utc) - d.timedelta(days=1)).date())')
mkdir "$W/archive"
hour() { python3 tests/fake_archive.py --hour "$W/archive" "$DAY" "$1"; }
drop() { for h in "$@"; do rm -f "$W/archive/$DAY-$h.json.gz"; done; }
all() { h=0; while [ $h -lt 24 ]; do hour $h; h=$((h + 1)); done; }
all
python3 tests/fake_archive.py "$W/archive" "$W/port" &
server=$!
n=0
while [ ! -f "$W/port" ]; do
    n=$((n + 1))
    [ $n -lt 100 ] || fail "the archive didn't start"
    sleep 0.1
done
export GHARCHIVE_BASE="http://127.0.0.1:$(cat "$W/port")"
export GHARCHIVE_EVENTS=off GHARCHIVE_PARALLEL=4
unset GHARCHIVE_HOURS GHARCHIVE_OPENDIGGER_FROM GHARCHIVE_MISSING_AFTER_HOURS GHARCHIVE_GAP_DAYS

run() { # NAME WAREHOUSE PIPELINE: runs yesterday, its output in NAME.log
    MORCA_WAREHOUSE=$W/$2 MORCA_LOGS=$W/logs "./build/$3" run --partitions "$DAY" > "$W/$1.log" 2>&1
}
says() { grep -qF "$2" "$W/$1.log" || fail "$1: no \"$2\""; }
mojo build -I src tools/dump_index.mojo -o "$W/dump_index"
rows() { MORCA_WAREHOUSE=$W/$1 "$W/dump_index" gharchive.repo_hour | sed 's/ markers.*//'; }

run whole whole gharchive || fail "a whole day failed"
[ ! -e "$W/whole/gharchive/missing_hours" ] || fail "a whole day made missing_hours"

echo "== an hour missing: skipped and recorded"
drop 16
run gap gap gharchive || fail "a day with a gap failed"
says gap "loaded without 1 hour the archive never published (16)"
[ "$(rows gap)" != "$(rows whole)" ] || fail "the gap's rows are there"

MORCA_WAREHOUSE=$W/gap ./build/gharchive_gaps sense > "$W/sense.log" 2>&1 || fail "sense failed"
says sense gharchive.missing_hours
says sense "$DAY"

echo "== gharchive_gaps waits for it"
run wait gap gharchive_gaps && fail "the run didn't defer"
says wait "deferred until"
says wait "the archive still has no file for hour 16"

echo "== and loads the day when it appears"
hour 16
run fill gap gharchive_gaps || fail "the day didn't load"
says fill "$DAY hour 16: filled"
[ "$(rows gap)" = "$(rows whole)" ] || fail "other rows: $(rows gap) / $(rows whole)"
run again gap gharchive_gaps || fail "a settled day failed"
says again "no hour is missing"

echo "== two missing, one appears, the other is given up on"
drop 3 9
run two two gharchive || fail "a day with two gaps failed"
says two "loaded without 2 hours the archive never published (3, 9)"
hour 3
run two-wait two gharchive_gaps && fail "loaded with an hour still missing"
says two-wait "the archive still has no file for hour 9"
GHARCHIVE_GAP_DAYS=0 run two-end two gharchive_gaps || fail "didn't give up"
says two-end "$DAY hour 3: filled"
says two-end "$DAY hour 9: gave_up"
hour 9

echo "== the last hours missing: late, so the day fails"
drop 22 23
run late late gharchive && fail "a day that isn't all published loaded"
says late "HTTP 404"
[ ! -e "$W/late/gharchive/missing_hours" ] || fail "a late hour was recorded"

echo "== four hours missing: an outage, so the day fails"
all
drop 2 5 8 11
run many many gharchive && fail "a day with four gaps loaded"
says many "the archive has no file for 4 recent hours"
echo "all ok"
