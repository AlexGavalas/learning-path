#!/usr/bin/env bash
set -euo pipefail
repo_root="$(git rev-parse --show-toplevel)"
cd "$repo_root"
mkdir -p test-results
# The final verified reference export is frozen; no legacy renderer is executed.
python3 - <<'PY'
import hashlib,json
from pathlib import Path
root=Path('poc/ocaml-dream/test-fixtures/compiler')
manifest=json.loads((root/'provenance.json').read_text())
actual={p.relative_to(root).as_posix() for p in root.rglob('*') if p.is_file() and p.name != 'provenance.json'}
assert actual==set(manifest['files']), 'Compiler fixture inventory changed'
for name,digest in manifest['files'].items():
    assert hashlib.sha256((root/name).read_bytes()).hexdigest()==digest, f'Compiler fixture changed: {name}'
print('Verified frozen compiler reference provenance')
PY
docker build -f "$repo_root/poc/ocaml-dream/Dockerfile.build" --target tooling --tag learning-path-dream-compiler-tests poc/ocaml-dream
for mode in published preview; do
    flags=(--root /repo --source-dir /repo/poc/ocaml-dream/test-fixtures/compiler/source)
    suffix=""
    if [[ "$mode" == preview ]]; then flags+=(--drafts); suffix="-preview"; fi
    docker run --rm --network none --user "$(id -u):$(id -g)" --entrypoint /compile \
        --mount "type=bind,source=$repo_root,target=/repo" --workdir /repo \
        learning-path-dream-compiler-tests \
        --output-dir "/repo/test-results/compiler-fixture$suffix" "${flags[@]}"
    if [[ "$mode" == published ]]; then
        python3 poc/ocaml-dream/compare-content.py poc/ocaml-dream/test-fixtures/compiler/reference \
            "test-results/compiler-fixture$suffix" --published
    else
        python3 poc/ocaml-dream/compare-content.py poc/ocaml-dream/test-fixtures/compiler/reference \
            "test-results/compiler-fixture$suffix"
    fi
done
