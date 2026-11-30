import { Injectable, inject } from '@angular/core';
import { SupabaseService } from './supabase.service';
import { AuthService } from './auth.service';
import { OfflineCacheService } from './offline-cache.service';
import { OfflineQueueService } from './offline-queue.service';
import { ConnectivityService } from './connectivity.service';
import { newId } from '../ui/id';
import { diasParaVencer, nivelAlertaGarantia } from '@aicbim/modules/finanzas/domain/garantia';
import {
  ActaObra,
  CartaFianza,
  CartaFianzaDraft,
  CartaFianzaHistorial,
  CierreProyecto,
  LicenciaObra,
  LicenciaObraDraft,
  LiquidacionObra,
  LiquidacionObraDraft,
  ObraRefComplemento,
  ObservacionRecepcion,
  ProveedorRefComplemento,
  Subcontrato,
  SubcontratoDraft,
  SubcontratoPartida,
  SubcontratoPartidaDraft,
  SubcontratoValorizacion,
  SubcontratoValorizacionDraft,
  SubcontratoValorizacionPartida
} from '../models/complementos.model';

function numberOrZero(value: unknown): number {
  const parsed = Number(value);
  return Number.isFinite(parsed) ? parsed : 0;
}

function numberOrNull(value: unknown): number | null {
  if (value === null || value === undefined || value === '') return null;
  const parsed = Number(value);
  return Number.isFinite(parsed) ? parsed : null;
}

function today(): string {
  const date = new Date();
  const offset = date.getTimezoneOffset();
  return new Date(date.getTime() - offset * 60_000).toISOString().slice(0, 10);
}

@Injectable({ providedIn: 'root' })
export class ComplementosService {
  private readonly supabase = inject(SupabaseService);
  private readonly auth = inject(AuthService);
  private readonly cache = inject(OfflineCacheService);
  private readonly queue = inject(OfflineQueueService);
  private readonly connectivity = inject(ConnectivityService);

  // ---------------------------------------------------------------------------
  // Catálogos compartidos
  // ---------------------------------------------------------------------------

  async listObras(): Promise<ObraRefComplemento[]> {
    return this.cache.readThrough(
      'complementos:obras',
      async () => {
        const { data, error } = await this.supabase.client
          .from('projects')
          .select('id, title, project_code, client_id')
          .is('deleted_at', null)
          .order('title', { ascending: true });
        if (error) throw error;
        return (data ?? []) as unknown as ObraRefComplemento[];
      },
      'Sin conexión y sin obras guardadas.'
    );
  }

  async listProveedores(): Promise<ProveedorRefComplemento[]> {
    return this.cache.readThrough(
      'complementos:proveedores',
      async () => {
        const { data, error } = await this.supabase.client
          .from('proveedores')
          .select('id, razon_social, ruc')
          .eq('activo', true)
          .is('deleted_at', null)
          .order('razon_social', { ascending: true });
        if (error) throw error;
        return (data ?? []) as unknown as ProveedorRefComplemento[];
      },
      'Sin conexión y sin proveedores guardados.'
    );
  }

  async listContratos(): Promise<{ id: string; contract_number: string | null }[]> {
    const { data, error } = await this.supabase.client
      .from('contracts')
      .select('id, contract_number')
      .order('created_at', { ascending: false });
    if (error) throw error;
    return (data ?? []) as unknown as { id: string; contract_number: string | null }[];
  }

  // ---------------------------------------------------------------------------
  // Subcontratos
  // ---------------------------------------------------------------------------

  async listSubcontratos(obraId?: number | null): Promise<Subcontrato[]> {
    const key = `complementos:subcontratos:${obraId ?? 'todas'}`;
    return this.cache.readThrough(
      key,
      async () => {
        let query = this.supabase.client
          .from('subcontratos')
          .select('*, proveedor:proveedores(id, razon_social, ruc), obra:projects(id, title, project_code, client_id)')
          .is('deleted_at', null)
          .order('created_at', { ascending: false });
        if (obraId) query = query.eq('obra_id', obraId);
        const { data, error } = await query;
        if (error) throw error;
        return ((data ?? []) as unknown as Subcontrato[]).map(row => this.normalizeSubcontrato(row));
      },
      'Sin conexión y sin subcontratos guardados.'
    );
  }

