import type { dashboard, listAlerts, syncHistory } from './service.js';

const esc = (v: unknown) => String(v ?? '—').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]!);

/** Interface d'administration (lecture seule). Tout est échappé ; les valeurs viennent exclusivement de la base. */
export function renderDashboardHtml(d: Awaited<ReturnType<typeof dashboard>>, alerts: Awaited<ReturnType<typeof listAlerts>>, history: Awaited<ReturnType<typeof syncHistory>>): string {
  const sources = d.sources.map(s => `<tr><td>${esc(s.name)}</td><td>${s.enabled ? 'active' : 'désactivée'}</td><td>${s.licenseValidated ? 'oui' : 'non'}</td><td>${esc(s.lastSyncAt)}</td><td>${esc(s.lastOutcome)}</td><td>${esc(s.lastError)}</td></tr>`).join('');
  const al = alerts.map(a => `<tr><td>${esc(a.createdAt)}</td><td>${esc(a.severity)}</td><td>${esc(a.message)}</td></tr>`).join('') || '<tr><td colspan="3">Aucune alerte ouverte</td></tr>';
  const hist = history.map(h => `<tr><td>${esc(h.startedAt)}</td><td>${esc(h.source ?? '(global)')}</td><td>${esc(h.outcome)}</td><td>${esc(h.rowsRead)}/${esc(h.rowsRejected)}/${esc(h.rowsWritten)}</td><td>${esc(h.error)}</td></tr>`).join('');
  return `<!doctype html><html lang="fr"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="robots" content="noindex"><title>Administration — réputation des numéros</title>
<style>:root{color-scheme:light dark;font-family:system-ui,sans-serif}body{max-width:1000px;margin:2rem auto;padding:0 1rem}table{border-collapse:collapse;width:100%;margin:.5rem 0 1.5rem}td,th{border:1px solid #8884;padding:.3rem .5rem;text-align:left;font-size:.9rem}.k{display:inline-block;margin:.2rem 1.2rem .2rem 0}</style></head><body>
<h1>Réputation des numéros — administration</h1><p>Généré le ${esc(d.generatedAt)}. Lecture seule ; valeurs lues en base.</p>
<h2>Vue d'ensemble</h2><p><span class="k">Numéros enregistrés : <b>${esc(d.numbers.registered)}</b></span><span class="k">Confiance moyenne : <b>${esc(d.numbers.averageConfidencePct)} %</b></span><span class="k">Usurpation suspectée : <b>${esc(d.numbers.spoofingSuspected)}</b></span><span class="k">Plages ARCEP : <b>${esc(d.numberRanges.total)}</b></span></p>
<p><span class="k">Nouveaux signalements 24 h : <b>${esc(d.newReports.last24h)}</b></span><span class="k">7 j : <b>${esc(d.newReports.last7d)}</b></span><span class="k">À modérer : <b>${esc(d.reports.pending)}</b></span><span class="k">Commentaires à modérer : <b>${esc(d.reports.commentsPending)}</b></span></p>
<p><span class="k">Demandes de rectification ouvertes : <b>${esc(d.privacyRequests.rectification)}</b></span><span class="k">Demandes de suppression ouvertes : <b>${esc(d.privacyRequests.erasure)}</b></span><span class="k">Demandes ouvertes (total) : <b>${esc(d.privacyRequests.open)}</b></span><span class="k">En retard : <b>${esc(d.privacyRequests.overdue)}</b></span><span class="k">Contestations ouvertes : <b>${esc(d.openDisputes)}</b></span></p>
<h2>Répartition des niveaux de risque</h2><p><span class="k">0–24 : <b>${esc(d.riskLevels.negligible_0_24)}</b></span><span class="k">25–49 : <b>${esc(d.riskLevels.low_25_49)}</b></span><span class="k">50–74 : <b>${esc(d.riskLevels.high_50_74)}</b></span><span class="k">75–100 : <b>${esc(d.riskLevels.critical_75_100)}</b></span></p>
<h2>Alertes ouvertes (${esc(d.alerts.open)}, dont ${esc(d.alerts.critical)} critiques)</h2><table><tr><th>Date</th><th>Gravité</th><th>Message</th></tr>${al}</table>
<h2>Sources</h2><p>Dernière synchronisation : <b>${esc(d.lastSyncAt)}</b></p><table><tr><th>Source</th><th>État</th><th>Licence validée</th><th>Dernière synchro</th><th>Résultat</th><th>Erreur</th></tr>${sources}</table>
<h2>Dernières exécutions (lues / rejetées / écrites)</h2><table><tr><th>Début</th><th>Source</th><th>Résultat</th><th>Lignes</th><th>Erreur</th></tr>${hist}</table></body></html>`;
}
