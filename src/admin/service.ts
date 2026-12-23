import type { Database } from '../app.js';
import { refreshReputation } from '../reputation/store.js';
import { latestFull, selectPublishable } from '../rules/phoneRuleset.js';
import { addException, unverifyNumber } from '../moderation/service.js';
import { lookupRangeFlags } from '../moderation/importRanges.js';

const phonePattern = /^\+[1-9][0-9]{1,14}$/;
const iso = (value: unknown) => (value instanceof Date ? value.toISOString() : value === null || value === undefined ? null : String(value));
const count = (value: unknown) => Number(value ?? 0);

/** Tableau de bord : uniquement des comptages réels lus en base, jamais de valeur inventée. */
export async function dashboard(db: Database, now = new Date()) {
  const byStatus = (await db.query('SELECT status, count(*)::int AS n FROM phone_reputation GROUP BY status')).rows;
  const flags = (await db.query(
    `SELECT count(*) FILTER (WHERE quarantined)::int AS quarantined,
            count(*) FILTER (WHERE campaign_suspected)::int AS campaigns,
            count(*) FILTER (WHERE moderator_verified)::int AS moderator_verified
     FROM phone_reputation`)).rows[0] ?? {};
  const reports = (await db.query(
    `SELECT count(*) FILTER (WHERE status = 'pending_verification')::int AS pending,
            count(*) FILTER (WHERE comment_status = 'pending' AND comment IS NOT NULL)::int AS comments_pending,
            count(*) FILTER (WHERE created_at > $1)::int AS last_24h,
            count(*)::int AS total
     FROM phone_reports`, [new Date(now.getTime() - 86_400_000).toISOString()])).rows[0] ?? {};
  const disputes = (await db.query('SELECT count(*)::int AS n FROM phone_disputes WHERE closed_at IS NULL')).rows[0];
  const sources = (await db.query(
    `SELECT s.name, s.enabled, s.license_validated, s.redistribution_allowed, s.license, s.refresh_interval_hours, s.last_sync_at,
            (SELECT outcome FROM source_sync_history h WHERE h.source_name = s.name ORDER BY h.started_at DESC, h.id DESC LIMIT 1) AS last_outcome,
            (SELECT error_code FROM source_sync_history h WHERE h.source_name = s.name ORDER BY h.started_at DESC, h.id DESC LIMIT 1) AS last_error
     FROM threat_sources s ORDER BY s.name`)).rows;
  const errors = (await db.query(
    `SELECT source_name, started_at, error_code FROM source_sync_history
     WHERE outcome = 'failed' AND started_at > $1 ORDER BY started_at DESC LIMIT 10`, [new Date(now.getTime() - 7 * 86_400_000).toISOString()])).rows;
  const lastSync = (await db.query(
    "SELECT max(started_at) AS at FROM source_sync_history WHERE trigger IN ('scheduled', 'manual')")).rows[0]?.at;
  const published = await latestFull(db);
  // Répartition des niveaux de risque (par score) et indicateurs V2 : tous lus en base.
  const levels = (await db.query(
    `SELECT count(*)::int AS total,
            count(*) FILTER (WHERE score < 25)::int AS l0, count(*) FILTER (WHERE score >= 25 AND score < 50)::int AS l1,
            count(*) FILTER (WHERE score >= 50 AND score < 75)::int AS l2, count(*) FILTER (WHERE score >= 75)::int AS l3,
            count(*) FILTER (WHERE spoofing_suspected)::int AS spoofing,
            COALESCE(round(avg(confidence_pct))::int, 0) AS avg_confidence
     FROM phone_reputation WHERE status <> 'expired'`)).rows[0] ?? {};
  const newReports = (await db.query(
    `SELECT count(*) FILTER (WHERE created_at > $1)::int AS d1, count(*) FILTER (WHERE created_at > $2)::int AS d7 FROM phone_reports`,
    [new Date(now.getTime() - 86_400_000).toISOString(), new Date(now.getTime() - 7 * 86_400_000).toISOString()])).rows[0] ?? {};
  const privacy = (await db.query(
    `SELECT count(*) FILTER (WHERE closed_at IS NULL)::int AS open,
            count(*) FILTER (WHERE closed_at IS NULL AND request_type = 'rectification')::int AS rectification,
            count(*) FILTER (WHERE closed_at IS NULL AND request_type = 'erasure')::int AS erasure,
            count(*) FILTER (WHERE closed_at IS NULL AND due_at < $1)::int AS overdue
     FROM privacy_requests`, [now.toISOString()])).rows[0] ?? {};
  const alerts = (await db.query("SELECT count(*)::int AS open, count(*) FILTER (WHERE severity = 'critical')::int AS critical FROM admin_alerts WHERE acknowledged_at IS NULL")).rows[0] ?? {};
  const ranges = (await db.query('SELECT count(*)::int AS n FROM phone_number_ranges')).rows[0];
  const flagged = (await db.query("SELECT count(*)::int AS n, count(*) FILTER (WHERE kind IN ('telemarketing_block', 'telemarketing_allocation'))::int AS telemarketing, count(*) FILTER (WHERE kind = 'voip_range')::int AS voip FROM number_range_flags")).rows[0];
  return {
    generatedAt: now.toISOString(),
    numbers: { registered: count(levels.total), averageConfidencePct: count(levels.avg_confidence), spoofingSuspected: count(levels.spoofing) },
    riskLevels: { negligible_0_24: count(levels.l0), low_25_49: count(levels.l1), high_50_74: count(levels.l2), critical_75_100: count(levels.l3) },
    newReports: { last24h: count(newReports.d1), last7d: count(newReports.d7) },
    privacyRequests: { open: count(privacy.open), rectification: count(privacy.rectification), erasure: count(privacy.erasure), overdue: count(privacy.overdue) },
    alerts: { open: count(alerts.open), critical: count(alerts.critical) },
    /** Plages (ARCEP) : information réglementaire distincte des numéros individuels signalés. */
    numberRanges: { total: count(ranges?.n), flaggedByLists: { total: count(flagged?.n), telemarketing: count(flagged?.telemarketing), voip: count(flagged?.voip), reuse: 'internal_only' } },
    numbersByStatus: Object.fromEntries(byStatus.map(row => [String(row.status), count(row.n)])),
    flags: { quarantined: count(flags.quarantined), campaignSuspected: count(flags.campaigns), moderatorVerified: count(flags.moderator_verified) },
    reports: { pending: count(reports.pending), commentsPending: count(reports.comments_pending), last24h: count(reports.last_24h), total: count(reports.total) },
    openDisputes: count(disputes?.n),
    sources: sources.map(row => ({
      name: String(row.name), enabled: row.enabled === true, licenseValidated: row.license_validated === true,
      redistributionAllowed: row.redistribution_allowed === true, license: row.license === null ? null : String(row.license),
      refreshIntervalHours: count(row.refresh_interval_hours), lastSyncAt: iso(row.last_sync_at),
      lastOutcome: row.last_outcome === null ? null : String(row.last_outcome), lastError: row.last_error === null ? null : String(row.last_error),
    })),
    recentErrors: errors.map(row => ({ source: row.source_name === null ? null : String(row.source_name), at: iso(row.started_at), error: row.error_code === null ? null : String(row.error_code) })),
    lastSyncAt: iso(lastSync),
    published: published ? { version: String(published.version), publishedAt: iso(published.published_at) } : null,
  };
}

