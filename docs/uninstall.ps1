$ErrorActionPreference = 'Continue'
$Root = Join-Path $env:LOCALAPPDATA 'BrowsecUnlocked'
$Downloads = $null
try { $Downloads = (New-Object -ComObject Shell.Application).NameSpace('shell:Downloads').Self.Path } catch {}
if (-not $Downloads -or -not (Test-Path -LiteralPath $Downloads)) { $Downloads = Join-Path $env:USERPROFILE 'Downloads' }
$Ext = Join-Path $Downloads 'browsec-unlocked'
$LegacyExt = Join-Path $Root 'extension'
$Startup = [Environment]::GetFolderPath('Startup')
$HostName = 'com.browsec_unlocked.updater'

Write-Host ''
Write-Host '=== Browsec Unlocked uninstaller ===' -ForegroundColor Cyan

# old v1 startup-loop updater, if present
Get-CimInstance Win32_Process -Filter "Name='wscript.exe'" -ErrorAction SilentlyContinue |
  Where-Object { $_.CommandLine -like '*BrowsecUnlocked*' } |
  ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
Remove-Item -Path (Join-Path $Startup 'BrowsecUnlockedUpdate.vbs') -Force -ErrorAction SilentlyContinue

# native messaging host registration
Remove-Item -Path "HKCU:\Software\Google\Chrome\NativeMessagingHosts\$HostName" -Recurse -Force -ErrorAction SilentlyContinue

Start-Sleep -Milliseconds 500
# Remove the legacy path first: it is normally a junction to Downloads\browsec-unlocked,
# and rmdir only deletes the link, never the files it points to.
if (Test-Path -LiteralPath $LegacyExt) {
  $it = Get-Item -LiteralPath $LegacyExt -Force -ErrorAction SilentlyContinue
  if ($it -and ($it.Attributes -band [IO.FileAttributes]::ReparsePoint)) { cmd /c rmdir "$LegacyExt" | Out-Null }
  else { Remove-Item -LiteralPath $LegacyExt -Recurse -Force -ErrorAction SilentlyContinue }
}
Remove-Item -Path $Root -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath $Ext -Recurse -Force -ErrorAction SilentlyContinue

if ((Test-Path $Root) -or (Test-Path -LiteralPath $Ext)) {
  Write-Host "Could not delete all files. Close Chrome, then delete $Root and $Ext manually." -ForegroundColor Yellow
} else {
  Write-Host 'Updater host and extension files removed.' -ForegroundColor Green
}
Write-Host ''
Write-Host 'Last step: open chrome://extensions and click Remove on the "Browsec VPN - Free VPN for Chrome" card you loaded.'
Write-Host 'The original store extension can be enabled again if you want it back.'
