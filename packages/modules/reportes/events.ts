import type { DomainEventName } from '../../../core/src/events';

export const REPORTES_EVENTS = {} as const;

export const REPORTES_EMITS = [] as const;
export const REPORTES_LISTENS = [
  'valorizacion.aprobada',
  'comprobante.emitido',
  'cobro.registrado'
] as const satisfies readonly DomainEventName[];
