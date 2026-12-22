import { createHash } from 'node:crypto';
import type { Database } from '../app.js';
import { withTransaction } from '../db/tx.js';
import { SyncError, type ConnectorResult, type SourceConnector, type SourceDefinition, type SyncContext } from './types.js';

/**
 * ARCEP — « Ressources en numérotation téléphonique » (data.gouv.fr, Licence Ouverte).
 * Ces données disent À QUEL OPÉRATEUR ET DANS QUELLE CATÉGORIE une tranche a été attribuée.
 * Elles ne disent RIEN de la fiabilité d'un numéro : ne jamais les utiliser comme liste de fraudeurs.
 */
export const ARCEP_SOURCE = 'arcep-numbering';
export const ARCEP_DATASET_API = 'https://www.data.gouv.fr/api/1/datasets/ressources-en-numerotation-telephonique/';
export const ARCEP_DEFAULT_URL = 'https://extranet.arcep.fr/uploads/MAJNUM.csv';
const allowedHosts = new Set(['extranet.arcep.fr', 'www.data.gouv.fr', 'static.data.gouv.fr']);
const userAgent = 'VerifiePourMoi-numbering-sync/1.0';
const maxBytes = 15 * 1024 * 1024;
const expectedHeader = ['EZABPQM', 'Tranche_Debut', 'Tranche_Fin', 'Mnémo', 'Territoire', 'Date_Attribution'];

export const arcepDefinition: SourceDefinition = {
  name: ARCEP_SOURCE,
  sourceType: 'public_feed',
  license: 'Licence Ouverte (Etalab), jeu « Ressources en numérotation téléphonique », ARCEP via data.gouv.fr',
  provenance: 'https://www.data.gouv.fr/datasets/ressources-en-numerotation-telephonique',
  licenseValidated: true,
  redistributionAllowed: true,
  enabled: true,
  // Le jeu est mis à jour chaque semaine : un contrôle conditionnel par jour suffit.
  refreshIntervalHours: 24,
};

/** Indicatifs des collectivités d'outre-mer, d'après le préfixe national à 4 chiffres. */
const overseasCountryCode: Record<string, string> = {
  '0590': '590', '0690': '590', '0691': '590',
  '0594': '594', '0694': '594',
  '0596': '596', '0696': '596', '0697': '596',
  '0262': '262', '0263': '262', '0268': '262', '0692': '262', '0693': '262', '0269': '262', '0639': '262',
  '0508': '508',
};
/** Préfixes dont l'indicatif n'est pas établi avec certitude : rejetés plutôt que devinés. */
const ambiguousPrefixes = new Set(['0598', '0708']);
/** Numéros non géographiques nationaux attribués à des opérateurs ultramarins : indicatif +33. */
const nationalNonGeographic = new Set(['0709', '0939', '0947', '0976']);

export interface NumberRange {
  prefix: string;
  category: 'geographic' | 'mobile' | 'non_geographic' | 'special_service';
  operator: string | null;
}

export interface ParsedNumbering {
  read: number;
  ranges: NumberRange[];
  rejected: Record<string, number>;
}

function splitCsvLine(line: string): string[] {
  const fields: string[] = [];
  let current = '';
  let quoted = false;
  for (let i = 0; i < line.length; i++) {
    const char = line[i]!;
    if (quoted) {
      if (char === '"') { if (line[i + 1] === '"') { current += '"'; i++; } else quoted = false; } else current += char;
    } else if (char === '"') quoted = true;
    else if (char === ';') { fields.push(current); current = ''; } else current += char;
  }
  fields.push(current);
  return fields;
}

function categoryOf(nationalPrefix: string): NumberRange['category'] {
  switch (nationalPrefix[1]) {
    case '1': case '2': case '3': case '4': case '5': return 'geographic';
    case '6': return 'mobile';
    case '7': return nationalPrefix.startsWith('070') ? 'non_geographic' : 'mobile';
    case '8': return 'special_service';
    default: return 'non_geographic';
  }
}

