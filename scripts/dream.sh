#!/usr/bin/env bash
set -euo pipefail
repo_root="$(git rev-parse --show-toplevel)"
tool_root="$repo_root/poc/ocaml-dream/.tools"
mkdir -p "$tool_root"
# Compile with the OCaml standard library only; never initialize or mutate opam.
if [[ ! -x "$tool_root/dream-workflow" || "$repo_root/scripts/dream.sh" -nt "$tool_root/dream-workflow" || "$repo_root/poc/ocaml-dream/workflow.ml" -nt "$tool_root/dream-workflow" || "$repo_root/poc/ocaml-dream/workflow_cli.ml" -nt "$tool_root/dream-workflow" ]]; then
    build_directory="$(mktemp -d "$tool_root/build.XXXXXX")"
    trap 'rm -rf "$build_directory"' EXIT
    cp "$repo_root/poc/ocaml-dream/workflow.ml" "$repo_root/poc/ocaml-dream/workflow_cli.ml" "$build_directory/"
    (cd "$build_directory" && ocamlopt -I +unix -I +str unix.cmxa str.cmxa workflow.ml workflow_cli.ml -o dream-workflow)
    mv "$build_directory/dream-workflow" "$tool_root/dream-workflow"
    rm -rf "$build_directory"
    trap - EXIT
fi
exec "$tool_root/dream-workflow" "$@"
