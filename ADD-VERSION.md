# Adding a New Omada Version (v6.x)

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
