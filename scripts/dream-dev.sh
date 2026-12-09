#!/usr/bin/env bash
set -euo pipefail
repo_root="$(git rev-parse --show-toplevel)"
port="${1:?Expected port}"
mode="${2:?Expected drafts or published}"
[[ "$port" =~ ^[0-9]+$ ]] && (( 10#$port >= 1 && 10#$port <= 65535 )) || { echo 'Invalid development port' >&2; exit 1; }
case "$mode" in drafts|published) ;; *) echo 'Invalid development mode' >&2; exit 1 ;; esac
state="$repo_root/poc/ocaml-dream/.dev/port-$port"
mkdir -p "$state"
cidfile="$state/container-$$.cid"
image="learning-path-dream-development"
container="learning-path-dream-dev-$port"
cleanup() {
    if [[ -f "$cidfile" ]]; then
        identifier="$(cat "$cidfile")"
        docker stop --time 5 "$identifier" >/dev/null 2>&1 || true
        rm -f "$cidfile"
    fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
while true; do
    docker build -f "$repo_root/poc/ocaml-dream/Dockerfile.build" --target development --tag "$image" "$repo_root/poc/ocaml-dream"
    status=0
    docker run --rm --init --read-only --name "$container" --cidfile "$cidfile" \
        --user "$(id -u):$(id -g)" --tmpfs /tmp:rw,nosuid,size=256m \
        --publish "127.0.0.1:$port:$port" \
        --mount "type=bind,source=$repo_root,target=/repo" \
        --workdir /repo/poc/ocaml-dream --env DREAM_DEV_CONTAINER=1 \
        --env VERCEL --env VERCEL_ENV --env DREAM_ENV --env SITE_URL \
        "$image" exec --build-dir "/repo/poc/ocaml-dream/.dev/port-$port/_build" ./dev_cli.exe -- /repo "$port" "$mode" || status=$?
    cleanup
    if [[ "$status" != 75 ]]; then exit "$status"; fi
done
