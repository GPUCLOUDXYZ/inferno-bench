#!/bin/sh
set -eu

# Friendly streamed entry point for the SeedVR2-3B restoration edition.
command -v curl >/dev/null 2>&1 || {
  printf 'ERROR: curl is required.\n' >&2
  exit 1
}

BOOTSTRAP_FILE="$(mktemp "${TMPDIR:-/tmp}/inferno-bench-seedvr2-bootstrap.XXXXXX")"
cleanup() {
  rm -f -- "${BOOTSTRAP_FILE}"
}
trap cleanup EXIT HUP INT TERM

curl -fsSL \
  https://raw.githubusercontent.com/GPUCLOUDXYZ/inferno-bench/main/bootstrap.sh \
  -o "${BOOTSTRAP_FILE}"

SULPHUR_INSTALLER="install-seedvr2.sh" \
SULPHUR_RELEASE="${SULPHUR_RELEASE:-v1.2.0}" \
  sh "${BOOTSTRAP_FILE}"
