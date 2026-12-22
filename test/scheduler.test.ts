import assert from 'node:assert/strict';
import { test } from 'node:test';
import { SCHEDULE_HOURS, nextRun, previousRun } from '../src/worker/scheduler.ts';

const parisClock = new Intl.DateTimeFormat('en-GB', { timeZone: 'Europe/Paris', hourCycle: 'h23', hour: '2-digit', minute: '2-digit' });
const next = (iso: string) => nextRun(new Date(iso)).toISOString();

test('runs at 00h, 06h, 12h and 18h Paris time (winter, UTC+1)', () => {
  assert.deepEqual([...SCHEDULE_HOURS], [0, 6, 12, 18]);
  assert.equal(next('2026-12-22T11:59:00Z'), '2026-12-22T17:00:00.000Z'); // 12:59 Paris -> 18:00 Paris
  assert.equal(next('2026-12-22T22:30:00Z'), '2026-12-22T23:00:00.000Z'); // 23:30 Paris -> minuit Paris
  assert.equal(next('2026-12-22T23:00:00Z'), '2026-12-23T05:00:00.000Z'); // minuit pile -> 06:00 Paris, jamais le même créneau
});

test('the next run is strictly after now', () => {
  assert.equal(next('2026-12-22T11:00:00Z'), '2026-12-22T17:00:00.000Z'); // 12:00 Paris pile -> 18:00
});

test('runs at the same Paris wall-clock hours in summer (UTC+2)', () => {
  assert.equal(next('2026-07-15T10:00:00Z'), '2026-07-15T16:00:00.000Z'); // 12:00 Paris -> 18:00 Paris
  assert.equal(next('2026-07-15T21:59:00Z'), '2026-07-15T22:00:00.000Z'); // 23:59 Paris -> minuit Paris
});

test('survives the spring clock change (last Sunday of March): 5 h gap, still 06:00 Paris', () => {
  assert.equal(next('2027-03-27T23:00:01Z'), '2027-03-28T04:00:00.000Z'); // 00:00 CET passé -> 06:00 CEST
});

test('survives the autumn clock change (last Sunday of October): 7 h gap, still 06:00 Paris', () => {
  assert.equal(next('2027-10-30T22:00:01Z'), '2027-10-31T05:00:00.000Z'); // 00:00 CEST passé -> 06:00 CET
});

test('over two full years every run is on a 00/06/12/18 Paris hour, strictly increasing, 5 to 7 hours apart', () => {
  let cursor = new Date('2026-01-01T00:00:00Z');
  const allowed = new Set(['00:00', '06:00', '12:00', '18:00']);
  let previous = 0;
  for (let i = 0; i < 4 * 365 * 2; i++) {
    const run = nextRun(cursor);
    assert.ok(allowed.has(parisClock.format(run)), `${run.toISOString()} -> ${parisClock.format(run)}`);
    assert.ok(run.getTime() > cursor.getTime());
    if (previous) {
      const gapHours = (run.getTime() - previous) / 3_600_000;
      assert.ok(gapHours >= 5 && gapHours <= 7, `gap ${gapHours} h before ${run.toISOString()}`);
    }
    previous = run.getTime();
    cursor = run;
  }
});

test('previousRun returns the latest slot already due, used to catch up a missed run', () => {
  assert.equal(previousRun(new Date('2026-12-22T11:00:00Z')).toISOString(), '2026-12-22T11:00:00.000Z'); // 12:00 Paris pile
  assert.equal(previousRun(new Date('2026-12-22T10:59:59Z')).toISOString(), '2026-12-22T05:00:00.000Z'); // 06:00 Paris
});
