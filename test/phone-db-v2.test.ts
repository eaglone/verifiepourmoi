import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { readFileSync, readdirSync } from 'node:fs';
import { test } from 'node:test';
import { PGlite } from '@electric-sql/pglite';
import { buildApp } from '../src/app.ts';
import { computeReputation, categorySeverity, type ExternalSignal, type ReportSignal } from '../src/reputation/engine.ts';
import { refreshReputation } from '../src/reputation/store.ts';
import { reportCategories, phoneCategories, toPublishedCategory } from '../src/reports/phoneReports.ts';
import { SyncError, type SourceConnector } from '../src/sources/types.ts';
import type { LockProvider } from '../src/worker/lock.ts';
import { notifyPendingAlerts, raiseAlert } from '../src/worker/alerts.ts';
import { runSync } from '../src/worker/sync.ts';

const dir = new URL('../src/db/migrations/', import.meta.url);
const migrations = readdirSync(dir).filter(n => n.endsWith('.sql')).sort().map(n => readFileSync(new URL(n, dir), 'utf8')).join('\n');
const TOKEN = 'test-admin-token-0123456789abcdef';
const auth = { authorization: `Bearer ${TOKEN}`, 'x-admin-name': 'romain' };
const freeLock: LockProvider = { tryAcquire: async () => async () => undefined };
const now = new Date('2026-12-23T12:00:00Z');
const day = (n: number) => new Date(now.getTime() - n * 86_400_000);
const rep = (id: string, ageDays = 1, category = 'fake_parcel'): ReportSignal => ({ installationHash: id.padEnd(64, '0'), category, createdAt: day(ageDays) });
const ext = (confidence: number, over: Partial<ExternalSignal> = {}): ExternalSignal => ({ confidence, category: 'fraud', lastSeenAt: day(1), expiresAt: new Date(now.getTime() + 30 * 86_400_000), usable: true, ...over });
const base = { now, reports: [], external: [], moderatorVerified: false, isException: false, hasOpenDispute: false, campaignSuspected: false, quarantined: false };

async function setup() {
  const db = new PGlite();
  await db.exec(migrations);
  const app = buildApp(db as never, { adminTokenSha256: createHash('sha256').update(TOKEN).digest('hex'), reportHmacKey: Buffer.alloc(32, 7) });
  return { db, app, close: async () => { await app.close(); await db.close(); } };
}
const inst = (n: number) => `00000000-0000-0000-0000-${String(n).padStart(12, '0')}`;
const today = new Date().toISOString().slice(0, 10);

// ---------------------------------------------------------------- algorithme
test('a single report never qualifies a number; an unknown number is never reliable and has no confidence', () => {
  const one = computeReputation({ ...base, reports: [rep('a')] });
  assert.equal(one.status, 'reported');
  assert.notEqual(one.status, 'verified_threat');
  const none = computeReputation(base);
  assert.equal(none.status, 'unknown');
  assert.equal(none.confidence, 0);
  assert.equal(none.score, 0);
});

test('severity: bank-advisor reports weigh more than abusive telemarketing', () => {
  const bank = computeReputation({ ...base, reports: [rep('a', 1, 'fake_bank_advisor'), rep('b', 1, 'fake_bank_advisor')] });
  const marketing = computeReputation({ ...base, reports: [rep('a', 1, 'commercial_solicitation'), rep('b', 1, 'commercial_solicitation')] });
  assert.ok(bank.score > marketing.score, `${bank.score} > ${marketing.score}`);
  assert.ok(categorySeverity.commercial_solicitation! < categorySeverity.fake_bank_advisor!);
});

test('sources that copy each other count once (upstream group), and reliability weights the signal', () => {
  const twoCopies = computeReputation({ ...base, external: [ext(80, { upstreamGroup: 'g1' }), ext(80, { upstreamGroup: 'g1' })] });
  const one = computeReputation({ ...base, external: [ext(80, { upstreamGroup: 'g1' })] });
  assert.equal(twoCopies.score, one.score);
  assert.equal(twoCopies.independentSources, 1);
  const independent = computeReputation({ ...base, external: [ext(80, { upstreamGroup: 'g1' }), ext(80, { upstreamGroup: 'g2' })] });
  assert.equal(independent.independentSources, 2);
  assert.ok(independent.confidence > one.confidence);
  const reliable = computeReputation({ ...base, external: [ext(60, { reliability: 90 })] });
  const dubious = computeReputation({ ...base, external: [ext(60, { reliability: 20 })] });
  assert.ok(reliable.score > dubious.score);
});

