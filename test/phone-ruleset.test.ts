import assert from 'node:assert/strict';
import { createHash, generateKeyPairSync, verify, type KeyObject } from 'node:crypto';
import { readFileSync, readdirSync } from 'node:fs';
import { test } from 'node:test';
import { PGlite } from '@electric-sql/pglite';
import { buildApp } from '../src/app.ts';
import { canonicalJSON } from '../src/rules/publish.ts';
import { phonesChecksum, publishPhoneReputation, selectPublishable, suggestNextVersion, type PhoneEntry } from '../src/rules/phoneRuleset.ts';

const dir = new URL('../src/db/migrations/', import.meta.url);
const migrations = readdirSync(dir).filter(n => n.endsWith('.sql')).sort().map(n => readFileSync(new URL(n, dir), 'utf8')).join('\n');
const NOW = new Date('2026-12-22T12:00:00Z');
const DAY = 86_400_000;
const { privateKey, publicKey } = generateKeyPairSync('ed25519');
const pem = (key: KeyObject) => key.export({ type: 'pkcs8', format: 'pem' }).toString();

const A = '+33199000001', B = '+33199000003', C = '+33199000004', D = '+33199000005', E = '+33199000006', F = '+33199000007',
  G = '+33199000008', H = '+33199000009', I = '+33199000010', J = '+590690000002';

interface Seed { status?: string; score?: number; category?: string | null; moderator?: boolean; quarantined?: boolean; campaign?: boolean; expires?: string }
async function seed(db: PGlite, phone: string, o: Seed = {}) {
  await db.query(
    `INSERT INTO phone_reputation (phone_number, status, score, dominant_category, moderator_verified, quarantined, campaign_suspected, first_seen_at, last_seen_at, expires_at)
     VALUES ($1, $2, $3, $4, $5, $6, $7, '2026-12-20T10:00:00Z', '2026-12-20T10:00:00Z', $8)`,
    [phone, o.status ?? 'verified_threat', o.score ?? 90, o.category === undefined ? 'fake_bank_advisor' : o.category, o.moderator ?? false, o.quarantined ?? false, o.campaign ?? false, o.expires ?? '2099-01-01T00:00:00Z']);
}

/** Un monde de test : seuls A et J (décision humaine) sont publiables par défaut, B l'est avec --include-suspicious. */
async function world(): Promise<PGlite> {
  const db = new PGlite();
  await db.exec(migrations);
  await db.query("INSERT INTO threat_sources (name, source_type, license, status, redistribution_allowed, enabled, license_validated) VALUES ('partner-x', 'partner', 'restricted', 'active', FALSE, TRUE, TRUE)");
  await seed(db, A, { score: 90, moderator: true });
  await seed(db, J, { score: 87, moderator: true, campaign: true, category: 'fake_parcel' });
  await seed(db, B, { status: 'suspicious', score: 55, category: null });
  await seed(db, C, { status: 'reported', score: 20 });
  await seed(db, D, { quarantined: true });
  await seed(db, E);
  await db.query("INSERT INTO phone_exceptions (phone_number, reason, created_by) VALUES ($1, 'service public', 'test')", [E]);
  await seed(db, F);
  await db.query("INSERT INTO phone_external_signals (phone_number, source, confidence, imported_at, last_seen_at, expires_at) VALUES ($1, 'partner-x', 95, '2026-12-01T00:00:00Z', '2026-12-20T00:00:00Z', '2099-01-01T00:00:00Z')", [F]);
  await seed(db, G, { expires: '2026-12-01T00:00:00Z' });
  await seed(db, H);
  await db.query('INSERT INTO phone_disputes (phone_number) VALUES ($1)', [H]);
  await seed(db, I, { campaign: true });
  return db;
}

/** Des numéros stables : sans eux un delta serait plus gros que le document complet et ne serait pas publié (c'est voulu). */
async function pad(db: PGlite, count = 40) {
  for (let i = 0; i < count; i++) await seed(db, `+33199100${String(i).padStart(3, '0')}`, { moderator: true });
}

