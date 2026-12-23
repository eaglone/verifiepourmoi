import type { Database } from '../app.js';
import { reportCategories } from '../reports/phoneReports.js';
import { refreshReputation } from '../reputation/store.js';

export type ReportDecision = 'accept' | 'reject' | 'discard' | 'approve_comment' | 'reject_comment';
const phonePattern = /^\+[1-9][0-9]{1,14}$/;

export interface PendingReport {
  id: string;
  phoneNumber: string;
  category: string;
  approximateDate: string;
  comment: string | null;
  commentStatus: string;
  createdAt: string;
}

const iso = (value: unknown) => (value instanceof Date ? value.toISOString() : String(value));

/** File de modération : seuls les modérateurs voient les commentaires (jamais publiés avant approbation). */
export async function listPending(db: Database, limit = 50): Promise<PendingReport[]> {
  const rows = (await db.query(
    `SELECT id, phone_number, category, approximate_date, comment, comment_status, created_at
     FROM phone_reports WHERE status = 'pending_verification' ORDER BY created_at LIMIT $1`, [Math.min(Math.max(limit, 1), 200)])).rows;
  return rows.map(row => ({
    id: String(row.id), phoneNumber: String(row.phone_number), category: String(row.category),
    approximateDate: row.approximate_date instanceof Date ? row.approximate_date.toISOString().slice(0, 10) : String(row.approximate_date),
    comment: row.comment === null ? null : String(row.comment), commentStatus: String(row.comment_status), createdAt: iso(row.created_at),
  }));
}

export async function moderateReport(
  db: Database, reportId: string, decision: ReportDecision, moderator: string, reason?: string, now = new Date(),
): Promise<{ phoneNumber: string } | null> {
  const report = (await db.query('SELECT phone_number FROM phone_reports WHERE id = $1', [reportId])).rows[0];
  if (!report) return null;
  const phone = String(report.phone_number);
  const update: Record<ReportDecision, string> = {
    accept: "status = 'accepted'",
    reject: "status = 'rejected'",
    discard: "status = 'discarded'",
    approve_comment: "comment_status = 'approved'",
    // Un commentaire refusé est effacé, pas seulement masqué.
    reject_comment: "comment_status = 'rejected', comment = NULL",
  };
  await db.query(`UPDATE phone_reports SET ${update[decision]} WHERE id = $1`, [reportId]);
  await db.query('INSERT INTO phone_report_moderation (report_id, decision, reason, moderator) VALUES ($1, $2, $3, $4)',
    [reportId, decision, reason?.slice(0, 300) ?? null, moderator.slice(0, 64)]);
  await refreshReputation(db, phone, { now, actor: `moderator:${moderator}`.slice(0, 64), reason: `report_${decision}` });
  return { phoneNumber: phone };
}

function requirePhone(phone: string): void {
  if (!phonePattern.test(phone)) throw new Error('invalid_phone');
}

async function setFlags(db: Database, phone: string, assignments: string, moderator: string, reason: string, now: Date): Promise<void> {
  requirePhone(phone);
  await db.query(
    `INSERT INTO phone_reputation (phone_number) VALUES ($1) ON CONFLICT (phone_number) DO NOTHING`, [phone]);
  await db.query(`UPDATE phone_reputation SET ${assignments}, updated_at = $2 WHERE phone_number = $1`, [phone, now.toISOString()]);
  await refreshReputation(db, phone, { now, actor: `moderator:${moderator}`.slice(0, 64), reason });
}

/** Décision humaine : seule voie (avec source externe validée + signalements) vers verified_threat. */
export async function verifyNumber(
  db: Database, phone: string, moderator: string, now = new Date(), options: { category?: string; note?: string } = {},
): Promise<void> {
  requirePhone(phone);
  if (options.category !== undefined && !(reportCategories as readonly string[]).includes(options.category)) throw new Error('invalid_category');
  const note = options.note?.trim().slice(0, 500) || null;
  await db.query('INSERT INTO phone_reputation (phone_number) VALUES ($1) ON CONFLICT (phone_number) DO NOTHING', [phone]);
  // Le motif reste interne : stocké ici et dans l'historique, jamais publié ni renvoyé à l'app.
  await db.query(
    `UPDATE phone_reputation SET moderator_verified = TRUE, campaign_suspected = FALSE,
            moderator_category = $3, moderator_note = $4, updated_at = $2 WHERE phone_number = $1`,
    [phone, now.toISOString(), options.category ?? null, note]);
  await refreshReputation(db, phone, {
    now, actor: `moderator:${moderator}`.slice(0, 64), reason: (note ? `moderator_verified: ${note}` : 'moderator_verified').slice(0, 200),
  });
}
export const unverifyNumber = (db: Database, phone: string, moderator: string, now = new Date()) =>
  setFlags(db, phone, 'moderator_verified = FALSE, moderator_category = NULL, moderator_note = NULL', moderator, 'moderator_unverified', now);
export const quarantineNumber = (db: Database, phone: string, moderator: string, now = new Date()) =>
  setFlags(db, phone, 'quarantined = TRUE', moderator, 'quarantined', now);
export const releaseNumber = (db: Database, phone: string, moderator: string, now = new Date()) =>
  setFlags(db, phone, 'quarantined = FALSE', moderator, 'released', now);
export const clearCampaign = (db: Database, phone: string, moderator: string, now = new Date()) =>
  setFlags(db, phone, 'campaign_suspected = FALSE', moderator, 'campaign_cleared', now);

export async function addException(db: Database, phone: string, reason: string, moderator: string, now = new Date()): Promise<void> {
  requirePhone(phone);
  await db.query('INSERT INTO phone_exceptions (phone_number, reason, created_by) VALUES ($1, $2, $3) ON CONFLICT (phone_number) DO NOTHING',
    [phone, reason.slice(0, 300), moderator.slice(0, 64)]);
  await refreshReputation(db, phone, { now, actor: `moderator:${moderator}`.slice(0, 64), reason: 'exception_added' });
}

export async function removeException(db: Database, phone: string, moderator: string, now = new Date()): Promise<void> {
  requirePhone(phone);
  await db.query('DELETE FROM phone_exceptions WHERE phone_number = $1', [phone]);
  await refreshReputation(db, phone, { now, actor: `moderator:${moderator}`.slice(0, 64), reason: 'exception_removed' });
}
