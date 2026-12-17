# AGENTS.md

Guidance for AI agents working in this repo. This repo packages TP-Link's Omada Software Controller into a container image; the Omada software itself is unmodified.

## Build

- Build command: `./build.sh --set-ver <version> [--file <dockerfile>]` (uses podman with `--format docker`).
  - `--set-ver` is always required. It is also the key used to locate an optional `versions/<version>.env` metadata file.
  - `--file` optionally overrides which Dockerfile is built. If omitted, the `DOCKERFILE` field from the env file is used. If neither is available the build errors out and asks the user to rerun with `--file`.
- `--help` lists versions from `versions/*.env` (derived, not hardcoded).
- **Env files** (`versions/<ver>.env`, shell-sourceable) use two namespaces, distinguished by prefix:
  - `BUILD_ARG_<NAME>="value"` → forwarded to `podman build` as `--build-arg <NAME>=value` (prefix stripped; only these become build-args). No fixed allowlist or required-set — a template that needs a new argument just adds a `BUILD_ARG_*` line.
  - Any other `<NAME>="value"` (e.g. `DOCKERFILE`) → consumed by `build.sh` only, never forwarded.
- **Build-args vs. no build-args**: whether build-args flow at all depends on whether the env file declares any `BUILD_ARG_*` entries — not on the `DOCKERFILE` value. The older `versions/*.env` files set only `DOCKERFILE`, so their standalone `omada_v*.Dockerfile` builds with zero build-args (baked-in `ARG` defaults stay in effect). Newer env files point `DOCKERFILE` at the shared template (`Dockerfile` at repo root) and declare the version-specifics as `BUILD_ARG_*`.
- **Image tag**: `BUILD_ARG_OMADA_VER` from the env file if set and non-empty, otherwise the `--set-ver` value. Single source of truth for the version.
- **v5.x capabilities**: `build.sh` auto-adds `--cap-add=DAC_READ_SEARCH,SETGID,SETUID,NET_BIND_SERVICE` when the tag starts with `5.`. v5.x installs via `.deb` and the service starts during build → caps required. v6.x uses `.tar.gz` + `install.sh init-cluster-mode` (no service start) → no caps. Do not pass caps manually.
- **Checksum**: `BUILD_ARG_OMADA_SHA512` in the env file, maintained manually (TP-Link publishes no official checksums). Set to empty to skip verification.
- `legacy/build.sh` is the pre-refactor build script kept for reference. The older `omada_v*.Dockerfile` files at the repo root are kept for rebuilding previous versions and may break if upstream download URLs, package repos, or third-party artifacts change.

## Adding a new Omada version (v6.x)

Checklist for adding a new release. v5.x is legacy: no new versions, untested, uses standalone `omada_v5*.Dockerfile`s — do not add versions there.

1. Git state: verify the checkout is clean and on a versioned feature branch (`release/v<ver>` — never `main`). Create the branch if none exists.
2. Check https://www.tp-link.com/us/support/download/omada-software-controller/ for a newer release than the latest tracked one. If none, stop here.
3. If one exists: report the version and show the user the product page https://support.omadanetworks.com/us/product/omada-software-controller/ . Ask the user to (a) review the release notes at the release's document page — confirm the direct-upgrade path and any new dependency requirements — and (b) paste the direct Linux x64 `.tar.gz` URL from the browser download button. Continue with the user-provided URL.
4. Check the latest MongoDB 8.0 patch: https://www.mongodb.com/docs/manual/release-notes/8.0/ (or the pinned apt repo: https://repo.mongodb.org/apt/ubuntu/dists/noble/mongodb-org/8.0/multiverse/binary-amd64/). Default `BUILD_ARG_MONGO_VER` to that patch. The Dockerfile pins the 8.0 series — a major-series change, or a new Java/JSVC version, requires Dockerfile edits: alert the user.
5. Download the package twice (e.g. `curl -fsSLO <url>` into a scratch dir), `sha512sum` both files, confirm identical, then use it as `BUILD_ARG_OMADA_SHA512`. Empty skips verification — never for a release.
6. `cp versions/<prev>.env versions/<new>.env`; update `BUILD_ARG_OMADA_VER`, `BUILD_ARG_OMADA_DOWNLOAD_URL`, `BUILD_ARG_OMADA_SHA512`, `BUILD_ARG_MONGO_VER`; keep `DOCKERFILE="Dockerfile"`. Container-only rebuilds: name the file `<ver>-r1` and reuse the original URL/checksum. `build.sh` needs no changes — it forwards whatever the env file declares. After creating the env file, show it to the user and ask them to review the URL, checksum, and dependency values against the release notes before continuing.
7. Update README's "Published Image Versions" table and bump `newTag` in `kubernetes/overlays/omada-v6.x/kustomization.yaml` to the new version (the image exists once the `v<ver>` tag is published).
8. Ask first, then build and test: `./build.sh --set-ver <ver>`, then `./test/run.sh --tag <ver> --suite smoke` (lifecycle too if `entrypoint.sh`/`healthcheck.sh` changed). hadolint/shellcheck only if Dockerfile/scripts changed.
9. Pushing tag `v<ver>` publishes to GHCR + Docker Hub and creates the release; the `release/v<ver>` branch pushes a replaceable `-dev` image. See the release policy before tagging.

New major Omada version: verify `healthcheck.sh` still greps the correct `tpeap status` string (it differs by major version).

## Lint

