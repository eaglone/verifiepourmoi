import { readFile } from 'node:fs/promises';
import { makePool } from '../db/pool.js';
import { importPhones } from './import-phones.js';

// Usage : npm run import-phones -- <fichier> [--type fraud] [--confidence 90] [--days 90]
const args = process.argv.slice(2);
const file = args[0];
function option(name: string): string | undefined {
  const index = args.indexOf(`--${name}`);
  return index >= 0 ? args[index + 1] : undefined;
}
if (!file || file.startsWith('--')) {
  console.error('Usage : npm run import-phones -- <fichier> [--type fraud] [--confidence 90] [--days 90]');
  process.exit(2);
}
const pool = makePool(1);
try {
  const result = await importPhones(pool, await readFile(file, 'utf8'), {
    threatType: option('type'),
    confidence: option('confidence') === undefined ? undefined : Number(option('confidence')),
    validDays: option('days') === undefined ? undefined : Number(option('days')),
  });
  console.log(JSON.stringify(result, null, 2));
  if (result.verifiedTotal > 5000) console.error('Attention : plus de 5 000 numéros vérifiés, la publication échouera tant que la liste n’est pas réduite.');
  if (result.rejected.length > 0) process.exitCode = 1;
} finally {
  await pool.end();
}
