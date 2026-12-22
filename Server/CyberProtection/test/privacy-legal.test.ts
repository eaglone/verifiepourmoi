import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { PGlite } from '@electric-sql/pglite';
import { buildApp } from '../src/app.js';
import { loadLegalContent, legalRoutes, renderMarkdown } from '../src/legal/pages.js';
import { closeRequest, eraseIndicator } from '../src/privacy/admin.js';
import { runRetention } from '../src/retention/policy.js';

const sql = ['001_init.sql', '002_privacy_and_retention.sql']
  .map((name) => readFileSync(new URL(`../src/db/migrations/${name}`, import.meta.url), 'utf8')).join('\n');

async function freshDb() {
  const db = new PGlite();
  await db.exec(sql);
  return db;
}

test('privacy request returns a one-time token, a one-month deadline and no echo of personal data', async () => {
  const db = await freshDb();
  const app = buildApp(db);
  try {
    const created = await app.inject({ method: 'POST', url: '/api/v1/privacy/requests', payload: { requestType: 'erasure', contactEmail: 'moi@example.invalid' } });
    assert.equal(created.statusCode, 201);
    const body = created.json();
    assert.match(body.statusToken, /^[0-9a-f]{64}$/);
    assert.equal(created.body.includes('moi@example.invalid'), false);
    const days = (Date.parse(body.dueAt) - Date.now()) / 86_400_000;
    assert.ok(days > 27 && days < 32);
    const stored = await db.query<{ access_token_hash: string }>('SELECT access_token_hash FROM privacy_requests');
    assert.notEqual(stored.rows[0]?.access_token_hash, body.statusToken);

    const ok = await app.inject({ method: 'GET', url: `/api/v1/privacy/requests/${body.id}`, headers: { authorization: `Bearer ${body.statusToken}` } });
    assert.equal(ok.json().status, 'received');
    assert.equal(ok.body.includes('moi@example.invalid'), false);
    const wrong = await app.inject({ method: 'GET', url: `/api/v1/privacy/requests/${body.id}`, headers: { authorization: `Bearer ${'0'.repeat(64)}` } });
    assert.equal(wrong.statusCode, 404);
    const none = await app.inject({ method: 'GET', url: `/api/v1/privacy/requests/${body.id}` });
    assert.equal(none.statusCode, 404);
  } finally { await app.close(); await db.close(); }
});

test('privacy request validation and contestation of a listed indicator', async () => {
  const db = await freshDb();
  const app = buildApp(db);
  try {
    const bad = (payload: object) => app.inject({ method: 'POST', url: '/api/v1/privacy/requests', payload });
    assert.equal((await bad({ requestType: 'access', contactEmail: 'pas-un-email' })).statusCode, 400);
    assert.equal((await bad({ requestType: 'unknown', contactEmail: 'a@b.invalid' })).statusCode, 400);
    assert.equal((await bad({ requestType: 'contest_entry', contactEmail: 'a@b.invalid' })).statusCode, 400);
    assert.equal((await bad({ requestType: 'contest_entry', contactEmail: 'a@b.invalid', indicatorType: 'domain', indicator: 'http://x.invalid/p' })).statusCode, 400);
    const good = await bad({ requestType: 'contest_entry', contactEmail: 'a@b.invalid', indicatorType: 'domain', indicator: 'Contest.INVALID' });
    assert.equal(good.statusCode, 201);
    const row = await db.query<{ indicator: string }>('SELECT indicator FROM privacy_requests');
    assert.equal(row.rows[0]?.indicator, 'contest.invalid');
  } finally { await app.close(); await db.close(); }
});

test('erasing an indicator removes reports and unlists the entry; requests can be closed', async () => {
  const db = await freshDb();
  try {
    await db.query("INSERT INTO threat_sources (name, source_type, license, status) VALUES ('curated', 'manual', 'internal', 'active')");
    await db.query("INSERT INTO threat_domains (domain, threat_type, confidence, source, expires_at, status) VALUES ('litige.invalid', 'phishing', 90, 'curated', now() + interval '1 day', 'verified')");
    await db.query("INSERT INTO community_reports (report_type, normalized_indicator, category) VALUES ('domain', 'litige.invalid', 'phishing')");
    assert.deepEqual(await eraseIndicator(db, 'domain', 'litige.invalid'), { reportsDeleted: 1, listingsRejected: 1 });
    const app = buildApp(db);
    assert.equal((await app.inject({ method: 'POST', url: '/api/v1/check/domain', payload: { domain: 'litige.invalid' } })).json().status, 'unknown');
    await app.close();
    const created = await db.query<{ id: string }>("INSERT INTO privacy_requests (request_type, contact_email, access_token_hash) VALUES ('access', 'a@b.invalid', repeat('a', 64)) RETURNING id");
    assert.equal(await closeRequest(db, created.rows[0]!.id, 'completed'), true);
    assert.equal(await closeRequest(db, created.rows[0]!.id, 'refused'), false);
  } finally { await db.close(); }
});

