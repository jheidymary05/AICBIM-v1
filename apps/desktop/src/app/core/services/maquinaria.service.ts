import { Injectable, inject } from '@angular/core';
import { SupabaseService } from './supabase.service';
import { AuthService } from './auth.service';
import { OfflineCacheService } from './offline-cache.service';
import { OfflineQueueService, WriteFilter } from './offline-queue.service';
import { ConnectivityService, isOfflineLike } from './connectivity.service';
import { newId } from '../ui/id';
import {
  AlquilerFacturable,
  AsignacionDraft,
  AsignacionEquipo,
  CalendarioEquipo,
  ClienteRef,
  CombustibleDraft,
  CombustibleMovimiento,
  CombustibleRendimiento,
  CostoObra,
  DocumentoAlerta,
  DocumentoDraft,
  Equipo,
  EquipoDocumento,
  EquipoDraft,
  FacturaAlquiler,
  FlotaResumen,
  MantenimientoAlerta,
  ObraRef,
  Operador,
  OrdenDraft,
  OrdenManoObra,
  OrdenRepuesto,
  OrdenTrabajo,
  ParteMaquinaria,
  ParteMaquinariaDraft,
  PlanDraft,
  PlanMantenimiento,
  Proveedor,
  ValorizacionAlquiler
} from '../models/maquinaria.model';

const ASIGNACION_SELECT = `
  *,
  obra:projects(id, title, project_code),
  cliente:clients(id, full_name, company_name),
  proveedor:proveedores(id, razon_social),
  operador:trabajadores(id, nombre)
`;

const PARTE_SELECT = `
  *,
  obra:projects(id, title, project_code),
  cliente:clients(id, full_name, company_name),
  operador:trabajadores(id, nombre)
`;

const ORDEN_SELECT = `
  *,
  repuestos:orden_trabajo_repuestos(*),
  mano_obra:orden_trabajo_mano_obra(*)
`;

function numberOrNull(value: string | number | null | undefined): number | null {
  if (value === null || value === undefined || value === '') return null;
  const parsed = Number(value);
  return Number.isFinite(parsed) ? parsed : null;
}

@Injectable({ providedIn: 'root' })
export class MaquinariaService {
  private readonly supabase = inject(SupabaseService);
  private readonly auth = inject(AuthService);
  private readonly cache = inject(OfflineCacheService);
  private readonly queue = inject(OfflineQueueService);
  private readonly connectivity = inject(ConnectivityService);

  // ---------------------------------------------------------------------------
  // Flota y ficha
  // ---------------------------------------------------------------------------

  async listFlota(): Promise<FlotaResumen[]> {
    return this.cache.readThrough(
      'maquinaria:flota',
      async () => {
        const { data, error } = await this.supabase.client
          .from('vw_flota_resumen')
          .select('*')
          .order('nombre', { ascending: true });
        if (error) throw error;
        return ((data ?? []) as unknown as FlotaResumen[]).map(row => this.normalizeEquipo(row));
      },
      'Sin conexión y sin flota guardada todavía.'
    );
  }

  async getEquipo(id: string): Promise<Equipo> {
    return this.cache.readThrough(
      `maquinaria:${id}:equipo`,
      async () => {
        const { data, error } = await this.supabase.client
          .from('maquinaria')
          .select('*')
          .eq('id', id)
          .single();
        if (error) throw error;
        return this.normalizeEquipo(data as unknown as Equipo);
      },
      'Sin conexión y sin datos guardados de este equipo.'
    );
  }

  async createEquipo(draft: EquipoDraft): Promise<Equipo> {
    const record = {
      id: newId(),
      ...this.equipoPayload(draft),
      created_by: this.auth.currentStaff()?.id ?? null
    };
    const optimistic = this.normalizeEquipo({ ...record, foto_paths: [] } as unknown as Equipo);
    const synced = await this.insertCached<Equipo>(
      'maquinaria',
      record,
      optimistic,
      'maquinaria:flota',
      `Equipo ${draft.codigo}`,
      ['maquinaria:flota']
    );
    if (!synced) {
      await this.cache.patch<Equipo>(`maquinaria:${optimistic.id}:equipo`, () => optimistic);
    }
    return optimistic;
  }

  async updateEquipo(id: string, draft: EquipoDraft): Promise<void> {
    const payload = this.equipoPayload(draft) as Record<string, unknown>;
    await this.updateCached<Equipo>(
      'maquinaria',
      payload,
      [{ column: 'id', value: id }],
      'maquinaria:flota',
      `Equipo ${draft.codigo}`,
      ['maquinaria:flota']
    );
    await this.cache.patch<Equipo>(`maquinaria:${id}:equipo`, current =>
      current ? { ...current, ...payload } as Equipo : null
    );
  }

