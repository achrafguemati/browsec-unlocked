param([switch]$Once)
# Browsec Unlocked updater.
# Normally Chrome starts this as a native messaging host (via host.cmd) only
# while Chrome is running and the extension asks for an update check. It checks
# GitHub Pages, replaces the unpacked extension files when a newer build exists,
# answers the extension and exits. -Once runs the same update without stdio
# (used by install.ps1 for the first download).
$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$Downloads = $null
try { $Downloads = (New-Object -ComObject Shell.Application).NameSpace('shell:Downloads').Self.Path } catch {}
if (-not $Downloads -or -not (Test-Path -LiteralPath $Downloads)) { $Downloads = Join-Path $env:USERPROFILE 'Downloads' }
$Ext = Join-Path $Downloads 'browsec-unlocked'
$Log = Join-Path $Root 'update.log'
$Base = 'https://achrafguemati.github.io/browsec-unlocked'

function Write-Log([string]$msg) {
  try {
    if ((Test-Path $Log) -and ((Get-Item $Log).Length -gt 200KB)) { Move-Item -Force $Log ($Log + '.old') }
    Add-Content -Path $Log -Value ("{0} {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $msg)
  } catch {}
}

function Invoke-Update {
  $result = @{ ok = $false; updated = $false }
  try {
    $stamp = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
    $info = Invoke-RestMethod -Uri "$Base/latest/version.json?t=$stamp" -TimeoutSec 25 -Headers @{ 'Cache-Control' = 'no-cache' }
    $target = [string]$info.version
    if (-not $target) { throw 'version feed has no version' }
    $result.version = $target

    $biPath = Join-Path $Ext 'build-info.json'
    $manifestPath = Join-Path $Ext 'manifest.json'
    $current = $null
    $manifestVer = $null
    if (Test-Path $biPath) { try { $current = [string](Get-Content -Raw $biPath | ConvertFrom-Json).version } catch {} }
    if (Test-Path $manifestPath) { try { $manifestVer = [string](Get-Content -Raw $manifestPath | ConvertFrom-Json).version } catch {} }
    if ($current -eq $target -and $manifestVer -eq $target) {
      $result.ok = $true
      return $result
    }

    Write-Log "updating $manifestVer / $current -> $target"
    $tmp = Join-Path $Root ("tmp-" + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $tmp -Force | Out-Null
    try {
      $zip = Join-Path $tmp 'extension.zip'
      Invoke-WebRequest -Uri "$Base/latest/extension.zip?t=$stamp" -OutFile $zip -TimeoutSec 180 -UseBasicParsing
      $new = Join-Path $tmp 'new'
      Expand-Archive -Path $zip -DestinationPath $new -Force
      $newManifest = Join-Path $new 'manifest.json'
      if (-not (Test-Path $newManifest)) { throw 'downloaded zip has no manifest.json' }
      $newVersion = [string](Get-Content -Raw $newManifest | ConvertFrom-Json).version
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
      Copy-Item -Path $newManifest -Destination $manifestPath -Force
      $bi = Join-Path $new 'build-info.json'
      if (Test-Path $bi) { Copy-Item -Path $bi -Destination $biPath -Force }
      else { (@{ version = $target } | ConvertTo-Json) | Set-Content -Path $biPath -Encoding ascii }
      $result.ok = $true
      $result.updated = $true
      Write-Log "updated to $target"
    } finally {
      Remove-Item -Path $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
  } catch {
    $result.error = $_.Exception.Message
    Write-Log ("ERROR " + $_.Exception.Message)
  }
  return $result
}

if ($Once) {
  $r = Invoke-Update
  if ($r.ok) {
    if ($r.updated) { Write-Output ("extension updated to " + $r.version) }
    else { Write-Output ("extension up to date at " + $r.version) }
    exit 0
  }
  Write-Output ("update failed: " + $r.error)
  exit 1
}

# --- native messaging mode: 4-byte little-endian length + UTF-8 JSON frames ---
try {
  $in = [Console]::OpenStandardInput()
  $out = [Console]::OpenStandardOutput()
  $lenBuf = New-Object byte[] 4
  $read = 0
  while ($read -lt 4) {
    $n = $in.Read($lenBuf, $read, 4 - $read)
    if ($n -le 0) { exit 0 }
    $read += $n
  }
  $len = [BitConverter]::ToInt32($lenBuf, 0)
  if ($len -gt 0 -and $len -le 1048576) {
    $body = New-Object byte[] $len
    $read = 0
    while ($read -lt $len) {
      $n = $in.Read($body, $read, $len - $read)
      if ($n -le 0) { break }
      $read += $n
    }
  }
  $result = Invoke-Update
  $json = $result | ConvertTo-Json -Compress -Depth 6
  $bytes = [Text.Encoding]::UTF8.GetBytes($json)
  $out.Write([BitConverter]::GetBytes([int]$bytes.Length), 0, 4)
  $out.Write($bytes, 0, $bytes.Length)
  $out.Flush()
} catch {}
exit 0