  async getSubcontrato(id: string): Promise<Subcontrato> {
    const { data, error } = await this.supabase.client
      .from('subcontratos')
      .select(`
        *,
        proveedor:proveedores(id, razon_social, ruc),
        obra:projects(id, title, project_code, client_id),
        partidas:subcontrato_partidas(*),
        valorizaciones:subcontrato_valorizaciones(
          *,
          partidas:subcontrato_valorizacion_partidas(*)
        )
      `)
      .eq('id', id)
      .single();
    if (error) throw error;
    return this.normalizeSubcontrato(data as unknown as Subcontrato);
  }

  async createSubcontrato(draft: SubcontratoDraft): Promise<void> {
    const record = this.subcontratoRecord(newId(), draft);
    await this.insert('subcontratos', record, `Subcontrato ${draft.codigo}`, `complementos:subcontratos:${draft.obra_id}`);
    await this.cache.invalidatePrefix('complementos:subcontratos:');
  }

  async updateSubcontrato(id: string, draft: SubcontratoDraft): Promise<void> {
    const changes = this.subcontratoRecord(id, draft, false);
    await this.update('subcontratos', id, changes, `Subcontrato ${draft.codigo}`, `complementos:subcontratos:${draft.obra_id}`);
    await this.cache.invalidatePrefix('complementos:subcontratos:');
  }

  async deleteSubcontrato(row: Subcontrato): Promise<void> {
    await this.update(
      'subcontratos',
      row.id,
      { deleted_at: new Date().toISOString(), updated_by: this.auth.currentStaff()?.id ?? null },
      `Eliminar subcontrato ${row.codigo}`,
      `complementos:subcontratos:${row.obra_id}`
    );
    await this.cache.invalidatePrefix('complementos:subcontratos:');
  }

  async addPartida(subcontratoId: string, draft: SubcontratoPartidaDraft): Promise<void> {
    const record = {
      id: newId(),
      subcontrato_id: subcontratoId,
      partida_id: draft.partida_id || null,
      descripcion: draft.descripcion,
      unidad: draft.unidad || null,
      metrado: draft.metrado,
      precio_unitario: draft.precio_unitario,
      orden: draft.orden,
      created_by: this.auth.currentStaff()?.id ?? null
    };
    await this.insert('subcontrato_partidas', record, 'Partida de subcontrato', 'complementos:subcontrato');
    await this.cache.invalidatePrefix('complementos:subcontrato:');
  }

  async deletePartida(partida: SubcontratoPartida): Promise<void> {
    await this.update(
      'subcontrato_partidas',
      partida.id,
      { deleted_at: new Date().toISOString(), updated_by: this.auth.currentStaff()?.id ?? null },
      'Eliminar partida de subcontrato',
      'complementos:subcontrato'
    );
    await this.cache.invalidatePrefix('complementos:subcontrato:');
  }

  async createValorizacion(
    subcontrato: Subcontrato,
    draft: SubcontratoValorizacionDraft
  ): Promise<number> {
    if (!this.connectivity.online()) {
      throw new Error('Crear una valorización de subcontrato requiere conexión.');
    }
    const { data: last, error: lastError } = await this.supabase.client
      .from('subcontrato_valorizaciones')
      .select('numero')
      .eq('subcontrato_id', subcontrato.id)
      .order('numero', { ascending: false })
      .limit(1)
      .maybeSingle();
    if (lastError) throw lastError;

    const numero = Number((last as { numero?: number } | null)?.numero ?? 0) + 1;
    const { data, error } = await this.supabase.client
      .from('subcontrato_valorizaciones')
      .insert({
        subcontrato_id: subcontrato.id,
        numero,
        periodo_inicio: draft.periodo_inicio,
        periodo_fin: draft.periodo_fin,
        fecha: draft.fecha || today(),
        moneda: draft.moneda,
        igv_pct: draft.igv_pct,
        amortizacion_adelanto: draft.amortizacion_adelanto,
        observacion: draft.observacion || null,
        created_by: this.auth.currentStaff()?.id ?? null
      })
      .select('id')
      .single();
    if (error) throw error;
    await this.cache.invalidate([`complementos:subcontrato:${subcontrato.id}`]);
    return Number((data as { id: number }).id);
  }

