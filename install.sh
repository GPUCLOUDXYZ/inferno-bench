#!/usr/bin/env bash
set -Eeuo pipefail

# Sulphur local installer
# ------------------------
# Installs a pinned, tested ComfyUI + Sulphur-2 stack and a simple LAN UI.
# Run "./install.sh --check" first, then "sudo ./install.sh".

readonly REPO_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
readonly VERSION="$(tr -d '[:space:]' < "${REPO_DIR}/VERSION")"
readonly DATA_ROOT="${SULPHUR_DATA_ROOT:-/var/lib/glass}"
readonly CUDA_CACHE="${SULPHUR_CUDA_CACHE:-/var/cache/glass/cuda}"
readonly COMFY_DIR="${DATA_ROOT%/}/workspace/ComfyUI"
readonly UI_DIR="${DATA_ROOT%/}/workspace/sulphur-ui"
readonly MODEL_DIR="${DATA_ROOT%/}/models/sulphur-2"
readonly CACHE_DIR="${DATA_ROOT%/}/cache"

readonly COMFY_COMMIT="a449f5f987d49ecce18245d1402e4ec68513e7c0"
readonly TORCH_VERSION="2.13.0"
readonly TORCHVISION_VERSION="0.28.0"
readonly TORCHAUDIO_VERSION="2.11.0"
readonly REQUIRED_FREE_GIB=65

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
  printf '\nInstallation stopped near line %s (exit %s).\n' "${BASH_LINENO[0]}" "${code}" >&2
  printf 'Read the error above, fix it, and run this installer again.\n' >&2
  printf 'Large downloads are kept as .part files and will resume.\n' >&2
  exit "${code}"
}
trap on_error ERR

usage() {
  cat <<EOF
Sulphur installer v${VERSION}

Usage:
  ./install.sh --check        Check the machine without changing anything
  sudo ./install.sh           Install and start everything
  ./install.sh --help         Show this help

Optional data location:
  sudo env SULPHUR_DATA_ROOT=/mnt/ai ./install.sh

The default data location is ${DATA_ROOT}.
The download is about 43 GB (40 GiB).
EOF
}

