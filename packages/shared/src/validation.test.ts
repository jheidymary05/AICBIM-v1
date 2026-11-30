import test from 'node:test';
import assert from 'node:assert/strict';
import { moneyInputSchema, rucSchema, utcIsoSchema } from './validation';

test('valida RUC peruano', () => {
  assert.equal(rucSchema.safeParse('20123456789').success, true);
  assert.equal(rucSchema.safeParse('10123456789').success, true);
  assert.equal(rucSchema.safeParse('12345678901').success, false);
});

test('normaliza importes a céntimos', () => {
  assert.equal(moneyInputSchema.parse('123.45'), 12345);
  assert.equal(moneyInputSchema.parse(10), 1000);
});

test('valida fechas UTC', () => {
  assert.equal(utcIsoSchema.safeParse('2026-11-03T05:00:00.000Z').success, true);
  assert.equal(utcIsoSchema.safeParse('2026-11-03T05:00:00-05:00').success, false);
});
