import type { TransactionalDatabase } from '../db/tx.js';
import { runPhoneRetention, type PhoneRetentionResult } from '../retention/phone.js';
import { recomputeStale } from '../reputation/store.js';
import { SyncError, type SourceConnector, type SourceDefinition } from '../sources/types.js';
import type { LockProvider } from './lock.js';
import { detectAnomalies, notifyPendingAlerts, recordImportReport } from './alerts.js';

export type SyncTrigger = 'scheduled' | 'manual';
export type SourceOutcome = 'success' | 'unchanged' | 'failed' | 'skipped';

export interface SourceReport {
  source: string;
  outcome: SourceOutcome;
  rowsRead: number;
  rowsRejected: number;
  rowsWritten: number;
  errorCode?: string;
  reason?: string;
}

export interface SyncReport {
  status: 'completed' | 'locked';
  trigger: SyncTrigger;
  startedAt: string;
  finishedAt: string;
  sources: SourceReport[];
  reputationsRecomputed: number;
  retention: PhoneRetentionResult | null;
  /** Les mises à jour iOS signées sont préparées par l'étape de publication (phase suivante), jamais automatiquement. */
  iosUpdatePrepared: false;
}

export interface SyncDeps {
  db: TransactionalDatabase;
  connectors: SourceConnector[];
  lock: LockProvider;
  trigger: SyncTrigger;
  now?: Date;
  fetchImpl?: typeof fetch;
  log?: (event: Record<string, unknown>) => void;
  /** URL HTTPS de notification (facultative). Sans elle, les alertes restent consultables dans l'administration. */
  alertWebhookUrl?: string;
}

const HOUR_MS = 3_600_000;

async function ensureSource(db: TransactionalDatabase, d: SourceDefinition): Promise<void> {
  // N'écrase jamais un réglage modifié ensuite par un administrateur (désactivation, licence).
  await db.query(
    `INSERT INTO threat_sources (name, source_type, license, status, provenance, license_validated, redistribution_allowed, enabled, refresh_interval_hours)
     VALUES ($1, $2, $3, 'active', $4, $5, $6, $7, $8) ON CONFLICT (name) DO NOTHING`,
    [d.name, d.sourceType, d.license, d.provenance, d.licenseValidated, d.redistributionAllowed, d.enabled, d.refreshIntervalHours]);
}

function skipped(source: string, reason: string): SourceReport {
  return { source, outcome: 'skipped', rowsRead: 0, rowsRejected: 0, rowsWritten: 0, reason };
}

