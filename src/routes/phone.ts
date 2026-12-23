import type { FastifyInstance, preHandlerAsyncHookHandler } from 'fastify';
import type { Database } from '../app.js';
import { reportCategories, reportStatus, submitPhoneReport, validApproximateDate, type ReportCategory } from '../reports/phoneReports.js';

const apiVersion = '1';
const phonePattern = /^\+[1-9][0-9]{1,14}$/;

/**
 * Signalements de numéros depuis l'app. Le corps n'accepte AUCUN autre champ : pas de nom de titulaire, pas de
 * carnet d'adresses, pas d'historique d'appels. `installationId` est un identifiant aléatoire généré par l'app
 * (pas l'identifiant publicitaire ni IDFV) ; le serveur n'en conserve que l'empreinte HMAC.
 */
export function registerPhoneReportRoutes(app: FastifyInstance, db: Database, limit: preHandlerAsyncHookHandler, secret: Buffer): void {
  app.post<{ Body: { phoneNumber: string; category: ReportCategory; approximateDate: string; comment?: string; consent: true; installationId: string } }>(
    '/api/v1/reports/phone', {
      schema: { body: {
        type: 'object', additionalProperties: false,
        required: ['phoneNumber', 'category', 'approximateDate', 'consent', 'installationId'],
        properties: {
          phoneNumber: { type: 'string', pattern: phonePattern.source },
          category: { type: 'string', enum: [...reportCategories] },
          approximateDate: { type: 'string', minLength: 10, maxLength: 10 },
          comment: { type: 'string', maxLength: 500 },
          consent: { type: 'boolean', const: true },
          installationId: { type: 'string', pattern: '^[A-Za-z0-9-]{16,64}$' },
        },
      } },
      preHandler: limit,
    }, async (request, reply) => {
      const body = request.body;
      if (!validApproximateDate(body.approximateDate, new Date())) return reply.code(400).send({ apiVersion, error: 'invalid_date' });
      const result = await submitPhoneReport(db, secret, body);
      if (result.kind === 'rate_limited') return reply.code(429).send({ apiVersion, error: 'rate_limited' });
      if (result.kind === 'duplicate') return reply.code(202).send({ apiVersion, status: 'already_received' });
      // Le jeton de suivi n'est montré qu'ici.
      return reply.code(202).send({ apiVersion, id: result.id, status: 'pending_verification', trackingToken: result.trackingToken });
    });

  app.get<{ Params: { id: string } }>('/api/v1/reports/:id/status', {
    schema: { params: { type: 'object', required: ['id'], properties: { id: { type: 'string', pattern: '^[0-9a-f-]{36}$' } } } },
    preHandler: limit,
  }, async (request, reply) => {
    const header = request.headers.authorization ?? '';
    const token = header.startsWith('Bearer ') ? header.slice(7) : '';
    const status = await reportStatus(db, request.params.id, token);
    if (!status) return reply.code(404).send({ apiVersion, error: 'not_found' });
    return { apiVersion, ...status };
  });
}
