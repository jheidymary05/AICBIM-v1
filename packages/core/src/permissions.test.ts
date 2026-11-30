import test from 'node:test';
import assert from 'node:assert/strict';
import { ALL_PERMISSIONS, canAll, canAny, can, permissionsForLegacyRole, permissionsForRoles } from './permissions';

test('Gerencia tiene todos los permisos', () => {
  const granted = permissionsForLegacyRole('gerencia');
  assert.equal(granted.length, ALL_PERMISSIONS.length);
  assert.equal(can(granted, 'finanzas.aprobar'), true);
});

test('Administración no aprueba cotizaciones', () => {
  const granted = permissionsForRoles(['ADM']);
  assert.equal(can(granted, 'cotizacion.crear'), true);
  assert.equal(can(granted, 'cotizacion.aprobar'), false);
});

test('Residente registra ejecución y tareo, pero no aprueba finanzas', () => {
  const granted = permissionsForRoles(['RES']);
  assert.equal(canAll(granted, ['ejecucion.crear', 'tareo.enviar']), true);
  assert.equal(can(granted, 'finanzas.aprobar'), false);
});

test('Cliente solo accede al portal', () => {
  const granted = permissionsForRoles(['CLI']);
  assert.equal(can(granted, 'portal.leer'), true);
  assert.equal(canAny(granted, ['finanzas.leer', 'comprobante.leer']), false);
});
