# Browsec Unlocked

Auto-updating build of the official **Browsec VPN** extension for Chrome (base
version 4.3.0). It keeps Browsec's own behaviour and premium logic intact, so:

- **Guest / Free Browsec account** - the 8 free countries work, as in the official
  extension (our only cosmetic change is the "Premium" logo badge).
- **Premium or free-trial account** (started on browsec.com) - all 44+ locations,
  premium servers and Smart Settings work fully, because the account really is
  premium on Browsec's side.
- New official releases are picked up automatically - **only while Chrome is
  running** - and the extension no longer requests background-app mode.

## Install (Windows + Chrome, one time)

1. Download and double-click **[install.cmd](https://achrafguemati.github.io/browsec-unlocked/install.cmd)**.
   It downloads the latest build to `%USERPROFILE%\Downloads\browsec-unlocked` (always this folder, never AppData),
   registers a tiny local update helper (Chrome native messaging host), and opens
   the extension folder. It does **not** modify your Chrome profile.
2. In Chrome, open a new tab and go to `chrome://extensions`.
3. Turn on **Developer mode** (top right).
4. Disable or remove the old Browsec extensions (only one VPN can control Chrome).
5. Click **Load unpacked** and choose the folder Explorer opened:
   `%USERPROFILE%\Downloads\browsec-unlocked`
6. Pin **Browsec VPN - Free VPN for Chrome** (the new card). Done.

> Note: if an older install kept the extension in %LOCALAPPDATA%\BrowsecUnlocked\extension,
> the installer copies it to Downloads\browsec-unlocked and leaves a junction at the
> old path so a card already loaded in Chrome keeps working. Updates always go to
> Downloads\browsec-unlocked.
>
> Why is there no automatic "Load unpacked"? The only way to automate it was to
> start Chrome on a temporary path linked to the profile. Chrome disables
> App-Bound Encryption when the profile is not at its default path, so it cannot
> read its own protected settings and cookies - it then resets extensions and
> wipes logins. That automatic version was removed. The installer now only
> downloads files and lets Chrome load the folder through its own UI.

## Uninstall

Run **[uninstall.cmd](https://achrafguemati.github.io/browsec-unlocked/uninstall.cmd)**
and remove the extension card in `chrome://extensions`.

## How it works

- **Sync (GitHub Actions, every 6 hours + manual run)** - `scripts/build.mjs`:
  1. Asks Google's official update endpoint for the current Browsec CRX
     (`clients2.google.com/service/update2/crx`, updatecheck).
  2. Downloads the CRX and verifies its SHA-256 against the `hash_sha256` in the response.
  3. Unpacks it and applies the exact string replacements in `patch/rules.json`
     (currently 2: cosmetic logo badge in `popup/popup.js`, and the updater block
     appended to `background.js`). Every rule must match its expected number of
     times or the build fails and an issue is opened.
  4. Writes `manifest.json` (`version`, `key`, `update_url`, permissions: drops the
     unused `background` permission, adds `nativeMessaging`) and `build-info.json`.
  5. Packs `docs/browsec-unlocked.crx` with Google Chrome, creates the update feed
     `docs/updates.xml`, `docs/version.json` and `docs/latest/extension.zip`, commits
     them and deploys `docs/` to GitHub Pages.
- **Update check on demand (native messaging, Chrome running only)** - the block
  appended to `background.js` runs when Chrome starts (`onStartup`), when the
  extension is installed/updated (`onInstalled`), when the extension wakes up
  (e.g. popup opened, throttled to 30 minutes) and on a 60-minute alarm. It
  connects to the native host `com.browsec_unlocked.updater` and sends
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
- **Versions** - `<official 3-part version>.<patchRev>`, e.g. `4.3.0.4`.
  Bump `patchRev` in `state/sync.json` whenever `patch/rules.json` changes so the
  new build is published and picked up by clients.

## Why the premium servers cannot be "cracked"

Premium proxy servers (`premium_servers` in the server list) are Squid proxies that
answer `HTTP 407 Proxy Authentication Required (Basic realm="Browsec")`. The
extension authenticates with `email:access_token` from the Browsec account; the
proxy checks the account's subscription on Browsec's side. Tested with a real free
account token: `/account` returns `"premium":false`, the same credentials get 407
on every premium host, while free hosts answer 200 without auth. Client patches
cannot change a server-side subscription check - only a Premium account (or
Browsec's 3-day free trial started at browsec.com/en/premium-trial) unlocks those
locations. That is why this build leaves Browsec's own server logic untouched
instead of forcing premium flags (which only produced 407 failures and a disabled
VPN).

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
patch/rules.json       2 find/replace rules (file, find, replace, count)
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

- Free access is limited to the 8 free countries (de, eu, lt, lv, nl, sg, uk, us)
  by Browsec's servers; only a Premium/trial account gets the other 44 locations.
- Unofficial build; Browsec's terms may prohibit modified clients. Use at your own risk.
