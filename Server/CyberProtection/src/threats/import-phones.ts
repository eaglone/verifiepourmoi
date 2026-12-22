import type { Database } from '../app.js';

export interface PhoneImportOptions {
  /** Catégorie par défaut des lignes qui n'en précisent pas. */
  threatType?: string;
  /** Confiance (85 à 100) : sous 85, un numéro n'est jamais publié dans le document signé. */
  confidence?: number;
  /** Durée de validité à partir d'aujourd'hui (1 à 365 jours). */
  validDays?: number;
}

export interface PhoneImportResult {
  imported: number;
  rejected: { line: number; reason: string }[];
  /** Nombre total de numéros vérifiés et non expirés : la publication échoue au-delà de 5 000. */
  verifiedTotal: number;
}

const threatTypePattern = /^[a-z][a-z_]{0,63}$/;

/** Normalise un numéro français (« 06 12 34 56 78 », « 0033… », « +33 (0)6… ») ou international (« +225… »). */
export function normalizePhone(raw: string): string | null {
  const text = raw.replace(/\(0\)/g, '');
  if (/[^0-9+\s.\-()]/.test(text)) return null;
  const digits = text.replace(/\D/g, '');
  let e164: string;
  if (text.includes('+')) e164 = `+${digits}`;
  else if (digits.startsWith('00')) e164 = `+${digits.slice(2)}`;
  else if (digits.startsWith('0') && digits.length === 10) e164 = `+33${digits.slice(1)}`;
  else return null;
  return /^\+[1-9][0-9]{7,14}$/.test(e164) ? e164 : null;
}

function countryOf(e164: string): string | null {
  return e164.startsWith('+33') ? 'FR' : null;
}

/**
 * Importe une liste de numéros VÉRIFIÉS PAR L'OPÉRATEUR. Une ligne par numéro :
 *   numéro[,catégorie[,pays]]      (le pays est obligatoire hors +33 ; « # » commence un commentaire)
 * Les lignes invalides sont signalées, jamais ignorées en silence.
 */
export async function importPhones(db: Database, text: string, options: PhoneImportOptions = {}): Promise<PhoneImportResult> {
  const defaultType = options.threatType ?? 'fraud';
  const confidence = options.confidence ?? 90;
  const validDays = options.validDays ?? 90;
  if (!threatTypePattern.test(defaultType)) throw new Error('invalid_threat_type');
  if (!Number.isInteger(confidence) || confidence < 85 || confidence > 100) throw new Error('invalid_confidence');
  if (!Number.isInteger(validDays) || validDays < 1 || validDays > 365) throw new Error('invalid_valid_days');

  const rejected: PhoneImportResult['rejected'] = [];
  const seen = new Set<string>();
  let imported = 0;

  const lines = text.split(/\r?\n/);
  for (const [index, rawLine] of lines.entries()) {
    const line = rawLine.replace(/#.*$/, '').trim();
    if (!line) continue;
    const [numberPart = '', typePart, countryPart] = line.split(',').map(part => part.trim());
    const e164 = normalizePhone(numberPart);
    if (!e164) { rejected.push({ line: index + 1, reason: 'invalid_number' }); continue; }
    const threatType = typePart || defaultType;
    if (!threatTypePattern.test(threatType)) { rejected.push({ line: index + 1, reason: 'invalid_threat_type' }); continue; }
    const country = countryPart || countryOf(e164);
    if (!country || !/^[A-Z]{2}$/.test(country)) { rejected.push({ line: index + 1, reason: 'country_required' }); continue; }
    if (seen.has(e164)) { rejected.push({ line: index + 1, reason: 'duplicate' }); continue; }
    seen.add(e164);

    await db.query(
      `INSERT INTO threat_phone_numbers (phone_number, country, threat_type, confidence, verification_status, last_seen_at, expires_at)
       VALUES ($1, $2, $3, $4, 'verified', now(), now() + make_interval(days => $5::int))
       ON CONFLICT (phone_number) DO UPDATE SET threat_type = EXCLUDED.threat_type, confidence = EXCLUDED.confidence,
         verification_status = 'verified', last_seen_at = now(), expires_at = EXCLUDED.expires_at`,
      [e164, country, threatType, confidence, validDays],
    );
    imported += 1;
  }

  const total = await db.query(`SELECT count(*)::int AS count FROM threat_phone_numbers
    WHERE verification_status = 'verified' AND expires_at > now() AND confidence >= 85`);
  return { imported, rejected, verifiedTotal: Number(total.rows[0]?.count ?? 0) };
}
