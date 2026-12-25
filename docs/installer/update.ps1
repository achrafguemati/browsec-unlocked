param([string]$Root = (Join-Path $env:LOCALAPPDATA 'BrowsecUnlocked'))
# Browsec Unlocked updater: pulls the latest patched extension build from
# GitHub Pages and replaces the unpacked extension files in place.
# The extension itself notices the new build-info.json and reloads.
$ErrorActionPreference = 'Stop'
$Base = 'https://achrafguemati.github.io/browsec-unlocked'
$Ext = Join-Path $Root 'extension'
$Log = Join-Path $Root 'update.log'

function Write-Log([string]$msg) {
  try {
    if ((Test-Path $Log) -and ((Get-Item $Log).Length -gt 200KB)) {
      Move-Item -Force $Log ($Log + '.old')
    }
    Add-Content -Path $Log -Value ("{0} {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $msg)
  } catch {}
}

try {
  New-Item -ItemType Directory -Path $Root -Force | Out-Null
  $stamp = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
  $info = Invoke-RestMethod -Uri "$Base/latest/version.json?t=$stamp" -TimeoutSec 30 -Headers @{ 'Cache-Control' = 'no-cache' }
  $target = [string]$info.version
  if (-not $target) { throw 'version feed has no version' }

  $current = $null
  $biPath = Join-Path $Ext 'build-info.json'
  if (Test-Path $biPath) { try { $current = [string](Get-Content -Raw $biPath | ConvertFrom-Json).version } catch {} }
  if ($current -eq $target) { Write-Log "up to date ($current)"; exit 0 }

  Write-Log "updating $current -> $target"
  $tmp = Join-Path $Root ("tmp-" + [guid]::NewGuid().ToString('N'))
  New-Item -ItemType Directory -Path $tmp -Force | Out-Null
  try {
    $zip = Join-Path $tmp 'extension.zip'
    Invoke-WebRequest -Uri "$Base/latest/extension.zip?t=$stamp" -OutFile $zip -TimeoutSec 180 -UseBasicParsing
    $new = Join-Path $tmp 'new'
    Expand-Archive -Path $zip -DestinationPath $new -Force
    $manifestPath = Join-Path $new 'manifest.json'
    if (-not (Test-Path $manifestPath)) { throw 'downloaded zip has no manifest.json' }
    $newVersion = [string](Get-Content -Raw $manifestPath | ConvertFrom-Json).version
    if ($newVersion -ne $target) { throw "zip version $newVersion does not match feed version $target" }

    New-Item -ItemType Directory -Path $Ext -Force | Out-Null
    $newLen = (Resolve-Path $new).Path.Length
    Get-ChildItem -Path $new -Recurse -File | ForEach-Object {
      $rel = $_.FullName.Substring($newLen).TrimStart('\')
      if ($rel -eq 'manifest.json' -or $rel -eq 'build-info.json') { return }
      $dest = Join-Path $Ext $rel
      $dir = Split-Path -Parent $dest
      if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
      Copy-Item -Path $_.FullName -Destination $dest -Force
    }
    Copy-Item -Path $manifestPath -Destination (Join-Path $Ext 'manifest.json') -Force
    $bi = Join-Path $new 'build-info.json'
    if (Test-Path $bi) { Copy-Item -Path $bi -Destination $biPath -Force }
    else { (@{ version = $target } | ConvertTo-Json) | Set-Content -Path $biPath -Encoding ascii }
    Write-Log "updated to $target"
  } finally {
    Remove-Item -Path $tmp -Recurse -Force -ErrorAction SilentlyContinue
  }
} catch {
  Write-Log ("ERROR " + $_.Exception.Message)
  exit 1
}
