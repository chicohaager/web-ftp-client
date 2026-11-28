import React from 'react';
import ReactDOM from 'react-dom/client';
import { App } from './App';
import './globals.css';
import { useAuthStore } from './stores/authStore';
import { getSessionKey, SESSION_KEY_HEADER } from './lib/sessionKey';

// The session is gone (expired, signed out in another tab, account reset): the server marks exactly that 401
// with X-Signed-Out. Other 401s (e.g. a remote action without a connection) must not sign anyone out.
// Every request to this origin carries the session key (lib/sessionKey.ts) — never one to another origin.
const nativeFetch = window.fetch.bind(window);
window.fetch = async (input, init) => {
  const key = getSessionKey();
  const url = typeof input === 'string' ? input : input instanceof URL ? input.href : input.url;
  if (key && new URL(url, window.location.href).origin === window.location.origin) {
    const headers = new Headers(init?.headers ?? (input instanceof Request ? input.headers : undefined));
    headers.set(SESSION_KEY_HEADER, key);
    init = { ...init, headers };
  }
  const res = await nativeFetch(input, init);
  if (res.status === 401 && res.headers.get('X-Signed-Out') === '1') useAuthStore.getState().signedOut();
  return res;
};

ReactDOM.createRoot(document.getElementById('root')!).render(
  <React.StrictMode>
    <App />
  </React.StrictMode>,
);
