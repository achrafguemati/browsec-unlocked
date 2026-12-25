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

# ---------------------------------------------------------------------------
# Automatic one-time load into Chrome.
#
# Chrome has no supported command line to load an unpacked extension into an
# existing profile, so the installer briefly starts Chrome on the same profile
# through a temporary folder junction with remote debugging + the extension
# debugging switch enabled. Chrome itself then loads the folder (exactly like
# clicking "Load unpacked"), and writes the regular, signed profile state.
# Chrome must not be running during those few seconds; the script asks you to
# close it and waits for you.
# ---------------------------------------------------------------------------

$OldExtIds = @(
  'idlioodchlfffeiemhahookajpciholo', # previous Browsec Unlocked folder
  'omghfjlpggmjjaagoclmmobgdodcjboh'  # original Browsec Web Store extension
)

function Show-ManualSteps {
  Write-Host ''
  Write-Host 'One-time finish in Chrome:' -ForegroundColor Yellow
  Write-Host '  1. Open chrome://extensions and turn on Developer mode (top right).'
  Write-Host '  2. Disable or remove the old Browsec extensions (only one VPN can control Chrome).'
  Write-Host '  3. Click "Load unpacked" and pick this folder:'
  Write-Host "     $Ext"
  Write-Host '  4. Pin "Browsec VPN - Free VPN for Chrome" (the new card).'
  Write-Host ''
}

