#!/usr/bin/env bash
set -euo pipefail
repo_root="$(git rev-parse --show-toplevel)"
for target in runtime tooling development formatter browser-tests; do
    image="learning-path-dream-node-free-$target"
    docker build -f "$repo_root/poc/ocaml-dream/Dockerfile.build" --target "$target" --tag "$image" "$repo_root/poc/ocaml-dream"
    docker run --rm --network none --entrypoint /bin/sh "$image" -c '
        for program in node nodejs npm npx pnpm; do
            if command -v "$program" >/dev/null 2>&1; then
                echo "Unexpected Node tool: $program" >&2
                exit 1
            fi
        done
        echo "Verified: no Node/npm/pnpm executables"
    '
done
