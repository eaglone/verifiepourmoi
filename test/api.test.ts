import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';
import { test } from 'node:test';
import { PGlite } from '@electric-sql/pglite';
import { buildApp } from '../src/app.js';

// Comme en production : toutes les migrations sont appliquées (les routes de réputation lisent les tables 003 à 005).
const migrationsDirectory = new URL('../src/db/migrations/', import.meta.url);
const migration = readdirSync(migrationsDirectory).filter(name => name.endsWith('.sql')).sort()
  .map(name => readFileSync(new URL(name, migrationsDirectory), 'utf8')).join('\n');

test('unknown and unverified indicators never become safe or malicious', async () => {
  const db = new PGlite();
  await db.exec(migration);
  await db.query("INSERT INTO threat_sources (name, source_type, license, status) VALUES ('curated', 'manual', 'internal', 'active')");
  await db.query("INSERT INTO threat_domains (domain, threat_type, confidence, source, expires_at, status) VALUES ('candidate.invalid', 'phishing', 40, 'curated', NOW() + INTERVAL '1 day', 'candidate')");
  await db.query("INSERT INTO threat_domains (domain, threat_type, confidence, source, expires_at, status) VALUES ('verified.invalid', 'phishing', 90, 'curated', NOW() + INTERVAL '1 day', 'verified')");
  const app = buildApp(db);
  try {
    const unknown = await app.inject({ method: 'POST', url: '/api/v1/check/domain', payload: { domain: 'candidate.invalid' } });
    assert.equal(unknown.statusCode, 200);
    assert.equal(unknown.json().status, 'unknown');
    const known = await app.inject({ method: 'POST', url: '/api/v1/check/domain', payload: { domain: 'VERIFIED.INVALID' } });
    assert.equal(known.json().status, 'malicious');
    assert.equal(known.json().confidence, 90);
    assert.equal(known.json().source, 'curated');
    const phone = await app.inject({ method: 'POST', url: '/api/v1/check/phone', payload: { phoneNumber: '+33612345678' } });
    assert.equal(phone.json().status, 'unknown');
  } finally {
    await app.close();
    await db.close();
  }
});

test('message requires explicit consent and reports do not publish automatically', async () => {
  const db = new PGlite();
  await db.exec(migration);
  const app = buildApp(db);
  try {
    const denied = await app.inject({ method: 'POST', url: '/api/v1/check/message', payload: { text: 'message privé' } });
    assert.equal(denied.statusCode, 400);
    const allowed = await app.inject({ method: 'POST', url: '/api/v1/check/message', payload: { text: 'message privé', consent: true } });
    assert.equal(allowed.json().status, 'unknown');
    const report = await app.inject({ method: 'POST', url: '/api/v1/reports', payload: { reportType: 'domain', indicator: 'suspect.invalid', category: 'phishing' } });
    assert.equal(report.statusCode, 202);
    const repeated = await app.inject({ method: 'POST', url: '/api/v1/reports', payload: { reportType: 'domain', indicator: 'suspect.invalid', category: 'phishing' } });
    assert.equal(repeated.statusCode, 202);
    const rows = await db.query<{ moderation_status: string }>('SELECT moderation_status FROM community_reports');
    assert.equal(rows.rows.length, 1);
    assert.equal(rows.rows[0]?.moderation_status, 'pending');
    const lookup = await app.inject({ method: 'POST', url: '/api/v1/check/domain', payload: { domain: 'suspect.invalid' } });
    assert.equal(lookup.json().status, 'unknown');
  } finally {
    await app.close();
    await db.close();
  }
});

test('rejects malformed indicators and never treats an expired threat as known', async () => {
  const db = new PGlite();
  await db.exec(migration);
  await db.query("INSERT INTO threat_sources (name, source_type, license, status) VALUES ('curated', 'manual', 'internal', 'active')");
  await db.query("INSERT INTO threat_domains (domain, threat_type, confidence, source, first_seen_at, last_seen_at, expires_at, status) VALUES ('expired.invalid', 'phishing', 99, 'curated', NOW() - INTERVAL '3 days', NOW() - INTERVAL '2 days', NOW() - INTERVAL '1 day', 'verified')");
  const app = buildApp(db);
  try {
    assert.equal((await app.inject({ method: 'POST', url: '/api/v1/check/domain', payload: { domain: 'http://example.invalid/path' } })).statusCode, 400);
    assert.equal((await app.inject({ method: 'POST', url: '/api/v1/check/phone', payload: { phoneNumber: '0612345678' } })).statusCode, 400);
    assert.equal((await app.inject({ method: 'POST', url: '/api/v1/check/domain', payload: { domain: 'expired.invalid' } })).json().status, 'unknown');
  } finally {
    await app.close();
    await db.close();
  }
});
