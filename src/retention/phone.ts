import type { Database } from '../app.js';

/**
 * Durées de conservation PROPOSÉES pour les données de réputation des numéros (à valider par l'éditeur ;
 * à reporter dans la politique de conservation et la politique de confidentialité).
 */
export const phoneRetention = {
  pendingReportDays: 90,
  rejectedReportDays: 30,
  acceptedReportDays: 365,
  commentDays: 90,           // minimisation : le texte libre est effacé bien avant le signalement
  historyDays: 365,
  expiredReputationGraceDays: 30,
  expiredSignalGraceDays: 30,
} as const;

export interface PhoneRetentionResult {
  reportsDeleted: number;
  commentsCleared: number;
  reputationsExpired: number;
  reputationsDeleted: number;
  historyDeleted: number;
  signalsDeleted: number;
}

const count = (result: { rows: Record<string, unknown>[] }): number => result.rows.length;
const days = (n: number) => `${n} days`;

/** Idempotent : chaque requête ne touche que des données échues. */
export async function runPhoneRetention(db: Database): Promise<PhoneRetentionResult> {
  const r = phoneRetention;
  const reportsDeleted = count(await db.query(
    `DELETE FROM phone_reports WHERE
       (status = 'pending_verification' AND created_at < now() - $1::interval) OR
       (status IN ('rejected', 'discarded') AND created_at < now() - $2::interval) OR
       (status = 'accepted' AND created_at < now() - $3::interval) RETURNING id`,
    [days(r.pendingReportDays), days(r.rejectedReportDays), days(r.acceptedReportDays)]));
  const commentsCleared = count(await db.query(
    `UPDATE phone_reports SET comment = NULL WHERE comment IS NOT NULL AND created_at < now() - $1::interval RETURNING id`, [days(r.commentDays)]));
  const reputationsExpired = count(await db.query(
    `UPDATE phone_reputation SET status = 'expired', updated_at = now()
     WHERE expires_at <= now() AND status NOT IN ('expired', 'unknown', 'disputed') RETURNING id`));
  const reputationsDeleted = count(await db.query(
    `DELETE FROM phone_reputation WHERE status IN ('expired', 'unknown') AND expires_at < now() - $1::interval RETURNING id`,
    [days(r.expiredReputationGraceDays)]));
  const historyDeleted = count(await db.query(
    `DELETE FROM phone_reputation_history WHERE created_at < now() - $1::interval RETURNING id`, [days(r.historyDays)]));
  const signalsDeleted = count(await db.query(
    `DELETE FROM phone_external_signals WHERE expires_at < now() - $1::interval RETURNING id`, [days(r.expiredSignalGraceDays)]));
  return { reportsDeleted, commentsCleared, reputationsExpired, reputationsDeleted, historyDeleted, signalsDeleted };
}
