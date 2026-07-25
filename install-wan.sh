#!/usr/bin/env bash
set -Eeuo pipefail

# Wan2.1 add-on installer
# -----------------------
# Installs the native Diffusers Wan2.1-T2V-1.3B backend and the shared LAN UI.

readonly REPO_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
readonly VERSION="$(tr -d '[:space:]' < "${REPO_DIR}/VERSION")"
readonly DATA_ROOT="${SULPHUR_DATA_ROOT:-/var/lib/glass}"
readonly CUDA_CACHE="${SULPHUR_CUDA_CACHE:-/var/cache/glass/cuda}"
readonly CACHE_DIR="${DATA_ROOT%/}/cache"
readonly WAN_DIR="${DATA_ROOT%/}/workspace/Wan2.1"
readonly UI_DIR="${DATA_ROOT%/}/workspace/sulphur-ui"
readonly MODEL_DIR="${DATA_ROOT%/}/models/Wan2.1-T2V-1.3B-Diffusers"
readonly OUTPUT_DIR="${WAN_DIR}/output"

readonly MODEL_ID="Wan-AI/Wan2.1-T2V-1.3B-Diffusers"
readonly MODEL_REVISION="0fad780a534b6463e45facd96134c9f345acfa5b"
readonly TORCH_VERSION="2.13.0"
readonly TORCHVISION_VERSION="0.28.0"
readonly DIFFUSERS_VERSION="0.39.0"
readonly TRANSFORMERS_VERSION="5.14.1"
readonly ACCELERATE_VERSION="1.14.0"
readonly HUGGINGFACE_HUB_VERSION="1.24.0"
readonly AIOHTTP_VERSION="3.14.3"
readonly REQUIRED_FREE_GIB=38

export DEBIAN_FRONTEND=noninteractive
export PIP_CACHE_DIR="${CACHE_DIR}/pip"
export HF_HOME="${CACHE_DIR}/huggingface"
export TORCH_HOME="${CACHE_DIR}/torch"
export CUDA_CACHE_PATH="${CUDA_CACHE}"

say() {
  printf '\n\033[1;36m==>\033[0m %s\n' "$*"
}

good() {
  printf '\033[1;32m✓\033[0m %s\n' "$*"
}

warn() {
  printf '\033[1;33m!\033[0m %s\n' "$*" >&2
}

die() {
  printf '\n\033[1;31mERROR:\033[0m %s\n' "$*" >&2
  exit 1
}

on_error() {
  local code=$?
  printf '\nWan2.1 installation stopped near line %s (exit %s).\n' \
    "${BASH_LINENO[0]}" "${code}" >&2
  printf 'Fix the error and run this installer again; downloads will resume.\n' >&2
  exit "${code}"
}
trap on_error ERR

usage() {
  cat <<EOF
Wan2.1 UI installer v${VERSION}

Usage:
  ./install-wan.sh --check    Check the machine without changing anything
  sudo ./install-wan.sh       Install Wan2.1 and start the LAN UI
  ./install-wan.sh --help     Show this help

Optional data location:
  sudo env SULPHUR_DATA_ROOT=/mnt/ai ./install-wan.sh

The model download is about 29 GB.
EOF
}

