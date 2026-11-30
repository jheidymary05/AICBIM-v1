import { Component, OnInit, computed, inject, signal } from '@angular/core';
import { FormsModule } from '@angular/forms';
import { ActivatedRoute, RouterLink } from '@angular/router';
import { MatIconModule } from '@angular/material/icon';
import { MatSnackBar, MatSnackBarModule } from '@angular/material/snack-bar';
import { ApprovalService } from '../../core/services/approval.service';
import { AuthService } from '../../core/services/auth.service';
import { ConnectivityService } from '../../core/services/connectivity.service';
import {
  APPROVAL_STATE_LABELS,
  ApprovalObservation,
  ApprovalRow,
  ApprovalState
} from '../../core/models/approval.model';
import { errorText, relativeDate } from '../../core/ui/format';
import { ChipTone } from '../../core/ui/status';
import { StatusChipComponent } from '../../shared/status-chip.component';

type StateFilter = ApprovalState | 'todos';
type EntityFilter = string | 'todas';

interface ObservationDraft {
  seccion_o_campo: string;
  texto: string;
}

const BULK_LIMIT = 10;

const ENTITY_LABELS: Record<string, string> = {
  cliente: 'Cliente',
  cotizacion: 'Cotización',
  contrato: 'Contrato',
  adenda: 'Adenda',
  proyecto: 'Proyecto',
  presupuesto: 'Presupuesto',
  cronograma: 'Cronograma',
  entregable: 'Entregable',
  valorizacion: 'Valorización',
  informe_avance: 'Informe de avance',
  cuaderno_obra: 'Cuaderno de obra',
  parte_maquinaria: 'Parte de maquinaria',
  orden_compra: 'Orden de compra',
  requerimiento: 'Requerimiento',
  gasto_caja_chica: 'Gasto de caja chica',
  tareo: 'Tareo',
  comprobante: 'Comprobante',
  avance: 'Avance',
  ejecucion: 'Ejecución',
  maquinaria: 'Maquinaria',
  mantenimiento: 'Mantenimiento',
  logistica: 'Logística',
  personal: 'Personal',
  finanzas: 'Finanzas'
};

const OBRA_TABS: Record<string, string> = {
  presupuesto: 'presupuesto',
  cronograma: 'cronograma',
  cuaderno_obra: 'cuaderno',
  valorizacion: 'valorizaciones',
  informe_avance: 'documentos',
  avance: 'resumen'
};

const PROJECT_TABS: Record<string, string> = {
  entregable: 'entregables',
  informe_avance: 'documentos',
  avance: 'documentos',
  presupuesto: 'costos',
  valorizacion: 'costos',
  cronograma: 'resumen'
};

@Component({
  selector: 'app-approvals-list',
  standalone: true,
  imports: [FormsModule, RouterLink, MatIconModule, MatSnackBarModule, StatusChipComponent],
  templateUrl: './approvals-list.component.html'
})
export class ApprovalsListComponent implements OnInit {
  private readonly approvals = inject(ApprovalService);
  private readonly auth = inject(AuthService);
  private readonly route = inject(ActivatedRoute);
  private readonly snack = inject(MatSnackBar);
  readonly connectivity = inject(ConnectivityService);

  readonly stateLabels = APPROVAL_STATE_LABELS;
  readonly ago = relativeDate;
  readonly bulkLimit = BULK_LIMIT;

  isLoading = signal(true);
  rows = signal<ApprovalRow[]>([]);
  estado = signal<StateFilter>('EN_REVISION');
  entidad = signal<EntityFilter>('todas');
  search = signal('');
  selectedIds = signal<Set<string>>(new Set());
  busyId = signal<string | null>(null);
  bulkBusy = signal(false);

  observationTarget = signal<ApprovalRow | null>(null);
  observationComment = '';
  observationDrafts: ObservationDraft[] = [{ seccion_o_campo: '', texto: '' }];
  observationError = signal<string | null>(null);
  observationBusy = signal(false);

  readonly counts = computed(() => {
    const all = this.rows();
    return {
      revision: all.filter(row => row.estado === 'EN_REVISION').length,
      tecnica: all.filter(row => row.estado === 'REVISION_TECNICA').length,
      observado: all.filter(row => row.estado === 'OBSERVADO').length,
      aprobado: all.filter(row => row.estado === 'APROBADO').length,
      total: all.length
    };
  });

  readonly entityOptions = computed(() => {
    const codes = [...new Set(this.rows().map(row => row.entidad))];
    return codes
      .map(code => ({ code, label: this.entityLabelCode(code) }))
      .sort((a, b) => a.label.localeCompare(b.label, 'es'));
  });