test('confidence grows with independent reports, falls with age, disputes and campaigns; repeated reports from one installation do not add up', () => {
  const few = computeReputation({ ...base, reports: [rep('a'), rep('b')] });
  const many = computeReputation({ ...base, reports: [rep('a'), rep('b'), rep('c'), rep('d')] });
  assert.ok(many.confidence > few.confidence);
  const repeated = computeReputation({ ...base, reports: [rep('a', 1), rep('a', 2), rep('a', 3), rep('a', 4)] });
  assert.equal(repeated.independentReports, 1);
  const old = computeReputation({ ...base, reports: [rep('a', 80), rep('b', 80), rep('c', 80), rep('d', 80)] });
  assert.ok(old.confidence < many.confidence);
  assert.ok(old.score < many.score, 'progressive decay with age');
  assert.ok(computeReputation({ ...base, reports: many.independentReports ? [rep('a'), rep('b'), rep('c'), rep('d')] : [], hasOpenDispute: true }).confidence < many.confidence);
  assert.ok(computeReputation({ ...base, reports: [rep('a'), rep('b'), rep('c'), rep('d')], campaignSuspected: true }).confidence < many.confidence);
});

test('identity-theft reports raise a spoofing suspicion, not a fraud qualification', () => {
  const r = computeReputation({ ...base, reports: [rep('a', 1, 'identity_theft'), rep('b', 1, 'identity_theft')] });
  assert.equal(r.spoofingSuspected, true);
  assert.equal(r.spoofingRisk, true);
  assert.notEqual(r.status, 'verified_threat');
});

// ---------------------------------------------------------------- catégories et compatibilité iOS
test('published categories stay the 9 legacy ones; new report categories map onto them', () => {
  assert.equal(phoneCategories.length, 9);
  assert.equal(reportCategories.length, 12);
  for (const c of reportCategories) assert.ok((phoneCategories as readonly string[]).includes(toPublishedCategory(c)), c);
  assert.equal(toPublishedCategory('phishing'), 'fraudulent_sms');
  assert.equal(toPublishedCategory('inconnue'), 'other_suspicious');
  assert.equal(toPublishedCategory(null), 'other_suspicious');
});

test('API: legacy and new categories are accepted, unknown ones rejected; the report response format is unchanged', async () => {
  const { app, close } = await setup();
  try {
    let n = 0;
    const send = (category: string) => app.inject({ method: 'POST', url: '/api/v1/reports/phone', payload: { phoneNumber: '+33199001234', category, approximateDate: today, consent: true, installationId: inst(++n) } as never, remoteAddress: `10.1.0.${n + 1}` });
    for (const c of reportCategories) {
      const res = await send(c);
      assert.equal(res.statusCode, 202, c);
      assert.deepEqual(Object.keys(res.json()).sort(), ['apiVersion', 'id', 'status', 'trackingToken']);
    }
    assert.equal((await send('categorie_inconnue')).statusCode, 400);
  } finally { await close(); }
});

test('non-regression: check/phone keeps exactly its v1 format and only published categories', async () => {
  const { app, db, close } = await setup();
  try {
    const unknown = (await app.inject({ method: 'POST', url: '/api/v1/check/phone', payload: { phoneNumber: '+33199009999' } as never })).json();
    assert.deepEqual(Object.keys(unknown).sort(), ['apiVersion', 'confidence', 'lastSeenAt', 'numberCategory', 'reputationStatus', 'source', 'status', 'threatCategory', 'warning']);
    assert.equal(unknown.status, 'unknown');
    await db.query(`INSERT INTO phone_reputation (phone_number, status, score, dominant_category, moderator_verified, first_seen_at, last_seen_at, expires_at)
      VALUES ('+33199008888', 'verified_threat', 90, 'phishing', TRUE, now() - INTERVAL '1 day', now() - INTERVAL '1 day', now() + INTERVAL '60 days')`);
    const verified = (await app.inject({ method: 'POST', url: '/api/v1/check/phone', payload: { phoneNumber: '+33199008888' } as never })).json();
    assert.equal(verified.status, 'malicious');
    assert.equal(verified.threatCategory, 'fraudulent_sms', 'internal category phishing is exposed as a published category');
    assert.deepEqual(Object.keys(verified).sort(), Object.keys(unknown).sort());
  } finally { await close(); }
});

