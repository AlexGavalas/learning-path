# Locked native toolchain

The dependency snapshot was selected on 2026-12-08 from upstream releases and
verified with the application's native checks. The Astro root remains separate.

| Tool | Version |
| --- | --- |
| OCaml | 5.5.2 |
| opam | 2.6.1 |
| Dune | 3.25.0 |
| Dream | 1.0.0 |
| Unicode character data (`uucp`) | 18.0.0 |
| OCamlformat | 0.30.0 |
| Lefthook | 2.3.2 (`.mise.toml`) |
| Chromium artifact bundle | Playwright 1.65.2, revision 1255 |

The other direct library versions remain unchanged: they are the latest releases
available in the selected official opam snapshot. OCaml 5.6 is a prerelease and
is not selected. Findlib is locked to `ocamlfind.1.9.9~preview`, as supplied by
the upstream OCaml 5.5 image: the released 1.9.8 explicitly excludes OCaml 5.5.
This compiler compatibility dependency is included in all transitive locks.

## What is frozen

- `learning_path_poc.opam.locked` fixes the full application/compiler dependency closure.
- `learning_path_server.opam.locked` fixes the lean production server closure.
- `browser-tests/dream_browser_checks.opam.locked` fixes the HTTP, CDP and PNG tools.
- `formatter.opam.locked` fixes the formatter and its dependencies.
- Both Dockerfiles use official opam repository commit
  `ad6e28b3bf89915847bd2f4a4b45e76dde79fb4f`, including source URLs and checksums.
- All external `FROM` references include immutable multi-platform SHA-256 digests.
  The compiler uses Debian 13/OCaml 5.5; the runtime uses Debian 13 slim. The browser
  retains its approved Noble image and fonts, with Node removed.
- opam 2.6.1 binaries for ARM64 and AMD64 are downloaded with upstream SHA-256
  checksums. Its root migration happens inside Docker, never on the host.
- `configure-apt.sh` uses Debian and Ubuntu snapshots at `20261208T000000Z`.
  Package signatures and HTTPS certificates are still checked. Historical
  Release-file expiration alone is disabled. Builds therefore do not drift to
  newer system libraries after the image is pinned.
- The Ochre patch is versioned locally and applied to the checksummed 1.1.0 source.
  Vendored TextMate data and screenshot baselines retain their own hash manifests.

These locks target the Linux container toolchain. Normal builds consume them via
`opam install --locked`; no unbounded `opam update` or `opam upgrade` is used.
Only the fixed local repository snapshot is refreshed into opam's metadata cache.

## Updating deliberately

1. Check upstream [OCaml releases](https://github.com/ocaml/ocaml/releases),
   [opam releases](https://github.com/ocaml/opam/releases),
   [opam packages](https://opam.ocaml.org/packages/), and image manifests.
2. Change direct pins in the four `.opam` files as needed. Update matching
   compiler/opam/image/repository references in **both** `Dockerfile.build` and
   `Dockerfile.resolve`, and the date in `configure-apt.sh` when refreshing OS packages.
3. Run `bash poc/ocaml-dream/update-locks.sh`. It resolves inside an isolated
   container and replaces the four lockfiles. Review the complete lock diff.
4. Run native formatting/unit checks, frozen compiler comparisons, development
   integration, production/preview browser tests, and `test-no-node.sh`.
5. Keep existing screenshot PNGs. A browser/font upgrade needs separate visual
   review before any explicit baseline update; dependency updates never accept
   new baselines automatically.

The development supervisor treats changes to its application lock and OS package
snapshot script as toolchain changes and requests a container rebuild.

The optional prebuilt server/toolchain images are pinned and fingerprint-checked
using the [deployment build workflow](DEPLOYMENT_BUILDS.md).
