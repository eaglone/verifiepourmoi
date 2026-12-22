-- Demandes d'exercice de droits RGPD et contestations d'entrées. Aucun compte : la demande est identifiée
-- par un jeton aléatoire remis une seule fois au demandeur, dont seule l'empreinte SHA-256 est conservée.
CREATE TABLE privacy_requests (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    request_type TEXT NOT NULL CHECK (request_type IN
        ('access', 'rectification', 'erasure', 'restriction', 'objection', 'portability', 'withdraw_consent', 'contest_entry')),
    contact_email TEXT CHECK (length(contact_email) BETWEEN 3 AND 254),
    indicator_type TEXT CHECK (indicator_type IN ('domain', 'phone')),
    indicator TEXT CHECK (length(indicator) BETWEEN 1 AND 253),
    message TEXT CHECK (length(message) <= 2000),
    access_token_hash TEXT NOT NULL CHECK (access_token_hash ~ '^[0-9a-f]{64}$'),
    status TEXT NOT NULL DEFAULT 'received' CHECK (status IN ('received', 'identity_check', 'in_progress', 'completed', 'refused')),
    received_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    due_at TIMESTAMPTZ NOT NULL DEFAULT (now() + INTERVAL '1 month'),
    closed_at TIMESTAMPTZ,
    CONSTRAINT privacy_requests_indicator_pair CHECK ((indicator IS NULL) = (indicator_type IS NULL))
);
CREATE INDEX privacy_requests_open ON privacy_requests (due_at) WHERE closed_at IS NULL;
CREATE INDEX privacy_requests_closed ON privacy_requests (closed_at) WHERE closed_at IS NOT NULL;
CREATE INDEX community_reports_created ON community_reports (created_at);
