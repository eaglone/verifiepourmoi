import assert from 'node:assert/strict';
import { test } from 'node:test';
import { SyncError } from '../src/sources/types.ts';
import { parseMajnum } from '../src/sources/arcep.ts';

const header = 'EZABPQM;Tranche_Debut;Tranche_Fin;Mnémo;Territoire;Date_Attribution';
// Lignes fictives au format réel du fichier MAJNUM (tranche = préfixe complété par des 0 et des 9).
const row = (prefix: string, mnemo = 'FRTE', territory = 'Métropole') =>
  `${prefix};${prefix.padEnd(10, '0')};${prefix.padEnd(10, '9')};${mnemo};${territory};01/01/2017`;
const guadeloupe = '"Guadeloupe, St Martin et St Barthélemy"';
const parse = (...lines: string[]) => parseMajnum([header, ...lines].join('\n'));

test('normalises national prefixes to E.164 and derives the category from the numbering plan', () => {
  const { ranges, rejected } = parse(row('01056'), row('06123', 'SFR0'), row('0700000', 'BOUY'), row('0805', 'ABCD'), row('0912', 'FRTE'));
  assert.deepEqual(rejected, {});
  assert.deepEqual(ranges.map(r => [r.prefix, r.category, r.operator]), [
    ['+331056', 'geographic', 'FRTE'],
    ['+336123', 'mobile', 'SFR0'],
    ['+33700000', 'non_geographic', 'BOUY'],
    ['+33805', 'special_service', 'ABCD'],
    ['+33912', 'non_geographic', 'FRTE'],
  ]);
});

test('maps overseas territories to their own country code and keeps national non-geographic prefixes at +33', () => {
  const { ranges, rejected } = parse(
    row('059000', 'BUYC', guadeloupe), row('0690', 'ORAN', guadeloupe), row('0262', 'SRR0', '"La Réunion"'),
    row('0639', 'MAYO', 'Mayotte'), row('0709', 'ABCD', guadeloupe));
  assert.deepEqual(rejected, {});
  assert.deepEqual(ranges.map(r => r.prefix), ['+59059000', '+590690', '+262262', '+262639', '+33709']);
});

test('rejects what cannot be represented or trusted, with a reason, instead of guessing', () => {
  const { ranges, rejected, read } = parse(
    row('01056'),
    row('01056'),                                                                // doublon
    '3997;3997;3997;MAQU;National;29/01/2013',                                   // numéro court, pas de forme E.164
    '0700000;07000000000000;07000009999999;FRTE;Métropole;01/01/2017',          // 14 chiffres
    '01057;0105700001;0105799999;FRTE;Métropole;01/01/2017',                    // tranche non alignée sur le préfixe
    row('0598', 'X', 'Guyane'),                                                  // indicatif ambigu
    row('0590', 'X', 'Métropole'),                                               // territoire incohérent avec l'indicatif
    row('0105', 'X', 'Martinique'),                                              // préfixe métropolitain annoncé outre-mer
    '1056;1056000000;1056999999;FRTE;Métropole;01/01/2017',                     // préfixe invalide
    'abc',
  );
  assert.equal(read, 10);
  assert.equal(ranges.length, 1);
  assert.deepEqual(rejected, {
    duplicate: 1, short_number_not_e164: 1, unsupported_length: 1, range_not_prefix_aligned: 1,
    ambiguous_overseas_prefix: 1, territory_mismatch: 2, invalid_prefix: 1, malformed_row: 1,
  });
});

test('an unexpected header fails the whole import rather than importing a changed format', () => {
  assert.throws(() => parseMajnum('A;B;C\n1;2;3'), (error: unknown) => error instanceof SyncError && error.code === 'unexpected_format');
  assert.throws(() => parseMajnum(''), (error: unknown) => error instanceof SyncError && error.code === 'unexpected_format');
});

test('tolerates a UTF-8 byte order mark and Windows line endings', () => {
  const text = `\uFEFF${header}\r\n${row('01056')}\r\n`;
  assert.equal(parseMajnum(text).ranges.length, 1);
});
