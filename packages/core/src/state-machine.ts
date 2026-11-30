export const APPROVAL_STATES = [
  'BORRADOR',
  'EN_REVISION',
  'OBSERVADO',
  'APROBADO',
  'PUBLICADO',
  'ANULADO'
] as const;

export type ApprovalState = (typeof APPROVAL_STATES)[number];

export const APPROVAL_TRANSITIONS: Record<ApprovalState, readonly ApprovalState[]> = {
  BORRADOR: ['EN_REVISION', 'ANULADO'],
  EN_REVISION: ['OBSERVADO', 'APROBADO', 'ANULADO'],
  OBSERVADO: ['EN_REVISION', 'ANULADO'],
  APROBADO: ['PUBLICADO', 'ANULADO'],
  PUBLICADO: ['ANULADO'],
  ANULADO: []
};

export function canTransition(from: ApprovalState, to: ApprovalState): boolean {
  return APPROVAL_TRANSITIONS[from].includes(to);
}

export function assertTransition(from: ApprovalState, to: ApprovalState): void {
  if (!canTransition(from, to)) {
    throw new Error(`Transición no permitida: ${from} → ${to}`);
  }
}

export interface ApprovalActor {
  usuarioId: string;
  esGerencia: boolean;
}

export function canApprove(actor: ApprovalActor, document: { createdBy: string | null }): boolean {
  if (!document.createdBy) return true;
  return actor.esGerencia || actor.usuarioId !== document.createdBy;
}
