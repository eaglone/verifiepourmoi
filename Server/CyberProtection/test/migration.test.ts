import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { PGlite } from '@electric-sql/pglite';

const migration = readFileSync(new URL('../src/db/migrations/001_init.sql', import.meta.url), 'utf8');

test('creates isolated threat tables with uniqueness and publication constraints', async () => {
  const db = new PGlite();
  try {
    await db.exec(migration);
    await db.query("INSERT INTO threat_sources (name, source_type, license, status) VALUES ('curated', 'manual', 'internal', 'active')");
    const domain = "INSERT INTO threat_domains (domain, threat_type, confidence, source, expires_at, status) VALUES ('example.invalid', 'phishing', 80, 'curated', NOW() + INTERVAL '1 day', 'verified')";
    await db.query(domain);
    await assert.rejects(db.query(domain));
    await assert.rejects(db.query("INSERT INTO threat_domains (domain, threat_type, confidence, source, expires_at, status) VALUES ('bad.invalid', 'phishing', 101, 'curated', NOW() + INTERVAL '1 day', 'verified')"));
    await assert.rejects(db.query("INSERT INTO threat_phone_numbers (phone_number, country, threat_type, confidence, report_count, verification_status) VALUES ('0612345678', 'FR', 'fraud', 40, 1, 'candidate')"));
    await db.query("INSERT INTO threat_phone_numbers (phone_number, country, threat_type, confidence, report_count, verification_status) VALUES ('+33612345678', 'FR', 'fraud', 40, 1, 'candidate')");
    await assert.rejects(db.query("INSERT INTO threat_phone_numbers (phone_number, country, threat_type, confidence, report_count, verification_status) VALUES ('+33612345678', 'FR', 'fraud', 40, 1, 'candidate')"));
    const rows = await db.query<{ name: string }>("SELECT tablename AS name FROM pg_tables WHERE schemaname = 'public'");
    for (const name of ['threat_domains', 'threat_phone_numbers', 'community_reports', 'threat_sources', 'ruleset_versions']) {
      assert.ok(rows.rows.some((row) => row.name === name), `missing ${name}`);
    }
  } finally {
    await db.close();
  }
});
