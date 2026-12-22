import { createHash, randomBytes, timingSafeEqual } from 'node:crypto';
import type { FastifyInstance, preHandlerAsyncHookHandler } from 'fastify';
import { domainToASCII } from 'node:url';
import type { Database } from '../app.js';

const apiVersion = '1';
const emailPattern = '^[^@\\s]{1,64}@[^@\\s]{1,255}$';
const phonePattern = /^\+[1-9][0-9]{1,14}$/;
const domainPattern = /^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z0-9-]{2,63}$/;

const sha256 = (value: string) => createHash('sha256').update(value).digest('hex');

/**
 * Demandes d'exercice de droits sans compte. Le serveur ne confirme jamais s'il détient des données : il enregistre
 * la demande, remet un jeton de suivi à usage unique et fixe l'échéance légale d'un mois. La vérification d'identité
 * et la réponse se font hors API, par l'éditeur (voir docs/legal/PROCEDURE_DROITS_RGPD.md).
 */
export function registerPrivacyRoutes(app: FastifyInstance, db: Database, limit: preHandlerAsyncHookHandler): void {
  app.post<{ Body: { requestType: string; contactEmail: string; indicatorType?: 'domain' | 'phone'; indicator?: string; message?: string } }>(
    '/api/v1/privacy/requests', {
      schema: { body: {
        type: 'object', additionalProperties: false, required: ['requestType', 'contactEmail'],
        properties: {
          requestType: { type: 'string', enum: ['access', 'rectification', 'erasure', 'restriction', 'objection', 'portability', 'withdraw_consent', 'contest_entry'] },
          contactEmail: { type: 'string', maxLength: 254, pattern: emailPattern },
          indicatorType: { type: 'string', enum: ['domain', 'phone'] },
          indicator: { type: 'string', minLength: 1, maxLength: 253 },
          message: { type: 'string', maxLength: 2000 },
        },
      } },
      preHandler: limit,
    }, async (request, reply) => {
      const { requestType, contactEmail, indicatorType, message } = request.body;
      let indicator: string | null = null;
      if ((indicatorType === undefined) !== (request.body.indicator === undefined)) {
        return reply.code(400).send({ apiVersion, error: 'invalid_indicator' });
      }
      if (indicatorType && request.body.indicator !== undefined) {
        const raw = request.body.indicator.trim();
        indicator = indicatorType === 'phone'
          ? (phonePattern.test(raw) ? raw : null)
          : (!/[/:@]/.test(raw) && domainPattern.test(domainToASCII(raw.toLowerCase().replace(/[.]$/, ''))) ? domainToASCII(raw.toLowerCase().replace(/[.]$/, '')) : null);
        if (!indicator) return reply.code(400).send({ apiVersion, error: 'invalid_indicator' });
      }
      if (requestType === 'contest_entry' && !indicator) return reply.code(400).send({ apiVersion, error: 'indicator_required' });
      const token = randomBytes(32).toString('hex');
      const result = await db.query(
        `INSERT INTO privacy_requests (request_type, contact_email, indicator_type, indicator, message, access_token_hash)
         VALUES ($1, $2, $3, $4, $5, $6) RETURNING id, due_at`,
        [requestType, contactEmail.trim(), indicator ? indicatorType : null, indicator, message ?? null, sha256(token)]);
      const row = result.rows[0];
      const dueAt = row?.due_at instanceof Date ? row.due_at.toISOString() : String(row?.due_at);
      // Le jeton n'est montré qu'ici ; il n'est pas récupérable.
      return reply.code(201).send({ apiVersion, id: row?.id, statusToken: token, status: 'received', dueAt });
    });

  app.get<{ Params: { id: string } }>('/api/v1/privacy/requests/:id', {
    schema: { params: { type: 'object', required: ['id'], properties: { id: { type: 'string', pattern: '^[0-9a-f-]{36}$' } } } },
    preHandler: limit,
  }, async (request, reply) => {
    const header = request.headers.authorization ?? '';
    const token = header.startsWith('Bearer ') ? header.slice(7) : '';
    const notFound = () => reply.code(404).send({ apiVersion, error: 'not_found' });
    if (!/^[0-9a-f]{64}$/.test(token)) return notFound();
    const result = await db.query(
      'SELECT request_type, status, received_at, due_at, closed_at, access_token_hash FROM privacy_requests WHERE id = $1', [request.params.id]);
    const row = result.rows[0];
    const expected = Buffer.from(String(row?.access_token_hash ?? '0'.repeat(64)), 'hex');
    if (!row || !timingSafeEqual(expected, Buffer.from(sha256(token), 'hex'))) return notFound();
    const iso = (value: unknown) => (value instanceof Date ? value.toISOString() : null);
    return { apiVersion, requestType: row.request_type, status: row.status, receivedAt: iso(row.received_at), dueAt: iso(row.due_at), closedAt: iso(row.closed_at) };
  });
}
