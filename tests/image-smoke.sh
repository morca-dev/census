#!/bin/sh
# What the census's image has to do beyond what every morca image does, which
# morca's project-image.yml tests first. CI calls it (.github/workflows/ci.yml)
# with the image in $IMAGE; for one built here:
#
#     docker build -f Dockerfile.morca -t census . && IMAGE=census sh tests/image-smoke.sh
#
# The Linux-only failures (a library that won't link, a CA bundle in the wrong
# place) show up here rather than on a server.
set -eu
cd "$(dirname "$0")/.."
: "${IMAGE:?set IMAGE to the image to test}"

echo "== morca config check, morca.toml in the image, alone and with an overlay like beta's"
docker run --rm "$IMAGE" config check /opt/morca/morca.toml
docker run --rm -v "$PWD/tests:/o:ro" "$IMAGE" config check /opt/morca/morca.toml --overlay /o/morca.overlay.toml

echo "== one hour of 2025-01-01"
docker run --rm --entrypoint sh -e GHARCHIVE_HOURS=0 -e MORCA_WAREHOUSE=/tmp/w "$IMAGE" \
    -c 'gharchive run --partitions 2025-01-01'

# What mojo_history and mojo_versions do: a blobless clone, a fetch and a
# blob fetched on demand, with the runtime image's git.
echo "== git clones and fetches over HTTPS"
docker run --rm --entrypoint sh "$IMAGE" -ec '
    cd /tmp
    git clone -q --bare --filter=blob:none https://github.com/magmalake/zstd.mojo r
    git -C r fetch -q --filter=blob:none --tags origin +HEAD:refs/x/head
    git -C r show HEAD:LICENSE | head -3
    ldd /opt/morca/libexec/git/git-remote-https | tee /tmp/ldd
    ! grep -E "libcurl|not found" /tmp/ldd'

echo "== no libcurl"
docker run --rm --entrypoint sh "$IMAGE" -c '! ls /opt/morca/lib | grep -E "curl|psl|icu"'

# The commit is the image's environment, not a -D define (#153): a pipeline's
# describe, which `morca register` records, still has it.
if [ -n "${GITHUB_SHA:-}" ]; then
    echo "== describe reports the commit"
    described=$(docker run --rm --entrypoint gharchive "$IMAGE" describe)
    echo "$described"
    case "$described" in
        *"\"commit\": \"$GITHUB_SHA\""*) ;;
        *) echo "describe doesn't name the commit $GITHUB_SHA" >&2; exit 1 ;;
    esac
fi

echo "== the console starts and answers"
console=$(docker run -d -p 127.0.0.1::8080 -e PORT=8080 -e MORCA_WAREHOUSE=/tmp/w --entrypoint console "$IMAGE")
trap 'docker rm -f "$console" > /dev/null' EXIT
at=$(docker port "$console" 8080/tcp | head -1)
i=0
until curl -sf -o /dev/null "http://$at/"; do
    i=$((i + 1))
    [ "$i" -lt 30 ] || { docker logs "$console"; exit 1; }
    sleep 1
done
echo "ok"
