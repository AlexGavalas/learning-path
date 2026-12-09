#!/usr/bin/env bash
set -euo pipefail
project="$(cd "$(dirname "$0")" && pwd)"
# Pinning published images must not change the inputs they were built from.
# Include filenames and separators to make the stream unambiguous.
{
    for name in Dockerfile.build configure-apt.sh learning_path_server.opam learning_path_server.opam.locked toolchain-fingerprint.sh; do
        printf '%s\0' "$name"
        if [[ "$name" == Dockerfile.build ]]; then
            sed -E 's/^ARG (SERVER_TOOLCHAIN|SERVER_RUNTIME)=.*/ARG \1=<image-reference>/' "$project/$name"
        else
            cat "$project/$name"
        fi
        printf '\0'
    done
} | if command -v sha256sum >/dev/null 2>&1; then
    sha256sum | cut -d ' ' -f 1
else
    shasum -a 256 | cut -d ' ' -f 1
fi
