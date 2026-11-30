import type { DomainEventName } from '../../../core/src/events';

export const FINANZAS_EVENTS = {
  valorizacionAlquilerAprobada: 'valorizacion_alquiler.aprobada' as DomainEventName,
  comprobanteEmitido: 'comprobante.emitido' as DomainEventName,
  cobroRegistrado: 'cobro.registrado' as DomainEventName,
  pagoRegistrado: 'pago.registrado' as DomainEventName,
  cajaChicaAprobada: 'caja_chica.aprobada' as DomainEventName
} as const;

export const FINANZAS_EMITS = [
  FINANZAS_EVENTS.valorizacionAlquilerAprobada,
  FINANZAS_EVENTS.comprobanteEmitido,
  FINANZAS_EVENTS.cobroRegistrado,
  FINANZAS_EVENTS.pagoRegistrado,
  FINANZAS_EVENTS.cajaChicaAprobada
] as const;
export const FINANZAS_LISTENS = ['valorizacion.aprobada', 'parte_maquinaria.aprobado', 'tareo.aprobado'] as const;
