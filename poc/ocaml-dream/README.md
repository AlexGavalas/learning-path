# OCaml + Dream proof of concept

An isolated vertical slice of Learning Path. The Astro app and its deployment configuration remain unchanged.

The server renders every page as HTML. Search is a GET form; theme switching is a CSRF-protected POST followed by a 303 redirect. No browser scripts, hydration, npm packages at runtime, or database credentials are required. The parent-page CSP disables scripts; approved StackBlitz demos run JavaScript only inside isolated cross-origin frames.

## Run locally

Dream development, builds, compiler/browser tests, formatting and commit-message validation run without Node. Docker supplies the pinned OCaml and Chromium toolchains; the host needs Bash, Git, an OCaml compiler and Python 3 for the fixture/integration helpers. The existing Astro application and its Turso compatibility hook remain separate until final cutover. From the repository root, with Docker running:

```sh
bash scripts/dream.sh build
docker build -f poc/ocaml-dream/Dockerfile.build -t learning-path-dream-poc poc/ocaml-dream
docker run --rm --name learning-path-dream-poc -p 127.0.0.1:8080:8080 learning-path-dream-poc
```

The content/asset build is mandatory before a plain Docker build so it includes the current `src/content/` and `public/`. Open <http://localhost:8080>. Disable JavaScript, search for `Go by Example`, open the Golang note, and switch themes. Theme changes preserve the current page or search query. `PORT` controls the listening port; the image defaults to 8080 and binds to `0.0.0.0` inside the container.

Stop an existing review instance with `docker stop learning-path-dream-poc` before reusing its name/port. The Docker runtime is an unprivileged OCaml HTTP server; it does not run Node, Astro, a Markdown compiler, or Shiki while handling requests.

To run natively with a **separate, already initialized** OCaml 5.5.2 opam switch, first run `build:dream:content` above, then:

```sh
cd poc/ocaml-dream
opam install . --locked --deps-only
opam exec -- dune exec ./main.exe
```

## Native development workflow

```sh
# Drafts included, local port 8081 (also available as pnpm dev:dream).
bash scripts/dream.sh dev

# Match publication policy: drafts return 404, local port 8080.
bash scripts/dream.sh dev --published

# Choose another local port.
bash scripts/dream.sh dev --port 8090
```

