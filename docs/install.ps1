$ErrorActionPreference = 'Stop'
$Base = 'https://achrafguemati.github.io/browsec-unlocked'
$Root = Join-Path $env:LOCALAPPDATA 'BrowsecUnlocked'
$Ext = Join-Path $Root 'extension'
$HostDir = Join-Path $Root 'native-host'
$ExtId = 'bbadnamgcgbjicdjellelnjolbfjaijd'
$HostName = 'com.browsec_unlocked.updater'
$Startup = [Environment]::GetFolderPath('Startup')

Write-Host ''
Write-Host '=== Browsec Unlocked installer ===' -ForegroundColor Cyan
New-Item -ItemType Directory -Path $Root -Force | Out-Null
New-Item -ItemType Directory -Path $HostDir -Force | Out-Null

# clean up the old v1 startup-loop updater if it exists
Get-CimInstance Win32_Process -Filter "Name='wscript.exe'" -ErrorAction SilentlyContinue |
  Where-Object { $_.CommandLine -like '*BrowsecUnlocked*' } |
  ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
Remove-Item -Path (Join-Path $Startup 'BrowsecUnlockedUpdate.vbs') -Force -ErrorAction SilentlyContinue
Remove-Item -Path (Join-Path $Root 'update.ps1'), (Join-Path $Root 'update-loop.vbs') -Force -ErrorAction SilentlyContinue

Write-Host 'Downloading updater host...'
Invoke-WebRequest -Uri "$Base/installer/update-host.ps1" -OutFile (Join-Path $HostDir 'update-host.ps1') -UseBasicParsing
Invoke-WebRequest -Uri "$Base/installer/host.cmd" -OutFile (Join-Path $HostDir 'host.cmd') -UseBasicParsing

$hostManifestPath = Join-Path $HostDir 'host-manifest.json'
$hostManifest = [ordered]@{
  name = $HostName
  description = 'Browsec Unlocked local updater'
  path = (Join-Path $HostDir 'host.cmd')
  type = 'stdio'
  allowed_origins = @("chrome-extension://$ExtId/")
}
$manifestJson = $hostManifest | ConvertTo-Json -Depth 5
[IO.File]::WriteAllText($hostManifestPath, $manifestJson, (New-Object System.Text.UTF8Encoding($false)))

# register the native messaging host for the current user (no admin needed)
$regPath = "HKCU:\Software\Google\Chrome\NativeMessagingHosts\$HostName"
New-Item -Path $regPath -Force | Out-Null
Set-ItemProperty -Path $regPath -Name '(default)' -Value $hostManifestPath

Write-Host 'Downloading the latest extension build...'
& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $HostDir 'update-host.ps1') -Once
if ($LASTEXITCODE -ne 0 -or -not (Test-Path (Join-Path $Ext 'manifest.json'))) {
  throw 'Extension download failed. Check your internet connection and run install again.'
}
$ver = (Get-Content -Raw (Join-Path $Ext 'manifest.json') | ConvertFrom-Json).version
Write-Host "Extension build $ver downloaded."

# This installer never edits your Chrome profile. It only downloads the build,
# registers the local updater helper and opens the folder. The one-time
# "Load unpacked" click is done by Chrome itself. (Automatic loading was removed:
# the only way to automate it was to launch Chrome off its default profile path,
# which makes Chrome treat its protected settings and cookies as unreadable and
# wipe them.)
try { Start-Process -FilePath 'explorer.exe' -ArgumentList "`"$Ext`"" } catch {}

Write-Host ''
Write-Host 'Installed.' -ForegroundColor Green
Write-Host ''
Write-Host 'One-time finish in Chrome (the installer does not touch your profile):'
Write-Host '  1. Open chrome://extensions in a new Chrome tab.'
Write-Host '  2. Turn on Developer mode (top right).'
Write-Host '  3. Disable the old Browsec extension (only one VPN can control Chrome).'
Write-Host '  4. Click "Load unpacked" and pick the folder Explorer just opened:'
Write-Host "     $Ext"
Write-Host '  5. Pin "Browsec VPN - Free VPN for Chrome" (the new card). Done.'
Write-Host ''
Write-Host 'Updates: the extension itself asks the local updater for a new build when Chrome'
Write-Host 'starts, while Chrome is open, and when you open the extension. Nothing runs when'
Write-Host 'Chrome is closed, and the extension no longer requests background-app mode.'
Write-Host ''
Write-Host 'Optional: if Chrome still starts at Windows login, open chrome://settings/system and'
Write-Host 'turn off "Continue running background apps when Google Chrome is closed".'
