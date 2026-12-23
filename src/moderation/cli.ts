import { dashboard, exportPublishableCsv, listDisputes, numberDetail, openDispute, resolveDispute, syncHistory } from '../admin/service.js';
import { readFileSync } from 'node:fs';
import { makePool } from '../db/pool.js';
import { applyList, parseList } from './importList.js';
import { applyRanges, authorizeRangeReuse, revokeRangeReuse, parseBegonePlist, parseNoPhoneSpam, telemarketingPrefixSet } from './importRanges.js';
import { refreshReputation } from '../reputation/store.js';
import {
  addException, clearCampaign, listPending, moderateReport, quarantineNumber, releaseNumber, removeException,
  unverifyNumber, verifyNumber, type ReportDecision,
} from './service.js';

const usage = `Usage : npm run admin -- [--by <nom>] <commande>
  pending [limite]
  accept|reject|discard|approve-comment|reject-comment <id-signalement> [motif]
  verify <+numéro> [--category <catégorie>] [--note "motif interne"]
  import-verified [--apply] < liste.txt   (lignes « numéro ; catégorie ; motif » ; simulation sans --apply)
  import-ranges <begone-plist|nophonespam> <fichier> --source <nom> --url <url> [--apply]   (plages, usage interne ; simulation sans --apply)
  authorize-ranges <source> "décision et motif"   |   revoke-ranges <source>   (autorise / retire la diffusion des plages à l'app)
  unverify|quarantine|release|clear-campaign|refresh <+numéro>
  except <+numéro> <motif>   |   unexcept <+numéro>
  dashboard   |   sync-history [limite]   |   number <+numéro>
  disputes [all]   |   dispute-open <+numéro>   |   dispute-resolve <id> accepted|rejected <note>
  export-csv [--include-suspicious]   (numéros publiables uniquement ; écrit sur la sortie standard)`;

const decisions: Record<string, ReportDecision> = {
  accept: 'accept', reject: 'reject', discard: 'discard', 'approve-comment': 'approve_comment', 'reject-comment': 'reject_comment',
};

let args = process.argv.slice(2);
let moderator = process.env.ADMIN_NAME ?? 'cli';
if (args[0] === '--by' && args[1]) { moderator = args[1]; args = args.slice(2); }
const [command, a, ...rest] = args;
const option = (name: string) => { const i = rest.indexOf(name); return i >= 0 ? rest[i + 1] : undefined; };

const pool = makePool(1);
try {
  if (command === 'pending') console.log(JSON.stringify(await listPending(pool, Number(a ?? 50)), null, 2));
  else if (command && decisions[command] && a) {
    const result = await moderateReport(pool, a, decisions[command], moderator, rest.join(' ') || undefined);
    console.log(result ? JSON.stringify(result) : 'Signalement introuvable');
    if (!result) process.exitCode = 1;
  } else if (command === 'verify' && a) await verifyNumber(pool, a, moderator, new Date(), { category: option('--category'), note: option('--note') });
  else if (command === 'import-verified') {
    const { accepted, rejected } = parseList(readFileSync(0, 'utf8'));
    const apply = a === '--apply';
    const byCategory: Record<string, number> = {};
    for (const entry of accepted) byCategory[entry.category] = (byCategory[entry.category] ?? 0) + 1;
    const written = apply ? await applyList(pool, accepted, moderator) : 0;
    console.log(JSON.stringify({ mode: apply ? 'applied' : "dry-run (rien n'est enregistré ; ajoutez --apply)", accepted: accepted.length, byCategory, written, rejected }, null, 2));
    if (rejected.length > 0) process.exitCode = 1;
  }
  else if (command === 'import-ranges' && (a === 'begone-plist' || a === 'nophonespam') && rest[0]) {
    const content = readFileSync(rest[0], 'utf8');
    const telemarketing = await telemarketingPrefixSet(pool);
    const parsed = a === 'begone-plist' ? parseBegonePlist(content, telemarketing) : parseNoPhoneSpam(content, telemarketing);
    const name = option('--source') ?? a;
    if (rest.includes('--apply')) {
      const result = await applyRanges(pool, { name, url: option('--url') ?? '', license: 'Aucune licence publiée — usage interne uniquement, aucune redistribution', provenance: 'Liste tierce fournie par l\'administrateur ; plages non vérifiées sauf recoupement ARCEP (arcep_confirmed)' }, parsed, content, telemarketing);
      console.log(JSON.stringify(result, null, 2));
    } else {
      const byKind: Record<string, number> = {};
      for (const r of parsed.ranges) byKind[r.kind] = (byKind[r.kind] ?? 0) + 1;
      console.log(JSON.stringify({ mode: "dry-run (rien n'est enregistré ; ajoutez --apply)", parsed: parsed.ranges.length, byKind, rejected: parsed.rejected }, null, 2));
    }
  }
  else if (command === 'authorize-ranges' && a && rest.length > 0) console.log(JSON.stringify({ ranges: await authorizeRangeReuse(pool, a, moderator, rest.join(' ')) }));
  else if (command === 'revoke-ranges' && a) console.log(JSON.stringify({ ranges: await revokeRangeReuse(pool, a, moderator) }));
  else if (command === 'unverify' && a) await unverifyNumber(pool, a, moderator);
  else if (command === 'quarantine' && a) await quarantineNumber(pool, a, moderator);
  else if (command === 'release' && a) await releaseNumber(pool, a, moderator);
  else if (command === 'clear-campaign' && a) await clearCampaign(pool, a, moderator);
  else if (command === 'refresh' && a) console.log(JSON.stringify(await refreshReputation(pool, a, { actor: `moderator:${moderator}`, reason: 'manual_refresh' })));
  else if (command === 'except' && a && rest.length > 0) await addException(pool, a, rest.join(' '), moderator);
  else if (command === 'unexcept' && a) await removeException(pool, a, moderator);
  else if (command === 'dashboard') console.log(JSON.stringify(await dashboard(pool), null, 2));
  else if (command === 'sync-history') console.log(JSON.stringify(await syncHistory(pool, Number(a ?? 30)), null, 2));
  else if (command === 'number' && a) {
    const detail = await numberDetail(pool, a);
    console.log(detail ? JSON.stringify(detail, null, 2) : 'Numéro inconnu');
    if (!detail) process.exitCode = 1;
  } else if (command === 'disputes') console.log(JSON.stringify(await listDisputes(pool, a === 'all' ? 'all' : 'open'), null, 2));
  else if (command === 'dispute-open' && a) console.log(JSON.stringify(await openDispute(pool, a, moderator)));
  else if (command === 'dispute-resolve' && a && (rest[0] === 'accepted' || rest[0] === 'rejected') && rest.length > 1) {
    const result = await resolveDispute(pool, a, rest[0], rest.slice(1).join(' '), moderator);
    console.log(result ? JSON.stringify(result) : 'Contestation introuvable ou déjà close');
    if (!result) process.exitCode = 1;
  } else if (command === 'export-csv') process.stdout.write(await exportPublishableCsv(pool, { includeSuspicious: a === '--include-suspicious' }));
  else { console.error(usage); process.exitCode = 2; }
} finally {
  await pool.end();
}
