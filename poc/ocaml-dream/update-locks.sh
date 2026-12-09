#!/usr/bin/env bash
set -euo pipefail
project="$(cd "$(dirname "$0")" && pwd)"
# Update the immutable image/repository references in Dockerfile.build and
# Dockerfile.resolve deliberately before resolving a newer dependency set.
docker build -f "$project/Dockerfile.resolve" -t learning-path-dream-resolved "$project"
lock_directory="$(mktemp -d)"
trap 'rm -rf "$lock_directory"' EXIT
for name in learning_path_poc learning_path_server dream_browser_checks formatter; do
    docker run --rm --network none --entrypoint cat learning-path-dream-resolved \
        "/home/opam/resolve/$name.opam.locked" > "$lock_directory/$name.opam.locked"
    test -s "$lock_directory/$name.opam.locked"
done
mv "$lock_directory/learning_path_poc.opam.locked" "$project/"
mv "$lock_directory/learning_path_server.opam.locked" "$project/"
mv "$lock_directory/dream_browser_checks.opam.locked" "$project/browser-tests/"
mv "$lock_directory/formatter.opam.locked" "$project/"