  async saveValorizacionPartida(
    valorizacionId: number,
    draft: Omit<SubcontratoValorizacionPartida, 'id' | 'valorizacion_id'>
  ): Promise<void> {
    const record = {
      id: newId(),
      valorizacion_id: valorizacionId,
      subcontrato_partida_id: draft.subcontrato_partida_id,
      descripcion: draft.descripcion,
      unidad: draft.unidad,
      metrado_anterior: draft.metrado_anterior,
      metrado_periodo: draft.metrado_periodo,
      metrado_acumulado: draft.metrado_acumulado,
      precio_unitario: draft.precio_unitario,
      monto_periodo: draft.monto_periodo,
      orden: draft.orden,
      created_by: this.auth.currentStaff()?.id ?? null
    };
    await this.insert('subcontrato_valorizacion_partidas', record, 'Partida de valorización', 'complementos:subcontrato');
    await this.cache.invalidatePrefix('complementos:subcontrato:');
  }

  async recalcularValorizacion(id: number): Promise<void> {
    if (!this.connectivity.online()) {
      throw new Error('Recalcular la valorización requiere conexión.');
    }
    const { error } = await this.supabase.client.rpc('recalcular_valorizacion_subcontrato', { p_id: id });
    if (error) throw error;
  }

  async submitValorizacion(row: SubcontratoValorizacion, subcontrato: Subcontrato): Promise<void> {
    if (!this.connectivity.online()) {
      throw new Error('Enviar la valorización a aprobación requiere conexión.');
    }
    const { data: aprobacionId, error: createError } = await this.supabase.client.rpc('crear_aprobacion', {
      p_entidad: 'subcontrato_valorizacion',
      p_entidad_id: String(row.id),
      p_titulo: `Valorización ${row.numero} · ${subcontrato.codigo}`,
      p_obra_id: subcontrato.obra_id
    });
    if (createError) throw createError;

    const { error: sendError } = await this.supabase.client.rpc('enviar_aprobacion', { p_id: aprobacionId });
    if (sendError) throw sendError;

    const { error } = await this.supabase.client
      .from('subcontrato_valorizaciones')
      .update({ estado: 'EN_REVISION', aprobacion_id: aprobacionId, updated_by: this.auth.currentStaff()?.id ?? null })
      .eq('id', row.id);
    if (error) throw error;
    await this.cache.invalidate([`complementos:subcontrato:${subcontrato.id}`]);
  }

  async approveValorizacion(row: SubcontratoValorizacion, subcontrato: Subcontrato): Promise<void> {
    if (!this.connectivity.online()) {
      throw new Error('Aprobar la valorización requiere conexión.');
    }
    if (!row.aprobacion_id) throw new Error('La valorización no tiene aprobación asociada.');

    const { error: approveError } = await this.supabase.client.rpc('aprobar_aprobacion', {
      p_id: row.aprobacion_id,
      p_comentario: null,
      p_snapshot: null,
      p_archivos: [],
      p_cliente_id: null
    });
    if (approveError) throw approveError;

    const { error } = await this.supabase.client.rpc('aprobar_valorizacion_subcontrato', { p_id: row.id });
    if (error) throw error;
    await this.cache.invalidate([
      `complementos:subcontrato:${subcontrato.id}`,
      'finanzas:cxp',
      'finanzas:rentabilidad',
      'finanzas:dashboard'
    ]);
  }

  async observeValorizacion(row: SubcontratoValorizacion, subcontrato: Subcontrato, comentario: string): Promise<void> {
    if (!this.connectivity.online()) {
      throw new Error('Observar la valorización requiere conexión.');
    }
    if (!row.aprobacion_id) throw new Error('La valorización no tiene aprobación asociada.');
    const { error: observeError } = await this.supabase.client.rpc('observar_aprobacion', {
      p_id: row.aprobacion_id,
      p_comentario: comentario,
      p_observaciones: []
    });
    if (observeError) throw observeError;

    const { error } = await this.supabase.client
      .from('subcontrato_valorizaciones')
      .update({ estado: 'OBSERVADO', observacion: comentario, updated_by: this.auth.currentStaff()?.id ?? null })
      .eq('id', row.id);
    if (error) throw error;
    await this.cache.invalidate([`complementos:subcontrato:${subcontrato.id}`]);
  }

