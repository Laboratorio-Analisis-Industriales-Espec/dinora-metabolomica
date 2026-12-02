"""Lanzador del pipeline R desde la UI (Tkinter).

Resuelve la ruta a Rscript segun el SO y ejecuta los dos scripts del pipeline,
transmitiendo la salida linea a linea a una cola (thread-safe).
"""
import os
import shutil
import subprocess
import sys
from pathlib import Path

PROJECT_ROOT = Path(__file__).resolve().parent.parent


def find_rscript():
    """Devuelve la ruta a Rscript (env local en Linux, PATH/sistema en Windows)."""
    override = os.environ.get("RSCRIPT_BIN")
    if override and Path(override).exists():
        return override

    # Entorno micromamba local (Linux/macOS) -- no contamina el OS
    local = PROJECT_ROOT / ".envs" / "dinora" / "bin" / "Rscript"
    if local.exists():
        return str(local)

    # Windows / PATH
    found = shutil.which("Rscript") or shutil.which("Rscript.exe")
    if found:
        return found

    # Ubicaciones tipicas de R en Windows
    for base in (os.environ.get("ProgramFiles"),
                 os.environ.get("ProgramFiles(x86)"),
                 os.environ.get("LOCALAPPDATA")):
        if not base:
            continue
        for root, dirs, files in os.walk(base):
            if "Rscript.exe" in files:
                return str(Path(root) / "Rscript.exe")
            # limitar profundidad
            if root.count(os.sep) - base.count(os.sep) > 4:
                dirs[:] = []

    return "Rscript"


def run_pipeline(config_path, log_queue, done_event):
    """Ejecuta 01_preprocess.R y 02_annotate.R, enviando salida a log_queue."""
    rscript = find_rscript()
    log_queue.put(f">> Rscript: {rscript}\n")
    for script in ("R/01_preprocess.R", "R/02_annotate.R"):
        log_queue.put(f"\n>> {script}\n")
        try:
            proc = subprocess.Popen(
                [rscript, script, str(config_path)],
                stdout=subprocess.PIPE,
                stderr=subprocess.STDOUT,
                text=True,
                bufsize=1,
                cwd=str(PROJECT_ROOT),
            )
        except FileNotFoundError:
            log_queue.put(f"ERROR: no se encontro Rscript en '{rscript}'.\n")
            done_event.set()
            return False
        for line in proc.stdout:
            log_queue.put(line)
        proc.wait()
        if proc.returncode != 0:
            log_queue.put(f"\nERROR en {script} (codigo {proc.returncode}).\n")
            done_event.set()
            return False
    log_queue.put("\n>> Pipeline completado. Resultados en results/\n")
    done_event.set()
    return True
