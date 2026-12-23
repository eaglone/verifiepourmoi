import { createHash, createHmac, randomBytes, timingSafeEqual } from 'node:crypto';
import type { Database } from '../app.js';
import { refreshReputation } from '../reputation/store.js';

/** Les 9 catégories PUBLIÉES : seules celles-ci sont renvoyées à l'app (compatibilité avec la version soumise à Apple). */
export const phoneCategories = [
  'commercial_solicitation', 'fake_bank_advisor', 'fake_parcel', 'fake_tech_support',
  'government_impersonation', 'investment_scam', 'silent_call', 'fraudulent_sms', 'other_suspicious',
] as const;
export type PhoneCategory = (typeof phoneCategories)[number];

/** Catégories ACCEPTÉES en signalement : les 9 historiques + 3 nouvelles (ajout rétrocompatible). */
export const reportCategories = [...phoneCategories, 'phishing', 'automated_call', 'identity_theft'] as const;
export type ReportCategory = (typeof reportCategories)[number];

const publishedMapping: Record<string, PhoneCategory> = {
  phishing: 'fraudulent_sms', automated_call: 'commercial_solicitation', identity_theft: 'other_suspicious',
};
/** Convertit toute catégorie interne en l'une des 9 catégories publiées. Inconnue → other_suspicious. */
export function toPublishedCategory(category: string | null | undefined): PhoneCategory {
  if (category && (phoneCategories as readonly string[]).includes(category)) return category as PhoneCategory;
  return (category && publishedMapping[category]) || 'other_suspicious';
}

/** Limites persistantes (en base) : elles survivent au redémarrage, contrairement au limiteur par IP en mémoire. */
export const reportLimits = { perInstallationPerHour: 6, perInstallationPerDay: 20, perNumberPerDay: 200 } as const;

const sha256 = (value: string) => createHash('sha256').update(value).digest('hex');

/** Pseudonyme de l'installation : HMAC, jamais l'identifiant lui-même. Non réversible sans la clé du serveur. */
export function installationHash(secret: Buffer, installationId: string): string {
  return createHmac('sha256', secret).update(`installation|${installationId}`).digest('hex');
}

/** Retire caractères de contrôle et espaces superflus ; renvoie null si rien d'exploitable ne reste. */
export function sanitizeComment(raw: string | undefined): string | null {
  if (raw === undefined) return null;
  const cleaned = raw.normalize('NFKC').replace(/[\p{C}\p{Zl}\p{Zp}]/gu, ' ').replace(/\s+/g, ' ').trim().slice(0, 500);
  return cleaned.length > 0 ? cleaned : null;
}

/** Date approximative : AAAA-MM-JJ valide, pas dans le futur (tolérance d'un jour), pas plus ancienne que 90 jours. */
export function validApproximateDate(value: string, now: Date): boolean {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(value)) return false;
  const parsed = new Date(`${value}T00:00:00Z`);
  if (Number.isNaN(parsed.getTime()) || parsed.toISOString().slice(0, 10) !== value) return false;
  const ms = parsed.getTime();
  return ms <= now.getTime() + 86_400_000 && ms >= now.getTime() - 90 * 86_400_000;
}

export interface PhoneReportInput {
  phoneNumber: string;
  category: ReportCategory;
  approximateDate: string;
  comment?: string;
  installationId: string;
}

export type SubmitResult =
  | { kind: 'accepted'; id: string; trackingToken: string }
  | { kind: 'duplicate' }
  | { kind: 'rate_limited' };

async function count(db: Database, sql: string, values: unknown[]): Promise<number> {
  return Number((await db.query(sql, values)).rows[0]?.n ?? 0);
}

export async function submitPhoneReport(db: Database, secret: Buffer, input: PhoneReportInput, now = new Date()): Promise<SubmitResult> {
  const hash = installationHash(secret, input.installationId);
  const since = (interval: string) => new Date(now.getTime() - (interval === 'hour' ? 3_600_000 : 86_400_000)).toISOString();

  if (await count(db, 'SELECT count(*)::int AS n FROM phone_reports WHERE installation_hash = $1 AND created_at > $2', [hash, since('hour')]) >= reportLimits.perInstallationPerHour
    || await count(db, 'SELECT count(*)::int AS n FROM phone_reports WHERE installation_hash = $1 AND created_at > $2', [hash, since('day')]) >= reportLimits.perInstallationPerDay
    || await count(db, 'SELECT count(*)::int AS n FROM phone_reports WHERE phone_number = $1 AND created_at > $2', [input.phoneNumber, since('day')]) >= reportLimits.perNumberPerDay) {
    return { kind: 'rate_limited' };
  }

  // Numéro légitime connu : la réponse reste identique pour ne pas révéler la liste d'exceptions.
  const isException = (await db.query('SELECT 1 FROM phone_exceptions WHERE phone_number = $1', [input.phoneNumber])).rows.length > 0;
  const token = randomBytes(32).toString('hex');
  const inserted = await db.query(
    `INSERT INTO phone_reports (phone_number, category, approximate_date, comment, consent, installation_hash,
                                tracking_token_hash, status, created_at, report_day)
     VALUES ($1, $2, $3, $4, TRUE, $5, $6, $7, $8, $9)
     ON CONFLICT (phone_number, installation_hash, report_day) DO NOTHING RETURNING id`,
    [input.phoneNumber, input.category, input.approximateDate, sanitizeComment(input.comment), hash, sha256(token),
      isException ? 'discarded' : 'pending_verification', now.toISOString(), now.toISOString().slice(0, 10)]);
  const id = inserted.rows[0]?.id;
  if (typeof id !== 'string') return { kind: 'duplicate' };
  if (!isException) await refreshReputation(db, input.phoneNumber, { now, reason: 'new_report' });
  return { kind: 'accepted', id, trackingToken: token };
}

/** Statut public d'un signalement. Les écartés et rejetés sont tous deux « closed » : on ne révèle pas pourquoi. */
export async function reportStatus(db: Database, id: string, token: string): Promise<{ status: string; receivedAt: string } | null> {
  if (!/^[0-9a-f]{64}$/.test(token)) return null;
  const row = (await db.query('SELECT status, created_at, tracking_token_hash FROM phone_reports WHERE id = $1', [id])).rows[0];
  const expected = Buffer.from(String(row?.tracking_token_hash ?? '0'.repeat(64)), 'hex');
  if (!row || !timingSafeEqual(expected, Buffer.from(sha256(token), 'hex'))) return null;
  const status = row.status === 'pending_verification' || row.status === 'accepted' ? String(row.status) : 'closed';
  const created = row.created_at instanceof Date ? row.created_at.toISOString() : String(row.created_at);
  return { status, receivedAt: created };
}
