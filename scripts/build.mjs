#!/usr/bin/env node
// Fetches the official Browsec CRX, applies patch/rules.json, builds:
//   docs/updates.xml, docs/browsec-unlocked.crx, docs/version.json,
//   docs/latest/version.json, docs/latest/extension.zip, docs/.nojekyll
// and updates state/sync.json.
//
// Env:
//   CHROME_BIN  Chrome/Chromium binary able to run --pack-extension (required on build)
//   KEY_FILE    RSA private key PEM (PKCS#8). Default: ~/.browsec-unlocked/key.pem
//   FORCE=1     rebuild even when docs/updates.xml already has the target version
//   GITHUB_OUTPUT  set changed/version/official outputs when present
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { makeZip } from './zip.mjs';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const readJson = (p) => JSON.parse(fs.readFileSync(p, 'utf8').replace(/^\uFEFF/, ''));
const cfg = readJson(path.join(ROOT, 'config.json'));
const statePath = path.join(ROOT, 'state', 'sync.json');
const state = readJson(statePath);
const rules = readJson(path.join(ROOT, 'patch', 'rules.json'));
const BUILD = path.join(ROOT, 'build');
const DOCS = path.join(ROOT, 'docs');
const force = process.env.FORCE === '1' || process.argv.includes('--force');

const sha256 = (buf) => crypto.createHash('sha256').update(buf).digest('hex');

function run(cmd, args, opts = {}) {
  return spawnSync(cmd, args, { encoding: 'utf8', ...opts });
}

function threePart(v) {
  const p = String(v).split('.').map((n) => parseInt(n, 10) || 0);
  while (p.length < 3) p.push(0);
  return p.slice(0, 3).join('.');
}

async function fetchWithRetry(url, asBuffer = false) {
  let lastErr;
  for (let i = 0; i < 3; i++) {
    try {
      const res = await fetch(url, {
        redirect: 'follow',
        headers: {
          'User-Agent':
            'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/159.0.0.0 Safari/537.36',
        },
      });
      if (!res.ok) throw new Error(`HTTP ${res.status} for ${url}`);
      return asBuffer ? Buffer.from(await res.arrayBuffer()) : await res.text();
    } catch (e) {
      lastErr = e;
    }
  }
  throw lastErr;
}

async function fetchOfficial() {
  const xml = await fetchWithRetry(cfg.officialUpdateUrl);
  const tag = (xml.match(/<updatecheck\b[^>]*>/) || [''])[0];
  const attr = (n) => {
    const m = tag.match(new RegExp('\\b' + n + '="([^"]*)"'));
    return m ? m[1] : null;
  };
  const version = attr('version');
  const codebase = attr('codebase');
  const hash = attr('hash_sha256');
  if (!version || !codebase) throw new Error('Could not parse updatecheck XML: ' + xml.slice(0, 300));
  if (attr('status') && attr('status') !== 'ok') throw new Error('updatecheck status ' + attr('status'));
  console.log(`official: version=${version} hash=${hash || '(none)'}`);
  const crx = await fetchWithRetry(codebase, true);
  if (hash && sha256(crx) !== hash) {
    throw new Error(`official CRX hash mismatch: got ${sha256(crx)} expected ${hash}`);
  }
  if (crx.readUInt32LE(0) !== 0x34327243) throw new Error('download is not a CRX');
  const headerLen = crx.readUInt32LE(8);
  const zip = crx.subarray(12 + headerLen);
  fs.mkdirSync(BUILD, { recursive: true });
  fs.writeFileSync(path.join(BUILD, 'official.crx'), crx);
  const zipPath = path.join(BUILD, 'official.zip');
  fs.writeFileSync(zipPath, zip);
  const dir = path.join(BUILD, 'official');
  fs.rmSync(dir, { recursive: true, force: true });
  fs.mkdirSync(dir, { recursive: true });
  let ex = run('unzip', ['-q', '-o', zipPath, '-d', dir]);
  if (ex.error || ex.status !== 0) {
    ex = run('tar', ['-xf', zipPath, '-C', dir]);
    if (ex.error || ex.status !== 0) {
      throw new Error('extract failed: ' + (ex.error ? ex.error.message : ex.stderr || ''));
    }
  }
  return { version, dir };
}

function applyPatches(officialDir, outDir, ourVersion, officialVersion) {
  fs.rmSync(outDir, { recursive: true, force: true });
  fs.cpSync(officialDir, outDir, { recursive: true });
  const errors = [];
  for (const rule of rules) {
    const fp = path.join(outDir, rule.file);
    if (!fs.existsSync(fp)) {
      errors.push(`${rule.id}: missing file ${rule.file}`);
      continue;
    }
    const src = fs.readFileSync(fp, 'utf8');
    const count = src.split(rule.find).length - 1;
    if (count !== rule.count) {
      errors.push(`${rule.id}: expected ${rule.count} match(es), found ${count} in ${rule.file}`);
      continue;
    }
    fs.writeFileSync(fp, src.split(rule.find).join(rule.replace));
  }
  if (errors.length) throw new Error('patch rules failed -- upstream code changed?\n  ' + errors.join('\n  '));
  const mp = path.join(outDir, 'manifest.json');
  const m = JSON.parse(fs.readFileSync(mp, 'utf8'));
  m.version = ourVersion;
  m.update_url = `${cfg.pagesUrl}/updates.xml`;
  m.key = cfg.publicKey;
  // Drop the unused "background" permission so Chrome never treats this as a
  // background app (no startup entry, no "New background app added" toast).
  // Allow talking to the local updater host only while Chrome is running.
  m.permissions = (m.permissions || []).filter((p) => p !== 'background');
  if (!m.permissions.includes('nativeMessaging')) m.permissions.push('nativeMessaging');
  fs.writeFileSync(mp, JSON.stringify(m, null, 2) + '\n');
  // Written last by the local updater too; the extension's self-update check
  // compares this file with chrome.runtime.getManifest().version and reloads.
  fs.writeFileSync(
    path.join(outDir, 'build-info.json'),
    JSON.stringify({ version: ourVersion, official: officialVersion }, null, 2) + '\n'
  );
}

