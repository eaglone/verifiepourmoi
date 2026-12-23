import type { Database } from '../app.js';
import { lookupRangeFlags, rangeContextOf } from '../moderation/importRanges.js';
import { computeReputation, type ExternalSignal, type ReportSignal, type ReputationResult } from './engine.js';

const toDate = (value: unknown): Date => (value instanceof Date ? value : new Date(String(value)));

/** Seuils de détection de campagne de faux signalements (voir docs/api.md). */
export const campaignThresholds = { distinctInstallationsPerHour: 8, minReporters: 5 } as const;

export async function detectCampaign(db: Database, phone: string, now: Date): Promise<boolean> {
  const result = await db.query(
    `WITH r AS (
       SELECT installation_hash, created_at FROM phone_reports
       WHERE phone_number = $1 AND status IN ('pending_verification', 'accepted')
         AND created_at > $2::timestamptz - INTERVAL '90 days')
     SELECT
       (SELECT count(DISTINCT installation_hash)::int FROM r WHERE created_at > $2::timestamptz - INTERVAL '1 hour') AS last_hour,
       (SELECT count(DISTINCT installation_hash)::int FROM r) AS reporters,
       (SELECT count(DISTINCT r.installation_hash)::int FROM r
         WHERE (SELECT min(p.created_at) FROM phone_reports p WHERE p.installation_hash = r.installation_hash)
               > $2::timestamptz - INTERVAL '24 hours') AS fresh`,
    [phone, now.toISOString()]);
  const row = result.rows[0] ?? {};
  const lastHour = Number(row.last_hour ?? 0);
  const reporters = Number(row.reporters ?? 0);
  const fresh = Number(row.fresh ?? 0);
  return lastHour >= campaignThresholds.distinctInstallationsPerHour
    || (reporters >= campaignThresholds.minReporters && fresh === reporters);
}

/**
 * Recalcule les réputations non expirées, les plus anciennes d'abord (la décroissance temporelle fait évoluer les scores
 * même sans nouveau signalement). Borné par `limit` pour qu'une exécution reste courte.
 */
export async function recomputeStale(db: Database, now: Date, limit = 2000): Promise<number> {
  const rows = (await db.query(
    `SELECT phone_number FROM phone_reputation WHERE status <> 'expired' ORDER BY updated_at ASC LIMIT $1`, [limit])).rows;
  for (const row of rows) await refreshReputation(db, String(row.phone_number), { now, reason: 'scheduled_recompute' });
  return rows.length;
}

/**
 * Recalcule et enregistre la réputation d'un numéro. N'écrit rien pour un numéro sans signal ni ligne existante.
 * Chaque changement de statut ou de score est tracé dans phone_reputation_history.
 */