test('retention expires and deletes data once due, and keeps recent data', async () => {
  const db = await freshDb();
  try {
    await db.query("INSERT INTO threat_sources (name, source_type, license, status) VALUES ('curated', 'manual', 'internal', 'active')");
    await db.query(`INSERT INTO community_reports (report_type, normalized_indicator, category, created_at, reporter_token, moderation_status) VALUES
      ('domain', 'recent.invalid', 'fraud', now(), repeat('a', 64), 'pending'),
      ('domain', 'tokenold.invalid', 'fraud', now() - interval '3 days', repeat('b', 64), 'pending'),
      ('domain', 'stale.invalid', 'fraud', now() - interval '100 days', NULL, 'pending'),
      ('domain', 'rejected.invalid', 'fraud', now() - interval '40 days', NULL, 'rejected')`);
    await db.query(`INSERT INTO threat_domains (domain, threat_type, confidence, source, first_seen_at, last_seen_at, expires_at, status) VALUES
      ('justexpired.invalid', 'phishing', 80, 'curated', now() - interval '5 days', now() - interval '4 days', now() - interval '1 day', 'verified'),
      ('longexpired.invalid', 'phishing', 80, 'curated', now() - interval '90 days', now() - interval '80 days', now() - interval '60 days', 'expired')`);
    await db.query(`INSERT INTO privacy_requests (request_type, contact_email, message, access_token_hash, closed_at, status) VALUES
      ('access', 'a@b.invalid', 'texte', repeat('c', 64), now() - interval '40 days', 'completed'),
      ('access', 'old@b.invalid', 'texte', repeat('d', 64), now() - interval '400 days', 'completed'),
      ('access', 'open@b.invalid', 'texte', repeat('e', 64), NULL, 'received')`);
    const result = await runRetention(db);
    assert.deepEqual(result, { reporterTokensCleared: 1, reportsDeleted: 2, threatsExpired: 1, threatsDeleted: 1, requestsScrubbed: 2, requestsDeleted: 1 });
    assert.deepEqual(
      (await db.query<{ normalized_indicator: string }>('SELECT normalized_indicator FROM community_reports ORDER BY 1')).rows.map((r) => r.normalized_indicator),
      ['recent.invalid', 'tokenold.invalid']);
    assert.equal((await db.query("SELECT 1 FROM community_reports WHERE reporter_token IS NOT NULL")).rows.length, 1);
    assert.equal((await db.query("SELECT 1 FROM privacy_requests WHERE contact_email IS NOT NULL")).rows.length, 1);
    assert.deepEqual(await runRetention(db), { reporterTokensCleared: 0, reportsDeleted: 0, threatsExpired: 0, threatsDeleted: 0, requestsScrubbed: 0, requestsDeleted: 0 });
  } finally { await db.close(); }
});

test('public legal pages: served, versioned, escaped, secured and withheld when incomplete', async () => {
  const content = loadLegalContent();
  assert.deepEqual(Object.values(legalRoutes).filter((slug) => !content.documents.some((d) => d.slug === slug)), []);
  const db = await freshDb();
  const open = buildApp(db, { legal: content, allowIncompleteLegal: true });
  const strict = buildApp(db, { legal: content });
  try {
    for (const path of Object.keys(legalRoutes)) {
      const response = await open.inject({ method: 'GET', url: path });
      assert.equal(response.statusCode, 200, path);
      assert.match(response.headers['content-type'] as string, /text\/html/);
      assert.match(response.body, /lang="fr"/);
      assert.match(response.body, /Version \d+\.\d+\.\d+ — mise à jour le \d{4}-\d{2}-\d{2}/);
      assert.match(response.headers['content-security-policy'] as string, /default-src 'none'/);
    }
    assert.match((await open.inject({ method: 'GET', url: '/privacy-choices' })).body, /<form id="request-form"/);
    assert.equal((await open.inject({ method: 'GET', url: '/sales-terms' })).statusCode, 404);
    if (!content.publishable) assert.equal((await strict.inject({ method: 'GET', url: '/legal' })).statusCode, 503);
    const versions = (await open.inject({ method: 'GET', url: '/api/v1/legal/versions' })).json();
    assert.equal(versions.documents.length, content.documents.length);
  } finally { await open.close(); await strict.close(); await db.close(); }
});

test('markdown renderer escapes HTML and only links https URLs', () => {
  const html = renderMarkdown('# T\n<script>alert(1)</script> **gras** https://example.org/a\n- un\n- deux\njavascript:alert(1)');
  assert.ok(!html.includes('<script>'));
  assert.ok(html.includes('<strong>gras</strong>'));
  assert.ok(html.includes('<a href="https://example.org/a"'));
  assert.ok(!html.includes('href="javascript'));
});

test('shared legal source: app and site copies are identical', () => {
  const site = readFileSync(new URL('../legal/legal-content.json', import.meta.url), 'utf8');
  const app = readFileSync(new URL('../../../VerifiePourMoi/Resources/Legal/legal-content.json', import.meta.url), 'utf8');
  assert.equal(site, app);
});
