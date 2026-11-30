export type DomainEventName =
  | 'cliente.creado'
  | 'cotizacion.aprobada'
  | 'cotizacion.publicada'
  | 'contrato.aprobado'
  | 'proyecto.creado'
  | 'entregable.publicado'
  | 'presupuesto.aprobado'
  | 'parte_diario.aprobado'
  | 'parte_maquinaria.aprobado'
  | 'tareo.aprobado'
  | 'requerimiento.aprobado'
  | 'valorizacion.aprobada'
  | 'valorizacion_alquiler.aprobada'
  | 'comprobante.emitido'
  | 'cobro.registrado'
  | 'pago.registrado'
  | 'caja_chica.aprobada'
  | 'mantenimiento.completado'
  | 'equipo.disponible'
  | 'alerta.generada'
  | 'notificacion.enviada'
  | 'servicio.creado'
  | 'servicio.actualizado'
  | 'subcontrato.aprobado'
  | 'subcontrato_valorizacion.aprobada'
  | 'obra.cerrada'
  | 'proyecto.cerrado';

export interface DomainEvent<TName extends DomainEventName = DomainEventName, TPayload = unknown> {
  readonly name: TName;
  readonly occurredAt: string;
  readonly payload: TPayload;
}

export function createDomainEvent<TName extends DomainEventName, TPayload>(
  name: TName,
  payload: TPayload,
  occurredAt: string = new Date().toISOString()
): DomainEvent<TName, TPayload> {
  return { name, occurredAt, payload };
}

export const CROSS_MODULE_EVENTS: readonly DomainEventName[] = [
  'parte_maquinaria.aprobado',
  'tareo.aprobado',
  'requerimiento.aprobado',
  'valorizacion.aprobada',
  'valorizacion_alquiler.aprobada',
  'comprobante.emitido',
  'cobro.registrado',
  'pago.registrado'
];
