import { makePool } from '../db/pool.js';
import { closeRequest, eraseIndicator, listOpenRequests } from './admin.js';

// Usage : node dist/privacy/admin-cli.js list | close <uuid> completed|refused | erase domain|phone <valeur>
const [command, a, b] = process.argv.slice(2);
const pool = makePool(1);
try {
  if (command === 'list') console.log(JSON.stringify(await listOpenRequests(pool), null, 2));
  else if (command === 'close' && a && (b === 'completed' || b === 'refused')) console.log(await closeRequest(pool, a, b));
  else if (command === 'erase' && (a === 'domain' || a === 'phone') && b) console.log(JSON.stringify(await eraseIndicator(pool, a, b)));
  else { console.error('Usage : list | close <id> completed|refused | erase domain|phone <valeur>'); process.exitCode = 2; }
} finally {
  await pool.end();
}