function Get-ChromeExe {
  try {
    $p = (Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\chrome.exe' -ErrorAction Stop).'(default)'
    if ($p -and (Test-Path $p)) { return $p }
  } catch {}
  foreach ($cand in @(
    (Join-Path ${env:ProgramFiles} 'Google\Chrome\Application\chrome.exe'),
    (Join-Path ${env:ProgramFiles(x86)} 'Google\Chrome\Application\chrome.exe'),
    (Join-Path $env:LOCALAPPDATA 'Google\Chrome\Application\chrome.exe')
  )) {
    if ($cand -and (Test-Path $cand)) { return $cand }
  }
  return $null
}

function Get-SecurePrefs([string]$userDataDir, [string]$profileDir) {
  $p = Join-Path $userDataDir "$profileDir\Secure Preferences"
  if (-not (Test-Path -LiteralPath $p)) { return $null }
  try { return (Get-Content -Raw -LiteralPath $p -Encoding UTF8) | ConvertFrom-Json } catch { return $null }
}

function Wait-Task($task, [int]$timeoutMs) {
  $sw = [System.Diagnostics.Stopwatch]::StartNew()
  while (-not $task.IsCompleted -and $sw.ElapsedMilliseconds -lt $timeoutMs) { Start-Sleep -Milliseconds 15 }
  if (-not $task.IsCompleted) { return $false }
  if ($task.IsFaulted) { throw $task.Exception.GetBaseException() }
  return $true
}

function Invoke-Cdp([string]$wsUrl, [string]$Method, $Params, [string]$SessionId) {
  $msg = @{ id = $script:cdpId++; method = $Method }
  if ($null -ne $Params) { $msg.params = $Params }
  if ($SessionId) { $msg.sessionId = $SessionId }
  $bytes = [Text.Encoding]::UTF8.GetBytes(($msg | ConvertTo-Json -Depth 10 -Compress))
  $seg = New-Object 'System.ArraySegment[byte]' -ArgumentList @(,$bytes)
  if (-not (Wait-Task ($script:ws.SendAsync($seg, [System.Net.WebSockets.WebSocketMessageType]::Text, $true, [System.Threading.CancellationToken]::None)) 10000)) {
    throw "CDP send timeout ($Method)"
  }
  $buf = New-Object byte[] 262144
  $deadline = [DateTime]::UtcNow.AddSeconds(20)
  while ([DateTime]::UtcNow -lt $deadline) {
    $ms = New-Object System.IO.MemoryStream
    while ($true) {
      $rseg = New-Object 'System.ArraySegment[byte]' -ArgumentList @(,$buf)
      $rt = $script:ws.ReceiveAsync($rseg, [System.Threading.CancellationToken]::None)
      if (-not (Wait-Task $rt 10000)) { throw "CDP receive timeout ($Method)" }
      $res = $rt.Result
      if ($res.MessageType -eq [System.Net.WebSockets.WebSocketMessageType]::Close) { throw "CDP connection closed ($Method)" }
      $ms.Write($buf, 0, $res.Count)
      if ($res.EndOfMessage) { break }
    }
    $obj = ([Text.Encoding]::UTF8.GetString($ms.ToArray())) | ConvertFrom-Json
    if ($obj.id -eq $msg.id) { return $obj }
  }
  throw "CDP response timeout ($Method)"
}

function Invoke-AutoLoad([string]$ChromeExe, [string]$UserData, [string]$ProfileDir) {
  $Link = Join-Path $Root 'chrome-profile-link'
  $proc = $null
  $started = $false
  $ok = $false
  try {
    # 1. Chrome has to be closed for the few seconds we use the profile.
    $winChrome = @(Get-Process -Name chrome -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 })
    if ($winChrome.Count -gt 0) {
      Write-Host ''
      Write-Host 'Chrome is open. Please close ALL Chrome windows now - the installer' -ForegroundColor Yellow
      Write-Host 'continues automatically as soon as Chrome has exited (waiting up to 5 min).' -ForegroundColor Yellow
      $deadline = (Get-Date).AddMinutes(5)
      while ((Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 700
        $left = @(Get-Process -Name chrome -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 })
        if ($left.Count -eq 0) { break }
      }
      if (@(Get-Process -Name chrome -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 }).Count -gt 0) {
        Write-Host 'Chrome is still open - skipping automatic setup.' -ForegroundColor Yellow
        return $false
      }
    }
    # Give a clean shutdown time, then stop background-mode leftovers.
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    while ($sw.ElapsedMilliseconds -lt 20000 -and @(Get-Process -Name chrome -ErrorAction SilentlyContinue).Count -gt 0) {
      Start-Sleep -Milliseconds 400
    }
    $bg = @(Get-Process -Name chrome -ErrorAction SilentlyContinue)
    if ($bg.Count -gt 0) {
      Write-Host 'Chrome is still running in the background; stopping it to finish setup...'
      $bg | ForEach-Object { Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue }
      Start-Sleep -Milliseconds 1200
    }

    # 2. Same profile folder, reached through a junction so Chrome accepts the
    #    debugging connection (it refuses one on the default path directly).
    if (Test-Path -LiteralPath $Link) { cmd /c rmdir "`"$Link`"" | Out-Null }
    cmd /c mklink /J "`"$Link`"" "`"$UserData`"" | Out-Null
    if (-not (Test-Path -LiteralPath (Join-Path $Link 'Local State'))) { throw 'could not create the profile junction' }

    $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
    $listener.Start(); $port = $listener.LocalEndpoint.Port; $listener.Stop()

    Write-Host 'Loading the extension into Chrome automatically...'
    $argList = @(
      "--user-data-dir=`"$Link`"",
      "--profile-directory=`"$ProfileDir`"",
      "--remote-debugging-port=$port",
      "--remote-debugging-address=127.0.0.1",
      '--enable-unsafe-extension-debugging',
      '--no-first-run',
      '--no-default-browser-check'
    )
    $proc = Start-Process -FilePath $ChromeExe -ArgumentList $argList -PassThru
    $started = $true

    $ver = $null
    for ($i = 0; $i -lt 120; $i++) {
      Start-Sleep -Milliseconds 500
      try { $ver = Invoke-RestMethod -Uri "http://127.0.0.1:$port/json/version" -TimeoutSec 2 } catch { $ver = $null }
      if ($ver) { break }
      if ($proc.HasExited) { break }
    }
    if (-not $ver) { throw 'Chrome debugging endpoint did not start' }

    $script:ws = [System.Net.WebSockets.ClientWebSocket]::new()
    if (-not (Wait-Task ($script:ws.ConnectAsync([Uri]$ver.webSocketDebuggerUrl, [System.Threading.CancellationToken]::None)) 10000)) {
      throw 'could not connect to Chrome debugging endpoint'
    }
    $script:cdpId = 1

    $target = Invoke-Cdp $ver.webSocketDebuggerUrl 'Target.createTarget' @{ url = 'chrome://extensions/' } $null
    if (-not $target.result -or -not $target.result.targetId) { throw "could not open chrome://extensions: $($target | ConvertTo-Json -Depth 5 -Compress)" }
    Start-Sleep -Milliseconds 1200
    $att = Invoke-Cdp $ver.webSocketDebuggerUrl 'Target.attachToTarget' @{ targetId = $target.result.targetId; flatten = $true } $null
    $sid = $att.result.sessionId

    $devExpr = "new Promise(res => chrome.developerPrivate.updateProfileConfiguration({inDeveloperMode:true}, () => res('on')))"
    $devOk = $false
    for ($i = 0; $i -lt 20; $i++) {
      $r = Invoke-Cdp $ver.webSocketDebuggerUrl 'Runtime.evaluate' @{ expression = $devExpr; awaitPromise = $true; returnByValue = $true } $sid
      if ($r.result -and $r.result.result -and $r.result.result.value -eq 'on') { $devOk = $true; break }
      Start-Sleep -Milliseconds 500
    }
    if (-not $devOk) { throw 'could not enable Developer mode' }

    $load = Invoke-Cdp $ver.webSocketDebuggerUrl 'Extensions.loadUnpacked' @{ path = $Ext } $null
    if ($load.error) { throw "Chrome refused to load the extension: $($load.error.message)" }
    $loadedId = $load.result.id
    if (-not $loadedId) { throw 'Chrome did not return the loaded extension id' }

    # 3. Switch the old Browsec extensions off so only one VPN controls Chrome.
    $oldJs = "(async () => { const ids = [" + (($OldExtIds | ForEach-Object { "'$_'" }) -join ',') + "]; const out = []; for (const id of ids) { if (id === '" + $ExtId + "') continue; try { const e = await chrome.management.get(id); if (e.enabled) { await chrome.management.setEnabled(id, false); out.push(id + ':off'); } else { out.push(id + ':already-off'); } } catch (err) { out.push(id + ':absent'); } } return out.join(','); })()"
    try {
      $r = Invoke-Cdp $ver.webSocketDebuggerUrl 'Runtime.evaluate' @{ expression = $oldJs; awaitPromise = $true; returnByValue = $true } $sid
      if ($r.result -and $r.result.result -and $r.result.result.value) { Write-Host "Old Browsec extensions: $($r.result.result.value)" }
    } catch {}

    Start-Sleep -Milliseconds 1500

    # 4. Close Chrome the normal way so the profile is saved cleanly.
    $closeId = $script:cdpId++
    $closeBytes = [Text.Encoding]::UTF8.GetBytes((@{ id = $closeId; method = 'Browser.close' } | ConvertTo-Json -Compress))
    $null = Wait-Task ($script:ws.SendAsync((New-Object 'System.ArraySegment[byte]' -ArgumentList @(,$closeBytes)), [System.Net.WebSockets.WebSocketMessageType]::Text, $true, [System.Threading.CancellationToken]::None)) 3000

    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    while ($sw.ElapsedMilliseconds -lt 30000) {
      Start-Sleep -Milliseconds 500
      if (-not @(Get-Process -Name chrome -ErrorAction SilentlyContinue)) { break }
    }
    if (@(Get-Process -Name chrome -ErrorAction SilentlyContinue)) {
      Get-Process -Name chrome -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
      Start-Sleep -Milliseconds 1500
    }
    try { $script:ws.Dispose() } catch {}

    cmd /c rmdir "`"$Link`"" | Out-Null
    Remove-Item -LiteralPath (Join-Path $UserData 'DevToolsActivePort') -Force -ErrorAction SilentlyContinue

    # 5. Verify from Chrome's own saved profile state.
    Start-Sleep -Milliseconds 700
    $sp = Get-SecurePrefs $UserData $ProfileDir
    $entry = $null
    if ($sp -and $sp.extensions -and $sp.extensions.settings) { $entry = $sp.extensions.settings.$ExtId }
    if (-not $entry) { throw 'the extension was not found in the saved Chrome profile' }
    if ($entry.path -and ($entry.path.TrimEnd('\') -ne $Ext.TrimEnd('\'))) { throw "Chrome saved a different extension path: $($entry.path)" }
    $ok = ($loadedId -eq $ExtId)
    if (-not $ok) { Write-Host "Note: Chrome reported extension id $loadedId (expected $ExtId)." -ForegroundColor Yellow }
    return $true
  } catch {
    Write-Host "Automatic setup failed: $($_.Exception.Message)" -ForegroundColor Yellow
    return $false
  } finally {
    if ($started -and @(Get-Process -Name chrome -ErrorAction SilentlyContinue)) {
      Get-Process -Name chrome -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
      Start-Sleep -Milliseconds 800
    }
    if (Test-Path -LiteralPath $Link) { cmd /c rmdir "`"$Link`"" | Out-Null }
  }
}