const numbers = (entries: PhoneEntry[]) => entries.map(e => e.phoneNumber);
const byNumber = (a: PhoneEntry, b: PhoneEntry) => a.phoneNumber.length - b.phoneNumber.length || (a.phoneNumber < b.phoneNumber ? -1 : 1);
function checkSigned(doc: { payload: unknown; signature: string; checksum: string }) {
  const canonical = canonicalJSON(doc.payload);
  assert.equal(createHash('sha256').update(canonical).digest('hex'), doc.checksum);
  assert.ok(verify(null, Buffer.from(canonical), publicKey, Buffer.from(doc.signature, 'base64')), 'Ed25519 signature must verify');
}
const row = async (db: PGlite, kind: string, version: string) =>
  (await db.query<{ checksum: string; signature: string; payload: Record<string, unknown> & { phones: PhoneEntry[] } }>(
    "SELECT checksum, signature, payload FROM ruleset_versions WHERE channel = 'phone_reputation' AND kind = $1 AND version = $2", [kind, version])).rows;

test('only licensed, human- or evidence-backed, undisputed numbers are publishable; suspicious ones need an explicit option', async () => {
  const db = await world();
  try {
    assert.deepEqual(numbers(await selectPublishable(db as never, { now: NOW, includeSuspicious: false })), [A, J]);
    assert.deepEqual(numbers(await selectPublishable(db as never, { now: NOW, includeSuspicious: true })), [A, B, J]);
    const [first] = await selectPublishable(db as never, { now: NOW, includeSuspicious: false });
    assert.deepEqual(first, { phoneNumber: A, status: 'verified_threat', category: 'fake_bank_advisor', confidence: 90, lastSeenAt: '2026-12-20T10:00:00.000Z' });
    const [suspicious] = await selectPublishable(db as never, { now: NOW, includeSuspicious: true, onlyPhone: B });
    assert.equal(suspicious?.category, 'other_suspicious', 'a missing category never leaks a free-text value');
  } finally { await db.close(); }
});

test('a human decision may publish a number that also has a non-redistributable external signal, but never exposes it otherwise', async () => {
  const db = await world();
  try {
    await seed(db, '+33199000011', { moderator: true });
    await db.query("INSERT INTO phone_external_signals (phone_number, source, confidence, imported_at, last_seen_at, expires_at) VALUES ('+33199000011', 'partner-x', 95, '2026-12-01T00:00:00Z', '2026-12-20T00:00:00Z', '2099-01-01T00:00:00Z')");
    assert.ok(numbers(await selectPublishable(db as never, { now: NOW, includeSuspicious: false })).includes('+33199000011'));
    assert.ok(!numbers(await selectPublishable(db as never, { now: NOW, includeSuspicious: false })).includes(F));
  } finally { await db.close(); }
});

test('publishes a signed full document, sorted numerically, with rounded confidence and a bounded validity', async () => {
  const db = await world();
  try {
    const summary = await publishPhoneReputation(db as never, { version: '2026.12.1', now: NOW, privateKeyPEM: pem(privateKey) });
    assert.deepEqual([summary.entries, summary.added, summary.deltaBases, summary.previousVersion], [2, 2, [], null]);
    const [full] = await row(db, 'full', '2026.12.1');
    checkSigned(full!);
    const payload = full!.payload as unknown as { type: string; generatedAt: number; expiresAt: number; phones: PhoneEntry[] };
    assert.equal(payload.type, 'phone-reputation');
    assert.equal(payload.expiresAt - payload.generatedAt, 30 * 86_400);
    assert.deepEqual(payload.phones.map(p => [p.phoneNumber, p.confidence]), [[A, 90], [J, 85]]);
    assert.equal((await row(db, 'delta', '2026.12.1')).length, 0);
  } finally { await db.close(); }
});

