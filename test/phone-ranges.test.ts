import assert from 'node:assert/strict';
import { generateKeyPairSync, sign, verify, createPublicKey } from 'node:crypto';
import { readFileSync, readdirSync } from 'node:fs';
import { test } from 'node:test';
import { PGlite } from '@electric-sql/pglite';
import { buildApp } from '../src/app.ts';
import { applyRanges, authorizeRangeReuse, parseBegonePlist, revokeRangeReuse, telemarketingPrefixSet } from '../src/moderation/importRanges.ts';
import { prepareRangesPayload, selectServableRanges, storeSignedRanges } from '../src/rules/rangesRuleset.ts';

const dir = new URL('../src/db/migrations/', import.meta.url);
const migrations = readdirSync(dir).filter(n => n.endsWith('.sql')).sort().map(n => readFileSync(new URL(n, dir), 'utf8')).join('\n');
const keys = generateKeyPairSync('ed25519');
const privateKey = keys.privateKey;
const publicPEM = keys.publicKey.export({ type: 'spki', format: 'pem' }).toString();
const plist = (rows: Array<[string, string]>) => `<plist><array>${rows.map(([n, t]) => `<dict><key>number</key><string>${n}</string><key>title</key><string>${t}</string></dict>`).join('')}</array></plist>`;
const src = { name: 'liste-test', url: 'https://exemple.test', license: 'Aucune licence publiée', provenance: 'test' };

async function setup() {
  const db = new PGlite();
  await db.exec(migrations);
  await db.query("INSERT INTO threat_sources (name, source_type, license, status) VALUES ('arcep-numbering', 'public_feed', 'Licence Ouverte', 'active')");
  await db.query("INSERT INTO phone_number_ranges (prefix, category, operator, source, dataset_version) VALUES ('+33162104', 'geographic', 'UBIC', 'arcep-numbering', 't'), ('+33159175', 'geographic', 'ONOF', 'arcep-numbering', 't')");
  const content = plist([['+33162######', 'Démarchage'], ['+33162104###', 'Ubicentrex (VOIP)'], ['+33159175###', 'OnOff (VOIP)'], ['+33999999###', 'Inconnu (VOIP)']]);
  const t = await telemarketingPrefixSet(db as never);
  await applyRanges(db as never, src, parseBegonePlist(content, t), content, t);
  const app = buildApp(db as never, { reportHmacKey: Buffer.alloc(32, 7) });
  return { db, app, close: async () => { await app.close(); await db.close(); } };
}
const publish = async (db: PGlite, version: string) => {
  const { canonical } = await prepareRangesPayload(db as never, version);
  return storeSignedRanges(db as never, { version, canonical, signature: sign(null, Buffer.from(canonical), privateKey).toString('base64'), publicKeyPEM: publicPEM });
};

test('without an administrator decision only the 12 ARCEP démarchage blocks are servable; third-party lists stay internal', async () => {
  const { db, close } = await setup();
  try {
    const ranges = await selectServableRanges(db as never);
    assert.equal(ranges.length, 12);
    assert.ok(ranges.every(r => r.basis === 'arcep_decision' && r.kind === 'telemarketing_block'));
  } finally { await close(); }
});

