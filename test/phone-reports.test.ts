import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { PGlite } from '@electric-sql/pglite';
import { buildApp } from '../src/app.ts';
import { moderateReport, verifyNumber, addException, listPending } from '../src/moderation/service.ts';
import { submitPhoneReport } from '../src/reports/phoneReports.ts';
import { runPhoneRetention } from '../src/retention/phone.ts';

const names = ['001_init.sql', '002_privacy_and_retention.sql', '003_phone_reputation.sql', '004_phone_reports.sql', '005_sources_and_sync.sql', '006_moderator_category.sql', '008_phone_db_v2.sql', '009_range_flags.sql', '010_phone_ranges_channel.sql'];
const secret = Buffer.alloc(32, 7);
const today = new Date().toISOString().slice(0, 10);
const daysFromNow = (n: number) => new Date(Date.now() + n * 86_400_000).toISOString().slice(0, 10);
const inst = (n: number) => `00000000-0000-0000-0000-${String(n).padStart(12, '0')}`;
const phone = (n: number) => `+3319900${String(n).padStart(4, '0')}`;

async function setup() {
  const db = new PGlite();
  for (const name of names) await db.exec(readFileSync(new URL(`../src/db/migrations/${name}`, import.meta.url), 'utf8'));
  const app = buildApp(db as never, { reportHmacKey: secret });
  return { db, app };
}
type App = Awaited<ReturnType<typeof setup>>['app'];
const body = (over: Record<string, unknown> = {}) => ({
  phoneNumber: phone(1), category: 'fake_parcel', approximateDate: today, consent: true, installationId: inst(1), ...over,
});
const post = (app: App, payload: unknown) => app.inject({ method: 'POST', url: '/api/v1/reports/phone', payload: payload as object });
const reputation = async (db: PGlite, number: string) =>
  (await db.query<{ status: string; score: number; campaign_suspected: boolean }>('SELECT status, score, campaign_suspected FROM phone_reputation WHERE phone_number = $1', [number])).rows[0];

test('a valid report is stored as pending, pseudonymised and trackable with its one-time token', async () => {
  const { db, app } = await setup();
  try {
    const res = await post(app, body({ comment: '  Faux   colis\u0000  reçu ' }));
    assert.equal(res.statusCode, 202);
    const json = res.json();
    assert.equal(json.status, 'pending_verification');
    const row = (await db.query<{ installation_hash: string; comment: string; comment_status: string; status: string }>('SELECT * FROM phone_reports')).rows[0]!;
    assert.equal(row.status, 'pending_verification');
    assert.equal(row.comment, 'Faux colis reçu');
    assert.equal(row.comment_status, 'pending');
    assert.match(row.installation_hash, /^[0-9a-f]{64}$/);
    assert.ok(!JSON.stringify(row).includes(inst(1)), 'raw installation id must never be stored');
    const ok = await app.inject({ method: 'GET', url: `/api/v1/reports/${json.id}/status`, headers: { authorization: `Bearer ${json.trackingToken}` } });
    assert.equal(ok.statusCode, 200);
    assert.deepEqual(Object.keys(ok.json()).sort(), ['apiVersion', 'receivedAt', 'status']);
    for (const headers of [{ authorization: `Bearer ${'0'.repeat(64)}` }, {}]) {
      assert.equal((await app.inject({ method: 'GET', url: `/api/v1/reports/${json.id}/status`, headers })).statusCode, 404);
    }
  } finally { await app.close(); await db.close(); }
});

test('strict validation rejects owner names, missing consent, bad numbers, bad categories and implausible dates', async () => {
  const { db, app } = await setup();
  try {
    const bad: Record<string, unknown>[] = [
      body({ ownerName: 'Jean Dupont' }), body({ consent: false }), { ...body(), consent: undefined },
      body({ phoneNumber: '0612345678' }), body({ category: 'unknown_kind' }), body({ installationId: 'short' }),
      body({ approximateDate: daysFromNow(5) }), body({ approximateDate: daysFromNow(-200) }), body({ approximateDate: '2026-13-45' }),
      body({ comment: 'x'.repeat(501) }),
    ];
    for (const payload of bad) assert.equal((await post(app, payload)).statusCode, 400, JSON.stringify(payload).slice(0, 80));
    assert.equal((await db.query('SELECT 1 FROM phone_reports')).rows.length, 0);
  } finally { await app.close(); await db.close(); }
});

test('the same installation reporting the same number twice in a day is deduplicated', async () => {
  const { db, app } = await setup();
  try {
    assert.equal((await post(app, body())).json().status, 'pending_verification');
    const again = await post(app, body());
    assert.equal(again.statusCode, 202);
    assert.equal(again.json().status, 'already_received');
    assert.equal((await db.query('SELECT 1 FROM phone_reports')).rows.length, 1);
  } finally { await app.close(); await db.close(); }
});

