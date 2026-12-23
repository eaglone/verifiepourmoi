#!/bin/sh
# Répétition de migration sur une COPIE restaurée des données réelles (base temporaire isolée) :
# restaure la sauvegarde, applique 008, vérifie que rien n'a changé, teste le retour arrière puis la ré-application.
set -eu
FILE="${1:?usage: migration-rehearsal.sh <sauvegarde.sql.gz.enc>}"
PASS=/root/.verifie-backup.pass
NAME="verifie-rehearsal-$$"
cd "$(dirname "$0")/.."
cleanup() { docker rm -f "$NAME" >/dev/null 2>&1 || true; }
trap cleanup EXIT
docker run -d --name "$NAME" -e POSTGRES_PASSWORD=rehearsal -e POSTGRES_DB=r postgres:17-alpine >/dev/null
i=0; until docker exec "$NAME" psql -U postgres -d r -qAt -c 'SELECT 1' >/dev/null 2>&1; do i=$((i+1)); [ "$i" -gt 40 ] && exit 1; sleep 1; done; sleep 2
openssl enc -d -aes-256-cbc -pbkdf2 -pass file:"$PASS" -in "$FILE" | gunzip | docker exec -i "$NAME" psql -U postgres -d r -v ON_ERROR_STOP=1 -q >/dev/null
q() { docker exec "$NAME" psql -U postgres -d r -qAt -c "$1"; }
f() { docker exec -i "$NAME" psql -U postgres -d r -v ON_ERROR_STOP=1 -q >/dev/null; }
snap() { q "SELECT (SELECT count(*) FROM phone_reputation)||'/'||(SELECT count(*) FROM phone_number_ranges)||'/'||(SELECT count(*) FROM threat_sources)||'/'||(SELECT count(*) FROM phone_reports)||'/'||(SELECT count(*) FROM ruleset_versions)"; }
BEFORE=$(snap); echo "avant         : $BEFORE (réputations/plages/sources/signalements/documents)"
f < src/db/migrations/008_phone_db_v2.sql; f < src/db/migrations/009_range_flags.sql; f < src/db/migrations/010_phone_ranges_channel.sql; AFTER=$(snap); echo "après 008+009 : $AFTER"
[ "$BEFORE" = "$AFTER" ] || { echo "ÉCHEC : les données ont changé" >&2; exit 1; }
echo "valeurs par défaut des lignes existantes : $(q "SELECT status||' confidence='||confidence_pct||' moderation='||moderation_status||' dispute='||dispute_status FROM phone_reputation LIMIT 1")"
echo "plages de démarchage seedées : $(q 'SELECT count(*) FROM telemarketing_prefixes')"
f < ops/010_down.sql; f < ops/009_down.sql; f < ops/008_down.sql; echo "après retour arrière : $(snap)"
[ "$BEFORE" = "$(snap)" ] || { echo "ÉCHEC : retour arrière incomplet" >&2; exit 1; }
f < src/db/migrations/008_phone_db_v2.sql; f < src/db/migrations/009_range_flags.sql; f < src/db/migrations/010_phone_ranges_channel.sql; echo "ré-application OK : $(snap)"
echo "RÉPÉTITION OK (base temporaire supprimée)"
