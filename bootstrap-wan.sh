#!/bin/sh
set -eu

# Friendly streamed entry point for the Wan2.1 edition.
command -v curl >/dev/null 2>&1 || {
  printf 'ERROR: curl is required.\n' >&2
  exit 1
}

BOOTSTRAP_FILE="$(mktemp "${TMPDIR:-/tmp}/inferno-bench-wan-bootstrap.XXXXXX")"
cleanup() {
  rm -f -- "${BOOTSTRAP_FILE}"
}
trap cleanup EXIT HUP INT TERM

curl -fsSL \
  https://raw.githubusercontent.com/GPUCLOUDXYZ/inferno-bench/main/bootstrap.sh \
  -o "${BOOTSTRAP_FILE}"

SULPHUR_INSTALLER="install-wan.sh" \
SULPHUR_RELEASE="${SULPHUR_RELEASE:-v1.1.1}" \
  sh "${BOOTSTRAP_FILE}"
