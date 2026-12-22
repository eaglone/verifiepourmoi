import type { FastifyInstance, FastifyReply, FastifyRequest, preHandlerAsyncHookHandler } from 'fastify';
import type { Database } from '../app.js';
import { latestFull } from '../rules/phoneRuleset.js';

const apiVersion = '1';

const iso = (value: unknown): string | null => (value instanceof Date ? value.toISOString() : typeof value === 'string' ? value : null);

/**
 * Documents signés de réputation des numéros. Le serveur ne signe rien : il sert des documents déjà signés hors ligne
 * (complet + deltas depuis les 3 versions précédentes). L'app vérifie la signature Ed25519 ; sans réseau, elle continue
 * d'utiliser sa dernière base locale valide.
 */
export function registerPhoneReputationRoutes(app: FastifyInstance, db: Database, limit: preHandlerAsyncHookHandler): void {
  const unavailable = (reply: FastifyReply) => reply.code(503).send({ apiVersion, error: 'rules_unavailable' });
  /** ETag = empreinte du document : un client à jour reçoit 304 sans corps. */
  const revalidated = (request: FastifyRequest, reply: FastifyReply, checksum: string): boolean => {
    reply.header('etag', `"${checksum}"`).header('cache-control', 'no-cache');
    return request.headers['if-none-match'] === `"${checksum}"`;
  };

  app.get('/api/v1/phone-reputation/version', { preHandler: limit }, async (request, reply) => {
    const row = await latestFull(db);
    if (!row) return unavailable(reply);
    const checksum = String(row.checksum);
    if (revalidated(request, reply, checksum)) return reply.code(304).send();
    const payload = row.payload as { expiresAt?: number; phones?: unknown[] };
    const bases = (await db.query(
      `SELECT base_version FROM ruleset_versions WHERE channel = 'phone_reputation' AND kind = 'delta' AND version = $1
       ORDER BY base_version DESC`, [row.version])).rows.map(r => String(r.base_version));
    return {
      apiVersion, version: row.version, checksum, publishedAt: iso(row.published_at),
      expiresAt: typeof payload.expiresAt === 'number' ? new Date(payload.expiresAt * 1000).toISOString() : null,
      entryCount: payload.phones?.length ?? 0, deltaBases: bases,
    };
  });

  app.get('/api/v1/phone-reputation/download', { preHandler: limit }, async (request, reply) => {
    const row = await latestFull(db);
    if (!row) return unavailable(reply);
    const checksum = String(row.checksum);
    if (revalidated(request, reply, checksum)) return reply.code(304).send();
    return { apiVersion, version: row.version, checksum, signature: row.signature, payload: row.payload, publishedAt: iso(row.published_at) };
  });

  app.get<{ Querystring: { since?: string } }>('/api/v1/phone-reputation/updates', {
    schema: { querystring: { type: 'object', additionalProperties: false, properties: { since: { type: 'string', maxLength: 20, pattern: '^[0-9]{4}[.][0-9]{2}[.][0-9]{1,4}$' } } } },
    preHandler: limit,
  }, async (request, reply) => {
    const row = await latestFull(db);
    if (!row) return unavailable(reply);
    const since = request.query.since;
    if (since === row.version) return { apiVersion, status: 'up_to_date', version: row.version };
    if (since) {
      const delta = (await db.query(
        `SELECT checksum, signature, payload, published_at FROM ruleset_versions
         WHERE channel = 'phone_reputation' AND kind = 'delta' AND version = $1 AND base_version = $2`, [row.version, since])).rows[0];
      if (delta) {
        return { apiVersion, status: 'update_available', mode: 'delta', version: row.version, baseVersion: since,
          checksum: delta.checksum, signature: delta.signature, payload: delta.payload, publishedAt: iso(delta.published_at) };
      }
    }
    // Version de départ inconnue, trop ancienne ou absente : document complet.
    return { apiVersion, status: 'update_available', mode: 'full', version: row.version,
      checksum: row.checksum, signature: row.signature, payload: row.payload, publishedAt: iso(row.published_at) };
  });
}
