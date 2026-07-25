#!/bin/sh
set -eu

# Tiny streamed entry point for:
# curl -fsSL https://raw.githubusercontent.com/GPUCLOUDXYZ/inferno-bench/main/bootstrap.sh | sh
#
# This script downloads a pinned InfernoBench release, runs its read-only hardware
# check, keeps the installer source in a stable location, and starts setup.

REPOSITORY="GPUCLOUDXYZ/inferno-bench"
RELEASE="${SULPHUR_RELEASE:-v1.2.0}"
INSTALLER="${SULPHUR_INSTALLER:-install.sh}"
DATA_ROOT="${SULPHUR_DATA_ROOT:-/var/lib/glass}"
CUDA_CACHE="${SULPHUR_CUDA_CACHE:-/var/cache/glass/cuda}"
INSTALL_DIR="${SULPHUR_INSTALL_DIR:-${DATA_ROOT%/}/workspace/inferno-bench-${RELEASE#v}}"

say() {
  printf '\n\033[1;36m==>\033[0m %s\n' "$*"
}

die() {
  printf '\n\033[1;31mERROR:\033[0m %s\n' "$*" >&2
  exit 1
}

command -v curl >/dev/null 2>&1 || die "curl is required."
command -v tar >/dev/null 2>&1 || die "tar is required."
command -v mktemp >/dev/null 2>&1 || die "mktemp is required."

case "${INSTALLER}" in
  install.sh|install-wan.sh|install-seedvr2.sh) ;;
  *) die "Unknown Sulphur installer: ${INSTALLER}" ;;
esac
case "${RELEASE}" in
  ""|*[!A-Za-z0-9._-]*) die "Invalid Sulphur release: ${RELEASE}" ;;
esac

case "${DATA_ROOT}" in
  /*) ;;
  *) die "SULPHUR_DATA_ROOT must be an absolute path." ;;
esac
case "${INSTALL_DIR}" in
  /*) ;;
  *) die "SULPHUR_INSTALL_DIR must be an absolute path." ;;
esac

TEMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/inferno-bench-bootstrap.XXXXXX")"
cleanup() {
  rm -rf -- "${TEMP_DIR}"
}
trap cleanup EXIT HUP INT TERM

SOURCE_DIR="${TEMP_DIR}/source"
ARCHIVE="${TEMP_DIR}/sulphur.tar.gz"
mkdir -p "${SOURCE_DIR}"

say "Fetching InfernoBench ${RELEASE}"
curl \
  --fail \
  --location \
  --silent \
  --show-error \
  --retry 5 \
  --output "${ARCHIVE}" \
  "https://github.com/${REPOSITORY}/archive/refs/tags/${RELEASE}.tar.gz"
tar -xzf "${ARCHIVE}" -C "${SOURCE_DIR}" --strip-components=1

[ -x "${SOURCE_DIR}/${INSTALLER}" ] \
  || die "The downloaded release does not contain an executable ${INSTALLER}."

say "Checking this machine (no changes yet)"
env \
  SULPHUR_DATA_ROOT="${DATA_ROOT}" \
  SULPHUR_CUDA_CACHE="${CUDA_CACHE}" \
  "${SOURCE_DIR}/${INSTALLER}" --check

if [ "${SULPHUR_BOOTSTRAP_DRY_RUN:-0}" = "1" ]; then
  say "Dry run complete; installation was not started"
  exit 0
fi

if [ "$(id -u)" -eq 0 ]; then
  ROOT_COMMAND=""
else
  command -v sudo >/dev/null 2>&1 \
    || die "sudo is required. Install sudo or run this command as root."
  say "Administrator access is needed for installation"
  sudo -v
  ROOT_COMMAND="sudo"
fi

if [ -e "${INSTALL_DIR}" ]; then
  [ -f "${INSTALL_DIR}/VERSION" ] \
    || die "${INSTALL_DIR} already exists and is not an InfernoBench installation."
  INSTALLED_VERSION="$(tr -d '[:space:]' < "${INSTALL_DIR}/VERSION")"
  RELEASE_VERSION="${RELEASE#v}"
  [ "${INSTALLED_VERSION}" = "${RELEASE_VERSION}" ] \
    || die "${INSTALL_DIR} contains v${INSTALLED_VERSION}; move it aside before installing ${RELEASE}."
  say "Reusing InfernoBench ${RELEASE} at ${INSTALL_DIR}"
else
  say "Saving installer files to ${INSTALL_DIR}"
  ${ROOT_COMMAND} install -d -m 0755 "$(dirname -- "${INSTALL_DIR}")"
  ${ROOT_COMMAND} cp -a "${SOURCE_DIR}" "${INSTALL_DIR}"
fi

say "Installing InfernoBench ${RELEASE}"
${ROOT_COMMAND} env \
  SULPHUR_DATA_ROOT="${DATA_ROOT}" \
  SULPHUR_CUDA_CACHE="${CUDA_CACHE}" \
  "${INSTALL_DIR}/${INSTALLER}"
