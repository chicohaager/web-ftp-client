// Encryption key for saved connection passwords, against the built backend (pnpm run build first).
// With ENCRYPTION_KEY_FILE (set by the ZimaOS module: /etc/web-ftp-client/encryption-key, mounted read-only) the key
// lives outside the data folder: no copy in APP_DATA, which is a share on /DATA and goes into every backup of it.
// A missing or broken key file stops the start — a fresh key would make every saved password unreadable.
// Without ENCRYPTION_KEY_FILE the old place stays (plain docker compose installs).
//   node tools/test-key.mjs      exit 0 = all passed
import { spawn, spawnSync } from 'node:child_process';
import crypto from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const backend = path.join(root, 'packages/backend');
const cryptoJs = path.join(backend, 'dist/services/crypto.js');
const PORT = 3997;
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'wfc-key-'));
fs.mkdirSync(path.join(tmp, 'data'));

let fails = 0;
const check = (cond, m, detail = '') => {
  if (cond) console.log(`ok   ${m}`);
  else { console.log(`FAIL ${m} ${detail}`); fails++; }
};

// run the backend until it answers or exits; returns { rc, log } (rc null = it was running, then stopped)
async function startOnce(env) {
  const p = spawn('node', [path.join(backend, 'dist/index.js')], {
    env: { ...process.env, PORT: String(PORT), DATA_DIR: path.join(tmp, 'data'), TLS: 'off', ENCRYPTION_KEY: '', ...env },
    stdio: ['ignore', 'pipe', 'pipe'],
  });
  let log = '';
  p.stdout.on('data', (d) => { log += d; });
  p.stderr.on('data', (d) => { log += d; });
  const exited = new Promise((r) => p.once('exit', (c) => r(c)));
  for (let i = 0; i < 60; i++) {
    if (p.exitCode !== null) return { rc: p.exitCode, log };
    try { await fetch(`http://127.0.0.1:${PORT}/api/auth/status`); p.kill('SIGTERM'); await exited; return { rc: null, log }; } catch { await new Promise((r) => setTimeout(r, 100)); }
  }
  p.kill('SIGTERM'); await exited;
  return { rc: 'timeout', log };
}

// encrypt/decrypt in a fresh process with the given environment
function cryptoRun(env, code) {
  const r = spawnSync('node', ['--input-type=module', '-e', `import * as c from ${JSON.stringify(cryptoJs)}; ${code}`],
    { env: { ...process.env, ENCRYPTION_KEY: '', ...env }, encoding: 'utf8' });
  return { rc: r.status, out: r.stdout.trim(), err: r.stderr };
}

try {
  const keyFile = path.join(tmp, 'etc', 'encryption-key');
  fs.mkdirSync(path.dirname(keyFile));

  // 1 key file named but missing: no start, the message names the file
  const appA = path.join(tmp, 'a');
  let s = await startOnce({ APP_DATA: appA, ENCRYPTION_KEY_FILE: keyFile });
  check(s.rc === 1 && s.log.includes(keyFile), 'ENCRYPTION_KEY_FILE missing → refuses to start, names the file', `(rc ${s.rc})`);
  check(!fs.existsSync(path.join(appA, '.encryption-key')), 'missing key file: no new key in APP_DATA instead');

  // 2 broken key file: no start
  fs.writeFileSync(keyFile, 'not a key\n', { mode: 0o400 });
  s = await startOnce({ APP_DATA: appA, ENCRYPTION_KEY_FILE: keyFile });
  check(s.rc === 1 && s.log.includes(keyFile), 'ENCRYPTION_KEY_FILE not 64 hex characters → refuses to start', `(rc ${s.rc})`);
  fs.rmSync(keyFile);

  // 3 valid key file: used, nothing written to APP_DATA, a second process decrypts
  const key = crypto.randomBytes(32).toString('hex');
  fs.writeFileSync(keyFile, key + '\n', { mode: 0o400 });
  const appB = path.join(tmp, 'b');
  s = await startOnce({ APP_DATA: appB, ENCRYPTION_KEY_FILE: keyFile });
  check(s.rc === null, 'valid key file → starts', `(rc ${s.rc}: ${s.log.slice(-300)})`);
  const env = { APP_DATA: appB, ENCRYPTION_KEY_FILE: keyFile };
  const enc = cryptoRun(env, "console.log(c.encrypt('ftp-secret-123'))");
  const dec = cryptoRun(env, `console.log(c.decrypt(${JSON.stringify(enc.out)}))`);
  check(enc.rc === 0 && dec.rc === 0 && dec.out === 'ftp-secret-123', 'encrypt and decrypt with the key file (two processes)', `(${enc.err}${dec.err})`);
  check(!fs.existsSync(path.join(appB, '.encryption-key')), 'with ENCRYPTION_KEY_FILE: no key in APP_DATA');
  // the same text under the old place's key would not decrypt: the file really is the key in use
  const other = path.join(tmp, 'other-key');
  fs.writeFileSync(other, crypto.randomBytes(32).toString('hex') + '\n');
  const wrong = cryptoRun({ APP_DATA: appB, ENCRYPTION_KEY_FILE: other }, `console.log(c.decrypt(${JSON.stringify(enc.out)}))`);
  check(wrong.rc !== 0, 'another key file does not decrypt it (the file is the key in use)');

  // 4 an old key left in APP_DATA next to the key file is reported, not used
  fs.mkdirSync(appB, { recursive: true });
  fs.writeFileSync(path.join(appB, '.encryption-key'), crypto.randomBytes(32).toString('hex'), { mode: 0o600 });
  s = await startOnce(env);
  check(s.rc === null && /\.encryption-key/.test(s.log) && /still/i.test(s.log), 'old key still in APP_DATA → warning in the log', `(log: ${s.log.slice(-300)})`);
  const dec2 = cryptoRun(env, `console.log(c.decrypt(${JSON.stringify(enc.out)}))`);
  check(dec2.out === 'ftp-secret-123', 'with an old key in APP_DATA the key file still wins');

  // 5 without ENCRYPTION_KEY_FILE: the old behaviour (plain docker compose)
  const appC = path.join(tmp, 'c');
  const legacy = cryptoRun({ APP_DATA: appC }, "console.log(c.decrypt(c.encrypt('x')))");
  const kf = path.join(appC, '.encryption-key');
  check(legacy.out === 'x' && fs.existsSync(kf) && (fs.statSync(kf).mode & 0o777) === 0o600, 'without ENCRYPTION_KEY_FILE: key made in APP_DATA, 0600 (unchanged)', `(${legacy.err})`);
} catch (err) {
  check(false, `test aborted: ${err.message}`);
} finally {
  fs.rmSync(tmp, { recursive: true, force: true });
}
console.log(fails === 0 ? '✓ key: all checks passed' : `✗ key: ${fails} failed`);
process.exit(fails);
