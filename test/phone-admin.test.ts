import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { readFileSync, readdirSync } from 'node:fs';
import { test } from 'node:test';
import { PGlite } from '@electric-sql/pglite';
import { csvCell } from '../src/admin/service.ts';
import { buildApp } from '../src/app.ts';
import { phoneHelp } from '../src/content/phoneHelp.ts';
import { disabledConnectors } from '../src/sources/disabledConnectors.ts';
import type { LockProvider } from '../src/worker/lock.ts';
import { runSync } from '../src/worker/sync.ts';

const dir = new URL('../src/db/migrations/', import.meta.url);
const migrations = readdirSync(dir).filter(n => n.endsWith('.sql')).sort().map(n => readFileSync(new URL(n, dir), 'utf8')).join('\n');
const TOKEN = 'test-admin-token-0123456789abcdef';
const hash = createHash('sha256').update(TOKEN).digest('hex');
const auth = { authorization: `Bearer ${TOKEN}`, 'x-admin-name': 'romain' };
const A = '+33199000001', B = '+33199000003';
const freeLock: LockProvider = { tryAcquire: async () => async () => undefined };

async function setup(adminTokenSha256: string | undefined | null = hash) {
  const db = new PGlite();
  await db.exec(migrations);
  const app = buildApp(db as never, { adminTokenSha256: adminTokenSha256 ?? undefined });
  return { db, app, close: async () => { await app.close(); await db.close(); } };
}
const seedVerified = (db: PGlite, phone: string) => db.query(
  `INSERT INTO phone_reputation (phone_number, status, score, dominant_category, moderator_verified, first_seen_at, last_seen_at, expires_at)
   VALUES ($1, 'verified_threat', 90, 'fake_bank_advisor', TRUE, now() - INTERVAL '1 day', now() - INTERVAL '1 day', now() + INTERVAL '60 days')`, [phone]);

test('admin routes do not exist unless a token hash is configured', async () => {
  const { app, close } = await setup(null);
  try {
    assert.equal((await app.inject({ method: 'GET', url: '/admin/dashboard', headers: auth })).statusCode, 404);
  } finally { await close(); }
});

test('admin routes require the exact token, and repeated failures are throttled', async () => {
  const { app, close } = await setup();
  try {
    assert.equal((await app.inject({ method: 'GET', url: '/admin/dashboard' })).statusCode, 401);
    assert.equal((await app.inject({ method: 'GET', url: '/admin/dashboard', headers: { authorization: 'Bearer wrong' } })).statusCode, 401);
    assert.equal((await app.inject({ method: 'GET', url: '/admin/dashboard', headers: { authorization: `Basic ${TOKEN}` } })).statusCode, 401);
    assert.equal((await app.inject({ method: 'GET', url: '/admin/dashboard', headers: auth })).statusCode, 200);
    for (let i = 0; i < 10; i++) await app.inject({ method: 'GET', url: '/admin/dashboard', headers: { authorization: 'Bearer nope' } });
    assert.equal((await app.inject({ method: 'GET', url: '/admin/dashboard', headers: auth })).statusCode, 429, 'even the right token waits once the IP is throttled');
  } finally { await close(); }
  await assert.rejects(async () => { const { close: c } = await setup('not-a-hash'); await c(); }, /SHA-256/);
});

test('the dashboard reports real counts only: an empty database shows zeros and no fabricated data', async () => {
  const { app, db, close } = await setup();
  try {
    const empty = (await app.inject({ method: 'GET', url: '/admin/dashboard', headers: auth })).json();
    assert.deepEqual([empty.numbersByStatus, empty.reports.total, empty.openDisputes, empty.published, empty.lastSyncAt, empty.sources], [{}, 0, 0, null, null, []]);
    await seedVerified(db, A);
    const filled = (await app.inject({ method: 'GET', url: '/admin/dashboard', headers: auth })).json();
    assert.deepEqual([filled.numbersByStatus, filled.flags.moderatorVerified], [{ verified_threat: 1 }, 1]);
  } finally { await close(); }
});

