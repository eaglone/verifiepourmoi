import type { Database } from '../app.js';

/**
 * Durées de conservation PROPOSÉES, à valider par l'éditeur (voir docs/legal/POLITIQUE_CONSERVATION.md).
 * Les modifier ici impose de mettre à jour ce document et la politique de confidentialité.
 */
export const retention = {
  reporterTokenDays: 2,          // la déduplication est quotidienne : le jeton ne sert plus ensuite
  pendingReportDays: 90,         // signalement jamais modéré : expiration
  rejectedReportDays: 30,
  approvedReportDays: 365,
  expiredThreatGraceDays: 30,    // indicateur expiré ou rejeté : suppression après ce délai
  requestContactScrubDays: 30,   // e-mail et message d'une demande de droits effacés après clôture
  requestRecordDays: 365,        // trace de la demande (preuve du respect du délai) après clôture
} as const;

export interface RetentionResult {
  reporterTokensCleared: number;
  reportsDeleted: number;
  threatsExpired: number;
  threatsDeleted: number;
  requestsScrubbed: number;
  requestsDeleted: number;
}

const count = (result: { rows: Record<string, unknown>[] }): number => result.rows.length;

/** Applique toutes les règles d'expiration. Idempotent ; chaque requête ne touche que des données échues. */
export async function runRetention(db: Database): Promise<RetentionResult> {
  const day = (n: number) => `${n} days`;
  const reporterTokensCleared = count(await db.query(
    `UPDATE community_reports SET reporter_token = NULL
     WHERE reporter_token IS NOT NULL AND created_at < now() - $1::interval RETURNING id`, [day(retention.reporterTokenDays)]));
  const reportsDeleted = count(await db.query(
    `DELETE FROM community_reports WHERE
       (moderation_status = 'pending' AND created_at < now() - $1::interval) OR
       (moderation_status = 'rejected' AND created_at < now() - $2::interval) OR
       (moderation_status = 'approved' AND created_at < now() - $3::interval) RETURNING id`,
    [day(retention.pendingReportDays), day(retention.rejectedReportDays), day(retention.approvedReportDays)]));
  const domainsExpired = count(await db.query(
    `UPDATE threat_domains SET status = 'expired' WHERE status = 'verified' AND expires_at <= now() RETURNING id`));
  const phonesExpired = count(await db.query(
    `UPDATE threat_phone_numbers SET verification_status = 'rejected'
     WHERE verification_status = 'verified' AND expires_at <= now() RETURNING id`));
  const grace = day(retention.expiredThreatGraceDays);
  const domainsDeleted = count(await db.query(
    `DELETE FROM threat_domains WHERE status IN ('expired', 'rejected') AND expires_at < now() - $1::interval RETURNING id`, [grace]));
  const phonesDeleted = count(await db.query(
    `DELETE FROM threat_phone_numbers WHERE verification_status = 'rejected' AND expires_at < now() - $1::interval RETURNING id`, [grace]));
  const requestsScrubbed = count(await db.query(
    `UPDATE privacy_requests SET contact_email = NULL, message = NULL
     WHERE closed_at IS NOT NULL AND closed_at < now() - $1::interval
       AND (contact_email IS NOT NULL OR message IS NOT NULL) RETURNING id`, [day(retention.requestContactScrubDays)]));
  const requestsDeleted = count(await db.query(
    `DELETE FROM privacy_requests WHERE closed_at IS NOT NULL AND closed_at < now() - $1::interval RETURNING id`, [day(retention.requestRecordDays)]));
  return {
    reporterTokensCleared, reportsDeleted,
    threatsExpired: domainsExpired + phonesExpired,
    threatsDeleted: domainsDeleted + phonesDeleted,
    requestsScrubbed, requestsDeleted,
  };
}