test('the next version carries signed deltas that rebuild exactly the new full document', async () => {
  const db = await world();
  try {
    await pad(db);
    await publishPhoneReputation(db as never, { version: '2026.12.1', now: NOW, privateKeyPEM: pem(privateKey) });
    // Évolution : J retiré (quarantaine), B promu, A recalculé à 70, un nouveau numéro K.
    await db.query('UPDATE phone_reputation SET quarantined = TRUE WHERE phone_number = $1', [J]);
    await db.query("UPDATE phone_reputation SET status = 'verified_threat' WHERE phone_number = $1", [B]);
    await db.query('UPDATE phone_reputation SET score = 70 WHERE phone_number = $1', [A]);
    await seed(db, '+33199000011', { category: 'fake_parcel', score: 80 });
    const later = new Date(NOW.getTime() + DAY);

    const dry = await publishPhoneReputation(db as never, { version: '2026.12.2', now: later, dryRun: true });
    assert.deepEqual([dry.entries, dry.added, dry.updated, dry.removed, dry.dryRun], [43, 2, 1, 1, true]);
    assert.equal((await row(db, 'full', '2026.12.2')).length, 0, 'a dry run writes nothing and needs no key');

    await publishPhoneReputation(db as never, { version: '2026.12.2', now: later, privateKeyPEM: pem(privateKey) });
    const [v1] = await row(db, 'full', '2026.12.1');
    const [v2] = await row(db, 'full', '2026.12.2');
    const [delta] = await row(db, 'delta', '2026.12.2');
    checkSigned(v1!); checkSigned(v2!); checkSigned(delta!);
    const d = delta!.payload as unknown as { baseVersion: string; added: PhoneEntry[]; updated: PhoneEntry[]; removed: string[]; resultCount: number; resultPhonesChecksum: string };
    assert.equal(d.baseVersion, '2026.12.1');
    assert.deepEqual([numbers(d.added), numbers(d.updated), d.removed], [[B, '+33199000011'], [A], [J]]);

    // Application côté app : retirer, puis ajouter / remplacer ; le résultat doit correspondre au document complet signé.
    const rebuilt = new Map(v1!.payload.phones.map(e => [e.phoneNumber, e]));
    for (const phone of d.removed) rebuilt.delete(phone);
    for (const entry of [...d.added, ...d.updated]) rebuilt.set(entry.phoneNumber, entry);
    const result = [...rebuilt.values()].sort(byNumber);
    assert.deepEqual(result, v2!.payload.phones);
    assert.equal(phonesChecksum(result), d.resultPhonesChecksum);
    assert.equal(result.length, d.resultCount);
  } finally { await db.close(); }
});

test('publication refuses rollbacks, bad versions, bad validity and missing or wrong keys', async () => {
  const db = await world();
  try {
    const base = { now: NOW, privateKeyPEM: pem(privateKey) };
    await publishPhoneReputation(db as never, { ...base, version: '2026.12.2' });
    await assert.rejects(publishPhoneReputation(db as never, { ...base, version: '2026.12.2' }), /version_not_greater/);
    await assert.rejects(publishPhoneReputation(db as never, { ...base, version: '2026.11.9' }), /version_not_greater/);
    await assert.rejects(publishPhoneReputation(db as never, { ...base, version: '2026.12' }), /invalid_version/);
    await assert.rejects(publishPhoneReputation(db as never, { ...base, version: '2026.12.3', validDays: 31 }), /invalid_validity/);
    await assert.rejects(publishPhoneReputation(db as never, { version: '2026.12.3', now: NOW }), /private_key_required/);
    const rsa = generateKeyPairSync('rsa', { modulusLength: 2048 }).privateKey;
    await assert.rejects(publishPhoneReputation(db as never, { ...base, version: '2026.12.3', privateKeyPEM: pem(rsa) }), /ed25519_key_required/);
    assert.equal(suggestNextVersion('2026.12.2', NOW), '2026.12.3');
    assert.equal(suggestNextVersion('2026.11.7', NOW), '2026.12.1');
    assert.equal(suggestNextVersion(null, NOW), '2026.12.1');
    assert.equal(suggestNextVersion('2027.01.4', NOW), '2027.01.5', 'never proposes a version lower than the latest');
  } finally { await db.close(); }
});

