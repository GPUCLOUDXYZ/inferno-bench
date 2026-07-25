#!/usr/bin/env bash
set -Eeuo pipefail

# SeedVR2-3B add-on installer
# ----------------------------
# Installs a pinned, low-VRAM SeedVR2 runtime and the shared Inferno LAN UI.

readonly REPO_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
readonly VERSION="$(tr -d '[:space:]' < "${REPO_DIR}/VERSION")"
readonly DATA_ROOT="${SULPHUR_DATA_ROOT:-/var/lib/glass}"
readonly CUDA_CACHE="${SULPHUR_CUDA_CACHE:-/var/cache/glass/cuda}"
readonly CACHE_DIR="${DATA_ROOT%/}/cache"
readonly RUNTIME_DIR="${DATA_ROOT%/}/workspace/SeedVR2-runtime"
readonly SEEDVR_DIR="${DATA_ROOT%/}/workspace/SeedVR2"
readonly UI_DIR="${DATA_ROOT%/}/workspace/sulphur-ui"
readonly MODEL_DIR="${DATA_ROOT%/}/models/SeedVR2-3B"
readonly INPUT_DIR="${SEEDVR_DIR}/input"
readonly OUTPUT_DIR="${SEEDVR_DIR}/output"

readonly RUNTIME_REPOSITORY="https://github.com/numz/ComfyUI-SeedVR2_VideoUpscaler.git"
readonly RUNTIME_COMMIT="5a4bf428f3735cc72ac760d40f372f94dec28422"
readonly RUNTIME_VERSION="2.5.23"
readonly MODEL_REPOSITORY="numz/SeedVR2_comfyUI"
readonly MODEL_REVISION="09ced71023636e9bc8cdf9cdecfb2625d1e691e8"
readonly DIT_FILE="seedvr2_ema_3b_fp8_e4m3fn.safetensors"
readonly DIT_SHA256="3bf1e43ebedd570e7e7a0b1b60d6a02e105978f505c8128a241cde99a8240cff"
readonly VAE_FILE="ema_vae_fp16.safetensors"
readonly VAE_SHA256="20678548f420d98d26f11442d3528f8b8c94e57ee046ef93dbb7633da8612ca1"
readonly TORCH_VERSION="2.13.0"
readonly TORCHVISION_VERSION="0.28.0"
readonly AIOHTTP_VERSION="3.14.3"
readonly REQUIRED_FREE_GIB=14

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
  printf '\nSeedVR2 installation stopped near line %s (exit %s).\n' \
    "${BASH_LINENO[0]}" "${code}" >&2
  printf 'Fix the error and rerun this installer; downloads will resume.\n' >&2
  exit "${code}"
}
trap on_error ERR

usage() {
  cat <<EOF
SeedVR2-3B UI installer v${VERSION}

Usage:
  ./install-seedvr2.sh --check    Check the machine without changing anything
  sudo ./install-seedvr2.sh       Install SeedVR2 and start the LAN UI
  ./install-seedvr2.sh --help     Show this help

Optional data location:
  sudo env SULPHUR_DATA_ROOT=/mnt/ai ./install-seedvr2.sh

This consumer-GPU recipe downloads about 4 GB of model weights.
It uses the ByteDance SeedVR2-3B architecture with a verified FP8 conversion,
full CPU block swap, and tiled VAE processing.
EOF
}

