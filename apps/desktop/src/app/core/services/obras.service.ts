import { Injectable } from '@angular/core';
import { SupabaseService } from './supabase.service';
import { AuthService } from './auth.service';
import { OfflineCacheService } from './offline-cache.service';
import { OfflineQueueService, WriteFilter } from './offline-queue.service';
import { ConnectivityService, isOfflineLike } from './connectivity.service';
import { StaffProfile } from '../models/staff.model';
import { newId } from '../ui/id';
import {
  ApuPartida,
  ApuRecurso,
  CharlaSsoma,
  Cronograma,
  CronogramaActividad,
  CronogramaDraft,
  CuadernoAsiento,
  CuadernoDraft,
  DocumentoObra,
  DocumentoObraTipo,
  IncidenteSsoma,
  IncidenteSsomaGravedad,
  IncidenteSsomaTipo,
  Insumo,
  InspeccionSsoma,
  Maquinaria,
  NoConformidad,
  ObraDraft,
  ObraResumen,
  ParteDiario,
  ParteDraft,
  PartePartida,
  PartePartidaDraft,
  PartidaImportada,
  Presupuesto,
  PresupuestoPartida,
  PresupuestoTipo,
  ProtocoloCalidad,
  Requerimiento,
  RequerimientoDraft,
  Trabajador,
  Valorizacion,
  ValorizacionDraft
} from '../models/obras.model';

interface PresupuestoImportOptions {
  tipo: PresupuestoTipo;
  gg: number;
  utilidad: number;
  igv: number;
}

const PARTE_SELECT = `
  *,
  partidas:parte_partidas(*, partida:presupuesto_partidas(id, codigo, descripcion, unidad, precio_unitario)),
  personal:parte_personal(*),
  equipos:parte_equipos(*)
`;

const VALORIZACION_SELECT = `
  *,
  partidas:valorizacion_partidas(*, partida:presupuesto_partidas(id, codigo, descripcion, unidad))
`;

@Injectable({ providedIn: 'root' })
export class ObrasService {
  constructor(
    private supabase: SupabaseService,
    private auth: AuthService,
    private cache: OfflineCacheService,
    private queue: OfflineQueueService,
    private connectivity: ConnectivityService
  ) {}

  // ---------------------------------------------------------------------------
  // Obra
  // ---------------------------------------------------------------------------

  async listObras(): Promise<ObraResumen[]> {
    return this.cache.readThrough(
      'obras:list',
      async () => {
        const { data, error } = await this.supabase.client
          .from('vw_obras_resumen')
          .select('*')
          .order('title', { ascending: true });
        if (error) throw error;
        return ((data ?? []) as unknown as ObraResumen[]).map(row => this.normalizeObra(row));
      },
      'Sin conexión y sin obras guardadas todavía. Conéctate para hacer la primera carga.'
    );
  }

  async listStaff(): Promise<StaffProfile[]> {
    return this.rows<StaffProfile>(
      'obras:staff',
      'staff_profiles',
      'id, full_name, role, tarifa_hora',
      {},
      [['full_name', true]],
      'Sin conexión y sin personal guardado.'
    );
  }

  async getObra(id: number): Promise<ObraResumen> {
    return this.cache.readThrough(
      `obras:${id}:resumen`,
      async () => {
        const { data, error } = await this.supabase.client
          .from('vw_obras_resumen')
          .select('*')
          .eq('id', id)
          .maybeSingle();
        if (error) throw error;
        if (!data) throw new Error('Este documento no pertenece a una obra civil. Actualiza la base de datos o ábrelo desde el módulo correspondiente.');
        return this.normalizeObra(data as unknown as ObraResumen);
      },
      'Sin conexión y sin datos guardados de esta obra.'
    );
  }

