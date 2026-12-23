// Contrôle de couverture d'une liste de plages contre les données ARCEP, SANS rien écrire en production :
// importe dans une base temporaire en mémoire. Usage :
//   psql … -At -F'|' -c "select prefix, category, coalesce(operator,'') from phone_number_ranges" > arcep.psv
//   npx tsx ops/range-coverage.mts arcep.psv begone:<fichier-plist> nps:<fichier-nophonespam>
import { readFileSync, readdirSync } from 'node:fs';
import { PGlite } from '@electric-sql/pglite';
import { applyRanges, parseBegonePlist, parseNoPhoneSpam, telemarketingPrefixSet } from '../src/moderation/importRanges.ts';

const [arcepFile, ...lists] = process.argv.slice(2);
if (!arcepFile || lists.length === 0) { console.error('usage: range-coverage.mts <arcep.psv> begone:<fichier> nps:<fichier>'); process.exit(2); }
const db = new PGlite();
const dir = new URL('../src/db/migrations/', import.meta.url);
await db.exec(readdirSync(dir).filter(n => n.endsWith('.sql')).sort().map(n => readFileSync(new URL(n, dir), 'utf8')).join('\n'));
await db.query("INSERT INTO threat_sources (name, source_type, license, status) VALUES ('arcep-numbering','public_feed','Licence Ouverte','active')");
const rows = readFileSync(arcepFile, 'utf8').trim().split('\n').map(l => l.split('|'));
for (let i = 0; i < rows.length; i += 500) {
  const chunk = rows.slice(i, i + 500);
  await db.query(`INSERT INTO phone_number_ranges (prefix, category, operator, source, dataset_version) VALUES ${chunk.map((_, k) => `($${k * 3 + 1}, $${k * 3 + 2}, $${k * 3 + 3}, 'arcep-numbering', 't')`).join(',')}`, chunk.flat());
}
const t = await telemarketingPrefixSet(db as never);
console.log('ARCEP :', rows.length, 'plages ; préfixes de démarchage :', [...t].sort().join(' '));
for (const spec of lists) {
  const [kind, file] = [spec.slice(0, spec.indexOf(':')), spec.slice(spec.indexOf(':') + 1)];
  const content = readFileSync(file, 'utf8');
  const parsed = kind === 'begone' ? parseBegonePlist(content, t) : parseNoPhoneSpam(content, t);
  const name = `${kind}-lists`;
  const res = await applyRanges(db as never, { name, url: '', license: 'Aucune licence publiée', provenance: 'contrôle' }, parsed, content, t);
  console.log(name, JSON.stringify(res), 'rejetés:', JSON.stringify(parsed.rejected.slice(0, 3)));
  const miss = (await db.query('SELECT prefix, label FROM number_range_flags WHERE source = $1 AND NOT arcep_confirmed ORDER BY prefix LIMIT 8', [name])).rows;
  console.log('  non retrouvées dans ARCEP (échantillon) :', JSON.stringify(miss));
}
const common = (await db.query('SELECT count(*)::int AS n FROM number_range_flags a JOIN number_range_flags b ON a.prefix = b.prefix AND a.source < b.source')).rows[0];
console.log('plages communes aux deux listes :', JSON.stringify(common));