- **Run `./lint.sh` before declaring done.** All checks run in podman containers — no local tool installs; podman is the only prerequisite. Checks: shellcheck + shfmt (apt packages inside the `ubuntu:24.04` base image), hadolint (`Dockerfile`; `--all` adds the standalone `omada_v6*.Dockerfile`), markdownlint (all `*.md`), editorconfig-checker (indentation, trailing whitespace, final newline — all tracked files), kustomize build of both kubernetes overlays. Legacy `omada_v5*` Dockerfiles and `legacy/` are excluded.
- Every lint image is digest-pinned in `lint.sh` and sourced only from its tool's own project (source repos listed in the script header). Updating a pin is manual — one commit per image, re-verify the digest against the project's own release channel when bumping (agents: propose a bump when you notice a newer version). Never re-point the digests to floating tags.
- **Accepted hadolint warnings** (suppressed in `lint.sh`, no fixing needed): DL3006 (`FROM` version comes from `--build-arg`, pinned in `versions/*.env`), DL3008 (pin apt versions — base image is a moving tag), DL3015 (`--no-install-recommends` in throwaway build stage), DL3003 (`cd` inside a single `RUN` is the correct pattern).
- shellcheck runs with `-x`, and `source=` directives resolve from the repo root — run `./lint.sh` from the repository root.
- opencode's formatter auto-running shfmt on `.sh`/`.bash` writes is a convenience only; `./lint.sh` is the source of truth.

## CI / release flow

- **All work happens on versioned feature branches, not `main`.** Merge with `--ff-only` or squash (if throwaway commits exist). See branch lane naming below.
- CI workflow: `.github/workflows/container-image.yml`; behavior documented in `.github/workflows/README.md`.
- CI runs a `lint` job (`./lint.sh`) before the build job — the image build only starts after lint passes.
- Branch lanes: `release/v*`, `deps/v*` build and push a `-dev` image to GHCR; `bugfix/v*`, `refactor/v*`, and `workflow-dev` are build-only (no publish). Version tags (`v*`) push to both GHCR and Docker Hub and create a GitHub release.
- `workflow-dev` builds a static v6.x tag (currently `6.2.10.17`) — use this lane to test workflow changes without a versioned branch.
- Runtime test: v6.x is run-tested post-build (`tpeap start` must report "Started successfully."); v5.x is not tested (legacy).
- Concurrency control cancels superseded branch runs; tag runs are never cancelled.
- Release policy: version tags (e.g. `6.2.10.17`) are immutable; container-only rebuilds use a revision suffix (e.g. `6.2.10.17-r1`); `-dev` tags are replaceable.

## Image runtime conventions

- Container runs as non-root user `omada` (UID/GID 550). `sudo` is restricted via `omada_sudoers` to `/usr/bin/tpeap` and `/opt/tplink/EAPController/bin/control.sh` only.
- `entrypoint.sh` starts `tpeap` and `wait`s on `sleep infinity`; traps SIGTERM/SIGINT to run `tpeap stop`. Use `--stop-timeout=300` (graceful shutdown can take minutes depending on MongoDB size).
- `healthcheck.sh` greps `tpeap status` for "Omada Controller is running." / "Omada Network Application is running." (the string differs by major version).
- v5.x images require `--cap-add=DAC_READ_SEARCH,SETGID,SETUID,NET_BIND_SERVICE` at runtime; v6.x runs with zero added caps.
- Persistent volumes: `/opt/tplink/EAPController/logs` and `/opt/tplink/EAPController/data`.

## Kubernetes

- `kubernetes/base` + Kustomize overlays `kubernetes/overlays/omada-v5.x` / `kubernetes/overlays/omada-v6.x`. The v5.x overlay adds capabilities; the v6.x overlay adds none.
- Kubernetes LoadBalancer services do not forward L2 broadcast, so Omada auto-discovery fails. Use Layer 3 adoption: DHCP Option 138 or a manually set Controller Inform URL.

## Verification

Runtime tests are shell scripts in `test/`. The image must be built first (`./build.sh --set-ver <ver>`). v6.x only — v5.x is legacy and not tested.

    ./test/run.sh --tag <ver> --suite smoke       # tpeap start/stop via direct commands (~1min)
    ./test/run.sh --tag <ver> --suite lifecycle   # full container lifecycle: no-args entrypoint, status, healthcheck, graceful stop (~2-3min)

- **smoke**: starts `tpeap` directly (`sudo tpeap start`/`stop`), confirms "Started successfully." / "Stop successfully." Run for `Dockerfile`/`ARG`/`versions/*.env`/`build.sh` changes.
- **lifecycle**: starts the container with no args (default entrypoint path), polls logs for startup, asserts `tpeap status` and `healthcheck.sh` exit 0, then graceful-stops via SIGTERM and verifies "Stop successfully." Run when `entrypoint.sh`, `omada_sudoers`, `healthcheck.sh`, or `Dockerfile` `USER`/`ENTRYPOINT`/`HEALTHCHECK` lines change.
- No test needed for `README.md`, docs, `kubernetes/`, `legacy/`, or comments-only changes.

There is no CI gate for local changes (CI runs only on versioned branches/tags), so local verification is the only pre-push check. The build is expensive — minutes, pulls base layers, builds jsvc from source. **Ask before running** the build or a test; present them as separate proposals, not assumptions. If the user has authorised verification for the current task, proceed without re-asking within that task.