export async function syncHistory(db: Database, limit = 30) {
  const rows = (await db.query(
    `SELECT source_name, started_at, finished_at, outcome, rows_read, rows_rejected, rows_written, error_code, trigger
     FROM source_sync_history ORDER BY started_at DESC, id DESC LIMIT $1`, [Math.min(Math.max(limit, 1), 200)])).rows;
  return rows.map(row => ({
    source: row.source_name === null ? null : String(row.source_name), startedAt: iso(row.started_at), finishedAt: iso(row.finished_at),
    outcome: String(row.outcome), rowsRead: count(row.rows_read), rowsRejected: count(row.rows_rejected), rowsWritten: count(row.rows_written),
    error: row.error_code === null ? null : String(row.error_code), trigger: String(row.trigger),
  }));
}

/** Fiche d'un numéro pour la modération : état, historique des changements ; jamais d'identifiant d'installation. */
export async function numberDetail(db: Database, phone: string) {
  if (!phonePattern.test(phone)) throw new Error('invalid_phone');
  const current = (await db.query(
    `SELECT status, score, dominant_category, independent_reports, quarantined, moderator_verified, campaign_suspected, expires_at, last_seen_at,
            moderator_category, moderator_note
     FROM phone_reputation WHERE phone_number = $1`, [phone])).rows[0];
  if (!current) return null;
  const history = (await db.query(
    `SELECT old_status, new_status, new_score, reason, actor, created_at FROM phone_reputation_history
     WHERE phone_number = $1 ORDER BY created_at DESC, id DESC LIMIT 20`, [phone])).rows;
  const exception = (await db.query('SELECT reason FROM phone_exceptions WHERE phone_number = $1', [phone])).rows[0];
  return {
    phoneNumber: phone, status: String(current.status), score: count(current.score),
    category: current.dominant_category === null ? null : String(current.dominant_category), independentReports: count(current.independent_reports),
    quarantined: current.quarantined === true, moderatorVerified: current.moderator_verified === true, campaignSuspected: current.campaign_suspected === true,
    moderatorCategory: current.moderator_category === null ? null : String(current.moderator_category),
    moderatorNote: current.moderator_note === null ? null : String(current.moderator_note),
    expiresAt: iso(current.expires_at), lastSeenAt: iso(current.last_seen_at), exception: exception ? String(exception.reason) : null,
    /** Plages (listes tierces, usage interne) contenant ce numéro : contexte, jamais une preuve. */
    rangeFlags: await lookupRangeFlags(db, phone),
    history: history.map(row => ({ from: row.old_status === null ? null : String(row.old_status), to: String(row.new_status), score: count(row.new_score), reason: row.reason === null ? null : String(row.reason), actor: row.actor === null ? null : String(row.actor), at: iso(row.created_at) })),
  };
}

