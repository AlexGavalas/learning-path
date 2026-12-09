# Local defaults work before publishing. pin-toolchain.sh replaces these with
# verified immutable registry references after the manual toolchain workflow.
ARG SERVER_TOOLCHAIN=server-dependencies
ARG SERVER_RUNTIME=runtime-base
FROM ocaml/opam:debian-13-ocaml-5.5@sha256:84dcbd2cac9becfa7070be820dd26be47a7852fec5e8a8d58cb2032bd87f25dd AS upstream-compiler
FROM upstream-compiler AS compiler-base
USER root
ARG TARGETARCH
ADD --checksum=sha256:8b24ef2f3f44a31763f54878454fb52afa1f2db7e00abed58b8d4e7ee7e290a6 https://github.com/ocaml/opam/releases/download/2.6.1/opam-2.6.1-arm64-linux /tmp/opam-arm64
ADD --checksum=sha256:b533d393a6967150d6ef41cb3d71e147e93ecbabeb59e921aa412c0ae79ebe3d https://github.com/ocaml/opam/releases/download/2.6.1/opam-2.6.1-x86_64-linux /tmp/opam-amd64
RUN case "$TARGETARCH" in arm64|amd64) install -m 755 "/tmp/opam-$TARGETARCH" /usr/local/bin/opam ;; *) exit 1 ;; esac \
    && rm /tmp/opam-arm64 /tmp/opam-amd64
USER opam
ENV OPAMYES=1
RUN opam init --reinit --disable-sandboxing --yes --no-setup

# Package definitions and source checksums are frozen as well as package versions.
RUN git -C /home/opam/opam-repository fetch --depth=1 origin ad6e28b3bf89915847bd2f4a4b45e76dde79fb4f \
    && git -C /home/opam/opam-repository checkout --detach ad6e28b3bf89915847bd2f4a4b45e76dde79fb4f \
    && opam update default
USER root
COPY configure-apt.sh /tmp/configure-apt.sh
RUN sh /tmp/configure-apt.sh debian
USER opam
FROM compiler-base AS dependencies
WORKDIR /home/opam/app
COPY --chown=opam:opam learning_path_poc.opam learning_path_poc.opam.locked ./
RUN opam install . --locked --deps-only --yes --jobs=4
FROM dependencies AS compiler-dependencies
COPY --chown=opam:opam compiler-patches /tmp/compiler-patches
RUN opam source ochre.1.1.0 --dir=/tmp/ochre-patched \
    && cd /tmp/ochre-patched && patch -p1 < /tmp/compiler-patches/ochre-zero-width-captures.patch \
    && opam pin add ochre /tmp/ochre-patched --yes --no-action \
    && opam reinstall ochre --yes --jobs=4
FROM compiler-dependencies AS development
ENV PATH="/home/opam/.opam/5.5/bin:${PATH}" OPAM_SWITCH_PREFIX=/home/opam/.opam/5.5 HOME=/tmp DUNE_CACHE=disabled
USER root
# The upstream image makes /home/opam private. Dev runs under the host UID;
# installed toolchain files are public and remain read-only in that container.
RUN chmod a+rx /home/opam
ENTRYPOINT ["dune"]

# Production has no dependency on the content compiler, grammar data or tests.
FROM compiler-base AS server-dependencies
WORKDIR /home/opam/server
COPY --chown=opam:opam learning_path_server.opam learning_path_server.opam.locked ./
RUN opam install ./learning_path_server.opam --locked --deps-only --yes --jobs=4

ARG TOOLCHAIN_FINGERPRINT=""
LABEL dev.learningpath.toolchain.fingerprint="$TOOLCHAIN_FINGERPRINT" dev.learningpath.toolchain.role="server"
RUN printf '%s' "$TOOLCHAIN_FINGERPRINT" > /home/opam/server/.toolchain-fingerprint

FROM ${SERVER_TOOLCHAIN} AS server-build
ARG SERVER_TOOLCHAIN
COPY --chown=opam:opam Dockerfile configure-apt.sh learning_path_server.opam learning_path_server.opam.locked toolchain-fingerprint.sh /tmp/toolchain-inputs/
RUN if [ "$SERVER_TOOLCHAIN" != server-dependencies ]; then \
      test -s /home/opam/server/.toolchain-fingerprint \
      && test "$(bash /tmp/toolchain-inputs/toolchain-fingerprint.sh)" = "$(cat /home/opam/server/.toolchain-fingerprint)"; fi
WORKDIR /home/opam/server
COPY --chown=opam:opam dune-project ./
COPY --chown=opam:opam server.dune ./dune
COPY --chown=opam:opam main.ml content.ml site.ml assets.ml search.ml settings.ml ./
RUN opam exec -- dune build ./main.exe

