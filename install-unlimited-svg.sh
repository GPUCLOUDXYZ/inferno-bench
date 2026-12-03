#!/usr/bin/env bash
set -Eeuo pipefail

# Baidu Unlimited-SVG add-on installer
readonly REPO_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
readonly DATA_ROOT="${SULPHUR_DATA_ROOT:-/var/lib/glass}"
readonly RUNTIME_DIR="${DATA_ROOT%/}/workspace/Unlimited-SVG"
readonly MODEL_REPO="baidu/Unlimited-SVG"
readonly MODEL_REVISION="b639846504cd82058351bd2db65da17c4a848b6c"
readonly MODEL_DIR="${DATA_ROOT%/}/models/Unlimited-SVG/${MODEL_REVISION}"
readonly PYTHON_VERSION="3.12.16"
readonly UV_VERSION="0.13.7"
readonly UV_ARCHIVE="uv-x86_64-unknown-linux-gnu.tar.gz"
readonly UV_SHA256="c5221ff41b7892bfc223543883600125f6a47fe845093e0f5bdff4f359196d83"
readonly GPU_INDEX="${UNLIMITED_SVG_GPU:-0}"
readonly SERVICE="sulphur-unlimited-svg.service"
readonly URL="http://127.0.0.1:8192"
readonly -a APP_FILES=(server.py index.html preview.js)
GPU_UUID=""
TEMP_DIR=""

