# Faster deployment builds

A normal Docker/Vercel build now installs the server-only lock (132 packages,
versus 145 for the full native tools), then builds `main.exe` from its six source
modules. It does not install the Markdown compiler, YAML/Oniguruma bindings,
Unicode tables or patched Ochre, copy grammar data, build publication/dev tools,
or run unit tests. The existing CI/native tooling targets still run those checks.
Content and public assets remain the final image layers, so a content-only update
can reuse the complete server binary when Docker layers are available.

## Persistent CI caches

`dream-visual.yml` restores/exports BuildKit GitHub Actions caches (`mode=max`)
for the native tools, browser tools, formatter and server dependencies. Native
Docker scripts use the same selected builder; it automatically loads built
images so existing `docker run` commands keep working. CI cache storage is
independent of Vercel's cache and does not guarantee Vercel layer reuse.

## Prebuilt server toolchain and runtime libraries

`dream-toolchain.yml` builds the server dependency and runtime-base images on
AMD64 and ARM64, using separate persistent GitHub Actions caches. It also compiles
the production image for both architectures before allowing publication.
It only triggers for toolchain inputs, not normal content or OCaml-source edits.
The ordinary Dream CI workflow remains responsible for unit and browser tests.

Registry publication is opt-in. No images are published by PR builds. Either:

- Set the repository Actions variable `DREAM_PUBLISH_TOOLCHAIN=true` and push a
  toolchain change on `feat/rewrite-ocaml` or `master`; or
- Run **Dream server toolchain images** with `publish=true` via workflow dispatch
  once that workflow is available on the repository's default branch.

The job uses `GITHUB_TOKEN` with package-write permission, with no new PAT or
Vercel secret. It publishes these packages under the repository owner's GHCR:

- `ghcr.io/alexgavalas/learning-path-dream-server-toolchain`
- `ghcr.io/alexgavalas/learning-path-dream-runtime-base`

Tags identify a SHA-256 hash of the Dockerfile (with image-reference defaults
normalized), server manifests/lock, OS snapshot configuration and fingerprint
helper. A label and file inside each image record that hash; labels also identify
the image's server/runtime role. Source code, content, assets and secrets are not
included in these reusable images.

After the first successful publication:

1. Set both GHCR packages to **public**, allowing Vercel to pull them without
   registry credentials. This is a package setting, not a source-repository change.
2. Download `dream-toolchain-pins` from the workflow run. It contains the exact
   `bash poc/ocaml-dream/pin-toolchain.sh ...` command with both published digests.
3. Run that command locally. It pulls both images, checks their role and input
   fingerprint, then updates only the two `ARG` defaults in `Dockerfile`.
4. Review and commit the Dockerfile change, then deploy the branch on Vercel.

The references must include `@sha256:...`; mutable tags are rejected. Image
pinning does not change the input fingerprint. Deployment builds independently
verify the embedded fingerprints, so changing a lock or toolchain input without
refreshing its published images fails rather than silently using stale packages.

Once pinned, the deployment graph pulls the two images, compiles only the server,
and packages current committed content/assets. It skips opam initialization,
repository synchronization, dependency compilation and apt installs entirely.
The initial publication still performs that work once; pulls and application
compilation remain, so actual Vercel build times must be measured after activation.

Before publication, the Dockerfile defaults to local stages and works without
GHCR. To temporarily bootstrap locally after changing toolchain inputs:

```sh
docker build \
    --build-arg SERVER_TOOLCHAIN=server-dependencies \
    --build-arg SERVER_RUNTIME=runtime-base \
    --target runtime -t learning-path-dream-poc poc/ocaml-dream
```

Refresh server locks with `update-locks.sh` alongside the existing compiler,
browser and formatter locks. Existing local development and content compilation
continue using the full toolchain, independently of server-image publication.

When adding a server module or library, keep `server.dune`, its explicit source
`COPY` in `Dockerfile`, and `learning_path_server.opam` in sync. The production
build and browser suites exercise that independent deployment definition.
