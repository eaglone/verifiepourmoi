import type { Database } from '../app.js';
import { reportCategories } from '../reports/phoneReports.js';
import { verifyNumber } from './service.js';

export interface ListEntry { line: number; phoneNumber: string; category: string; note: string }
export interface ListRejection { line: number; text: string; reason: string }
export interface ParsedList { accepted: ListEntry[]; rejected: ListRejection[] }

export const maxListLines = 500;

/** Numéro saisi par un humain (06…, +33…, 0033…, espaces ou points tolérés) → E.164, ou null s'il n'est pas un numéro complet. */
export function normalizePhone(input: string): string | null {
  const raw = input.trim().replace(/[\s.\-()]/g, '');
  let e164: string;
  if (/^\+[1-9][0-9]{7,14}$/.test(raw)) e164 = raw;
  else if (/^00[1-9][0-9]{7,14}$/.test(raw)) e164 = `+${raw.slice(2)}`;
  else if (/^0[1-9][0-9]{8}$/.test(raw)) e164 = `+33${raw.slice(1)}`;
  else return null; // codes courts (3949, 3939…) et numéros de service : jamais acceptés ici
  if (e164.startsWith('+33') && !/^\+33[1-9][0-9]{8}$/.test(e164)) return null;
  return e164;
}

/**
 * Format : une ligne par numéro, « numéro ; catégorie ; motif ». Lignes vides et commentaires (#) ignorés.
 * La catégorie ET le motif (la source qui justifie la décision) sont obligatoires : rien n'est jamais déduit ni inventé.
 */
export function parseList(text: string): ParsedList {
  const accepted: ListEntry[] = [];
  const rejected: ListRejection[] = [];
  const seen = new Set<string>();
  const lines = text.split(/\r?\n/);
  let considered = 0;
  lines.forEach((original, index) => {
    const line = original.trim();
    if (line === '' || line.startsWith('#')) return;
    const reject = (reason: string) => rejected.push({ line: index + 1, text: line.slice(0, 80), reason });
    if (++considered > maxListLines) return reject('too_many_lines');
    const [numberPart, categoryPart, ...noteParts] = line.split(';').map(part => part.trim());
    const phone = normalizePhone(numberPart ?? '');
    if (!phone) return reject('invalid_or_short_number');
    if (!(reportCategories as readonly string[]).includes(categoryPart ?? '')) return reject('invalid_category');
    const note = noteParts.join(';').trim();
    if (note.length < 3) return reject('missing_reason');
    if (seen.has(phone)) return reject('duplicate_in_file');
    seen.add(phone);
    accepted.push({ line: index + 1, phoneNumber: phone, category: categoryPart as string, note: note.slice(0, 500) });
  });
  return { accepted, rejected };
}

/** Enregistre chaque décision humaine (vérification + catégorie + motif) au nom du modérateur. */
export async function applyList(db: Database, entries: ListEntry[], moderator: string, now = new Date()): Promise<number> {
  for (const entry of entries) await verifyNumber(db, entry.phoneNumber, moderator, now, { category: entry.category, note: entry.note });
  return entries.length;
}
