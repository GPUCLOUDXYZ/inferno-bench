#!/usr/bin/env bash
set -euo pipefail

PIXAL3D_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PID_FILE="$PIXAL3D_DIR/.pixal3d-server.pid"

if [[ ! -f "$PID_FILE" ]]; then
    echo "Pixal3D is not running."
    exit 0
fi

SERVER_PID="$(<"$PID_FILE")"
if ! kill -0 "$SERVER_PID" 2>/dev/null; then
    rm -f "$PID_FILE"
    echo "Removed a stale Pixal3D PID file."
    exit 0
fi

kill "$SERVER_PID"
for _ in {1..20}; do
    if ! kill -0 "$SERVER_PID" 2>/dev/null; then
        rm -f "$PID_FILE"
        echo "Pixal3D stopped."
        exit 0
    fi
    sleep 0.5
done

echo "Pixal3D is still shutting down (PID $SERVER_PID)." >&2
exit 1
