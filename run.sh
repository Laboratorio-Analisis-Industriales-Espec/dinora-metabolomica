#!/usr/bin/env bash
# Ejecuta el pipeline completo (Linux/macOS). En Windows: run.bat / run.ps1.
#   ./run.sh                     usa config/config.yml
#   ./run.sh config/otro.yml     usa otra configuración
#   MAMBA_BIN=/ruta/micromamba ./run.sh   si micromamba no está en el PATH
#   RSCRIPT_BIN=/ruta/Rscript ./run.sh    para forzar el R del sistema
set -euo pipefail
cd "$(dirname "$0")"

CONFIG="${1:-config/config.yml}"
ENV_NAME="${DINORA_ENV:-dinora}"

MAMBA_ROOT_PREFIX="${MAMBA_ROOT_PREFIX:-$HOME/.local/share/micromamba}"
export MAMBA_ROOT_PREFIX

## 1) micromamba + entorno 'dinora' (instalado por env/setup.sh)
MAMBA_BIN="${MAMBA_BIN:-}"
if [ -z "$MAMBA_BIN" ]; then
    for cand in "$HOME/bin/micromamba" "$(command -v micromamba 2>/dev/null || true)" \
                "/tmp/opencode/bin/micromamba"; do
        [ -n "$cand" ] && [ -x "$cand" ] && { MAMBA_BIN="$cand"; break; }
    done
fi

## 2) Si no hay conda, se usa el R del sistema (misma vía que en Windows:
##    Rscript env/install_packages.R una sola vez).
if [ -n "${RSCRIPT_BIN:-}" ]; then
    run() { "$RSCRIPT_BIN" "$@"; }
elif [ -n "$MAMBA_BIN" ]; then
    run() { "$MAMBA_BIN" run -n "$ENV_NAME" Rscript "$@"; }
elif command -v Rscript >/dev/null 2>&1; then
    echo ">> micromamba no encontrado; uso el Rscript del sistema."
    run() { Rscript "$@"; }
else
    echo "No encuentro micromamba ni Rscript." >&2
    echo "  Linux/macOS: bash env/setup.sh        (o Rscript env/install_packages.R)" >&2
    echo "  Windows:     env\\setup.bat  y luego  run.bat" >&2
    exit 1
fi

echo ">> Config: $CONFIG"
echo ">> 1/2 Preprocesamiento"
run R/01_preprocess.R "$CONFIG"

echo ">> 2/2 Anotación"
run R/02_annotate.R "$CONFIG"

echo ">> Hecho. Resultados en results/"