function packCrx(extDir, keyFile, outCrx) {
  const chrome = process.env.CHROME_BIN;
  if (!chrome) throw new Error('CHROME_BIN is required to pack the CRX');
  if (!fs.existsSync(keyFile)) throw new Error('signing key not found: ' + keyFile);
  const extAbs = path.resolve(extDir);
  const produced = extAbs + '.crx';
  fs.rmSync(produced, { force: true });
  const r = run(
    chrome,
    ['--headless=new', `--pack-extension=${extAbs}`, `--pack-extension-key=${path.resolve(keyFile)}`, '--no-message-box'],
    { timeout: 180000 }
  );
  if (r.error || r.status !== 0 || !fs.existsSync(produced)) {
    throw new Error(
      'CRX pack failed: ' + (r.error ? r.error.message : `status=${r.status} stderr=${(r.stderr || '').slice(0, 500)}`)
    );
  }
  const buf = fs.readFileSync(produced);
  fs.rmSync(produced, { force: true });
  if (buf.length < 1000 || buf.readUInt32LE(0) !== 0x34327243) throw new Error('packed CRX looks invalid');
  const hl = buf.readUInt32LE(8);
  if (buf[12 + hl] !== 0x50 || buf[13 + hl] !== 0x4b) throw new Error('packed CRX payload is not a ZIP');
  fs.mkdirSync(path.dirname(outCrx), { recursive: true });
  fs.writeFileSync(outCrx, buf);
  return buf.length;
}

function writeFeed(ourVersion, officialVersion) {
  fs.mkdirSync(path.join(DOCS, 'latest'), { recursive: true });
  const xml =
    `<?xml version='1.0' encoding='UTF-8'?>\n` +
    `<gupdate xmlns='http://www.google.com/update2/response' protocol='2.0'>\n` +
    `  <app appid='${cfg.extensionId}'>\n` +
    `    <updatecheck codebase='${cfg.pagesUrl}/browsec-unlocked.crx' version='${ourVersion}'/>\n` +
    `  </app>\n` +
    `</gupdate>\n`;
  fs.writeFileSync(path.join(DOCS, 'updates.xml'), xml);
  const info = {
    version: ourVersion,
    official: officialVersion,
    extId: cfg.extensionId,
    builtAt: new Date().toISOString(),
  };
  const j = JSON.stringify(info, null, 2) + '\n';
  fs.writeFileSync(path.join(DOCS, 'version.json'), j);
  fs.writeFileSync(path.join(DOCS, 'latest', 'version.json'), j);
  fs.writeFileSync(path.join(DOCS, '.nojekyll'), '');
}

function setOutput(o) {
  if (!process.env.GITHUB_OUTPUT) return;
  fs.appendFileSync(
    process.env.GITHUB_OUTPUT,
    Object.entries(o)
      .map(([k, v]) => `${k}=${v}`)
      .join('\n') + '\n'
  );
}

async function main() {
  const official = await fetchOfficial();
  const ourVersion = `${threePart(official.version)}.${state.patchRev}`;
  let current = null;
  try {
    const x = fs.readFileSync(path.join(DOCS, 'updates.xml'), 'utf8');
    current = (x.match(/version=['"]([^'"]+)['"]/) || [])[1] || null;
  } catch {}
  const crxExists = fs.existsSync(path.join(DOCS, 'browsec-unlocked.crx'));
  if (!force && current === ourVersion && crxExists) {
    console.log(`up to date: ${ourVersion} (force to rebuild)`);
    setOutput({ changed: 'false', version: ourVersion, official: official.version });
    return;
  }
  const extDir = path.join(BUILD, 'extension');
  applyPatches(official.dir, extDir, ourVersion, official.version);
  console.log(`patch rules applied: ${rules.length}`);
  const keyFile = process.env.KEY_FILE || path.join(process.env.HOME || process.env.USERPROFILE || '', '.browsec-unlocked', 'key.pem');
  const crxLen = packCrx(extDir, keyFile, path.join(DOCS, 'browsec-unlocked.crx'));
  const n = makeZip(extDir, path.join(DOCS, 'latest', 'extension.zip'));
  writeFeed(ourVersion, official.version);
  state.official = official.version;
  state.our = ourVersion;
  fs.writeFileSync(statePath, JSON.stringify(state, null, 2) + '\n');
  setOutput({ changed: 'true', version: ourVersion, official: official.version });
  console.log(`built ${ourVersion} (official ${official.version}): crx ${crxLen} bytes, zip ${n} files`);
}

main().catch((e) => {
  console.error('BUILD FAILED: ' + (e && e.stack ? e.stack : e));
  setOutput({ changed: 'false' });
  process.exit(1);
});
