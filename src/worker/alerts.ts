import type { TransactionalDatabase } from '../db/tx.js';
import type { SyncReport } from './sync.js';

export type AlertKind = 'source_failed' | 'source_stale' | 'import_anomaly' | 'report_spike' | 'sync_missing';
export interface AlertInput { kind: AlertKind; severity: 'info' | 'warning' | 'critical'; source?: string | null; message: string; dedupKey: string }

const HOUR = 3_600_000;

/** Crée une alerte sauf s'il en existe déjà une ouverte pour la même clé (pas de rafale). Renvoie vrai si elle est nouvelle. */
export async function raiseAlert(db: TransactionalDatabase, alert: AlertInput): Promise<boolean> {
  const result = await db.query(
    `INSERT INTO admin_alerts (kind, severity, source_name, message, dedup_key) VALUES ($1, $2, $3, $4, $5)
     ON CONFLICT (dedup_key) WHERE acknowledged_at IS NULL DO NOTHING RETURNING id`,
    [alert.kind, alert.severity, alert.source ?? null, alert.message.slice(0, 500), alert.dedupKey.slice(0, 200)]);
  return result.rows.length > 0;
}

async function autoResolve(db: TransactionalDatabase, dedupKey: string): Promise<void> {
  await db.query("UPDATE admin_alerts SET acknowledged_at = now(), acknowledged_by = 'auto' WHERE dedup_key = $1 AND acknowledged_at IS NULL", [dedupKey]);
}

export async function recordImportReport(db: TransactionalDatabase, report: SyncReport): Promise<void> {
  await db.query(
    'INSERT INTO import_reports (started_at, finished_at, trigger, status, report) VALUES ($1, $2, $3, $4, $5::jsonb)',
    [report.startedAt, report.finishedAt, report.trigger, report.status, JSON.stringify(report)]);
}

/**
 * Détection d'anomalies après une synchronisation : source en échec, source périmée, rejet massif de lignes,
 * synchronisation manquante, pic de signalements. Ne modifie jamais les données de réputation.
 */
export async function detectAnomalies(db: TransactionalDatabase, report: SyncReport, now: Date): Promise<string[]> {
  const raised: string[] = [];
  const raise = async (a: AlertInput) => { if (await raiseAlert(db, a)) raised.push(a.dedupKey); };

  for (const s of report.sources) {
    if (s.outcome === 'failed') {
      await raise({ kind: 'source_failed', severity: 'critical', source: s.source, dedupKey: `source_failed:${s.source}`,
        message: `Échec de la synchronisation de la source « ${s.source} » (${s.errorCode ?? 'erreur inconnue'}). Les dernières données valides sont conservées.` });
    } else if (s.outcome === 'success' || s.outcome === 'unchanged') {
      await autoResolve(db, `source_failed:${s.source}`);
    }
    if (s.outcome === 'success' && s.rowsRead >= 100 && s.rowsRejected / s.rowsRead > 0.2) {
      await raise({ kind: 'import_anomaly', severity: 'warning', source: s.source, dedupKey: `import_anomaly:${s.source}`,
        message: `${s.rowsRejected} lignes rejetées sur ${s.rowsRead} (> 20 %) pour « ${s.source} » : format de la source modifié ?` });
    }
  }

  // Source activée et licenciée mais non synchronisée depuis plus de deux fois son intervalle.
  const stale = (await db.query(
    `SELECT name, refresh_interval_hours, last_sync_at FROM threat_sources
     WHERE enabled AND license_validated AND status = 'active'
       AND (last_sync_at IS NULL OR last_sync_at < $1::timestamptz - (refresh_interval_hours * 2 || ' hours')::interval)`, [now.toISOString()])).rows;
  for (const row of stale) {
    await raise({ kind: 'source_stale', severity: 'warning', source: String(row.name), dedupKey: `source_stale:${row.name}`,
      message: `La source « ${row.name} » n'a pas été synchronisée depuis plus de ${Number(row.refresh_interval_hours) * 2} h.` });
  }
  const fresh = (await db.query(
    `SELECT name FROM threat_sources WHERE enabled AND license_validated AND last_sync_at >= $1::timestamptz - (refresh_interval_hours * 2 || ' hours')::interval`, [now.toISOString()])).rows;
  for (const row of fresh) await autoResolve(db, `source_stale:${row.name}`);

  // Aucune exécution complète depuis plus de 13 h alors qu'une exécution est attendue toutes les 6 h.
  const lastRun = (await db.query("SELECT max(started_at) AS at FROM source_sync_history WHERE source_name IS NULL AND outcome IN ('success', 'failed')")).rows[0]?.at;
  if (lastRun instanceof Date && now.getTime() - lastRun.getTime() > 13 * HOUR) {
    await raise({ kind: 'sync_missing', severity: 'critical', dedupKey: 'sync_missing', message: 'Aucune synchronisation complète depuis plus de 13 heures (attendu : toutes les 6 heures).' });
  } else await autoResolve(db, 'sync_missing');

  // Pic de signalements : dernière heure très supérieure à la moyenne horaire des 7 jours précédents.
  const spike = (await db.query(
    `SELECT count(*) FILTER (WHERE created_at > $1::timestamptz - INTERVAL '1 hour')::int AS last_hour,
            count(*) FILTER (WHERE created_at <= $1::timestamptz - INTERVAL '1 hour' AND created_at > $1::timestamptz - INTERVAL '7 days')::int AS prior
     FROM phone_reports WHERE created_at > $1::timestamptz - INTERVAL '7 days'`, [now.toISOString()])).rows[0];
  const lastHour = Number(spike?.last_hour ?? 0), hourlyAverage = Number(spike?.prior ?? 0) / (7 * 24 - 1);
  if (lastHour >= 50 && lastHour > 10 * Math.max(hourlyAverage, 1)) {
    await raise({ kind: 'report_spike', severity: 'warning', dedupKey: 'report_spike', message: `${lastHour} signalements en 1 heure (moyenne : ${hourlyAverage.toFixed(1)}/h) : campagne possible.` });
  } else await autoResolve(db, 'report_spike');
  return raised;
}

/**
 * Notification externe : uniquement si une URL HTTPS est configurée par l'administrateur. Le message ne contient ni numéro ni
 * donnée personnelle. Une alerte non remise reste « non notifiée » et sera retentée à la prochaine exécution.
 */
export async function notifyPendingAlerts(db: TransactionalDatabase, webhookUrl: string | undefined, fetchImpl: typeof fetch = fetch): Promise<number> {
  if (!webhookUrl || !/^https:\/\//.test(webhookUrl)) return 0;
  const pending = (await db.query("SELECT id, severity, message FROM admin_alerts WHERE notified_at IS NULL AND acknowledged_at IS NULL ORDER BY id LIMIT 20")).rows;
  let sent = 0;
  for (const row of pending) {
    try {
      const response = await fetchImpl(webhookUrl, {
        method: 'POST', headers: { 'content-type': 'application/json' }, redirect: 'error', signal: AbortSignal.timeout(10_000),
        body: JSON.stringify({ text: `[Vérifie pour moi — ${String(row.severity)}] ${String(row.message)}` }),
      });
      if (response.ok) { await db.query('UPDATE admin_alerts SET notified_at = now() WHERE id = $1', [row.id]); sent++; }
    } catch { /* retenté à la prochaine exécution */ }
  }
  return sent;
}
