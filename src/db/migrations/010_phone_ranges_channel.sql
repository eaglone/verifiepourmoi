-- Diffusion des plages à l'app : canal signé « phone_ranges » et traçabilité de la décision d'autorisation.
ALTER TABLE number_range_flags
    ADD COLUMN reuse_decided_by TEXT CHECK (length(reuse_decided_by) <= 64),
    ADD COLUMN reuse_decided_at TIMESTAMPTZ,
    ADD COLUMN reuse_note TEXT CHECK (length(reuse_note) <= 500);
ALTER TABLE ruleset_versions DROP CONSTRAINT ruleset_versions_channel_check;
ALTER TABLE ruleset_versions ADD CONSTRAINT ruleset_versions_channel_check CHECK (channel IN ('rules', 'phone_reputation', 'phone_ranges'));
