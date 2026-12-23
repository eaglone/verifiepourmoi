import { createHash, timingSafeEqual } from 'node:crypto';
import type { FastifyInstance, FastifyRequest } from 'fastify';
import type { Database } from '../app.js';
import { reportCategories } from '../reports/phoneReports.js';
import { acknowledgeAlert, dashboard, exportPublishableCsv, importReports, listAlerts, listDisputes, numberDetail, openDispute, resolveDispute, syncHistory, telemarketingRanges } from '../admin/service.js';
import { renderDashboardHtml } from '../admin/html.js';
import {
  addException, clearCampaign, listPending, moderateReport, quarantineNumber, releaseNumber, removeException, unverifyNumber, verifyNumber,
  type ReportDecision,
} from '../moderation/service.js';

const phonePattern = '^\\+[1-9][0-9]{1,14}$';
const uuidPattern = '^[0-9a-fA-F-]{36}$';
const sha256Hex = /^[0-9a-f]{64}$/;

const numberActions = {
  verify: verifyNumber, unverify: unverifyNumber, quarantine: quarantineNumber, release: releaseNumber, 'clear-campaign': clearCampaign,
} as const;
const reportDecisions: ReportDecision[] = ['accept', 'reject', 'discard', 'approve_comment', 'reject_comment'];

/**
 * API d'administration, **jamais exposée par le proxy public** (`location /admin` → 404, voir docs/admin.md).
 * Désactivée (routes absentes) tant que `adminTokenSha256` n'est pas fourni. Le jeton n'est jamais stocké en clair :
 * l'environnement ne contient que son SHA-256. Les échecs d'authentification sont limités par IP.
 */