This runs a native OCaml supervisor in a persistent development container with the pinned, patched OCaml toolchain. Docker is built once on startup; editing a document does not rebuild the image. [Dune](https://dune.readthedocs.io/en/stable/usage.html) compiles incrementally and keeps its cache in ignored `.dev/port-<port>/_build/` storage across runs. Node, npm, `fswatch` and `inotifywait` are not required. The host launcher uses only Bash, Docker and the existing standard-library OCaml workflow controller.

The supervisor hashes watched files every 250 ms and debounces saves for 300 ms. Hashing handles atomic editor saves, renames, additions, deletions and edits that preserve file size/timestamps. Generated output, build caches, hidden files and editor backups ending in `~` are excluded, so builds do not trigger themselves.

- Content changes rebuild HTML, metadata, heading URLs, code styles and the bundled SQLite search index.
- Root `public/` changes and Dream's local styles/fonts rebuild the asset tree. Deleted assets stay deleted.
- OCaml sources, interfaces, Dune files and grammar/theme data use an incremental Dune build before rebuilding artifacts. Unchanged OCaml targets are reused.
- Supervisor changes recompile and re-execute the watcher. Changes to the opam manifest, `Dockerfile.build` or compiler patches request an automatic toolchain-container rebuild, which can take longer and may require network access.

Dream caches content and assets at startup, so a successful build restarts the server. Each build uses a fresh generation in `.dev/port-<port>/generation-*/`; drafts live in that generation's `.preview/` subdirectory. Production artifacts, the standalone `.preview/` artifacts, authored content, timestamps and Git staging are untouched. The current server keeps serving during compilation, and invalid content/OCaml leaves the last working server running. The supervisor checks the new server's HTTP readiness and restores the previous immutable binary and artifacts if startup fails. Sources changed during a build are rebuilt again before activation. Old/failed generations are cleaned up; only the incremental compiler cache persists after shutdown.

Refresh the browser after the terminal prints `Ready`. No browser reload script is injected, and the complete dev site works with JavaScript disabled. Development asset responses use `Cache-Control: private, no-store` so changed styles/images appear on refresh. The port is published on `127.0.0.1` only. Drafts retain their labels and `noindex` metadata, and development refuses `VERCEL`, `VERCEL_ENV` or `DREAM_ENV=production`. Optional `SITE_URL` is forwarded from the host environment. Ctrl-C stops the watcher, its server and the owned container.

For a direct native run with a separate, initialized OCaml 5.5.2 switch containing the pinned dependencies and the documented Ochre patch:

```sh
cd poc/ocaml-dream
mkdir -p .dev/native-8081
DREAM_DEV_BUILD_DIR="$PWD/.dev/native-8081/_build" opam exec -- \
    dune exec --build-dir "$PWD/.dev/native-8081/_build" ./dev_cli.exe -- \
    "$(git rev-parse --show-toplevel)" 8081 drafts
```

The separate native cache avoids mixing host and Linux build artifacts. Direct native development also binds to loopback. `DREAM_DEV_BUILD_DIR` must match Dune's `--build-dir` when overriding it.

Test the complete development loop with `python3 poc/ocaml-dream/test-development.py`. It starts the native supervisor in a disposable repository copy and exercises debouncing, draft/published policy, content/search/assets/styles, renames/deletions, compile/content/startup error recovery, generation cleanup, graceful shutdown and dependency-change restart signaling. It never edits authored files. Native watcher/process/artifact unit regressions run with `dune runtest` during normal Docker builds. The CI workflow includes the isolated development integration test.

## Checks

```sh
bash scripts/dream.sh check
bash scripts/dream.sh test
bash scripts/dream.sh check-format
bash poc/ocaml-dream/test-compiler.sh
python3 poc/ocaml-dream/test-development.py
bash poc/ocaml-dream/test-visual.sh
bash poc/ocaml-dream/test-preview.sh
bash poc/ocaml-dream/test-no-node.sh
```

`check` validates generated content and byte-exact public assets plus the bundled SQLite index without writing. `test` builds the isolated native toolchain and runs `dune runtest`: compiler, artifact, search, publishing and development regressions. Browser-tool unit tests additionally verify PNG decoding, colour thresholds and diff generation.

The native browser suite uses OCaml's Unix pipes to control the pinned Chromium directly through CDP, Cohttp for HTTP checks, and `stb_image`/`stb_image_write` for PNG comparisons. It preserves all 190 existing production and 30 preview cases, including all 48 original screenshot files, and adds four normal-motion navigation snapshot regressions. Browser tooling is documented in [the native browser guide](browser-tests/README.md). Compiler comparisons use frozen, checksummed inputs and reference output from the final verified renderer, so the legacy Node renderer is no longer needed.

OCamlformat 0.30.0 is pinned in the Docker formatter stage and both `.ocamlformat` files. Run `bash scripts/dream.sh format` to format the application and native browser tests; `check-format` is read-only. Native staged-code checks and the OCaml conventional-commit validator replace the corresponding Node tooling for Dream. Lefthook is pinned as a standalone native tool in `.mise.toml`, independent of npm. Legacy TypeScript checks apply only to the old app. On a fresh checkout, enable the optional Git hooks with `mise install lefthook@2.3.2` followed by `lefthook install`; neither command needs npm.

The runtime has been compiled and exercised locally with OCaml 5.5.2, Dream 1.0.0, Yojson 3.0.0, Uri 4.4.0, sqlite3 5.4.2 and Dune 3.25.0. Remote CI and the actual Vercel deployment/architecture remain final-cutover verification gates.

## Deployment build performance

Vercel deployments use only a pinned compiled server plus current content/assets. Server compilation happens in CI when server inputs change; the native toolchain is isolated in `Dockerfile.build`. See [content-only deployments and first image publication](DEPLOYMENT_BUILDS.md).

## Locked toolchain

See [dependency maintenance](DEPENDENCIES.md) for the pinned compiler/package-manager versions, transitive opam locks, image digests, OS package snapshots and deliberate update procedure. Normal builds install with `--locked`; they do not resolve newer dependencies.

## Content pipeline

`src/content/` is the authoritative source. The native OCaml compiler (`compiler_export.ml`) discovers `.mdx` recursively in `notes`, `summaries`, and `blog`, parses the YAML frontmatter, and validates every entry (including drafts) with a strict schema. Titles must be nonempty strings, dates must be real `YYYY-MM-DD` dates, `published` must be a boolean when present, and optional features are validated against `banner`. Unknown frontmatter fields, duplicate route slugs, malformed YAML, and unsafe slugs fail the build.

The current export contains **40 published entries: 32 notes, 4 summaries, and 4 blog articles**. Eleven drafts are recorded only as collection/slug/source-file identifiers in `excluded`; their titles, bodies, and rendered pages are not emitted. Only `published: true` entries are included. Source files are never modified. Route and heading slugs preserve the existing Astro URLs, including nested paths and trailing `/index`, and support explicit validated frontmatter slug overrides. Unicode letters, marks and numbers are retained, punctuation is removed, and duplicate headings receive numeric suffixes.

Generate or verify from the repository root:

```sh
bash scripts/dream.sh build
bash scripts/dream.sh check
```

The native compiler produces `content/catalog.json` (`version: 1`) with published entries containing collection, slug, title, created/updated dates, features, HTML body path, source path, SHA-256 source digest, and original searchable body text. HTML lives under `content/rendered/<collection>/<slug>.html`; local style classes live in `public/content.css`.

Compilation uses Cmarkit 0.4.0 for Markdown, yaml 3.2.0 for YAML, LambdaSoup 1.1.1 for HTML normalization, and Ochre 1.1.0/Oniguruma for native TextMate highlighting. The vendored grammar/theme JSON matches Shiki 4.6.0 Monokai, with provenance, checksums and MIT notices in [compiler-data](compiler-data/README.md). A small, pinned upstream tokenizer patch fixes capture boundaries, named captures, end backreferences and external repository includes; see [the patch notes](compiler-patches/README.md). The Docker toolchain applies it automatically. An unpatched host Ochre installation is insufficient for compilation.

MDX is an explicit, restricted content language: Markdown, approved literal HTML and the four component adapters below. Cmarkit's source locations protect fenced/indented code, inline code and autolinks before the native MDX lexer runs. Imports/JSX inside examples therefore remain visible. Prose retains smart quotes, ellipses, double-hyphen em dashes, strikethrough, tables and HTTP(S) bare-URL linking. Arbitrary JavaScript expressions or module execution are unsupported. Unknown fence languages fail explicitly; unlabelled fences stay plain code.

All documents are validated and selected articles rendered before output is written. Rebuilds update only changed files and remove obsolete bodies. Checks detect missing/stale/obsolete files without changing them. The compiler runs with Docker networking disabled; grammar data is local, and the tooling image contains no Node executable. The native workflow controller invokes this compiler, asset synchronization and SQLite generation directly for builds, checks, preview and publishing.

Published custom components have deliberate no-JavaScript equivalents:

- `CopyToClipboard` is unwrapped, preserving every code example and removing the unusable clipboard action.
- `NanostoresDemo`, `CustomizableSelectDemo` and `CssFunctionDemo` retain server-rendered, titled StackBlitz iframes plus explanatory text and external links. The frames use the original embed options, sandbox permissions, lazy loading, and `corp=1`. Without JavaScript, a native `<noscript>` stylesheet hides the unusable frames while keeping the article and links visible.
- Native HTML such as inline `cite`, `br`, buttons, and popover attributes is preserved. The existing popover article's examples are fenced source code, so those remain source examples rather than becoming live controls.

Unrecognized components/imports, executable MDX expressions, browser event-handler attributes, scripts, and unsafe URL schemes fail explicitly. They are never evaluated or silently dropped. Future MDX features need an explicit server/no-JavaScript rendering decision. Inline styles from authored HTML and Shiki are converted to content-scoped CSS classes, retaining the page's strict no-inline-style CSP.

`--check` recomputes outputs and compares bytes without writing files; it rejects missing/altered output and obsolete pages. Normal generation updates changed files and removes stale generated HTML after deletions or publication changes. The former manually copied POC content/highlight fragments are not input sources and are cleaned up. Generated HTML is excluded from Prettier because reformatting code-block whitespace would change the rendered examples; the scripts, catalog, and CSS remain under normal checks.

Verification of the native pipeline passed: all 51 articles and all 44 code fences match the reference export; the 194 production and 30 draft-preview browser tests pass, including all 48 unchanged screenshot baselines; all 51 frontmatter documents validate; all 40 published bodies render; fenced imports/native popovers/style extraction/clipboard unwrapping are retained; unsupported executable constructs are rejected; read-only deterministic checking and obsolete-output cleanup work. Search is served from the bundled SQLite index; remote Turso is not used by Dream.

## Appearance, metadata, assets, and URLs

The page shell, 45rem content width, Lexend typography, light forest-green/dark icy-blue colors, header border, original CSS logo gradient/animation, theme icons, three navigation links, homepage banners, search controls, dated lists, article headers, created/updated dates, Markdown links/lists/code blocks, and back links follow the existing Astro styles. Navigation remains normal links and theme switching remains a POST form. The responsive search grid includes a non-subgrid fallback, long content can wrap without widening the document, and reduced-motion preferences disable logo/hover motion and cross-document transitions.

All published code fences retain the original Monokai syntax colors through the full content pipeline. Rendering and syntax highlighting happen only during generation, never in the browser or when Dream serves a request. Native article HTML and fragment links are included in exported bodies; component-specific JavaScript interactions use the documented no-JavaScript replacements. Dream reads the validated catalog/HTML using Yojson; compilation never runs in request handlers.

The font is the exact Lexend Latin 400 WOFF2 downloaded by the existing Astro Fontsource integration, copied from `.astro/fonts/` rather than `node_modules`. Its source metadata identifies [Fontsource Lexend 5.3.1](https://cdn.jsdelivr.net/fontsource/fonts/lexend@5.3.1/latin-400-normal.woff2); SHA-256 is `0601e0a909219a542cdd581e3f8f1ff8fb208978cbc9bca1c90df02fd8062bb1`. The [SIL Open Font License](public/fonts/OFL.txt) is included.

The native OCaml artifact tool copies the complete authoritative `public/` tree, preserving filenames and bytes, and records an inventory for synchronization and stale-file checks. The runtime assembles an exact allowlist from the exported public files. It removes obsolete copied assets and supports a read-only `--check`. Source assets, local fonts, generated CSS, favicons, manifest, OpenSearch description, and social images are served with the appropriate content types. The original theme SVGs keep their byte-exact inline styling through a narrowly scoped SVG response policy; HTML pages retain the strict no-script/no-inline-style policy. The private content catalog and renderer inputs are not public static files.

Page metadata includes the original description/title conventions, absolute per-page canonical/Open Graph/Twitter URLs and social-image URLs, icon/manifest/OpenSearch links, concrete light/dark theme colors, and article dates. Set `SITE_URL` to an absolute HTTP(S) origin for a preview or alternate domain; the default is `https://learning-path.dev/`. Canonical URLs omit search parameters.

Published routes retain `/notes/<slug>`, `/summary/<slug>`, `/blog/<slug>`, `/summaries`, and `/blog`. Known trailing-slash variants redirect to their normalized routes with status 308 while preserving query strings. Percent-encoded aliases resolve to the same content and normalized canonical URL; Dream may normalize unreserved characters before routing. HEAD requests are supported. Search accepts the current `q` parameter and the legacy OpenSearch `query` alias. Unknown/unpublished routes return the styled 404 page. Search reads the bundled SQLite FTS5 index described below; it does not contact Turso.

## Interactive StackBlitz embeds

Only the three known demo components can emit iframes; raw authored iframe elements are rejected. Demo article responses permit frames from `https://stackblitz.com` and send `Cross-Origin-Opener-Policy: same-origin`, `Cross-Origin-Embedder-Policy: credentialless`, and a scoped cross-origin-isolation permission. Each iframe delegates `cross-origin-isolated` and uses `corp=1`, following [StackBlitz's current embed isolation requirements](https://github.com/stackblitz/webcontainer-core/issues/2100). Other pages retain their original headers, and no scripts are added to the parent document. The external links remain available if a browser or privacy setting cannot run the third-party demo.

The browser suite uses deterministic cross-origin fixture documents to verify that iframe scripts execute and `crossOriginIsolated` is true in both the parent and child. It also checks the actual embed URLs, sandbox, dimensions, and no-JavaScript fallback. This tests browser policies without tying CI to StackBlitz's service availability.

## Bundled SQLite search

`build:dream:content` runs the OCaml `artifact_support.ml` generator after rendering the MDX catalog. It creates `content/search.sqlite` from the generated catalog's published **notes** only, without Turso credentials or network access. Summaries, blog posts, drafts, headings, and frontmatter are not indexed. Each searchable Markdown body line uses the same filtering and bullet normalization as `scripts/note-index.ts`; filenames use the catalog's complete slug, including nested paths and overrides. The current index has 2,575 lines across 32 notes.

The build recreates the entire database in a temporary file and renames it into place after verification, so deleted or unpublished content cannot leave stale rows. `check:dream:content` opens the database read-only and verifies its schema, catalog checksum, ordered rows, and SQLite integrity. Rebuilding identical inputs produces identical bytes with the same build toolchain; checks compare logical contents so SQLite version differences do not cause false failures.

Dream uses OCaml's `sqlite3` bindings and opens the bundled file with `READONLY` plus `PRAGMA query_only=ON`. Startup refuses a missing or stale database. The image includes the database and SQLite library, but no Node runtime or Turso dependency. The database is outside `public/` and cannot be downloaded through the asset handler. There are no runtime writes or persistent volume requirements.

Queries of three or more Unicode code points use a bound, quoted FTS5 trigram phrase; shorter queries use escaped literal `LIKE`. Quotes, percent signs, underscores, and backslashes cannot turn into query operators. Only body lines match, following the original Astro search behavior; note titles alone are not searched. Results retain the note listing's updated-date order and display all matching lines, escaped as text. No relevance ranking is introduced.

OCaml regression tests run through `dune runtest` during every Docker build. They reuse the existing search cases for D2, URLs, quotes, wildcard characters, emoji, empty queries, and attempted query operators, and verify read-only enforcement and stale/missing index rejection. Generator tests cover deterministic rebuilds, removals, publication scope, nested slugs, corruption, and read-only checks. Browser tests independently derive expected results/snippets from source MDX and submit the real GET form with JavaScript disabled.

Content updates require a new build/deployment. This database is a reproducible search artifact; future user-generated data will still need durable external storage on Vercel. The existing Astro/Turso implementation remains available while the Dream migration is isolated.

## Vercel deployment candidate

Vercel documents a [Container Runtime](https://vercel.com/docs/functions/runtimes/container), currently in beta on all plans. The POC includes its own `vercel.json` using the `container` framework and a packaging-only Dockerfile using an unprivileged compiled-server image. It runs an HTTP server rather than relying on a custom OCaml function runtime.

Create a **separate Vercel project** rooted at `poc/ocaml-dream`. Complete the [first compiled-server publication](DEPLOYMENT_BUILDS.md) before deploying; the freshness guard skips unconfigured deployments. Do not change the existing Astro project's root or framework. Configure:

- `PORT=8080`, because Vercel's default container port is 80.
- `VERCEL=1` if Vercel does not inject it into the container.
- `DREAM_SECRET`: a randomly generated secret with at least 32 characters, shared across every instance. Set it in Vercel's environment settings, never commit it or bake it into the image. Without a stable secret, different instances cannot verify one another's session cookies or CSRF tokens. The app refuses to start when `VERCEL` is set and this secret is missing/too short.

Local runs may use Dream's process-local random secret; restarting then invalidates old form/session cookies. The theme cookie is a plain, validated `light`/`dark` preference with `HttpOnly`, `SameSite=Lax`, and `Path=/`. Cookies have no authentication role in this POC. Production proxy handling and secure-cookie behavior must be checked on the actual HTTPS preview before a cutover.

No deployment has been created. A successful local container build proves the packaging, not Vercel acceptance, preview routing, cold starts, billing, or architecture compatibility. The compiler, package manager, transitive dependencies, package metadata, OS package repositories and base images are locked; see [dependency maintenance](DEPENDENCIES.md).

## Local draft preview and publishing

Run these commands from the repository root. The workflow controller compiles with `ocamlopt` and the OCaml standard library only (OCaml 4.13+); it never initializes or changes your opam installation. Docker builds the isolated OCaml 5.5.2 server and artifact tool. The content compiler and artifact generation run natively inside that toolchain, with no Node dependency.

```sh
mise exec -- bash scripts/dream.sh preview
# Open http://localhost:8081; Ctrl-C stops the foreground container.
```

This exports all 51 entries (40 published and 11 drafts) into ignored `.preview/` storage, copies local styles/fonts, builds a separate SQLite index, and mounts the preview data read-only. Production catalog, HTML and database are untouched by preview generation and are never replaced with preview files. This standalone preview is a one-shot snapshot; use the native `dev` command above for automatic rebuilding and restarting. Preview lists label unpublished entries `[Draft]`; article pages also show a draft notice. The two unpublished CSS/select demo components include their StackBlitz frames and explanatory external-link fallbacks.

Direct native runs opt in with `DREAM_PREVIEW=1`. They bind to loopback by default. The Docker command uses `DREAM_PREVIEW_CONTAINER=1` to bind inside its network namespace and publishes only `127.0.0.1:8081`. The server refuses preview with `VERCEL`, `VERCEL_ENV` or `DREAM_ENV=production`; the exporter also rejects production preview generation. Every preview response has `X-Robots-Tag: noindex, nofollow`; HTML has `robots=noindex`. Production refuses a preview-marked catalog even if those environment guards were omitted. Neither preview source files nor private catalogs/databases are public assets. Production still returns 404 for drafts.

```sh
# Inspect the content publication plan without changing content or Git state.
bash scripts/dream.sh publish --dry-run
# Update dates and regenerate/check artifacts, without staging or publishing.
mise exec -- bash scripts/dream.sh prepare
# Verify existing artifacts without modifying them.
mise exec -- bash scripts/dream.sh check
# When ready: verify, commit, and push content.
mise exec -- bash scripts/dream.sh publish
```

`publish:notes` delegates to this native publisher. It supports changed notes, summaries, blog posts, public assets, and deletions. It updates only changed existing MDX files' frontmatter dates, preserving the rest of the source bytes. It regenerates and checks the content/assets/SQLite artifacts, runs the production browser/screenshot suite without updating baselines, detects source changes during verification, and stages only those inputs plus generated outputs. It refuses partial staging or unrelated staged code. Migration tooling must already be committed before actual content publishing; do not bundle the migration implementation into a content commit. No commit or push was performed while implementing this workflow.

The pre-commit hook uses the native timestamp/build path and refuses to generate committed artifacts from unstaged content. It no longer updates screenshot baselines automatically. Pre-push verifies Dream artifacts. **Until the final root cutover, the legacy Astro Turso synchronization remains as a compatibility hook**, because the existing deployment still serves Astro and reads Turso. Removing that hook now would leave the live Astro search stale. It will be removed with the old app at final cutover, along with the remaining legacy Node hooks.

```sh
bash poc/ocaml-dream/test-preview.sh
```

The preview suite checks all 11 unpublished routes on desktop/mobile with JavaScript disabled, draft labels, metadata, theme POSTs, demo fallback links, private paths, and production-startup guards. Native artifact/publishing tests run in `dune runtest` as part of Docker builds and cover deterministic rebuilds, stale/deleted content, timestamp preservation, partial staging, safe generated-file staging and dry runs.

## Native migration and final cutover gates

The Dream server, content compiler, development watcher, publication controller, browser/HTTP runner, PNG comparator, formatter and commit-message validator now use native tools. Dream CI no longer installs Node, pnpm or npm packages. The transitional Node exporter, MDX renderer, asset/index generators, Vitest reference tests and Dream Playwright test/config files have been retired.

`test-compiler.sh` compares a native export of the immutable `test-fixtures/compiler/source/` corpus with the checksummed frozen reference output: 51 articles and 44 code fences. It checks catalog values, file inventories, normalized HTML, metadata/URLs and every code character's computed style, including exact whitespace. Authored content can evolve independently of those fixtures. See [fixture provenance](test-fixtures/compiler/README.md).

The approved browser and OS bundle retains its original source-image identity to preserve rendering, but the test image explicitly removes Node and runs a native OCaml executable. It does not use a Node driver or Python Playwright. The 48 baseline PNGs are preserved byte-for-byte, with a SHA-256 manifest. Baseline updates require an explicit command outside CI, after the complete suite passes; publishing never accepts new baselines automatically.

The repository as a whole still contains the original Astro application, Node dependencies and legacy TypeScript/browser checks. The Astro Turso pre-push sync remains necessary while that app is deployed, so a push during this transition still needs that compatibility tooling. These remaining legacy dependencies are removed with the final directory replacement, not by breaking the current deployment. No Turso write or production deployment was performed during this tooling migration.

**Directory replacement is the last step.** Keep the Astro root and isolated `poc/ocaml-dream` layout until the native pipeline, full content/URL/metadata/no-JavaScript tests, reviewed screenshots, remote CI, real Vercel preview, HTTPS cookies/CSRF across instances, and dependency/image locking have all been verified. Only after those gates pass should the OCaml app replace the current root and the Astro/Turso/Node implementation be retired. This workflow does not move directories, change the production Vercel project or deploy anything.

## Next migration steps

1. Deploy this isolated slice as a Vercel preview and verify SSR/forms with JavaScript disabled, cookie behavior across instances, logs, and cold starts.
2. Verify bundled SQLite search and startup integrity checks on the actual Vercel preview.
3. Verify the Node-free Dream workflow in remote CI, then retire the legacy Astro tooling at final directory replacement.
4. Verify the locked toolchain and deployment on the target architecture before considering a production switch.