  // ---------------------------------------------------------------------------
  // Cartas fianza
  // ---------------------------------------------------------------------------

  async listGarantias(contratoId?: string | null): Promise<CartaFianza[]> {
    const key = `complementos:garantias:${contratoId ?? 'todas'}`;
    return this.cache.readThrough(
      key,
      async () => {
        let query = this.supabase.client
          .from('cartas_fianza')
          .select('*, obra:projects(id, title)')
          .is('deleted_at', null)
          .order('fecha_vencimiento', { ascending: true });
        if (contratoId) query = query.eq('contrato_id', contratoId);
        const { data, error } = await query;
        if (error) throw error;
        return ((data ?? []) as unknown as CartaFianza[]).map(row => this.normalizeGarantia(row));
      },
      'Sin conexión y sin cartas fianza guardadas.'
    );
  }

  async listGarantiasPorVencer(): Promise<CartaFianza[]> {
    return this.cache.readThrough(
      'complementos:garantias:alertas',
      async () => {
        const { data, error } = await this.supabase.client
          .from('vw_garantias_alertas')
          .select('*')
          .lte('dias_restantes', 30)
          .order('dias_restantes', { ascending: true });
        if (error) throw error;
        return ((data ?? []) as unknown as CartaFianza[]).map(row => this.normalizeGarantia(row));
      },
      'Sin conexión y sin alertas de garantías guardadas.'
    );
  }

  async createGarantia(draft: CartaFianzaDraft): Promise<void> {
    const record = this.garantiaRecord(newId(), draft);
    await this.insert('cartas_fianza', record, `Carta fianza ${draft.numero}`, 'complementos:garantias:todas');
    await this.cache.invalidatePrefix('complementos:garantias:');
    await this.cache.invalidate(['finanzas:dashboard']);
  }

  async updateGarantia(id: string, draft: CartaFianzaDraft): Promise<void> {
    const changes = this.garantiaRecord(id, draft, false);
    await this.update('cartas_fianza', id, changes, `Carta fianza ${draft.numero}`, 'complementos:garantias:todas');
    await this.cache.invalidatePrefix('complementos:garantias:');
    await this.cache.invalidate(['finanzas:dashboard']);
  }

  async deleteGarantia(row: CartaFianza): Promise<void> {
    await this.update(
      'cartas_fianza',
      row.id,
      { deleted_at: new Date().toISOString(), updated_by: this.auth.currentStaff()?.id ?? null },
      `Eliminar carta fianza ${row.numero}`,
      'complementos:garantias:todas'
    );
    await this.cache.invalidatePrefix('complementos:garantias:');
    await this.cache.invalidate(['finanzas:dashboard']);
  }

  async listHistorialGarantia(cartaId: string): Promise<CartaFianzaHistorial[]> {
    const { data, error } = await this.supabase.client
      .from('carta_fianza_historial')
      .select('*')
      .eq('carta_fianza_id', cartaId)
      .order('fecha', { ascending: false });
    if (error) throw error;
    return (data ?? []) as unknown as CartaFianzaHistorial[];
  }

  // ---------------------------------------------------------------------------
  // Licencias de obra
  // ---------------------------------------------------------------------------

  async listLicencias(obraId: number): Promise<LicenciaObra[]> {
    return this.cache.readThrough(
      `complementos:licencias:${obraId}`,
      async () => {
        const { data, error } = await this.supabase.client
          .from('licencias_obra')
          .select('*')
          .eq('obra_id', obraId)
          .is('deleted_at', null)
          .order('fecha_vencimiento', { ascending: true, nullsFirst: false });
        if (error) throw error;
        return ((data ?? []) as unknown as LicenciaObra[]).map(row => this.normalizeLicencia(row));
      },
      'Sin conexión y sin licencias guardadas.'
    );
  }

  async createLicencia(draft: LicenciaObraDraft): Promise<void> {
    const record = {
      id: newId(),
      ...draft,
      updated_by: this.auth.currentStaff()?.id ?? null
    };
    await this.insert('licencias_obra', record, `Licencia ${draft.tipo}`, `complementos:licencias:${draft.obra_id}`);
  }

