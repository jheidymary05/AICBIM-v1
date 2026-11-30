import test from 'node:test';
import assert from 'node:assert/strict';
import {
  NOTIFICATION_EVENTS,
  isNotificationEvent,
  notificationGroup,
  rolesForNotification
} from './eventos';

test('los eventos críticos notifican a Gerencia', () => {
  assert.deepEqual(rolesForNotification('documento.enviado_revision'), ['GER']);
  assert.deepEqual(rolesForNotification('sync.conflicto'), ['GER']);
});

test('las alertas operativas incluyen administración y gerencia', () => {
  assert.deepEqual(rolesForNotification('equipo.documento_por_vencer'), ['ADM', 'GER']);
  assert.deepEqual(rolesForNotification('garantia.por_vencer'), ['ADM', 'GER']);
});

test('las respuestas del cliente se agrupan en portal', () => {
  assert.equal(notificationGroup('portal.conforme'), 'portal');
  assert.equal(notificationGroup('portal.observado'), 'portal');
});

test('el catálogo de eventos es válido y cerrado', () => {
  assert.equal(isNotificationEvent('factura.vencida'), true);
  assert.equal(isNotificationEvent('evento.inventado'), false);
  assert.equal(new Set(NOTIFICATION_EVENTS).size, NOTIFICATION_EVENTS.length);
});
