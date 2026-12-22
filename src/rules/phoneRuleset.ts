import { createHash, createPrivateKey, sign } from 'node:crypto';
import type { Database } from '../app.js';
import { withTransaction, type TransactionalDatabase } from '../db/tx.js';
import { phoneCategories } from '../reports/phoneReports.js';
import { canonicalJSON } from './publish.js';

export const PHONE_CHANNEL = 'phone_reputation';
const versionPattern = /^[0-9]{4}\.[0-9]{2}\.[0-9]{1,4}$/;

/** Limites : un dépassement fait échouer la publication, rien n'est tronqué silencieusement. */
export const phoneRulesetLimits = { maxEntries: 10_000, maxPayloadBytes: 1_500_000, maxDeltaChanges: 5_000, deltaBases: 3, maxValidDays: 30 } as const;

export type PublishedStatus = 'suspicious' | 'verified_threat';

export interface PhoneEntry {
  phoneNumber: string;
  status: PublishedStatus;
  category: string;
  confidence: number;
  lastSeenAt: string;
}

export function compareVersions(a: string, b: string): number {
  const left = a.split('.').map(Number);
  const right = b.split('.').map(Number);
  for (let i = 0; i < 3; i++) {
    const difference = (left[i] ?? 0) - (right[i] ?? 0);
    if (difference !== 0) return difference;
  }
  return 0;
}

/** Version suivante AAAA.MM.N : N+1 dans le même mois, sinon AAAA.MM.1 ; jamais inférieure ou égale à la dernière publiée. */
export function suggestNextVersion(latest: string | null, now: Date): string {
  const month = `${now.getUTCFullYear()}.${String(now.getUTCMonth() + 1).padStart(2, '0')}`;
  const candidate = `${month}.1`;
  if (!latest) return candidate;
  if (latest.startsWith(`${month}.`) || compareVersions(candidate, latest) <= 0) {
    const parts = latest.split('.');
    return `${parts[0]}.${parts[1]}.${Number(parts[2] ?? 0) + 1}`;
  }
  return candidate;
}

/** Ordre numérique croissant (longueur puis chiffres) : l'extension d'appels iOS exige des numéros triés. */
const byNumber = (a: PhoneEntry, b: PhoneEntry) => a.phoneNumber.length - b.phoneNumber.length || (a.phoneNumber < b.phoneNumber ? -1 : a.phoneNumber > b.phoneNumber ? 1 : 0);

/**
 * Numéros publiables. Exclus : expirés, en quarantaine, exceptions, contestations ouvertes, campagne suspectée
 * (sauf décision humaine) et tout numéro appuyé sur une source externe dont la licence n'autorise pas la redistribution
 * (sauf décision humaine, qui engage la responsabilité de l'éditeur et non celle du fournisseur).
 */
export async function selectPublishable(db: Database, options: { now: Date; includeSuspicious: boolean; onlyPhone?: string }): Promise<PhoneEntry[]> {
  const statuses = options.includeSuspicious ? ['verified_threat', 'suspicious'] : ['verified_threat'];
  const rows = (await db.query(
    `SELECT r.phone_number, r.status, r.score, r.dominant_category, r.last_seen_at
     FROM phone_reputation r
     WHERE r.status = ANY($1::text[]) AND r.expires_at > $2::timestamptz AND NOT r.quarantined
       AND ($3::text IS NULL OR r.phone_number = $3)
       AND NOT EXISTS (SELECT 1 FROM phone_exceptions x WHERE x.phone_number = r.phone_number)
       AND NOT EXISTS (SELECT 1 FROM phone_disputes d WHERE d.phone_number = r.phone_number AND d.closed_at IS NULL)
       AND (r.moderator_verified OR NOT r.campaign_suspected)
       AND (r.moderator_verified OR NOT EXISTS (
             SELECT 1 FROM phone_external_signals e JOIN threat_sources s ON s.name = e.source
             WHERE e.phone_number = r.phone_number AND e.expires_at > $2::timestamptz AND NOT s.redistribution_allowed))`,
    [statuses, options.now.toISOString(), options.onlyPhone ?? null])).rows;
  return rows.map((row): PhoneEntry => {
    const category = String(row.dominant_category ?? '');
    return {
      phoneNumber: String(row.phone_number),
      status: row.status === 'verified_threat' ? 'verified_threat' : 'suspicious',
      category: (phoneCategories as readonly string[]).includes(category) ? category : 'other_suspicious',
      // Arrondi à 5 points : la décroissance quotidienne ne doit pas faire « changer » chaque numéro à chaque version.
      confidence: Math.max(0, Math.min(100, Math.round(Number(row.score) / 5) * 5)),
      lastSeenAt: (row.last_seen_at instanceof Date ? row.last_seen_at : new Date(String(row.last_seen_at))).toISOString(),
    };
  }).sort(byNumber);
}