  async updateLicencia(id: string, draft: LicenciaObraDraft): Promise<void> {
    const changes = { ...draft, updated_by: this.auth.currentStaff()?.id ?? null };
    await this.update('licencias_obra', id, changes, `Licencia ${draft.tipo}`, `complementos:licencias:${draft.obra_id}`);
  }

  async deleteLicencia(row: LicenciaObra): Promise<void> {
    await this.update(
      'licencias_obra',
      row.id,
      { deleted_at: new Date().toISOString(), updated_by: this.auth.currentStaff()?.id ?? null },
      `Eliminar licencia ${row.tipo}`,
      `complementos:licencias:${row.obra_id}`
    );
  }

  // ---------------------------------------------------------------------------
  // Actas, observaciones y liquidación
  // ---------------------------------------------------------------------------

  async listActas(obraId: number): Promise<ActaObra[]> {
    return this.cache.readThrough(
      `complementos:actas:${obraId}`,
      async () => {
        const { data, error } = await this.supabase.client
          .from('actas_obra')
          .select('*, observaciones:observaciones_recepcion(*)')
          .eq('obra_id', obraId)
          .is('deleted_at', null)
          .order('fecha', { ascending: false });
        if (error) throw error;
        return (data ?? []) as unknown as ActaObra[];
      },
      'Sin conexión y sin actas guardadas.'
    );
  }

  async createActa(obraId: number, draft: Pick<ActaObra, 'tipo' | 'fecha' | 'descripcion' | 'storage_path'>): Promise<void> {
    const record = {
      id: newId(),
      obra_id: obraId,
      tipo: draft.tipo,
      fecha: draft.fecha,
      descripcion: draft.descripcion,
      storage_path: draft.storage_path,
      estado: 'BORRADOR',
      created_by: this.auth.currentStaff()?.id ?? null
    };
    await this.insert('actas_obra', record, `Acta ${draft.tipo}`, `complementos:actas:${obraId}`);
  }

  async updateActa(id: string, obraId: number, changes: Partial<ActaObra>): Promise<void> {
    await this.update('actas_obra', id, changes, 'Acta de obra', `complementos:actas:${obraId}`);
  }

  async deleteActa(row: ActaObra): Promise<void> {
    await this.update(
      'actas_obra',
      row.id,
      { deleted_at: new Date().toISOString(), updated_by: this.auth.currentStaff()?.id ?? null },
      'Eliminar acta de obra',
      `complementos:actas:${row.obra_id}`
    );
  }

  async createObservacion(actaId: string, draft: Pick<ObservacionRecepcion, 'descripcion' | 'ubicacion' | 'responsable_id' | 'fecha_compromiso'>): Promise<void> {
    const record = {
      id: newId(),
      acta_id: actaId,
      descripcion: draft.descripcion,
      ubicacion: draft.ubicacion,
      responsable_id: draft.responsable_id,
      fecha_compromiso: draft.fecha_compromiso,
      levantada: false,
      created_by: this.auth.currentStaff()?.id ?? null
    };
    await this.insert('observaciones_recepcion', record, 'Observación de recepción', 'complementos:actas');
  }

  async toggleObservacion(row: ObservacionRecepcion): Promise<void> {
    await this.update(
      'observaciones_recepcion',
      row.id,
      {
        levantada: !row.levantada,
        levantada_en: !row.levantada ? new Date().toISOString() : null,
        updated_by: this.auth.currentStaff()?.id ?? null
      },
      'Observación de recepción',
      'complementos:actas'
    );
  }

  async getLiquidacion(obraId: number): Promise<LiquidacionObra | null> {
    const { data, error } = await this.supabase.client
      .from('liquidaciones_obra')
      .select('*')
      .eq('obra_id', obraId)
      .is('deleted_at', null)
      .maybeSingle();
    if (error) throw error;
    return data ? this.normalizeLiquidacion(data as unknown as LiquidacionObra) : null;
  }

