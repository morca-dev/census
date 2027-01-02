#!/bin/sh
# Every program, as two binaries and a link per pipeline:
#
#   BIN_DIR/console               bin/console.mojo
#   BIN_DIR/multicall-pipelines   every pipelines/*.mojo (scripts/multicall.sh)
#
# and BIN_DIR/morca and BIN_DIR/morca_maintain, links to the ones the
# morca-mojo package has built, in the pixi environment's bin/.
#
#   scripts/build.sh BIN_DIR PIPELINES_DIR [mojo build flags...]
#
# Two, not one, for build time: they build side by side. Run inside
# `pixi run`.
set -eu
bin=$1
pipelines=$2
shift 2
mkdir -p "$bin" "$pipelines"
# Both, side by side: morca runs the morca_maintain beside itself.
for p in morca morca_maintain; do
    [ -x "$CONDA_PREFIX/bin/$p" ] || { echo "build.sh: no $p in $CONDA_PREFIX/bin: run this inside pixi run" >&2; exit 1; }
    ln -sf "$CONDA_PREFIX/bin/$p" "$bin/$p"
done
# The two at once, unless MOJO_BUILD_JOBS=1: together they fit GitHub's arm64
# runner (4 cores, 16 GB). Each one's output is held until it finishes and
# printed in one piece; if either fails, this fails, after both finish, and
# says which.
logs=$(mktemp -d "${TMPDIR:-/tmp}/build.XXXXXX")
trap 'rm -rf "$logs"' EXIT
one() { # NAME COMMAND...: its output, then its time or failure, in its log
    name=$1
    shift
    t=$(date +%s)
    if "$@" > "$logs/$name" 2>&1; then
        echo "build.sh: $name in $(($(date +%s) - t)) s" >> "$logs/$name"
    else
        echo "build.sh: $name FAILED (exit $?)" >> "$logs/$name"
        return 1
    fi
}
# An old link would be written through.
rm -f "$bin/console"
failed=""
if [ "${MOJO_BUILD_JOBS:-}" = 1 ]; then
    one console mojo build -I src "$@" bin/console.mojo -o "$bin/console" || failed="$failed console"
    one multicall-pipelines sh scripts/multicall.sh multicall-pipelines "$bin" "$pipelines" pipelines/*.mojo -- "$@" \
        || failed="$failed multicall-pipelines"
else
    one console mojo build -I src "$@" bin/console.mojo -o "$bin/console" &
    console_pid=$!
    one multicall-pipelines sh scripts/multicall.sh multicall-pipelines "$bin" "$pipelines" pipelines/*.mojo -- "$@" &
    pipelines_pid=$!
    wait "$console_pid" || failed="$failed console"
    wait "$pipelines_pid" || failed="$failed multicall-pipelines"
fi
cat "$logs/console" "$logs/multicall-pipelines"
[ -z "$failed" ] || { echo "build.sh: failed:$failed" >&2; exit 1; }
