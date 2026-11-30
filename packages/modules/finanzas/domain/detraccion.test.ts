import test from 'node:test';
import assert from 'node:assert/strict';
import { calculateDetraccion, DETRACCION_RATES } from './detraccion';

test('aplica la tasa de construcción desde S/ 700', () => {
  const result = calculateDetraccion({ baseCents: 100000, codigo: 'CONSTRUCCION' });
  assert.equal(result.aplica, true);
  assert.equal(result.porcentaje, DETRACCION_RATES.CONSTRUCCION);
  assert.equal(result.montoCents, 4000);
  assert.equal(result.netoCents, 96000);
});

test('no aplica detracción bajo el mínimo', () => {
  const result = calculateDetraccion({ baseCents: 69999, codigo: 'CONSTRUCCION' });
  assert.equal(result.aplica, false);
  assert.equal(result.montoCents, 0);
});

test('aplica arrendamiento y tasa personalizada', () => {
  assert.equal(calculateDetraccion({ baseCents: 100000, codigo: 'ARRENDAMIENTO_BIENES' }).montoCents, 10000);
  assert.equal(calculateDetraccion({ baseCents: 100000, codigo: 'DEMAS_SERVICIOS', porcentaje: 12 }).montoCents, 12000);
});