test('one installation is limited to 6 reports per hour', async () => {
  const { db, app } = await setup();
  try {
    for (let i = 1; i <= 6; i++) assert.equal((await post(app, body({ phoneNumber: phone(i) }))).statusCode, 202);
    assert.equal((await post(app, body({ phoneNumber: phone(7) }))).statusCode, 429);
    assert.equal((await db.query('SELECT 1 FROM phone_reports')).rows.length, 6);
  } finally { await app.close(); await db.close(); }
});

test('a single report only makes a number "reported"; three independent ones make it "suspicious", never verified', async () => {
  const { db, app } = await setup();
  try {
    await post(app, body({ installationId: inst(1) }));
    assert.equal((await reputation(db, phone(1)))?.status, 'reported');
    await post(app, body({ installationId: inst(2) }));
    await post(app, body({ installationId: inst(3) }));
    const row = await reputation(db, phone(1));
    assert.equal(row?.status, 'suspicious');
    assert.equal(row?.campaign_suspected, false);
  } finally { await app.close(); await db.close(); }
});

test('a burst from brand-new installations is flagged as a campaign and frozen at "reported"', async () => {
  const { db, app } = await setup();
  try {
    for (let i = 1; i <= 5; i++) assert.equal((await post(app, body({ installationId: inst(i) }))).statusCode, 202);
    const row = await reputation(db, phone(1));
    assert.equal(row?.campaign_suspected, true);
    assert.equal(row?.status, 'reported');
  } finally { await app.close(); await db.close(); }
});

test('reports on a known legitimate number are silently discarded with an identical response', async () => {
  const { db, app } = await setup();
  try {
    await addException(db as never, phone(1), 'service public', 'tester');
    const res = await post(app, body());
    assert.equal(res.statusCode, 202);
    assert.equal(res.json().status, 'pending_verification');
    assert.equal((await db.query<{ status: string }>('SELECT status FROM phone_reports')).rows[0]?.status, 'discarded');
    assert.equal(await reputation(db, phone(1)), undefined);
    const status = await app.inject({ method: 'GET', url: `/api/v1/reports/${res.json().id}/status`, headers: { authorization: `Bearer ${res.json().trackingToken}` } });
    assert.equal(status.json().status, 'closed');
  } finally { await app.close(); await db.close(); }
});

test('moderation: accepting a report does not verify the number; only a human verification does; rejected comments are erased', async () => {
  const { db, app } = await setup();
  try {
    await post(app, body({ comment: 'appel suspect' }));
    const [pending] = await listPending(db as never);
    assert.equal(pending?.comment, 'appel suspect');
    await moderateReport(db as never, pending!.id, 'accept', 'tester');
    assert.equal((await reputation(db, phone(1)))?.status, 'reported');
    await moderateReport(db as never, pending!.id, 'reject_comment', 'tester', 'données personnelles');
    const stored = (await db.query<{ comment: string | null; comment_status: string }>('SELECT comment, comment_status FROM phone_reports')).rows[0];
    assert.deepEqual(stored, { comment: null, comment_status: 'rejected' });
    await verifyNumber(db as never, phone(1), 'tester');
    const row = await reputation(db, phone(1));
    assert.equal(row?.status, 'verified_threat');
    assert.ok((row?.score ?? 0) >= 85);
    const history = (await db.query<{ actor: string }>("SELECT actor FROM phone_reputation_history WHERE new_status = 'verified_threat'")).rows;
    assert.deepEqual(history, [{ actor: 'moderator:tester' }]);
  } finally { await app.close(); await db.close(); }
});

test('retention deletes stale pending reports and clears old comments, and is idempotent', async () => {
  const { db, app } = await setup();
  try {
    const old = new Date(Date.now() - 100 * 86_400_000);
    const input = { phoneNumber: phone(1), category: 'fake_parcel' as const, approximateDate: today, comment: 'ancien', installationId: inst(1) };
    await submitPhoneReport(db as never, secret, input, old);
    await submitPhoneReport(db as never, secret, { ...input, phoneNumber: phone(2), installationId: inst(2) }, old);
    const id = (await db.query<{ id: string }>('SELECT id FROM phone_reports WHERE phone_number = $1', [phone(2)])).rows[0]!.id;
    await moderateReport(db as never, id, 'accept', 'tester', undefined, old);
    const result = await runPhoneRetention(db as never);
    assert.equal(result.reportsDeleted, 1);
    assert.equal(result.commentsCleared, 1);
    assert.equal((await db.query('SELECT 1 FROM phone_reports')).rows.length, 1);
    const again = await runPhoneRetention(db as never);
    assert.equal(again.reportsDeleted, 0);
    assert.equal(again.commentsCleared, 0);
  } finally { await app.close(); await db.close(); }
});