say() { printf '\n==> %s\n' "$*"; }
warn() { printf 'WARNING: %s\n' "$*" >&2; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

usage() {
  cat <<'HELP'
Unlimited-SVG benchmark installer

  ./install-unlimited-svg.sh --check    Check hardware without making changes
  sudo ./install-unlimited-svg.sh       Install and start the local browser lab
  ./install-unlimited-svg.sh --help     Show this help

The lab listens on http://127.0.0.1:8192. The model is about 6.7 GB.
Optional overrides: SULPHUR_DATA_ROOT, UNLIMITED_SVG_GPU, UNLIMITED_SVG_UV.
HELP
}

check_machine() {
  [[ "$(uname -s)" == Linux && "$(uname -m)" == x86_64 ]] \
    || die "Unlimited-SVG requires x86-64 Linux."
  [[ "${DATA_ROOT}" =~ ^/[a-zA-Z0-9._/-]+$ && "$(realpath -m "${DATA_ROOT}")" != / ]] \
    || die "SULPHUR_DATA_ROOT must be an absolute path without spaces and cannot be /."
  [[ "${GPU_INDEX}" =~ ^[0-9]+$ ]] || die "UNLIMITED_SVG_GPU must be an NVIDIA GPU index."
  if [[ -n "${UNLIMITED_SVG_UV:-}" ]]; then
    [[ "${UNLIMITED_SVG_UV}" == /* && -x "${UNLIMITED_SVG_UV}" ]] \
      || die "UNLIMITED_SVG_UV must be an absolute path to an executable uv binary."
  fi

  local command file
  for command in curl flock realpath sha256sum tar nvidia-smi systemctl; do
    command -v "${command}" >/dev/null || die "${command} is required."
  done
  for file in "${APP_FILES[@]}" requirements.txt; do
    [[ -f "${REPO_DIR}/unlimited-svg/${file}" ]] || die "Missing unlimited-svg/${file}."
  done
  [[ -f "${REPO_DIR}/checksums/Unlimited-SVG.sha256" && -f "${REPO_DIR}/systemd/${SERVICE}.in" ]] \
    || die "Run this script from a complete InfernoBench checkout."

  local systemd_version systemd_major status
  systemd_version="$(systemctl --version)"
  read -r _ systemd_major _ <<<"${systemd_version}"
  [[ "${systemd_major}" =~ ^[0-9]+$ ]] && (( systemd_major >= 247 )) \
    || die "systemd 247 or newer is required."
  status="$(systemctl is-system-running 2>/dev/null || true)"
  [[ "${status}" == running || "${status}" == degraded ]] \
    || die "Start the systemd system manager before installing Unlimited-SVG."

  local info gpu_name total_mib free_mib driver compute
  info="$(nvidia-smi -i "${GPU_INDEX}" \
    --query-gpu=uuid,name,memory.total,memory.free,driver_version,compute_cap \
    --format=csv,noheader,nounits)" || die "Could not query GPU ${GPU_INDEX}."
  IFS=, read -r GPU_UUID gpu_name total_mib free_mib driver compute <<<"${info}"
  total_mib="${total_mib//[[:space:]]/}"
  free_mib="${free_mib//[[:space:]]/}"
  driver="${driver//[[:space:]]/}"
  compute="${compute//[[:space:]]/}"
  [[ "${GPU_UUID}" =~ ^GPU-[a-fA-F0-9-]+$ && "${total_mib}" =~ ^[0-9]+$ &&
     "${free_mib}" =~ ^[0-9]+$ && "${driver}" =~ ^[0-9]+\. && "${compute}" =~ ^[0-9]+\. ]] \
    || die "Could not determine NVIDIA GPU capabilities."
  (( ${driver%%.*} >= 570 )) || die "Install an NVIDIA driver compatible with CUDA 12.8 (570 or newer)."
  (( ${compute%%.*} >= 8 )) || die "The selected GPU must support native BF16."
  (( total_mib >= 14000 )) || die "Select a GPU with at least 16 GB of VRAM."
  printf 'GPU %s:%s, %s MiB free of %s MiB, driver %s\n' \
    "${GPU_INDEX}" "${gpu_name}" "${free_mib}" "${total_mib}" "${driver}"
  (( free_mib >= 13000 )) || warn "Free about 13,000 MiB of GPU memory before converting images."

  local storage_parent available_kib ram_kib
  storage_parent="${DATA_ROOT}"
  while [[ ! -e "${storage_parent}" ]]; do
    storage_parent="$(dirname -- "${storage_parent}")"
  done
  [[ -d "${storage_parent}" ]] || die "SULPHUR_DATA_ROOT must point to a directory."
  available_kib="$(df -Pk "${storage_parent}" | awk 'NR == 2 {print $4}')"
  ram_kib="$(awk '/^MemTotal:/ {print $2}' /proc/meminfo)"
  (( ram_kib >= 24 * 1024 * 1024 )) || warn "24 GiB of system RAM is recommended."
  printf 'Free disk: %s GiB\n' "$((available_kib / 1024 / 1024))"
  if [[ ! -x "${RUNTIME_DIR}/.venv/bin/python" ]]; then
    (( available_kib >= 24 * 1024 * 1024 )) || die "A fresh installation requires 24 GiB of free disk space."
  fi
}

check_sha256() {
  local path="$1" expected="$2"
  [[ -f "${path}" ]] && printf '%s  %s\n' "${expected}" "${path}" | sha256sum --check --status
}

download_model() {
  local expected file target partial
  while read -r expected file; do
    target="${MODEL_DIR}/${file}"
    check_sha256 "${target}" "${expected}" && continue

    say "Fetching ${file}"
    partial="${target}.part"
    if ! check_sha256 "${partial}" "${expected}"; then
      curl --fail --location --show-error --silent --connect-timeout 15 --retry 5 --continue-at - \
        --output "${partial}" \
        "https://huggingface.co/${MODEL_REPO}/resolve/${MODEL_REVISION}/${file}"
      if ! check_sha256 "${partial}" "${expected}"; then
        rm -f -- "${partial}"
        die "SHA-256 mismatch for ${file}. Rerun the installer to download it again."
      fi
    fi
    chmod 0644 "${partial}"
    mv -f -- "${partial}" "${target}"
  done < "${REPO_DIR}/checksums/Unlimited-SVG.sha256"
}

install_runtime() {
  local uv="${UNLIMITED_SVG_UV:-${RUNTIME_DIR}/bin/uv}"
  if [[ -z "${UNLIMITED_SVG_UV:-}" ]]; then
    local archive="${RUNTIME_DIR}/downloads/${UV_ARCHIVE}"
    if ! check_sha256 "${archive}" "${UV_SHA256}"; then
      curl --fail --location --silent --show-error --connect-timeout 15 --retry 5 \
        --output "${TEMP_DIR}/${UV_ARCHIVE}" \
        "https://github.com/astral-sh/uv/releases/download/${UV_VERSION}/${UV_ARCHIVE}"
      check_sha256 "${TEMP_DIR}/${UV_ARCHIVE}" "${UV_SHA256}" || die "uv archive checksum mismatch."
      mv -f -- "${TEMP_DIR}/${UV_ARCHIVE}" "${archive}"
    fi
    tar -xzf "${archive}" -C "${TEMP_DIR}" --strip-components=1 uv-x86_64-unknown-linux-gnu/uv
    install -m 0755 "${TEMP_DIR}/uv" "${uv}"
  fi

  export UV_CACHE_DIR="${RUNTIME_DIR}/cache/uv"
  export UV_PYTHON_INSTALL_DIR="${RUNTIME_DIR}/python"
  export UV_PYTHON_PREFERENCE=only-managed

  local python="${RUNTIME_DIR}/.venv/bin/python"
  "${uv}" --no-config venv --python "${PYTHON_VERSION}" --allow-existing "${RUNTIME_DIR}/.venv"
  "${uv}" --no-config pip install --python "${python}" --index https://download.pytorch.org/whl/cu128 \
    torch==2.10.0+cu128 torchvision==0.25.0+cu128
  "${uv}" --no-config pip install --python "${python}" --index https://pypi.org/simple \
    --requirements "${REPO_DIR}/unlimited-svg/requirements.txt"
  "${uv}" --no-config pip check --python "${python}"

  CUDA_VISIBLE_DEVICES="${GPU_UUID}" "${python}" - <<'PY'
import torch

if not torch.cuda.is_available() or not torch.cuda.is_bf16_supported(including_emulation=False):
    raise SystemExit("PyTorch cannot use BF16 CUDA on the selected GPU.")
print(f"PyTorch {torch.__version__}, CUDA {torch.version.cuda}, GPU {torch.cuda.get_device_name(0)}")
print(f"GPU test sum {torch.ones((32, 32), device='cuda', dtype=torch.bfloat16).sum().item()}")
PY
}

install_service() {
  local file
  for file in "${APP_FILES[@]}"; do
    install -m 0644 "${REPO_DIR}/unlimited-svg/${file}" "${RUNTIME_DIR}/app/${file}"
  done

  local token="${RUNTIME_DIR}/access-token"
  if [[ ! -s "${token}" ]]; then
    (
      umask 077
      "${RUNTIME_DIR}/.venv/bin/python" -c 'import secrets; print(secrets.token_urlsafe(24))' \
        > "${TEMP_DIR}/access-token"
      mv -f -- "${TEMP_DIR}/access-token" "${token}"
    )
  fi
  chown root:root "${token}"
  chmod 0600 "${token}"

  sed -e "s|@RUNTIME_DIR@|${RUNTIME_DIR}|g" -e "s|@MODEL_DIR@|${MODEL_DIR}|g" \
    -e "s|@GPU_UUID@|${GPU_UUID}|g" "${REPO_DIR}/systemd/${SERVICE}.in" \
    > "${TEMP_DIR}/${SERVICE}"
  install -m 0644 "${TEMP_DIR}/${SERVICE}" "/etc/systemd/system/${SERVICE}"
  systemctl daemon-reload
  systemctl restart "${SERVICE}"
  local attempt
  for ((attempt=0; attempt<120; attempt++)); do
    if systemctl is-active --quiet "${SERVICE}" &&
      curl --fail --silent --max-time 2 "${URL}/health" | grep -Fq '"model":"baidu/Unlimited-SVG"'; then
      systemctl enable "${SERVICE}"
      printf '\nOpen %s/#TOKEN\nGet TOKEN with: sudo cat %s\n' "${URL}" "${token}"
      return
    fi
    sleep 1
  done
  die "The service did not become ready. Inspect it with journalctl -u ${SERVICE}."
}

install_all() {
  (( EUID == 0 )) || die "Run sudo ./install-unlimited-svg.sh to install."
  exec 9>/run/lock/sulphur-unlimited-svg.lock
  flock -n 9 || die "Another Unlimited-SVG installation is running."
  install -d -m 0755 "${RUNTIME_DIR}" "${MODEL_DIR}"
  TEMP_DIR="$(mktemp -d "${RUNTIME_DIR}/.install.XXXXXX")"
  trap 'rm -rf -- "${TEMP_DIR}"' EXIT
  install -d -m 0755 "${RUNTIME_DIR}"/{app,bin,downloads}

  say "Installing the isolated Python and CUDA runtime"
  install_runtime
  say "Verifying the pinned Unlimited-SVG checkpoint"
  download_model
  say "Starting the Unlimited-SVG benchmark service"
  install_service
}

case "${1:-}" in
  --help|-h) usage ;;
  --check)
    [[ "$#" -eq 1 ]] || die "Pass --help for usage."
    check_machine
    printf 'Machine checks passed. No changes made.\n'
    ;;
  "") check_machine; install_all ;;
  *) usage >&2; exit 2 ;;
esac
