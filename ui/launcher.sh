#!/usr/bin/env bash
# Lanza la interfaz grafica (Tkinter). No requiere navegador ni servidor.
set -euo pipefail
cd "$(dirname "$0")/.."

PYTHON="${PYTHON:-}"
if [ -z "$PYTHON" ]; then
    if [ -x ".envs/dinora/bin/python" ]; then
        PYTHON=".envs/dinora/bin/python"
    elif command -v python3 >/dev/null 2>&1; then
        PYTHON="python3"
    else
        PYTHON="python"
    fi
fi

exec "$PYTHON" ui/app.py "$@"
