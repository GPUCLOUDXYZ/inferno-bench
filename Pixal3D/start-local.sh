#!/usr/bin/env bash
set -euo pipefail

PIXAL3D_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PID_FILE="$PIXAL3D_DIR/.pixal3d-server.pid"
LOG_DIR="$PIXAL3D_DIR/logs"
LOG_FILE="$LOG_DIR/pixal3d-server.log"
MODEL_SNAPSHOT="$PIXAL3D_DIR/.cache/huggingface/hub/models--TencentARC--Pixal3D/snapshots/0b31f9160aa400719af409098bff7936a932f726"

cd "$PIXAL3D_DIR"
mkdir -p "$LOG_DIR"

if [[ -f "$PID_FILE" ]]; then
    EXISTING_PID="$(<"$PID_FILE")"
    if kill -0 "$EXISTING_PID" 2>/dev/null; then
        echo "Pixal3D is already running (PID $EXISTING_PID)."
        echo "Open http://localhost:7860"
        exit 0
    fi
    rm -f "$PID_FILE"
fi

if [[ ! -x "$PIXAL3D_DIR/.venv/bin/python" ]]; then
    echo "Missing Pixal3D virtual environment: $PIXAL3D_DIR/.venv" >&2
    exit 1
fi

if [[ ! -f "$MODEL_SNAPSHOT/pipeline.json" ]]; then
    echo "Missing cached Pixal3D checkpoint: $MODEL_SNAPSHOT" >&2
    exit 1
fi

export HF_HOME="$PIXAL3D_DIR/.cache/huggingface"
export TORCH_HOME="$PIXAL3D_DIR/.cache/torch"
export HF_HUB_OFFLINE="${HF_HUB_OFFLINE:-1}"
export ATTN_BACKEND=sdpa
export LOW_VRAM=1
export PIXAL3D_MODEL_PATH="$MODEL_SNAPSHOT"
export PIXAL3D_REMBG_MODEL="${PIXAL3D_REMBG_MODEL:-ZhengPeng7/BiRefNet}"
export PYTORCH_CUDA_ALLOC_CONF=expandable_segments:True
export CUDA_HOME=/usr/local/cuda-13.1
export PATH="$CUDA_HOME/bin:$PATH"
export LD_LIBRARY_PATH="$CUDA_HOME/lib64${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

nohup "$PIXAL3D_DIR/.venv/bin/python" -u local_app.py \
    --host 0.0.0.0 \
    --port 7860 \
    "$@" >"$LOG_FILE" 2>&1 &
SERVER_PID=$!
echo "$SERVER_PID" >"$PID_FILE"

sleep 3
if ! kill -0 "$SERVER_PID" 2>/dev/null; then
    rm -f "$PID_FILE"
    echo "Pixal3D failed to start. See $LOG_FILE" >&2
    tail -n 40 "$LOG_FILE" >&2
    exit 1
fi

echo "Pixal3D started (PID $SERVER_PID)."
echo "Open http://localhost:7860"
echo "Log: $LOG_FILE"