/** Valide et normalise le fichier MAJNUM. Une ligne invalide est comptée et ignorée ; un en-tête inattendu fait échouer l'import. */
export function parseMajnum(text: string): ParsedNumbering {
  const lines = text.replace(/^\uFEFF/, '').split(/\r?\n/).filter(line => line.trim().length > 0);
  const header = splitCsvLine(lines[0] ?? '').map(field => field.trim());
  if (header.length < expectedHeader.length || expectedHeader.some((name, i) => header[i] !== name)) throw new SyncError('unexpected_format');

  const rejected: Record<string, number> = {};
  const reject = (reason: string) => { rejected[reason] = (rejected[reason] ?? 0) + 1; };
  const seen = new Set<string>();
  const ranges: NumberRange[] = [];

  for (const line of lines.slice(1)) {
    const fields = splitCsvLine(line);
    if (fields.length < 6) { reject('malformed_row'); continue; }
    const prefix = (fields[0] ?? '').trim();
    const start = (fields[1] ?? '').trim();
    const end = (fields[2] ?? '').trim();
    const mnemo = (fields[3] ?? '').trim();
    const territory = (fields[4] ?? '').trim();

    if (!/^\d+$/.test(start) || !/^\d+$/.test(end)) { reject('malformed_row'); continue; }
    // Les numéros courts (3xxx, 10xx…) n'ont pas de forme internationale E.164.
    if (start.length < 10 || end.length < 10) { reject('short_number_not_e164'); continue; }
    if (start.length !== 10 || end.length !== 10) { reject('unsupported_length'); continue; }
    // Préfixe national de 4 à 10 chiffres (le fichier officiel contient par exemple « 0130 » et « 01056 »).
    if (!/^0[1-9][0-9]{2,8}$/.test(prefix)) { reject('invalid_prefix'); continue; }
    if (start !== prefix.padEnd(10, '0') || end !== prefix.padEnd(10, '9')) { reject('range_not_prefix_aligned'); continue; }
    if (mnemo.length > 120) { reject('invalid_operator'); continue; }

    const first4 = prefix.slice(0, 4);
    const overseas = !/^(Métropole|National)$/.test(territory);
    let countryCode = '33';
    if (ambiguousPrefixes.has(first4)) { reject('ambiguous_overseas_prefix'); continue; }
    if (first4 in overseasCountryCode) {
      if (!overseas) { reject('territory_mismatch'); continue; }
      countryCode = overseasCountryCode[first4]!;
    } else if (overseas && !nationalNonGeographic.has(first4)) { reject('territory_mismatch'); continue; }

    const e164Prefix = `+${countryCode}${prefix.slice(1)}`;
    if (seen.has(e164Prefix)) { reject('duplicate'); continue; }
    seen.add(e164Prefix);
    ranges.push({ prefix: e164Prefix, category: categoryOf(prefix), operator: mnemo.length > 0 ? mnemo : null });
  }
  return { read: lines.length - 1, ranges, rejected };
}

function safeUrl(candidate: unknown): string | null {
  if (typeof candidate !== 'string') return null;
  try {
    const url = new URL(candidate);
    return url.protocol === 'https:' && allowedHosts.has(url.hostname) && !url.username && !url.password ? url.toString() : null;
  } catch { return null; }
}

async function request(fetchImpl: typeof fetch, url: string, headers: Record<string, string>): Promise<Response> {
  try {
    return await fetchImpl(url, { headers: { 'user-agent': userAgent, ...headers }, redirect: 'error', signal: AbortSignal.timeout(60_000) });
  } catch { throw new SyncError('download_failed'); }
}

/** URL de la ressource MAJNUM via l'API data.gouv.fr ; repli sur l'URL officielle connue. Hôtes autorisés uniquement. */
async function resolveResource(fetchImpl: typeof fetch): Promise<{ url: string; version: string | null }> {
  try {
    const response = await fetchImpl(ARCEP_DATASET_API, { headers: { 'user-agent': userAgent, accept: 'application/json' }, redirect: 'error', signal: AbortSignal.timeout(15_000) });
    if (response.ok) {
      const dataset = await response.json() as { resources?: { title?: string; format?: string; url?: string; last_modified?: string }[] };
      const resource = dataset.resources?.find(r => typeof r.title === 'string' && r.title.startsWith('[MAJNUM]') && r.format === 'csv');
      const url = safeUrl(resource?.url);
      if (url) return { url, version: typeof resource?.last_modified === 'string' ? resource.last_modified.slice(0, 64) : null };
    }
  } catch { /* repli ci-dessous */ }
  return { url: ARCEP_DEFAULT_URL, version: null };
}

