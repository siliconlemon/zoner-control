@echo off
rem Installs ZonerControl. Extra options are passed on, e.g. install.bat -Desktop
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0installer\install.ps1" %*
echo.
pause
