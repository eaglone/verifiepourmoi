#!/bin/sh
# Publication signée des plages de numéros. La clé privée reste sur l'HÔTE : elle n'entre jamais dans un conteneur.
#   sh ops/publish-ranges.sh AAAA.MM.N [--dry-run]
set -eu
VERSION="${1:?usage: publish-ranges.sh AAAA.MM.N [--dry-run]}"
KEY=/root/.verifie-rules-signing/rules-private.pem
PUB=/root/.verifie-rules-signing/rules-public.pem
cd /opt/verifie-cyberprotection
TMP=$(mktemp)
trap 'rm -f "$TMP"' EXIT
docker compose exec -T api node dist/rules/publish-ranges-cli.js prepare "$VERSION" > "$TMP"
echo "charge utile : $(wc -c < "$TMP") octets, $(grep -o '"prefix"' "$TMP" | wc -l) plages, sha256 $(sha256sum "$TMP" | cut -c1-16)…"
[ "${2:-}" = "--dry-run" ] && { echo "simulation : rien n'est signé ni enregistré"; exit 0; }
SIG=$(node -e "const c=require('crypto'),fs=require('fs');process.stdout.write(c.sign(null,fs.readFileSync(process.argv[1]),c.createPrivateKey(fs.readFileSync(process.argv[2],'utf8'))).toString('base64'))" "$TMP" "$KEY")
PUBB64=$(base64 -w0 "$PUB")
docker compose exec -T api node dist/rules/publish-ranges-cli.js store "$VERSION" "$SIG" "$PUBB64" < "$TMP"
