import assert from 'node:assert/strict';
import { test } from 'node:test';
import { computeReputation, type ExternalSignal, type ReportSignal, type ReputationInput } from '../src/reputation/engine.ts';

const now = new Date('2026-12-22T12:00:00Z');
const daysAgo = (n: number) => new Date(now.getTime() - n * 86_400_000);
const report = (id: string, ageDays = 1, category = 'fake_parcel'): ReportSignal => ({ installationHash: id.padEnd(64, '0'), category, createdAt: daysAgo(ageDays) });
const external = (confidence: number, usable = true): ExternalSignal => ({ confidence, category: 'fraud', lastSeenAt: daysAgo(1), expiresAt: new Date(now.getTime() + 30 * 86_400_000), usable });
const input = (overrides: Partial<ReputationInput> = {}): ReputationInput => ({
  now, reports: [], external: [], moderatorVerified: false, isException: false, hasOpenDispute: false, campaignSuspected: false, quarantined: false, ...overrides,
});

test('no signal means unknown, never safe', () => {
  const result = computeReputation(input());
  assert.equal(result.status, 'unknown');
  assert.equal(result.score, 0);
  assert.equal(result.spoofingRisk, true);
});

test('a single report never exceeds "reported"', () => {
  const result = computeReputation(input({ reports: [report('a')] }));
  assert.equal(result.status, 'reported');
  assert.ok(result.score < 40);
});

test('the same installation reporting many times counts once', () => {
  const reports = Array.from({ length: 50 }, (_, i) => report('a', i % 30));
  const result = computeReputation(input({ reports }));
  assert.equal(result.independentReports, 1);
  assert.equal(result.status, 'reported');
});

test('a single external signal, even at 100, is only "reported"', () => {
  assert.equal(computeReputation(input({ external: [external(100)] })).status, 'reported');
});

test('several independent and coherent reports become suspicious but not verified', () => {
  const result = computeReputation(input({ reports: [report('a'), report('b'), report('c'), report('d')] }));
  assert.equal(result.status, 'suspicious');
  assert.equal(result.dominantCategory, 'fake_parcel');
});

test('verified_threat needs a moderator or validated external source plus independent reports', () => {
  const reports = [report('a'), report('b'), report('c')];
  assert.equal(computeReputation(input({ reports })).status, 'suspicious');
  assert.equal(computeReputation(input({ reports, external: [external(90)] })).status, 'verified_threat');
  assert.equal(computeReputation(input({ reports: [report('a')], moderatorVerified: true })).status, 'verified_threat');
});

test('an external source that is not licensed or enabled is ignored', () => {
  const reports = [report('a'), report('b'), report('c')];
  assert.equal(computeReputation(input({ reports, external: [external(100, false)] })).status, 'suspicious');
  assert.equal(computeReputation(input({ external: [external(100, false)] })).status, 'unknown');
});

test('a suspected campaign or quarantine freezes automatic promotion', () => {
  const reports = [report('a'), report('b'), report('c'), report('d')];
  const evidence = { reports, external: [external(95)] };
  assert.equal(computeReputation(input({ ...evidence, campaignSuspected: true })).status, 'reported');
  assert.equal(computeReputation(input({ ...evidence, quarantined: true })).status, 'reported');
  assert.equal(computeReputation(input({ reports: [report('a')], moderatorVerified: true, quarantined: true })).status, 'reported');
});

test('an exception always wins and an open dispute marks the number disputed', () => {
  const reports = [report('a'), report('b'), report('c')];
  assert.equal(computeReputation(input({ reports, moderatorVerified: true, isException: true })).status, 'unknown');
  assert.equal(computeReputation(input({ reports, hasOpenDispute: true })).status, 'disputed');
});

test('old signals expire and recent ones weigh more than old ones', () => {
  assert.equal(computeReputation(input({ reports: [report('a', 100)] })).status, 'unknown');
  const fresh = computeReputation(input({ reports: [report('a', 1), report('b', 1)] })).score;
  const stale = computeReputation(input({ reports: [report('a', 80), report('b', 80)] })).score;
  assert.ok(fresh > stale);
  const oldSignal: ExternalSignal = { ...external(50), lastSeenAt: daysAgo(95) };
  assert.equal(computeReputation(input({ external: [oldSignal] })).status, 'expired');
});

test('incoherent categories lower the score', () => {
  const coherent = computeReputation(input({ reports: [report('a'), report('b'), report('c')] })).score;
  const mixed = computeReputation(input({ reports: [report('a', 1, 'fake_parcel'), report('b', 1, 'silent_call'), report('c', 1, 'fake_bank_advisor')] })).score;
  assert.ok(mixed < coherent);
});
