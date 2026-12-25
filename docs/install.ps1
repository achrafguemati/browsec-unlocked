$ErrorActionPreference = 'Stop'
$Base = 'https://achrafguemati.github.io/browsec-unlocked'
$Root = Join-Path $env:LOCALAPPDATA 'BrowsecUnlocked'
$Ext = Join-Path $Root 'extension'
$Startup = [Environment]::GetFolderPath('Startup')

Write-Host ''
Write-Host '=== Browsec Unlocked installer ===' -ForegroundColor Cyan
New-Item -ItemType Directory -Path $Root -Force | Out-Null

Write-Host 'Downloading updater...'
Invoke-WebRequest -Uri "$Base/installer/update.ps1" -OutFile (Join-Path $Root 'update.ps1') -UseBasicParsing
Invoke-WebRequest -Uri "$Base/installer/update-loop.vbs" -OutFile (Join-Path $Root 'update-loop.vbs') -UseBasicParsing

# stop any previous hidden updater loop
Get-CimInstance Win32_Process -Filter "Name='wscript.exe'" -ErrorAction SilentlyContinue |
  Where-Object { $_.CommandLine -like '*BrowsecUnlocked*' } |
  ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }

Write-Host 'Downloading the latest extension build...'
& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Root 'update.ps1')
if (-not (Test-Path (Join-Path $Ext 'manifest.json'))) {
  throw 'Extension download failed. Check your internet connection and run install again.'
}
$ver = (Get-Content -Raw (Join-Path $Ext 'manifest.json') | ConvertFrom-Json).version
Write-Host "Extension build $ver downloaded."

# Startup launcher: starts the hidden updater loop at every sign-in
$startupVbs = @'
Set sh = CreateObject("WScript.Shell")
sh.Run "wscript.exe """ & sh.ExpandEnvironmentStrings("%LOCALAPPDATA%") & "\BrowsecUnlocked\update-loop.vbs""", 0, False
'@
Set-Content -Path (Join-Path $Startup 'BrowsecUnlockedUpdate.vbs') -Value $startupVbs -Encoding ascii
Start-Process -FilePath 'wscript.exe' -ArgumentList "`"$Root\update-loop.vbs`""

# Open chrome://extensions and the extension folder so the one-time step is easy
try { Start-Process -FilePath 'chrome.exe' -ArgumentList 'chrome://extensions/' } catch {}
try { Start-Process -FilePath 'explorer.exe' -ArgumentList "`"$Ext`"" } catch {}

Write-Host ''
Write-Host 'Installed.' -ForegroundColor Green
Write-Host ''
Write-Host 'One-time finish in Chrome:'
Write-Host '  1. In the chrome://extensions tab that just opened, turn on Developer mode (top right).'
Write-Host '  2. Disable or remove the old Browsec extension (only one VPN can control Chrome).'
Write-Host '  3. Click "Load unpacked" and pick the folder Explorer just opened:'
Write-Host "     $Ext"
Write-Host '  4. Pin "Browsec VPN - Free VPN for Chrome" (the new card). Done.'
Write-Host ''
Write-Host 'After this, updates download and apply by themselves (checked every 10 minutes).'
Write-Host 'Do not edit or move the extension folder - the updater manages it.'
