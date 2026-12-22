import { readFile } from 'node:fs/promises';
import { makePool } from '../db/pool.js';
import { publishRuleset } from './publish.js';

const version = process.argv[2];
const keyPath = process.env.RULES_PRIVATE_KEY_PATH;
if (!version || !keyPath) throw new Error('Usage: RULES_PRIVATE_KEY_PATH=/secret/key.pem npm run publish -- YYYY.MM.N');
const pool = makePool();
try {
  const result = await publishRuleset(pool, await readFile(keyPath, 'utf8'), version);
  process.stdout.write(`${result.version} ${result.checksum}\n`);
} finally {
  await pool.end();
}
