import test from 'node:test';
import assert from 'node:assert/strict';
import { calculateHorasParte, evaluateMaintenance } from './horometro';

test('calcula las horas de un parte', () => {
  assert.equal(calculateHorasParte({ inicial: 100, final: 120.5 }), 20.5);
  assert.throws(() => calculateHorasParte({ inicial: 120, final: 100 }));
});

test('alerta mantenimiento a 20 horas del próximo servicio', () => {
  const status = evaluateMaintenance({
    lecturaActual: 230,
    intervaloHoras: 250,
    ultimoMantenimientoHoras: 0,
    alertaHoras: 20
  });
  assert.equal(status.horasDesdeMantenimiento, 230);
  assert.equal(status.proximoMantenimientoEn, 250);
  assert.equal(status.restantes, 20);
  assert.equal(status.alerta, true);
  assert.equal(status.vencido, false);
});

test('marca mantenimiento vencido', () => {
  const status = evaluateMaintenance({
    lecturaActual: 260,
    intervaloHoras: 250,
    ultimoMantenimientoHoras: 0
  });
  assert.equal(status.restantes, -10);
  assert.equal(status.vencido, true);
});
