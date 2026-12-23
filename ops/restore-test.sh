#!/bin/sh
# Restauration RÉELLE d'une sauvegarde dans une base temporaire isolée (conteneur éphémère, aucun port publié, aucun volume),
# puis contrôles de cohérence. Ne touche jamais à la base de production.
#   sh ops/restore-test.sh /var/backups/verifie-cyberprotection/cyberprotection-AAAAMMJJTHHMMSSZ.sql.gz.enc
set -eu
FILE="${1:?usage: restore-test.sh <sauvegarde.sql.gz.enc>}"
PASS=/root/.verifie-backup.pass
NAME="verifie-restore-test-$$"
cleanup() { docker rm -f "$NAME" >/dev/null 2>&1 || true; }
trap cleanup EXIT
docker run -d --name "$NAME" -e POSTGRES_PASSWORD=restore-test -e POSTGRES_DB=restore postgres:17-alpine >/dev/null
i=0
until docker exec "$NAME" psql -U postgres -d restore -qAt -c 'SELECT 1' >/dev/null 2>&1; do
  i=$((i + 1)); [ "$i" -gt 40 ] && { echo "échec : PostgreSQL temporaire injoignable" >&2; exit 1; }; sleep 1
done
sleep 2
openssl enc -d -aes-256-cbc -pbkdf2 -pass file:"$PASS" -in "$FILE" | gunzip \
  | docker exec -i "$NAME" psql -U postgres -d restore -v ON_ERROR_STOP=1 -q >/dev/null
q() { docker exec "$NAME" psql -U postgres -d restore -qAt -c "$1"; }
echo "tables            : $(q "SELECT count(*) FROM information_schema.tables WHERE table_schema='public'")"
echo "migrations        : $(q "SELECT string_agg(name, ',' ORDER BY name) FROM schema_migrations")"
for t in phone_reputation phone_reports phone_number_ranges threat_sources source_sync_history privacy_requests; do
  echo "$t : $(q "SELECT count(*) FROM $t")"
done
[ "$(q "SELECT count(*) FROM schema_migrations")" -ge 1 ] || { echo "échec : aucune migration restaurée" >&2; exit 1; }
echo "RESTAURATION OK (base temporaire supprimée à la sortie)"