export function registerAdminRoutes(app: FastifyInstance, db: Database, adminTokenSha256: string | undefined): void {
  if (!adminTokenSha256) return;
  if (!sha256Hex.test(adminTokenSha256)) throw new Error('CYBER_ADMIN_TOKEN_SHA256 must be a lowercase hex SHA-256');
  const expected = Buffer.from(adminTokenSha256, 'hex');
  const failures = new Map<string, { count: number; until: number }>();

  const authenticate = async (request: FastifyRequest) => {
    const now = Date.now();
    const prior = failures.get(request.ip);
    if (prior && prior.until > now && prior.count >= 10) throw Object.assign(new Error('rate_limited'), { statusCode: 429 });
    const header = request.headers.authorization ?? '';
    const token = header.startsWith('Bearer ') ? header.slice(7) : '';
    const given = createHash('sha256').update(token).digest();
    if (token.length === 0 || !timingSafeEqual(given, expected)) {
      if (failures.size > 1_000) failures.clear();
      failures.set(request.ip, { count: !prior || prior.until <= now ? 1 : prior.count + 1, until: !prior || prior.until <= now ? now + 15 * 60_000 : prior.until });
      throw Object.assign(new Error('unauthorized'), { statusCode: 401 });
    }
    failures.delete(request.ip);
  };
  const actor = (request: FastifyRequest) => {
    const name = String(request.headers['x-admin-name'] ?? '').replace(/[^A-Za-z0-9._-]/g, '').slice(0, 32);
    return name ? `api:${name}` : 'api';
  };
  const guarded = { preHandler: authenticate };
  const noStore = (reply: { header: (k: string, v: string) => unknown }) => reply.header('cache-control', 'no-store');

  app.get('/admin/dashboard', guarded, async (_request, reply) => { noStore(reply); return dashboard(db); });
  app.get('/admin/sync-history', guarded, async (_request, reply) => { noStore(reply); return { history: await syncHistory(db) }; });

  app.get<{ Querystring: { limit?: number } }>('/admin/reports/pending', {
    ...guarded, schema: { querystring: { type: 'object', additionalProperties: false, properties: { limit: { type: 'integer', minimum: 1, maximum: 200 } } } },
  }, async (request, reply) => { noStore(reply); return { reports: await listPending(db, request.query.limit ?? 50) }; });

  app.post<{ Params: { id: string }; Body: { decision: ReportDecision; reason?: string } }>('/admin/reports/:id/moderate', {
    ...guarded,
    schema: {
      params: { type: 'object', properties: { id: { type: 'string', pattern: uuidPattern } } },
      body: { type: 'object', additionalProperties: false, required: ['decision'], properties: { decision: { enum: reportDecisions }, reason: { type: 'string', maxLength: 300 } } },
    },
  }, async (request, reply) => {
    const result = await moderateReport(db, request.params.id, request.body.decision, actor(request), request.body.reason);
    return result ?? reply.code(404).send({ error: 'not_found' });
  });

  app.get<{ Params: { phone: string } }>('/admin/numbers/:phone', {
    ...guarded, schema: { params: { type: 'object', properties: { phone: { type: 'string', pattern: phonePattern } } } },
  }, async (request, reply) => {
    noStore(reply);
    return (await numberDetail(db, request.params.phone)) ?? reply.code(404).send({ error: 'not_found' });
  });

  app.post<{ Params: { phone: string }; Body: { action: keyof typeof numberActions; category?: string; note?: string } }>('/admin/numbers/:phone/action', {
    ...guarded,
    schema: {
      params: { type: 'object', properties: { phone: { type: 'string', pattern: phonePattern } } },
      body: {
        type: 'object', additionalProperties: false, required: ['action'],
        properties: { action: { enum: Object.keys(numberActions) }, category: { enum: [...reportCategories] }, note: { type: 'string', maxLength: 500 } },
      },
    },
  }, async (request, reply) => {
    const { action, category, note } = request.body;
    if (action === 'verify') await verifyNumber(db, request.params.phone, actor(request), new Date(), { category, note });
    else await numberActions[action](db, request.params.phone, actor(request));
    return reply.code(204).send();
  });

  app.put<{ Params: { phone: string }; Body: { reason: string } }>('/admin/numbers/:phone/exception', {
    ...guarded,
    schema: {
      params: { type: 'object', properties: { phone: { type: 'string', pattern: phonePattern } } },
      body: { type: 'object', additionalProperties: false, required: ['reason'], properties: { reason: { type: 'string', minLength: 3, maxLength: 300 } } },
    },
  }, async (request, reply) => { await addException(db, request.params.phone, request.body.reason, actor(request)); return reply.code(204).send(); });

  app.delete<{ Params: { phone: string } }>('/admin/numbers/:phone/exception', {
    ...guarded, schema: { params: { type: 'object', properties: { phone: { type: 'string', pattern: phonePattern } } } },
  }, async (request, reply) => { await removeException(db, request.params.phone, actor(request)); return reply.code(204).send(); });

  app.get<{ Querystring: { status?: 'open' | 'all' } }>('/admin/disputes', {
    ...guarded, schema: { querystring: { type: 'object', additionalProperties: false, properties: { status: { enum: ['open', 'all'] } } } },
  }, async (request, reply) => { noStore(reply); return { disputes: await listDisputes(db, request.query.status ?? 'open') }; });

  app.post<{ Body: { phoneNumber: string; privacyRequestId?: string } }>('/admin/disputes', {
    ...guarded,
    schema: { body: { type: 'object', additionalProperties: false, required: ['phoneNumber'], properties: { phoneNumber: { type: 'string', pattern: phonePattern }, privacyRequestId: { type: 'string', pattern: uuidPattern } } } },
  }, async (request, reply) => reply.code(201).send(await openDispute(db, request.body.phoneNumber, actor(request), request.body.privacyRequestId)));

  app.post<{ Params: { id: string }; Body: { outcome: 'accepted' | 'rejected'; note: string } }>('/admin/disputes/:id/resolve', {
    ...guarded,
    schema: {
      params: { type: 'object', properties: { id: { type: 'string', pattern: uuidPattern } } },
      body: { type: 'object', additionalProperties: false, required: ['outcome', 'note'], properties: { outcome: { enum: ['accepted', 'rejected'] }, note: { type: 'string', minLength: 3, maxLength: 1000 } } },
    },
  }, async (request, reply) => (await resolveDispute(db, request.params.id, request.body.outcome, request.body.note, actor(request))) ?? reply.code(404).send({ error: 'not_found' }));

  app.get<{ Querystring: { includeSuspicious?: boolean } }>('/admin/export/phones.csv', {
    ...guarded, schema: { querystring: { type: 'object', additionalProperties: false, properties: { includeSuspicious: { type: 'boolean' } } } },
  }, async (request, reply) => {
    noStore(reply);
    return reply.type('text/csv; charset=utf-8').send(await exportPublishableCsv(db, { includeSuspicious: request.query.includeSuspicious === true }));
  });

  // ---- Base de réputation V2 : alertes, rapports d'import, plages de démarchage, tableau de bord HTML.
  app.get<{ Querystring: { status?: 'open' | 'all' } }>('/admin/alerts', {
    ...guarded, schema: { querystring: { type: 'object', additionalProperties: false, properties: { status: { enum: ['open', 'all'] } } } },
  }, async (request, reply) => { noStore(reply); return { alerts: await listAlerts(db, request.query.status ?? 'open') }; });
  app.post<{ Params: { id: string } }>('/admin/alerts/:id/acknowledge', {
    ...guarded, schema: { params: { type: 'object', properties: { id: { type: 'string', pattern: '^[0-9]{1,12}$' } } } },
  }, async (request, reply) => ((await acknowledgeAlert(db, Number(request.params.id), actor(request))) ? reply.code(204).send() : reply.code(404).send({ error: 'not_found' })));
  app.get<{ Querystring: { limit?: number } }>('/admin/import-reports', {
    ...guarded, schema: { querystring: { type: 'object', additionalProperties: false, properties: { limit: { type: 'integer', minimum: 1, maximum: 100 } } } },
  }, async (request, reply) => { noStore(reply); return { reports: await importReports(db, request.query.limit ?? 20) }; });
  app.get('/admin/ranges/telemarketing', guarded, async (_request, reply) => { noStore(reply); return { ranges: await telemarketingRanges(db) }; });
  app.get('/admin/dashboard.html', guarded, async (_request, reply) => {
    noStore(reply);
    const [d, a, h] = await Promise.all([dashboard(db), listAlerts(db, 'open', 20), syncHistory(db, 10)]);
    return reply.type('text/html; charset=utf-8').header('content-security-policy', "default-src 'none'; style-src 'unsafe-inline'").send(renderDashboardHtml(d, a, h));
  });
}
