import assert from 'node:assert/strict';
import { createHash, generateKeyPairSync } from 'node:crypto';
import { readFileSync, readdirSync } from 'node:fs';
import { test } from 'node:test';
import { PGlite } from '@electric-sql/pglite';
import { numberDetail } from '../src/admin/service.ts';
import { buildApp } from '../src/app.ts';
import { applyList, normalizePhone, parseList } from '../src/moderation/importList.ts';
import { unverifyNumber, verifyNumber } from '../src/moderation/service.ts';
import { publishPhoneReputation, selectPublishable } from '../src/rules/phoneRuleset.ts';

const dir = new URL('../src/db/migrations/', import.meta.url);
const migrations = readdirSync(dir).filter(n => n.endsWith('.sql')).sort().map(n => readFileSync(new URL(n, dir), 'utf8')).join('\n');
const NOW = new Date('2026-12-22T12:00:00Z');
const P = '+33199000001', Q = '+33199000002';

async function database() {
  const db = new PGlite();
  await db.exec(migrations);
  return db;
}

test('a human decision carries its category and internal reason, and only the category is published', async () => {
  const db = await database();
  try {
    await verifyNumber(db as never, P, 'romain', NOW, { category: 'investment_scam', note: 'appel de démarchage suivi d’une escroquerie' });
    const [entry] = await selectPublishable(db as never, { now: NOW, includeSuspicious: false });
    assert.equal(entry?.category, 'investment_scam');

    const detail = await numberDetail(db as never, P);
    assert.equal(detail?.moderatorCategory, 'investment_scam');
    assert.match(detail?.moderatorNote ?? '', /escroquerie/);
    assert.match(detail?.history[0]?.reason ?? '', /^moderator_verified: appel de démarchage/);

    const { privateKey } = generateKeyPairSync('ed25519');
    await publishPhoneReputation(db as never, { version: '2026.12.1', now: NOW, privateKeyPEM: privateKey.export({ type: 'pkcs8', format: 'pem' }).toString() });
    const payload = JSON.stringify((await db.query("SELECT payload FROM ruleset_versions WHERE channel = 'phone_reputation'")).rows);
    assert.equal(payload.includes('escroquerie'), false, 'the internal reason is never published');
    assert.equal(payload.includes('romain'), false, 'the moderator name is never published');
  } finally { await db.close(); }
});

test('without category the generic one is published, an unknown category is refused, and unverify clears both fields', async () => {
  const db = await database();
  try {
    await verifyNumber(db as never, P, 'romain', NOW);
    assert.equal((await selectPublishable(db as never, { now: NOW, includeSuspicious: false }))[0]?.category, 'other_suspicious');
    await assert.rejects(verifyNumber(db as never, Q, 'romain', NOW, { category: 'not_a_category' }), /invalid_category/);
    assert.equal((await db.query('SELECT 1 FROM phone_reputation WHERE phone_number = $1', [Q])).rows.length, 0, 'a refused decision leaves nothing behind');

    await verifyNumber(db as never, P, 'romain', NOW, { category: 'fake_parcel', note: 'colis' });
    await unverifyNumber(db as never, P, 'romain', NOW);
    const row = (await db.query('SELECT moderator_verified, moderator_category, moderator_note FROM phone_reputation WHERE phone_number = $1', [P])).rows[0];
    assert.deepEqual([row?.moderator_verified, row?.moderator_category, row?.moderator_note], [false, null, null]);
    assert.equal((await selectPublishable(db as never, { now: NOW, includeSuspicious: false })).length, 0);
  } finally { await db.close(); }
});

test('the admin route accepts a category and note on verify and refuses unknown categories', async () => {
  const db = await database();
  const token = 'admin-token-for-tests-0123456789';
  const app = buildApp(db as never, { adminTokenSha256: createHash('sha256').update(token).digest('hex') });
  const headers = { authorization: `Bearer ${token}`, 'x-admin-name': 'romain' };
  try {
    const url = `/admin/numbers/${encodeURIComponent(P)}/action`;
    assert.equal((await app.inject({ method: 'POST', url, headers, payload: { action: 'verify', category: 'nope' } })).statusCode, 400);
    assert.equal((await app.inject({ method: 'POST', url, headers, payload: { action: 'verify', category: 'fake_bank_advisor', note: 'faux conseiller' } })).statusCode, 204);
    const detail = (await app.inject({ method: 'GET', url: `/admin/numbers/${encodeURIComponent(P)}`, headers })).json();
    assert.deepEqual([detail.status, detail.moderatorCategory, detail.moderatorNote], ['verified_threat', 'fake_bank_advisor', 'faux conseiller']);
  } finally { await app.close(); await db.close(); }
});

test('phone numbers typed by a person are normalised, and short codes or malformed numbers are refused', () => {
  assert.equal(normalizePhone('06 12 34 56 78'), '+33612345678');
  assert.equal(normalizePhone('06.12.34.56.78'), '+33612345678');
  assert.equal(normalizePhone('0033612345678'), '+33612345678');
  assert.equal(normalizePhone('+33 6 12 34 56 78'), '+33612345678');
  assert.equal(normalizePhone('+447911123456'), '+447911123456');
  for (const bad of ['3949', '3939', '17', '112', '0612345', '061234567890', '+33012345678', 'abc', '']) assert.equal(normalizePhone(bad), null, bad);
});

test('list import: strict format, every rejection explained, simulation writes nothing, application records human decisions', async () => {
  const text = [
    '# commentaire ignoré',
    '',
    '06 12 34 56 78 ; fake_parcel ; SMS reçu le 20/12 avec faux lien de colis',
    '+33199000002;investment_scam;appel du 21/12, faux placement',
    '3949 ; fake_parcel ; code court',
    '0699000001 ; invented_category ; motif',
    '0699000002 ; silent_call ;',
    '0612345678 ; fake_parcel ; doublon du premier',
  ].join('\n');
  const { accepted, rejected } = parseList(text);
  assert.deepEqual(accepted.map(e => [e.line, e.phoneNumber, e.category]), [[3, '+33612345678', 'fake_parcel'], [4, '+33199000002', 'investment_scam']]);
  assert.deepEqual(rejected.map(r => [r.line, r.reason]), [[5, 'invalid_or_short_number'], [6, 'invalid_category'], [7, 'missing_reason'], [8, 'duplicate_in_file']]);

  const db = await database();
  try {
    assert.equal((await db.query('SELECT count(*)::int AS n FROM phone_reputation')).rows[0]?.n, 0, 'parsing alone writes nothing');
    assert.equal(await applyList(db as never, accepted, 'romain', NOW), 2);
    const published = await selectPublishable(db as never, { now: NOW, includeSuspicious: false });
    assert.deepEqual(published.map(e => [e.phoneNumber, e.category]), [['+33199000002', 'investment_scam'], ['+33612345678', 'fake_parcel']].sort());
  } finally { await db.close(); }
});
