#!/usr/bin/env bash
set -euo pipefail
project="$(cd "$(dirname "$0")" && pwd)"
fixture="$(mktemp -d)"
trap 'rm -rf "$fixture"' EXIT
for name in Dockerfile.build configure-apt.sh learning_path_server.opam learning_path_server.opam.locked toolchain-fingerprint.sh dune-project server.dune main.ml content.ml site.ml assets.ml search.ml settings.ml server-fingerprint.sh server-image.sh deployment-ready.sh server-image.lock Dockerfile; do
    cp "$project/$name" "$fixture/$name"
done
# Always test initial bootstrap, independent of the currently pinned image.
printf 'version=1\nfingerprint=unconfigured\nimage=unconfigured\n' > "$fixture/server-image.lock"
bash "$fixture/deployment-ready.sh" >/dev/null 2>&1
mkdir "$fixture/bin"
cat > "$fixture/bin/docker" <<'EOF_DOCKER'
#!/usr/bin/env bash
set -euo pipefail
if [[ "$1" == pull ]]; then exit 0; fi
[[ "$1" == image && "$2" == inspect ]]
if [[ "$4" == *server.fingerprint* ]]; then
    printf '%s\n' "$TEST_SERVER_FINGERPRINT"
else
    printf '%s\n' "$TEST_SERVER_ROLE"
fi
EOF_DOCKER
chmod +x "$fixture/bin/docker"
export PATH="$fixture/bin:$PATH"
export TEST_SERVER_FINGERPRINT="$(bash "$fixture/server-fingerprint.sh")"
export TEST_SERVER_ROLE=compiled-server
image='ghcr.io/example/compiled-server@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'
bash "$fixture/server-image.sh" pin "$image" >/dev/null
bash "$fixture/server-image.sh" verify >/dev/null
expect_build() {
    local status=0
    bash "$fixture/deployment-ready.sh" >/dev/null 2>&1 || status=$?
    [[ "$status" == 1 ]] || { echo 'Current server was incorrectly skipped' >&2; exit 1; }
}
expect_rejected() {
    if bash "$@" >/dev/null 2>&1; then echo 'Invalid image state was accepted' >&2; exit 1; fi
}
expect_build
mkdir "$fixture/content" "$fixture/public"
printf 'Changed article' > "$fixture/content/article.html"
printf 'Changed styles' > "$fixture/public/styles.css"
expect_build
cp "$fixture/server-image.lock" "$fixture/original.lock"
expect_rejected "$fixture/server-image.sh" pin ghcr.io/example/compiled-server:latest
TEST_SERVER_ROLE=runtime expect_rejected "$fixture/server-image.sh" pin "$image"
TEST_SERVER_FINGERPRINT=wrong expect_rejected "$fixture/server-image.sh" pin "$image"
cmp "$fixture/server-image.lock" "$fixture/original.lock"
cp "$fixture/main.ml" "$fixture/original-main.ml"
printf '\n(* Changed server source. *)\n' >> "$fixture/main.ml"
expect_rejected "$fixture/server-image.sh" verify
bash "$fixture/deployment-ready.sh" >/dev/null 2>&1
cp "$fixture/original-main.ml" "$fixture/main.ml"
expect_build
cp "$fixture/learning_path_server.opam.locked" "$fixture/original.opam.locked"
printf '\n# Changed dependency inputs\n' >> "$fixture/learning_path_server.opam.locked"
expect_rejected "$fixture/server-image.sh" verify
bash "$fixture/deployment-ready.sh" >/dev/null 2>&1
cp "$fixture/original.opam.locked" "$fixture/learning_path_server.opam.locked"
expect_build
printf '\nRUN unwanted-build-step\n' >> "$fixture/Dockerfile"
expect_rejected "$fixture/server-image.sh" verify
bash "$fixture/deployment-ready.sh" >/dev/null 2>&1
printf 'Passed: bootstrap, image roles/digests, current-source pins, content-only reuse, stale-source/dependency guards and packaging tamper detection\n'
