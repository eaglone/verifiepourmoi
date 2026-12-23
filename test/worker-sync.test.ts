import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { PGlite } from '@electric-sql/pglite';
import { submitPhoneReport } from '../src/reports/phoneReports.ts';
import { ARCEP_DATASET_API, ARCEP_DEFAULT_URL, arcepConnector, lookupRange } from '../src/sources/arcep.ts';
import { SyncError, type SourceConnector } from '../src/sources/types.ts';
import type { LockProvider } from '../src/worker/lock.ts';
import { runSync } from '../src/worker/sync.ts';
import { ThreatIntelligenceWorker } from '../src/worker/worker.ts';

const names = ['001_init.sql', '002_privacy_and_retention.sql', '003_phone_reputation.sql', '004_phone_reports.sql', '005_sources_and_sync.sql', '006_moderator_category.sql', '008_phone_db_v2.sql', '009_range_flags.sql', '010_phone_ranges_channel.sql'];
const freeLock: LockProvider = { tryAcquire: async () => async () => undefined };
const busyLock: LockProvider = { tryAcquire: async () => null };
const t0 = new Date('2026-12-22T12:00:00Z');
const plusHours = (h: number) => new Date(t0.getTime() + h * 3_600_000);

const header = 'EZABPQM;Tranche_Debut;Tranche_Fin;Mnémo;Territoire;Date_Attribution';
/** Fichier fictif au format MAJNUM : tranches géographiques distinctes (préfixes 0100000 à 01xxxxx) + 2 lignes invalides. */
function csv(count: number, skipFirst = 0): Buffer {
  const lines = [header];
  for (let i = skipFirst; i < count; i++) {
    const prefix = `01${String(i).padStart(5, '0')}`;
    lines.push(`${prefix};${prefix.padEnd(10, '0')};${prefix.padEnd(10, '9')};FRTE;Métropole;01/01/2017`);
  }
  lines.push('3997;3997;3997;MAQU;National;29/01/2013', 'abc');
  return Buffer.from(lines.join('\n'), 'latin1');
}

interface Remote { body?: Buffer; etag?: string; status?: number; apiUrl?: string; throwNetwork?: boolean; calls: string[] }
function fakeFetch(remote: Remote): typeof fetch {
  return (async (input: unknown, init?: { headers?: Record<string, string> }) => {
    const url = String(input);
    remote.calls.push(url);
    if (url.startsWith(ARCEP_DATASET_API)) {
      return new Response(JSON.stringify({ resources: [{ title: '[MAJNUM] Liste', format: 'csv', url: remote.apiUrl ?? ARCEP_DEFAULT_URL, last_modified: '2026-12-18T16:30:03+00:00' }] }), { status: 200 });
    }
    if (remote.throwNetwork) throw new TypeError('network down');
    if (remote.etag && new Headers(init?.headers).get('if-none-match') === remote.etag) return new Response(null, { status: 304 });
    if (remote.status && remote.status !== 200) return new Response('error', { status: remote.status });
    return new Response(remote.body, { status: 200, headers: remote.etag ? { etag: remote.etag } : {} });
  }) as typeof fetch;
}

async function database(): Promise<PGlite> {
  const db = new PGlite();
  for (const name of names) await db.exec(readFileSync(new URL(`../src/db/migrations/${name}`, import.meta.url), 'utf8'));
  return db;
}
const rangeCount = async (db: PGlite) => Number((await db.query<{ n: number }>('SELECT count(*)::int AS n FROM phone_number_ranges')).rows[0]?.n);
const run = (db: PGlite, remote: Remote, now: Date, trigger: 'scheduled' | 'manual' = 'manual', lock = freeLock) =>
  runSync({ db: db as never, connectors: [arcepConnector({ minRows: 5 })], lock, now, trigger, fetchImpl: fakeFetch(remote) });

test('first synchronisation imports valid ranges, counts the rejected lines and records the history', async () => {
  const db = await database();
  try {
    const remote: Remote = { body: csv(50), etag: '"v1"', calls: [] };
    const report = await run(db, remote, t0);
    assert.equal(report.status, 'completed');
    assert.deepEqual(report.sources[0], { source: 'arcep-numbering', outcome: 'success', rowsRead: 52, rowsRejected: 2, rowsWritten: 50 });
    assert.equal(await rangeCount(db), 50);
    const source = (await db.query<{ etag: string; content_hash: string; license_validated: boolean }>('SELECT etag, content_hash, license_validated FROM threat_sources')).rows[0]!;
    assert.equal(source.etag, '"v1"');
    assert.match(source.content_hash, /^[0-9a-f]{64}$/);
    const history = (await db.query<{ source_name: string | null; outcome: string }>('SELECT source_name, outcome FROM source_sync_history ORDER BY id')).rows;
    assert.deepEqual(history, [{ source_name: null, outcome: 'success' }, { source_name: 'arcep-numbering', outcome: 'success' }]);
    // Préfixe fictif 0100049 -> +33100049 ; la catégorie et l'opérateur sont de l'information de numérotation, pas une réputation.
    assert.deepEqual(await lookupRange(db as never, '+33100049123'), { prefix: '+33100049', category: 'geographic', operator: 'FRTE' });
    assert.equal(await lookupRange(db as never, '+33100050123'), null, 'a number outside every imported range is simply unknown');
  } finally { await db.close(); }
});