const sha256 = (bytes: Uint8Array) => createHash('sha256').update(bytes).digest('hex');

export function arcepConnector(options: { minRows?: number } = {}): SourceConnector {
  const minRows = options.minRows ?? 1000;
  return {
    definition: arcepDefinition,
    async run(context: SyncContext): Promise<ConnectorResult> {
      const { url, version } = await resolveResource(context.fetchImpl);
      const headers: Record<string, string> = { accept: 'text/csv' };
      if (context.source.etag) headers['if-none-match'] = context.source.etag;
      const response = await request(context.fetchImpl, url, headers);

      if (response.status === 304) {
        return { outcome: 'unchanged', rowsRead: 0, rowsRejected: 0, rowsWritten: 0, etag: context.source.etag, contentHash: context.source.contentHash };
      }
      if (!response.ok) throw new SyncError(`http_${response.status}`);
      const declared = Number(response.headers.get('content-length') ?? 0);
      if (declared > maxBytes) throw new SyncError('response_too_large');
      const bytes = new Uint8Array(await response.arrayBuffer());
      if (bytes.length > maxBytes) throw new SyncError('response_too_large');

      const etag = response.headers.get('etag')?.slice(0, 300) ?? null;
      const contentHash = sha256(bytes);
      if (contentHash === context.source.contentHash) {
        return { outcome: 'unchanged', rowsRead: 0, rowsRejected: 0, rowsWritten: 0, etag, contentHash };
      }

      // Le fichier officiel est en ISO-8859-1.
      const parsed = parseMajnum(new TextDecoder('windows-1252').decode(bytes));
      const existing = Number((await context.db.query('SELECT count(*)::int AS n FROM phone_number_ranges WHERE source = $1', [ARCEP_SOURCE])).rows[0]?.n ?? 0);
      // Garde-fou contre un fichier tronqué ou vidé : on conserve la dernière base valide.
      if (parsed.ranges.length < minRows || (existing > 0 && parsed.ranges.length < existing * 0.8)) throw new SyncError('suspicious_dataset_size');

      const datasetVersion = (version ?? response.headers.get('last-modified') ?? 'unknown').slice(0, 64);
      const importedAt = context.now.toISOString();
      const rejectedCount = Object.values(parsed.rejected).reduce((a, b) => a + b, 0);
      await withTransaction(context.db, async tx => {
        const batch = 500;
        for (let offset = 0; offset < parsed.ranges.length; offset += batch) {
          const slice = parsed.ranges.slice(offset, offset + batch);
          const values: unknown[] = [ARCEP_SOURCE, datasetVersion, importedAt];
          const tuples = slice.map((range, i) => {
            values.push(range.prefix, range.category, range.operator);
            return `($${4 + i * 3}, $${5 + i * 3}, $${6 + i * 3}, $1, $2, $3)`;
          });
          await tx.query(
            `INSERT INTO phone_number_ranges (prefix, category, operator, source, dataset_version, imported_at)
             VALUES ${tuples.join(', ')}
             ON CONFLICT (prefix, source) DO UPDATE SET category = EXCLUDED.category, operator = EXCLUDED.operator,
               dataset_version = EXCLUDED.dataset_version, imported_at = EXCLUDED.imported_at`, values);
        }
        // Tranches qui ne figurent plus dans le fichier officiel.
        await tx.query('DELETE FROM phone_number_ranges WHERE source = $1 AND imported_at < $2', [ARCEP_SOURCE, importedAt]);
      });
      return { outcome: 'success', rowsRead: parsed.read, rowsRejected: rejectedCount, rowsWritten: parsed.ranges.length, etag, contentHash, rejectedReasons: parsed.rejected };
    },
  };
}

/** Tranche ARCEP la plus précise couvrant un numéro E.164 : catégorie et opérateur, JAMAIS une réputation. */
export async function lookupRange(db: Database, phoneNumber: string): Promise<{ prefix: string; category: string; operator: string | null } | null> {
  const row = (await db.query(
    `SELECT prefix, category, operator FROM phone_number_ranges
     WHERE source = $2 AND $1 LIKE prefix || '%' ORDER BY length(prefix) DESC LIMIT 1`, [phoneNumber, ARCEP_SOURCE])).rows[0];
  return row ? { prefix: String(row.prefix), category: String(row.category), operator: row.operator === null ? null : String(row.operator) } : null;
}