FROM compiler-dependencies AS build
COPY --chown=opam:opam dune-project dune *.ml ./
COPY --chown=opam:opam compiler-data ./compiler-data
RUN opam exec -- dune build && opam exec -- dune runtest

FROM debian:trixie-slim@sha256:8aa5a7bf5a1955bddbe7d74fcdd0b91ab30e74362a8b73af672b0481b35b44a0 AS runtime-base
COPY --from=upstream-compiler /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/ca-certificates.crt
COPY configure-apt.sh /tmp/configure-apt.sh
RUN sh /tmp/configure-apt.sh debian && apt-get update && apt-get install --yes --no-install-recommends libssl3t64 libev4t64 libsqlite3-0 ca-certificates \
    && rm -rf /var/lib/apt/lists/* \
    && useradd --system --uid 10001 app
WORKDIR /app

ARG TOOLCHAIN_FINGERPRINT=""
LABEL dev.learningpath.toolchain.fingerprint="$TOOLCHAIN_FINGERPRINT" dev.learningpath.toolchain.role="runtime"
RUN printf '%s' "$TOOLCHAIN_FINGERPRINT" > /opt/learning-path-runtime-fingerprint

FROM ${SERVER_RUNTIME} AS base
ARG SERVER_RUNTIME
COPY Dockerfile configure-apt.sh learning_path_server.opam learning_path_server.opam.locked toolchain-fingerprint.sh /tmp/toolchain-inputs/
RUN if [ "$SERVER_RUNTIME" != runtime-base ]; then \
      test -s /opt/learning-path-runtime-fingerprint \
      && test "$(bash /tmp/toolchain-inputs/toolchain-fingerprint.sh)" = "$(cat /opt/learning-path-runtime-fingerprint)"; fi

FROM base AS tooling
RUN apt-get update && apt-get install --yes --no-install-recommends libonig5 libyaml-0-2 libffi8 && rm -rf /var/lib/apt/lists/*
COPY --from=build /home/opam/app/_build/default/compile.exe /compile
COPY compiler-data /compiler-data
ENV DREAM_COMPILER_DATA=/compiler-data
COPY --from=build /home/opam/app/_build/default/artifact.exe /artifact
USER app
ENTRYPOINT ["/artifact"]

FROM base AS runtime
COPY --from=server-build /home/opam/server/_build/default/main.exe ./server
COPY content ./content
COPY public ./public
USER app
ENV PORT=8080
EXPOSE 8080
CMD ["./server"]

# Browser testing is an optional toolchain, separate from server/dev dependencies.
FROM compiler-dependencies AS browser-dependencies
COPY --chown=opam:opam browser-tests/dream_browser_checks.opam browser-tests/dream_browser_checks.opam.locked /tmp/
RUN opam install /tmp/dream_browser_checks.opam --locked --deps-only --yes --jobs=4
FROM browser-dependencies AS browser-build
WORKDIR /home/opam/browser-checks
COPY --chown=opam:opam browser-tests/*.ml browser-tests/dune browser-tests/dune-project ./
COPY --chown=opam:opam compiler_frontmatter.ml compiler_util.ml artifact_support.ml ./
RUN opam exec -- dune build && opam exec -- dune runtest

# Preserve the approved Chromium, OS libraries and fonts; remove its old Node
# bootstrap tooling. Browser automation and PNG comparison are native OCaml.
FROM mcr.microsoft.com/playwright:v1.65.2-noble@sha256:d25b33f3d4d72b7cdc149823ebe8ced8df5d9cd2ceb543cfc92e1bfac071d2e5 AS browser-tests
COPY configure-apt.sh /tmp/configure-apt.sh
RUN sh /tmp/configure-apt.sh ubuntu && apt-get update && apt-get purge --yes nodejs \
    && apt-get install --yes --no-install-recommends libev4 libonig5 libyaml-0-2 libffi8 \
    && rm -rf /var/lib/apt/lists/* \
    && ! command -v node && ! command -v npm
COPY --from=browser-build /home/opam/browser-checks/_build/default/browser_checks.exe /browser-checks
ENTRYPOINT ["/browser-checks"]

FROM compiler-dependencies AS formatter-build
COPY --chown=opam:opam formatter.opam formatter.opam.locked /tmp/
RUN opam install /tmp/formatter.opam --locked --deps-only --yes --jobs=4
FROM base AS formatter
COPY --from=formatter-build /home/opam/.opam/5.5/bin/ocamlformat /ocamlformat
USER app
ENTRYPOINT ["/ocamlformat"]

# A plain docker build must continue producing the deployable server image.
FROM runtime AS default