export async function runSync(deps: SyncDeps): Promise<SyncReport> {
  const now = deps.now ?? new Date();
  const log = deps.log ?? (() => undefined);
  const fetchImpl = deps.fetchImpl ?? fetch;
  const { db } = deps;
  const startedAt = now.toISOString();

  const release = await deps.lock.tryAcquire();
  if (!release) {
    await db.query(
      `INSERT INTO source_sync_history (source_name, started_at, finished_at, outcome, error_code, trigger)
       VALUES (NULL, $1, $1, 'skipped', 'locked', $2)`, [startedAt, deps.trigger]);
    log({ event: 'sync_locked' });
    return { status: 'locked', trigger: deps.trigger, startedAt, finishedAt: startedAt, sources: [], reputationsRecomputed: 0, retention: null, iosUpdatePrepared: false };
  }

  try {
    const runId = (await db.query(
      `INSERT INTO source_sync_history (source_name, started_at, outcome, trigger) VALUES (NULL, $1, 'running', $2) RETURNING id`,
      [startedAt, deps.trigger])).rows[0]?.id;
    const reports: SourceReport[] = [];

    for (const connector of deps.connectors) {
      const name = connector.definition.name;
      try {
        await ensureSource(db, connector.definition);
        const row = (await db.query(
          `SELECT name, status, enabled, license_validated, refresh_interval_hours, etag, content_hash, last_sync_at
           FROM threat_sources WHERE name = $1`, [name])).rows[0];
        if (!row) throw new SyncError('source_missing');
        // Une source désactivée ou sans licence validée n'est jamais interrogée (fail closed).
        if (row.enabled !== true || row.status !== 'active') { reports.push(skipped(name, 'disabled')); continue; }
        if (row.license_validated !== true) { reports.push(skipped(name, 'license_not_validated')); continue; }
        // Fréquence propre à la source : pas de téléchargement inutile hors synchronisation manuelle.
        const lastSync = row.last_sync_at instanceof Date ? row.last_sync_at : null;
        if (deps.trigger === 'scheduled' && lastSync && now.getTime() - lastSync.getTime() < Number(row.refresh_interval_hours) * HOUR_MS) {
          reports.push(skipped(name, 'not_due')); continue;
        }

        const sourceRunId = (await db.query(
          `INSERT INTO source_sync_history (source_name, started_at, outcome, trigger) VALUES ($1, $2, 'running', $3) RETURNING id`,
          [name, startedAt, deps.trigger])).rows[0]?.id;
        try {
          const result = await connector.run({
            db, now, fetchImpl,
            source: { name, etag: row.etag === null ? null : String(row.etag), contentHash: row.content_hash === null ? null : String(row.content_hash), lastSyncAt: lastSync },
          });
          await db.query(
            `UPDATE source_sync_history SET finished_at = now(), outcome = $2, rows_read = $3, rows_rejected = $4, rows_written = $5 WHERE id = $1`,
            [sourceRunId, result.outcome, result.rowsRead, result.rowsRejected, result.rowsWritten]);
          await db.query(
            'UPDATE threat_sources SET last_sync_at = $2, etag = $3, content_hash = $4 WHERE name = $1',
            [name, startedAt, result.etag ?? null, result.contentHash ?? null]);
          reports.push({ source: name, outcome: result.outcome, rowsRead: result.rowsRead, rowsRejected: result.rowsRejected, rowsWritten: result.rowsWritten });
          log({ event: 'source_done', source: name, outcome: result.outcome, rowsRead: result.rowsRead, rowsRejected: result.rowsRejected, rowsWritten: result.rowsWritten, rejectedReasons: result.rejectedReasons });
        } catch (error) {
          const code = error instanceof SyncError ? error.code : 'unexpected_error';
          await db.query(`UPDATE source_sync_history SET finished_at = now(), outcome = 'failed', error_code = $2 WHERE id = $1`, [sourceRunId, code.slice(0, 64)]);
          reports.push({ source: name, outcome: 'failed', rowsRead: 0, rowsRejected: 0, rowsWritten: 0, errorCode: code });
          log({ event: 'source_failed', source: name, errorCode: code });
        }
      } catch (error) {
        const code = error instanceof SyncError ? error.code : 'unexpected_error';
        reports.push({ source: name, outcome: 'failed', rowsRead: 0, rowsRejected: 0, rowsWritten: 0, errorCode: code });
        log({ event: 'source_failed', source: name, errorCode: code });
      }
    }

    // Scores de réputation (décroissance temporelle) puis expiration des données obsolètes.
    let reputationsRecomputed = 0;
    let retention: PhoneRetentionResult | null = null;
    try { reputationsRecomputed = await recomputeStale(db, now); } catch { log({ event: 'recompute_failed' }); }
    try { retention = await runPhoneRetention(db); } catch { log({ event: 'retention_failed' }); }

    const failed = reports.some(r => r.outcome === 'failed');
    const totals = reports.reduce((t, r) => ({ read: t.read + r.rowsRead, rejected: t.rejected + r.rowsRejected, written: t.written + r.rowsWritten }), { read: 0, rejected: 0, written: 0 });
    await db.query(
      `UPDATE source_sync_history SET finished_at = now(), outcome = $2, rows_read = $3, rows_rejected = $4, rows_written = $5, error_code = $6 WHERE id = $1`,
      [runId, failed ? 'failed' : 'success', totals.read, totals.rejected, totals.written, failed ? 'partial_failure' : null]);
    const final: SyncReport = { status: 'completed', trigger: deps.trigger, startedAt, finishedAt: new Date().toISOString(), sources: reports, reputationsRecomputed, retention, iosUpdatePrepared: false };
    // Rapport d'import persistant, détection d'anomalies et alertes : une erreur ici ne fait jamais échouer la synchronisation.
    try {
      await recordImportReport(db, final);
      const raised = await detectAnomalies(db, final, now);
      const notified = await notifyPendingAlerts(db, deps.alertWebhookUrl, fetchImpl);
      if (raised.length > 0) log({ event: 'alerts_raised', keys: raised, notified });
    } catch { log({ event: 'anomaly_detection_failed' }); }
    return final;
  } finally {
    await release();
  }
}
