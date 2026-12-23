-- Retour arrière de la migration 008 (à n'utiliser que si elle a été appliquée et doit être annulée).
-- Garde-fou : échoue si des signalements utilisent déjà les 3 nouvelles catégories (rien n'est perdu silencieusement).
-- Sauvegarde obligatoire avant : sh ops/backup.sh
BEGIN;
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM phone_reports WHERE category IN ('phishing', 'automated_call', 'identity_theft'))
     OR EXISTS (SELECT 1 FROM phone_reputation WHERE moderator_category IN ('phishing', 'automated_call', 'identity_theft')) THEN
    RAISE EXCEPTION 'des signalements utilisent les nouvelles catégories : migrer ou supprimer ces lignes avant le retour arrière';
  END IF;
END $$;
DROP TABLE import_reports;
DROP TABLE admin_alerts;
DROP TABLE telemarketing_prefixes;
ALTER TABLE phone_reputation DROP CONSTRAINT phone_reputation_moderator_category_check;
ALTER TABLE phone_reputation ADD CONSTRAINT phone_reputation_moderator_category_check CHECK (moderator_category IN (
    'commercial_solicitation', 'fake_bank_advisor', 'fake_parcel', 'fake_tech_support',
    'government_impersonation', 'investment_scam', 'silent_call', 'fraudulent_sms', 'other_suspicious'));
ALTER TABLE phone_reputation
    DROP COLUMN confidence_pct, DROP COLUMN independent_sources, DROP COLUMN last_verified_at, DROP COLUMN moderation_status,
    DROP COLUMN spoofing_suspected, DROP COLUMN dispute_status, DROP COLUMN primary_source, DROP COLUMN primary_source_url;
ALTER TABLE phone_external_signals DROP COLUMN source_url;
ALTER TABLE threat_sources DROP COLUMN reliability_pct, DROP COLUMN upstream_group, DROP COLUMN source_url;
ALTER TABLE phone_reports DROP CONSTRAINT phone_reports_category_check;
ALTER TABLE phone_reports ADD CONSTRAINT phone_reports_category_check CHECK (category IN (
    'commercial_solicitation', 'fake_bank_advisor', 'fake_parcel', 'fake_tech_support',
    'government_impersonation', 'investment_scam', 'silent_call', 'fraudulent_sms', 'other_suspicious'));
DELETE FROM schema_migrations WHERE name = '008_phone_db_v2.sql';
COMMIT;
