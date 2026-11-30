import test from 'node:test';
import assert from 'node:assert/strict';
import { calcularLiquidacionObra, puedeCerrarObra } from './liquidacion';

test('calcula el saldo final de la liquidación', () => {
  const result = calcularLiquidacionObra({
    montoContratoCents: 100_000_00,
    montoFinalCents: 110_000_00,
    totalValorizadoCents: 90_000_00,
    adelantosAmortizadosCents: 10_000_00,
    penalidadesCents: 2_000_00,
    fondoGarantiaCents: 3_000_00
  });

  assert.equal(result.montoFinalCents, 110_000_00);
  assert.equal(result.saldoFinalCents, 5_000_00);
});

test('permite saldo negativo cuando se valorizó de más', () => {
  const result = calcularLiquidacionObra({
    montoContratoCents: 100_000_00,
    totalValorizadoCents: 105_000_00,
    adelantosAmortizadosCents: 0,
    penalidadesCents: 0,
    fondoGarantiaCents: 0
  });

  assert.equal(result.saldoFinalCents, -5_000_00);
});

test('solo Gerencia cierra con liquidación aprobada', () => {
  assert.equal(
    puedeCerrarObra({ estadoLiquidacion: 'APROBADO', esGerente: true, obraCerrada: false }).puedeCerrar,
    true
  );
  assert.equal(
    puedeCerrarObra({ estadoLiquidacion: 'EN_REVISION', esGerente: true, obraCerrada: false }).puedeCerrar,
    false
  );
  assert.equal(
    puedeCerrarObra({ estadoLiquidacion: 'APROBADO', esGerente: false, obraCerrada: false }).puedeCerrar,
    false
  );
});