  async updateObra(id: number, changes: Partial<ObraDraft>): Promise<void> {
    await this.queue.flush();
    const invalidate = ['obras:list', `obras:${id}:resumen`, 'projects:list', 'projects:refs'];

    if (this.connectivity.online()) {
      const { error } = await this.supabase.client.from('projects').update(changes).eq('id', id);
      if (!error) {
        await this.cache.invalidate(invalidate);
        return;
      }
      if (!isOfflineLike(error)) throw error;
      this.connectivity.markOffline();
    }

    await this.queue.enqueue({
      label: `Obra #${id}`,
      table: 'projects',
      action: 'update',
      payload: changes as Record<string, unknown>,
      filters: [{ column: 'id', value: id }],
      invalidate
    });
    await this.cache.patch<ObraResumen[]>('obras:list', current =>
      (current ?? []).map(row => (row.id === id ? { ...row, ...changes } : row))
    );
    await this.cache.patch<ObraResumen>(`obras:${id}:resumen`, current =>
      current ? { ...current, ...changes } : current
    );
  }

  async crearObraDesdeContrato(
    contractId: string,
    nombre: string | null,
    fechaInicio: string,
    plazoDias: number,
    montoContrato: number
  ): Promise<number> {
    if (!this.connectivity.online()) {
      throw new Error('Crear una obra desde el contrato requiere conexión.');
    }
    const { data, error } = await this.supabase.client.rpc('crear_obra_desde_contrato', {
      p_contract_id: contractId,
      p_nombre: nombre,
      p_fecha_inicio: fechaInicio,
      p_plazo_dias: plazoDias,
      p_monto_contrato: montoContrato
    });
    if (error) throw error;
    await this.cache.invalidate(['obras:list', 'projects:list', 'projects:refs', 'contracts:list']);
    return Number(data);
  }

  // ---------------------------------------------------------------------------
  // Presupuesto y APU
  // ---------------------------------------------------------------------------

  async listPresupuestos(obraId: number): Promise<Presupuesto[]> {
    return this.cache.readThrough(
      `obras:${obraId}:presupuestos`,
      async () => {
        const { data, error } = await this.supabase.client
          .from('presupuestos')
          .select('*')
          .eq('obra_id', obraId)
          .order('tipo')
          .order('revision', { ascending: false });
        if (error) throw error;
        return (data ?? []) as unknown as Presupuesto[];
      },
      'Sin conexión y sin presupuestos guardados de esta obra.'
    );
  }

  async listPartidas(presupuestoId: string): Promise<PresupuestoPartida[]> {
    return this.cache.readThrough(
      `presupuesto:${presupuestoId}:partidas`,
      async () => {
        const { data, error } = await this.supabase.client
          .from('presupuesto_partidas')
          .select('*')
          .eq('presupuesto_id', presupuestoId)
          .order('orden', { ascending: true });
        if (error) throw error;
        return (data ?? []) as unknown as PresupuestoPartida[];
      },
      'Sin conexión y sin partidas guardadas de este presupuesto.'
    );
  }

  async importPresupuesto(
    obraId: number,
    rows: PartidaImportada[],
    options: PresupuestoImportOptions
  ): Promise<string> {
    if (!this.connectivity.online()) {
      throw new Error('La importación de presupuestos requiere conexión.');
    }
    const { data, error } = await this.supabase.client.rpc('crear_presupuesto', {
      p_obra_id: obraId,
      p_tipo: options.tipo,
      p_partidas: rows,
      p_gg_pct: options.gg,
      p_utilidad_pct: options.utilidad,
      p_igv_pct: options.igv,
      p_origen: 'EXCEL'
    });
    if (error) throw error;
    await this.cache.invalidate([
      `obras:${obraId}:presupuestos`,
      `obras:${obraId}:resumen`,
      'obras:list'
    ]);
    return String(data);
  }

  async replacePartidas(presupuestoId: string, rows: PartidaImportada[]): Promise<void> {
    if (!this.connectivity.online()) {
      throw new Error('Reemplazar las partidas de un presupuesto requiere conexión.');
    }
    const { error } = await this.supabase.client.rpc('reemplazar_partidas_presupuesto', {
      p_presupuesto_id: presupuestoId,
      p_partidas: rows
    });
    if (error) throw error;
    await this.cache.invalidate([`presupuesto:${presupuestoId}:partidas`]);
  }

