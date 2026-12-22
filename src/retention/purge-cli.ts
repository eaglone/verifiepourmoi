import { makePool } from '../db/pool.js';
import { runRetention } from './policy.js';

// Exécution manuelle ou planifiée : `docker compose exec api node dist/retention/purge-cli.js`
const pool = makePool(1);
try {
  console.log(JSON.stringify(await runRetention(pool)));
} finally {
  await pool.end();
}
