import { createHmac, randomBytes } from 'node:crypto';
import { isIP } from 'node:net';
import { domainToASCII } from 'node:url';
import Fastify, { type FastifyInstance, type FastifyRequest } from 'fastify';
import { registerLegalPages, type LegalContent } from './legal/pages.js';
import { registerPrivacyRoutes } from './privacy/requests.js';
import { phoneHelp } from './content/phoneHelp.js';
import { registerAdminRoutes } from './routes/admin.js';
import { registerPhoneReportRoutes } from './routes/phone.js';
import { registerPhoneReputationRoutes } from './routes/phoneReputation.js';
import { registerPhoneRangeRoutes } from './routes/phoneRanges.js';
import { lookupPhoneReputation } from './rules/phoneRuleset.js';
import { lookupRange } from './sources/arcep.js';

export interface Database {
  query(sql: string, values?: unknown[]): Promise<{ rows: Record<string, unknown>[] }>;
}

const apiVersion = '1';
const domainPattern = /^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z0-9-]{2,63}$/;
const phonePattern = /^\+[1-9][0-9]{1,14}$/;
const hashPattern = /^[0-9a-f]{64}$/;

function normalizedDomain(value: string): string | null {
  if (value.includes('/') || value.includes(':') || value.includes('@')) return null;
  const domain = domainToASCII(value.trim().replace(/[.]$/, '').toLowerCase());
  return domain.length <= 253 && domainPattern.test(domain) && !isIP(domain) ? domain : null;
}

function iso(value: unknown): string | null {
  if (value instanceof Date) return value.toISOString();
  return typeof value === 'string' ? value : null;
}

function unknown() {
  return { apiVersion, status: 'unknown', confidence: null, threatCategory: null, lastSeenAt: null, source: null };
}

function rateLimiter(limit: number) {
  const secret = randomBytes(32);
  const hits = new Map<string, { count: number; until: number }>();
  return async (request: FastifyRequest) => {
    const now = Date.now();
    const key = createHmac('sha256', secret).update(request.ip).digest('hex');
    const prior = hits.get(key);
    const next = !prior || prior.until <= now ? { count: 1, until: now + 60_000 } : { count: prior.count + 1, until: prior.until };
    if (hits.size > 10_000) hits.clear();
    hits.set(key, next);
    if (next.count > limit) throw Object.assign(new Error('rate_limited'), { statusCode: 429 });
  };
}

const domainBody = {
  type: 'object', additionalProperties: false, required: ['domain'],
  properties: { domain: { type: 'string', minLength: 4, maxLength: 253 } },
} as const;
const phoneBody = {
  type: 'object', additionalProperties: false, required: ['phoneNumber'],
  properties: { phoneNumber: { type: 'string', pattern: phonePattern.source } },
} as const;