check_repo() {
  local required=(
    "VERSION"
    "install-seedvr2.sh"
    "sulphurctl"
    "systemd/sulphur-seedvr2.service.in"
    "systemd/sulphur-ui.service.in"
    "seedvr/server.py"
    "ui/app.py"
    "ui/static/index.html"
    "ui/static/styles.css"
    "ui/static/app.js"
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
    || warn "Less than 8 GB VRAM detected. Even the low-memory preset may fail."

  local memory_kib swap_kib
  memory_kib="$(awk '/MemTotal:/ {print $2}' /proc/meminfo)"
  swap_kib="$(awk '/SwapTotal:/ {print $2}' /proc/meminfo)"
  printf 'System RAM: %s GiB\n' "$((memory_kib / 1024 / 1024))"
  printf 'Swap:       %s GiB\n' "$((swap_kib / 1024 / 1024))"
  (( memory_kib >= 16 * 1024 * 1024 )) \
    || warn "Less than 16 GiB RAM detected. CPU block swap may fail."
  (( memory_kib + swap_kib >= 24 * 1024 * 1024 )) \
    || warn "Less than 24 GiB combined RAM and swap detected."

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
  local repo_value data_value cuda_value model_value runtime_value
  local input_value output_value seedvr_python_value ui_python_value
  repo_value="$(sed_value "${REPO_DIR}")"
  data_value="$(sed_value "${DATA_ROOT%/}")"
  cuda_value="$(sed_value "${CUDA_CACHE}")"
  model_value="$(sed_value "${MODEL_DIR}")"
  runtime_value="$(sed_value "${RUNTIME_DIR}")"
  input_value="$(sed_value "${INPUT_DIR}")"
  output_value="$(sed_value "${OUTPUT_DIR}")"
  seedvr_python_value="$(sed_value "${RUNTIME_DIR}/.venv/bin/python")"
  ui_python_value="$(sed_value "${UI_DIR}/.venv/bin/python")"

  local seedvr_temp ui_temp
  seedvr_temp="$(mktemp /run/sulphur-seedvr2.XXXXXX)"
  ui_temp="$(mktemp /run/sulphur-ui.XXXXXX)"
  sed \
    -e "s|@PROJECT_DIR@|${repo_value}|g" \
    -e "s|@DATA_ROOT@|${data_value}|g" \
    -e "s|@CUDA_CACHE@|${cuda_value}|g" \
    -e "s|@SEEDVR_MODEL_DIR@|${model_value}|g" \
    -e "s|@SEEDVR_RUNTIME_DIR@|${runtime_value}|g" \
    -e "s|@SEEDVR_INPUT_DIR@|${input_value}|g" \
    -e "s|@SEEDVR_OUTPUT_DIR@|${output_value}|g" \
    -e "s|@SEEDVR_PYTHON@|${seedvr_python_value}|g" \
    "${REPO_DIR}/systemd/sulphur-seedvr2.service.in" > "${seedvr_temp}"
  sed \
    -e "s|@PROJECT_DIR@|${repo_value}|g" \
    -e "s|@UI_PYTHON@|${ui_python_value}|g" \
    "${REPO_DIR}/systemd/sulphur-ui.service.in" > "${ui_temp}"

  install -m 0644 "${seedvr_temp}" /etc/systemd/system/sulphur-seedvr2.service
  install -m 0644 "${ui_temp}" /etc/systemd/system/sulphur-ui.service
  rm -- "${seedvr_temp}" "${ui_temp}"
}

verify_file() {
  local expected=$1
  local path=$2
  [[ -f "${path}" ]] \
    && printf '%s  %s\n' "${expected}" "${path}" | sha256sum --check --status
}

download_model_file() {
  local filename=$1
  local expected=$2
  local final_path="${MODEL_DIR}/${filename}"
  local partial_path="${final_path}.part"
  local url="https://huggingface.co/${MODEL_REPOSITORY}/resolve/${MODEL_REVISION}/${filename}?download=true"

  if verify_file "${expected}" "${final_path}"; then
    good "${filename} is already downloaded and verified"
    return
  fi
  if [[ -f "${final_path}" ]]; then
    warn "${filename} failed verification; downloading a clean copy."
    rm -- "${final_path}"
  fi
  curl \
    --fail \
    --location \
    --retry 5 \
    --retry-all-errors \
    --continue-at - \
    --output "${partial_path}" \
    "${url}"
  verify_file "${expected}" "${partial_path}" \
    || die "SHA-256 verification failed for ${filename}."
  mv -- "${partial_path}" "${final_path}"
  good "${filename} downloaded and verified"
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
    || die "The full install needs root. Run: sudo ./install-seedvr2.sh"

  say "Installing Linux packages"
  apt-get update
  apt-get install -y \
    ca-certificates \
    curl \
    ffmpeg \
    git \
    python3 \
    python3-dev \
    python3-venv

  install -d -m 0755 \
    "${RUNTIME_DIR}" \
    "${SEEDVR_DIR}" \
    "${INPUT_DIR}" \
    "${OUTPUT_DIR}" \
    "${UI_DIR}" \
    "${MODEL_DIR}" \
    "${CACHE_DIR}/huggingface" \
    "${CACHE_DIR}/pip" \
    "${CACHE_DIR}/torch" \
    "${CUDA_CACHE}"

  say "Fetching SeedVR2 runtime v${RUNTIME_VERSION} at its pinned commit"
  if [[ -d "${RUNTIME_DIR}/.git" ]]; then
    [[ "$(git -C "${RUNTIME_DIR}" remote get-url origin)" == "${RUNTIME_REPOSITORY}" ]] \
      || die "${RUNTIME_DIR} has an unexpected Git remote."
  elif [[ -n "$(find "${RUNTIME_DIR}" -mindepth 1 -maxdepth 1 -print -quit)" ]]; then
    die "${RUNTIME_DIR} exists and is not the expected Git repository."
  else
    git -C "${RUNTIME_DIR}" init
    git -C "${RUNTIME_DIR}" remote add origin "${RUNTIME_REPOSITORY}"
  fi
  git -C "${RUNTIME_DIR}" fetch --depth 1 origin "${RUNTIME_COMMIT}"
  git -C "${RUNTIME_DIR}" checkout --detach "${RUNTIME_COMMIT}"
  [[ "$(git -C "${RUNTIME_DIR}" rev-parse HEAD)" == "${RUNTIME_COMMIT}" ]] \
    || die "SeedVR2 runtime checkout did not match the pinned commit."

  say "Installing the pinned SeedVR2 Python runtime"
  if [[ ! -x "${RUNTIME_DIR}/.venv/bin/python" ]]; then
    python3 -m venv "${RUNTIME_DIR}/.venv"
  fi
  "${RUNTIME_DIR}/.venv/bin/python" -m pip install --upgrade \
    "pip==26.1.2" "setuptools==83.0.0" "wheel==0.47.0"
  "${RUNTIME_DIR}/.venv/bin/python" -m pip install \
    "torch==${TORCH_VERSION}" \
    "torchvision==${TORCHVISION_VERSION}"
  "${RUNTIME_DIR}/.venv/bin/python" -m pip install \
    "accelerate==1.14.0" \
    "aiohttp==${AIOHTTP_VERSION}" \
    "diffusers==0.36.0" \
    "einops==0.8.1" \
    "gguf==0.17.1" \
    "huggingface-hub==1.3.4" \
    "matplotlib==3.10.8" \
    "numpy==2.3.5" \
    "omegaconf==2.3.0" \
    "opencv-python==4.13.0.92" \
    "peft==0.18.0" \
    "psutil==7.2.2" \
    "rotary-embedding-torch==0.8.9" \
    "safetensors==0.6.2" \
    "tqdm==4.67.1" \
    "transformers==5.3.0"
  "${RUNTIME_DIR}/.venv/bin/python" -m pip check

  say "Installing the shared UI runtime"
  if [[ ! -x "${UI_DIR}/.venv/bin/python" ]]; then
    python3 -m venv "${UI_DIR}/.venv"
  fi
  "${UI_DIR}/.venv/bin/python" -m pip install --upgrade \
    "pip==26.1.2" "setuptools==83.0.0" "wheel==0.47.0"
  "${UI_DIR}/.venv/bin/python" -m pip install "aiohttp==${AIOHTTP_VERSION}"

  say "Testing CUDA with PyTorch"
  "${RUNTIME_DIR}/.venv/bin/python" - <<'PY'
import torch

if not torch.cuda.is_available():
    raise SystemExit("PyTorch cannot access CUDA. Check the NVIDIA driver and reboot.")
tensor = torch.ones((32, 32), device="cuda")
print(
    f"PyTorch {torch.__version__}; CUDA {torch.version.cuda}; "
    f"GPU {torch.cuda.get_device_name(0)}; test sum {tensor.sum().item()}"
)
PY
  good "CUDA works"

  say "Downloading the verified SeedVR2-3B FP8 model and VAE"
  download_model_file "${DIT_FILE}" "${DIT_SHA256}"
  download_model_file "${VAE_FILE}" "${VAE_SHA256}"

  say "Installing and starting the SeedVR2 services"
  install_units
  install -m 0755 "${REPO_DIR}/sulphurctl" /usr/local/bin/sulphurctl
  systemctl daemon-reload
  systemctl enable --now sulphur-seedvr2.service
  systemctl enable --now sulphur-ui.service

  wait_for_url "http://127.0.0.1:8191/health" "SeedVR2 backend"
  wait_for_url "http://127.0.0.1:8088/api/health" "Inferno Studio"

  local lan_ip
  lan_ip="$(hostname -I | awk '{print $1}')"
  printf '\n\033[1;32mSeedVR2-3B is installed in Inferno Studio.\033[0m\n'
  printf 'Simple UI: http://%s:8088\n' "${lan_ip}"
  printf '\nOpen Restore video, upload a short clip, and start with Preview.\n'
}

case "${1:-}" in
  --help|-h)
    usage
    ;;
  --check)
    check_repo
    check_machine
    printf '\nNo changes were made. This machine is ready for sudo ./install-seedvr2.sh\n'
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