  readonly filtered = computed(() => {
    const state = this.estado();
    const entity = this.entidad();
    const text = this.search().trim().toLowerCase();

    return this.rows().filter(row => {
      if (state !== 'todos' && row.estado !== state) return false;
      if (entity !== 'todas' && row.entidad !== entity) return false;
      if (!text) return true;
      return [
        row.titulo,
        row.entidad_id,
        row.entidad,
        row.obra_titulo,
        row.project_code,
        row.service_line,
        row.solicitante_nombre,
        row.comentario
      ].some(value => (value ?? '').toLowerCase().includes(text));
    });
  });

  readonly selectedRows = computed(() => {
    const selected = this.selectedIds();
    return this.rows().filter(row => selected.has(row.id));
  });

  readonly selectableVisible = computed(() =>
    this.filtered().filter(row => row.estado === 'EN_REVISION' && this.canApprove(row))
  );

  readonly allVisibleSelected = computed(() => {
    const visible = this.selectableVisible();
    return visible.length > 0 && visible.every(row => this.selectedIds().has(row.id));
  });

  async ngOnInit(): Promise<void> {
    const entidad = this.route.snapshot.queryParamMap.get('entidad');
    if (entidad) this.entidad.set(entidad as EntityFilter);
    await this.reload();
  }

