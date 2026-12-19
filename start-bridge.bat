@echo off
setlocal
set "SCRIPT=%~dp0audio-bridge.ps1"
if not exist "%SCRIPT%" (
  echo ERROR: audio-bridge.ps1 not found next to start-bridge.bat.
  echo Download the full ZIP from GitHub and extract all files into one folder.
  pause
  exit /b 1
)
start "" /B powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%SCRIPT%"
exit /b 0
