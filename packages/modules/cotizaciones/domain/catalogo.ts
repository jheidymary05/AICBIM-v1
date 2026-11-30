export type LineaNegocioServicio = 'BIM' | 'OBRA' | 'MAQUINARIA';
export type UnidadServicio = 'glb' | 'm2' | 'hora' | 'dia' | 'mes' | 'entregable';

export interface ServicioCatalogo {
  id?: string;
  codigo: string;
  nombre: string;
  lineaNegocio: LineaNegocioServicio;
  unidad: UnidadServicio;
  precioReferencialCents: number;
  descripcionParaCotizacion?: string | null;
  activo?: boolean;
}

export interface ServicioCotizacionSnapshot {
  servicioId: string | null;
  codigo: string;
  nombre: string;
  unidad: UnidadServicio;
  precioReferencialCents: number;
}

export function snapshotServicioCotizacion(
  servicio: ServicioCatalogo,
  precioCents: number = servicio.precioReferencialCents
): ServicioCotizacionSnapshot {
  if (!Number.isSafeInteger(precioCents) || precioCents < 0) {
    throw new Error('Precio de servicio no válido.');
  }

  return {
    servicioId: servicio.id ?? null,
    codigo: servicio.codigo,
    nombre: servicio.nombre,
    unidad: servicio.unidad,
    precioReferencialCents: precioCents
  };
}

export function snapshotSigueSiendoReferencia(
  snapshot: ServicioCotizacionSnapshot,
  catalogo: ServicioCatalogo
): boolean {
  return snapshot.servicioId === (catalogo.id ?? null)
    && snapshot.codigo === catalogo.codigo
    && snapshot.nombre === catalogo.nombre
    && snapshot.unidad === catalogo.unidad
    && snapshot.precioReferencialCents === catalogo.precioReferencialCents;
}