export async function listDisputes(db: Database, status: 'open' | 'all' = 'open', limit = 50) {
  const rows = (await db.query(
    `SELECT id, phone_number, status, decision_note, opened_at, closed_at, privacy_request_id FROM phone_disputes
     ${status === 'open' ? 'WHERE closed_at IS NULL' : ''} ORDER BY opened_at DESC LIMIT $1`, [Math.min(Math.max(limit, 1), 200)])).rows;
  return rows.map(row => ({
    id: String(row.id), phoneNumber: String(row.phone_number), status: String(row.status), note: row.decision_note === null ? null : String(row.decision_note),
    openedAt: iso(row.opened_at), closedAt: iso(row.closed_at), privacyRequestId: row.privacy_request_id === null ? null : String(row.privacy_request_id),
  }));
}

/** Ouvre une contestation : le numéro passe aussitôt en `disputed` et sort du document publié à la prochaine publication. */
export async function openDispute(db: Database, phone: string, actor: string, privacyRequestId?: string, now = new Date()): Promise<{ id: string }> {
  if (!phonePattern.test(phone)) throw new Error('invalid_phone');
  await db.query('INSERT INTO phone_reputation (phone_number) VALUES ($1) ON CONFLICT (phone_number) DO NOTHING', [phone]);
  const id = String((await db.query('INSERT INTO phone_disputes (phone_number, privacy_request_id) VALUES ($1, $2) RETURNING id', [phone, privacyRequestId ?? null])).rows[0]?.id);
  await refreshReputation(db, phone, { now, actor: `moderator:${actor}`.slice(0, 64), reason: 'dispute_opened' });
  return { id };
}

/**
 * Clôture : « accepted » = la contestation est fondée (retrait de la décision humaine + exception pour ne plus qualifier ce numéro) ;
 * « rejected » = la contestation est écartée, l'évaluation reprend son cours.
 */