  async uploadArchivo(equipoId: string, carpeta: string, file: File): Promise<string> {
    this.connectivity.assertOnline('Subir archivos requiere conexión.');
    const safeName = file.name
      .normalize('NFD')
      .replace(/[\u0300-\u036f]/g, '')
      .replace(/[^a-zA-Z0-9._-]/g, '_');
    const path = `${equipoId}/${carpeta}/${newId()}-${safeName}`;
    const upload = await this.supabase.client.storage
      .from('maquinaria')
      .upload(path, file, { upsert: false, contentType: file.type || undefined });
    if (upload.error) throw upload.error;
    return path;
  }

  async signedUrl(path: string, expiresIn = 3600): Promise<string> {
    const { data, error } = await this.supabase.client.storage
      .from('maquinaria')
      .createSignedUrl(path, expiresIn);
    if (error) throw error;
    return data.signedUrl;
  }

  // ---------------------------------------------------------------------------
  // Documentos
  // ---------------------------------------------------------------------------

  async listDocumentos(equipoId: string): Promise<EquipoDocumento[]> {
    return this.rows<EquipoDocumento>(
      `maquinaria:${equipoId}:documentos`,
      'equipo_documentos',
      '*',
      { equipo_id: equipoId, deleted_at: null },
      [['fecha_vencimiento', true]],
      'Sin conexión y sin documentos guardados de este equipo.'
    );
  }

  async createDocumento(equipoId: string, draft: DocumentoDraft, storagePath: string | null): Promise<void> {
    if (draft.fecha_emision && draft.fecha_vencimiento && draft.fecha_vencimiento < draft.fecha_emision) {
      throw new Error('El vencimiento no puede ser anterior a la emisión.');
    }
    const record = {
      id: newId(),
      equipo_id: equipoId,
      tipo: draft.tipo,
      nombre: draft.nombre.trim(),
      numero_documento: draft.numero_documento.trim() || null,
      entidad_emisora: draft.entidad_emisora.trim() || null,
      fecha_emision: draft.fecha_emision || null,
      fecha_vencimiento: draft.fecha_vencimiento || null,
      storage_path: storagePath,
      obligatorio: draft.obligatorio,
      observacion: draft.observacion.trim() || null,
      created_by: this.auth.currentStaff()?.id ?? null
    };
    await this.insertCached<EquipoDocumento>(
      'equipo_documentos',
      record,
      record as unknown as EquipoDocumento,
      `maquinaria:${equipoId}:documentos`,
      `Documento ${draft.nombre}`,
      [`maquinaria:${equipoId}:documentos`, 'maquinaria:alertas:documentos', 'maquinaria:flota']
    );
  }

  async deleteDocumento(documento: EquipoDocumento): Promise<void> {
    const synced = await this.updateCached<EquipoDocumento>(
      'equipo_documentos',
      { deleted_at: new Date().toISOString() },
      [{ column: 'id', value: documento.id }],
      `maquinaria:${documento.equipo_id}:documentos`,
      `Documento ${documento.nombre}`,
      [`maquinaria:${documento.equipo_id}:documentos`, 'maquinaria:alertas:documentos', 'maquinaria:flota']
    );
    if (!synced) {
      await this.cache.patch<EquipoDocumento[]>(
        `maquinaria:${documento.equipo_id}:documentos`,
        current => (current ?? []).filter(row => row.id !== documento.id)
      );
    }
  }

  async listDocumentoAlertas(): Promise<DocumentoAlerta[]> {
    return this.cache.readThrough(
      'maquinaria:alertas:documentos',
      async () => {
        const { data, error } = await this.supabase.client
          .from('vw_documentos_equipo_alertas')
          .select('*')
          .order('dias_restantes', { ascending: true });
        if (error) throw error;
        return (data ?? []) as unknown as DocumentoAlerta[];
      },
      'Sin conexión y sin alertas documentales guardadas.'
    );
  }

  // ---------------------------------------------------------------------------
  // Asignaciones
  // ---------------------------------------------------------------------------

