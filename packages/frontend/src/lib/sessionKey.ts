// The second half of a session (see backend services/auth.ts): cookies reach every port of this host name,
// localStorage only this origin. The sign-in answer hands the key over; every request to this origin sends it
// as X-WFC-Key, the WebSocket as subprotocol. Without storage (private mode, blocked site data) the key lives in
// memory and a reload means signing in again.
const STORAGE = 'wfc-session-key';
let memory: string | null = null;

export function getSessionKey(): string | null {
  try {
    return window.localStorage.getItem(STORAGE) ?? memory;
  } catch {
    return memory;
  }
}

export function setSessionKey(key: string | null | undefined): void {
  memory = key || null;
  try {
    if (key) window.localStorage.setItem(STORAGE, key);
    else window.localStorage.removeItem(STORAGE);
  } catch { /* memory only */ }
}

export const SESSION_KEY_HEADER = 'X-WFC-Key';
export const WS_KEY_PREFIX = 'wfc-key.';
