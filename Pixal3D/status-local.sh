#!/usr/bin/env bash
set -euo pipefail

PIXAL3D_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PID_FILE="$PIXAL3D_DIR/.pixal3d-server.pid"

if [[ -f "$PID_FILE" ]]; then
    SERVER_PID="$(<"$PID_FILE")"
    if kill -0 "$SERVER_PID" 2>/dev/null; then
        echo "Pixal3D is running (PID $SERVER_PID)."
        if curl --fail --silent --show-error --max-time 3 \
            --output /dev/null http://127.0.0.1:7860/; then
            echo "Web interface: http://localhost:7860"
        else
            echo "The process is alive, but the web interface is not ready yet."
        fi
        exit 0
    fi
fi

echo "Pixal3D is not running."
exit 1