  async listAsignaciones(equipoId?: string): Promise<AsignacionEquipo[]> {
    return this.cache.readThrough(
      equipoId ? `maquinaria:${equipoId}:asignaciones` : 'maquinaria:asignaciones',
      async () => {
        let query = this.supabase.client
          .from('asignacion_equipo')
          .select(ASIGNACION_SELECT)
          .order('fecha_inicio', { ascending: false });
        if (equipoId) query = query.eq('equipo_id', equipoId);
        query = query.is('deleted_at', null);
        const { data, error } = await query;
        if (error) throw error;
        return (data ?? []) as unknown as AsignacionEquipo[];
      },
      'Sin conexión y sin asignaciones guardadas.'
    );
  }

  async createAsignacion(equipoId: string, draft: AsignacionDraft): Promise<void> {
    if (draft.fecha_fin_prevista < draft.fecha_inicio) {
      throw new Error('La fecha fin prevista no puede ser anterior al inicio.');
    }
    const obraId = draft.modalidad === 'ALQUILER_TERCERO' ? null : numberOrNull(draft.obra_id);
    const clienteId = draft.modalidad === 'ALQUILER_TERCERO' ? (draft.cliente_id || null) : null;
    const proveedorId = draft.modalidad === 'ALQUILER_RECIBIDO' ? (draft.proveedor_id || null) : null;
    if (draft.modalidad !== 'ALQUILER_TERCERO' && !obraId) {
      throw new Error('Selecciona la obra de la asignación.');
    }
    if (draft.modalidad === 'ALQUILER_TERCERO' && !clienteId) {
      throw new Error('Selecciona el cliente del alquiler.');
    }
    if (draft.modalidad === 'ALQUILER_RECIBIDO' && !proveedorId) {
      throw new Error('Selecciona el proveedor del alquiler recibido.');
    }
    if (draft.forzado_por_gerencia && !draft.motivo_forzado.trim()) {
      throw new Error('Indica el motivo de la autorización excepcional.');
    }
    const record = {
      id: newId(),
      equipo_id: equipoId,
      modalidad: draft.modalidad,
      obra_id: obraId,
      cliente_id: clienteId,
      proveedor_id: proveedorId,
      operador_id: draft.operador_id || null,
      fecha_inicio: draft.fecha_inicio,
      fecha_fin_prevista: draft.fecha_fin_prevista,
      tarifa_unidad: Number(draft.tarifa_unidad ?? 0),
      con_operador: draft.con_operador,
      con_combustible: draft.con_combustible,
      estado: 'ACTIVA',
      forzado_por_gerencia: draft.forzado_por_gerencia,
      motivo_forzado: draft.motivo_forzado.trim() || null,
      observacion: draft.observacion.trim() || null,
      created_by: this.auth.currentStaff()?.id ?? null
    };
    await this.insertCached<AsignacionEquipo>(
      'asignacion_equipo',
      record,
      record as unknown as AsignacionEquipo,
      `maquinaria:${equipoId}:asignaciones`,
      `Asignación de ${equipoId}`,
      [`maquinaria:${equipoId}:asignaciones`, 'maquinaria:asignaciones', 'maquinaria:calendario', 'maquinaria:flota']
    );
  }

  async closeAsignacion(asignacion: AsignacionEquipo): Promise<void> {
    await this.updateCached<AsignacionEquipo>(
      'asignacion_equipo',
      { estado: 'FINALIZADA', fecha_fin_real: new Date().toISOString().slice(0, 10) },
      [{ column: 'id', value: asignacion.id }],
      `maquinaria:${asignacion.equipo_id}:asignaciones`,
      `Cerrar asignación ${asignacion.id}`,
      [
        `maquinaria:${asignacion.equipo_id}:asignaciones`,
        'maquinaria:asignaciones',
        'maquinaria:calendario',
        'maquinaria:flota'
      ]
    );
  }

  async listCalendario(): Promise<CalendarioEquipo[]> {
    return this.cache.readThrough(
      'maquinaria:calendario',
      async () => {
        const { data, error } = await this.supabase.client
          .from('vw_flota_calendario')
          .select('*')
          .order('fecha_inicio', { ascending: true });
        if (error) throw error;
        return (data ?? []) as unknown as CalendarioEquipo[];
      },
      'Sin conexión y sin calendario guardado.'
    );
  }

  // ---------------------------------------------------------------------------
  // Partes diarios
  // ---------------------------------------------------------------------------

  async listPartes(equipoId?: string): Promise<ParteMaquinaria[]> {
    return this.cache.readThrough(
      equipoId ? `maquinaria:${equipoId}:partes` : 'maquinaria:partes',
      async () => {
        let query = this.supabase.client
          .from('partes_maquinaria')
          .select(PARTE_SELECT)
          .order('fecha', { ascending: false });
        if (equipoId) query = query.eq('equipo_id', equipoId);
        query = query.is('deleted_at', null);
        const { data, error } = await query;
        if (error) throw error;
        return (data ?? []) as unknown as ParteMaquinaria[];
      },
      'Sin conexión y sin partes de maquinaria guardados.'
    );
  }

