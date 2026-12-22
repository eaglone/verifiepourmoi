#!/bin/sh
# Sauvegarde chiffrée de la base cyberprotection. Rotation : 7 jours (voir docs/legal/POLITIQUE_CONSERVATION.md).
# Clé de chiffrement : /root/.verifie-backup.pass (droits 600, hors du dossier de sauvegarde).
set -eu
umask 077
DEST=/var/backups/verifie-cyberprotection
PASS=/root/.verifie-backup.pass
mkdir -p "$DEST"
cd /opt/verifie-cyberprotection
OUT="$DEST/cyberprotection-$(date -u +%Y%m%dT%H%M%SZ).sql.gz.enc"
docker compose exec -T database pg_dump -U cyberprotection -d cyberprotection --no-owner \
  | gzip -9 | openssl enc -aes-256-cbc -pbkdf2 -salt -pass file:"$PASS" > "$OUT"
[ -s "$OUT" ] || { echo "sauvegarde vide" >&2; rm -f "$OUT"; exit 1; }
find "$DEST" -name 'cyberprotection-*.sql.gz.enc' -mtime +7 -delete
