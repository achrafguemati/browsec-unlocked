@echo off
setlocal
title Browsec Unlocked uninstaller
powershell -NoProfile -ExecutionPolicy Bypass -Command "Invoke-WebRequest -UseBasicParsing 'https://achrafguemati.github.io/browsec-unlocked/uninstall.ps1' -OutFile $env:TEMP\browsec-unlocked-uninstall.ps1"
if errorlevel 1 (
  echo Download failed. Check your internet connection and run this file again.
  pause
  exit /b 1
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%TEMP%\browsec-unlocked-uninstall.ps1"
echo.
pause