test('after the decision: ARCEP-confirmed VoIP ranges are served, unconfirmed ones are not; the decision is recorded; revocable', async () => {
  const { db, close } = await setup();
  try {
    await assert.rejects(authorizeRangeReuse(db as never, 'liste-test', 'romain', 'court'), /note_required/);
    assert.equal(await authorizeRangeReuse(db as never, 'liste-test', 'romain', "Décision de l'administrateur du 2026-12-23 : les plages servent la base de l'application"), 4);
    const ranges = await selectServableRanges(db as never);
    const prefixes = ranges.map(r => r.prefix);
    assert.ok(prefixes.includes('+33162104') && prefixes.includes('+33159175'));
    assert.ok(!prefixes.includes('+33999999'), 'range absent from ARCEP data is never served');
    assert.equal(ranges.filter(r => r.prefix === '+33162').length, 1, 'duplicates collapse, ARCEP basis wins');
    assert.equal(ranges.find(r => r.prefix === '+33162')!.basis, 'arcep_decision');
    const row = (await db.query("SELECT reuse_decided_by, reuse_note, reuse_decided_at FROM number_range_flags WHERE prefix = '+33159175'")).rows[0]!;
    assert.equal(row.reuse_decided_by, 'romain');
    assert.match(String(row.reuse_note), /Décision de l'administrateur/);
    assert.ok(row.reuse_decided_at instanceof Date);
    for (const r of ranges) assert.doesNotMatch(r.label, /fraud|arnaque|spam|escroc/i, 'neutral labels only');
    assert.match(ranges.find(r => r.kind === 'voip_range')!.label, /usage légitime possible/);
    await revokeRangeReuse(db as never, 'liste-test', 'romain');
    assert.equal((await selectServableRanges(db as never)).length, 12);
  } finally { await close(); }
});

test('signed publication: prepared offline, signed with the private key, verified before storing; tampering and replays rejected', async () => {
  const { db, app, close } = await setup();
  try {
    assert.equal((await app.inject({ method: 'GET', url: '/api/v1/phone-ranges/download' })).statusCode, 503);
    await authorizeRangeReuse(db as never, 'liste-test', 'romain', 'Décision de l\'administrateur : servir la base de l\'application');
    const first = await publish(db, '2026.12.1');
    assert.ok(first.ranges >= 14);
    const { canonical } = await prepareRangesPayload(db as never, '2026.12.2');
    const sig = sign(null, Buffer.from(canonical), privateKey).toString('base64');
    await assert.rejects(storeSignedRanges(db as never, { version: '2026.12.2', canonical: canonical.replace('"+33162"', '"+33163"'), signature: sig, publicKeyPEM: publicPEM }), /signature_invalid/);
    const other = generateKeyPairSync('ed25519').publicKey.export({ type: 'spki', format: 'pem' }).toString();
    await assert.rejects(storeSignedRanges(db as never, { version: '2026.12.2', canonical, signature: sig, publicKeyPEM: other }), /signature_invalid/);
    await assert.rejects(publish(db, '2026.12.1'), /version_not_greater/);
    await assert.rejects(storeSignedRanges(db as never, { version: '2026.12.3', canonical, signature: sig, publicKeyPEM: publicPEM }), /payload_mismatch|signature_invalid/);
    // téléchargement : document signé vérifiable par l'app, ETag respecté
    const res = await app.inject({ method: 'GET', url: '/api/v1/phone-ranges/download' });
    assert.equal(res.statusCode, 200);
    const doc = res.json();
    assert.equal(doc.payload.type, 'phone-ranges');
    assert.match(doc.checksum, /^[0-9a-f]{64}$/);
    assert.ok(verify(null, Buffer.from(JSON.stringify(sortKeys(doc.payload))), createPublicKey(publicPEM), Buffer.from(doc.signature, 'base64')));
    assert.equal((await app.inject({ method: 'GET', url: '/api/v1/phone-ranges/download', headers: { 'if-none-match': `"${doc.checksum}"` } })).statusCode, 304);
    const v = (await app.inject({ method: 'GET', url: '/api/v1/phone-ranges/version' })).json();
    assert.deepEqual(Object.keys(v).sort(), ['apiVersion', 'checksum', 'entryCount', 'expiresAt', 'publishedAt', 'version']);
    assert.ok(doc.payload.ranges.every((r: { label: string }) => !/fraud|arnaque|spam/i.test(r.label)));
  } finally { await close(); }
});
function sortKeys(v: unknown): unknown {
  if (Array.isArray(v)) return v.map(sortKeys);
  if (v && typeof v === 'object') return Object.fromEntries(Object.keys(v as object).sort().map(k => [k, sortKeys((v as Record<string, unknown>)[k])]));
  return v;
}

test('POST /api/v1/check/range: informational, never a report; v1 check/phone is unchanged', async () => {
  const { db, app, close } = await setup();
  try {
    await authorizeRangeReuse(db as never, 'liste-test', 'romain', 'Décision de l\'administrateur : servir la base de l\'application');
    const inside = (await app.inject({ method: 'POST', url: '/api/v1/check/range', payload: { phoneNumber: '+33162104555' } as never })).json();
    assert.equal(inside.rangeIsNotAReport, true);
    assert.equal(inside.inTelemarketingRange, true);
    assert.equal(inside.matches[0].prefix, '+33162104');
    const voip = (await app.inject({ method: 'POST', url: '/api/v1/check/range', payload: { phoneNumber: '+33159175000' } as never })).json();
    assert.equal(voip.inTelemarketingRange, false);
    assert.equal(voip.matches[0].kind, 'voip_range');
    const none = (await app.inject({ method: 'POST', url: '/api/v1/check/range', payload: { phoneNumber: '+33612345678' } as never })).json();
    assert.deepEqual(none.matches, []);
    assert.equal((await app.inject({ method: 'POST', url: '/api/v1/check/range', payload: { phoneNumber: 'abc' } as never })).statusCode, 400);
    const v1 = (await app.inject({ method: 'POST', url: '/api/v1/check/phone', payload: { phoneNumber: '+33162104555' } as never })).json();
    assert.equal(v1.status, 'unknown');
    assert.deepEqual(Object.keys(v1).sort(), ['apiVersion', 'confidence', 'lastSeenAt', 'numberCategory', 'reputationStatus', 'source', 'status', 'threatCategory', 'warning']);
    assert.equal((await db.query('SELECT count(*)::int AS n FROM phone_reputation')).rows[0]!.n, 0);
  } finally { await close(); }
});