  async createParte(
    equipo: Equipo,
    draft: ParteMaquinariaDraft,
    asignacion: AsignacionEquipo | null
  ): Promise<ParteMaquinaria> {
    const inicial = Number(draft.horometro_inicial ?? 0);
    const final = Number(draft.horometro_final ?? 0);
    const diferencia = final - inicial;
    const horas = equipo.tipo_medidor === 'KILOMETRAJE'
      ? Number(draft.horas_trabajadas || 0) || diferencia
      : diferencia;
    if (horas <= 0 || horas > 24) {
      throw new Error('Las horas trabajadas deben ser mayores a 0 y no superar 24.');
    }
    if (horas + Number(draft.horas_espera ?? 0) + Number(draft.horas_paradas_falla ?? 0) > 24) {
      throw new Error('La suma de horas trabajadas, espera y falla no puede superar 24.');
    }
    const esFacturable = asignacion?.modalidad === 'ALQUILER_TERCERO';
    const costoHora = asignacion?.modalidad === 'ALQUILER_RECIBIDO'
      ? Number(asignacion.tarifa_unidad || equipo.costo_hora)
      : Number(equipo.tarifa_interna_hora || equipo.costo_hora);
    const tarifaFacturable = esFacturable
      ? Number(asignacion?.tarifa_unidad || equipo.tarifa_comercial_hora)
      : 0;
    const record = {
      id: newId(),
      equipo_id: equipo.id,
      operador_id: draft.operador_id || null,
      obra_id: asignacion?.obra_id ?? numberOrNull(draft.obra_id),
      asignacion_id: asignacion?.id ?? null,
      partida_id: draft.partida_id || null,
      frente_trabajo: draft.frente_trabajo.trim() || null,
      fecha: draft.fecha,
      horometro_inicial: inicial,
      horometro_final: final,
      horas_trabajadas: horas,
      horas_espera: Number(draft.horas_espera ?? 0),
      horas_paradas_falla: Number(draft.horas_paradas_falla ?? 0),
      combustible_galones: Number(draft.combustible_galones ?? 0),
      actividades: draft.actividades.trim() || null,
      firma_operador_path: draft.firma_operador_path || null,
      firma_residente_path: draft.firma_residente_path || null,
      foto_horometro_path: draft.foto_horometro_path || null,
      estado: 'BORRADOR',
      modalidad: asignacion?.modalidad ?? 'INTERNA',
      cliente_id: asignacion?.cliente_id ?? null,
      proveedor_id: asignacion?.proveedor_id ?? null,
      tarifa_aplicada: Number(equipo.tarifa_interna_hora || 0),
      tarifa_facturable: tarifaFacturable,
      es_facturable: esFacturable,
      costo_hora: costoHora,
      created_by: this.auth.currentStaff()?.id ?? null
    };
    const optimistic: ParteMaquinaria = {
      ...(record as unknown as ParteMaquinaria),
      numero: null,
      aprobacion_id: null,
      aprobado_por: null,
      aprobado_en: null,
      alerta_horometro: false,
      alerta_detalle: null,
      costo_total: Math.round(horas * costoHora * 100) / 100,
      monto_facturable: esFacturable ? Math.round(horas * tarifaFacturable * 100) / 100 : 0,
      obra: asignacion?.obra ?? null,
      cliente: asignacion?.cliente ?? null,
      operador: asignacion?.operador ?? null
    };
    await this.insertCached<ParteMaquinaria>(
      'partes_maquinaria',
      record,
      optimistic,
      `maquinaria:${equipo.id}:partes`,
      `Parte de ${equipo.codigo_interno ?? equipo.codigo}`,
      [`maquinaria:${equipo.id}:partes`, 'maquinaria:partes', 'maquinaria:flota']
    );
    return optimistic;
  }

  async updateParte(
    equipoId: string,
    parteId: string,
    changes: Record<string, unknown>
  ): Promise<void> {
    await this.updateCached<ParteMaquinaria>(
      'partes_maquinaria',
      changes,
      [{ column: 'id', value: parteId }],
      `maquinaria:${equipoId}:partes`,
      `Parte ${parteId}`,
      [`maquinaria:${equipoId}:partes`, 'maquinaria:partes', 'maquinaria:flota']
    );
  }