test('moderation through the API: one report is never enough, a human decision is, and everything is traced', async () => {
  const { app, db, close } = await setup();
  try {
    const today = new Date().toISOString().slice(0, 10);
    const sent = await app.inject({ method: 'POST', url: '/api/v1/reports/phone', payload: {
      phoneNumber: B, category: 'fake_bank_advisor', approximateDate: today, comment: 'faux conseiller', consent: true, installationId: 'install-aaaaaaaaaaaaaaaa',
    } });
    assert.equal(sent.statusCode, 202);
    const id = sent.json().id as string;
    const pending = (await app.inject({ method: 'GET', url: '/admin/reports/pending', headers: auth })).json().reports;
    assert.deepEqual(pending.map((r: { id: string; comment: string }) => [r.id, r.comment]), [[id, 'faux conseiller']]);

    assert.equal((await app.inject({ method: 'POST', url: `/admin/reports/${id}/moderate`, headers: auth, payload: { decision: 'accept' } })).statusCode, 200);
    let detail = (await app.inject({ method: 'GET', url: `/admin/numbers/${encodeURIComponent(B)}`, headers: auth })).json();
    assert.notEqual(detail.status, 'verified_threat', 'a single accepted report never makes a number a verified threat');

    assert.equal((await app.inject({ method: 'POST', url: `/admin/numbers/${encodeURIComponent(B)}/action`, headers: auth, payload: { action: 'verify' } })).statusCode, 204);
    detail = (await app.inject({ method: 'GET', url: `/admin/numbers/${encodeURIComponent(B)}`, headers: auth })).json();
    assert.equal(detail.status, 'verified_threat');
    assert.equal(detail.history[0].actor, 'moderator:api:romain');
    assert.equal(JSON.stringify(detail).includes('installation'), false, 'no installation identifier leaks to the admin view');

    assert.equal((await app.inject({ method: 'POST', url: `/admin/numbers/${encodeURIComponent(B)}/action`, headers: auth, payload: { action: 'delete-everything' } })).statusCode, 400);
    assert.equal((await app.inject({ method: 'POST', url: `/admin/numbers/${encodeURIComponent(B)}/action`, headers: auth, payload: { action: 'quarantine' } })).statusCode, 204);
    assert.equal((await db.query('SELECT quarantined FROM phone_reputation WHERE phone_number = $1', [B])).rows[0]?.quarantined, true);
    assert.equal((await app.inject({ method: 'GET', url: '/admin/numbers/%2B33199009999', headers: auth })).statusCode, 404);
  } finally { await close(); }
});

test('a dispute removes the number from what is published; an accepted one clears the human decision for good', async () => {
  const { app, db, close } = await setup();
  try {
    await seedVerified(db, A);
    const csvBefore = (await app.inject({ method: 'GET', url: '/admin/export/phones.csv', headers: auth })).body;
    assert.match(csvBefore, new RegExp(`^phone_number,status,category,confidence,last_seen_at\\n\\${A},verified_threat,fake_bank_advisor,90,`));

    const opened = await app.inject({ method: 'POST', url: '/admin/disputes', headers: auth, payload: { phoneNumber: A } });
    assert.equal(opened.statusCode, 201);
    const id = opened.json().id as string;
    assert.equal((await app.inject({ method: 'GET', url: '/admin/export/phones.csv', headers: auth })).body.includes(A), false);
    assert.equal((await db.query('SELECT status FROM phone_reputation WHERE phone_number = $1', [A])).rows[0]?.status, 'disputed');
    assert.equal((await app.inject({ method: 'GET', url: '/admin/disputes', headers: auth })).json().disputes.length, 1);

    assert.equal((await app.inject({ method: 'POST', url: `/admin/disputes/${id}/resolve`, headers: auth, payload: { outcome: 'accepted', note: 'numéro légitime' } })).statusCode, 200);
    const row = (await db.query('SELECT status, moderator_verified FROM phone_reputation WHERE phone_number = $1', [A])).rows[0];
    assert.notEqual(row?.status, 'verified_threat');
    assert.equal(row?.moderator_verified, false);
    assert.equal((await db.query('SELECT 1 FROM phone_exceptions WHERE phone_number = $1', [A])).rows.length, 1);
    assert.equal((await app.inject({ method: 'POST', url: `/admin/disputes/${id}/resolve`, headers: auth, payload: { outcome: 'accepted', note: 'encore' } })).statusCode, 404);
    assert.equal((await app.inject({ method: 'GET', url: '/admin/disputes', headers: auth })).json().disputes.length, 0);
  } finally { await close(); }
});

