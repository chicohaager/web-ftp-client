# Web FTP Client — zpkg Installation

The `web-ftp-client.raw` file is a **systemd-sysext module** in ZimaOS zpkg
format. It bundles:

- CasaOS dashboard tile (`/modules/web-ftp-client/`)
- CLI wrapper `/usr/bin/web-ftp-client`
- systemd oneshot unit `web-ftp-client.service`
- Full compose source under `/usr/lib/web-ftp-client/`

## Install

```bash
# 1. Copy the .raw to the ZimaOS host — it MUST be named `web-ftp-client.raw`.
#    zpkg derives the extension name from the filename-stem and looks for
#    `extension-release.<stem>` inside the squashfs; a versioned filename like
#    `web-ftp-client-v0.2.0.raw` will fail with
#    "Extract filename … extension-release.web-ftp-client-v0.2.0 can't be resolved".
scp web-ftp-client.raw root@zima-host:/tmp/

# 2. Install the zpkg module
ssh root@zima-host
sudo zpkg install /tmp/web-ftp-client.raw

# 3. Start the stack (not automatic — zpkg only mounts the overlay)
sudo systemctl daemon-reload
sudo systemctl enable --now web-ftp-client.service

# or equivalently via the CLI wrapper:
sudo web-ftp-client install
```

The start builds and runs the stack from the read-only module image
(`/usr/lib/web-ftp-client/`) with `DOCKER_CONFIG=/DATA/.docker` pre-set. Initial
build takes 2–5 minutes. `/DATA/AppData/web-ftp-client/` only holds the app's data
(its database); it belongs to the container user (uid 1000) and must not be
writable by others. Before each start the CLI checks that folder and refuses one
that is a symlink, belongs to someone else or is writable by others — on ZimaOS 1.8
`/DATA/AppData` is writable by everyone, and root should never use a folder
another user can swap.

## Update

```bash
scp web-ftp-client.raw root@zima-host:/tmp/
sudo zpkg install --force /tmp/web-ftp-client.raw   # without --force: "module … already installed"
sudo systemctl restart web-ftp-client.service       # rebuilds and recreates the container
```

Updating from v0.1.0: that version copied the sources into
`/DATA/AppData/web-ftp-client/` and ran compose there. They stay there unused; the
CLI makes the folder 700 (it was 775). A `.env` file in that folder is no longer
read either — the CLI notes it in the journal. If you had set `ENCRYPTION_KEY` in
it, saved connection passwords can no longer be decrypted after the update: enter
them again in the bookmarks. `WEBUI_PORT` from that file no longer applies; the app
listens on 8089.

Updating from v0.2.0: the key that encrypts saved connection passwords moves out of
the data folder to `/etc/web-ftp-client/encryption-key` (folder root-only, 0700;
mounted read-only into the container). The data folder is a share and part of
every backup of `/DATA` — with the key next to the database, a copy of the folder
was enough to read every saved password. On the next `install` (the module's service
runs it at every boot and after an update; `start` and `restart` leave the key where
the running container reads it) the CLI first renames
the old key into `/etc/web-ftp-client/` (as `encryption-key.from-appdata.<time>`;
it never follows a symlink and never writes into the data folder), checks it
there, and removes that copy only once the new file holds the same bytes. If both
keys exist and differ, or the old one is not a key, the app does not start and the
journal names both files: keep the one the saved passwords were made with (move it
over `encryption-key`), remove the other. While such a copy is there, every start
stops — no fresh key is made over saved passwords that still need it. A backup of `/DATA` alone no
longer restores saved passwords: back up `/etc/web-ftp-client/encryption-key`
separately (as root), or enter the passwords again after a restore. A key file put
back by hand gets the container's owner and mode 0400 on the next `install`.
Every browser signs in once after the update (sessions now need the key below).

## First visit: certificate, then the account

Open the tile. It opens `https://<host>:8089`. The app uses a self-signed
certificate, so the browser warns once per device. Compare the fingerprint the
browser shows (certificate details, SHA-256) with

```bash
sudo web-ftp-client tls-fingerprint
```

and accept the certificate if they match. The setup page asks for a setup code — print it with

```bash
sudo web-ftp-client setup-code
```

then choose user name and password (at least 10 characters). The code works once;
after that the app shows its sign-in page.

## Verify

```bash
# Container running?
sudo web-ftp-client status

# HTTP responding?
curl -sS -k -o /dev/null -w "%{http_code}\n" https://localhost:8089/
# → 200

# Dashboard tile visible?
# Open ZimaOS UI → "Web FTP Client" tile should appear.
```

## CLI Reference

```
web-ftp-client install    # Check the data folder and run compose up -d --build
web-ftp-client start      # docker compose start
web-ftp-client stop       # docker compose stop
web-ftp-client restart    # docker compose restart
web-ftp-client down       # docker compose down (keeps volumes)
web-ftp-client uninstall  # docker compose down -v (drops volumes)
web-ftp-client logs       # Follow container logs
web-ftp-client status     # docker compose ps
web-ftp-client setup-code # One-time code for creating the account (first visit)
web-ftp-client reset-account  # Forgot the password: remove the account, saved connections stay
```

## Uninstall

```bash
sudo systemctl disable --now web-ftp-client.service
sudo web-ftp-client uninstall
sudo zpkg remove web-ftp-client
# Optional: remove data
sudo rm -rf /DATA/AppData/web-ftp-client
```

## Troubleshooting

**Dashboard tile shows "Service did not start in time"** — nothing answered on
port 8089 for two minutes: the compose stack isn't running.
`sudo web-ftp-client install` or `sudo systemctl restart web-ftp-client`.

**`Refusing to use /DATA/AppData/web-ftp-client`** — the data folder is a symlink,
belongs to someone other than root or uid 1000, or is writable by others. The line
above it names which. Check with `stat /DATA/AppData/web-ftp-client`; a folder you
created yourself can be handed over with
`sudo chown 1000:1000 /DATA/AppData/web-ftp-client && sudo chmod 700 /DATA/AppData/web-ftp-client`.

**The browser says the certificate changed** — the app makes a new self-signed
certificate only when `tls/` in its data folder is missing or unusable (e.g.
after deleting the data folder, or a first start cut off by a power loss; the
log then says `[TLS] … making a new self-signed certificate`). Compare with `sudo web-ftp-client tls-fingerprint` before you
accept it; if it does not match, someone else answers on that address.

**`mkdir /root/.docker: read-only file system`** — Should not happen via the
zpkg CLI (it pre-sets `DOCKER_CONFIG=/DATA/.docker`). If you see this, you
ran raw `docker compose` somewhere — use the CLI wrapper instead.

**Chrome: `Unsafe attempt to load URL ... from frame with URL chrome-error://`** —
The iframe tried to navigate to a service that was down. Start the stack,
then reload the dashboard tile. The tile's JavaScript probes port 8089
before navigating and will show the start command if unreachable.