  async enviarParte(equipoId: string, parteId: string): Promise<void> {
    this.connectivity.assertOnline('Enviar un parte a aprobación requiere conexión.');
    await this.queue.flush();
    const { error } = await this.supabase.client.rpc('enviar_parte_maquinaria_aprobacion', {
      p_id: parteId
    });
    if (error) throw error;
    await this.cache.invalidate([
      `maquinaria:${equipoId}:partes`,
      'maquinaria:partes',
      'maquinaria:flota',
      'maquinaria:alquiler:facturable'
    ]);
  }

  // ---------------------------------------------------------------------------
  // Combustible
  // ---------------------------------------------------------------------------

  async listCombustible(equipoId: string): Promise<CombustibleMovimiento[]> {
    return this.rows<CombustibleMovimiento>(
      `maquinaria:${equipoId}:combustible`,
      'combustible_movimientos',
      '*',
      { equipo_id: equipoId, deleted_at: null },
      [['fecha', false]],
      'Sin conexión y sin combustible guardado de este equipo.'
    );
  }

  async createCombustible(equipoId: string, draft: CombustibleDraft): Promise<void> {
    const record = {
      id: newId(),
      equipo_id: equipoId,
      obra_id: numberOrNull(draft.obra_id),
      proveedor_id: draft.proveedor_id || null,
      tipo: draft.tipo,
      fecha: draft.fecha,
      galones: Number(draft.galones ?? 0),
      precio_unitario: Number(draft.precio_unitario ?? 0),
      lectura_medidor: draft.lectura_medidor === null ? null : Number(draft.lectura_medidor),
      observacion: draft.observacion.trim() || null,
      created_by: this.auth.currentStaff()?.id ?? null
    };
    const optimistic = {
      ...record,
      monto: Math.round(record.galones * record.precio_unitario * 100) / 100
    } as unknown as CombustibleMovimiento;
    await this.insertCached<CombustibleMovimiento>(
      'combustible_movimientos',
      record,
      optimistic,
      `maquinaria:${equipoId}:combustible`,
      `Combustible ${equipoId}`,
      [`maquinaria:${equipoId}:combustible`, 'maquinaria:combustible', 'maquinaria:flota']
    );
  }

  async listCombustibleRendimiento(): Promise<CombustibleRendimiento[]> {
    return this.cache.readThrough(
      'maquinaria:combustible',
      async () => {
        const { data, error } = await this.supabase.client
          .from('vw_combustible_rendimiento')
          .select('*')
          .order('equipo', { ascending: true });
        if (error) throw error;
        return (data ?? []) as unknown as CombustibleRendimiento[];
      },
      'Sin conexión y sin rendimiento de combustible guardado.'
    );
  }

  // ---------------------------------------------------------------------------
  // Mantenimiento
  // ---------------------------------------------------------------------------

  async listPlanes(equipoId: string): Promise<PlanMantenimiento[]> {
    return this.rows<PlanMantenimiento>(
      `maquinaria:${equipoId}:planes`,
      'planes_mantenimiento',
      '*',
      { equipo_id: equipoId, deleted_at: null },
      [['nombre', true]],
      'Sin conexión y sin planes de mantenimiento guardados.'
    );
  }

  async savePlan(equipoId: string, draft: PlanDraft, planId?: string): Promise<void> {
    const record = {
      equipo_id: equipoId,
      nombre: draft.nombre.trim(),
      tipo_intervalo: draft.tipo_intervalo,
      intervalo_valor: Number(draft.intervalo_valor ?? 0),
      alerta_antes: Number(draft.alerta_antes ?? 20),
      observacion: draft.observacion.trim() || null
    };
    if (planId) {
      await this.updateCached<PlanMantenimiento>(
        'planes_mantenimiento',
        record,
        [{ column: 'id', value: planId }],
        `maquinaria:${equipoId}:planes`,
        `Plan ${draft.nombre}`,
        [`maquinaria:${equipoId}:planes`, 'maquinaria:alertas:mantenimiento', 'maquinaria:flota']
      );
      return;
    }
    const payload = { id: newId(), ...record, activo: true, created_by: this.auth.currentStaff()?.id ?? null };
    const optimistic = {
      ...payload,
      ultimo_servicio_lectura: null,
      ultimo_servicio_fecha: null,
      proximo_servicio_lectura: null,
      proximo_servicio_fecha: null
    } as unknown as PlanMantenimiento;
    await this.insertCached<PlanMantenimiento>(
      'planes_mantenimiento',
      payload,
      optimistic,
      `maquinaria:${equipoId}:planes`,
      `Plan ${draft.nombre}`,
      [`maquinaria:${equipoId}:planes`, 'maquinaria:alertas:mantenimiento', 'maquinaria:flota']
    );
  }

