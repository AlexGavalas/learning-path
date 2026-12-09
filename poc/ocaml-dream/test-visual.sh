#!/usr/bin/env bash
set -euo pipefail

# Keep browser, OS, CPU architecture and fonts identical for baseline updates and CI.
repo_root="$(cd "$(dirname "$0")/../.." && pwd)"
container_name="learning-path-dream-visual-$$"
app_image="learning-path-dream-visual"

cd "$repo_root"

cleanup() {
    docker logs "$container_name" > test-results/dream-server.log 2>&1 || true
    docker stop "$container_name" >/dev/null 2>&1 || true
}
mkdir -p test-results
bash scripts/dream-artifacts.sh build
docker build -f "$repo_root/poc/ocaml-dream/Dockerfile.build" --target runtime --tag "$app_image" poc/ocaml-dream
docker build -f "$repo_root/poc/ocaml-dream/Dockerfile.build" --target browser-tests --platform linux/arm64 --tag learning-path-dream-browser-tests poc/ocaml-dream
trap cleanup EXIT
docker run --detach --rm --read-only --name "$container_name" "$app_image" >/dev/null
docker run --rm --init --ipc=host --ulimit core=0 --platform linux/arm64 \
    --network "container:$container_name" \
    --mount "type=bind,source=$repo_root,target=/work" \
    --workdir /work \
    --env CI="${CI:-}" \
    --env DREAM_TEST_BASE_URL=http://127.0.0.1:8080 \
    learning-path-dream-browser-tests "$@"
