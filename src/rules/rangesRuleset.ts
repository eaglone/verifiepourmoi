import { createHash, createPublicKey, verify } from 'node:crypto';
import type { Database } from '../app.js';
import { withTransaction, type TransactionalDatabase } from '../db/tx.js';
import { canonicalJSON } from './publish.js';
import { compareVersions } from './phoneRuleset.js';

export const RANGES_CHANNEL = 'phone_ranges';
const versionPattern = /^[0-9]{4}\.[0-9]{2}\.[0-9]{1,4}$/;
export const rangesLimits = { maxEntries: 2_000, maxPayloadBytes: 400_000, maxValidDays: 90 } as const;

export type RangeKindPublished = 'telemarketing_block' | 'telemarketing_allocation' | 'voip_range';
export interface RangeEntry {
  prefix: string;
  kind: RangeKindPublished;
  /** Libellé NEUTRE : une plage n'est jamais présentée comme une fraude ni comme un numéro signalé. */
  label: string;
  operator: string | null;
  /** `arcep_decision` (information réglementaire) ou `third_party_list` (liste tierce recoupée avec l'ARCEP). */
  basis: 'arcep_decision' | 'third_party_list';
}

const neutralLabel = (kind: RangeKindPublished, operator: string | null): string =>
  kind === 'telemarketing_block' ? 'Plage réservée au démarchage commercial'
    : kind === 'telemarketing_allocation' ? `Plage de démarchage commercial${operator ? ` — ${operator}` : ''}`
      : `Plage VoIP${operator ? ` — ${operator}` : ''} (usage légitime possible)`;

/**
 * Plages servables : les blocs de démarchage de la décision Arcep + les plages des listes tierces explicitement autorisées
 * par l'administrateur (`redistribution_allowed`) ET retrouvées dans les données ARCEP (sauf blocs de démarchage).
 * Une plage ne contient jamais de numéro signalé ; elle ne qualifie rien.
 */
export async function selectServableRanges(db: Database): Promise<RangeEntry[]> {
  const rows = (await db.query(
    `SELECT prefix, 'telemarketing_block' AS kind, NULL AS operator, 'arcep_decision' AS basis, 0 AS rank FROM telemarketing_prefixes
     UNION ALL
     SELECT prefix, kind, operator, 'third_party_list' AS basis, 1 AS rank FROM number_range_flags
     WHERE reuse_status = 'redistribution_allowed' AND (kind = 'telemarketing_block' OR arcep_confirmed)
     ORDER BY prefix, rank`)).rows;
  const byPrefix = new Map<string, RangeEntry>();
  for (const r of rows) {
    const prefix = String(r.prefix);
    if (byPrefix.has(prefix)) continue;
    const kind = String(r.kind) as RangeKindPublished;
    const operator = r.operator === null ? null : String(r.operator);
    byPrefix.set(prefix, { prefix, kind, label: neutralLabel(kind, operator), operator, basis: String(r.basis) as RangeEntry['basis'] });
  }
  return [...byPrefix.values()].sort((a, b) => (a.prefix < b.prefix ? -1 : a.prefix > b.prefix ? 1 : 0));
}

export async function latestRanges(db: Database) {
  return (await db.query(
    `SELECT version, checksum, signature, payload, published_at FROM ruleset_versions
     WHERE channel = 'phone_ranges' AND kind = 'full' ORDER BY published_at DESC, id DESC LIMIT 1`)).rows[0];
}

/** Charge utile canonique à signer HORS conteneur. Aucune clé n'est nécessaire ici. */
export async function prepareRangesPayload(db: Database, version: string, now = new Date(), validDays = 30) {
  if (!versionPattern.test(version)) throw new Error('invalid_version');
  if (!Number.isInteger(validDays) || validDays < 1 || validDays > rangesLimits.maxValidDays) throw new Error('invalid_validity');
  const ranges = await selectServableRanges(db);
  if (ranges.length > rangesLimits.maxEntries) throw new Error('ruleset_too_large');
  const generatedAt = Math.floor(now.getTime() / 1000);
  const payload = { type: 'phone-ranges', kind: 'full', version, generatedAt, expiresAt: generatedAt + validDays * 86_400, ranges };
  const canonical = canonicalJSON(payload);
  if (Buffer.byteLength(canonical) > rangesLimits.maxPayloadBytes) throw new Error('ruleset_too_large');
  return { payload, canonical, checksum: createHash('sha256').update(canonical).digest('hex') };
}

/** Enregistre un document DÉJÀ signé après avoir vérifié sa somme de contrôle et sa signature avec la clé publique. */
export async function storeSignedRanges(db: TransactionalDatabase, input: { version: string; canonical: string; signature: string; publicKeyPEM: string; now?: Date }) {
  if (!versionPattern.test(input.version)) throw new Error('invalid_version');
  const publicKey = createPublicKey(input.publicKeyPEM);
  if (publicKey.asymmetricKeyType !== 'ed25519') throw new Error('ed25519_key_required');
  if (!verify(null, Buffer.from(input.canonical), publicKey, Buffer.from(input.signature, 'base64'))) throw new Error('signature_invalid');
  const payload = JSON.parse(input.canonical) as { type?: string; version?: string; ranges?: unknown[] };
  if (payload.type !== 'phone-ranges' || payload.version !== input.version || !Array.isArray(payload.ranges)) throw new Error('payload_mismatch');
  if (canonicalJSON(payload) !== input.canonical) throw new Error('payload_not_canonical');
  const checksum = createHash('sha256').update(input.canonical).digest('hex');
  await withTransaction(db, async tx => {
    const previous = (await tx.query("SELECT version FROM ruleset_versions WHERE channel = 'phone_ranges' AND kind = 'full' ORDER BY published_at DESC, id DESC LIMIT 1")).rows[0];
    if (previous && compareVersions(input.version, String(previous.version)) <= 0) throw new Error('version_not_greater');
    await tx.query(
      `INSERT INTO ruleset_versions (channel, version, kind, base_version, checksum, signature, payload, published_at)
       VALUES ('phone_ranges', $1, 'full', NULL, $2, $3, $4, $5)`,
      [input.version, checksum, input.signature, input.canonical, (input.now ?? new Date()).toISOString()]);
  });
  return { version: input.version, checksum, ranges: payload.ranges.length };
}

/** Plages servables contenant ce numéro (la plus spécifique d'abord). */
export async function lookupServableRanges(db: Database, phone: string): Promise<RangeEntry[]> {
  const all = await selectServableRanges(db);
  return all.filter(r => phone.startsWith(r.prefix)).sort((a, b) => b.prefix.length - a.prefix.length);
}