test('endpoints serve version, full document and the right update mode, and leave the historical routes alone', async () => {
  const db = await world();
  const app = buildApp(db as never);
  try {
    await pad(db);
    for (const url of ['version', 'download', 'updates']) assert.equal((await app.inject({ method: 'GET', url: `/api/v1/phone-reputation/${url}` })).statusCode, 503);
    await publishPhoneReputation(db as never, { version: '2026.12.1', now: NOW, privateKeyPEM: pem(privateKey) });
    await db.query('UPDATE phone_reputation SET score = 70 WHERE phone_number = $1', [A]);
    await publishPhoneReputation(db as never, { version: '2026.12.2', now: new Date(NOW.getTime() + DAY), privateKeyPEM: pem(privateKey) });

    const version = await app.inject({ method: 'GET', url: '/api/v1/phone-reputation/version' });
    assert.deepEqual([version.json().version, version.json().entryCount, version.json().deltaBases], ['2026.12.2', 42, ['2026.12.1']]);
    const etag = String(version.headers.etag);
    assert.equal((await app.inject({ method: 'GET', url: '/api/v1/phone-reputation/version', headers: { 'if-none-match': etag } })).statusCode, 304);

    const download = (await app.inject({ method: 'GET', url: '/api/v1/phone-reputation/download' })).json();
    assert.equal(download.version, '2026.12.2');
    checkSigned(download);

    const get = async (query: string) => (await app.inject({ method: 'GET', url: `/api/v1/phone-reputation/updates${query}` })).json();
    assert.equal((await get('?since=2026.12.2')).status, 'up_to_date');
    const delta = await get('?since=2026.12.1');
    assert.deepEqual([delta.status, delta.mode, delta.baseVersion], ['update_available', 'delta', '2026.12.1']);
    checkSigned(delta);
    assert.equal((await get('?since=2025.01.1')).mode, 'full');
    assert.equal((await get('')).mode, 'full');
    assert.equal((await app.inject({ method: 'GET', url: '/api/v1/phone-reputation/updates?since=bad' })).statusCode, 400);

    // Le document historique (/rules/*, app actuelle) n'est jamais remplacé par un document de réputation.
    assert.equal((await app.inject({ method: 'GET', url: '/api/v1/rules/version' })).statusCode, 503);
    assert.equal((await app.inject({ method: 'GET', url: '/api/v1/threats/updates' })).statusCode, 503);
  } finally { await app.close(); await db.close(); }
});

test('check/phone only calls a number malicious when verified; a lone report stays invisible; licences are respected', async () => {
  const db = await world();
  const app = buildApp(db as never);
  try {
    await seed(db, '+33199000020', { status: 'suspicious', score: 52, category: 'fake_parcel' });
    await seed(db, '+33199000021', { status: 'disputed', score: 60 });
    await db.query("INSERT INTO threat_phone_numbers (phone_number, country, threat_type, confidence, report_count, verification_status) VALUES ('+33199000099', 'FR', 'fraud', 90, 0, 'verified')");
    await db.query("INSERT INTO threat_sources (name, source_type, license, status) VALUES ('arcep-numbering', 'public_feed', 'LO', 'active')");
    await db.query("INSERT INTO phone_number_ranges (prefix, category, operator, source, dataset_version) VALUES ('+3319900', 'geographic', 'FRTE', 'arcep-numbering', 'test')");
    const check = async (phoneNumber: string) => (await app.inject({ method: 'POST', url: '/api/v1/check/phone', payload: { phoneNumber } })).json();

    const verified = await check(A);
    assert.deepEqual([verified.status, verified.reputationStatus, verified.confidence, verified.threatCategory, verified.numberCategory],
      ['malicious', 'verified_threat', 90, 'fake_bank_advisor', 'geographic']);
    assert.equal(verified.warning, 'caller_id_can_be_spoofed');
    assert.equal((await check('+33199000099')).status, 'malicious', 'the legacy curated list still works');

    const suspicious = await check('+33199000020');
    assert.deepEqual([suspicious.status, suspicious.reputationStatus, suspicious.confidence, suspicious.threatCategory], ['unknown', 'suspicious', 50, 'fake_parcel']);
    assert.equal((await check('+33199000021')).reputationStatus, 'disputed');
    for (const hidden of [C, D, E, F, G, I]) {
      const result = await check(hidden);
      assert.deepEqual([result.status, result.reputationStatus, result.confidence], ['unknown', 'unknown', null], hidden);
    }
    assert.equal((await check('+33612345678')).numberCategory, null);
  } finally { await app.close(); await db.close(); }
});