test('a rejected dispute resumes normal evaluation and keeps the human decision', async () => {
  const { app, db, close } = await setup();
  try {
    await seedVerified(db, A);
    const id = (await app.inject({ method: 'POST', url: '/admin/disputes', headers: auth, payload: { phoneNumber: A } })).json().id as string;
    assert.equal((await app.inject({ method: 'POST', url: `/admin/disputes/${id}/resolve`, headers: auth, payload: { outcome: 'rejected', note: 'preuves suffisantes' } })).statusCode, 200);
    assert.equal((await db.query('SELECT status FROM phone_reputation WHERE phone_number = $1', [A])).rows[0]?.status, 'verified_threat');
  } finally { await close(); }
});

test('CSV export contains only publishable data and never executes as a spreadsheet formula', async () => {
  assert.equal(csvCell('=HYPERLINK("x")'), `"'=HYPERLINK(""x"")"`);
  assert.equal(csvCell('@cmd'), "'@cmd");
  assert.equal(csvCell('-1+2'), "'-1+2");
  assert.equal(csvCell(-5), '-5');
  assert.equal(csvCell('a,b'), '"a,b"');
  const { app, db, close } = await setup();
  try {
    await seedVerified(db, A);
    await db.query("INSERT INTO phone_reputation (phone_number, status, score) VALUES ($1, 'reported', 20)", [B]);
    const body = (await app.inject({ method: 'GET', url: '/admin/export/phones.csv', headers: auth })).body;
    assert.deepEqual(body.trim().split('\n').map(l => l.split(',')[0]), ['phone_number', A]);
    const suspicious = (await app.inject({ method: 'GET', url: '/admin/export/phones.csv?includeSuspicious=true', headers: auth })).body;
    assert.equal(suspicious.includes(B), false, "a merely 'reported' number is never exported");
  } finally { await close(); }
});

test('static help lists reporting channels and advice only: no phone number, no invented API', () => {
  assert.deepEqual(phoneHelp.reportChannels.map(c => c.id), ['33700', 'cybermalveillance', 'pharos']);
  assert.ok(phoneHelp.reportChannels.every(c => c.url.startsWith('https://')));
  assert.equal(/\+\d{6,}/.test(JSON.stringify(phoneHelp)), false);
});

test('GET /phone-help serves the static content', async () => {
  const { app, close } = await setup(null);
  try {
    const response = await app.inject({ method: 'GET', url: '/api/v1/phone-help' });
    assert.equal(response.statusCode, 200);
    assert.deepEqual(response.json().reportChannels.map((c: { id: string }) => c.id), ['33700', 'cybermalveillance', 'pharos']);
  } finally { await close(); }
});

test('commercial connectors are registered but inert: disabled, unlicensed, no network call', async () => {
  const db = new PGlite();
  await db.exec(migrations);
  try {
    let calls = 0;
    const report = await runSync({
      db: db as never, connectors: disabledConnectors(), lock: freeLock, now: new Date('2026-12-22T12:00:00Z'), trigger: 'manual',
      fetchImpl: (async () => { calls++; return new Response('x'); }) as typeof fetch,
    });
    assert.deepEqual(report.sources.map(s => [s.source, s.outcome, s.reason]), [['tellows', 'skipped', 'disabled'], ['telcheck', 'skipped', 'disabled'], ['callcontrol', 'skipped', 'disabled']]);
    assert.equal(calls, 0);
    const rows = (await db.query('SELECT name, enabled, license_validated, redistribution_allowed FROM threat_sources ORDER BY name')).rows;
    assert.deepEqual(rows.map(r => [r.name, r.enabled, r.license_validated, r.redistribution_allowed]), [
      ['callcontrol', false, false, false], ['telcheck', false, false, false], ['tellows', false, false, false],
    ]);
    // Même si quelqu'un les active par erreur sans licence validée, ils restent bloqués.
    await db.query('UPDATE threat_sources SET enabled = TRUE');
    const again = await runSync({ db: db as never, connectors: disabledConnectors(), lock: freeLock, now: new Date('2026-12-22T18:00:00Z'), trigger: 'manual', fetchImpl: fetch });
    assert.ok(again.sources.every(s => s.outcome === 'skipped' && s.reason === 'license_not_validated'));
  } finally { await db.close(); }
});
