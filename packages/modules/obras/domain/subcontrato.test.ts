import test from 'node:test';
import assert from 'node:assert/strict';
import { calcularValorizacionSubcontrato } from './subcontrato';

test('calcula IGV, retención y amortización del adelanto', () => {
  const result = calcularValorizacionSubcontrato({
    subtotalCents: 10_000_00,
    igvPercent: 18,
    retencionPercent: 5,
    adelantoPendienteCents: 2_000_00
  });

  assert.equal(result.igvCents, 1_800_00);
  assert.equal(result.totalCents, 11_800_00);
  assert.equal(result.retencionCents, 500_00);
  assert.equal(result.amortizacionAdelantoCents, 2_000_00);
  assert.equal(result.netoCents, 9_300_00);
});

test('la amortización no supera el saldo disponible', () => {
  const result = calcularValorizacionSubcontrato({
    subtotalCents: 1_000_00,
    retencionPercent: 10,
    adelantoPendienteCents: 5_000_00
  });

  assert.equal(result.amortizacionAdelantoCents, result.totalCents - result.retencionCents);
  assert.equal(result.netoCents, 0);
});
