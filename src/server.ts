import { buildApp } from './app.js';
import { makePool } from './db/pool.js';
import { loadLegalContent } from './legal/pages.js';
import { runRetention } from './retention/policy.js';
import { runPhoneRetention } from './retention/phone.js';

const pool = makePool();
const reportKeyHex = process.env.CYBER_REPORT_HMAC_KEY;
if (process.env.NODE_ENV === 'production' && !/^[0-9a-f]{64}$/.test(reportKeyHex ?? '')) {
  throw new Error('CYBER_REPORT_HMAC_KEY must be 32 random bytes in lowercase hexadecimal');
}
const app = buildApp(pool, {
  requireHTTPS: process.env.NODE_ENV === 'production',
  reportHmacKey: reportKeyHex ? Buffer.from(reportKeyHex, 'hex') : undefined,
  legal: loadLegalContent(),
  allowIncompleteLegal: process.env.LEGAL_ALLOW_INCOMPLETE === 'true',
  // Absent ou vide : l'API d'administration n'est pas montée du tout.
  adminTokenSha256: process.env.CYBER_ADMIN_TOKEN_SHA256 || undefined,
});
// Expiration automatique des données : au démarrage puis toutes les 6 heures (voir docs/legal/POLITIQUE_CONSERVATION.md).
const purge = () => runRetention(pool).then(() => runPhoneRetention(pool)).then(() => undefined, () => app.log.error('retention_failed'));
await purge();
const purgeTimer = setInterval(purge, 6 * 60 * 60 * 1000);
purgeTimer.unref();
app.addHook('onClose', async () => { clearInterval(purgeTimer); await pool.end(); });
await app.listen({ host: process.env.HOST ?? '127.0.0.1', port: Number(process.env.PORT ?? 3100) });