test('unchanged data is not downloaded again: conditional request, then content hash, then not-due skip', async () => {
  const db = await database();
  try {
    const remote: Remote = { body: csv(50), etag: '"v1"', calls: [] };
    await run(db, remote, t0);
    assert.equal((await run(db, remote, plusHours(25), 'scheduled')).sources[0]?.outcome, 'unchanged'); // 304
    delete remote.etag; // le serveur ne gère plus les requêtes conditionnelles : l'empreinte du contenu suffit
    assert.equal((await run(db, remote, plusHours(50), 'scheduled')).sources[0]?.outcome, 'unchanged');
    const before = remote.calls.length;
    const notDue = await run(db, remote, plusHours(51), 'scheduled'); // moins de 24 h après le dernier contrôle
    assert.deepEqual(notDue.sources[0], { source: 'arcep-numbering', outcome: 'skipped', rowsRead: 0, rowsRejected: 0, rowsWritten: 0, reason: 'not_due' });
    assert.equal(remote.calls.length, before, 'no network call when the source is not due');
    assert.equal(await rangeCount(db), 50);
  } finally { await db.close(); }
});

test('an updated file replaces the previous one and drops ranges that left the official list', async () => {
  const db = await database();
  try {
    const remote: Remote = { body: csv(50), calls: [] };
    await run(db, remote, t0);
    remote.body = csv(48, 2); // l'ARCEP retire 2 tranches et en retire 2 autres de la fin : 46 restent (>= 80 %)
    const report = await run(db, remote, plusHours(25), 'scheduled');
    assert.equal(report.sources[0]?.outcome, 'success');
    assert.equal(await rangeCount(db), 46);
    assert.equal(await lookupRange(db as never, '+33100000123'), null);
  } finally { await db.close(); }
});

test('a provider outage keeps the last working data and does not move the last-sync date', async () => {
  const db = await database();
  try {
    const remote: Remote = { body: csv(50), calls: [] };
    await run(db, remote, t0);
    const lastSync = async () => String((await db.query<{ last_sync_at: Date }>('SELECT last_sync_at FROM threat_sources')).rows[0]?.last_sync_at.toISOString());
    const before = await lastSync();

    for (const [label, failing, code] of [
      ['http 503', { status: 503 }, 'http_503'],
      ['network down', { throwNetwork: true }, 'download_failed'],
      ['truncated file', { body: csv(10) }, 'suspicious_dataset_size'],
      ['changed format', { body: Buffer.from('A;B;C\n1;2;3') }, 'unexpected_format'],
    ] as const) {
      const outage: Remote = { calls: [], ...failing };
      const report = await run(db, outage, plusHours(30), 'manual');
      assert.equal(report.sources[0]?.outcome, 'failed', label);
      assert.equal(report.sources[0]?.errorCode, code, label);
      assert.equal(await rangeCount(db), 50, `${label}: previous data kept`);
      assert.equal(await lastSync(), before, `${label}: last sync unchanged`);
    }
    const failedRows = (await db.query<{ error_code: string }>("SELECT error_code FROM source_sync_history WHERE outcome = 'failed' AND source_name IS NOT NULL ORDER BY id")).rows;
    assert.deepEqual(failedRows.map(r => r.error_code), ['http_503', 'download_failed', 'suspicious_dataset_size', 'unexpected_format']);
  } finally { await db.close(); }
});

test('only official hosts are followed: a resource URL on another host is ignored', async () => {
  const db = await database();
  try {
    const remote: Remote = { body: csv(50), apiUrl: 'https://evil.example/MAJNUM.csv', calls: [] };
    const report = await run(db, remote, t0);
    assert.equal(report.sources[0]?.outcome, 'success');
    assert.ok(!remote.calls.some(url => url.includes('evil.example')));
    assert.ok(remote.calls.includes(ARCEP_DEFAULT_URL));
  } finally { await db.close(); }
});

