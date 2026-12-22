import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { test } from 'node:test';
import { PGlite } from '@electric-sql/pglite';
import { importPhones, normalizePhone } from '../src/threats/import-phones.js';

test('normalizes French and international numbers', () => {
  assert.equal(normalizePhone('06 12 34 56 78'), '+33612345678');
  assert.equal(normalizePhone('+33 (0)6 12 34 56 78'), '+33612345678');
  assert.equal(normalizePhone('0033 6 12 34 56 78'), '+33612345678');
  assert.equal(normalizePhone('+225 07 12 34 56 78'), '+2250712345678');
  assert.equal(normalizePhone('12345'), null);
  assert.equal(normalizePhone('06 12 34 56 7a'), null);
});

test('imports verified numbers, reports bad lines and updates existing ones', async () => {
  const db = new PGlite();
  try {
    await db.exec(await readFile(new URL('../src/db/migrations/001_init.sql', import.meta.url), 'utf8'));
    const result = await importPhones(db, [
      '# liste vérifiée',
      '06 12 34 56 78',
      '+33 1 62 12 34 56, phishing',
      '+225 07 12 34 56 78',            // pays obligatoire hors +33
      '+225 07 12 34 56 79, fraud, CI',
      'pas un numéro',
      '0612345678',                      // doublon
    ].join('\n'));
    assert.equal(result.imported, 3);
    assert.deepEqual(result.rejected.map(item => item.reason), ['country_required', 'invalid_number', 'duplicate']);
    assert.equal(result.verifiedTotal, 3);

    const rows = (await db.query(`SELECT phone_number, threat_type, country, confidence, verification_status
      FROM threat_phone_numbers ORDER BY phone_number`)).rows;
    assert.equal(rows.length, 3);
    assert.ok(rows.every(row => row.verification_status === 'verified' && row.confidence === 90));

    // Une seconde importation met à jour sans créer de doublon.
    await importPhones(db, '06 12 34 56 78, malware', { confidence: 95 });
    const updated = (await db.query(`SELECT threat_type, confidence FROM threat_phone_numbers WHERE phone_number = '+33612345678'`)).rows[0];
    assert.equal(updated?.threat_type, 'malware');
    assert.equal(updated?.confidence, 95);
  } finally {
    await db.close();
  }
});

test('refuses unpublishable confidence and invalid options', async () => {
  const db = new PGlite();
  try {
    await db.exec(await readFile(new URL('../src/db/migrations/001_init.sql', import.meta.url), 'utf8'));
    await assert.rejects(importPhones(db, '0612345678', { confidence: 80 }), /invalid_confidence/);
    await assert.rejects(importPhones(db, '0612345678', { threatType: 'Bad Type' }), /invalid_threat_type/);
    await assert.rejects(importPhones(db, '0612345678', { validDays: 0 }), /invalid_valid_days/);
  } finally {
    await db.close();
  }
});
