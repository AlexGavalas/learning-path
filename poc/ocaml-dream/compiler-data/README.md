# Native compiler grammar data

This directory contains JSON data, not JavaScript or a Node runtime dependency.
The grammars and Monokai theme are extracted from the upstream `@shikijs/langs`
and `@shikijs/themes` 4.6.0 package tarballs, matching the reference renderer.
The corresponding MIT license notices are included.

`provenance.json` records upstream tarball URLs, SHA-256 digests and the digests
of each data/license file. The native compiler verifies the file digests before
loading them. Adding a grammar or changing the theme requires updating that
manifest and rerunning the reference and visual comparisons.

Extraction reads each distribution module's `JSON.parse("...")` literal as two
nested JSON strings, without evaluating JavaScript, and follows imported grammar
IDs recursively. Data was downloaded from the registry; no `node_modules` files
are copied into the OCaml app. Grammar files are formatted as JSON with the repo's
four-space convention before their manifest digests are computed.

The native Ochre tokenizer uses these grammars with Oniguruma. Its pinned capture
fix is documented in `../compiler-patches/README.md`. Unknown fence languages fail
explicitly; an unlabelled fence remains plain code.
