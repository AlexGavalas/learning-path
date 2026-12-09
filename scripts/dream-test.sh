#!/usr/bin/env bash
set -euo pipefail
repo_root="$(git rev-parse --show-toplevel)"
case "${1:-unit}" in
    unit) docker build -f "$repo_root/poc/ocaml-dream/Dockerfile.build" --target tooling --tag learning-path-dream-tools "$repo_root/poc/ocaml-dream" ;;
    browser-unit) docker build -f "$repo_root/poc/ocaml-dream/Dockerfile.build" --target browser-tests --tag learning-path-dream-browser-tests "$repo_root/poc/ocaml-dream" ;;
    *) echo 'Usage: dream-test.sh unit|browser-unit' >&2; exit 1 ;;
esac
