#!/usr/bin/env bash
set -euo pipefail
project="$(cd "$(dirname "$0")" && pwd)"
# Source/image pins and content must not change the compiled-server cache key.
{
    printf 'toolchain\0%s\0' "$(bash "$project/toolchain-fingerprint.sh")"
    for name in dune-project server.dune main.ml content.ml site.ml assets.ml search.ml settings.ml server-fingerprint.sh server-image.sh; do
        printf '%s\0' "$name"
        cat "$project/$name"
        printf '\0'
    done
} | if command -v sha256sum >/dev/null 2>&1; then
    sha256sum | cut -d ' ' -f 1
else
    shasum -a 256 | cut -d ' ' -f 1
fi
