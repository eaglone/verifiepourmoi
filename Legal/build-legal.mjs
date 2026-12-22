#!/usr/bin/env node
// Génère la source juridique commune (app iOS + pages du VPS) à partir de docs/legal.
// Usage : node Legal/build-legal.mjs [--check-release] [--verify]
//   (sans option)    écrit les deux copies identiques de legal-content.json
//   --verify         échoue si les copies écrites ne correspondent pas aux sources (cohérence app/site)
//   --check-release  échoue s'il reste « À COMPLÉTER AVANT PUBLICATION » ou une information non confirmée
import { readFileSync, readdirSync, writeFileSync, mkdirSync, existsSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const TODO = 'À COMPLÉTER AVANT PUBLICATION';
const config = JSON.parse(readFileSync(join(root, 'Legal/legal-config.json'), 'utf8'));
const outputs = [
  join(root, 'VerifiePourMoi/Resources/Legal/legal-content.json'),
  join(root, 'Server/CyberProtection/legal/legal-content.json'),
];

function lookup(path) {
  const value = path.split('.').reduce((node, key) => (node && typeof node === 'object' ? node[key] : undefined), config);
  if (typeof value !== 'string') throw new Error(`Clé de configuration inconnue : ${path}`);
  return value;
}

function parse(file) {
  const raw = readFileSync(file, 'utf8');
  const match = /^---\n([\s\S]*?)\n---\n([\s\S]*)$/.exec(raw);
  if (!match) return null;
  const meta = Object.fromEntries(match[1].split('\n').map((line) => {
    const i = line.indexOf(':');
    return [line.slice(0, i).trim(), line.slice(i + 1).trim()];
  }));
  return meta.public === 'true' ? { meta, body: match[2].trim() } : null;
}

const usable = (value) => (value.includes(TODO) ? null : value);
const missing = new Set();
const documents = [];
for (const dir of ['docs/legal', 'docs/legal/public']) {
  for (const name of readdirSync(join(root, dir)).filter((n) => n.endsWith('.md')).sort()) {
    const parsed = parse(join(root, dir, name));
    if (!parsed) continue;
    const { meta, body } = parsed;
    for (const key of ['slug', 'title', 'version', 'updated', 'order']) {
      if (!meta[key]) throw new Error(`${name} : champ « ${key} » manquant`);
    }
    if (!/^[a-z-]+$/.test(meta.slug) || !/^\d+\.\d+\.\d+$/.test(meta.version) || !/^\d{4}-\d{2}-\d{2}$/.test(meta.updated)) {
      throw new Error(`${name} : slug, version ou date invalide`);
    }
    const rendered = body.replace(/\{\{([a-zA-Z.]+)\}\}/g, (_m, path) => {
      const value = lookup(path);
      if (value.includes(TODO)) missing.add(path);
      return value;
    });
    documents.push({ slug: meta.slug, title: meta.title, version: meta.version, updated: meta.updated, order: Number(meta.order), body: rendered });
  }
}
documents.sort((a, b) => a.order - b.order);
const slugs = documents.map((d) => d.slug);
if (new Set(slugs).size !== slugs.length) throw new Error('Slugs dupliqués');

const todoInBodies = documents.filter((d) => d.body.includes(TODO)).map((d) => d.slug);
const unconfirmed = config.unconfirmed ?? [];
const content = JSON.stringify({
  schemaVersion: 1,
  appName: config.app.name,
  contact: { email: usable(config.contact.email), siteBaseUrl: usable(config.site.baseUrl) },
  publishable: missing.size === 0 && todoInBodies.length === 0 && unconfirmed.length === 0,
  missingConfiguration: [...missing].sort(),
  unconfirmedConfiguration: unconfirmed,
  documents,
}, null, 2) + '\n';

if (process.argv.includes('--verify')) {
  const stale = outputs.filter((file) => !existsSync(file) || readFileSync(file, 'utf8') !== content);
  if (stale.length > 0) { console.error(`Copies obsolètes ou divergentes :\n${stale.join('\n')}`); process.exit(1); }
  console.log('Cohérence app / site : OK');
} else {
  for (const file of outputs) { mkdirSync(dirname(file), { recursive: true }); writeFileSync(file, content); }
  console.log(`${documents.length} documents écrits.`);
}
if (process.argv.includes('--check-release')) {
  const blockers = [...missing, ...unconfirmed.map((k) => `${k} (non confirmé)`), ...todoInBodies.map((s) => `texte ${s}`)];
  if (blockers.length > 0) { console.error(`Publication bloquée :\n- ${blockers.join('\n- ')}`); process.exit(1); }
}