  async listMantenimientoAlertas(): Promise<MantenimientoAlerta[]> {
    return this.cache.readThrough(
      'maquinaria:alertas:mantenimiento',
      async () => {
        const { data, error } = await this.supabase.client
          .from('vw_mantenimiento_alertas')
          .select('*')
          .order('faltan', { ascending: true });
        if (error) throw error;
        return (data ?? []) as unknown as MantenimientoAlerta[];
      },
      'Sin conexión y sin alertas de mantenimiento guardadas.'
    );
  }

  async listOrdenes(equipoId: string): Promise<OrdenTrabajo[]> {
    return this.rows<OrdenTrabajo>(
      `maquinaria:${equipoId}:ordenes`,
      'ordenes_trabajo',
      ORDEN_SELECT,
      { equipo_id: equipoId, deleted_at: null },
      [['fecha_apertura', false]],
      'Sin conexión y sin órdenes de trabajo guardadas.'
    );
  }

  async createOrden(equipoId: string, draft: OrdenDraft): Promise<void> {
    const record = {
      id: newId(),
      equipo_id: equipoId,
      plan_id: draft.plan_id || null,
      obra_id: numberOrNull(draft.obra_id),
      proveedor_id: draft.proveedor_id || null,
      responsable_id: draft.responsable_id || null,
      tipo: draft.tipo,
      estado: 'ABIERTA',
      fecha_apertura: draft.fecha_apertura,
      descripcion: draft.descripcion.trim(),
      reporte_falla: draft.reporte_falla.trim() || null,
      observacion: draft.observacion.trim() || null,
      created_by: this.auth.currentStaff()?.id ?? null
    };
    const optimistic = {
      ...record,
      codigo: 'PENDIENTE',
      costo_repuestos: 0,
      costo_mano_obra: 0,
      costo_total: 0,
      dias_fuera_servicio: null,
      fecha_cierre: null
    } as unknown as OrdenTrabajo;
    await this.insertCached<OrdenTrabajo>(
      'ordenes_trabajo',
      record,
      optimistic,
      `maquinaria:${equipoId}:ordenes`,
      `Orden de trabajo ${equipoId}`,
      [`maquinaria:${equipoId}:ordenes`, 'maquinaria:flota', 'maquinaria:alertas:mantenimiento']
    );
  }

  async closeOrden(equipoId: string, ordenId: string): Promise<void> {
    await this.updateCached<OrdenTrabajo>(
      'ordenes_trabajo',
      { estado: 'CERRADA', fecha_cierre: new Date().toISOString().slice(0, 10) },
      [{ column: 'id', value: ordenId }],
      `maquinaria:${equipoId}:ordenes`,
      `Cerrar orden ${ordenId}`,
      [`maquinaria:${equipoId}:ordenes`, 'maquinaria:flota', 'maquinaria:alertas:mantenimiento', 'maquinaria:costos']
    );
  }

  async addRepuesto(
    equipoId: string,
    ordenId: string,
    descripcion: string,
    cantidad: number,
    precioUnitario: number
  ): Promise<void> {
    const record = {
      id: newId(),
      orden_id: ordenId,
      descripcion: descripcion.trim(),
      cantidad: Number(cantidad),
      precio_unitario: Number(precioUnitario),
      created_by: this.auth.currentStaff()?.id ?? null
    };
    await this.insertCached<OrdenRepuesto>(
      'orden_trabajo_repuestos',
      record,
      null,
      `maquinaria:${equipoId}:ordenes`,
      `Repuesto ${descripcion}`,
      [`maquinaria:${equipoId}:ordenes`]
    );
  }

  async addManoObra(
    equipoId: string,
    ordenId: string,
    descripcion: string,
    horas: number,
    costoHora: number,
    trabajadorId: string
  ): Promise<void> {
    const record = {
      id: newId(),
      orden_id: ordenId,
      trabajador_id: trabajadorId || null,
      descripcion: descripcion.trim(),
      horas: Number(horas),
      costo_hora: Number(costoHora),
      created_by: this.auth.currentStaff()?.id ?? null
    };
    await this.insertCached<OrdenManoObra>(
      'orden_trabajo_mano_obra',
      record,
      null,
      `maquinaria:${equipoId}:ordenes`,
      `Mano de obra ${descripcion}`,
      [`maquinaria:${equipoId}:ordenes`]
    );
  }