check_repo() {
  local required=(
    "VERSION"
    "install-wan.sh"
    "sulphurctl"
    "systemd/sulphur-ui.service.in"
    "systemd/sulphur-wan.service.in"
    "ui/app.py"
    "ui/static/index.html"
    "ui/static/styles.css"
    "ui/static/app.js"
    "wan/server.py"
    "workflows/workflow_api.json"
  )
  local file
  for file in "${required[@]}"; do
    [[ -f "${REPO_DIR}/${file}" ]] || die "Repository file is missing: ${file}"
  done

  [[ "${DATA_ROOT}" == /* && "${DATA_ROOT}" != "/" ]] \
    || die "SULPHUR_DATA_ROOT must be an absolute directory and cannot be /."
  [[ "${CUDA_CACHE}" == /* && "${CUDA_CACHE}" != "/" ]] \
    || die "SULPHUR_CUDA_CACHE must be an absolute directory and cannot be /."
  [[ "${REPO_DIR}${DATA_ROOT}${CUDA_CACHE}" != *[[:space:]]* ]] \
    || die "Repository and data paths cannot contain spaces."
}

existing_parent() {
  local path=$1
  while [[ ! -e "${path}" ]]; do
    path="$(dirname -- "${path}")"
  done
  printf '%s' "${path}"
}

check_machine() {
  command -v apt-get >/dev/null \
    || die "This installer supports Debian or Ubuntu systems with apt-get."
  command -v systemctl >/dev/null \
    || die "systemd is required but systemctl was not found."
  command -v nvidia-smi >/dev/null \
    || die "No NVIDIA driver found. Install the NVIDIA driver and reboot."
  nvidia-smi >/dev/null \
    || die "The NVIDIA driver exists, but the GPU is not accessible."

  local gpu_name vram_mib driver
  IFS=',' read -r gpu_name vram_mib driver < <(
    nvidia-smi \
      --query-gpu=name,memory.total,driver_version \
      --format=csv,noheader,nounits |
      head -n 1
  )
  gpu_name="${gpu_name#"${gpu_name%%[![:space:]]*}"}"
  vram_mib="${vram_mib//[[:space:]]/}"
  driver="${driver//[[:space:]]/}"
  printf 'GPU:        %s\n' "${gpu_name}"
  printf 'VRAM:       %s MiB\n' "${vram_mib}"
  printf 'Driver:     %s\n' "${driver}"
  (( vram_mib >= 8000 )) \
    || warn "Less than 8 GB VRAM detected. Wan2.1 may run out of memory."

  local memory_kib swap_kib
  memory_kib="$(awk '/MemTotal:/ {print $2}' /proc/meminfo)"
  swap_kib="$(awk '/SwapTotal:/ {print $2}' /proc/meminfo)"
  printf 'System RAM: %s GiB\n' "$((memory_kib / 1024 / 1024))"
  printf 'Swap:       %s GiB\n' "$((swap_kib / 1024 / 1024))"
  (( memory_kib >= 16 * 1024 * 1024 )) \
    || warn "Less than 16 GiB RAM detected. CPU offload may fail."
  (( memory_kib + swap_kib >= 24 * 1024 * 1024 )) \
    || warn "Less than 24 GiB combined RAM and swap detected. Add swap before the first render."

  local storage_probe available_kib required_kib
  storage_probe="$(existing_parent "${DATA_ROOT}")"
  available_kib="$(df -Pk "${storage_probe}" | awk 'NR == 2 {print $4}')"
  required_kib=$((REQUIRED_FREE_GIB * 1024 * 1024))
  printf 'Free disk:   %s GiB (need %s GiB)\n' \
    "$((available_kib / 1024 / 1024))" "${REQUIRED_FREE_GIB}"
  (( available_kib >= required_kib )) \
    || die "Not enough free space for ${DATA_ROOT}."

  good "Machine checks passed"
}

sed_value() {
  local value=$1
  value="${value//\\/\\\\}"
  value="${value//&/\\&}"
  value="${value//|/\\|}"
  printf '%s' "${value}"
}

install_units() {
  local repo_value data_value cuda_value model_value output_value
  local wan_python_value ui_python_value
  repo_value="$(sed_value "${REPO_DIR}")"
  data_value="$(sed_value "${DATA_ROOT%/}")"
  cuda_value="$(sed_value "${CUDA_CACHE}")"
  model_value="$(sed_value "${MODEL_DIR}")"
  output_value="$(sed_value "${OUTPUT_DIR}")"
  wan_python_value="$(sed_value "${WAN_DIR}/.venv/bin/python")"
  ui_python_value="$(sed_value "${UI_DIR}/.venv/bin/python")"

  local wan_temp ui_temp
  wan_temp="$(mktemp /run/sulphur-wan.XXXXXX)"
  ui_temp="$(mktemp /run/sulphur-ui.XXXXXX)"
  sed \
    -e "s|@PROJECT_DIR@|${repo_value}|g" \
    -e "s|@DATA_ROOT@|${data_value}|g" \
    -e "s|@CUDA_CACHE@|${cuda_value}|g" \
    -e "s|@WAN_MODEL_DIR@|${model_value}|g" \
    -e "s|@WAN_OUTPUT_DIR@|${output_value}|g" \
    -e "s|@WAN_PYTHON@|${wan_python_value}|g" \
    "${REPO_DIR}/systemd/sulphur-wan.service.in" > "${wan_temp}"
  sed \
    -e "s|@PROJECT_DIR@|${repo_value}|g" \
    -e "s|@UI_PYTHON@|${ui_python_value}|g" \
    "${REPO_DIR}/systemd/sulphur-ui.service.in" > "${ui_temp}"

  install -m 0644 "${wan_temp}" /etc/systemd/system/sulphur-wan.service
  install -m 0644 "${ui_temp}" /etc/systemd/system/sulphur-ui.service
  rm -- "${wan_temp}" "${ui_temp}"
}

wait_for_url() {
  local url=$1
  local label=$2
  local attempt
  for attempt in $(seq 1 60); do
    if curl --fail --silent --show-error --output /dev/null "${url}"; then
      good "${label} is ready"
      return
    fi
    sleep 2
  done
  die "${label} did not become ready at ${url}."
}

install_everything() {
  [[ ${EUID} -eq 0 ]] \
    || die "The full install needs root. Run: sudo ./install-wan.sh"

  say "Installing Linux packages"
  apt-get update
  apt-get install -y \
    build-essential \
    ca-certificates \
    curl \
    ffmpeg \
    git \
    python3 \
    python3-dev \
    python3-venv

  install -d -m 0755 \
    "${WAN_DIR}" \
    "${OUTPUT_DIR}" \
    "${UI_DIR}" \
    "${MODEL_DIR}" \
    "${CACHE_DIR}/huggingface" \
    "${CACHE_DIR}/pip" \
    "${CACHE_DIR}/torch" \
    "${CUDA_CACHE}"

  say "Installing the pinned Wan2.1 Diffusers runtime"
  if [[ ! -x "${WAN_DIR}/.venv/bin/python" ]]; then
    python3 -m venv "${WAN_DIR}/.venv"
  fi
  "${WAN_DIR}/.venv/bin/python" -m pip install --upgrade pip setuptools wheel
  "${WAN_DIR}/.venv/bin/python" -m pip install \
    "torch==${TORCH_VERSION}" \
    "torchvision==${TORCHVISION_VERSION}"
  "${WAN_DIR}/.venv/bin/python" -m pip install \
    "accelerate==${ACCELERATE_VERSION}" \
    "aiohttp==${AIOHTTP_VERSION}" \
    "diffusers==${DIFFUSERS_VERSION}" \
    "ftfy==6.3.1" \
    "huggingface-hub==${HUGGINGFACE_HUB_VERSION}" \
    "imageio==2.37.4" \
    "imageio-ffmpeg==0.6.0" \
    "protobuf==7.35.1" \
    "sentencepiece==0.2.2" \
    "transformers==${TRANSFORMERS_VERSION}"

  say "Installing the shared UI runtime"
  if [[ ! -x "${UI_DIR}/.venv/bin/python" ]]; then
    python3 -m venv "${UI_DIR}/.venv"
  fi
  "${UI_DIR}/.venv/bin/python" -m pip install --upgrade pip setuptools wheel
  "${UI_DIR}/.venv/bin/python" -m pip install "aiohttp==${AIOHTTP_VERSION}"

  say "Testing CUDA with PyTorch"
  "${WAN_DIR}/.venv/bin/python" - <<'PY'
import torch

if not torch.cuda.is_available():
    raise SystemExit("PyTorch cannot access CUDA. Check the NVIDIA driver and reboot.")
tensor = torch.ones((32, 32), device="cuda")
print(
    f"PyTorch {torch.__version__}; CUDA {torch.version.cuda}; "
    f"GPU {torch.cuda.get_device_name(0)}; "
    f"test sum {tensor.sum().item()}"
)
PY
  good "CUDA works"

  say "Downloading ${MODEL_ID} at the pinned revision"
  WAN_MODEL_ID="${MODEL_ID}" \
  WAN_MODEL_REVISION="${MODEL_REVISION}" \
  WAN_MODEL_DIR="${MODEL_DIR}" \
    "${WAN_DIR}/.venv/bin/python" - <<'PY'
import os
from huggingface_hub import snapshot_download

path = snapshot_download(
    repo_id=os.environ["WAN_MODEL_ID"],
    revision=os.environ["WAN_MODEL_REVISION"],
    local_dir=os.environ["WAN_MODEL_DIR"],
    allow_patterns=[
        "model_index.json",
        "scheduler/*",
        "text_encoder/*",
        "tokenizer/*",
        "transformer/*",
        "vae/*",
    ],
    max_workers=4,
)
print(f"Model snapshot ready: {path}")
PY
  good "Wan2.1 model snapshot is complete"

  say "Installing and starting the Wan2.1 services"
  install_units
  install -m 0755 "${REPO_DIR}/sulphurctl" /usr/local/bin/sulphurctl
  systemctl daemon-reload
  systemctl enable --now sulphur-wan.service
  systemctl enable --now sulphur-ui.service

  wait_for_url "http://127.0.0.1:8190/health" "Wan2.1 backend"
  wait_for_url "http://127.0.0.1:8088/api/health" "Simple UI"

  local lan_ip
  lan_ip="$(hostname -I | awk '{print $1}')"
  printf '\n\033[1;32mWan2.1 is installed in Inferno Studio.\033[0m\n'
  printf 'Simple UI: http://%s:8088\n' "${lan_ip}"
  printf '\nChoose Wan2.1 and Draft for the first test.\n'
  printf 'The first request loads the model before rendering begins.\n'
}

case "${1:-}" in
  --help|-h)
    usage
    ;;
  --check)
    check_repo
    check_machine
    printf '\nNo changes were made. This machine is ready for sudo ./install-wan.sh\n'
    ;;
  "")
    check_repo
    check_machine
    install_everything
    ;;
  *)
    usage >&2
    exit 2
    ;;
esac