  async updatePresupuestoTotales(
    presupuestoId: string,
    obraId: number,
    gg: number,
    utilidad: number,
    igv: number
  ): Promise<void> {
    if (!this.connectivity.online()) {
      throw new Error('Actualizar los porcentajes del presupuesto requiere conexión.');
    }
    const { error } = await this.supabase.client.rpc('actualizar_totales_presupuesto', {
      p_presupuesto_id: presupuestoId,
      p_gg_pct: gg,
      p_utilidad_pct: utilidad,
      p_igv_pct: igv
    });
    if (error) throw error;
    await this.cache.invalidate([
      `obras:${obraId}:presupuestos`,
      `presupuesto:${presupuestoId}:partidas`,
      `obras:${obraId}:resumen`
    ]);
  }

  async enviarPresupuesto(presupuestoId: string, obraId: number): Promise<void> {
    if (!this.connectivity.online()) {
      throw new Error('Enviar un presupuesto a aprobación requiere conexión.');
    }
    const { error } = await this.supabase.client.rpc('enviar_presupuesto_aprobacion', {
      p_presupuesto_id: presupuestoId
    });
    if (error) throw error;
    await this.cache.invalidate([`obras:${obraId}:presupuestos`, `obras:${obraId}:resumen`, 'obras:list']);
  }

  async listInsumos(): Promise<Insumo[]> {
    return this.cache.readThrough(
      'obras:insumos',
      async () => {
        const { data, error } = await this.supabase.client
          .from('insumos')
          .select('*')
          .eq('activo', true)
          .order('nombre');
        if (error) throw error;
        return (data ?? []) as unknown as Insumo[];
      },
      'Sin conexión y sin insumos guardados.'
    );
  }

  async getApu(partidaId: string): Promise<{ cabecera: ApuPartida | null; recursos: ApuRecurso[] }> {
    return this.cache.readThrough(
      `partida:${partidaId}:apu`,
      async () => {
        const { data, error } = await this.supabase.client
          .from('apu_partidas')
          .select('*, recursos:apu_recursos(*)')
          .eq('partida_id', partidaId)
          .maybeSingle();
        if (error) throw error;
        if (!data) return { cabecera: null, recursos: [] };
        const row = data as unknown as ApuPartida & { recursos?: ApuRecurso[] };
        return { cabecera: row, recursos: row.recursos ?? [] };
      },
      'Sin conexión y sin APU guardado para esta partida.'
    );
  }

  // ---------------------------------------------------------------------------
  // Cronograma
  // ---------------------------------------------------------------------------

  async listCronogramas(obraId: number): Promise<Cronograma[]> {
    return this.rows<Cronograma>(
      `obras:${obraId}:cronogramas`,
      'cronogramas',
      '*',
      { obra_id: obraId },
      [['revision', false]],
      'Sin conexión y sin cronogramas guardados de esta obra.'
    );
  }

  async listActividades(cronogramaId: string): Promise<CronogramaActividad[]> {
    return this.rows<CronogramaActividad>(
      `cronograma:${cronogramaId}:actividades`,
      'cronograma_actividades',
      '*',
      { cronograma_id: cronogramaId },
      [['orden', true]],
      'Sin conexión y sin actividades guardadas de este cronograma.'
    );
  }

  async createCronograma(obraId: number, draft: CronogramaDraft, revision: number): Promise<Cronograma> {
    const record = {
      id: newId(),
      obra_id: obraId,
      revision,
      nombre: draft.nombre.trim() || 'Cronograma contractual',
      fecha_inicio: draft.fecha_inicio,
      fecha_fin: draft.fecha_fin,
      estado: 'BORRADOR',
      created_by: this.auth.currentStaff()?.id ?? null
    };
    await this.insertCached<Cronograma>(
      'cronogramas',
      record,
      record as unknown as Cronograma,
      `obras:${obraId}:cronogramas`,
      `Cronograma de obra #${obraId}`,
      [`obras:${obraId}:cronogramas`]
    );
    return record as unknown as Cronograma;
  }