  async listCostos(equipoId: string): Promise<CostoObra[]> {
    return this.rows<CostoObra>(
      `maquinaria:${equipoId}:costos`,
      'costos_obra',
      '*',
      { equipo_id: equipoId, deleted_at: null },
      [['fecha', false]],
      'Sin conexión y sin costos guardados de este equipo.'
    );
  }

  // ---------------------------------------------------------------------------
  // Alquileres
  // ---------------------------------------------------------------------------

  async listAlquilerFacturable(): Promise<AlquilerFacturable[]> {
    return this.cache.readThrough(
      'maquinaria:alquiler:facturable',
      async () => {
        const { data, error } = await this.supabase.client
          .from('vw_alquiler_facturable')
          .select('*')
          .order('periodo', { ascending: false });
        if (error) throw error;
        return (data ?? []) as unknown as AlquilerFacturable[];
      },
      'Sin conexión y sin alquileres facturables guardados.'
    );
  }

  async listValorizacionesAlquiler(): Promise<ValorizacionAlquiler[]> {
    return this.cache.readThrough(
      'maquinaria:alquiler:valorizaciones',
      async () => {
        const { data, error } = await this.supabase.client
          .from('valorizaciones_alquiler')
          .select('*, cliente:clients(id, full_name, company_name)')
          .order('periodo_fin', { ascending: false });
        if (error) throw error;
        return (data ?? []) as unknown as ValorizacionAlquiler[];
      },
      'Sin conexión y sin valorizaciones de alquiler guardadas.'
    );
  }

  async listFacturasAlquiler(): Promise<FacturaAlquiler[]> {
    return this.cache.readThrough(
      'maquinaria:alquiler:facturas',
      async () => {
        const { data, error } = await this.supabase.client
          .from('facturas_alquiler')
          .select('*, cliente:clients(id, full_name, company_name)')
          .order('fecha_emision', { ascending: false });
        if (error) throw error;
        return (data ?? []) as unknown as FacturaAlquiler[];
      },
      'Sin conexión y sin facturas de alquiler guardadas.'
    );
  }

  async generarValorizacionAlquiler(
    clienteId: string,
    periodoInicio: string,
    periodoFin: string
  ): Promise<number> {
    this.connectivity.assertOnline('Generar una valorización requiere conexión.');
    const { data, error } = await this.supabase.client.rpc('generar_valorizacion_alquiler', {
      p_cliente_id: clienteId,
      p_periodo_inicio: periodoInicio,
      p_periodo_fin: periodoFin
    });
    if (error) throw error;
    await this.cache.invalidate([
      'maquinaria:alquiler:valorizaciones',
      'maquinaria:alquiler:facturable'
    ]);
    return Number(data);
  }

  async emitirFacturaAlquiler(valorizacionId: number, serie: string, numero: string): Promise<string> {
    this.connectivity.assertOnline('Emitir una factura requiere conexión.');
    const { data, error } = await this.supabase.client.rpc('emitir_factura_alquiler', {
      p_valorizacion_id: valorizacionId,
      p_serie: serie,
      p_numero: numero
    });
    if (error) throw error;
    await this.cache.invalidate([
      'maquinaria:alquiler:valorizaciones',
      'maquinaria:alquiler:facturas'
    ]);
    return String(data);
  }

  // ---------------------------------------------------------------------------
  // Catálogos
  // ---------------------------------------------------------------------------

  async listProveedores(): Promise<Proveedor[]> {
    return this.rows<Proveedor>(
      'maquinaria:proveedores',
      'proveedores',
      '*',
      { activo: true, deleted_at: null },
      [['razon_social', true]],
      'Sin proveedores guardados.'
    );
  }

  async listOperadores(): Promise<Operador[]> {
    return this.rows<Operador>(
      'maquinaria:operadores',
      'trabajadores',
      'id, nombre, documento, cargo, es_operador, licencia_conducir, licencia_categoria, licencia_vigente_hasta, activo',
      { activo: true },
      [['nombre', true]],
      'Sin operadores guardados.'
    );
  }

  async listObras(): Promise<ObraRef[]> {
    return this.cache.readThrough(
      'maquinaria:obras',
      async () => {
        const { data, error } = await this.supabase.client
          .from('projects')
          .select('id, title, project_code')
          .eq('service_line', 'obra')
          .order('title', { ascending: true });
        if (error) throw error;
        return (data ?? []) as unknown as ObraRef[];
      },
      'Sin conexión y sin obras guardadas.'
    );
  }

