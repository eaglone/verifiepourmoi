-- Retour arrière de la migration 010. Refuse de s'exécuter si un document « phone_ranges » est publié (le retirer d'abord).
BEGIN;
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM ruleset_versions WHERE channel = 'phone_ranges') THEN
    RAISE EXCEPTION 'des documents phone_ranges sont publiés : DELETE FROM ruleset_versions WHERE channel = ''phone_ranges'' avant le retour arrière';
  END IF;
END $$;
ALTER TABLE ruleset_versions DROP CONSTRAINT ruleset_versions_channel_check;
ALTER TABLE ruleset_versions ADD CONSTRAINT ruleset_versions_channel_check CHECK (channel IN ('rules', 'phone_reputation'));
ALTER TABLE number_range_flags DROP COLUMN reuse_decided_by, DROP COLUMN reuse_decided_at, DROP COLUMN reuse_note;
DELETE FROM schema_migrations WHERE name = '010_phone_ranges_channel.sql';
COMMIT;
