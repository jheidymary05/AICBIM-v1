import type { DomainEventName } from '../../../core/src/events';

export const CONTRATOS_EVENTS = {
  aprobado: 'contrato.aprobado' as DomainEventName
} as const;

export const CONTRATOS_EMITS = [CONTRATOS_EVENTS.aprobado] as const;
export const CONTRATOS_LISTENS = ['cotizacion.publicada'] as const;