  async listClientes(): Promise<ClienteRef[]> {
    return this.rows<ClienteRef>(
      'maquinaria:clientes',
      'clients',
      'id, full_name, company_name',
      {},
      [['full_name', true]],
      'Sin clientes guardados.'
    );
  }

  // ---------------------------------------------------------------------------
  // Helpers
  // ---------------------------------------------------------------------------

  private equipoPayload(draft: EquipoDraft): Record<string, unknown> {
    return {
      codigo: draft.codigo.trim(),
      codigo_interno: draft.codigo_interno.trim() || draft.codigo.trim(),
      nombre: draft.nombre.trim(),
      tipo: draft.tipo || null,
      clase: draft.clase.trim() || null,
      marca: draft.marca.trim() || null,
      modelo: draft.modelo.trim() || null,
      anio: draft.anio !== null && Number(draft.anio) >= 1900 ? Number(draft.anio) : null,
      serie_chasis: draft.serie_chasis.trim() || null,
      placa: draft.placa.trim() || null,
      propiedad: draft.propiedad,
      proveedor_id: draft.proveedor_id || null,
      valor_adquisicion: Number(draft.valor_adquisicion ?? 0),
      vida_util: draft.vida_util !== null && Number(draft.vida_util) > 0 ? Number(draft.vida_util) : null,
      tipo_medidor: draft.tipo_medidor,
      lectura_actual: Number(draft.lectura_actual ?? 0),
      tarifa_interna_hora: Number(draft.tarifa_interna_hora ?? 0),
      tarifa_comercial_hora: Number(draft.tarifa_comercial_hora ?? 0),
      tarifa_comercial_dia: Number(draft.tarifa_comercial_dia ?? 0),
      costo_operador_hora: Number(draft.costo_operador_hora ?? 0),
      costo_combustible_hora: Number(draft.costo_combustible_hora ?? 0),
      costo_mantenimiento_hora: Number(draft.costo_mantenimiento_hora ?? 0),
      costo_depreciacion_hora: Number(draft.costo_depreciacion_hora ?? 0),
      estado: draft.estado,
      activo: draft.activo
    };
  }

  private normalizeEquipo<T extends Equipo>(row: T): T {
    return {
      ...row,
      anio: row.anio === null ? null : Number(row.anio),
      valor_adquisicion: Number(row.valor_adquisicion ?? 0),
      vida_util: row.vida_util === null ? null : Number(row.vida_util),
      lectura_actual: Number(row.lectura_actual ?? 0),
      tarifa_interna_hora: Number(row.tarifa_interna_hora ?? 0),
      tarifa_comercial_hora: Number(row.tarifa_comercial_hora ?? 0),
      tarifa_comercial_dia: Number(row.tarifa_comercial_dia ?? 0),
      costo_operador_hora: Number(row.costo_operador_hora ?? 0),
      costo_combustible_hora: Number(row.costo_combustible_hora ?? 0),
      costo_mantenimiento_hora: Number(row.costo_mantenimiento_hora ?? 0),
      costo_depreciacion_hora: Number(row.costo_depreciacion_hora ?? 0),
      costo_hora: Number(row.costo_hora ?? 0),
      foto_paths: row.foto_paths ?? []
    };
  }

  private async rows<T>(
    cacheKey: string,
    table: string,
    select: string,
    filters: Record<string, string | number | boolean | null>,
    order: [string, boolean][],
    emptyMessage: string
  ): Promise<T[]> {
    return this.cache.readThrough(
      cacheKey,
      async () => {
        let query = this.supabase.client.from(table).select(select);
        for (const [column, value] of Object.entries(filters)) {
          query = value === null ? query.is(column, null) : query.eq(column, value);
        }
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
    invalidate: string[]
  ): Promise<boolean> {
    await this.queue.flush();

    if (this.connectivity.online()) {
      const idFilter = filters.find(filter => filter.column === 'id');
      if (!idFilter) throw new Error('Actualización sin identificador.');
      const { error } = await this.supabase.client.from(table).update(changes).eq('id', idFilter.value);
      if (!error) {
        await this.cache.invalidate(invalidate);
        return true;
      }
      if (!isOfflineLike(error)) throw error;
      this.connectivity.markOffline();
    }

    await this.queue.enqueue({ label, table, action: 'update', payload: changes, filters, invalidate });
    const target = filters.find(filter => filter.column === 'id')?.value;
    await this.cache.patch<T[]>(cacheKey, current =>
      (current ?? []).map(row => (String(row.id) === String(target) ? { ...row, ...changes } : row))
    );
    return false;
  }
}
