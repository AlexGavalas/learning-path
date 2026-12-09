#!/usr/bin/env bash
set -euo pipefail
if [[ "$#" -ne 2 ]]; then
    echo 'Usage: pin-toolchain.sh ghcr.io/owner/server-image@sha256:DIGEST ghcr.io/owner/runtime-image@sha256:DIGEST' >&2
    exit 1
fi
project="$(cd "$(dirname "$0")" && pwd)"
expected="$(bash "$project/toolchain-fingerprint.sh")"
references=("$1" "$2")
roles=(server runtime)
for index in 0 1; do
    reference="${references[$index]}"
    if [[ ! "$reference" =~ ^ghcr\.io/[a-z0-9._/-]+@sha256:[a-f0-9]{64}$ ]]; then
        echo "Expected an immutable GHCR image reference: $reference" >&2
        exit 1
    fi
    docker pull "$reference" >/dev/null
    actual="$(docker image inspect --format '{{index .Config.Labels "dev.learningpath.toolchain.fingerprint"}}' "$reference")"
    role="$(docker image inspect --format '{{index .Config.Labels "dev.learningpath.toolchain.role"}}' "$reference")"
    if [[ "$actual" != "$expected" || "$role" != "${roles[$index]}" ]]; then
        echo "Image does not match the current ${roles[$index]} toolchain inputs: $reference" >&2
        exit 1
    fi
done
replacement="$(mktemp "$project/Dockerfile.build.pin.XXXXXX")"
trap 'rm -f "$replacement"' EXIT
sed -E \
    -e "s|^ARG SERVER_TOOLCHAIN=.*|ARG SERVER_TOOLCHAIN=$1|" \
    -e "s|^ARG SERVER_RUNTIME=.*|ARG SERVER_RUNTIME=$2|" \
    "$project/Dockerfile.build" > "$replacement"
# Preserve ordinary source-file permissions instead of mktemp's private mode.
chmod 644 "$replacement"
mv "$replacement" "$project/Dockerfile.build"
printf 'Pinned verified toolchain images for %s\n' "$expected"
