import test from 'node:test';
import assert from 'node:assert/strict';
import { addIgvCents, addMoney, money, percentOfCents, splitIgvCents, toCents } from './money';

test('convierte importes decimales a céntimos exactos', () => {
  assert.equal(toCents('123.45'), 12345);
  assert.equal(toCents('0.01'), 1);
  assert.equal(toCents('10'), 1000);
  assert.equal(toCents('123.455'), 12346);
  assert.equal(toCents(-1.005), -101);
});

test('separa IGV desde un total y lo agrega a un subtotal', () => {
  assert.deepEqual(splitIgvCents(11800), { subtotalCents: 10000, igvCents: 1800 });
  assert.deepEqual(addIgvCents(10000), { igvCents: 1800, totalCents: 11800 });
  assert.equal(percentOfCents(10000, 4), 400);
});

test('suma montos solo de la misma moneda', () => {
  assert.deepEqual(addMoney(money(1000, 'PEN'), money(250, 'PEN')), { cents: 1250, currency: 'PEN' });
  assert.throws(() => addMoney(money(1000, 'PEN'), money(250, 'USD')));
});
