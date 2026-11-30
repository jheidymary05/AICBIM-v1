import test from 'node:test';
import assert from 'node:assert/strict';
import { addDaysUtc, formatLima, isUtcIso, limaDateKey, toUtcIso } from './dates';

test('guarda fechas en UTC', () => {
  assert.equal(toUtcIso('2026-11-03T05:00:00Z'), '2026-11-03T05:00:00.000Z');
  assert.equal(addDaysUtc('2026-11-03T05:00:00Z', 1), '2026-11-04T05:00:00.000Z');
});

test('muestra la fecha en hora de Lima', () => {
  assert.equal(limaDateKey('2026-11-03T04:00:00Z'), '2026-11-02');
  assert.match(formatLima('2026-11-03T05:00:00Z'), /2026/);
});

test('reconoce ISO UTC', () => {
  assert.equal(isUtcIso('2026-11-03T05:00:00Z'), true);
  assert.equal(isUtcIso('2026-11-03T05:00:00-05:00'), false);
});
