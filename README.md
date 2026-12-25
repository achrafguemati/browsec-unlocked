# Browsec Unlocked

Auto-updating patched build of the official **Browsec VPN** extension for Chrome
(base version 4.3.0). Premium-only UI is unlocked in the client, and new official
releases are picked up automatically - **only while Chrome is running**, the same
way Chrome updates its own extensions.

## Install (Windows + Chrome, one time)

1. Download and double-click **[install.cmd](https://achrafguemati.github.io/browsec-unlocked/install.cmd)**.
   It downloads the latest build to `%LOCALAPPDATA%\BrowsecUnlocked\extension`,
   registers a tiny local update helper (Chrome native messaging host), and opens
   `chrome://extensions`.
2. In Chrome: turn on **Developer mode** (top right).
3. Disable or remove the original Browsec extension (only one VPN can control Chrome).
4. Click **Load unpacked** and choose the folder Explorer opened:
   `%LOCALAPPDATA%\BrowsecUnlocked\extension`
5. Pin **Browsec VPN - Free VPN for Chrome** (the new card). Done.

## Uninstall

Run **[uninstall.cmd](https://achrafguemati.github.io/browsec-unlocked/uninstall.cmd)**
and remove the extension card in `chrome://extensions`.

## How it works

- **Sync (GitHub Actions, every 6 hours + manual run)** - `scripts/build.mjs`:
  1. Asks Google's official update endpoint for the current Browsec CRX
     (`clients2.google.com/service/update2/crx`, updatecheck).
  2. Downloads the CRX and verifies its SHA-256 against the `hash_sha256` in the response.
  3. Unpacks it and applies the 22 exact string replacements in `patch/rules.json`.
     Every rule must match its expected number of times or the build fails and an
     issue is opened - a broken upstream change can never be published silently.
  4. Writes `manifest.json` (`version`, `key`, `update_url`, permissions: drops the
     unused `background` permission, adds `nativeMessaging`) and `build-info.json`.
  5. Packs `docs/browsec-unlocked.crx` with Google Chrome, creates the update feed
     `docs/updates.xml`, `docs/version.json` and `docs/latest/extension.zip`, commits
     them and deploys `docs/` to GitHub Pages.
- **Update check on demand (native messaging, Chrome running only)** - rule `r22`
  appends a small block to `background.js`. When Chrome starts (`onStartup`), when
  the extension is installed/updated (`onInstalled`), when the extension wakes up
  (e.g. popup opened, throttled to once per 30 minutes) and on a 60-minute alarm,
  it connects to the native host `com.browsec_unlocked.updater` and sends
  `{cmd:"check"}`.
  - The host is registered per user in the registry
    (`HKCU\Software\Google\Chrome\NativeMessagingHosts\com.browsec_unlocked.updater`
    -> `native-host\host-manifest.json` -> `native-host\host.cmd` ->
    `update-host.ps1`). No scheduled task, no Startup shortcut, no background
    process: Chrome spawns it for the check and it exits right after.
  - `update-host.ps1` compares `latest/version.json` with the local build, and if
    newer downloads `latest/extension.zip`, checks the manifest version, copies the
    files over the extension folder, writes `build-info.json` last, and answers
    `{updated:true, version}`.
  - The extension then calls `chrome.runtime.reload()`.
- **No background app** - the original manifest requested the `background` permission,
  which makes Chrome treat the extension as a background app: a "New background app
  added" toast, Chrome launching at Windows startup and staying alive after the last
  window closes. The patched manifest drops that permission, so the extension only
  exists while Chrome is open.
- **Versions** - `<official 3-part version>.<patchRev>`, e.g. `4.3.0.3`.
  Bump `patchRev` in `state/sync.json` whenever `patch/rules.json` changes so the
  new build is published and picked up by clients.

## Why "Load unpacked" once instead of a silent policy install?

Chrome on Windows only force-installs extensions outside the Chrome Web Store on
machines joined to an AD/Azure AD domain or enrolled in Chrome Enterprise Core.
On a normal personal PC the `ExtensionInstallForcelist` policy is ignored for
self-hosted CRX files (verified: Chrome 159 silently skipped it). The signed CRX +
`updates.xml` feed are still published (`docs/browsec-unlocked.crx`,
`docs/updates.xml`) for anyone on a managed machine.

## Files

```
config.json            repo, Pages URL, extension id, public key for manifest.key
patch/rules.json       22 find/replace rules (file, find, replace, count)
state/sync.json        official base version, patchRev
scripts/build.mjs      fetch -> verify -> patch -> pack -> feed
scripts/zip.mjs        dependency-free ZIP writer
.github/workflows/sync.yml   scheduled sync + commit + Pages deploy + failure issue
docs/                  published Pages site (installer, feed, extension.zip, CRX)
docs/installer/        update-host.ps1 (native host + updater), host.cmd
```

## Development

```powershell
$env:CHROME_BIN = "C:\path\to\chrome.exe"   # or /usr/bin/google-chrome
$env:KEY_FILE   = "$HOME\.browsec-unlocked\key.pem"
$env:FORCE      = "1"
node scripts/build.mjs
```

- Signing key: RSA-2048 PKCS#8 PEM. Its public half lives in `config.json`
  (`key`/`publicKey`, extension id `bbadnamgcgbjicdjellelnjolbfjaijd`). The private
  key is stored as the `CRX_PRIVATE_KEY` Actions secret and must stay out of git.
- `build/` is scratch output and git-ignored.

## Limitations

- The patch only removes client-side gating. The 44 "premium" proxy servers still
  require a paid account on Browsec's side (they answer HTTP 407); as a guest or
  free account only the free countries (de, eu, lt, lv, nl, sg, uk, us) route
  traffic. Premium-only locations are hidden from the picker again so the UI only
  offers working servers.
- Free Browsec has no traffic quota; "premium" is about extra locations, speed and
  Smart Settings.
- Unofficial, personal use. Browsec's terms may prohibit modification; use at your
  own risk.
