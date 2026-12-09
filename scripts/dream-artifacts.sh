#!/usr/bin/env bash
set -euo pipefail
repo_root="$(git rev-parse --show-toplevel)"
command="${1:?Expected build, check or seed-preview}"
output="${2:-poc/ocaml-dream}"
case "$output" in
    poc/ocaml-dream|poc/ocaml-dream/.preview) ;;
    *) echo 'Artifacts must stay in the isolated Dream directory.' >&2; exit 1 ;;
esac
docker build -f "$repo_root/poc/ocaml-dream/Dockerfile.build" --target tooling --tag learning-path-dream-tools "$repo_root/poc/ocaml-dream"
docker run --rm --network none --user "$(id -u):$(id -g)" \
    --mount "type=bind,source=$repo_root,target=/repo" \
    --workdir /repo learning-path-dream-tools "$command" /repo "/repo/$output"
