import { createHash, createPrivateKey, sign } from 'node:crypto';
import type { Database } from '../app.js';

export function canonicalJSON(value: unknown): string {
  if (value === null || typeof value === 'string' || typeof value === 'boolean') return JSON.stringify(value);
  if (typeof value === 'number' && Number.isSafeInteger(value)) return JSON.stringify(value);
  if (Array.isArray(value)) return `[${value.map(canonicalJSON).join(',')}]`;
  if (typeof value === 'object' && value !== null) {
    const object = value as Record<string, unknown>;
    return `{${Object.keys(object).sort().map(key => `${JSON.stringify(key)}:${canonicalJSON(object[key])}`).join(',')}}`;
  }
  throw new Error('unsupported_json_value');
}

export async function publishRuleset(db: Database, privateKeyPEM: string, version: string, now = new Date()) {
  if (!/^[0-9]{4}\.[0-9]{2}\.[0-9]{1,4}$/.test(version)) throw new Error('invalid_version');
  const key = createPrivateKey(privateKeyPEM);
  if (key.asymmetricKeyType !== 'ed25519') throw new Error('ed25519_key_required');

  const domains = (await db.query(`SELECT DISTINCT ON (d.domain) d.domain, d.threat_type, d.confidence, d.last_seen_at
    FROM threat_domains d JOIN threat_sources s ON s.name = d.source
    WHERE d.status = 'verified' AND d.expires_at > now() AND d.confidence >= 70 AND s.status = 'active'
    ORDER BY d.domain, d.confidence DESC LIMIT 5001`)).rows;
  const phones = (await db.query(`SELECT phone_number, threat_type, confidence, last_seen_at FROM threat_phone_numbers
    WHERE verification_status = 'verified' AND expires_at > now() AND confidence >= 85
    ORDER BY phone_number LIMIT 5001`)).rows;
  if (domains.length > 5000 || phones.length > 5000) throw new Error('ruleset_too_large');

  const payload = {
    version,
    generatedAt: Math.floor(now.getTime() / 1000),
    expiresAt: Math.floor(now.getTime() / 1000) + 86_400,
    domains: domains.map(row => ({
      hash: createHash('sha256').update(String(row.domain)).digest('hex'),
      threatType: String(row.threat_type),
      confidence: Number(row.confidence),
      lastSeenAt: new Date(String(row.last_seen_at)).toISOString(),
    })).sort((a, b) => a.hash.localeCompare(b.hash)),
    phones: phones.map(row => ({
      phoneNumber: String(row.phone_number),
      threatType: String(row.threat_type),
      confidence: Number(row.confidence),
      lastSeenAt: new Date(String(row.last_seen_at)).toISOString(),
    })),
  };
  const canonical = canonicalJSON(payload);
  if (Buffer.byteLength(canonical) > 500_000) throw new Error('ruleset_too_large');
  const checksum = createHash('sha256').update(canonical).digest('hex');
  const signature = sign(null, Buffer.from(canonical), key).toString('base64');
  await db.query('INSERT INTO ruleset_versions (version, checksum, signature, payload) VALUES ($1, $2, $3, $4)',
    [version, checksum, signature, JSON.stringify(payload)]);
  return { version, checksum, signature, payload };
}
