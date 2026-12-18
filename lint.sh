#!/bin/bash
# Lint and check entrypoint for this repository.
#
# Runs every check in containers so no local tool installation is needed;
# podman is the only prerequisite (same as build.sh). Results are reported
# per check; the script exits non-zero if any check fails.
#
# Image provenance and pin policy:
# Every image is pinned by digest below. Images come only from their tool's
# own project (source repos listed). Bumping a digest is a manual,
# one-commit-per-image change; re-verify the digest against the project's
# own release channel when bumping. Never re-point these to floating tags.
#
#   ubuntu:24.04
#     base image of the production Dockerfile (canonical Docker images);
#     the apt repository provides shellcheck and shfmt (distro-signed
#     packages, versions float with the distro, currently 0.9.0 / 3.8.0)
#   ghcr.io/hadolint/hadolint:v2.12.0
#     source: github.com/hadolint/hadolint (built by the project's CI)
#   docker.io/davidanson/markdownlint-cli2:v0.24.2
#     source: github.com/DavidAnson/markdownlint-cli2 (author-published)
#   ghcr.io/editorconfig-checker/editorconfig-checker:v3.11.1
#     source: github.com/editorconfig-checker/editorconfig-checker
#   registry.k8s.io/kustomize/kustomize:v5.8.0
#     source: kubernetes-sigs/kustomize (Kubernetes project registry)
#
# Accepted hadolint warnings, by code:
#   DL3006 base image version comes from --build-arg (pinned in versions/*.env)
#   DL3008 pin apt versions (base image is a moving tag)
#   DL3015 --no-install-recommends in throwaway build stage
#   DL3003 cd inside a single RUN is the correct pattern here

set -u

HADOLINT_IMAGE="ghcr.io/hadolint/hadolint@sha256:30a8fd2e785ab6176eed53f74769e04f125afb2f74a6c52aef7d463583b6d45e"
MARKDOWNLINT_IMAGE="docker.io/davidanson/markdownlint-cli2@sha256:a61f8c7bb69b952dfa92c6697a953a3373c6982fb92300d9880d85cfcacd4883"
EDITORCONFIG_IMAGE="ghcr.io/editorconfig-checker/editorconfig-checker@sha256:6780223109e9270cd08644dbbc9304d173793d1ab8bb2aa11a1481f920288bb5"
KUSTOMIZE_IMAGE="registry.k8s.io/kustomize/kustomize@sha256:98424842862ed35fa666dbaac02159623567e1e9e184d91382fa665e89023258"
HADOLINT_ACCEPTED="DL3006|DL3008|DL3015|DL3003"

