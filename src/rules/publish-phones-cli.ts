import { readFile } from 'node:fs/promises';
import { makePool } from '../db/pool.js';
import { publishPhoneReputation, suggestNextVersion, latestFull } from './phoneRuleset.js';

// Simulation (aucune écriture, aucune clé requise) :
//   npm run publish:phones -- --dry-run [AAAA.MM.N] [--include-suspicious] [--valid-days=30]
// Publication (clé Ed25519 hors du dépôt et hors du conteneur, après validation humaine du résumé) :
//   RULES_PRIVATE_KEY_PATH=/chemin/prive/key.pem npm run publish:phones -- AAAA.MM.N [--include-suspicious] [--valid-days=30]
const args = process.argv.slice(2);
const dryRun = args.includes('--dry-run');
const includeSuspicious = args.includes('--include-suspicious');
const validDaysArg = args.find(arg => arg.startsWith('--valid-days='));
const validDays = validDaysArg ? Number(validDaysArg.split('=')[1]) : undefined;
const requested = args.find(arg => /^[0-9]{4}[.][0-9]{2}[.][0-9]{1,4}$/.test(arg));

const pool = makePool(2, 60_000);
try {
  const latest = await latestFull(pool);
  const version = requested ?? suggestNextVersion(latest ? String(latest.version) : null, new Date());
  if (!dryRun && !requested) throw new Error('Version explicite requise pour publier (AAAA.MM.N) ; lancez d\'abord --dry-run.');
  const keyPath = process.env.RULES_PRIVATE_KEY_PATH;
  if (!dryRun && !keyPath) throw new Error('RULES_PRIVATE_KEY_PATH est requis pour publier.');
  const summary = await publishPhoneReputation(pool, {
    version, includeSuspicious, validDays, dryRun,
    privateKeyPEM: dryRun || !keyPath ? undefined : await readFile(keyPath, 'utf8'),
  });
  process.stdout.write(`${JSON.stringify(summary, null, 2)}\n`);
} finally {
  await pool.end();
}
