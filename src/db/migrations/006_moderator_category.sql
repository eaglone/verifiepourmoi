-- Catégorie et motif choisis par le modérateur lors d'une décision humaine (verify).
-- Additif : colonnes facultatives, aucune donnée existante modifiée.
-- Le motif reste interne (administration) : il n'est jamais publié dans les documents signés ni renvoyé à l'app.
ALTER TABLE phone_reputation
    ADD COLUMN moderator_category TEXT CHECK (moderator_category IN (
        'commercial_solicitation', 'fake_bank_advisor', 'fake_parcel', 'fake_tech_support',
        'government_impersonation', 'investment_scam', 'silent_call', 'fraudulent_sms', 'other_suspicious')),
    ADD COLUMN moderator_note TEXT CHECK (length(moderator_note) <= 500);
