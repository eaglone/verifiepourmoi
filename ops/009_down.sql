-- Retour arrière de la migration 009 (plages de numéros). Sauvegarde obligatoire avant : sh ops/backup.sh
BEGIN;
ALTER TABLE phone_reputation DROP COLUMN range_flag;
DROP TABLE number_range_flags;
DELETE FROM schema_migrations WHERE name = '009_range_flags.sql';
COMMIT;