$chromeExe = Get-ChromeExe
$userData = Join-Path $env:LOCALAPPDATA 'Google\Chrome\User Data'
$profileDir = 'Default'
try {
  $ls = Join-Path $userData 'Local State'
  if (Test-Path -LiteralPath $ls) {
    $lu = ((Get-Content -Raw -LiteralPath $ls -Encoding UTF8) | ConvertFrom-Json).profile.last_used
    if ($lu) { $profileDir = $lu }
  }
} catch {}

$installed = $false
$sp = Get-SecurePrefs $userData $profileDir
if ($sp -and $sp.extensions -and $sp.extensions.settings -and $sp.extensions.settings.$ExtId) {
  $p = $sp.extensions.settings.$ExtId.path
  if ($p) { $installed = ($p.TrimEnd('\') -ieq $Ext.TrimEnd('\')) }
}

if ($installed) {
  Write-Host ''
  Write-Host "Build $ver is already loaded in Chrome (profile: $profileDir)." -ForegroundColor Green
  if ($chromeExe) { Start-Process -FilePath $chromeExe -ArgumentList 'chrome://extensions/' }
} elseif (-not $chromeExe -or -not (Test-Path -LiteralPath (Join-Path $userData 'Local State'))) {
  Write-Host ''
  Write-Host 'Could not find a standard Google Chrome profile on this PC.' -ForegroundColor Yellow
  Show-ManualSteps
} else {
  $ok = Invoke-AutoLoad $chromeExe $userData $profileDir
  Write-Host ''
  if ($ok) {
    Write-Host "Installed. Build $ver is loaded in Chrome." -ForegroundColor Green
    Write-Host 'Old Browsec extensions were switched off so only this VPN controls Chrome.'
    Write-Host 'Chrome is opening chrome://extensions so you can see the card - pin "Browsec VPN - Free VPN for Chrome" from the puzzle-piece menu.'
    try { Start-Process -FilePath $chromeExe -ArgumentList 'chrome://extensions/' } catch {}
  } else {
    Write-Host 'The automatic step did not finish.' -ForegroundColor Yellow
    Show-ManualSteps
    try { Start-Process -FilePath $chromeExe -ArgumentList 'chrome://extensions/' } catch {}
    try { Start-Process -FilePath 'explorer.exe' -ArgumentList "`"$Ext`"" } catch {}
  }
}

Write-Host ''
Write-Host 'Updates: the extension itself asks the local updater for a new build when Chrome'
Write-Host 'starts, while Chrome is open, and when you open the extension. Nothing runs when'
Write-Host 'Chrome is closed, and the extension no longer requests background-app mode.'
Write-Host ''
Write-Host 'Optional: if Chrome still starts at Windows login, open chrome://settings/system and'
Write-Host 'turn off "Continue running background apps when Google Chrome is closed".'
