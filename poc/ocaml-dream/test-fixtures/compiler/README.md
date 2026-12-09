# Frozen compiler reference fixtures

These are immutable regression inputs, separate from authored `src/content/`.
The 51 source documents and 44 code fences were captured with the final verified
Node renderer before its removal. `reference/` contains that renderer's output;
`provenance.json` records its versions and the SHA-256 digest of every fixture.
The native compiler was verified against these exact outputs before freezing.

`bash poc/ocaml-dream/test-compiler.sh` verifies the manifest, compiles both
published-only and draft-inclusive native exports into `test-results/`, and
compares metadata, publication policy, route/file inventories, normalized HTML
and every highlighted character's computed style. No legacy renderer is run.
The published expectation is selected from the frozen reference metadata; draft
identifiers remain excluded from published bodies and catalogs.

Ordinary content edits do not change these inputs or expected output. Intentional
compiler behaviour changes require reviewing the fixture/output differences and
updating the reference files and provenance together. Baseline regeneration is
never part of content publishing. These fixtures, including draft content, are
not copied into the deployable runtime image or exposed as public assets.
