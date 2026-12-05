@echo off
rem Removes ZonerControl shortcuts and its install folder.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0uninstall.ps1" %*
echo.
pause
