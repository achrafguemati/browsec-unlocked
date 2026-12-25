$ErrorActionPreference = 'Continue'
$Root = Join-Path $env:LOCALAPPDATA 'BrowsecUnlocked'
$Startup = [Environment]::GetFolderPath('Startup')

Write-Host ''
Write-Host '=== Browsec Unlocked uninstaller ===' -ForegroundColor Cyan

Get-CimInstance Win32_Process -Filter "Name='wscript.exe'" -ErrorAction SilentlyContinue |
  Where-Object { $_.CommandLine -like '*BrowsecUnlocked*' } |
  ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }

Remove-Item -Path (Join-Path $Startup 'BrowsecUnlockedUpdate.vbs') -Force -ErrorAction SilentlyContinue
Start-Sleep -Milliseconds 500
Remove-Item -Path $Root -Recurse -Force -ErrorAction SilentlyContinue

if (Test-Path $Root) {
  Write-Host "Could not delete $Root - close Chrome, then delete the folder manually." -ForegroundColor Yellow
} else {
  Write-Host 'Updater and files removed.' -ForegroundColor Green
}
Write-Host ''
Write-Host 'Last step: open chrome://extensions and click Remove on the "Browsec VPN - Free VPN for Chrome" card you loaded.'
Write-Host 'The original store extension can be enabled again if you want it back.'