  // ---------------------------------------------------------------------------
  // Cuaderno de obra
  // ---------------------------------------------------------------------------

  async listCuaderno(obraId: number): Promise<CuadernoAsiento[]> {
    return this.rows<CuadernoAsiento>(
      `obras:${obraId}:cuaderno`,
      'cuaderno_obra',
      '*',
      { obra_id: obraId },
      [['numero', false]],
      'Sin conexión y sin asientos guardados en el cuaderno.'
    );
  }

  async createAsiento(obraId: number, draft: CuadernoDraft, nextNumber: number): Promise<CuadernoAsiento> {
    const staff = this.auth.currentStaff();
    const payload = {
      id: newId(),
      obra_id: obraId,
      numero: 0,
      fecha: draft.fecha,
      tipo: draft.tipo,
      titulo: draft.titulo.trim() || null,
      descripcion: draft.descripcion.trim(),
      estado: 'BORRADOR',
      creado_por_nombre: staff?.full_name ?? null,
      created_by: staff?.id ?? null
    };
    const optimistic = { ...payload, numero: nextNumber } as unknown as CuadernoAsiento;
    await this.insertCached<CuadernoAsiento>(
      'cuaderno_obra',
      payload,
      optimistic,
      `obras:${obraId}:cuaderno`,
      `Cuaderno de obra #${obraId}`,
      [`obras:${obraId}:cuaderno`]
    );
    return optimistic;
  }

  async aprobarAsiento(id: string, obraId: number): Promise<void> {
    if (!this.connectivity.online()) {
      throw new Error('Aprobar un asiento requiere conexión.');
    }
    const { error } = await this.supabase.client.rpc('aprobar_asiento_cuaderno', { p_id: id });
    if (error) throw error;
    await this.cache.invalidate([`obras:${obraId}:cuaderno`, `obras:${obraId}:resumen`]);
  }

  // ---------------------------------------------------------------------------
  // Partes diarios
  // ---------------------------------------------------------------------------

  async listPartes(obraId: number): Promise<ParteDiario[]> {
    return this.rows<ParteDiario>(
      `obras:${obraId}:partes`,
      'partes_diarios',
      PARTE_SELECT,
      { obra_id: obraId },
      [['fecha', false]],
      'Sin conexión y sin partes diarios guardados de esta obra.'
    );
  }

  async createParte(obraId: number, draft: ParteDraft): Promise<ParteDiario> {
    const staff = this.auth.currentStaff();
    const record = {
      id: newId(),
      obra_id: obraId,
      fecha: draft.fecha,
      clima: draft.clima.trim() || null,
      observaciones: draft.observaciones.trim() || null,
      estado: 'BORRADOR',
      created_by: staff?.id ?? null
    };
    const optimistic: ParteDiario = {
      ...(record as unknown as ParteDiario),
      partidas: [],
      personal: [],
      equipos: []
    };
    await this.insertCached<ParteDiario>(
      'partes_diarios',
      record,
      optimistic,
      `obras:${obraId}:partes`,
      `Parte diario de obra #${obraId}`,
      [`obras:${obraId}:partes`]
    );
    return optimistic;
  }

