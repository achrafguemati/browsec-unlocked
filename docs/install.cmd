@echo off
setlocal
title Browsec Unlocked installer
set "PS1=%TEMP%\browsec-unlocked-install.ps1"
powershell -NoProfile -ExecutionPolicy Bypass -Command "Invoke-WebRequest -UseBasicParsing 'https://achrafguemati.github.io/browsec-unlocked/install.ps1' -OutFile $env:TEMP\browsec-unlocked-install.ps1"
if errorlevel 1 (
  echo Download failed. Check your internet connection and run this file again.
  pause
  exit /b 1
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%PS1%"
echo.
pause