const entryKey = (e: PhoneEntry) => `${e.status}|${e.category}|${e.confidence}`;

export function diffEntries(previous: PhoneEntry[], next: PhoneEntry[]) {
  const before = new Map(previous.map(e => [e.phoneNumber, e]));
  const after = new Map(next.map(e => [e.phoneNumber, e]));
  const added = next.filter(e => !before.has(e.phoneNumber));
  const updated = next.filter(e => before.has(e.phoneNumber) && entryKey(before.get(e.phoneNumber)!) !== entryKey(e));
  const removed = previous.filter(e => !after.has(e.phoneNumber)).map(e => e.phoneNumber);
  return { added, updated, removed };
}

export const phonesChecksum = (entries: PhoneEntry[]) => createHash('sha256').update(canonicalJSON(entries)).digest('hex');

function timestamps(now: Date, validDays: number) {
  const generatedAt = Math.floor(now.getTime() / 1000);
  return { generatedAt, expiresAt: generatedAt + validDays * 86_400 };
}

export interface PublishSummary {
  version: string;
  previousVersion: string | null;
  suggestedNextVersion: string;
  entries: number;
  added: number;
  updated: number;
  removed: number;
  deltaBases: string[];
  fullBytes: number;
  includeSuspicious: boolean;
  dryRun: boolean;
}

export interface PublishOptions {
  version: string;
  now?: Date;
  includeSuspicious?: boolean;
  validDays?: number;
  dryRun?: boolean;
  /** Clé Ed25519 (PEM, hors dépôt et hors conteneur). Inutile en simulation. */
  privateKeyPEM?: string;
}

export async function latestFull(db: Database) {
  return (await db.query(
    `SELECT version, checksum, signature, payload, published_at FROM ruleset_versions
     WHERE channel = 'phone_reputation' AND kind = 'full' ORDER BY published_at DESC, id DESC LIMIT 1`)).rows[0];
}

/**
 * Publie une version complète et, pour les 3 versions complètes précédentes, un delta signé vers la nouvelle version
 * (un client en retard de trois versions au plus se met à jour en une seule étape). Tout est inséré dans une transaction.
 */
