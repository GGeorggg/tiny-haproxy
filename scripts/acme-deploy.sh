#!/bin/sh
# Called by acme.sh after issue and renewal: build site.pem and reload HAProxy.
set -eu
umask 077
SRC=/data/acme/deploy
DEST=/etc/haproxy/certs/site.pem

cat "$SRC/fullchain.pem" "$SRC/key.pem" > "$DEST.new"
mv "$DEST.new" "$DEST"
kill -USR2 1
