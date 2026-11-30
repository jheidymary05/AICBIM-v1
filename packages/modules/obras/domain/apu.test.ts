import test from 'node:test';
import assert from 'node:assert/strict';
import { calculateApu } from './apu';

test('calcula APU con desperdicio, herramientas e indirectos', () => {
  const totals = calculateApu({
    materiales: [{ cantidad: 2, precioUnitarioCents: 1000, desperdicioPercent: 10 }],
    manoObra: [{ cantidad: 1, precioUnitarioCents: 5000 }],
    equipo: [{ cantidad: 3, precioUnitarioCents: 1000 }],
    herramientasPercent: 5,
    indirectosPercent: 10
  });
  assert.equal(totals.materialesCents, 2200);
  assert.equal(totals.manoObraCents, 5000);
  assert.equal(totals.equipoCents, 3000);
  assert.equal(totals.costoDirectoCents, 10200);
  assert.equal(totals.herramientasCents, 510);
  assert.equal(totals.indirectosCents, 1071);
  assert.equal(totals.totalCents, 11781);
});

test('rechaza precios negativos', () => {
  assert.throws(() => calculateApu({
    materiales: [{ cantidad: 1, precioUnitarioCents: -1 }],
    manoObra: [],
    equipo: []
  }));
});
