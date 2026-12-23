import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { PGlite } from '@electric-sql/pglite';

const load = (name: string) => readFileSync(new URL(`../src/db/migrations/${name}`, import.meta.url), 'utf8');
const names = ['001_init.sql', '002_privacy_and_retention.sql', '003_phone_reputation.sql', '004_phone_reports.sql', '005_sources_and_sync.sql', '006_moderator_category.sql', '008_phone_db_v2.sql', '009_range_flags.sql', '010_phone_ranges_channel.sql'];
const hash = (c: string) => c.repeat(64).slice(0, 64);

async function migrated(): Promise<PGlite> {
  const db = new PGlite();
  for (const name of names) await db.exec(load(name));
  return db;
}

const insertReport = (phone: string, installation: string, consent = 'TRUE', category = 'fake_parcel', installationValue = hash(installation)) =>
  `INSERT INTO phone_reports (phone_number, category, approximate_date, consent, installation_hash, tracking_token_hash)
   VALUES ('${phone}', '${category}', '2026-12-20', ${consent}, '${installationValue}', '${hash('f')}')`;

test('migrations 003-005 apply on top of 001-002 and keep new sources disabled by default', async () => {
  const db = await migrated();
  try {
    await db.query("INSERT INTO threat_sources (name, source_type, license, status) VALUES ('s', 'partner', 'unvalidated', 'active')");
    const row = (await db.query<{ enabled: boolean; license_validated: boolean; redistribution_allowed: boolean }>(
      "SELECT enabled, license_validated, redistribution_allowed FROM threat_sources WHERE name = 's'")).rows[0];
    assert.deepEqual(row, { enabled: false, license_validated: false, redistribution_allowed: false });
    for (const table of ['phone_reputation', 'phone_reports', 'phone_report_moderation', 'phone_reputation_history', 'source_sync_history', 'phone_exceptions', 'phone_disputes', 'phone_number_ranges', 'phone_external_signals']) {
      await db.query(`SELECT 1 FROM ${table} LIMIT 1`);
    }
  } finally { await db.close(); }
});

test('phone reports require consent, valid category and a pseudonymised installation, and dedupe per day', async () => {
  const db = await migrated();
  try {
    await db.query(insertReport('+33199000001', 'a'));
    await assert.rejects(db.query(insertReport('+33199000001', 'a')));
    await db.query(insertReport('+33199000001', 'b'));
    await assert.rejects(db.query(insertReport('0612345678', 'c')));
    await assert.rejects(db.query(insertReport('+33199000002', 'd', 'FALSE')));
    await assert.rejects(db.query(insertReport('+33199000002', 'd', 'TRUE', 'not_a_category')));
    await assert.rejects(db.query(insertReport('+33199000002', 'd', 'TRUE', 'fake_parcel', 'raw-device-id')));
    const row = (await db.query<{ status: string; comment_status: string }>('SELECT status, comment_status FROM phone_reports LIMIT 1')).rows[0];
    assert.deepEqual(row, { status: 'pending_verification', comment_status: 'pending' });
  } finally { await db.close(); }
});

test('reputation statuses are restricted and ruleset deltas must name a base version', async () => {
  const db = await migrated();
  try {
    await assert.rejects(db.query("INSERT INTO phone_reputation (phone_number, status) VALUES ('+33199000001', 'safe')"));
    await db.query("INSERT INTO phone_reputation (phone_number, status) VALUES ('+33199000001', 'reported')");
    const sig = 'x'.repeat(60);
    const insert = (columns: string, values: string) => `INSERT INTO ruleset_versions (version, checksum, signature, payload, ${columns}) VALUES ('2026.12.2', '${hash('a')}', '${sig}', '{}', ${values})`;
    await assert.rejects(db.query(insert('channel, kind', "'phone_reputation', 'delta'")), 'a delta without base_version');
    await assert.rejects(db.query(insert('channel, kind, base_version', "'rules', 'delta', '2026.12.1'")), 'the historical channel never carries deltas');
    await db.query(insert('channel, kind, base_version', "'phone_reputation', 'delta', '2026.12.1'"));
    // Une même version peut exister dans les deux familles, mais pas deux fois dans la même.
    await db.query(insert('channel, kind', "'phone_reputation', 'full'"));
    await db.query(insert('channel, kind', "'rules', 'full'"));
    await assert.rejects(db.query(insert('channel, kind', "'rules', 'full'")));
  } finally { await db.close(); }
});