  async saveLiquidacion(draft: LiquidacionObraDraft, existingId?: string | null): Promise<string> {
    const record = {
      ...draft,
      snapshot_json: {},
      updated_by: this.auth.currentStaff()?.id ?? null
    };
    const id = existingId ?? newId();
    if (this.connectivity.online()) {
      const { error } = await this.supabase.client
        .from('liquidaciones_obra')
        .upsert({ id, ...record }, { onConflict: 'obra_id' });
      if (!error) {
        await this.cache.invalidate([`complementos:liquidacion:${draft.obra_id}`]);
        return id;
      }
    }
    await this.queue.enqueue({
      label: 'Liquidación de obra',
      table: 'liquidaciones_obra',
      action: existingId ? 'update' : 'insert',
      payload: { id, ...record },
      filters: existingId ? [{ column: 'id', value: existingId }] : undefined,
      invalidate: [`complementos:liquidacion:${draft.obra_id}`]
    });
    return id;
  }

  async submitLiquidacion(row: LiquidacionObra): Promise<void> {
    if (!this.connectivity.online()) {
      throw new Error('Enviar la liquidación a aprobación requiere conexión.');
    }
    const { data: aprobacionId, error: createError } = await this.supabase.client.rpc('crear_aprobacion', {
      p_entidad: 'liquidacion_obra',
      p_entidad_id: row.id,
      p_titulo: 'Liquidación final de obra',
      p_obra_id: row.obra_id
    });
    if (createError) throw createError;
    const { error: sendError } = await this.supabase.client.rpc('enviar_aprobacion', { p_id: aprobacionId });
    if (sendError) throw sendError;
    const { error } = await this.supabase.client
      .from('liquidaciones_obra')
      .update({ estado: 'EN_REVISION', aprobacion_id: aprobacionId })
      .eq('id', row.id);
    if (error) throw error;
    await this.cache.invalidate([`complementos:liquidacion:${row.obra_id}`]);
  }

  async cerrarObra(obraId: number, liquidacionId: string): Promise<void> {
    if (!this.connectivity.online()) {
      throw new Error('Cerrar la obra requiere conexión.');
    }
    const { error } = await this.supabase.client.rpc('cerrar_obra', {
      p_obra_id: obraId,
      p_liquidacion_id: liquidacionId
    });
    if (error) throw error;
    await this.cache.invalidate([
      'obras:list',
      `obras:${obraId}:resumen`,
      'projects:list',
      'maquinaria:list',
      'finanzas:dashboard',
      `complementos:liquidacion:${obraId}`
    ]);
  }

  async cerrarProyecto(projectId: number): Promise<void> {
    if (!this.connectivity.online()) {
      throw new Error('Cerrar el proyecto requiere conexión.');
    }
    const { error } = await this.supabase.client.rpc('cerrar_proyecto', { p_project_id: projectId });
    if (error) throw error;
    await this.cache.invalidate(['projects:list', 'projects:refs', `projects:${projectId}`]);
  }

  async listCierres(projectId: number): Promise<CierreProyecto[]> {
    const { data, error } = await this.supabase.client
      .from('cierres_proyecto')
      .select('*')
      .eq('project_id', projectId)
      .order('cerrado_en', { ascending: false });
    if (error) throw error;
    return (data ?? []) as unknown as CierreProyecto[];
  }

  // ---------------------------------------------------------------------------
  // Helpers de escritura
  // ---------------------------------------------------------------------------

  private async insert(table: string, record: Record<string, unknown>, label: string, invalidate: string): Promise<void> {
    if (this.connectivity.online()) {
      const { error } = await this.supabase.client.from(table).insert(record);
      if (!error) {
        await this.cache.invalidate([invalidate]);
        return;
      }
    }
    await this.queue.enqueue({ label, table, action: 'insert', payload: record, invalidate: [invalidate] });
  }

  private async update(
    table: string,
    id: string,
    changes: Record<string, unknown>,
    label: string,
    invalidate: string
  ): Promise<void> {
    if (this.connectivity.online()) {
      const { error } = await this.supabase.client.from(table).update(changes).eq('id', id);
      if (!error) {
        await this.cache.invalidate([invalidate]);
        return;
      }
    }
    await this.queue.enqueue({
      label,
      table,
      action: 'update',
      payload: changes,
      filters: [{ column: 'id', value: id }],
      invalidate: [invalidate]
    });
  }