  async addPartePartida(parte: ParteDiario, draft: PartePartidaDraft): Promise<void> {
    const record = {
      id: newId(),
      parte_id: parte.id,
      partida_id: draft.partida_id,
      metrado_ejecutado: draft.metrado_ejecutado,
      observacion: draft.observacion.trim() || null,
      centro_costo_id: parte.obra_id
    };
    const savedOnline = await this.insertCached<ParteDiario>(
      'parte_partidas',
      record,
      null,
      `obras:${parte.obra_id}:partes`,
      `Metrado del parte ${parte.fecha}`,
      [`obras:${parte.obra_id}:partes`]
    );

    if (!savedOnline) {
      const optimistic: PartePartida = {
        id: record.id,
        parte_id: parte.id,
        partida_id: draft.partida_id,
        metrado_ejecutado: draft.metrado_ejecutado,
        observacion: record.observacion,
        partida: null
      };
      await this.cache.patch<ParteDiario[]>(`obras:${parte.obra_id}:partes`, current =>
        (current ?? []).map(row =>
          row.id === parte.id ? { ...row, partidas: [...(row.partidas ?? []), optimistic] } : row
        )
      );
    }
  }

  async updateParteEstado(parte: ParteDiario, estado: ParteDiario['estado']): Promise<void> {
    await this.updateCached<ParteDiario>(
      'partes_diarios',
      { estado },
      [{ column: 'id', value: parte.id }],
      `obras:${parte.obra_id}:partes`,
      `Parte ${parte.fecha}`,
      [`obras:${parte.obra_id}:partes`]
    );
  }

  async listTrabajadores(): Promise<Trabajador[]> {
    return this.rows<Trabajador>('obras:trabajadores', 'trabajadores', '*', { activo: true }, [['nombre', true]], 'Sin trabajadores guardados.');
  }

  async listMaquinaria(): Promise<Maquinaria[]> {
    return this.rows<Maquinaria>('obras:maquinaria', 'maquinaria', '*', { activo: true }, [['nombre', true]], 'Sin maquinaria guardada.');
  }

  // ---------------------------------------------------------------------------
  // Valorizaciones
  // ---------------------------------------------------------------------------

  async listValorizaciones(obraId: number): Promise<Valorizacion[]> {
    return this.rows<Valorizacion>(
      `obras:${obraId}:valorizaciones`,
      'valorizaciones',
      VALORIZACION_SELECT,
      { obra_id: obraId },
      [['numero', false]],
      'Sin conexión y sin valorizaciones guardadas de esta obra.'
    );
  }

  async generarValorizacion(obraId: number, draft: ValorizacionDraft): Promise<number> {
    if (!this.connectivity.online()) {
      throw new Error('Generar una valorización requiere conexión.');
    }
    const { data, error } = await this.supabase.client.rpc('generar_valorizacion', {
      p_obra_id: obraId,
      p_periodo_inicio: draft.periodo_inicio,
      p_periodo_fin: draft.periodo_fin,
      p_adelanto_pct: draft.adelanto_pct,
      p_retencion_pct: draft.retencion_pct,
      p_igv_pct: draft.igv_pct
    });
    if (error) throw error;
    await this.cache.invalidate([
      `obras:${obraId}:valorizaciones`,
      `obras:${obraId}:resumen`,
      'obras:list'
    ]);
    return Number(data);
  }

  async enviarValorizacion(id: number, obraId: number): Promise<void> {
    if (!this.connectivity.online()) {
      throw new Error('Enviar la valorización a aprobación requiere conexión.');
    }
    const { error } = await this.supabase.client.rpc('enviar_valorizacion_aprobacion', { p_id: id });
    if (error) throw error;
    await this.cache.invalidate([`obras:${obraId}:valorizaciones`, `obras:${obraId}:resumen`]);
  }

  // ---------------------------------------------------------------------------
  // Calidad y SSOMA
  // ---------------------------------------------------------------------------

  async listProtocolos(obraId: number): Promise<ProtocoloCalidad[]> {
    return this.rows<ProtocoloCalidad>(
      `obras:${obraId}:protocolos`,
      'protocolos_calidad',
      '*, responsable:staff_profiles(id, full_name)',
      { obra_id: obraId },
      [['fecha', false]],
      'Sin protocolos de calidad guardados.'
    );
  }

  async listNoConformidades(obraId: number): Promise<NoConformidad[]> {
    return this.rows<NoConformidad>(
      `obras:${obraId}:no-conformidades`,
      'no_conformidades',
      '*',
      { obra_id: obraId },
      [['fecha', false]],
      'Sin no conformidades guardadas.'
    );
  }

