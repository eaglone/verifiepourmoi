import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { readFileSync, readdirSync } from 'node:fs';
import { test } from 'node:test';
import { PGlite } from '@electric-sql/pglite';
import { buildApp } from '../src/app.ts';
import { applyRanges, lookupRangeFlags, parseBegonePlist, parseNoPhoneSpam, rangeContextOf, telemarketingPrefixSet } from '../src/moderation/importRanges.ts';
import { refreshReputation } from '../src/reputation/store.ts';

const dir = new URL('../src/db/migrations/', import.meta.url);
const migrations = readdirSync(dir).filter(n => n.endsWith('.sql')).sort().map(n => readFileSync(new URL(n, dir), 'utf8')).join('\n');
const TOKEN = 'test-admin-token-0123456789abcdef';
const auth = { authorization: `Bearer ${TOKEN}` };
const src = { name: 'liste-test', url: 'https://exemple.test', license: 'Aucune licence publiée', provenance: 'test' };

const plist = (rows: Array<[string, string]>) => `<?xml version="1.0"?><plist version="1.0"><array>${rows.map(([n, t]) => `<dict><key>addNational</key><string>true</string><key>category</key><string>0</string><key>number</key><string>${n}</string><key>title</key><string>${t}</string></dict>`).join('')}</array></plist>`;

async function setup() {
  const db = new PGlite();
  await db.exec(migrations);
  await db.query("INSERT INTO threat_sources (name, source_type, license, status) VALUES ('arcep-numbering', 'public_feed', 'Licence Ouverte', 'active')");
  await db.query("INSERT INTO phone_number_ranges (prefix, category, operator, source, dataset_version) VALUES ('+3316210', 'geographic', 'UBIC', 'arcep-numbering', 't'), ('+33159175', 'geographic', 'ONOF', 'arcep-numbering', 't')");
  const app = buildApp(db as never, { adminTokenSha256: createHash('sha256').update(TOKEN).digest('hex'), reportHmacKey: Buffer.alloc(32, 7) });
  return { db, app, close: async () => { await app.close(); await db.close(); } };
}

test('Begone plist: wildcard patterns become prefixes, VoIP and démarchage blocks are classified, malformed rows rejected', async () => {
  const { db, close } = await setup();
  try {
    const t = await telemarketingPrefixSet(db as never);
    const r = parseBegonePlist(plist([['+33162######', 'Démarchage'], ['+33159175###', 'OnOff (VOIP)'], ['+3315931####', 'OnOff (VOIP)'], ['+33162104###', 'Ubicentrex (VOIP)'], ['+33162#####', 'Trop court'], ['abc', 'x'], ['+33<script>', 'x']]), t);
    assert.deepEqual(r.ranges.map(x => [x.prefix, x.kind, x.operator]), [
      ['+33162', 'telemarketing_block', 'Démarchage'], ['+33159175', 'voip_range', 'OnOff'], ['+3315931', 'voip_range', 'OnOff'], ['+33162104', 'voip_range', 'Ubicentrex'],
    ]);
    assert.equal(r.rejected.length, 3);
  } finally { await close(); }
});

test('NoPhoneSpam list (also read from an HTML page): ranges inside démarchage blocks are allocations, others are VoIP ranges', async () => {
  const { db, close } = await setup();
  try {
    const t = await telemarketingPrefixSet(db as never);
    const html = '<div id="LC1">+3316200____: Manifone 1</div><div id="LC2">+33189375___: Infinivox 18</div><div>+3316214____: Get &amp; Go 1</div><div>+3316200____: Manifone 1</div>';
    const r = parseNoPhoneSpam(html, t);
    assert.equal(r.ranges.length, 3, 'duplicates removed');
    assert.deepEqual(r.ranges.map(x => [x.prefix, x.kind, x.operator]), [['+3316200', 'telemarketing_allocation', 'Manifone'], ['+33189375', 'voip_range', 'Infinivox'], ['+3316214', 'telemarketing_allocation', 'Get & Go']]);
  } finally { await close(); }
});

