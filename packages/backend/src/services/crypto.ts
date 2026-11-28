import crypto from 'crypto';
import fs from 'fs';
import path from 'path';

const ALGORITHM = 'aes-256-gcm';
const IV_LENGTH = 16;

let encryptionKey: Buffer | null = null;

function getKey(): Buffer {
  if (encryptionKey) return encryptionKey;

  const appData = process.env.APP_DATA || path.join(process.cwd(), 'data');
  const envKey = process.env.ENCRYPTION_KEY;

  if (envKey && envKey !== 'auto') {
    // Use installation-specific salt (app data path is unique per install)
    const salt = `web-ftp-client:${path.resolve(appData)}`;
    encryptionKey = crypto.scryptSync(envKey, salt, 32);
    return encryptionKey;
  }

  // ENCRYPTION_KEY_FILE: the key lives outside the data folder (ZimaOS module: /etc/web-ftp-client/encryption-key on
  // the host, mounted read-only). APP_DATA is /DATA/AppData/web-ftp-client — a share, and part of every backup of
  // /DATA — so a key there hands out every saved password with the database next to it. A missing or broken file
  // stops the start: a fresh key would make every saved password unreadable.
  const keyFileEnv = process.env.ENCRYPTION_KEY_FILE;
  if (keyFileEnv) {
    let content: string;
    try {
      content = fs.readFileSync(keyFileEnv, 'utf-8').trim();
    } catch (err) {
      throw new Error(`ENCRYPTION_KEY_FILE ${keyFileEnv} cannot be read (${(err as NodeJS.ErrnoException).code})`);
    }
    if (!/^[0-9a-f]{64}$/i.test(content)) {
      throw new Error(`ENCRYPTION_KEY_FILE ${keyFileEnv} does not hold a key (64 hex characters)`);
    }
    const left = path.join(appData, '.encryption-key');
    if (fs.existsSync(left)) {
      console.error(`[CRYPTO] ${left} is still there although the key comes from ${keyFileEnv} — remove it (sudo web-ftp-client install moves it)`);
    }
    encryptionKey = Buffer.from(content, 'hex');
    return encryptionKey;
  }

  // Auto-generate and persist a key (plain docker compose installs)
  const keyFile = path.join(appData, '.encryption-key');

  if (fs.existsSync(keyFile)) {
    const content = fs.readFileSync(keyFile, 'utf-8').trim();
    if (content.length !== 64) {
      throw new Error('Corrupted encryption key file');
    }
    encryptionKey = Buffer.from(content, 'hex');
  } else {
    fs.mkdirSync(appData, { recursive: true });
    encryptionKey = crypto.randomBytes(32);
    fs.writeFileSync(keyFile, encryptionKey.toString('hex'), { mode: 0o600 });
  }

  return encryptionKey;
}

// At start-up, so a missing or broken key stops the app at once instead of at the first saved connection.
export function loadKey(): void {
  getKey();
}

export function encrypt(text: string): string {
  if (!text) return '';
  const key = getKey();
  const iv = crypto.randomBytes(IV_LENGTH);
  const cipher = crypto.createCipheriv(ALGORITHM, key, iv);

  let encrypted = cipher.update(text, 'utf8', 'hex');
  encrypted += cipher.final('hex');
  const tag = cipher.getAuthTag();

  return `${iv.toString('hex')}:${tag.toString('hex')}:${encrypted}`;
}

export function decrypt(data: string): string {
  if (!data) return '';

  const parts = data.split(':');
  if (parts.length !== 3) {
    throw new Error('Invalid encrypted data format');
  }

  const [ivHex, tagHex, encrypted] = parts;
  if (ivHex.length !== 32 || tagHex.length !== 32) {
    throw new Error('Invalid encrypted data: malformed IV or tag');
  }

  const key = getKey();
  const iv = Buffer.from(ivHex, 'hex');
  const tag = Buffer.from(tagHex, 'hex');
  const decipher = crypto.createDecipheriv(ALGORITHM, key, iv);
  decipher.setAuthTag(tag);

  let decrypted = decipher.update(encrypted, 'hex', 'utf8');
  decrypted += decipher.final('utf8');
  return decrypted;
}
