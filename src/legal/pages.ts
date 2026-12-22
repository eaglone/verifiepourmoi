import { readFileSync } from 'node:fs';
import type { FastifyInstance, FastifyReply } from 'fastify';

export interface LegalDocument { slug: string; title: string; version: string; updated: string; order: number; body: string }
export interface LegalContent { schemaVersion: number; appName: string; publishable: boolean; documents: LegalDocument[] }

/** Chemin public → slug du document. Les routes /sales-terms et /account-deletion n'existent pas : pas d'offre payante ni de compte. */
export const legalRoutes: Record<string, string> = {
  '/legal': 'mentions-legales',
  '/terms': 'cgu',
  '/privacy': 'confidentialite',
  '/privacy-choices': 'mes-donnees',
  '/limits': 'limites',
  '/sources': 'sources',
  '/licenses': 'licences',
  '/support': 'support',
};

export function loadLegalContent(path = new URL('../../legal/legal-content.json', import.meta.url)): LegalContent {
  return JSON.parse(readFileSync(path, 'utf8')) as LegalContent;
}

const escapeHtml = (text: string) => text.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');

function inline(text: string): string {
  return escapeHtml(text)
    .replace(/\*\*([^*]+)\*\*/g, '<strong>$1</strong>')
    .replace(/(^|[\s(])(https:\/\/[^\s<)]+[^\s<).,;])/g, '$1<a href="$2" rel="noopener noreferrer">$2</a>');
}

/** Sous-ensemble volontairement minimal de Markdown : titres, listes, paragraphes, gras et liens https. */
export function renderMarkdown(markdown: string): string {
  const out: string[] = [];
  let list: string[] = [];
  const flush = () => { if (list.length) { out.push(`<ul>${list.map((i) => `<li>${inline(i)}</li>`).join('')}</ul>`); list = []; } };
  for (const line of markdown.split('\n')) {
    if (line.startsWith('- ')) { list.push(line.slice(2)); continue; }
    flush();
    if (line.startsWith('## ')) out.push(`<h2>${inline(line.slice(3))}</h2>`);
    else if (line.startsWith('# ')) out.push(`<h1>${inline(line.slice(2))}</h1>`);
    else if (line.trim()) out.push(`<p>${inline(line)}</p>`);
  }
  flush();
  return out.join('\n');
}

const style = `body{font:1rem/1.6 system-ui,sans-serif;margin:0;background:#fff;color:#1a1a1a}
main{max-width:46rem;margin:0 auto;padding:1rem 1.25rem 3rem}nav ul{display:flex;flex-wrap:wrap;gap:.5rem 1rem;list-style:none;padding:0}
a{color:#0b4f9c}a:focus-visible,button:focus-visible,input:focus-visible,select:focus-visible,textarea:focus-visible{outline:3px solid #0b4f9c;outline-offset:2px}
label{display:block;margin-top:1rem;font-weight:600}input,select,textarea{font:inherit;width:100%;box-sizing:border-box;padding:.5rem}
button{font:inherit;margin-top:1rem;padding:.6rem 1.2rem}footer{margin-top:2rem;font-size:.9rem;color:#444}
@media(prefers-color-scheme:dark){body{background:#111;color:#eee}a{color:#8ab8f5}footer{color:#bbb}}`;

export const csp = "default-src 'none'; style-src 'unsafe-inline'; script-src 'self'; connect-src 'self'; form-action 'self'; base-uri 'none'; frame-ancestors 'none'";

const formHtml = `<h2>Formulaire de demande</h2>
<form id="request-form" novalidate>
<label for="requestType">Votre demande</label>
<select id="requestType" name="requestType" required>
<option value="access">Accès à mes données</option><option value="rectification">Rectification</option>
<option value="erasure">Effacement</option><option value="restriction">Limitation</option>
<option value="objection">Opposition</option><option value="portability">Portabilité</option>
<option value="withdraw_consent">Retrait du consentement</option><option value="contest_entry">Contester un domaine ou un numéro listé</option>
</select>
<label for="contactEmail">Votre adresse électronique (pour vous répondre)</label>
<input id="contactEmail" name="contactEmail" type="email" autocomplete="email" required>
<label for="indicatorType">Type d'élément concerné (contestation)</label>
<select id="indicatorType" name="indicatorType"><option value="">Aucun</option><option value="domain">Domaine</option><option value="phone">Numéro de téléphone (format +33…)</option></select>
<label for="indicator">Domaine ou numéro concerné</label>
<input id="indicator" name="indicator" type="text" autocomplete="off">
<label for="message">Précisions (facultatif, 2 000 caractères maximum)</label>
<textarea id="message" name="message" rows="5" maxlength="2000"></textarea>
<button type="submit">Envoyer ma demande</button>
</form>
<p id="result" role="status" aria-live="polite"></p>
<script src="/privacy-choices.js"></script>`;