test('a disabled source or one without a validated licence is never contacted', async () => {
  const db = await database();
  try {
    const remote: Remote = { body: csv(50), calls: [] };
    await run(db, remote, t0);
    remote.calls.length = 0;
    await db.query("UPDATE threat_sources SET enabled = FALSE WHERE name = 'arcep-numbering'");
    assert.equal((await run(db, remote, plusHours(48))).sources[0]?.reason, 'disabled');
    await db.query("UPDATE threat_sources SET enabled = TRUE, license_validated = FALSE WHERE name = 'arcep-numbering'");
    assert.equal((await run(db, remote, plusHours(48))).sources[0]?.reason, 'license_not_validated');
    assert.deepEqual(remote.calls, []);
    // Le worker ne réactive jamais ce qu'un administrateur a désactivé.
    assert.equal((await db.query<{ enabled: boolean }>('SELECT enabled FROM threat_sources')).rows[0]?.enabled, true);
  } finally { await db.close(); }
});

test('two simultaneous synchronisations are prevented: the second one is recorded as locked and does nothing', async () => {
  const db = await database();
  try {
    const remote: Remote = { body: csv(50), calls: [] };
    const report = await run(db, remote, t0, 'manual', busyLock);
    assert.equal(report.status, 'locked');
    assert.deepEqual(remote.calls, []);
    assert.equal(await rangeCount(db), 0);
    const rows = (await db.query<{ outcome: string; error_code: string }>('SELECT outcome, error_code FROM source_sync_history')).rows;
    assert.deepEqual(rows, [{ outcome: 'skipped', error_code: 'locked' }]);
  } finally { await db.close(); }
});

test('one failing provider does not stop the others and the run is reported as a partial failure', async () => {
  const db = await database();
  try {
    const definition = (name: string) => ({ name, sourceType: 'public_feed' as const, license: 'test', provenance: 'test', licenseValidated: true, redistributionAllowed: false, enabled: true, refreshIntervalHours: 1 });
    const broken: SourceConnector = { definition: definition('broken-source'), run: async () => { throw new SyncError('provider_down'); } };
    const crashing: SourceConnector = { definition: definition('crashing-source'), run: async () => { throw new Error('secret details that must not be stored'); } };
    const healthy: SourceConnector = { definition: definition('healthy-source'), run: async () => ({ outcome: 'success', rowsRead: 3, rowsRejected: 1, rowsWritten: 2 }) };
    const report = await runSync({ db: db as never, connectors: [broken, crashing, healthy], lock: freeLock, now: t0, trigger: 'manual', fetchImpl: fakeFetch({ calls: [] }) });
    assert.deepEqual(report.sources.map(s => [s.source, s.outcome, s.errorCode]), [
      ['broken-source', 'failed', 'provider_down'], ['crashing-source', 'failed', 'unexpected_error'], ['healthy-source', 'success', undefined],
    ]);
    const overall = (await db.query<{ outcome: string; error_code: string; rows_written: number }>('SELECT outcome, error_code, rows_written FROM source_sync_history WHERE source_name IS NULL')).rows[0];
    assert.deepEqual(overall, { outcome: 'failed', error_code: 'partial_failure', rows_written: 2 });
    const stored = JSON.stringify((await db.query('SELECT * FROM source_sync_history')).rows);
    assert.ok(!stored.includes('secret details'), 'raw error messages must never be stored');
  } finally { await db.close(); }
});

test('each run refreshes reputation scores and applies expiry', async () => {
  const db = await database();
  try {
    const secret = Buffer.alloc(32, 9);
    const day = t0.toISOString().slice(0, 10);
    await submitPhoneReport(db as never, secret, { phoneNumber: '+33199000001', category: 'fake_parcel', approximateDate: day, installationId: '00000000-0000-0000-0000-000000000001' }, t0);
    const report = await run(db, { body: csv(50), calls: [] }, plusHours(1));
    assert.equal(report.reputationsRecomputed, 1);
    assert.ok(report.retention);
    assert.equal(report.iosUpdatePrepared, false);
    const history = (await db.query<{ reason: string }>('SELECT reason FROM phone_reputation_history ORDER BY id')).rows.map(r => r.reason);
    assert.deepEqual(history, ['new_report'], 'an unchanged score is not logged again');
  } finally { await db.close(); }
});

test('the worker catches up a missed slot at start-up and not when the slot already ran', async () => {
  const db = await database();
  try {
    const clock = () => new Date('2026-12-22T12:30:00Z'); // 13:30 Paris : le créneau de 12h00 Paris est échu
    const worker = new ThreatIntelligenceWorker({ db: db as never, lock: freeLock, connectors: [arcepConnector({ minRows: 5 })], fetchImpl: fakeFetch({ body: csv(50), calls: [] }), clock });
    assert.equal(await worker.missedLastSlot(), true);
    const report = await worker.runOnce('scheduled');
    assert.equal(report.status, 'completed');
    assert.equal(await worker.missedLastSlot(), false);
  } finally { await db.close(); }
});
