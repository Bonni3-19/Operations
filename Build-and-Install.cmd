@echo off
rem Builds EGI MFG Server from this folder and upgrades the installed server.
rem Log: build.log in this folder.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tools\build-and-install.ps1"
echo.
pause