export function buildApp(db: Database, options: { requireHTTPS?: boolean; reportHmacKey?: Buffer; legal?: LegalContent; allowIncompleteLegal?: boolean; adminTokenSha256?: string } = {}): FastifyInstance {
  const app = Fastify({
    logger: false,
    bodyLimit: 12_000,
    trustProxy: options.requireHTTPS === true,
    ajv: { customOptions: { removeAdditional: false, coerceTypes: false, useDefaults: false } },
  });
  const lookupLimit = rateLimiter(120);
  const sensitiveLimit = rateLimiter(10);
  const reportSecret = options.reportHmacKey ?? randomBytes(32);

  app.addHook('onRequest', async (request, reply) => {
    if (options.requireHTTPS && request.headers['x-forwarded-proto'] !== 'https') {
      reply.code(426).send({ apiVersion, error: 'https_required' });
    }
  });
  app.setErrorHandler((error, _request, reply) => {
    const errorStatus = typeof error === 'object' && error !== null && 'statusCode' in error && typeof error.statusCode === 'number'
      ? error.statusCode : 500;
    const status = errorStatus >= 400 && errorStatus < 500 ? errorStatus : 500;
    reply.code(status).send({ apiVersion, error: status === 429 ? 'rate_limited' : status === 400 ? 'invalid_request' : status === 401 ? 'unauthorized' : 'internal_error' });
  });

  app.get('/api/v1/health', async (_request, reply) => {
    try {
      await db.query('SELECT 1');
      return { apiVersion, status: 'ok' };
    } catch {
      return reply.code(503).send({ apiVersion, status: 'unavailable' });
    }
  });

  app.post<{ Body: { domain: string } }>('/api/v1/check/domain', { schema: { body: domainBody }, preHandler: lookupLimit }, async (request, reply) => {
    const domain = normalizedDomain(request.body.domain);
    if (!domain) return reply.code(400).send({ apiVersion, error: 'invalid_domain' });
    const result = await db.query(
      `SELECT d.threat_type, d.confidence, d.last_seen_at,
              CASE WHEN s.source_type IN ('manual', 'public_feed') THEN d.source ELSE NULL END AS source
       FROM threat_domains d JOIN threat_sources s ON s.name = d.source
       WHERE d.domain = $1 AND d.status = 'verified' AND d.expires_at > now() AND s.status = 'active'
       ORDER BY d.confidence DESC LIMIT 1`, [domain]);
    const row = result.rows[0];
    return row ? { apiVersion, status: 'malicious', confidence: row.confidence, threatCategory: row.threat_type, lastSeenAt: iso(row.last_seen_at), source: row.source } : unknown();
  });

  app.post<{ Body: { phoneNumber: string } }>('/api/v1/check/phone', { schema: { body: phoneBody }, preHandler: lookupLimit }, async (request) => {
    const phoneNumber = request.body.phoneNumber;
    const reputation = await lookupPhoneReputation(db, phoneNumber, new Date());
    // Information de numérotation (ARCEP) : type de ligne uniquement, jamais une réputation.
    const range = await lookupRange(db, phoneNumber);
    const extra = { reputationStatus: reputation.reputationStatus, numberCategory: range?.category ?? null, warning: 'caller_id_can_be_spoofed' };
    // `status: "malicious"` reste réservé aux menaces vérifiées (compatibilité avec l'app actuelle).
    if (reputation.reputationStatus === 'verified_threat') {
      return { apiVersion, status: 'malicious', confidence: reputation.confidence, threatCategory: reputation.category, lastSeenAt: reputation.lastSeenAt, source: null, ...extra };
    }
    const legacy = (await db.query(
      `SELECT threat_type, confidence, last_seen_at FROM threat_phone_numbers
       WHERE phone_number = $1 AND verification_status = 'verified' AND expires_at > now() LIMIT 1`,
      [phoneNumber])).rows[0];
    if (legacy) {
      return { apiVersion, status: 'malicious', confidence: legacy.confidence, threatCategory: legacy.threat_type, lastSeenAt: iso(legacy.last_seen_at), source: null, ...extra, reputationStatus: 'verified_threat' };
    }
    if (reputation.reputationStatus === 'suspicious') {
      return { ...unknown(), confidence: reputation.confidence, threatCategory: reputation.category, lastSeenAt: reputation.lastSeenAt, ...extra };
    }
    return { ...unknown(), ...extra };
  });

  app.post<{ Body: { text: string; consent: true } }>('/api/v1/check/message', {
    schema: { body: { type: 'object', additionalProperties: false, required: ['text', 'consent'], properties: { text: { type: 'string', minLength: 1, maxLength: 10_000 }, consent: { type: 'boolean', const: true } } } },
    preHandler: sensitiveLimit,
  }, async () => ({ ...unknown(), note: 'server_message_analysis_unavailable' }));

  app.post<{ Body: { reportType: 'domain' | 'phone' | 'message'; indicator: string; category: string } }>('/api/v1/reports', {
    schema: { body: { type: 'object', additionalProperties: false, required: ['reportType', 'indicator', 'category'], properties: {
      reportType: { type: 'string', enum: ['domain', 'phone', 'message'] },
      indicator: { type: 'string', minLength: 1, maxLength: 253 },
      category: { type: 'string', enum: ['phishing', 'fraud', 'malware', 'other'] },
    } } },
    preHandler: sensitiveLimit,
  }, async (request, reply) => {
    const { reportType, category } = request.body;
    const indicator = reportType === 'domain' ? normalizedDomain(request.body.indicator)
      : reportType === 'phone' ? (phonePattern.test(request.body.indicator) ? request.body.indicator : null)
      : (hashPattern.test(request.body.indicator) ? request.body.indicator : null);
    if (!indicator) return reply.code(400).send({ apiVersion, error: 'invalid_indicator' });
    const token = createHmac('sha256', reportSecret)
      .update(`${request.ip}|${reportType}|${indicator}|${new Date().toISOString().slice(0, 10)}`)
      .digest('hex');
    await db.query(
      `INSERT INTO community_reports (report_type, normalized_indicator, category, reporter_token)
       VALUES ($1, $2, $3, $4) ON CONFLICT DO NOTHING`,
      [reportType, indicator, category, token]);
    return reply.code(202).send({ apiVersion, status: 'pending_moderation' });
  });

  app.get('/api/v1/statistics', { preHandler: lookupLimit }, async () => {
    const result = await db.query(`SELECT
      (SELECT count(*)::int FROM threat_domains WHERE status = 'verified' AND expires_at > now()) AS domains,
      (SELECT count(*)::int FROM threat_phone_numbers WHERE verification_status = 'verified' AND expires_at > now()) AS phone_numbers,
      (SELECT count(*)::int FROM community_reports WHERE moderation_status = 'pending') AS pending_reports`);
    const row = result.rows[0];
    return { apiVersion, counts: { verifiedDomains: row?.domains ?? 0, verifiedPhoneNumbers: row?.phone_numbers ?? 0, pendingReports: row?.pending_reports ?? 0 } };
  });

  // Document historique uniquement : les documents de réputation des numéros ont leurs propres routes (/phone-reputation/*).
  const latestRules = async () => (await db.query("SELECT version, checksum, signature, payload, published_at FROM ruleset_versions WHERE channel = 'rules' AND kind = 'full' ORDER BY published_at DESC LIMIT 1")).rows[0];
  app.get('/api/v1/rules/version', { preHandler: lookupLimit }, async (_request, reply) => {
    const row = await latestRules();
    return row ? { apiVersion, version: row.version, checksum: row.checksum, publishedAt: iso(row.published_at) } : reply.code(503).send({ apiVersion, error: 'rules_unavailable' });
  });
  app.get('/api/v1/rules/download', { preHandler: lookupLimit }, async (_request, reply) => {
    const row = await latestRules();
    return row ? { apiVersion, version: row.version, checksum: row.checksum, signature: row.signature, payload: row.payload, publishedAt: iso(row.published_at) } : reply.code(503).send({ apiVersion, error: 'rules_unavailable' });
  });
  app.get<{ Querystring: { since?: string } }>('/api/v1/threats/updates', {
    schema: { querystring: { type: 'object', additionalProperties: false, properties: { since: { type: 'string', maxLength: 20, pattern: '^[0-9]{4}[.][0-9]{2}[.][0-9]{1,4}$' } } } },
    preHandler: lookupLimit,
  }, async (request, reply) => {
    const row = await latestRules();
    if (!row) return reply.code(503).send({ apiVersion, error: 'rules_unavailable' });
    if (request.query.since === row.version) return { apiVersion, status: 'up_to_date', version: row.version };
    return { apiVersion, status: 'update_available', version: row.version, checksum: row.checksum, signature: row.signature, payload: row.payload, publishedAt: iso(row.published_at) };
  });

  registerPrivacyRoutes(app, db, sensitiveLimit);
  registerPhoneReportRoutes(app, db, sensitiveLimit, reportSecret);
  registerPhoneReputationRoutes(app, db, lookupLimit);
  registerPhoneRangeRoutes(app, db, lookupLimit);
  app.get('/api/v1/phone-help', async (_request, reply) => reply.header('cache-control', 'public, max-age=3600').send({ apiVersion, ...phoneHelp }));
  registerAdminRoutes(app, db, options.adminTokenSha256);
  if (options.legal) registerLegalPages(app, options.legal, { allowIncomplete: options.allowIncompleteLegal });

  return app;
}