export async function resolveDispute(db: Database, id: string, outcome: 'accepted' | 'rejected', note: string, actor: string, now = new Date()): Promise<{ phoneNumber: string } | null> {
  const dispute = (await db.query('SELECT phone_number, closed_at FROM phone_disputes WHERE id = $1', [id])).rows[0];
  if (!dispute || dispute.closed_at !== null) return null;
  const phone = String(dispute.phone_number);
  await db.query('UPDATE phone_disputes SET status = $2, decision_note = $3, closed_at = $4 WHERE id = $1', [id, outcome, note.slice(0, 1000), now.toISOString()]);
  if (outcome === 'accepted') {
    await unverifyNumber(db, phone, actor, now);
    await addException(db, phone, `dispute_accepted:${note}`.slice(0, 300), actor, now);
  } else {
    await refreshReputation(db, phone, { now, actor: `moderator:${actor}`.slice(0, 64), reason: 'dispute_rejected' });
  }
  return { phoneNumber: phone };
}

/** Une cellule CSV : jamais de formule exécutable par un tableur, guillemets doublés. */
export function csvCell(value: string | number): string {
  const text = String(value);
  const safe = /^[=@\t\r]/.test(text) || (/^-/.test(text) && !/^-?[0-9.]+$/.test(text)) ? `'${text}` : text;
  return /[",\n\r]/.test(safe) ? `"${safe.replace(/"/g, '""')}"` : safe;
}

/**
 * Export limité aux données redistribuables : exactement les numéros publiables (mêmes règles que le document signé).
 * Aucun commentaire, aucun identifiant d'installation, aucune donnée de source non redistribuable.
 */
export async function exportPublishableCsv(db: Database, options: { includeSuspicious: boolean; now?: Date }): Promise<string> {
  const entries = await selectPublishable(db, { now: options.now ?? new Date(), includeSuspicious: options.includeSuspicious });
  const lines = ['phone_number,status,category,confidence,last_seen_at'];
  for (const e of entries) lines.push([e.phoneNumber, e.status, e.category, e.confidence, e.lastSeenAt].map(csvCell).join(','));
  return `${lines.join('\n')}\n`;
}

export async function listAlerts(db: Database, status: 'open' | 'all' = 'open', limit = 100) {
  const rows = (await db.query(
    `SELECT id, created_at, kind, severity, source_name, message, acknowledged_at, acknowledged_by, notified_at FROM admin_alerts
     ${status === 'open' ? 'WHERE acknowledged_at IS NULL' : ''} ORDER BY created_at DESC, id DESC LIMIT $1`, [Math.min(Math.max(limit, 1), 500)])).rows;
  return rows.map(r => ({
    id: count(r.id), createdAt: iso(r.created_at), kind: String(r.kind), severity: String(r.severity), source: r.source_name === null ? null : String(r.source_name),
    message: String(r.message), acknowledgedAt: iso(r.acknowledged_at), acknowledgedBy: r.acknowledged_by === null ? null : String(r.acknowledged_by), notifiedAt: iso(r.notified_at),
  }));
}

export async function acknowledgeAlert(db: Database, id: number, actor: string): Promise<boolean> {
  const result = await db.query("UPDATE admin_alerts SET acknowledged_at = now(), acknowledged_by = $2 WHERE id = $1 AND acknowledged_at IS NULL RETURNING id", [id, actor.slice(0, 64)]);
  return result.rows.length > 0;
}

export async function importReports(db: Database, limit = 20) {
  const rows = (await db.query('SELECT id, started_at, finished_at, trigger, status, report FROM import_reports ORDER BY started_at DESC, id DESC LIMIT $1', [Math.min(Math.max(limit, 1), 100)])).rows;
  return rows.map(r => ({ id: count(r.id), startedAt: iso(r.started_at), finishedAt: iso(r.finished_at), trigger: String(r.trigger), status: String(r.status), report: r.report }));
}

/** Plages de démarchage (décision Arcep) et nombre de tranches attribuées dans chacune : jamais des numéros « frauduleux ». */
export async function telemarketingRanges(db: Database) {
  const rows = (await db.query(
    `SELECT t.prefix, t.legal_basis, t.source_url, t.verified_at,
            (SELECT count(*)::int FROM phone_number_ranges r WHERE r.prefix LIKE t.prefix || '%') AS allocated_ranges
     FROM telemarketing_prefixes t ORDER BY t.prefix`)).rows;
  return rows.map(r => ({ prefix: String(r.prefix), legalBasis: String(r.legal_basis), sourceUrl: String(r.source_url), verifiedAt: iso(r.verified_at), allocatedRanges: count(r.allocated_ranges) }));
}
