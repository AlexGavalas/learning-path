# Native browser and visual tests

The test runner is compiled OCaml. It controls Chromium through the native CDP
pipe protocol, uses Cohttp for HTTP assertions, and decodes/compares PNGs through
`stb_image` and `stb_image_write`. No Node, npm, Playwright driver, Python browser
driver or WebSocket service is needed.

The pinned Ubuntu Noble/Chromium revision 1255 environment originally used for
the approved screenshots is preserved. Its source image is still identified as
`mcr.microsoft.com/playwright:v1.65.2-noble`; our browser-test image purges Node
before copying in the native executable. Its native libraries, fonts and browser
are used as data/runtime artifacts. The app and development images do not contain
this browser toolchain.

## Run

```sh
bash poc/ocaml-dream/test-visual.sh
bash poc/ocaml-dream/test-preview.sh
```

The scripts build the current artifacts and an isolated app container, then run
the native browser client in its network namespace. They require Linux ARM64,
matching the approved browser/font/CPU environment and the CI runner. They do not
reuse or stop a local review/development server. The first run downloads/builds
its optional native test dependencies; subsequent code builds reuse cached
Cohttp and PNG libraries.

There are 194 production checks for the current corpus: 96 per desktop/mobile
profile, plus two cross-origin embed execution checks. The 30 preview checks
cover all 11 drafts on both profiles, collection labels, native theme POSTs,
private artifacts and the two optional demo embeds. Counts adapt as source
content changes. JavaScript is disabled for functional and static screenshot page tests. Real
browser input events exercise GET search, CSRF-protected POST theme forms,
cookie persistence and navigation. The four motion regressions enable test-only navigation instrumentation; the optional
embed checks enable document JavaScript, serving a deterministic cross-origin fixture through CDP Fetch
interception to verify real sandbox/CSP/isolation behaviour.

All source routes, publication policy, full rendered bodies, metadata, heading
fragments, original asset bytes, redirects/HEAD, private paths and literal SQLite
search results remain covered. HTTP and source expectations do not depend on the
generated SQLite database. Frozen compiler fixtures separately preserve the
independent reference output of the retired renderer.

## Screenshots and diagnostics

`baselines/` contains the original 48 light/dark screenshots, copied byte-for-byte
before removing the old runner. Its provenance manifest records their SHA-256
hashes. Desktop is 1440×1000 and mobile is 390×844, with scale 1, UTC, en-GB,
reduced motion, the original Linux font defaults and the original theme cookies.
Eleven scenes use full-page captures; the long design-patterns scene captures the
viewport. The comparator retains a 0.1 YIQ colour threshold and allows zero
changed pixels; above-threshold anti-aliasing changes also count as differences.

Results, actual/diff PNGs, failed-page HTML and Chromium stderr are written under
`test-results/dream/` or `test-results/dream-preview/`. Failures produce a nonzero
exit code and CI uploads these artifacts. The native PNG unit suite tests both
RGB and RGBA data, threshold handling and deliberately changed-pixel rejection.

For an intentional design change only:

```sh
bash poc/ocaml-dream/test-visual.sh --update-baselines
bash poc/ocaml-dream/test-visual.sh
```

Updates are refused in CI, preview mode or focused runs. All 194 checks must pass
and all 48 candidates must be captured before the PNGs and their manifest are
replaced. Inspect the image changes before committing. Normal checks and content
publishing never update them.

`--embeds-only` focuses the two cross-origin checks; `--smoke` focuses desktop
screenshots. Unsupported flags fail explicitly.

## Navigation during motion

The production suite also exercises Notes → Blog and Blog → Notes with normal
motion on desktop and mobile. Test-only CDP instrumentation pauses the actual
cross-document fade halfway through. The navigation text is compared with its
settled pixels, detecting snapshot scaling/offsets that reduced-motion static
baselines cannot catch. This adds no script to the application. Use
`bash poc/ocaml-dream/test-visual.sh --navigation-only` for this focused check.

The shared header/navigation remain outside the transition: `:root` opts out of
root snapshots and only `.page-content` receives a transition name while `:active-view-transition`
matches. The name is removed automatically when navigation settles, preserving
normal text compositing; browsers without that selector use ordinary navigation. Content
snapshots preserve their intrinsic pixels rather than stretching text between
pages of different heights. Reduced-motion navigation remains unanimated.
