#!/usr/bin/env bash
# Crea el entorno de R con xcms + ecosistema RforMassSpectrometry.
# No requiere root: todo se instala en el home del usuario.
#
# Solo Linux/macOS. En Windows NO se puede usar este entorno (bioconda no
# publica xcms ni mzR para win-64): allí se usa env\setup.ps1 con el R nativo.
#
#   bash env/setup.sh
#
# Después de esto:
#   eval "$(~/bin/micromamba shell hook -s bash)"
#   micromamba activate dinora
#   ./run.sh
set -euo pipefail

case "$(uname -s)" in
    Linux|Darwin) ;;
    *)
        echo "Este script es para Linux/macOS." >&2
        echo "En Windows usa:  env\\setup.bat   (o env\\setup.ps1)" >&2
        exit 1
        ;;
esac

MAMBA_ROOT_PREFIX="${MAMBA_ROOT_PREFIX:-$HOME/.local/share/micromamba}"
MAMBA_BIN="${MAMBA_BIN:-$HOME/bin/micromamba}"
ENV_NAME="${DINORA_ENV:-dinora}"

if [ ! -x "$MAMBA_BIN" ]; then
    echo ">> Descargando micromamba..."
    mkdir -p "$(dirname "$MAMBA_BIN")"
    tmp="$(mktemp -d)"
    trap 'rm -rf "$tmp"' EXIT

    case "$(uname -s)" in
        Linux)  os_tag="linux" ;;
        Darwin) os_tag="osx" ;;
    esac
    case "$(uname -m)" in
        x86_64|amd64)  arch_tag="64" ;;
        arm64|aarch64) [ "$os_tag" = "osx" ] && arch_tag="arm64" || arch_tag="aarch64" ;;
        *) echo "Arquitectura no soportada: $(uname -m)" >&2; exit 1 ;;
    esac

    curl -fsSL "https://micro.mamba.pm/api/micromamba/${os_tag}-${arch_tag}/latest" \
        -o "$tmp/mm.tar.bz2"
    tar -xjf "$tmp/mm.tar.bz2" -C "$tmp" bin/micromamba
    mv "$tmp/bin/micromamba" "$MAMBA_BIN"
fi

export MAMBA_ROOT_PREFIX

if "$MAMBA_BIN" env list | awk '{print $1}' | grep -qx "$ENV_NAME"; then
    echo ">> El entorno '$ENV_NAME' ya existe; no se recrea."
else
    echo ">> Creando entorno '$ENV_NAME' (esto descarga ~2-3 GB)..."
    "$MAMBA_BIN" create -y -n "$ENV_NAME" -f env/environment.yml
fi

echo
echo ">> Listo. Para activarlo:"
echo "   eval \"\$($MAMBA_BIN shell hook -s bash)\""
echo "   micromamba activate $ENV_NAME"
echo
echo ">> Comprobación rápida:"
echo "   micromamba run -n $ENV_NAME Rscript -e 'library(xcms); packageVersion(\"xcms\")'"
