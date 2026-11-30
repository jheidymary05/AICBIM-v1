import test from 'node:test';
import assert from 'node:assert/strict';
import { calculateCotizacion } from './cotizacion';

test('calcula subtotal, IGV y total de una cotización', () => {
  const totals = calculateCotizacion({
    lines: [
      { cantidad: 2, precioUnitarioCents: 5000 },
      { cantidad: 1, precioUnitarioCents: 10000 }
    ]
  });
  assert.equal(totals.subtotalCents, 20000);
  assert.equal(totals.igvCents, 3600);
  assert.equal(totals.totalCents, 23600);
  assert.equal(totals.netoCents, 23600);
});

test('aplica descuento y retención', () => {
  const totals = calculateCotizacion({
    lines: [{ cantidad: 1, precioUnitarioCents: 20000 }],
    descuentoCents: 1000,
    retencionPercent: 3
  });
  assert.equal(totals.baseCents, 19000);
  assert.equal(totals.igvCents, 3420);
  assert.equal(totals.totalCents, 22420);
  assert.equal(totals.retencionCents, 673);
  assert.equal(totals.netoCents, 21747);
});
