import { readFileSync } from 'node:fs';
import { makePool } from '../db/pool.js';
import { prepareRangesPayload, storeSignedRanges } from './rangesRuleset.js';

// Dans le conteneur (jamais de clé privée) :
//   prepare AAAA.MM.N [--valid-days=30]   → écrit le JSON canonique sur la sortie standard
//   store AAAA.MM.N <signature-base64> <clé-publique-PEM-en-base64> < canonique.json   → vérifie puis enregistre
// La signature se fait sur l'hôte, avec la clé privée, par ops/publish-ranges.sh.
const [mode, version, a, b] = process.argv.slice(2);
const pool = makePool(2, 60_000);
try {
  if (mode === 'prepare' && version) {
    const days = process.argv.find(x => x.startsWith('--valid-days='));
    const { canonical } = await prepareRangesPayload(pool, version, new Date(), days ? Number(days.split('=')[1]) : 30);
    process.stdout.write(canonical);
  } else if (mode === 'store' && version && a && b) {
    const result = await storeSignedRanges(pool, { version, canonical: readFileSync(0, 'utf8'), signature: a, publicKeyPEM: Buffer.from(b, 'base64').toString('utf8') });
    process.stdout.write(`${JSON.stringify(result)}\n`);
  } else { console.error('usage: prepare <version> | store <version> <signature> <publicKeyPEMbase64>'); process.exitCode = 2; }
} finally { await pool.end(); }
