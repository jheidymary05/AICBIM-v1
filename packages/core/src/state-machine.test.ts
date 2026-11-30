import test from 'node:test';
import assert from 'node:assert/strict';
import { assertTransition, canApprove, canTransition } from './state-machine';

test('permite el flujo de aprobación', () => {
  assert.equal(canTransition('BORRADOR', 'EN_REVISION'), true);
  assert.equal(canTransition('EN_REVISION', 'APROBADO'), true);
  assert.equal(canTransition('APROBADO', 'PUBLICADO'), true);
});

test('bloquea saltos de estado', () => {
  assert.equal(canTransition('BORRADOR', 'APROBADO'), false);
  assert.throws(() => assertTransition('ANULADO', 'EN_REVISION'));
});

test('nadie aprueba lo que creó, salvo Gerencia', () => {
  const document = { createdBy: 'u-1' };
  assert.equal(canApprove({ usuarioId: 'u-1', esGerencia: false }, document), false);
  assert.equal(canApprove({ usuarioId: 'u-1', esGerencia: true }, document), true);
  assert.equal(canApprove({ usuarioId: 'u-2', esGerencia: false }, document), true);
});
