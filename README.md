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
   It downloads the latest build to `%LOCALAPPDATA%\BrowsecUnlocked\extension`,
   registers a tiny local update helper (Chrome native messaging host), and loads
   the extension into Chrome for you.
2. If Chrome is open, the installer asks you to close all Chrome windows; it waits
   (up to 5 minutes) and continues by itself. It then starts Chrome briefly on the
   same profile, enables Developer mode, loads the extension, switches the old
   Browsec extensions off (only one VPN can control Chrome), closes Chrome and
   reopens `chrome://extensions` so you can see the new card.
3. Pin **Browsec VPN - Free VPN for Chrome** from the puzzle-piece menu (or the
   extensions menu). Done. No manual "Load unpacked" step.

If anything blocks the automatic step (for example Chrome stays open), the
installer prints the manual fallback: `chrome://extensions` -> Developer mode ->
**Load unpacked** -> `%LOCALAPPDATA%\BrowsecUnlocked\extension`.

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

## How the installer loads the extension automatically

Chrome has no command-line switch to load an unpacked extension into an existing
profile, and it ignores remote debugging switches when it is started on the
default user data directory. `install.ps1` works around both:

- It waits until no Chrome window is open (stopping background-mode leftovers
  after windows are gone).
- It creates a temporary directory junction to `%LOCALAPPDATA%\Google\Chrome\User Data`
  under `%LOCALAPPDATA%\BrowsecUnlocked\chrome-profile-link` and starts Chrome with
  `--user-data-dir=<junction> --profile-directory=<last used> --remote-debugging-port=<free port>
  --remote-debugging-address=127.0.0.1 --enable-unsafe-extension-debugging`.
- Through the local DevTools connection it opens `chrome://extensions`, turns on
  Developer mode (`chrome.developerPrivate.updateProfileConfiguration`), calls the
  browser-level `Extensions.loadUnpacked` command with the extension folder, and
  disables the previous Browsec extensions (`chrome.management.setEnabled`), so
  only one VPN controls Chrome.
- It closes Chrome with `Browser.close`, removes the junction, checks that
  `Secure Preferences` now contains the extension at the right path, and reopens
  Chrome normally at `chrome://extensions`.

Chrome itself writes the profile entry, MACs and encrypted hashes exactly as if
you had clicked "Load unpacked", so nothing is edited in the profile by hand.
The debugging port listens on `127.0.0.1` only and exists for a few seconds.

## Why "Load unpacked" is still needed at all instead of a silent policy install?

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
