@echo off
rem Removes ZonerControl shortcuts and its install folder.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1" -Uninstall %*
echo.
pause
