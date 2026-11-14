@echo off
rem Instala los paquetes de R/Bioconductor en Windows (ver env\setup.ps1).
rem Uso:  env\setup.bat  [-BiocVersion 3.20] [-Force]
setlocal
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0setup.ps1" %*
exit /b %ERRORLEVEL%
