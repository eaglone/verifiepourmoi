import { createHash } from 'node:crypto';
import type { Database } from '../app.js';
import { withTransaction, type TransactionalDatabase } from '../db/tx.js';

/**
 * Import de listes de PLAGES (démarchage, VoIP) fournies par l'administrateur. Aucune ligne ne devient un numéro signalé.
 * Formats : plist Begone (`+33162######`) et liste NoPhoneSpam (`+3316200____: Opérateur`). Les fichiers sont des données
 * non fiables : analyse par expressions régulières, aucune résolution d'entités XML.
 */
export type RangeKind = 'telemarketing_block' | 'telemarketing_allocation' | 'voip_range';
export interface ParsedRange { prefix: string; label: string; operator: string; kind: RangeKind }
export interface ParseResult { ranges: ParsedRange[]; rejected: Array<{ line: string; reason: string }> }

const PREFIX = /^\+33[0-9]{3,10}$/;
const decode = (s: string) => s.replace(/&amp;/g, '&').replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"').replace(/&#39;/g, "'");
const clean = (s: string) => decode(s).replace(/[\p{C}]/gu, '').trim().slice(0, 120);

/** `+33162######` → préfixe `+33162` ; le nombre total de caractères doit valoir +33 + 9 chiffres. */
function prefixOf(pattern: string): { prefix: string; ok: boolean } {
  const match = /^(\+33[0-9]+)([#_]*)$/.exec(pattern.trim());
  if (!match) return { prefix: '', ok: false };
  const prefix = match[1]!;
  const wildcards = match[2]!.length;
  return { prefix, ok: PREFIX.test(prefix) && prefix.length - 3 + wildcards === 9 };
}

export function parseBegonePlist(xml: string, telemarketingPrefixes: ReadonlySet<string>): ParseResult {
  const ranges: ParsedRange[] = [];
  const rejected: ParseResult['rejected'] = [];
  for (const block of xml.split('<dict>').slice(1)) {
    const number = /<key>number<\/key>\s*<string>([^<]*)<\/string>/.exec(block)?.[1];
    const title = /<key>title<\/key>\s*<string>([^<]*)<\/string>/.exec(block)?.[1];
    if (number === undefined || title === undefined) { rejected.push({ line: block.slice(0, 60), reason: 'missing_field' }); continue; }
    const { prefix, ok } = prefixOf(decode(number));
    if (!ok) { rejected.push({ line: number, reason: 'invalid_pattern' }); continue; }
    const label = clean(title);
    const voip = /\(VOIP\)/i.test(label);
    ranges.push({
      prefix, label, operator: clean(label.replace(/\s*\(VOIP\)\s*/i, '')),
      kind: !voip && telemarketingPrefixes.has(prefix) ? 'telemarketing_block' : voip ? 'voip_range' : 'telemarketing_allocation',
    });
  }
  return { ranges, rejected };
}

export function parseNoPhoneSpam(text: string, telemarketingPrefixes: ReadonlySet<string>): ParseResult {
  const ranges: ParsedRange[] = [];
  const rejected: ParseResult['rejected'] = [];
  const seen = new Set<string>();
  // Accepte le texte brut comme une page HTML : une ligne utile commence par « +33… : ».
  for (const m of text.matchAll(/(\+33[0-9]+[_]*)\s*:\s*([^<\n\r]+)/g)) {
    const { prefix, ok } = prefixOf(m[1]!);
    if (!ok) { rejected.push({ line: m[0].slice(0, 60), reason: 'invalid_pattern' }); continue; }
    if (seen.has(prefix)) continue;
    seen.add(prefix);
    const label = clean(m[2]!);
    if (!label) { rejected.push({ line: m[0].slice(0, 60), reason: 'empty_label' }); continue; }
    const inBlock = [...telemarketingPrefixes].some(t => prefix.startsWith(t));
    ranges.push({ prefix, label, operator: clean(label.replace(/\s+\d+$/, '')), kind: inBlock ? 'telemarketing_allocation' : 'voip_range' });
  }
  return { ranges, rejected };
}

export async function telemarketingPrefixSet(db: Database): Promise<Set<string>> {
  return new Set((await db.query('SELECT prefix FROM telemarketing_prefixes')).rows.map(r => String(r.prefix)));
}

export interface ImportSource { name: string; url: string; license: string; provenance: string }
export interface ImportRangesResult { source: string; fileSha256: string; parsed: number; written: number; arcepConfirmed: number; notInArcep: number; rejected: number; byKind: Record<string, number> }

/** Enregistre (ou met à jour) les plages. La source est créée DÉSACTIVÉE et sans licence validée : elle n'alimente aucun score. */
export async function applyRanges(db: TransactionalDatabase, source: ImportSource, parsed: ParseResult, content: string, telemarketing: ReadonlySet<string>): Promise<ImportRangesResult> {
  const fileSha256 = createHash('sha256').update(content).digest('hex');
  return withTransaction(db, async tx => {
    await tx.query(
      `INSERT INTO threat_sources (name, source_type, license, status, provenance, license_validated, redistribution_allowed, enabled, refresh_interval_hours, source_url, reliability_pct)
       VALUES ($1, 'community', $2, 'active', $3, FALSE, FALSE, FALSE, 720, $4, 30) ON CONFLICT (name) DO NOTHING`,
      [source.name, source.license, source.provenance, source.url]);
    let written = 0, confirmed = 0;
    const byKind: Record<string, number> = {};
    for (const r of parsed.ranges) {
      const arcep = (await tx.query(
        'SELECT 1 FROM phone_number_ranges WHERE prefix LIKE $1 || $2 OR $1 LIKE prefix || $2 LIMIT 1', [r.prefix, '%'])).rows.length > 0;
      const inBlock = [...telemarketing].some(t => r.prefix.startsWith(t));
      await tx.query(
        `INSERT INTO number_range_flags (prefix, kind, label, operator, source, in_telemarketing_block, arcep_confirmed, file_sha256)
         VALUES ($1, $2, $3, $4, $5, $6, $7, $8)
         ON CONFLICT (prefix, source) DO UPDATE SET kind = EXCLUDED.kind, label = EXCLUDED.label, operator = EXCLUDED.operator,
           in_telemarketing_block = EXCLUDED.in_telemarketing_block, arcep_confirmed = EXCLUDED.arcep_confirmed, file_sha256 = EXCLUDED.file_sha256, imported_at = now()`,
        [r.prefix, r.kind, r.label, r.operator || null, source.name, inBlock, arcep, fileSha256]);
      written++;
      if (arcep) confirmed++;
      byKind[r.kind] = (byKind[r.kind] ?? 0) + 1;
    }
    return { source: source.name, fileSha256, parsed: parsed.ranges.length, written, arcepConfirmed: confirmed, notInArcep: written - confirmed, rejected: parsed.rejected.length, byKind };
  });
}

/** Plages contenant ce numéro (la plus spécifique d'abord). Information de contexte uniquement. */
export async function lookupRangeFlags(db: Database, phone: string) {
  const rows = (await db.query(
    `SELECT prefix, kind, label, operator, source, in_telemarketing_block, arcep_confirmed FROM number_range_flags
     WHERE $1 LIKE prefix || '%' ORDER BY length(prefix) DESC, source`, [phone])).rows;
  return rows.map(r => ({ prefix: String(r.prefix), kind: String(r.kind), label: String(r.label), operator: r.operator === null ? null : String(r.operator), source: String(r.source), inTelemarketingBlock: r.in_telemarketing_block === true, arcepConfirmed: r.arcep_confirmed === true }));
}

export function rangeContextOf(flags: Array<{ kind: string; inTelemarketingBlock: boolean }>): 'telemarketing_block' | 'voip_range' | null {
  if (flags.some(f => f.kind === 'telemarketing_block' || f.kind === 'telemarketing_allocation' || f.inTelemarketingBlock)) return 'telemarketing_block';
  return flags.some(f => f.kind === 'voip_range') ? 'voip_range' : null;
}

/**
 * Décision de l'administrateur : les plages de cette source peuvent être servies à l'app. La décision (qui, quand, motif) est
 * conservée. Ne vérifie PAS la licence : la responsabilité de la décision est celle de l'administrateur.
 */
export async function authorizeRangeReuse(db: Database, source: string, actor: string, note: string): Promise<number> {
  if (note.trim().length < 10) throw new Error('note_required');
  const result = await db.query(
    `UPDATE number_range_flags SET reuse_status = 'redistribution_allowed', reuse_decided_by = $2, reuse_decided_at = now(), reuse_note = $3
     WHERE source = $1 RETURNING id`, [source, actor.slice(0, 64), note.slice(0, 500)]);
  return result.rows.length;
}
export async function revokeRangeReuse(db: Database, source: string, actor: string): Promise<number> {
  const result = await db.query(
    `UPDATE number_range_flags SET reuse_status = 'internal_only', reuse_decided_by = $2, reuse_decided_at = now(), reuse_note = 'autorisation retirée'
     WHERE source = $1 RETURNING id`, [source, actor.slice(0, 64)]);
  return result.rows.length;
}