SHELL_SCRIPTS=(build.sh entrypoint.sh healthcheck.sh lint.sh test/*.sh)

FIX_MODE=0
ALL_MODE=0
usage() {
  cat <<'EOF'
Usage: ./lint.sh [--fix] [--all] [--help]

  (default)  run all checks, report results
  --fix      additionally apply fixes: shfmt formatting, markdownlint fixes
  --all      extend hadolint to the standalone omada_v6*.Dockerfile files
    (legacy omada_v5* files are always excluded)
  --help     show this help

All checks run in podman containers; no local tool installation is needed.
The first run pulls images and installs apt packages, so it is slower.
EOF
}

while [[ "$#" -gt 0 ]]; do
  case $1 in
  --fix) FIX_MODE=1 ;;
  --all) ALL_MODE=1 ;;
  --help)
    usage
    exit 0
    ;;
  *)
    echo "Unknown option: $1" >&2
    echo "Usage: $0 [--fix] [--all] [--help]" >&2
    exit 1
    ;;
  esac
  shift
done

if ! command -v podman >/dev/null 2>&1; then
  echo "ERROR: podman is required. Install it first (e.g. apt install podman)." >&2
  exit 1
fi

RESULTS=()
note() {
  local status="$1" name="$2"
  RESULTS+=("${status}: ${name}")
  echo "==> ${status}: ${name}"
}

crun() {
  podman run --rm -v "$PWD:/mnt:Z" --workdir /mnt "$@"
}

echo "==> shellcheck (bash syntax and logic)"
if crun ubuntu:24.04 bash -c \
  'apt-get update -qq && apt-get install -yqq shellcheck >/dev/null && shellcheck -s bash -x "$@"' _ "${SHELL_SCRIPTS[@]}"; then
  note PASSED shellcheck
else
  note FAILED shellcheck
fi

echo "==> shfmt (shell formatting)"
if [[ $FIX_MODE -eq 1 ]]; then
  # shellcheck disable=SC2016 # the single-quoted script runs in the container
  if crun -e HUID="$(id -u)" -e HGID="$(id -g)" ubuntu:24.04 bash -c \
    'apt-get update -qq && apt-get install -yqq shfmt >/dev/null && shfmt -i 2 -w "$@" && chown "$HUID":"$HGID" "$@"' _ "${SHELL_SCRIPTS[@]}"; then
    note "PASSED (files rewritten)" shfmt
  else
    note FAILED shfmt
  fi
else
  if crun ubuntu:24.04 bash -c \
    'apt-get update -qq && apt-get install -yqq shfmt >/dev/null && shfmt -d -i 2 "$@"' _ "${SHELL_SCRIPTS[@]}"; then
    note PASSED shfmt
  else
    note FAILED shfmt
  fi
fi

echo "==> hadolint (Dockerfiles)"
HADOLINT_FILES=(Dockerfile)
if [[ $ALL_MODE -eq 1 ]]; then
  HADOLINT_FILES+=(omada_v6*.Dockerfile)
fi
# No 2>&1: podman stderr (pull progress) must not pollute the captured
# hadolint findings — it would otherwise be flagged as lint output on a
# fresh runner. Stderr prints live instead.
HADOLINT_OUTPUT="$(crun --entrypoint hadolint "${HADOLINT_IMAGE}" "${HADOLINT_FILES[@]}")"
HADOLINT_EXIT=$?
HADOLINT_REMAINING="$(printf '%s\n' "${HADOLINT_OUTPUT}" | grep -vE "${HADOLINT_ACCEPTED}" || true)"
if [[ $HADOLINT_EXIT -eq 0 ]]; then
  note PASSED hadolint
elif [[ -z "${HADOLINT_OUTPUT//[[:space:]]/}" ]]; then
  note "FAILED (no output from hadolint; exit code $HADOLINT_EXIT)" hadolint
elif [[ -z "${HADOLINT_REMAINING//[[:space:]]/}" ]]; then
  note "PASSED (only accepted warnings)" hadolint
else
  printf '%s\n' "${HADOLINT_OUTPUT}" | grep -vE "${HADOLINT_ACCEPTED}"
  note FAILED hadolint
fi

echo "==> markdownlint-cli2 (markdown)"
MD_ARGS=("**/*.md")
if [[ $FIX_MODE -eq 1 ]]; then
  MD_ARGS+=("--fix")
fi
if crun --user "$(id -u):$(id -g)" "${MARKDOWNLINT_IMAGE}" "${MD_ARGS[@]}"; then
  note PASSED markdownlint
else
  note FAILED markdownlint
fi

echo "==> editorconfig-checker (whitespace, indents, final newline)"
if crun "${EDITORCONFIG_IMAGE}"; then
  note PASSED editorconfig
else
  note FAILED editorconfig
fi

echo "==> kustomize build (kubernetes overlays)"
KUSTOMIZE_OK=1
for overlay in kubernetes/overlays/omada-v5.x kubernetes/overlays/omada-v6.x; do
  if ! crun "${KUSTOMIZE_IMAGE}" build "$overlay" >/dev/null; then
    echo "kustomize build failed: $overlay"
    KUSTOMIZE_OK=0
  fi
done
if [[ $KUSTOMIZE_OK -eq 1 ]]; then
  note PASSED kustomize
else
  note FAILED kustomize
fi

echo
FAILURES=0
for line in "${RESULTS[@]}"; do
  echo "$line"
  [[ $line == FAILED* ]] && FAILURES=$((FAILURES + 1))
done
if [[ $FAILURES -gt 0 ]]; then
  echo "LINT RESULT: FAILED ($FAILURES check(s) failed)"
  exit 1
fi
echo "LINT RESULT: PASSED"
