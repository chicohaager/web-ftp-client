#!/bin/sh
# Moving the encryption key out of the data folder (zpkg/encryption-key.sh, run by the CLI as root before compose up):
# an old key in /DATA/AppData/web-ftp-client is taken over and removed only once the new file holds the same bytes;
# two different keys are never resolved by deleting one (saved passwords would become unreadable).
#   sh tools/test-key-migrate.sh      exit 0 = all passed
set -u
cd "$(dirname "$0")/.." || exit 2
S="$PWD/zpkg/encryption-key.sh"
F=0
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; F=$((F + 1)); }
T=$(mktemp -d "${TMPDIR:-/tmp}/wfc-keymig-XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT
U=$(id -u)
K1=0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef
K2=fedcba9876543210fedcba9876543210fedcba9876543210fedcba9876543210
run() { sh "$S" "$1" "$2" "$U" > "$T/out" 2>&1; r=$?; cat "$T/out" >> "$T/all"; echo $r; }

# 1 old key, no new one: taken over byte for byte, old removed, new 0400, folder 0700
mkdir -p "$T/1/app"; printf '%s' "$K1" > "$T/1/app/.encryption-key"
rc=$(run "$T/1/app/.encryption-key" "$T/1/etc/web-ftp-client/encryption-key")
N="$T/1/etc/web-ftp-client/encryption-key"
if [ "$rc" = 0 ] && [ "$(cat "$N" 2>/dev/null)" = "$K1" ]; then ok "old key taken over unchanged"; else bad "take over (rc $rc: $(cat "$T/out"))"; fi
if [ ! -e "$T/1/app/.encryption-key" ]; then ok "old key removed after the copy"; else bad "old key still there"; fi
if [ "$(stat -c %a "$N" 2>/dev/null)" = 400 ] && [ "$(stat -c %a "$(dirname "$N")")" = 700 ]; then ok "key file 0400, folder 0700"; else bad "modes $(stat -c %a "$N" 2>/dev/null) / $(stat -c %a "$(dirname "$N")")"; fi

# 2 neither: a fresh key, 64 hex characters
rc=$(run "$T/2/app/.encryption-key" "$T/2/etc/encryption-key")
if [ "$rc" = 0 ] && grep -qxE '[0-9a-f]{64}' "$T/2/etc/encryption-key" 2>/dev/null; then ok "no key anywhere: a fresh one, 64 hex"; else bad "fresh key (rc $rc: $(cat "$T/out"))"; fi
A=$(cat "$T/2/etc/encryption-key" 2>/dev/null)
rm -f "$T/2/etc/encryption-key"; run "$T/2/app/.encryption-key" "$T/2/etc/encryption-key" > /dev/null
if [ "$(cat "$T/2/etc/encryption-key" 2>/dev/null)" != "$A" ]; then ok "two fresh keys differ"; else bad "fresh key repeats"; fi

# 3 new key exists, no old one: left alone
mkdir -p "$T/3/etc"; printf '%s\n' "$K2" > "$T/3/etc/k"; chmod 400 "$T/3/etc/k"
rc=$(run "$T/3/app/.encryption-key" "$T/3/etc/k")
if [ "$rc" = 0 ] && [ "$(cat "$T/3/etc/k")" = "$K2" ]; then ok "existing key file left as it is"; else bad "existing key changed (rc $rc)"; fi
# 3b existing key file restored by hand (cp as root: 0644/0600): owner and mode set as for a new one, content kept
chmod 600 "$T/3/etc/k"
rc=$(run "$T/3/app/.encryption-key" "$T/3/etc/k")
if [ "$rc" = 0 ] && [ "$(stat -c %a "$T/3/etc/k")" = 400 ] && [ "$(stat -c %u "$T/3/etc/k")" = "$U" ] && [ "$(cat "$T/3/etc/k")" = "$K2" ]; then ok "existing key file gets the container owner and 0400"; else bad "existing key file mode $(stat -c %a "$T/3/etc/k") (rc $rc: $(cat "$T/out"))"; fi

# 4 both, same bytes (an earlier run stopped after the copy): old removed
mkdir -p "$T/4/app" "$T/4/etc"; printf '%s' "$K1" > "$T/4/app/.encryption-key"; printf '%s\n' "$K1" > "$T/4/etc/k"
rc=$(run "$T/4/app/.encryption-key" "$T/4/etc/k")
if [ "$rc" = 0 ] && [ ! -e "$T/4/app/.encryption-key" ] && [ -z "$(ls "$T/4/etc" | grep from-appdata)" ]; then ok "both the same: old removed, no staged copy left"; else bad "same keys (rc $rc: $(cat "$T/out"); etc: $(ls "$T/4/etc"))"; fi

# 5 both, different: nothing deleted, refused, message names both
mkdir -p "$T/5/app" "$T/5/etc"; printf '%s' "$K1" > "$T/5/app/.encryption-key"; printf '%s\n' "$K2" > "$T/5/etc/k"
rc=$(run "$T/5/app/.encryption-key" "$T/5/etc/k")
S5=$(ls "$T/5/etc"/encryption-key.from-appdata.* 2>/dev/null | head -1)
if [ "$rc" != 0 ] && [ -n "$S5" ] && [ "$(cat "$S5")" = "$K1" ] && [ "$(cat "$T/5/etc/k")" = "$K2" ]; then ok "two different keys: refused, both kept (old one staged in the root folder)"; else bad "different keys (rc $rc)"; fi
if grep -q "$T/5/etc/k" "$T/out" && grep -qF "$S5" "$T/out"; then ok "message names both files"; else bad "message: $(cat "$T/out")"; fi
# 5b the next start still refuses while the staged copy is there: never a fresh key over unresolved saved passwords
rm -f "$T/5/etc/k"
rc=$(run "$T/5/app/.encryption-key" "$T/5/etc/k")
if [ "$rc" != 0 ] && [ ! -e "$T/5/etc/k" ] && [ "$(cat "$S5")" = "$K1" ]; then ok "staged old key left over: next start refuses, no fresh key"; else bad "left-over staged key (rc $rc: $(cat "$T/out"))"; fi

# 6 old key is a symlink (someone on the share pointed it elsewhere): not followed, nothing taken over or removed
mkdir -p "$T/6/app"; printf '%s' "$K1" > "$T/6/target"; ln -s "$T/6/target" "$T/6/app/.encryption-key"
rc=$(run "$T/6/app/.encryption-key" "$T/6/etc/k")
if [ "$rc" != 0 ] && [ ! -e "$T/6/etc/k" ] && [ "$(cat "$T/6/target")" = "$K1" ]; then ok "old key a symlink: refused, target untouched"; else bad "symlink (rc $rc: $(cat "$T/out"))"; fi
S6=$(ls -d "$T/6/etc"/encryption-key.from-appdata.* 2>/dev/null | head -1)
if [ -L "$S6" ] && [ ! -e "$T/6/app/.encryption-key" ] && [ ! -L "$T/6/app/.encryption-key" ]; then ok "symlink moved as a link into the root folder, nothing left or written in the data folder"; else bad "symlink staging: $S6"; fi

# 7 old key broken (not 64 hex): refused, kept
mkdir -p "$T/7/app"; printf 'garbage' > "$T/7/app/.encryption-key"
rc=$(run "$T/7/app/.encryption-key" "$T/7/etc/k")
S7=$(ls "$T/7/etc"/encryption-key.from-appdata.* 2>/dev/null | head -1)
if [ "$rc" != 0 ] && [ "$(cat "$S7" 2>/dev/null)" = garbage ] && [ ! -e "$T/7/etc/k" ]; then ok "broken old key: refused, kept (staged)"; else bad "broken old key (rc $rc)"; fi

# 8 the data folder never gets a file from the script (it belongs to the container user)
mkdir -p "$T/8/app"; printf '%s' "$K1" > "$T/8/app/.encryption-key"
run "$T/8/app/.encryption-key" "$T/8/etc/k" > /dev/null
if [ -z "$(ls -A "$T/8/app")" ] && [ "$(cat "$T/8/etc/k")" = "$K1" ] && [ -z "$(ls "$T/8/etc" | grep from-appdata)" ]; then ok "after a move: data folder empty, no staged copy left"; else bad "leftovers: $(ls -A "$T/8/app" "$T/8/etc")"; fi

# the key never reaches the output
if [ -s "$T/all" ] && ! grep -qE "$K1|$K2" "$T/all"; then ok "no key in the output of all runs"; else bad "key printed"; fi

if [ "$F" = 0 ]; then echo "✓ key move: all checks passed"; exit 0; fi
echo "✗ key move: $F failed"; exit 1
