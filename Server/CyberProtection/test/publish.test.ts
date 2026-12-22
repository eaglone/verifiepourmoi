import assert from 'node:assert/strict';
import { createHash, generateKeyPairSync, verify } from 'node:crypto';
import { readFile } from 'node:fs/promises';
import { test } from 'node:test';
import { PGlite } from '@electric-sql/pglite';
import { canonicalJSON, publishRuleset } from '../src/rules/publish.js';

test('publishes only verified, confident indicators with verifiable Ed25519 signature', async () => {
  const db = new PGlite();
  try {
    await db.exec(await readFile(new URL('../src/db/migrations/001_init.sql', import.meta.url), 'utf8'));
    await db.query(`INSERT INTO threat_sources (name, source_type, license, status)
      VALUES ('manual', 'manual', 'operator', 'active')`);
    await db.query(`INSERT INTO threat_domains (domain, threat_type, confidence, source, expires_at, status)
      VALUES ('fraud.example', 'phishing', 95, 'manual', now() + interval '30 days', 'verified'),
             ('unverified.example', 'phishing', 100, 'manual', now() + interval '30 days', 'candidate')`);
    const { privateKey, publicKey } = generateKeyPairSync('ed25519');
    const result = await publishRuleset(db, privateKey.export({ type: 'pkcs8', format: 'pem' }).toString(), '2026.12.1');
    assert.equal(result.payload.domains.length, 1);
    assert.equal(result.payload.domains[0]?.hash, createHash('sha256').update('fraud.example').digest('hex'));
    const canonical = canonicalJSON(result.payload);
    assert.equal(result.checksum, createHash('sha256').update(canonical).digest('hex'));
    assert.ok(verify(null, Buffer.from(canonical), publicKey, Buffer.from(result.signature, 'base64')));
    assert.equal((await db.query('SELECT count(*)::int AS count FROM ruleset_versions')).rows[0]?.count, 1);
  } finally {
    await db.close();
  }
});

test('canonical JSON rejects unsafe numbers', () => {
  assert.throws(() => canonicalJSON({ bad: 0.1 }), /unsupported_json_value/);
  assert.throws(() => canonicalJSON({ bad: Number.MAX_SAFE_INTEGER + 1 }), /unsupported_json_value/);
});
