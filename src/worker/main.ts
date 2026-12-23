import { makePool } from '../db/pool.js';
import { arcepConnector } from '../sources/arcep.js';
import { disabledConnectors } from '../sources/disabledConnectors.js';
import { pgAdvisoryLock } from './lock.js';
import { ThreatIntelligenceWorker } from './worker.js';

// Usage : node dist/worker/main.js          -> service permanent (00h/06h/12h/18h Europe/Paris)
//         node dist/worker/main.js --once   -> une synchronisation manuelle puis sortie
const log = (event: Record<string, unknown>) => console.log(JSON.stringify({ ts: new Date().toISOString(), ...event }));
const once = process.argv.includes('--once');

// Délai d'instruction plus long que l'API : l'import ARCEP écrit plusieurs milliers de lignes.
const pool = makePool(4, 120_000);
const worker = new ThreatIntelligenceWorker({ db: pool, lock: pgAdvisoryLock(pool), connectors: [arcepConnector(), ...disabledConnectors()], log, alertWebhookUrl: process.env.ADMIN_ALERT_WEBHOOK_URL || undefined });

if (once) {
  const report = await worker.runOnce('manual');
  log({ event: 'sync_report', report });
  await pool.end();
  process.exitCode = report.sources.some(source => source.outcome === 'failed') ? 1 : 0;
} else {
  const shutdown = () => { worker.stop(); void pool.end().finally(() => process.exit(0)); };
  process.once('SIGTERM', shutdown);
  process.once('SIGINT', shutdown);
  await worker.start();
  log({ event: 'worker_started' });
}
