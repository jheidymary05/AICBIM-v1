import test from 'node:test';
import assert from 'node:assert/strict';
import {
  diasParaVencer,
  estaVigenteGarantia,
  nivelAlertaGarantia,
  requiereAccionGarantia
} from './garantia';

test('calcula los días de vencimiento sin desfase de zona horaria', () => {
  assert.equal(diasParaVencer('2026-11-19', '2026-11-04'), 15);
  assert.equal(diasParaVencer('2026-11-03', '2026-11-04'), -1);
});

test('clasifica las alertas a 30, 15 y 5 días', () => {
  assert.equal(nivelAlertaGarantia(30), 'MEDIO');
  assert.equal(nivelAlertaGarantia(15), 'ALTO');
  assert.equal(nivelAlertaGarantia(5), 'CRITICO');
  assert.equal(nivelAlertaGarantia(-1), 'VENCIDO');
  assert.equal(nivelAlertaGarantia(31), 'VIGENTE');
});

test('solo las garantías vigentes o renovadas requieren acción', () => {
  assert.equal(
    requiereAccionGarantia({ fechaVencimiento: '2026-11-19', estado: 'VIGENTE' }, '2026-11-04'),
    true
  );
  assert.equal(
    requiereAccionGarantia({ fechaVencimiento: '2026-11-19', estado: 'DEVUELTA' }, '2026-11-04'),
    false
  );
  assert.equal(estaVigenteGarantia('RENOVADA'), true);
  assert.equal(estaVigenteGarantia('EJECUTADA'), false);
});
