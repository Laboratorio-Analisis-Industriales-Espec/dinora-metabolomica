@echo off
rem Ejecuta run.ps1 sin pelearse con la política de ejecución de PowerShell.
rem Uso:  run.bat  [config\otro.yml]
setlocal
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0run.ps1" %*
exit /b %ERRORLEVEL%
