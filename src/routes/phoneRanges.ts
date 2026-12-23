import type { FastifyInstance, FastifyReply, FastifyRequest, preHandlerAsyncHookHandler } from 'fastify';
import type { Database } from '../app.js';
import { latestRanges, lookupServableRanges } from '../rules/rangesRuleset.js';

const apiVersion = '1';
const iso = (v: unknown): string | null => (v instanceof Date ? v.toISOString() : typeof v === 'string' ? v : null);

/**
 * Plages de numéros (démarchage, VoIP). NOUVEAUX chemins, additifs : aucun endpoint existant n'est modifié.
 * Une plage est une information, jamais un signalement : `rangeIsNotAReport` le rappelle à l'app.
 */
export function registerPhoneRangeRoutes(app: FastifyInstance, db: Database, limit: preHandlerAsyncHookHandler): void {
  const unavailable = (reply: FastifyReply) => reply.code(503).send({ apiVersion, error: 'rules_unavailable' });
  const revalidated = (request: FastifyRequest, reply: FastifyReply, checksum: string): boolean => {
    reply.header('etag', `"${checksum}"`).header('cache-control', 'no-cache');
    return request.headers['if-none-match'] === `"${checksum}"`;
  };

  app.get('/api/v1/phone-ranges/version', { preHandler: limit }, async (request, reply) => {
    const row = await latestRanges(db);
    if (!row) return unavailable(reply);
    const checksum = String(row.checksum);
    if (revalidated(request, reply, checksum)) return reply.code(304).send();
    const payload = row.payload as { expiresAt?: number; ranges?: unknown[] };
    return { apiVersion, version: row.version, checksum, publishedAt: iso(row.published_at),
      expiresAt: typeof payload.expiresAt === 'number' ? new Date(payload.expiresAt * 1000).toISOString() : null, entryCount: payload.ranges?.length ?? 0 };
  });

  app.get('/api/v1/phone-ranges/download', { preHandler: limit }, async (request, reply) => {
    const row = await latestRanges(db);
    if (!row) return unavailable(reply);
    const checksum = String(row.checksum);
    if (revalidated(request, reply, checksum)) return reply.code(304).send();
    return { apiVersion, version: row.version, checksum, signature: row.signature, payload: row.payload, publishedAt: iso(row.published_at) };
  });

  app.post<{ Body: { phoneNumber: string } }>('/api/v1/check/range', {
    schema: { body: { type: 'object', additionalProperties: false, required: ['phoneNumber'], properties: { phoneNumber: { type: 'string', pattern: '^\\+[1-9][0-9]{1,14}$' } } } },
    preHandler: limit,
  }, async (request) => {
    const matches = await lookupServableRanges(db, request.body.phoneNumber);
    return { apiVersion, phoneNumber: request.body.phoneNumber, rangeIsNotAReport: true, inTelemarketingRange: matches.some(m => m.kind !== 'voip_range'), matches };
  });
}