  private subcontratoRecord(id: string, draft: SubcontratoDraft, includeId = true): Record<string, unknown> {
    return {
      ...(includeId ? { id } : {}),
      codigo: draft.codigo.trim().toUpperCase(),
      proveedor_id: draft.proveedor_id,
      obra_id: draft.obra_id,
      descripcion: draft.descripcion.trim(),
      monto_contrato: draft.monto_contrato,
      moneda: draft.moneda,
      plazo_dias: draft.plazo_dias,
      fecha_inicio: draft.fecha_inicio,
      fecha_fin: draft.fecha_fin,
      adelanto_monto: draft.adelanto_monto,
      retencion_pct: draft.retencion_pct,
      observacion: draft.observacion,
      updated_by: this.auth.currentStaff()?.id ?? null
    };
  }

  private garantiaRecord(id: string, draft: CartaFianzaDraft, includeId = true): Record<string, unknown> {
    return {
      ...(includeId ? { id } : {}),
      tipo: draft.tipo,
      banco_o_aseguradora: draft.banco_o_aseguradora.trim(),
      numero: draft.numero.trim(),
      monto: draft.monto,
      moneda: draft.moneda,
      fecha_emision: draft.fecha_emision,
      fecha_vencimiento: draft.fecha_vencimiento,
      contrato_id: draft.contrato_id,
      obra_id: draft.obra_id,
      estado: draft.estado,
      storage_path: draft.storage_path,
      observacion: draft.observacion,
      updated_by: this.auth.currentStaff()?.id ?? null
    };
  }

  private normalizeSubcontrato(row: Subcontrato): Subcontrato {
    return {
      ...row,
      monto_contrato: numberOrZero(row.monto_contrato),
      plazo_dias: numberOrNull(row.plazo_dias),
      adelanto_monto: numberOrZero(row.adelanto_monto),
      retencion_pct: numberOrZero(row.retencion_pct),
      partidas: (row.partidas ?? []).map(partida => ({
        ...partida,
        metrado: numberOrZero(partida.metrado),
        precio_unitario: numberOrZero(partida.precio_unitario),
        monto: numberOrZero(partida.monto)
      })),
      valorizaciones: (row.valorizaciones ?? []).map(val => ({
        ...val,
        subtotal: numberOrZero(val.subtotal),
        igv_pct: numberOrZero(val.igv_pct),
        igv: numberOrZero(val.igv),
        total: numberOrZero(val.total),
        retencion: numberOrZero(val.retencion),
        amortizacion_adelanto: numberOrZero(val.amortizacion_adelanto),
        neto_pagar: numberOrZero(val.neto_pagar),
        partidas: (val.partidas ?? []).map(partida => ({
          ...partida,
          metrado_anterior: numberOrZero(partida.metrado_anterior),
          metrado_periodo: numberOrZero(partida.metrado_periodo),
          metrado_acumulado: numberOrZero(partida.metrado_acumulado),
          precio_unitario: numberOrZero(partida.precio_unitario),
          monto_periodo: numberOrZero(partida.monto_periodo)
        }))
      }))
    };
  }

  private normalizeGarantia(row: CartaFianza): CartaFianza {
    const dias = row.dias_restantes ?? diasParaVencer(row.fecha_vencimiento);
    return {
      ...row,
      monto: numberOrZero(row.monto),
      dias_restantes: dias,
      nivel_alerta: row.nivel_alerta ?? nivelAlertaGarantia(dias)
    };
  }

  private normalizeLicencia(row: LicenciaObra): LicenciaObra {
    if (!row.fecha_vencimiento) return { ...row };
    const dias = row.dias_restantes ?? diasParaVencer(row.fecha_vencimiento);
    return {
      ...row,
      dias_restantes: dias,
      nivel_alerta: row.nivel_alerta ?? nivelAlertaGarantia(dias)
    };
  }

  private normalizeLiquidacion(row: LiquidacionObra): LiquidacionObra {
    return {
      ...row,
      monto_contrato: numberOrZero(row.monto_contrato),
      monto_final: numberOrZero(row.monto_final),
      total_valorizado: numberOrZero(row.total_valorizado),
      adelantos_amortizados: numberOrZero(row.adelantos_amortizados),
      penalidades: numberOrZero(row.penalidades),
      fondo_garantia: numberOrZero(row.fondo_garantia),
      saldo_final: numberOrZero(row.saldo_final)
    };
  }
}