export async function publishPhoneReputation(db: TransactionalDatabase, options: PublishOptions): Promise<PublishSummary> {
  const now = options.now ?? new Date();
  const includeSuspicious = options.includeSuspicious ?? false;
  const validDays = options.validDays ?? 30;
  if (!versionPattern.test(options.version)) throw new Error('invalid_version');
  if (!Number.isInteger(validDays) || validDays < 1 || validDays > phoneRulesetLimits.maxValidDays) throw new Error('invalid_validity');

  const entries = await selectPublishable(db, { now, includeSuspicious });
  if (entries.length > phoneRulesetLimits.maxEntries) throw new Error('ruleset_too_large');

  const previousRows = (await db.query(
    `SELECT version, payload FROM ruleset_versions WHERE channel = 'phone_reputation' AND kind = 'full'
     ORDER BY published_at DESC, id DESC LIMIT $1`, [phoneRulesetLimits.deltaBases])).rows;
  const previousVersion = previousRows[0] ? String(previousRows[0].version) : null;
  if (previousVersion && compareVersions(options.version, previousVersion) <= 0) throw new Error('version_not_greater');

  const { generatedAt, expiresAt } = timestamps(now, validDays);
  const fullPayload = { type: 'phone-reputation', kind: 'full', version: options.version, generatedAt, expiresAt, phones: entries };
  const fullCanonical = canonicalJSON(fullPayload);
  const fullBytes = Buffer.byteLength(fullCanonical);
  if (fullBytes > phoneRulesetLimits.maxPayloadBytes) throw new Error('ruleset_too_large');
  const resultChecksum = phonesChecksum(entries);

  const deltas: { base: string; payload: Record<string, unknown>; canonical: string }[] = [];
  const latestDiff = previousRows[0] ? diffEntries((previousRows[0].payload as { phones?: PhoneEntry[] }).phones ?? [], entries) : null;
  for (const row of previousRows) {
    const base = String(row.version);
    const diff = diffEntries((row.payload as { phones?: PhoneEntry[] }).phones ?? [], entries);
    if (diff.added.length + diff.updated.length + diff.removed.length > phoneRulesetLimits.maxDeltaChanges) continue;
    const payload = {
      type: 'phone-reputation', kind: 'delta', version: options.version, baseVersion: base, generatedAt, expiresAt,
      added: diff.added, updated: diff.updated, removed: diff.removed, resultCount: entries.length, resultPhonesChecksum: resultChecksum,
    };
    const canonical = canonicalJSON(payload);
    if (Buffer.byteLength(canonical) >= fullBytes) continue; // un delta plus gros que le complet n'a aucun intérêt
    deltas.push({ base, payload, canonical });
  }

  const summary: PublishSummary = {
    version: options.version, previousVersion, suggestedNextVersion: suggestNextVersion(previousVersion, now),
    entries: entries.length, added: latestDiff ? latestDiff.added.length : entries.length,
    updated: latestDiff?.updated.length ?? 0, removed: latestDiff?.removed.length ?? 0,
    deltaBases: deltas.map(d => d.base), fullBytes, includeSuspicious, dryRun: options.dryRun === true,
  };
  if (options.dryRun) return summary;

  if (!options.privateKeyPEM) throw new Error('private_key_required');
  const key = createPrivateKey(options.privateKeyPEM);
  if (key.asymmetricKeyType !== 'ed25519') throw new Error('ed25519_key_required');
  const signed = (canonical: string) => ({
    checksum: createHash('sha256').update(canonical).digest('hex'),
    signature: sign(null, Buffer.from(canonical), key).toString('base64'),
  });

  await withTransaction(db, async tx => {
    const insert = `INSERT INTO ruleset_versions (channel, version, kind, base_version, checksum, signature, payload, published_at)
                    VALUES ('phone_reputation', $1, $2, $3, $4, $5, $6, $7)`;
    const full = signed(fullCanonical);
    await tx.query(insert, [options.version, 'full', null, full.checksum, full.signature, JSON.stringify(fullPayload), now.toISOString()]);
    for (const delta of deltas) {
      const s = signed(delta.canonical);
      await tx.query(insert, [options.version, 'delta', delta.base, s.checksum, s.signature, JSON.stringify(delta.payload), now.toISOString()]);
    }
  });
  return summary;
}

export interface PhoneReputationLookup {
  reputationStatus: 'unknown' | 'suspicious' | 'verified_threat' | 'disputed';
  confidence: number | null;
  category: string | null;
  lastSeenAt: string | null;
}

/**
 * Réputation exposée par /check/phone. Un simple « reported » ou « expired » reste « unknown » : un signalement isolé
 * ne doit jamais être visible publiquement. Mêmes règles de licence que le document signé.
 */
export async function lookupPhoneReputation(db: Database, phoneNumber: string, now: Date): Promise<PhoneReputationLookup> {
  const [entry] = await selectPublishable(db, { now, includeSuspicious: true, onlyPhone: phoneNumber });
  if (entry) return { reputationStatus: entry.status, confidence: entry.confidence, category: entry.category, lastSeenAt: entry.lastSeenAt };
  const disputed = (await db.query("SELECT 1 FROM phone_reputation WHERE phone_number = $1 AND status = 'disputed'", [phoneNumber])).rows.length > 0;
  return { reputationStatus: disputed ? 'disputed' : 'unknown', confidence: null, category: null, lastSeenAt: null };
}