export async function refreshReputation(
  db: Database, phone: string, options: { now?: Date; actor?: string; reason?: string } = {},
): Promise<ReputationResult> {
  const now = options.now ?? new Date();
  const actor = options.actor ?? 'engine';
  const reason = options.reason ?? 'recompute';

  const reports = (await db.query(
    `SELECT installation_hash, category, created_at FROM phone_reports
     WHERE phone_number = $1 AND status IN ('pending_verification', 'accepted')`, [phone])).rows
    .map((row): ReportSignal => ({ installationHash: String(row.installation_hash), category: String(row.category), createdAt: toDate(row.created_at) }));

  const external = (await db.query(
    `SELECT e.confidence, e.category, e.last_seen_at, e.expires_at, s.reliability_pct, s.upstream_group,
            (s.enabled AND s.license_validated AND s.status = 'active') AS usable
     FROM phone_external_signals e JOIN threat_sources s ON s.name = e.source
     WHERE e.phone_number = $1`, [phone])).rows
    .map((row): ExternalSignal => ({
      confidence: Number(row.confidence), category: row.category === null ? null : String(row.category),
      lastSeenAt: toDate(row.last_seen_at), expiresAt: toDate(row.expires_at), usable: row.usable === true,
      reliability: Number(row.reliability_pct ?? 50), upstreamGroup: row.upstream_group === null ? undefined : String(row.upstream_group),
    }));
  // Source et URL d'origine principales : le signal externe utilisable le plus fort, sinon la communauté.
  const strongest = (await db.query(
    `SELECT e.source, COALESCE(e.source_url, s.source_url) AS origin_url
     FROM phone_external_signals e JOIN threat_sources s ON s.name = e.source
     WHERE e.phone_number = $1 AND s.enabled AND s.license_validated AND s.status = 'active' AND e.expires_at > $2::timestamptz
     ORDER BY e.confidence * s.reliability_pct DESC LIMIT 1`, [phone, now.toISOString()])).rows[0];
  const primarySource = strongest ? String(strongest.source) : reports.length > 0 ? 'community' : null;
  const primaryUrl = strongest?.origin_url ? String(strongest.origin_url) : null;
  // Contexte de plage (démarchage / VoIP) : visible en administration, sans effet sur le score ni sur le statut.
  const rangeFlag = rangeContextOf(await lookupRangeFlags(db, phone));
  const anyDispute = (await db.query('SELECT 1 FROM phone_disputes WHERE phone_number = $1 LIMIT 1', [phone])).rows.length > 0;

  const existing = (await db.query(
    'SELECT status, score, moderator_verified, campaign_suspected, quarantined, moderator_category FROM phone_reputation WHERE phone_number = $1', [phone])).rows[0];
  const isException = (await db.query('SELECT 1 FROM phone_exceptions WHERE phone_number = $1', [phone])).rows.length > 0;
  const hasOpenDispute = (await db.query('SELECT 1 FROM phone_disputes WHERE phone_number = $1 AND closed_at IS NULL', [phone])).rows.length > 0;

  const campaignSuspected = existing?.campaign_suspected === true || await detectCampaign(db, phone, now);
  const result = computeReputation({
    now, reports, external, isException, hasOpenDispute, campaignSuspected,
    moderatorVerified: existing?.moderator_verified === true,
    quarantined: existing?.quarantined === true,
  });

  if (!existing && result.status === 'unknown') return result;

  const lastSeen = result.lastSeenAt ?? now;
  const expires = result.expiresAt ?? new Date(now.getTime() + 90 * 86_400_000);
  await db.query(
    `INSERT INTO phone_reputation (phone_number, status, score, dominant_category, spoofing_risk, independent_reports,
                                   campaign_suspected, first_seen_at, last_seen_at, expires_at, updated_at,
                                   confidence_pct, independent_sources, last_verified_at, moderation_status, spoofing_suspected,
                                   dispute_status, primary_source, primary_source_url, range_flag)
     VALUES ($1, $2, $3, $4, TRUE, $5, $6, $7, $7, $8, $9, $10, $11, $9, $12, $13, $14, $15, $16, $17)
     ON CONFLICT (phone_number) DO UPDATE SET
       status = EXCLUDED.status, score = EXCLUDED.score, dominant_category = EXCLUDED.dominant_category,
       independent_reports = EXCLUDED.independent_reports, campaign_suspected = EXCLUDED.campaign_suspected,
       first_seen_at = LEAST(phone_reputation.first_seen_at, EXCLUDED.first_seen_at),
       last_seen_at = GREATEST(phone_reputation.last_seen_at, EXCLUDED.last_seen_at),
       expires_at = EXCLUDED.expires_at, updated_at = EXCLUDED.updated_at,
       confidence_pct = EXCLUDED.confidence_pct, independent_sources = EXCLUDED.independent_sources,
       last_verified_at = EXCLUDED.last_verified_at, moderation_status = EXCLUDED.moderation_status,
       spoofing_suspected = EXCLUDED.spoofing_suspected, dispute_status = EXCLUDED.dispute_status,
       primary_source = EXCLUDED.primary_source, primary_source_url = EXCLUDED.primary_source_url, range_flag = EXCLUDED.range_flag`,
    // La catégorie choisie par le modérateur prime sur celle déduite des signalements.
    [phone, result.status, result.score, existing?.moderator_category ? String(existing.moderator_category) : result.dominantCategory, result.independentReports, campaignSuspected,
      lastSeen.toISOString(), expires.toISOString(), now.toISOString(),
      result.confidence, result.independentSources,
      existing?.quarantined === true ? 'quarantined' : existing?.moderator_verified === true ? 'verified' : 'none',
      result.spoofingSuspected, hasOpenDispute ? 'open' : anyDispute ? 'closed' : 'none', primarySource, primaryUrl, rangeFlag]);

  if (!existing || existing.status !== result.status || Number(existing.score) !== result.score) {
    await db.query(
      `INSERT INTO phone_reputation_history (phone_number, old_status, new_status, old_score, new_score, reason, actor)
       VALUES ($1, $2, $3, $4, $5, $6, $7)`,
      [phone, existing?.status ?? null, result.status, existing ? Number(existing.score) : null, result.score, reason, actor]);
  }
  return result;
}
