@echo off
REM Lanza la interfaz grafica (Tkinter). No requiere navegador ni servidor.
cd /d "%~dp0\.."

if exist ".envs\dinora\Scripts\python.exe" (
    set "PYTHON=.envs\dinora\Scripts\python.exe"
) else (
    set "PYTHON=py"
)

"%PYTHON%" ui\app.py %*
if errorlevel 1 pause
