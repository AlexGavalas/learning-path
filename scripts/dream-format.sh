#!/usr/bin/env bash
set -euo pipefail
repo_root="$(git rev-parse --show-toplevel)"
docker build -f "$repo_root/poc/ocaml-dream/Dockerfile.build" --target formatter --tag learning-path-dream-formatter "$repo_root/poc/ocaml-dream"
docker run --rm --network none --user "$(id -u):$(id -g)" \
    --mount "type=bind,source=$repo_root,target=/repo" --workdir /repo \
    learning-path-dream-formatter "$@"