  async reload(): Promise<void> {
    this.isLoading.set(true);
    try {
      this.rows.set(await this.approvals.listPending());
      this.pruneSelection();
    } catch (e) {
      this.rows.set([]);
      this.snack.open(errorText(e, 'No se pudo cargar la bandeja de aprobaciones.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.isLoading.set(false);
    }
  }

  setEstado(state: StateFilter): void {
    this.estado.set(state);
    this.pruneSelection();
  }

  setEntidad(entity: EntityFilter): void {
    this.entidad.set(entity);
    this.pruneSelection();
  }

  clearFilters(): void {
    this.estado.set('EN_REVISION');
    this.entidad.set('todas');
    this.search.set('');
    this.selectedIds.set(new Set());
  }

  entityLabel(row: ApprovalRow): string {
    return this.entityLabelCode(row.entidad);
  }

  entityLabelCode(code: string): string {
    return ENTITY_LABELS[code] ?? code;
  }

  contextLabel(row: ApprovalRow): string {
    if (row.obra_id == null) return 'Sin proyecto/obra vinculado';
    const tipo = row.service_line === 'obra' ? 'Obra' : 'Proyecto';
    return [tipo, row.project_code ?? null, row.obra_titulo ?? null]
      .filter(Boolean)
      .join(' · ');
  }

  private destination(row: ApprovalRow): { link: string[]; query: Record<string, string> } {
    const entity = row.entidad.toLowerCase();
    const projectId = row.obra_id != null ? String(row.obra_id) : null;
    const esObra = row.service_line === 'obra' && projectId !== null;

    switch (entity) {
      case 'cliente':
        return { link: ['/clientes'], query: {} };
      case 'cotizacion':
        return { link: ['/cotizaciones'], query: {} };
      case 'contrato':
      case 'adenda':
        return { link: ['/contratos'], query: {} };
      case 'proyecto':
        return projectId
          ? { link: ['/proyectos', projectId], query: {} }
          : { link: ['/proyectos'], query: {} };
      case 'entregable':
        return projectId
          ? { link: ['/proyectos', projectId], query: { tab: 'entregables' } }
          : { link: ['/proyectos'], query: {} };
      case 'informe_avance':
      case 'avance':
        if (esObra) return { link: ['/obras', projectId!], query: { tab: OBRA_TABS[entity] ?? 'documentos' } };
        return projectId
          ? { link: ['/proyectos', projectId], query: { tab: PROJECT_TABS[entity] ?? 'documentos' } }
          : { link: ['/proyectos'], query: {} };
      case 'presupuesto':
      case 'cronograma':
      case 'cuaderno_obra':
      case 'valorizacion':
        if (esObra) return { link: ['/obras', projectId!], query: { tab: OBRA_TABS[entity] } };
        if (entity === 'valorizacion') return { link: ['/finanzas'], query: {} };
        return projectId
          ? { link: ['/proyectos', projectId], query: { tab: PROJECT_TABS[entity] ?? 'resumen' } }
          : { link: ['/proyectos'], query: {} };
      case 'parte_maquinaria':
        return row.equipo_id
          ? { link: ['/maquinaria', row.equipo_id], query: { tab: 'partes' } }
          : { link: ['/maquinaria'], query: {} };
      case 'requerimiento':
      case 'orden_compra':
        return {
          link: ['/logistica'],
          query: entity === 'requerimiento'
            ? { tab: 'requerimientos', ...(projectId ? { obra: projectId } : {}) }
            : { tab: 'compras' }
        };
      case 'tareo':
        return { link: ['/personal'], query: projectId ? { obra: projectId } : {} };
      case 'comprobante':
      case 'gasto_caja_chica':
        return { link: ['/finanzas'], query: {} };
      default:
        if (esObra) return { link: ['/obras', projectId!], query: { tab: 'requerimientos' } };
        return projectId
          ? { link: ['/proyectos', projectId], query: { tab: 'documentos' } }
          : { link: ['/por-aprobar'], query: {} };
    }
  }

  targetLink(row: ApprovalRow): string[] {
    return this.destination(row).link;
  }

  targetQuery(row: ApprovalRow): Record<string, string> {
    return this.destination(row).query;
  }

  stateTone(state: ApprovalState): ChipTone {
    switch (state) {
      case 'REVISION_TECNICA': return 'warn';
      case 'EN_REVISION': return 'warn';
      case 'OBSERVADO': return 'bad';
      case 'APROBADO': return 'teal';
      case 'PUBLICADO': return 'ok';
      case 'ANULADO': return 'neutral';
      default: return 'neutral';
    }
  }

  canApprove(row: ApprovalRow): boolean {
    return row.estado === 'EN_REVISION' && (row.puede_aprobar ?? this.auth.canApprove(row.entidad, row.solicitado_por));
  }

  canReviewTechnica(row: ApprovalRow): boolean {
    return row.estado === 'REVISION_TECNICA' && (row.puede_revisar_tecnica ?? false);
  }

  canPublish(row: ApprovalRow): boolean {
    return row.estado === 'APROBADO' && (row.puede_publicar ?? this.auth.canPublish(row.entidad));
  }

  canAnnul(row: ApprovalRow): boolean {
    return this.auth.roles().includes('GER') && row.estado !== 'ANULADO';
  }

  toggleSelection(row: ApprovalRow, checked: boolean): void {
    const next = new Set(this.selectedIds());
    if (checked) next.add(row.id);
    else next.delete(row.id);
    if (next.size > BULK_LIMIT) {
      this.snack.open(`El lote máximo es de ${BULK_LIMIT} documentos.`, 'Cerrar', { duration: 3500 });
      return;
    }
    this.selectedIds.set(next);
  }

  isSelected(row: ApprovalRow): boolean {
    return this.selectedIds().has(row.id);
  }

  toggleAll(checked: boolean): void {
    if (!checked) {
      this.selectedIds.set(new Set());
      return;
    }
    const visible = this.selectableVisible();
    if (visible.length > BULK_LIMIT) {
      this.snack.open(`Selecciona como máximo ${BULK_LIMIT} documentos.`, 'Cerrar', { duration: 3500 });
      this.selectedIds.set(new Set(visible.slice(0, BULK_LIMIT).map(row => row.id)));
      return;
    }
    this.selectedIds.set(new Set(visible.map(row => row.id)));
  }

  clearSelection(): void {
    this.selectedIds.set(new Set());
  }

  async reviewTechnica(row: ApprovalRow, aprobar: boolean): Promise<void> {
    let comentario: string | null = null;
    if (!aprobar) {
      const respuesta = window.prompt('Motivo de la observación técnica:', '')?.trim();
      if (!respuesta) return;
      comentario = respuesta;
    }

    this.busyId.set(row.id);
    try {
      await this.approvals.reviewTechnica(row, aprobar, comentario);
      this.snack.open(
        aprobar ? 'Visto bueno técnico registrado; pasó a revisión de Gerencia.' : 'Observación técnica registrada.',
        'Cerrar',
        { duration: 4000 }
      );
      await this.reload();
    } catch (e) {
      this.snack.open(errorText(e, 'No se pudo registrar la revisión técnica.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.busyId.set(null);
    }
  }

  async approve(row: ApprovalRow): Promise<void> {
    this.busyId.set(row.id);
    try {
      const state = await this.approvals.approve(row);
      this.snack.open(
        state === 'PUBLICADO'
          ? 'Documento aprobado y publicado automáticamente.'
          : this.connectivity.online()
            ? 'Documento aprobado.'
            : 'Aprobación guardada en este equipo. Se enviará al sincronizar.',
        'Cerrar',
        { duration: 4000 }
      );
      await this.reload();
    } catch (e) {
      this.snack.open(errorText(e, 'No se pudo aprobar el documento.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.busyId.set(null);
    }
  }

  async approveSelected(): Promise<void> {
    const selected = this.selectedRows().filter(row => row.estado === 'EN_REVISION' && this.canApprove(row));
    if (selected.length === 0) return;
    if (selected.length > BULK_LIMIT) {
      this.snack.open(`El lote máximo es de ${BULK_LIMIT} documentos.`, 'Cerrar', { duration: 3500 });
      return;
    }

    this.bulkBusy.set(true);
    try {
      const count = await this.approvals.approveMany(selected);
      this.snack.open(
        this.connectivity.online()
          ? `${count} documento(s) aprobado(s).`
          : `${count} aprobación(es) guardada(s) en este equipo.`,
        'Cerrar',
        { duration: 4000 }
      );
      this.selectedIds.set(new Set());
      await this.reload();
    } catch (e) {
      this.snack.open(errorText(e, 'No se pudo aprobar el lote.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.bulkBusy.set(false);
    }
  }

  async publish(row: ApprovalRow): Promise<void> {
    if (!this.connectivity.online()) {
      this.snack.open('Publicar exige conexión. Vuelve a intentarlo cuando tengas internet.', 'Cerrar', { duration: 4500 });
      return;
    }
    if (!window.confirm(`¿Publicar «${row.titulo ?? row.entidad_id}» para el cliente? El snapshot quedará congelado.`)) return;

    this.busyId.set(row.id);
    try {
      await this.approvals.publish(row);
      this.snack.open('Documento publicado en el portal del cliente.', 'Cerrar', { duration: 4000 });
      await this.reload();
    } catch (e) {
      this.snack.open(errorText(e, 'No se pudo publicar el documento.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.busyId.set(null);
    }
  }

  async annul(row: ApprovalRow): Promise<void> {
    const motivo = window.prompt(`Motivo para anular «${row.titulo ?? row.entidad_id}»:`);
    if (motivo == null) return;
    if (motivo.trim().length < 5) {
      this.snack.open('El motivo debe tener al menos 5 caracteres.', 'Cerrar', { duration: 3500 });
      return;
    }

    this.busyId.set(row.id);
    try {
      await this.approvals.annul(row, motivo.trim());
      this.snack.open('Documento anulado.', 'Cerrar', { duration: 3500 });
      await this.reload();
    } catch (e) {
      this.snack.open(errorText(e, 'No se pudo anular el documento.'), 'Cerrar', { duration: 5000 });
    } finally {
      this.busyId.set(null);
    }
  }

  openObservation(row: ApprovalRow): void {
    this.observationTarget.set(row);
    this.observationComment = '';
    this.observationDrafts = [{ seccion_o_campo: '', texto: '' }];
    this.observationError.set(null);
  }

  closeObservation(): void {
    this.observationTarget.set(null);
    this.observationError.set(null);
  }

  addObservationDraft(): void {
    this.observationDrafts = [...this.observationDrafts, { seccion_o_campo: '', texto: '' }];
  }

  removeObservationDraft(index: number): void {
    this.observationDrafts = this.observationDrafts.filter((_, i) => i !== index);
    if (this.observationDrafts.length === 0) {
      this.observationDrafts = [{ seccion_o_campo: '', texto: '' }];
    }
  }

  async submitObservation(): Promise<void> {
    const row = this.observationTarget();
    if (!row) return;

    const comment = this.observationComment.trim();
    if (comment.length < 5) {
      this.observationError.set('Escribe el comentario general (mínimo 5 caracteres).');
      return;
    }

    const observations: ApprovalObservation[] = this.observationDrafts
      .filter(item => item.texto.trim().length > 0)
      .map(item => ({
        seccion_o_campo: item.seccion_o_campo.trim() || null,
        texto: item.texto.trim()
      }));

    this.observationBusy.set(true);
    this.observationError.set(null);
    try {
      await this.approvals.observe(row, comment, observations);
      this.snack.open(
        this.connectivity.online()
          ? 'Observaciones registradas. El autor puede corregirlas.'
          : 'Observación guardada en este equipo. Se enviará al sincronizar.',
        'Cerrar',
        { duration: 4000 }
      );
      this.closeObservation();
      await this.reload();
    } catch (e) {
      this.observationError.set(errorText(e, 'No se pudieron registrar las observaciones.'));
    } finally {
      this.observationBusy.set(false);
    }
  }

  private pruneSelection(): void {
    const visible = new Set(this.selectableVisible().map(row => row.id));
    const next = new Set([...this.selectedIds()].filter(id => visible.has(id)));
    this.selectedIds.set(next);
  }
}