test('import is internal-only: source disabled and unlicensed, ranges recorded with ARCEP cross-check, idempotent', async () => {
  const { db, close } = await setup();
  try {
    const t = await telemarketingPrefixSet(db as never);
    const content = plist([['+33162104###', 'Ubicentrex (VOIP)'], ['+33159175###', 'OnOff (VOIP)'], ['+33999999###', 'Inconnu (VOIP)']]);
    const first = await applyRanges(db as never, src, parseBegonePlist(content, t), content, t);
    assert.equal(first.written, 3);
    assert.equal(first.arcepConfirmed, 2);
    assert.equal(first.notInArcep, 1);
    const again = await applyRanges(db as never, src, parseBegonePlist(content, t), content, t);
    assert.equal(again.written, 3);
    assert.equal((await db.query('SELECT count(*)::int AS n FROM number_range_flags')).rows[0]!.n, 3);
    const source = (await db.query("SELECT enabled, license_validated, redistribution_allowed FROM threat_sources WHERE name = 'liste-test'")).rows[0]!;
    assert.deepEqual([source.enabled, source.license_validated, source.redistribution_allowed], [false, false, false]);
    assert.equal((await db.query("SELECT count(*)::int AS n FROM number_range_flags WHERE reuse_status <> 'internal_only'")).rows[0]!.n, 0);
  } finally { await close(); }
});

test('a range never creates a reputation, a score or a v1 response change; it only adds admin context', async () => {
  const { db, app, close } = await setup();
  try {
    const t = await telemarketingPrefixSet(db as never);
    const content = plist([['+33162######', 'Démarchage']]);
    await applyRanges(db as never, src, parseBegonePlist(content, t), content, t);
    const phone = '+33162000001';
    assert.equal((await db.query('SELECT count(*)::int AS n FROM phone_reputation')).rows[0]!.n, 0);
    const before = (await app.inject({ method: 'POST', url: '/api/v1/check/phone', payload: { phoneNumber: phone } as never })).json();
    assert.equal(before.status, 'unknown');
    assert.equal(before.reputationStatus, 'unknown');
    assert.deepEqual(Object.keys(before).sort(), ['apiVersion', 'confidence', 'lastSeenAt', 'numberCategory', 'reputationStatus', 'source', 'status', 'threatCategory', 'warning']);
    // un signalement unique dans une plage de démarchage : statut « reported », score identique à celui hors plage
    const insert = (n: string) => db.query("INSERT INTO phone_reports (phone_number, category, approximate_date, consent, installation_hash, tracking_token_hash) VALUES ($1, 'commercial_solicitation', current_date, TRUE, $2, $2)", [n, 'a'.repeat(64)]);
    await insert(phone); await insert('+33199000001');
    await refreshReputation(db as never, phone); await refreshReputation(db as never, '+33199000001');
    const inside = (await db.query('SELECT status, score, range_flag FROM phone_reputation WHERE phone_number = $1', [phone])).rows[0]!;
    const outside = (await db.query('SELECT status, score, range_flag FROM phone_reputation WHERE phone_number = $1', ['+33199000001'])).rows[0]!;
    assert.equal(inside.status, 'reported');
    assert.equal(inside.score, outside.score, 'range context does not change the score');
    assert.equal(inside.range_flag, 'telemarketing_block');
    assert.equal(outside.range_flag, null);
  } finally { await close(); }
});

test('admin: number detail and dashboard expose the range context (internal only); lookup picks the most specific range', async () => {
  const { db, app, close } = await setup();
  try {
    const t = await telemarketingPrefixSet(db as never);
    const content = plist([['+33162######', 'Démarchage'], ['+33162104###', 'Ubicentrex (VOIP)']]);
    await applyRanges(db as never, src, parseBegonePlist(content, t), content, t);
    const flags = await lookupRangeFlags(db as never, '+33162104555');
    assert.equal(flags[0]!.prefix, '+33162104');
    assert.equal(rangeContextOf(flags), 'telemarketing_block');
    assert.equal(rangeContextOf([{ kind: 'voip_range', inTelemarketingBlock: false }]), 'voip_range');
    assert.equal(rangeContextOf([]), null);
    await db.query("INSERT INTO phone_reports (phone_number, category, approximate_date, consent, installation_hash, tracking_token_hash) VALUES ('+33162104555', 'phishing', current_date, TRUE, $1, $1)", ['b'.repeat(64)]);
    await refreshReputation(db as never, '+33162104555');
    const detail = (await app.inject({ method: 'GET', url: '/admin/numbers/+33162104555', headers: auth })).json();
    assert.equal(detail.rangeFlags.length, 2);
    const d = (await app.inject({ method: 'GET', url: '/admin/dashboard', headers: auth })).json();
    assert.deepEqual(d.numberRanges.flaggedByLists, { total: 2, telemarketing: 1, voip: 1, reuse: 'internal_only' });
  } finally { await close(); }
});