  async createProtocolo(
    obraId: number,
    draft: Pick<ProtocoloCalidad, 'codigo' | 'nombre' | 'fecha' | 'estado' | 'observacion'>
  ): Promise<void> {
    const record = {
      id: newId(),
      obra_id: obraId,
      codigo: draft.codigo || null,
      nombre: draft.nombre,
      fecha: draft.fecha,
      estado: draft.estado,
      observacion: draft.observacion || null,
      created_by: this.auth.currentStaff()?.id ?? null
    };
    await this.insertCached(
      'protocolos_calidad',
      record,
      record,
      `obras:${obraId}:protocolos`,
      `Protocolo de calidad de obra #${obraId}`,
      [`obras:${obraId}:protocolos`, `obras:${obraId}:resumen`]
    );
  }

  async createNoConformidad(
    obraId: number,
    draft: Pick<NoConformidad, 'descripcion' | 'fecha' | 'estado' | 'accion_correctiva'>
  ): Promise<void> {
    const record = {
      id: newId(),
      obra_id: obraId,
      descripcion: draft.descripcion,
      fecha: draft.fecha,
      estado: draft.estado,
      accion_correctiva: draft.accion_correctiva || null,
      created_by: this.auth.currentStaff()?.id ?? null
    };
    await this.insertCached(
      'no_conformidades',
      record,
      record,
      `obras:${obraId}:no-conformidades`,
      `No conformidad de obra #${obraId}`,
      [`obras:${obraId}:no-conformidades`, `obras:${obraId}:resumen`]
    );
  }

  async listCharlas(obraId: number): Promise<CharlaSsoma[]> {
    return this.rows<CharlaSsoma>(
      `obras:${obraId}:charlas`,
      'charlas_ssoma',
      '*',
      { obra_id: obraId },
      [['fecha', false]],
      'Sin charlas de seguridad guardadas.'
    );
  }

  async listInspecciones(obraId: number): Promise<InspeccionSsoma[]> {
    return this.rows<InspeccionSsoma>(
      `obras:${obraId}:inspecciones`,
      'inspecciones_ssoma',
      '*',
      { obra_id: obraId },
      [['fecha', false]],
      'Sin inspecciones de seguridad guardadas.'
    );
  }

  async listIncidentes(obraId: number): Promise<IncidenteSsoma[]> {
    return this.rows<IncidenteSsoma>(
      `obras:${obraId}:incidentes`,
      'incidentes_ssoma',
      '*',
      { obra_id: obraId },
      [['fecha', false]],
      'Sin incidentes de seguridad guardados.'
    );
  }

  async createCharla(
    obraId: number,
    draft: Pick<CharlaSsoma, 'fecha' | 'tema' | 'expositor' | 'duracion_min' | 'observacion'>
  ): Promise<void> {
    const record = { id: newId(), obra_id: obraId, ...draft, created_by: this.auth.currentStaff()?.id ?? null };
    await this.insertCached('charlas_ssoma', record, record, `obras:${obraId}:charlas`, `Charla SSOMA #${obraId}`, [`obras:${obraId}:charlas`]);
  }

  async createInspeccion(
    obraId: number,
    draft: Pick<InspeccionSsoma, 'fecha' | 'tipo' | 'area' | 'hallazgos' | 'estado' | 'responsable'>
  ): Promise<void> {
    const record = { id: newId(), obra_id: obraId, ...draft, created_by: this.auth.currentStaff()?.id ?? null };
    await this.insertCached(
      'inspecciones_ssoma',
      record,
      record,
      `obras:${obraId}:inspecciones`,
      `Inspección SSOMA #${obraId}`,
      [`obras:${obraId}:inspecciones`, `obras:${obraId}:resumen`]
    );
  }

