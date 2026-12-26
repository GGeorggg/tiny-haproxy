#!/bin/sh
# Obtain a wildcard certificate (DNS-01) once; the entrypoint renews it daily.
# Needs: ACME_EMAIL, ACME_DNS (acme.sh DNS plugin, e.g. dns_cf) and that plugin's
# credentials, e.g. CF_Token. Optional: ACME_DOMAIN, ACME_SERVER.
set -eu

DOMAIN="${ACME_DOMAIN:-home.glas.eu.org}"
SERVER="${ACME_SERVER:-letsencrypt}"
: "${ACME_EMAIL:?set ACME_EMAIL}"
: "${ACME_DNS:?set ACME_DNS, e.g. dns_cf}"

acme.sh --register-account --server "$SERVER" -m "$ACME_EMAIL"

rc=0
acme.sh --issue --server "$SERVER" --dns "$ACME_DNS" --keylength ec-256 \
  -d "$DOMAIN" -d "*.$DOMAIN" || rc=$?
# 2 = skipped, the existing certificate is not due yet
if [ "$rc" -ne 0 ] && [ "$rc" -ne 2 ]; then exit "$rc"; fi

mkdir -p /data/acme/deploy
acme.sh --install-cert -d "$DOMAIN" --ecc \
  --key-file /data/acme/deploy/key.pem \
  --fullchain-file /data/acme/deploy/fullchain.pem \
  --reloadcmd /usr/local/bin/acme-deploy.sh
