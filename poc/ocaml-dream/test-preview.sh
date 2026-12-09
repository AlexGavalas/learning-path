#!/usr/bin/env bash
set -euo pipefail
repo_root="$(cd "$(dirname "$0")/../.." && pwd)"
container_name="learning-path-dream-preview-tests-$$"
cd "$repo_root"
mkdir -p test-results
cleanup() {
    docker logs "$container_name" > test-results/dream-preview-server.log 2>&1 || true
    docker stop "$container_name" >/dev/null 2>&1 || true
}
# Preview generation is deliberately separate from production artifacts.
bash scripts/dream-artifacts.sh build poc/ocaml-dream/.preview
docker build -f "$repo_root/poc/ocaml-dream/Dockerfile.build" --target runtime --tag learning-path-dream-preview-tests poc/ocaml-dream
docker build -f "$repo_root/poc/ocaml-dream/Dockerfile.build" --target browser-tests --platform linux/arm64 --tag learning-path-dream-browser-tests poc/ocaml-dream
trap cleanup EXIT
# Verify the guard before starting an isolated local preview instance.
if docker run --rm --env DREAM_PREVIEW=1 --env VERCEL=1 learning-path-dream-preview-tests > test-results/dream-preview-production-guard.log 2>&1; then
    echo 'Draft preview unexpectedly started in production mode.' >&2
    exit 1
fi
grep -Fq 'Draft preview is local-only' test-results/dream-preview-production-guard.log
if docker run --rm --mount "type=bind,source=$repo_root/poc/ocaml-dream/.preview/content,target=/app/content,readonly" learning-path-dream-preview-tests > test-results/dream-preview-artifact-guard.log 2>&1; then
    echo 'Production unexpectedly loaded preview artifacts.' >&2
    exit 1
fi
grep -Fq 'Content catalog mode does not match server mode' test-results/dream-preview-artifact-guard.log
docker run --detach --rm --read-only --name "$container_name" \
    --env DREAM_PREVIEW=1 \
    --mount "type=bind,source=$repo_root/poc/ocaml-dream/.preview,target=/app/.preview,readonly" \
    learning-path-dream-preview-tests >/dev/null
docker run --rm --init --ipc=host --ulimit core=0 --platform linux/arm64 \
    --network "container:$container_name" \
    --mount "type=bind,source=$repo_root,target=/work" --workdir /work \
    --env CI="${CI:-}" --env DREAM_TEST_BASE_URL=http://127.0.0.1:8080 \
    learning-path-dream-browser-tests --preview "$@"