  async createIncidente(
    obraId: number,
    draft: Pick<IncidenteSsoma, 'fecha' | 'tipo' | 'descripcion' | 'gravedad' | 'estado' | 'accion_correctiva'>
  ): Promise<void> {
    const record = { id: newId(), obra_id: obraId, ...draft, created_by: this.auth.currentStaff()?.id ?? null };
    await this.insertCached('incidentes_ssoma', record, record, `obras:${obraId}:incidentes`, `Incidente SSOMA #${obraId}`, [`obras:${obraId}:incidentes`]);
  }

  // ---------------------------------------------------------------------------
  // Requerimientos y documentos
  // ---------------------------------------------------------------------------

  async listRequerimientos(obraId: number): Promise<Requerimiento[]> {
    return this.rows<Requerimiento>(
      `obras:${obraId}:requerimientos`,
      'requerimientos',
      '*',
      { obra_id: obraId },
      [['created_at', false]],
      'Sin conexión y sin requerimientos guardados de esta obra.'
    );
  }

  async createRequerimiento(obraId: number, draft: RequerimientoDraft, nextCode: string): Promise<void> {
    const record = {
      id: newId(),
      obra_id: obraId,
      codigo: null,
      descripcion: draft.descripcion.trim(),
      material: draft.material.trim() || null,
      unidad: draft.unidad.trim() || null,
      cantidad: draft.cantidad,
      fecha_requerida: draft.fecha_requerida || null,
      prioridad: draft.prioridad,
      estado: 'BORRADOR',
      solicitado_por: this.auth.currentStaff()?.id ?? null,
      created_by: this.auth.currentStaff()?.id ?? null
    };
    const optimistic = { ...record, codigo: nextCode } as unknown as Requerimiento;
    await this.insertCached<Requerimiento>(
      'requerimientos',
      record,
      optimistic,
      `obras:${obraId}:requerimientos`,
      `Requerimiento de obra #${obraId}`,
      [`obras:${obraId}:requerimientos`, `obras:${obraId}:resumen`, 'obras:list']
    );
  }

  async listDocumentos(obraId: number): Promise<DocumentoObra[]> {
    return this.rows<DocumentoObra>(
      `obras:${obraId}:documentos`,
      'documentos_obra',
      '*',
      { obra_id: obraId },
      [['created_at', false]],
      'Sin conexión y sin documentos guardados de esta obra.'
    );
  }

  async uploadDocumento(
    obraId: number,
    file: File,
    tipo: DocumentoObraTipo,
    nombre: string,
    descripcion: string
  ): Promise<void> {
    if (!this.connectivity.online()) {
      throw new Error('Subir documentos requiere conexión.');
    }
    const safeName = file.name.normalize('NFD').replace(/[\u0300-\u036f]/g, '').replace(/[^a-zA-Z0-9._-]/g, '_');
    const path = `${obraId}/documentos/${newId()}-${safeName}`;
    const upload = await this.supabase.client.storage
      .from('obras')
      .upload(path, file, { upsert: false, contentType: file.type || undefined });
    if (upload.error) throw upload.error;

    const { error } = await this.supabase.client.from('documentos_obra').insert({
      obra_id: obraId,
      nombre: nombre.trim() || file.name,
      tipo,
      storage_path: path,
      descripcion: descripcion.trim() || null,
      created_by: this.auth.currentStaff()?.id ?? null
    });
    if (error) {
      await this.supabase.client.storage.from('obras').remove([path]);
      throw error;
    }
    await this.cache.invalidate([`obras:${obraId}:documentos`]);
  }

  async signedUrl(path: string, expiresIn = 3600): Promise<string> {
    const { data, error } = await this.supabase.client.storage.from('obras').createSignedUrl(path, expiresIn);
    if (error) throw error;
    return data.signedUrl;
  }

  async deleteDocumento(documento: DocumentoObra): Promise<void> {
    if (!this.connectivity.online()) {
      throw new Error('Eliminar documentos requiere conexión.');
    }
    const removed = await this.supabase.client.storage.from('obras').remove([documento.storage_path]);
    if (removed.error) throw removed.error;
    const { error } = await this.supabase.client.from('documentos_obra').delete().eq('id', documento.id);
    if (error) throw error;
    await this.cache.invalidate([`obras:${documento.obra_id}:documentos`]);
  }

