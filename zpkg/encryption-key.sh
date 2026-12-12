#!/bin/sh
# Puts the key that encrypts saved connection passwords outside the data folder:
#   encryption-key.sh <old key in APP_DIR> <new key file> <container uid>
# Run by the CLI as root before compose up. /DATA/AppData/web-ftp-client is a share and part of every backup of /DATA;
# the key next to the database there hands out every saved password. The new file (default
# /etc/web-ftp-client/encryption-key: /etc is persistent on ZimaOS, ZIMAOS-KNOWLEDGE §18.5) is mounted read-only into
# the container; its folder belongs to root, 0700, so on the host only root reaches it.
#
# The data folder belongs to the container user. Checking a file there and reading it afterwards would let that user
# swap in a symlink between the two steps (root would read the link target). So an old key is first renamed into the
# root-only folder — mv moves the entry itself and never follows a symlink — and only checked and read there. Nothing
# is ever written back into the data folder.
# An old key is taken over, and its staged copy removed, only once the new file holds the same bytes. Two different
# keys are never resolved by deleting one: the database belongs to one of them, and which one is not known here.
# A staged copy left by an earlier refusal stops every later start until a person decides (no fresh key over it).
# Never prints a key.
set -eu
OLD=$1
NEW=$2
OWNER=$3
DIR=$(dirname -- "$NEW")
STAGED_GLOB="encryption-key.from-appdata."

is_key() { [ "${#1}" = 64 ] && [ -z "$(printf '%s' "$1" | tr -d '0-9a-fA-F')" ]; }
refuse() { echo "Refusing: $*" >&2; exit 1; }

umask 077
mkdir -p -- "$DIR"
chmod 700 -- "$DIR"

for f in "$DIR/$STAGED_GLOB"*; do
  [ -e "$f" ] || [ -L "$f" ] || continue
  refuse "$f is an old encryption key moved out of the data folder by an earlier start and not yet resolved." \
    "Use it: mv -f -- '$f' '$NEW' (if the saved passwords were made with it), or remove it. See INSTALL-ZPKG.md, encryption key."
done

old=''
STAGE=''
if [ -e "$OLD" ] || [ -L "$OLD" ]; then
  STAGE="$DIR/$STAGED_GLOB$(date +%Y%m%d-%H%M%S).$$"
  mv -- "$OLD" "$STAGE"
  if [ -L "$STAGE" ] || [ ! -f "$STAGE" ]; then
    refuse "$OLD was not a regular file (a symlink is not followed). Moved to $STAGE, not used; look at it, then remove it."
  fi
  old=$(tr -d ' \t\r\n' < "$STAGE")
  is_key "$old" || refuse "$OLD does not hold a key (64 hex characters). Moved to $STAGE, not used."
fi

if [ -e "$NEW" ] || [ -L "$NEW" ]; then
  { [ -f "$NEW" ] && [ ! -L "$NEW" ]; } || refuse "$NEW is not a regular file."
  new=$(tr -d ' \t\r\n' < "$NEW")
  is_key "$new" || refuse "$NEW does not hold a key (64 hex characters)."
  # restored by hand (cp as root): the container user must read it, nobody else (as for a new file below)
  chown "$OWNER:$OWNER" -- "$NEW"
  chmod 400 -- "$NEW"
  if [ -n "$old" ]; then
    [ "$old" = "$new" ] || refuse "two different encryption keys: $NEW and the one from $OLD (now $STAGE)." \
      "The saved passwords belong to one of them. Both kept. Find out which one the database uses (INSTALL-ZPKG.md," \
      "encryption key), then remove the other or move it over $NEW."
    rm -f -- "$STAGE"
    echo "Removed the old copy of the encryption key from $OLD (same key as $NEW)."
  fi
  exit 0
fi

TMP=$(mktemp "$DIR/.encryption-key.XXXXXX")
trap 'rm -f -- "$TMP"' EXIT
if [ -n "$old" ]; then
  printf '%s\n' "$old" > "$TMP"
else
  printf '%s\n' "$(od -An -tx1 -N32 /dev/urandom | tr -d ' \n')" > "$TMP"
fi
chmod 400 -- "$TMP"
chown "$OWNER:$OWNER" -- "$TMP"
mv -f -- "$TMP" "$NEW"
trap - EXIT
if [ -n "$old" ]; then
  # the staged copy goes only once the new file is in place and holds the same bytes
  [ "$(tr -d ' \t\r\n' < "$NEW")" = "$old" ] || refuse "copy of the encryption key differs; $STAGE kept."
  rm -f -- "$STAGE"
  echo "Moved the encryption key from $OLD to $NEW."
else
  echo "Made a new encryption key in $NEW."
fi
