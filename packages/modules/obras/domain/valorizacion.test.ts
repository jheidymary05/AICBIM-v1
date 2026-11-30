import test from 'node:test';
import assert from 'node:assert/strict';
import { calculateValorizacion } from './valorizacion';

test('calcula valorización con amortización, retención y detracción', () => {
  const totals = calculateValorizacion({
    valorizadoCents: 1000000,
    amortizacionAdelantoCents: 100000,
    retencionPercent: 3,
    detraccionPercent: 4
  });
  assert.equal(totals.baseCents, 900000);
  assert.equal(totals.igvCents, 162000);
  assert.equal(totals.totalCents, 1062000);
  assert.equal(totals.retencionCents, 31860);
  assert.equal(totals.detraccionCents, 42480);
  assert.equal(totals.netoCents, 987660);
});

test('no aplica detracción bajo el mínimo', () => {
  const totals = calculateValorizacion({
    valorizadoCents: 50000,
    detraccionPercent: 4
  });
  assert.equal(totals.totalCents, 59000);
  assert.equal(totals.detraccionCents, 0);
});
