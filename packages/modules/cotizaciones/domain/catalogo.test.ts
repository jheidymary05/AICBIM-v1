import test from 'node:test';
import assert from 'node:assert/strict';
import {
  snapshotServicioCotizacion,
  snapshotSigueSiendoReferencia,
  type ServicioCatalogo
} from './catalogo';

const servicio: ServicioCatalogo = {
  id: 'servicio-1',
  codigo: 'BIM-MOD-001',
  nombre: 'Modelado BIM arquitectura',
  lineaNegocio: 'BIM',
  unidad: 'm2',
  precioReferencialCents: 800
};

test('el snapshot conserva el precio aunque cambie el catálogo', () => {
  const snapshot = snapshotServicioCotizacion(servicio);
  servicio.precioReferencialCents = 950;

  assert.equal(snapshot.precioReferencialCents, 800);
  assert.equal(snapshot.codigo, 'BIM-MOD-001');
  assert.equal(snapshotSigueSiendoReferencia(snapshot, servicio), false);
});

test('permite congelar un precio negociado distinto al referencial', () => {
  const snapshot = snapshotServicioCotizacion(servicio, 725);
  assert.equal(snapshot.precioReferencialCents, 725);
});