const formScript = `const form=document.getElementById('request-form');const out=document.getElementById('result');
form.addEventListener('submit',async(e)=>{e.preventDefault();const d=new FormData(form);
const body={requestType:d.get('requestType'),contactEmail:String(d.get('contactEmail')||'').trim()};
const t=d.get('indicatorType'),i=String(d.get('indicator')||'').trim(),m=String(d.get('message')||'').trim();
if(t&&i){body.indicatorType=t;body.indicator=i}if(m)body.message=m;
try{const r=await fetch('/api/v1/privacy/requests',{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify(body)});
const j=await r.json();
if(r.status===201){out.textContent='Demande reçue. Référence : '+j.id+'. Code de suivi (conservez-le, il ne sera plus affiché) : '+j.statusToken+'. Réponse attendue avant le '+new Date(j.dueAt).toLocaleDateString('fr-FR')+'.';form.reset()}
else out.textContent='La demande n\\u2019a pas pu être enregistrée. Vérifiez les champs ou écrivez-nous par courriel.'}
catch{out.textContent='Service indisponible. Écrivez-nous par courriel.'}});`;

function page(content: LegalContent, doc: LegalDocument, withForm: boolean): string {
  const nav = Object.entries(legalRoutes).map(([path, slug]) => {
    const target = content.documents.find((d) => d.slug === slug);
    return target ? `<li><a href="${path}"${slug === doc.slug ? ' aria-current="page"' : ''}>${escapeHtml(target.title)}</a></li>` : '';
  }).join('');
  return `<!doctype html><html lang="fr"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>${escapeHtml(doc.title)} — ${escapeHtml(content.appName)}</title><meta name="robots" content="index,follow"><style>${style}</style></head>
<body><main><nav aria-label="Informations légales"><ul>${nav}</ul></nav>
${renderMarkdown(doc.body)}
${withForm ? formHtml : ''}
<footer>Version ${escapeHtml(doc.version)} — mise à jour le ${escapeHtml(doc.updated)}</footer></main></body></html>`;
}

export interface LegalPagesOptions { allowIncomplete?: boolean }

export function registerLegalPages(app: FastifyInstance, content: LegalContent, options: LegalPagesOptions = {}): void {
  const headers = (reply: FastifyReply) => reply
    .header('content-security-policy', csp).header('x-content-type-options', 'nosniff')
    .header('referrer-policy', 'no-referrer').header('cache-control', 'public, max-age=300');
  const blocked = !content.publishable && options.allowIncomplete !== true;

  for (const [path, slug] of Object.entries(legalRoutes)) {
    const doc = content.documents.find((d) => d.slug === slug);
    if (!doc) continue;
    app.get(path, async (_request, reply) => {
      headers(reply).type('text/html; charset=utf-8');
      // Une information juridique incomplète n'est jamais publiée en production (voir Legal/build-legal.mjs).
      if (blocked) return reply.code(503).send('<!doctype html><html lang="fr"><meta charset="utf-8"><title>Page en préparation</title><p>Cette page est en cours de préparation.');
      return page(content, doc, slug === 'mes-donnees');
    });
  }
  app.get('/privacy-choices.js', async (_request, reply) => reply.header('content-security-policy', csp)
    .header('x-content-type-options', 'nosniff').type('text/javascript; charset=utf-8').send(formScript));
  app.get('/api/v1/legal/versions', async () => ({
    apiVersion: '1', publishable: content.publishable && !blocked,
    documents: content.documents.map(({ slug, version, updated }) => ({ slug, version, updated })),
  }));
}
