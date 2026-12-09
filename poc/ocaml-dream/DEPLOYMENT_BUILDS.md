# Content-only deployments

Vercel's default `Dockerfile` contains only an immutable compiled-server image
reference followed by `COPY content` and `COPY public`. No package installation,
compiler, tests, network setup or build commands run in that Dockerfile.
`Dockerfile.dockerignore` restricts its build context to those two directories.
This removes the expensive work from ordinary content/asset deployments rather
than relying on Vercel to preserve a compiler-layer cache.

The full, locked native toolchain lives in `Dockerfile.build`. Local development,
content compilation, tests and image-building CI explicitly select that file.
For example:

```sh
bash scripts/dream.sh build
docker build -f poc/ocaml-dream/Dockerfile.build --target runtime \
    -t learning-path-dream-poc poc/ocaml-dream
```

## What causes compilation

`server-fingerprint.sh` hashes the six server modules, Dune definition, locked
server dependencies, compiler/runtime Dockerfile, OS snapshot configuration and
pinning logic. It excludes content, assets and the generated image pin.

| Change | Deployment behavior |
| --- | --- |
| Content, styles, fonts, images or bundled SQLite | Reuse the compiled server; copy updated artifacts |
| Server code, dependencies or runtime configuration | CI builds a new server image, then updates its digest pin |
| Pin update from CI | Vercel packages the current content against the new compiled image |

The reusable `server-runtime` image contains the server binary and runtime
libraries. It contains no articles, database, assets, secrets, Node or build tools.
Both AMD64 and ARM64 images are built; only the small runtime image is pulled
for content deployments.

## One-time registry setup

The **Dream compiled server image** workflow supports public GHCR publication.
It uses the repository's `GITHUB_TOKEN`, without a new PAT or Vercel secret.
Publication requires an explicit opt-in:

1. Set the repository Actions variable `DREAM_PUBLISH_SERVER_IMAGE=true`.
2. Push server changes on `feat/rewrite-ocaml` or `master`. Alternatively run the
   workflow with `publish=true` after it exists on the default branch.
3. After the first publication, make the GHCR package
   `ghcr.io/alexgavalas/learning-path-dream-server` **public**.
4. Rerun that workflow. It checks anonymous pull access before updating the
   deployment pin, so Vercel never needs GHCR credentials.

PR builds validate but never publish images or update Git. The workflow compiles
both architectures, packages the native image with current content, and checks
SSR, search, HTTP headers and CSRF-protected forms before publication.

On an approved publication, the pin job fetches the latest branch, verifies the
built image still matches its server inputs, and commits only `Dockerfile` and
`server-image.lock`. Concurrent content edits are preserved; newer server inputs
supersede an older image. A racing push is retried without force-pushing. The
source commit author is retained, with the Actions bot recorded as committer,
so Vercel can associate the commit with the same deployment-authorized user.
Protected branches may require applying the generated pin through the normal PR
process instead. The workflow artifact contains the manual command:

```sh
bash poc/ocaml-dream/server-image.sh pin ghcr.io/OWNER/IMAGE@sha256:DIGEST
```

The helper validates the immutable reference, image role and current-source
fingerprint before updating either tracked pin file. It also accepts VCR image
references if publication is configured there separately.

## Deployment freshness and first bootstrap

`vercel.json` runs `deployment-ready.sh` as its ignored-build command. A current
pin returns Vercel's "continue build" exit code. Missing/stale pins skip the
Git deployment while CI prepares the right image. This keeps the previous
successful deployment available, avoids serving stale server code, and prevents
falling back to another full compiler build.

The initial `Dockerfile` is deliberately a bootstrap marker until the first
publication. A forced build before pinning fails immediately; it never compiles
dependencies. After the first pin, ordinary content changes need no manual image
publication or pin update.

The ignore step reads local source fingerprints only. It does not pull an image,
run Docker, invoke OCaml, or contact the registry. Package installation and
compiler work happen only in the image-building workflow. Source builds in CI
use persistent GitHub Actions Docker caches for incremental compilation.

Actual Vercel deployment overhead still includes cloning, pulling the small
runtime image, packaging and activation. Measure that after the first real image
is pinned; a roughly 30-second target is not a guaranteed provider SLA.

## Verification

```sh
bash poc/ocaml-dream/test-server-image.sh
# After building a content-free image with SERVER_FINGERPRINT:
bash poc/ocaml-dream/test-compiled-server.sh LOCAL_SERVER_IMAGE
```

The first test covers bootstrap behavior, digest/role validation, source and
lock freshness, content-only reuse and packaging tamper detection in an isolated
fixture. The second packages an actual compiled image using only the two COPY
instructions, verifies no content or build tools were baked into its base, and
runs the HTTP/form suite against the resulting read-only container.

The older `dream-toolchain.yml` workflow and `pin-toolchain.sh` remain optional
for accelerating full source builds. They update `Dockerfile.build`, not Vercel's
packaging-only Dockerfile. The regular Dream CI workflow retains compiler,
development, visual and preview tests. No approved screenshot is refreshed by
these build workflows.