check_repo() {
  local required=(
    "VERSION"
    "checksums/SHA256SUMS"
    "workflows/workflow_api.json"
    "workflows/sulphur-2-t2v-16gb.json"
    "systemd/sulphur-comfyui.service.in"
    "systemd/sulphur-ui.service.in"
    "ui/app.py"
    "ui/static/index.html"
    "ui/static/styles.css"
    "ui/static/app.js"
    "sulphurctl"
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
    || die "Repository and data paths cannot contain spaces. Move this repo to a path without spaces."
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
    || die "No NVIDIA driver found. Install the NVIDIA driver, reboot, and run --check again."
  nvidia-smi >/dev/null \
    || die "The NVIDIA driver exists, but the GPU is not accessible. Try rebooting."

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
  (( vram_mib >= 15000 )) \
    || warn "Less than 16 GB VRAM detected. This exact workflow may run out of memory."

  local memory_kib
  memory_kib="$(awk '/MemTotal:/ {print $2}' /proc/meminfo)"
  printf 'System RAM: %s GiB\n' "$((memory_kib / 1024 / 1024))"
  (( memory_kib >= 28 * 1024 * 1024 )) \
    || warn "Less than 28 GiB RAM detected. Model offload may be too slow or fail."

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

expected_hash() {
  local relative_path=$1
  local hash
  hash="$(
    awk -v file="${relative_path}" \
      '$2 == file {print $1}' \
      "${REPO_DIR}/checksums/SHA256SUMS"
  )"
  [[ -n "${hash}" ]] || die "Missing checksum for ${relative_path}"
  printf '%s' "${hash}"
}

download_model() {
  local relative_path=$1
  local url=$2
  local destination="${MODEL_DIR}/${relative_path}"
  local partial="${destination}.part"
  local checksum
  checksum="$(expected_hash "${relative_path}")"

  install -d -m 0755 "$(dirname -- "${destination}")"

  if [[ -f "${destination}" ]] &&
    printf '%s  %s\n' "${checksum}" "${destination}" |
      sha256sum --check --status; then
    good "Already verified: ${relative_path}"
    return
  fi

  if [[ -f "${destination}" ]]; then
    local bad_file="${destination}.bad.$(date '+%Y%m%d%H%M%S')"
    warn "Existing file has the wrong checksum; moving it to ${bad_file}"
    mv -- "${destination}" "${bad_file}"
  fi

  say "Downloading ${relative_path}"
  if ! curl \
    --fail \
    --location \
    --progress-bar \
    --retry 20 \
    --retry-all-errors \
    --retry-delay 5 \
    --connect-timeout 30 \
    --continue-at - \
    --output "${partial}" \
    "${url}"; then
    die "Download failed. Run the installer again to resume ${relative_path}."
  fi

  if ! printf '%s  %s\n' "${checksum}" "${partial}" |
    sha256sum --check --status; then
    local bad_partial="${partial}.bad.$(date '+%Y%m%d%H%M%S')"
    mv -- "${partial}" "${bad_partial}"
    die "Checksum failed for ${relative_path}. Bad download saved as ${bad_partial}."
  fi

  mv -- "${partial}" "${destination}"
  good "Downloaded and verified: ${relative_path}"
}

sed_value() {
  local value=$1
  value="${value//\\/\\\\}"
  value="${value//&/\\&}"
  value="${value//|/\\|}"
  printf '%s' "${value}"
}

install_units() {
  local repo_value data_value comfy_value cuda_value ui_python_value
  repo_value="$(sed_value "${REPO_DIR}")"
  data_value="$(sed_value "${DATA_ROOT%/}")"
  comfy_value="$(sed_value "${COMFY_DIR}")"
  cuda_value="$(sed_value "${CUDA_CACHE}")"
  ui_python_value="$(sed_value "${UI_DIR}/.venv/bin/python")"

  local backend_temp ui_temp
  backend_temp="$(mktemp /run/sulphur-comfyui.XXXXXX)"
  ui_temp="$(mktemp /run/sulphur-ui.XXXXXX)"

  sed \
    -e "s|@DATA_ROOT@|${data_value}|g" \
    -e "s|@COMFY_DIR@|${comfy_value}|g" \
    -e "s|@CUDA_CACHE@|${cuda_value}|g" \
    "${REPO_DIR}/systemd/sulphur-comfyui.service.in" > "${backend_temp}"
  sed \
    -e "s|@PROJECT_DIR@|${repo_value}|g" \
    -e "s|@UI_PYTHON@|${ui_python_value}|g" \
    "${REPO_DIR}/systemd/sulphur-ui.service.in" > "${ui_temp}"

  install -m 0644 "${backend_temp}" /etc/systemd/system/sulphur-comfyui.service
  install -m 0644 "${ui_temp}" /etc/systemd/system/sulphur-ui.service
  rm -- "${backend_temp}" "${ui_temp}"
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
  die "${label} did not become ready at ${url}. Check: journalctl -u sulphur-comfyui -n 100"
}

install_everything() {
  [[ ${EUID} -eq 0 ]] \
    || die "The full install needs root. Run: sudo ./install.sh"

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
    "${DATA_ROOT%/}/models" \
    "${DATA_ROOT%/}/workspace" \
    "${CACHE_DIR}/huggingface" \
    "${CACHE_DIR}/pip" \
    "${CACHE_DIR}/torch" \
    "${CUDA_CACHE}"

  say "Installing ComfyUI at the tested revision"
  if [[ -e "${COMFY_DIR}" && ! -d "${COMFY_DIR}/.git" ]]; then
    die "${COMFY_DIR} exists but is not a ComfyUI Git checkout. Move it aside first."
  fi
  if [[ ! -d "${COMFY_DIR}/.git" ]]; then
    git clone \
      --filter=blob:none \
      --no-checkout \
      https://github.com/comfyanonymous/ComfyUI.git \
      "${COMFY_DIR}"
  fi
  if ! git -C "${COMFY_DIR}" diff --quiet ||
    ! git -C "${COMFY_DIR}" diff --cached --quiet; then
    die "ComfyUI has tracked local changes. Preserve or revert them, then run again."
  fi
  git -C "${COMFY_DIR}" fetch --depth 1 origin "${COMFY_COMMIT}"
  git -C "${COMFY_DIR}" checkout --detach "${COMFY_COMMIT}"
  good "ComfyUI revision ${COMFY_COMMIT}"

  say "Installing Python and CUDA packages"
  if [[ ! -x "${COMFY_DIR}/.venv/bin/python" ]]; then
    python3 -m venv "${COMFY_DIR}/.venv"
  fi
  "${COMFY_DIR}/.venv/bin/python" -m pip install --upgrade pip setuptools wheel
  "${COMFY_DIR}/.venv/bin/python" -m pip install \
    "torch==${TORCH_VERSION}" \
    "torchvision==${TORCHVISION_VERSION}" \
    "torchaudio==${TORCHAUDIO_VERSION}"
  "${COMFY_DIR}/.venv/bin/python" -m pip install \
    -r "${COMFY_DIR}/requirements.txt"

  say "Installing the simple UI runtime"
  if [[ ! -x "${UI_DIR}/.venv/bin/python" ]]; then
    python3 -m venv "${UI_DIR}/.venv"
  fi
  "${UI_DIR}/.venv/bin/python" -m pip install --upgrade pip setuptools wheel
  "${UI_DIR}/.venv/bin/python" -m pip install "aiohttp==3.14.3"

  say "Testing CUDA with PyTorch"
  "${COMFY_DIR}/.venv/bin/python" - <<'PY'
import torch

if not torch.cuda.is_available():
    raise SystemExit("PyTorch cannot access CUDA. Check the NVIDIA driver and reboot.")
tensor = torch.ones((32, 32), device="cuda")
print(
    f"PyTorch {torch.__version__}; CUDA {torch.version.cuda}; "
    f"GPU {torch.cuda.get_device_name(0)}; "
    f"capability {torch.cuda.get_device_capability(0)}; "
    f"test sum {tensor.sum().item()}"
)
PY
  good "CUDA works"

  say "Downloading the Sulphur-2 model set"
  download_model \
    "sulphur_dev_fp8mixed.safetensors" \
    "https://huggingface.co/SulphurAI/Sulphur-2-base/resolve/main/sulphur_dev_fp8mixed.safetensors"
  download_model \
    "loras/ltx_2.3_22b_distilled_1.1_lora_dynamic_fro09_avg_rank_111_bf16.safetensors" \
    "https://huggingface.co/Comfy-Org/ltx-2.3/resolve/main/split_files/loras/ltx_2.3_22b_distilled_1.1_lora_dynamic_fro09_avg_rank_111_bf16.safetensors"
  download_model \
    "loras/gemma-3-12b-it-abliterated_lora_rank64_bf16.safetensors" \
    "https://huggingface.co/Comfy-Org/ltx-2/resolve/main/split_files/loras/gemma-3-12b-it-abliterated_lora_rank64_bf16.safetensors"
  download_model \
    "text_encoders/gemma_3_12B_it_fp4_mixed.safetensors" \
    "https://huggingface.co/Comfy-Org/ltx-2/resolve/main/split_files/text_encoders/gemma_3_12B_it_fp4_mixed.safetensors"
  download_model \
    "latent_upscale_models/ltx-2.3-spatial-upscaler-x2-1.1.safetensors" \
    "https://huggingface.co/Lightricks/LTX-2.3/resolve/main/ltx-2.3-spatial-upscaler-x2-1.1.safetensors"

  say "Connecting models and workflows to ComfyUI"
  install -d -m 0755 \
    "${COMFY_DIR}/models/checkpoints" \
    "${COMFY_DIR}/models/loras" \
    "${COMFY_DIR}/models/text_encoders" \
    "${COMFY_DIR}/models/latent_upscale_models" \
    "${COMFY_DIR}/user/default/workflows"

  ln -sfn \
    "${MODEL_DIR}/sulphur_dev_fp8mixed.safetensors" \
    "${COMFY_DIR}/models/checkpoints/sulphur_dev_fp8mixed.safetensors"
  ln -sfn \
    "${MODEL_DIR}/loras/ltx_2.3_22b_distilled_1.1_lora_dynamic_fro09_avg_rank_111_bf16.safetensors" \
    "${COMFY_DIR}/models/loras/ltx_2.3_22b_distilled_1.1_lora_dynamic_fro09_avg_rank_111_bf16.safetensors"
  ln -sfn \
    "${MODEL_DIR}/loras/gemma-3-12b-it-abliterated_lora_rank64_bf16.safetensors" \
    "${COMFY_DIR}/models/loras/gemma-3-12b-it-abliterated_lora_rank64_bf16.safetensors"
  ln -sfn \
    "${MODEL_DIR}/text_encoders/gemma_3_12B_it_fp4_mixed.safetensors" \
    "${COMFY_DIR}/models/text_encoders/gemma_3_12B_it_fp4_mixed.safetensors"
  ln -sfn \
    "${MODEL_DIR}/latent_upscale_models/ltx-2.3-spatial-upscaler-x2-1.1.safetensors" \
    "${COMFY_DIR}/models/latent_upscale_models/ltx-2.3-spatial-upscaler-x2-1.1.safetensors"
  ln -sfn \
    "${REPO_DIR}/workflows/sulphur-2-t2v-16gb.json" \
    "${COMFY_DIR}/user/default/workflows/Sulphur-2 T2V (16GB test).json"

  say "Installing services"
  install_units
  install -m 0755 "${REPO_DIR}/sulphurctl" /usr/local/bin/sulphurctl
  systemctl daemon-reload
  systemctl enable --now sulphur-comfyui.service
  systemctl enable --now sulphur-ui.service

  say "Waiting for the web interfaces"
  wait_for_url "http://127.0.0.1:8188/system_stats" "ComfyUI backend"
  wait_for_url "http://127.0.0.1:8088/api/health" "Simple UI"

  if ! curl --fail --silent \
    "http://127.0.0.1:8188/object_info/CheckpointLoaderSimple" |
    grep --fixed-strings --quiet "sulphur_dev_fp8mixed.safetensors"; then
    die "ComfyUI started, but the Sulphur checkpoint is not visible."
  fi
  good "Sulphur model is visible to ComfyUI"

  local lan_ip
  lan_ip="$(hostname -I | awk '{print $1}')"
  printf '\n\033[1;32mSulphur v%s is installed.\033[0m\n' "${VERSION}"
  printf 'Simple UI:       http://%s:8088\n' "${lan_ip}"
  printf 'Advanced editor: http://%s:8188\n' "${lan_ip}"
  printf '\nNext: open the Simple UI, paste the README test prompt, choose Draft, and click Generate video.\n'
  printf 'The first cold render can take 10–15 minutes on a 16 GB GPU.\n'
}

case "${1:-}" in
  --help|-h)
    usage
    ;;
  --check)
    check_repo
    check_machine
    printf '\nNo changes were made. This machine is ready for sudo ./install.sh\n'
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