// ---------------------------------------------------------------- persistance
test('reputation rows carry confidence, sources, origin, verification date, moderation and dispute status', async () => {
  const { db, close } = await setup();
  try {
    await db.query("UPDATE threat_sources SET enabled = TRUE WHERE FALSE");
    await db.query(`INSERT INTO threat_sources (name, source_type, license, status, enabled, license_validated, reliability_pct, upstream_group, source_url)
      VALUES ('liste-test', 'partner', 'contrat de test', 'active', TRUE, TRUE, 80, 'grp', 'https://exemple.test/liste')`);
    await db.query(`INSERT INTO phone_external_signals (phone_number, source, category, confidence, last_seen_at, expires_at, source_url)
      VALUES ('+33199007777', 'liste-test', 'fraud', 70, now(), now() + INTERVAL '30 days', 'https://exemple.test/liste#7777')`);
    for (let i = 1; i <= 3; i++) {
      await db.query("INSERT INTO phone_reports (phone_number, category, approximate_date, consent, installation_hash, tracking_token_hash) VALUES ('+33199007777', 'fake_bank_advisor', current_date, TRUE, $1, $1)", [String(i).repeat(64).slice(0, 64)]);
    }
    await refreshReputation(db as never, '+33199007777', { now: new Date() });
    const row = (await db.query('SELECT * FROM phone_reputation WHERE phone_number = $1', ['+33199007777'])).rows[0]!;
    assert.ok(Number(row.confidence_pct) > 0);
    assert.equal(Number(row.independent_sources), 2);
    assert.equal(row.primary_source, 'liste-test');
    assert.equal(row.primary_source_url, 'https://exemple.test/liste#7777');
    assert.ok(row.last_verified_at instanceof Date);
    assert.equal(row.moderation_status, 'none');
    assert.equal(row.dispute_status, 'none');
    assert.equal(row.spoofing_risk, true);
    await db.query("INSERT INTO phone_disputes (phone_number) VALUES ('+33199007777')");
    await refreshReputation(db as never, '+33199007777', { now: new Date() });
    assert.equal((await db.query('SELECT dispute_status, status FROM phone_reputation WHERE phone_number = $1', ['+33199007777'])).rows[0]!.dispute_status, 'open');
  } finally { await close(); }
});

test('individual reported numbers and démarchage ranges are separate data', async () => {
  const { db, app, close } = await setup();
  try {
    const prefixes = (await db.query('SELECT prefix FROM telemarketing_prefixes ORDER BY prefix')).rows.map(r => r.prefix);
    assert.equal(prefixes.length, 12);
    await db.query("INSERT INTO threat_sources (name, source_type, license, status) VALUES ('arcep-numbering', 'public_feed', 'Licence Ouverte', 'active')");
    await db.query("INSERT INTO phone_number_ranges (prefix, category, operator, source, dataset_version) VALUES ('+3316200', 'geographic', 'TEST', 'arcep-numbering', 't')");
    const res = (await app.inject({ method: 'GET', url: '/admin/ranges/telemarketing', headers: auth })).json();
    assert.equal(res.ranges.find((r: { prefix: string }) => r.prefix === '+33162').allocatedRanges, 1);
    // une plage ne crée jamais de réputation de numéro
    assert.equal((await db.query('SELECT count(*)::int AS n FROM phone_reputation')).rows[0]!.n, 0);
  } finally { await close(); }
});

// ---------------------------------------------------------------- worker : rapports, anomalies, alertes
const okConnector = (name: string, outcome: 'success' | 'unchanged' = 'success', rejected = 0): SourceConnector => ({
  definition: { name, sourceType: 'public_feed', license: 'Licence de test', provenance: 'test', licenseValidated: true, redistributionAllowed: true, enabled: true, refreshIntervalHours: 1 },
  run: async () => ({ outcome, rowsRead: 200, rowsRejected: rejected, rowsWritten: 200 - rejected }),
});
const failingConnector = (name: string): SourceConnector => ({ ...okConnector(name), run: async () => { throw new SyncError('network_error'); } });

test('every run persists an import report; a failing source raises ONE critical alert and keeps previous data; recovery resolves it', async () => {
  const { db, close } = await setup();
  try {
    const run = (connectors: SourceConnector[], at: Date) => runSync({ db: db as never, connectors, lock: freeLock, trigger: 'manual', now: at });
    await run([okConnector('src-a')], now);
    assert.equal((await db.query('SELECT count(*)::int AS n FROM import_reports')).rows[0]!.n, 1);
    await run([failingConnector('src-a')], new Date(now.getTime() + 6 * 3_600_000));
    await run([failingConnector('src-a')], new Date(now.getTime() + 12 * 3_600_000));
    const open = (await db.query("SELECT kind, severity, message FROM admin_alerts WHERE acknowledged_at IS NULL AND kind = 'source_failed'")).rows;
    assert.equal(open.length, 1, 'deduplicated');
    assert.equal(open[0]!.severity, 'critical');
    assert.match(String(open[0]!.message), /dernières données valides sont conservées/);
    assert.equal((await db.query('SELECT count(*)::int AS n FROM import_reports')).rows[0]!.n, 3);
    await run([okConnector('src-a')], new Date(now.getTime() + 18 * 3_600_000));
    assert.equal((await db.query("SELECT count(*)::int AS n FROM admin_alerts WHERE acknowledged_at IS NULL AND kind = 'source_failed'")).rows[0]!.n, 0);
  } finally { await close(); }
});

