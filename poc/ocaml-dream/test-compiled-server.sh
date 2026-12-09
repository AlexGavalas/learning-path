#!/usr/bin/env bash
set -euo pipefail
[[ "$#" -eq 1 && "$1" =~ ^[a-zA-Z0-9._:/@-]+$ ]] || {
    echo 'Usage: test-compiled-server.sh LOCAL_SERVER_IMAGE' >&2
    exit 1
}
project="$(cd "$(dirname "$0")" && pwd)"
repo_root="$(cd "$project/../.." && pwd)"
image="$1"
expected="$(bash "$project/server-fingerprint.sh")"
actual="$(docker image inspect --format '{{index .Config.Labels "dev.learningpath.server.fingerprint"}}' "$image")"
role="$(docker image inspect --format '{{index .Config.Labels "dev.learningpath.server.role"}}' "$image")"
[[ "$actual" == "$expected" && "$role" == compiled-server ]] || {
    echo 'The compiled server image is stale or has the wrong role.' >&2
    exit 1
}
docker run --rm --network none --entrypoint /bin/sh "$image" -c '
    test ! -e /app/content && test ! -e /app/public
    for program in node npm pnpm opam ocamlopt dune gcc; do
        ! command -v "$program" >/dev/null 2>&1 || exit 1
    done
'
mkdir -p "$repo_root/test-results"
temporary="$(mktemp -d "$repo_root/test-results/compiled-server.XXXXXX")"
container_name="learning-path-compiled-server-$$"
cleanup() {
    docker logs "$container_name" > "$repo_root/test-results/compiled-server.log" 2>&1 || true
    docker stop "$container_name" >/dev/null 2>&1 || true
    rm -rf "$temporary"
}
trap cleanup EXIT
printf 'FROM %s\nCOPY content ./content\nCOPY public ./public\n' "$image" > "$temporary/Dockerfile"
cp "$project/Dockerfile.dockerignore" "$temporary/Dockerfile.dockerignore"
# Use the engine's own builder so it can resolve the image loaded by CI Buildx.
docker build --builder "$(docker context show)" -f "$temporary/Dockerfile" --tag learning-path-compiled-server-smoke "$project"
docker run --rm --detach --read-only --name "$container_name" \
    --publish 127.0.0.1::8080 --env VERCEL=1 \
    --env DREAM_SECRET=compiled-server-test-key-with-at-least-32-characters \
    learning-path-compiled-server-smoke >/dev/null
port="$(docker port "$container_name" 8080/tcp | sed 's/.*://')"
ready=false
for attempt in {1..60}; do
    if curl --max-time 2 --fail --silent "http://127.0.0.1:$port/healthz" >/dev/null; then
        ready=true
        break
    fi
    sleep 1
done
[[ "$ready" == true ]] || { echo 'Packaged server did not start.' >&2; exit 1; }
POC_BASE_URL="http://127.0.0.1:$port" python3 "$project/smoke.py"
echo 'Passed: content-free compiled image, packaging-only Docker build, runtime headers and native HTTP forms'