  // ---------------------------------------------------------------------------
  // Helpers de lectura y escritura
  // ---------------------------------------------------------------------------

  private async rows<T>(
    cacheKey: string,
    table: string,
    select: string,
    filters: Record<string, string | number | boolean>,
    order: [string, boolean][],
    emptyMessage: string
  ): Promise<T[]> {
    return this.cache.readThrough(
      cacheKey,
      async () => {
        let query = this.supabase.client.from(table).select(select);
        for (const [column, value] of Object.entries(filters)) query = query.eq(column, value);
        for (const [column, ascending] of order) query = query.order(column, { ascending });
        const { data, error } = await query;
        if (error) throw error;
        return (data ?? []) as unknown as T[];
      },
      emptyMessage
    );
  }

  private async insertCached<T extends { id: string | number }>(
    table: string,
    payload: Record<string, unknown>,
    optimistic: T | null,
    cacheKey: string,
    label: string,
    invalidate: string[]
  ): Promise<boolean> {
    await this.queue.flush();

    if (this.connectivity.online()) {
      const { error } = await this.supabase.client.from(table).insert(payload);
      if (!error) {
        await this.cache.invalidate(invalidate);
        return true;
      }
      if (!isOfflineLike(error)) throw error;
      this.connectivity.markOffline();
    }

    await this.queue.enqueue({ label, table, action: 'insert', payload, invalidate });
    if (optimistic) {
      await this.cache.patch<T[]>(cacheKey, current => [optimistic, ...(current ?? [])]);
    }
    return false;
  }

  private async updateCached<T extends { id: string | number }>(
    table: string,
    changes: Record<string, unknown>,
    filters: WriteFilter[],
    cacheKey: string,
    label: string,
    invalidate: string[],
    optimisticId?: string | number
  ): Promise<void> {
    await this.queue.flush();

    if (this.connectivity.online()) {
      const idFilter = filters.find(filter => filter.column === 'id');
      if (!idFilter) throw new Error('Actualización sin identificador.');
      const { error } = await this.supabase.client.from(table).update(changes).eq('id', idFilter.value);
      if (!error) {
        await this.cache.invalidate(invalidate);
        return;
      }
      if (!isOfflineLike(error)) throw error;
      this.connectivity.markOffline();
    }

    await this.queue.enqueue({ label, table, action: 'update', payload: changes, filters, invalidate });
    const target = optimisticId ?? filters.find(filter => filter.column === 'id')?.value;
    await this.cache.patch<T[]>(cacheKey, current =>
      (current ?? []).map(row => (String(row.id) === String(target) ? { ...row, ...changes } : row))
    );
  }

  private normalizeObra(row: ObraResumen): ObraResumen {
    return {
      ...row,
      id: Number(row.id),
      progress: Number(row.progress ?? 0),
      plazo_dias: row.plazo_dias === null || row.plazo_dias === undefined ? null : Number(row.plazo_dias),
      monto_contrato: row.monto_contrato === null || row.monto_contrato === undefined ? null : Number(row.monto_contrato),
      presupuesto_revision: row.presupuesto_revision === null || row.presupuesto_revision === undefined ? null : Number(row.presupuesto_revision),
      presupuesto_total: row.presupuesto_total === null || row.presupuesto_total === undefined ? null : Number(row.presupuesto_total),
      monto_valorizado: Number(row.monto_valorizado ?? 0),
      ultima_valorizacion: Number(row.ultima_valorizacion ?? 0),
      requerimientos_pendientes: Number(row.requerimientos_pendientes ?? 0),
      calidad_abiertos: Number(row.calidad_abiertos ?? 0),
      ssoma_abiertos: Number(row.ssoma_abiertos ?? 0)
    };
  }
}