test('anomalies: mass rejection and report spikes are flagged', async () => {
  const { db, close } = await setup();
  try {
    await runSync({ db: db as never, connectors: [okConnector('src-b', 'success', 80)], lock: freeLock, trigger: 'manual', now });
    assert.equal((await db.query("SELECT count(*)::int AS n FROM admin_alerts WHERE kind = 'import_anomaly'")).rows[0]!.n, 1);
    for (let i = 0; i < 60; i++) {
      await db.query("INSERT INTO phone_reports (phone_number, category, approximate_date, consent, installation_hash, tracking_token_hash, created_at, report_day) VALUES ($1, 'phishing', current_date, TRUE, $2, $2, $3, $4)",
        [`+3319900${String(i).padStart(4, '0')}`, String(i).padStart(64, '0'), new Date(now.getTime() - 60_000).toISOString(), now.toISOString().slice(0, 10)]);
    }
    await runSync({ db: db as never, connectors: [okConnector('src-b')], lock: freeLock, trigger: 'manual', now });
    assert.equal((await db.query("SELECT count(*)::int AS n FROM admin_alerts WHERE kind = 'report_spike'")).rows[0]!.n, 1);
  } finally { await close(); }
});

test('webhook notification: HTTPS only, no personal data, retried when delivery fails, never called when unconfigured', async () => {
  const { db, close } = await setup();
  try {
    await raiseAlert(db as never, { kind: 'source_failed', severity: 'critical', source: 'src-a', message: 'Échec de la source', dedupKey: 'k1' });
    const calls: Array<{ url: string; body: string }> = [];
    const okFetch = (async (url: string, init: { body: string }) => { calls.push({ url, body: init.body }); return new Response('ok', { status: 200 }); }) as unknown as typeof fetch;
    assert.equal(await notifyPendingAlerts(db as never, undefined, okFetch), 0);
    assert.equal(await notifyPendingAlerts(db as never, 'http://insecure.test/hook', okFetch), 0);
    assert.equal(calls.length, 0);
    const failing = (async () => new Response('no', { status: 500 })) as unknown as typeof fetch;
    assert.equal(await notifyPendingAlerts(db as never, 'https://hooks.test/x', failing), 0);
    assert.equal((await db.query('SELECT notified_at FROM admin_alerts')).rows[0]!.notified_at, null);
    assert.equal(await notifyPendingAlerts(db as never, 'https://hooks.test/x', okFetch), 1);
    assert.match(calls[0]!.body, /Échec de la source/);
    assert.doesNotMatch(calls[0]!.body, /\+33/);
    assert.equal(await notifyPendingAlerts(db as never, 'https://hooks.test/x', okFetch), 0, 'sent once');
  } finally { await close(); }
});

// ---------------------------------------------------------------- administration
test('admin: dashboard exposes every requested figure; alerts can be acknowledged; HTML is escaped; everything needs the token', async () => {
  const { db, app, close } = await setup();
  try {
    for (const url of ['/admin/dashboard', '/admin/alerts', '/admin/import-reports', '/admin/dashboard.html', '/admin/ranges/telemarketing']) {
      assert.equal((await app.inject({ method: 'GET', url })).statusCode, 401, url);
    }
    await db.query("INSERT INTO privacy_requests (request_type, access_token_hash) VALUES ('rectification', $1), ('erasure', $1)", ['a'.repeat(64)]);
    await raiseAlert(db as never, { kind: 'source_failed', severity: 'critical', source: 'x', message: '<script>alert(1)</script>', dedupKey: 'xss' });
    const d = (await app.inject({ method: 'GET', url: '/admin/dashboard', headers: auth })).json();
    for (const key of ['numbers', 'riskLevels', 'newReports', 'privacyRequests', 'alerts', 'sources', 'lastSyncAt', 'recentErrors', 'reports', 'numberRanges']) assert.ok(key in d, key);
    assert.equal(d.privacyRequests.rectification, 1);
    assert.equal(d.privacyRequests.erasure, 1);
    assert.equal(d.alerts.open, 1);
    const html = await app.inject({ method: 'GET', url: '/admin/dashboard.html', headers: auth });
    assert.equal(html.statusCode, 200);
    assert.doesNotMatch(html.body, /<script>alert/);
    assert.match(html.body, /Demandes de rectification/);
    assert.match(String(html.headers['content-security-policy']), /default-src 'none'/);
    const list = (await app.inject({ method: 'GET', url: '/admin/alerts', headers: auth })).json();
    const id = list.alerts[0].id;
    assert.equal((await app.inject({ method: 'POST', url: `/admin/alerts/${id}/acknowledge`, headers: auth })).statusCode, 204);
    assert.equal((await app.inject({ method: 'POST', url: `/admin/alerts/${id}/acknowledge`, headers: auth })).statusCode, 404);
    assert.equal((await app.inject({ method: 'GET', url: '/admin/alerts', headers: auth })).json().alerts.length, 0);
  } finally { await close(); }
});
