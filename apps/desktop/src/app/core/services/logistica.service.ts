import { Injectable, inject } from '@angular/core';
import { SupabaseService } from './supabase.service';
import { AuthService } from './auth.service';
import { OfflineCacheService } from './offline-cache.service';
import { OfflineQueueService, WriteFilter } from './offline-queue.service';
import { APPROVALS_CACHE_KEY } from './approval.service';
import { ConnectivityService, isOfflineLike } from './connectivity.service';
import { newId } from '../ui/id';
import {
  Almacen,
  Certificacion,
  CertificacionDraft,
  CotizacionDraft,
  CotizacionItem,
  CotizacionResumen,
  EppAlerta,
  EppDraft,
  EppEntrega,
  Herramienta,
  HerramientaDraft,
  HerramientaEntrega,
  HerramientaEntregaDraft,
  InsumoRefLog,
  KardexMovimiento,
  LogOrdenCompraTipo,
  LogTareoEstado,
  MovimientoDraft,
  ObraRefLog,
  OrdenCompraItem,
  OrdenCompraResumen,
  PartidaRefLog,
  PersonalAlerta,
  ProveedorContacto,
  ProveedorCuenta,
  ProveedorDraftLog,
  ProveedorLog,
  RequerimientoDraftLog,
  RequerimientoItem,
  RequerimientoResumen,
  StockAlmacen,
  StockMinimo,
  TareoDetalle,
  TareoDraft,
  TareoResumen,
  TrabajadorDraftLog,
  TrabajadorLog
} from '../models/logistica.model';

const REQUERIMIENTO_ITEM_SELECT = `
  *,
  insumo:insumos(id, codigo, nombre, unidad),
  partida:presupuesto_partidas(id, codigo, descripcion, unidad)
`;

const COTIZACION_ITEM_SELECT = '*';

const ORDEN_ITEM_SELECT = '*';

const TAREO_DETALLE_SELECT = `
  *,
  trabajador:trabajadores(id, nombre),
  partida:presupuesto_partidas(id, codigo, descripcion)
`;

const EPP_SELECT = `
  *,
  obra:projects(id, title),
  trabajador:trabajadores(id, nombre)
`;

function numberOrNull(value: string | number | null | undefined): number | null {
  if (value === null || value === undefined || value === '') return null;
  const parsed = Number(value);
  return Number.isFinite(parsed) ? parsed : null;
}

function numberOrZero(value: string | number | null | undefined): number {
  return numberOrNull(value) ?? 0;
}

function round2(value: number): number {
  return Math.round(value * 100) / 100;
}

function round4(value: number): number {
  return Math.round(value * 10_000) / 10_000;
}

function today(): string {
  const date = new Date();
  const offset = date.getTimezoneOffset();
  return new Date(date.getTime() - offset * 60_000).toISOString().slice(0, 10);
}

@Injectable({ providedIn: 'root' })
export class LogisticaService {
  private readonly supabase = inject(SupabaseService);
  private readonly auth = inject(AuthService);
  private readonly cache = inject(OfflineCacheService);
  private readonly queue = inject(OfflineQueueService);
  private readonly connectivity = inject(ConnectivityService);

  // ---------------------------------------------------------------------------
  // Catálogos
  // ---------------------------------------------------------------------------

  async listObras(): Promise<ObraRefLog[]> {
    return this.cache.readThrough(
      'logistica:obras',
      async () => {
        const { data, error } = await this.supabase.client
          .from('projects')
          .select('id, title, project_code')
          .eq('service_line', 'obra')
          .order('title', { ascending: true });
        if (error) throw error;
        return (data ?? []) as unknown as ObraRefLog[];
      },
      'Sin conexión y sin obras guardadas.'
    );
  }

  async listInsumos(): Promise<InsumoRefLog[]> {
    return this.cache.readThrough(
      'logistica:insumos',
      async () => {
        const { data, error } = await this.supabase.client
          .from('insumos')
          .select('id, codigo, nombre, tipo, unidad, costo_base, stock_minimo, punto_pedido, activo')
          .eq('activo', true)
          .order('nombre', { ascending: true });
        if (error) throw error;
        return (data ?? []) as unknown as InsumoRefLog[];
      },
      'Sin conexión y sin insumos guardados.'
    );
  }

  async listPartidas(obraId: number): Promise<PartidaRefLog[]> {
    return this.cache.readThrough(
      `logistica:${obraId}:partidas`,
      async () => {
        const { data: presupuesto, error: budgetError } = await this.supabase.client
          .from('presupuestos')
          .select('id')
          .eq('obra_id', obraId)
          .in('estado', ['CONGELADO', 'PUBLICADO'])
          .order('revision', { ascending: false })
          .limit(1)
          .maybeSingle();
        if (budgetError) throw budgetError;
        if (!presupuesto) return [];

        const { data, error } = await this.supabase.client
          .from('presupuesto_partidas')
          .select('id, codigo, descripcion, unidad, precio_unitario')
          .eq('presupuesto_id', (presupuesto as { id: string }).id)
          .eq('es_titulo', false)
          .order('orden', { ascending: true });
        if (error) throw error;
        return (data ?? []) as unknown as PartidaRefLog[];
      },
      'Sin conexión y sin partidas guardadas para esta obra.'
    );
  }

  async listProveedores(): Promise<ProveedorLog[]> {
    return this.cache.readThrough(
      'logistica:proveedores',
      async () => {
        const { data, error } = await this.supabase.client
          .from('proveedores')
          .select('*')
          .is('deleted_at', null)
          .order('razon_social', { ascending: true });
        if (error) throw error;
        return (data ?? []) as unknown as ProveedorLog[];
      },
      'Sin conexión y sin proveedores guardados.'
    );
  }

  async createProveedor(draft: ProveedorDraftLog): Promise<void> {
    const record = {
      id: newId(),
      ruc: draft.ruc.trim() || null,
      razon_social: draft.razon_social.trim(),
      nombre_comercial: draft.nombre_comercial.trim() || null,
      tipo: draft.tipo || 'OTRO',
      contacto: draft.contacto.trim() || null,
      telefono: draft.telefono.trim() || null,
      email: draft.email.trim() || null,
      direccion: draft.direccion.trim() || null,
      rubro: draft.rubro.trim() || null,
      es_buen_contribuyente: draft.es_buen_contribuyente,
      es_agente_retencion: draft.es_agente_retencion,
      observacion: draft.observacion.trim() || null,
      activo: true,
      created_by: this.auth.currentStaff()?.id ?? null
    };
    await this.insertCached<ProveedorLog>(
      'proveedores',
      record,
      record as unknown as ProveedorLog,
      'logistica:proveedores',
      `Proveedor ${draft.razon_social}`,
      ['logistica:proveedores', 'maquinaria:proveedores']
    );
  }

  async listProveedorContactos(proveedorId: string): Promise<ProveedorContacto[]> {
    return this.rows<ProveedorContacto>(
      `logistica:proveedor:${proveedorId}:contactos`,
      'proveedor_contactos',
      '*',
      { proveedor_id: proveedorId, deleted_at: null },
      [['principal', false], ['nombre', true]],
      'Sin contactos guardados.'
    );
  }

  async listProveedorCuentas(proveedorId: string): Promise<ProveedorCuenta[]> {
    return this.rows<ProveedorCuenta>(
      `logistica:proveedor:${proveedorId}:cuentas`,
      'proveedor_cuentas',
      '*',
      { proveedor_id: proveedorId, deleted_at: null },
      [['principal', false], ['banco', true]],
      'Sin cuentas guardadas.'
    );
  }

  // ---------------------------------------------------------------------------
  // Requerimientos
  // ---------------------------------------------------------------------------

  async listRequerimientos(): Promise<RequerimientoResumen[]> {
    return this.cache.readThrough(
      'logistica:requerimientos',
      async () => {
        const { data, error } = await this.supabase.client
          .from('vw_requerimientos_resumen')
          .select('*')
          .order('created_at', { ascending: false });
        if (error) throw error;
        return (data ?? []) as unknown as RequerimientoResumen[];
      },
      'Sin conexión y sin requerimientos guardados.'
    );
  }

  async listRequerimientoItems(requerimientoId: string): Promise<RequerimientoItem[]> {
    return this.rows<RequerimientoItem>(
      `logistica:requerimiento:${requerimientoId}:items`,
      'requerimiento_items',
      REQUERIMIENTO_ITEM_SELECT,
      { requerimiento_id: requerimientoId, deleted_at: null },
      [['orden', true], ['created_at', true]],
      'Sin ítems guardados para este requerimiento.'
    );
  }

  async createRequerimiento(draft: RequerimientoDraftLog): Promise<string> {
    const items = draft.items.filter(item => item.descripcion.trim() && numberOrZero(item.cantidad) > 0);
    if (!draft.obra_id) throw new Error('Selecciona la obra del requerimiento.');
    if (items.length === 0) throw new Error('Agrega al menos un ítem al requerimiento.');

    const id = newId();
    const monto = round2(items.reduce(
      (sum, item) => sum + numberOrZero(item.cantidad) * numberOrZero(item.precio_estimado),
      0
    ));
    const cantidad = round4(items.reduce((sum, item) => sum + numberOrZero(item.cantidad), 0));
    const descripcion = draft.descripcion.trim()
      || items.map(item => item.descripcion.trim()).join(', ');
    const record = {
      id,
      obra_id: draft.obra_id,
      codigo: null,
      descripcion,
      material: items[0]?.descripcion.trim() || null,
      unidad: items[0]?.unidad || null,
      cantidad: cantidad || 1,
      fecha_requerida: draft.fecha_requerida || null,
      prioridad: draft.prioridad,
      estado: 'BORRADOR',
      justificacion: draft.justificacion.trim() || null,
      monto_estimado: monto,
      solicitado_por: this.auth.currentStaff()?.id ?? null,
      created_by: this.auth.currentStaff()?.id ?? null
    };
    const optimistic = {
      ...record,
      codigo: `REQ-${id.slice(0, 4).toUpperCase()}`,
      obra: '',
      solicitante: this.auth.currentStaff()?.full_name ?? null,
      items: items.length,
      cotizaciones: 0,
      ordenes: 0
    } as unknown as RequerimientoResumen;

    await this.insertCached<RequerimientoResumen>(
      'requerimientos',
      record,
      optimistic,
      'logistica:requerimientos',
      `Requerimiento de obra #${draft.obra_id}`,
      [
        'logistica:requerimientos',
        `obras:${draft.obra_id}:requerimientos`,
        `obras:${draft.obra_id}:resumen`,
        'obras:list'
      ]
    );

    for (const [index, item] of items.entries()) {
      const itemRecord = {
        id: newId(),
        requerimiento_id: id,
        insumo_id: item.insumo_id || null,
        partida_id: item.partida_id || null,
        descripcion: item.descripcion.trim(),
        unidad: item.unidad.trim() || 'UND',
        cantidad: numberOrZero(item.cantidad),
        precio_estimado: numberOrZero(item.precio_estimado),
        fecha_requerida: item.fecha_requerida || draft.fecha_requerida || null,
        centro_costo_id: draft.obra_id,
        orden: index,
        created_by: this.auth.currentStaff()?.id ?? null
      };
      const optimisticItem = {
        ...itemRecord,
        insumo: null,
        partida: null
      } as unknown as RequerimientoItem;
      await this.insertCached<RequerimientoItem>(
        'requerimiento_items',
        itemRecord,
        optimisticItem,
        `logistica:requerimiento:${id}:items`,
        `Ítem ${index + 1} del requerimiento`,
        [
          `logistica:requerimiento:${id}:items`,
          'logistica:requerimientos'
        ]
      );
    }

    return id;
  }

  async enviarRequerimiento(id: string): Promise<void> {
    this.connectivity.assertOnline('Enviar un requerimiento a aprobación requiere conexión.');
    await this.queue.flush();
    const { error } = await this.supabase.client.rpc('enviar_requerimiento_aprobacion', { p_id: id });
    if (error) throw error;
    await this.cache.invalidate([
      'logistica:requerimientos',
      `logistica:requerimiento:${id}:items`,
      APPROVALS_CACHE_KEY
    ]);
  }

  async anularRequerimiento(row: RequerimientoResumen): Promise<void> {
    await this.updateCached<RequerimientoResumen>(
      'requerimientos',
      { estado: 'ANULADO' },
      [{ column: 'id', value: row.id }],
      'logistica:requerimientos',
      `Anular ${row.codigo ?? 'requerimiento'}`,
      ['logistica:requerimientos', APPROVALS_CACHE_KEY]
    );
  }

  // ---------------------------------------------------------------------------
  // Cotizaciones y órdenes de compra
  // ---------------------------------------------------------------------------

  async listCotizaciones(requerimientoId?: string): Promise<CotizacionResumen[]> {
    const key = requerimientoId
      ? `logistica:requerimiento:${requerimientoId}:cotizaciones`
      : 'logistica:cotizaciones';
    return this.cache.readThrough(
      key,
      async () => {
        let query = this.supabase.client
          .from('vw_cotizaciones_comparativo')
          .select('*')
          .order('fecha', { ascending: false });
        if (requerimientoId) query = query.eq('requerimiento_id', requerimientoId);
        const { data, error } = await query;
        if (error) throw error;
        return (data ?? []) as unknown as CotizacionResumen[];
      },
      'Sin conexión y sin cotizaciones guardadas.'
    );
  }

  async listCotizacionItems(cotizacionId: string): Promise<CotizacionItem[]> {
    return this.rows<CotizacionItem>(
      `logistica:cotizacion:${cotizacionId}:items`,
      'cotizacion_proveedor_items',
      COTIZACION_ITEM_SELECT,
      { cotizacion_id: cotizacionId, deleted_at: null },
      [['orden', true], ['created_at', true]],
      'Sin ítems guardados para esta cotización.'
    );
  }

  async createCotizacion(draft: CotizacionDraft): Promise<string> {
    this.connectivity.assertOnline('Registrar una cotización requiere conexión.');
    await this.queue.flush();

    const items = draft.items.filter(item => item.descripcion.trim() && numberOrZero(item.cantidad) > 0);
    if (!draft.proveedor_id) throw new Error('Selecciona el proveedor de la cotización.');
    if (items.length === 0) throw new Error('La cotización debe tener al menos un ítem.');

    const subtotal = round2(items.reduce(
      (sum, item) => sum + numberOrZero(item.cantidad) * numberOrZero(item.precio_unitario),
      0
    ));
    const igvTasa = await this.igvTasa();
    const igv = round2(subtotal * igvTasa);
    const total = round2(subtotal + igv);
    const id = newId();
    const record = {
      id,
      requerimiento_id: draft.requerimiento_id,
      proveedor_id: draft.proveedor_id,
      fecha: draft.fecha || today(),
      moneda: draft.moneda || 'PEN',
      subtotal,
      igv,
      total,
      plazo_dias: numberOrZero(draft.plazo_dias),
      validez_dias: numberOrZero(draft.validez_dias) || 15,
      estado: 'RECIBIDA',
      observacion: draft.observacion.trim() || null,
      created_by: this.auth.currentStaff()?.id ?? null
    };

    const { error } = await this.supabase.client.from('cotizaciones_proveedor').insert(record);
    if (error) throw error;

    const itemRecords = items.map((item, index) => ({
      id: newId(),
      cotizacion_id: id,
      requerimiento_item_id: item.requerimiento_item_id || null,
      descripcion: item.descripcion.trim(),
      unidad: item.unidad.trim() || 'UND',
      cantidad: numberOrZero(item.cantidad),
      precio_unitario: numberOrZero(item.precio_unitario),
      orden: index,
      created_by: this.auth.currentStaff()?.id ?? null
    }));
    const { error: itemError } = await this.supabase.client
      .from('cotizacion_proveedor_items')
      .insert(itemRecords);
    if (itemError) throw itemError;

    await this.cache.invalidate([
      'logistica:cotizaciones',
      `logistica:requerimiento:${draft.requerimiento_id}:cotizaciones`,
      'logistica:requerimientos'
    ]);
    return id;
  }

  async listOrdenesCompra(): Promise<OrdenCompraResumen[]> {
    return this.cache.readThrough(
      'logistica:ordenes',
      async () => {
        const { data, error } = await this.supabase.client
          .from('vw_ordenes_compra_resumen')
          .select('*')
          .order('fecha_emision', { ascending: false });
        if (error) throw error;
        return (data ?? []) as unknown as OrdenCompraResumen[];
      },
      'Sin conexión y sin órdenes de compra guardadas.'
    );
  }

  async listOrdenItems(ordenId: string): Promise<OrdenCompraItem[]> {
    return this.rows<OrdenCompraItem>(
      `logistica:orden:${ordenId}:items`,
      'orden_compra_items',
      ORDEN_ITEM_SELECT,
      { orden_id: ordenId, deleted_at: null },
      [['orden', true], ['created_at', true]],
      'Sin ítems guardados para esta orden.'
    );
  }

  async crearOrdenCompra(
    requerimientoId: string,
    cotizacionId: string,
    tipo: LogOrdenCompraTipo = 'COMPRA',
    fechaEntrega = '',
    observacion = ''
  ): Promise<string> {
    this.connectivity.assertOnline('Generar una orden de compra requiere conexión.');
    await this.queue.flush();
    const { data, error } = await this.supabase.client.rpc('crear_orden_compra', {
      p_requerimiento_id: requerimientoId,
      p_cotizacion_id: cotizacionId,
      p_tipo: tipo,
      p_fecha_entrega: fechaEntrega || null,
      p_observacion: observacion.trim() || null
    });
    if (error) throw error;
    await this.cache.invalidate([
      'logistica:ordenes',
      'logistica:requerimientos',
      `logistica:requerimiento:${requerimientoId}:cotizaciones`,
      'logistica:cotizaciones',
      APPROVALS_CACHE_KEY
    ]);
    return String(data);
  }

  async enviarOrdenCompra(id: string): Promise<void> {
    this.connectivity.assertOnline('Enviar una orden a aprobación requiere conexión.');
    const { error } = await this.supabase.client.rpc('enviar_orden_compra_aprobacion', { p_id: id });
    if (error) throw error;
    await this.cache.invalidate(['logistica:ordenes', APPROVALS_CACHE_KEY]);
  }

  async recibirOrdenCompra(ordenId: string, almacenId: string, fecha = ''): Promise<number> {
    this.connectivity.assertOnline('Recibir una orden requiere conexión.');
    const { data, error } = await this.supabase.client.rpc('recibir_orden_compra', {
      p_orden_id: ordenId,
      p_almacen_id: almacenId,
      p_fecha: fecha || today()
    });
    if (error) throw error;
    await this.cache.invalidate([
      'logistica:ordenes',
      `logistica:orden:${ordenId}:items`,
      'logistica:stock',
      'logistica:kardex',
      'logistica:stock-minimo',
      'obras:list'
    ]);
    return Number(data) || 0;
  }

  // ---------------------------------------------------------------------------
  // Almacén y kardex
  // ---------------------------------------------------------------------------

  async listAlmacenes(): Promise<Almacen[]> {
    return this.cache.readThrough(
      'logistica:almacenes',
      async () => {
        const { data, error } = await this.supabase.client
          .from('almacenes')
          .select('*')
          .is('deleted_at', null)
          .eq('activo', true)
          .order('tipo', { ascending: true })
          .order('nombre', { ascending: true });
        if (error) throw error;
        return (data ?? []) as unknown as Almacen[];
      },
      'Sin conexión y sin almacenes guardados.'
    );
  }

  async listStock(almacenId?: string): Promise<StockAlmacen[]> {
    const key = almacenId ? `logistica:almacen:${almacenId}:stock` : 'logistica:stock';
    return this.cache.readThrough(
      key,
      async () => {
        let query = this.supabase.client
          .from('vw_almacen_stock')
          .select('*')
          .order('insumo', { ascending: true });
        if (almacenId) query = query.eq('almacen_id', almacenId);
        const { data, error } = await query;
        if (error) throw error;
        return (data ?? []) as unknown as StockAlmacen[];
      },
      'Sin conexión y sin stock guardado.'
    );
  }

  async listKardex(almacenId?: string, insumoId?: string): Promise<KardexMovimiento[]> {
    const key = almacenId
      ? `logistica:almacen:${almacenId}:kardex`
      : 'logistica:kardex';
    return this.cache.readThrough(
      key,
      async () => {
        let query = this.supabase.client
          .from('vw_kardex')
          .select('*')
          .order('fecha', { ascending: false })
          .limit(300);
        if (almacenId) query = query.eq('almacen_id', almacenId);
        if (insumoId) query = query.eq('insumo_id', insumoId);
        const { data, error } = await query;
        if (error) throw error;
        return (data ?? []) as unknown as KardexMovimiento[];
      },
      'Sin conexión y sin kardex guardado.'
    );
  }

  async listStockMinimo(): Promise<StockMinimo[]> {
    return this.cache.readThrough(
      'logistica:stock-minimo',
      async () => {
        const { data, error } = await this.supabase.client
          .from('vw_stock_minimo')
          .select('*')
          .order('nivel', { ascending: true })
          .order('nombre', { ascending: true });
        if (error) throw error;
        return (data ?? []) as unknown as StockMinimo[];
      },
      'Sin conexión y sin alertas de stock guardadas.'
    );
  }

  async registrarMovimiento(draft: MovimientoDraft): Promise<string> {
    this.connectivity.assertOnline('Registrar un movimiento de almacén requiere conexión.');
    const cantidad = numberOrZero(draft.cantidad);
    if (cantidad <= 0) throw new Error('La cantidad debe ser mayor a cero.');
    if (!draft.insumo_id) throw new Error('Selecciona el insumo.');
    if (draft.tipo === 'SALIDA' || draft.tipo === 'TRANSFERENCIA') {
      if (!draft.almacen_origen_id) throw new Error('Selecciona el almacén de origen.');
    }
    if (draft.tipo === 'INGRESO' || draft.tipo === 'DEVOLUCION' || draft.tipo === 'TRANSFERENCIA') {
      if (!draft.almacen_destino_id) throw new Error('Selecciona el almacén de destino.');
    }

    const { data, error } = await this.supabase.client.rpc('registrar_movimiento_almacen', {
      p_tipo: draft.tipo,
      p_almacen_origen_id: draft.almacen_origen_id || null,
      p_almacen_destino_id: draft.almacen_destino_id || null,
      p_insumo_id: draft.insumo_id,
      p_cantidad: cantidad,
      p_costo_unitario: numberOrZero(draft.costo_unitario),
      p_fecha: draft.fecha || today(),
      p_partida_id: draft.partida_id || null,
      p_obra_id: numberOrNull(draft.obra_id),
      p_orden_trabajo_id: draft.orden_trabajo_id || null,
      p_guia: draft.guia.trim() || null,
      p_observacion: draft.observacion.trim() || null
    });
    if (error) throw error;

    const invalidate = [
      'logistica:stock',
      'logistica:kardex',
      'logistica:stock-minimo',
      'maquinaria:alertas:mantenimiento',
      'maquinaria:flota',
      'obras:list'
    ];
    if (draft.almacen_origen_id) {
      invalidate.push(`logistica:almacen:${draft.almacen_origen_id}:stock`);
      invalidate.push(`logistica:almacen:${draft.almacen_origen_id}:kardex`);
    }
    if (draft.almacen_destino_id) {
      invalidate.push(`logistica:almacen:${draft.almacen_destino_id}:stock`);
      invalidate.push(`logistica:almacen:${draft.almacen_destino_id}:kardex`);
    }
    await this.cache.invalidate(invalidate);
    return String(data);
  }

  // ---------------------------------------------------------------------------
  // Herramientas
  // ---------------------------------------------------------------------------

  async listHerramientas(): Promise<Herramienta[]> {
    return this.cache.readThrough(
      'logistica:herramientas',
      async () => {
        const { data, error } = await this.supabase.client
          .from('herramientas')
          .select('*')
          .is('deleted_at', null)
          .order('nombre', { ascending: true });
        if (error) throw error;
        return (data ?? []) as unknown as Herramienta[];
      },
      'Sin conexión y sin herramientas guardadas.'
    );
  }

  async createHerramienta(draft: HerramientaDraft): Promise<void> {
    const record = {
      id: newId(),
      codigo: draft.codigo.trim(),
      nombre: draft.nombre.trim(),
      insumo_id: draft.insumo_id || null,
      marca: draft.marca.trim() || null,
      modelo: draft.modelo.trim() || null,
      serie: draft.serie.trim() || null,
      costo: numberOrZero(draft.costo),
      estado: 'DISPONIBLE',
      activo: true,
      observacion: draft.observacion.trim() || null,
      created_by: this.auth.currentStaff()?.id ?? null
    };
    await this.insertCached<Herramienta>(
      'herramientas',
      record,
      record as unknown as Herramienta,
      'logistica:herramientas',
      `Herramienta ${draft.codigo}`,
      ['logistica:herramientas']
    );
  }

  async listHerramientasEntregadas(): Promise<HerramientaEntrega[]> {
    return this.cache.readThrough(
      'logistica:herramientas:entregas',
      async () => {
        const { data, error } = await this.supabase.client
          .from('vw_herramientas_entregadas')
          .select('*')
          .order('fecha_entrega', { ascending: false });
        if (error) throw error;
        return (data ?? []) as unknown as HerramientaEntrega[];
      },
      'Sin conexión y sin entregas de herramientas guardadas.'
    );
  }

  async entregarHerramienta(draft: HerramientaEntregaDraft): Promise<void> {
    this.connectivity.assertOnline('Entregar una herramienta requiere conexión.');
    if (!draft.herramienta_id || !draft.trabajador_id || !draft.obra_id) {
      throw new Error('Selecciona herramienta, trabajador y obra.');
    }
    const record = {
      id: newId(),
      herramienta_id: draft.herramienta_id,
      trabajador_id: draft.trabajador_id,
      obra_id: draft.obra_id,
      fecha_entrega: draft.fecha_entrega || today(),
      estado: 'PRESTADA',
      observacion: draft.observacion.trim() || null,
      centro_costo_id: draft.obra_id,
      created_by: this.auth.currentStaff()?.id ?? null
    };
    const { error } = await this.supabase.client.from('herramienta_entregas').insert(record);
    if (error) throw error;
    await this.cache.invalidate(['logistica:herramientas', 'logistica:herramientas:entregas']);
  }

  async devolverHerramienta(entrega: HerramientaEntrega): Promise<void> {
    this.connectivity.assertOnline('Registrar la devolución requiere conexión.');
    const { error } = await this.supabase.client
      .from('herramienta_entregas')
      .update({ estado: 'DEVUELTA', fecha_devolucion: today() })
      .eq('id', entrega.id);
    if (error) throw error;
    await this.cache.invalidate(['logistica:herramientas', 'logistica:herramientas:entregas']);
  }

  // ---------------------------------------------------------------------------
  // Personal, certificaciones y EPP
  // ---------------------------------------------------------------------------

  async listTrabajadores(): Promise<TrabajadorLog[]> {
    return this.cache.readThrough(
      'personal:trabajadores',
      async () => {
        const { data, error } = await this.supabase.client
          .from('trabajadores')
          .select('*')
          .order('nombre', { ascending: true });
        if (error) throw error;
        return (data ?? []) as unknown as TrabajadorLog[];
      },
      'Sin conexión y sin personal guardado.'
    );
  }

  async saveTrabajador(draft: TrabajadorDraftLog, id?: string): Promise<void> {
    const tarifaHoraria = numberOrZero(draft.tarifa_horaria);
    const tarifaDiaria = numberOrZero(draft.tarifa_diaria);
    const payload = {
      documento: draft.documento.trim() || null,
      nombre: draft.nombre.trim(),
      cargo: draft.cargo.trim() || null,
      tipo: draft.tipo,
      categoria: draft.categoria || null,
      tarifa_horaria: tarifaHoraria,
      tarifa_diaria: tarifaDiaria,
      costo_hora: tarifaHoraria || round4(tarifaDiaria / 8),
      sctr_vencimiento: draft.sctr_vencimiento || null,
      estado: draft.estado,
      activo: draft.activo
    };
    if (id) {
      await this.updateCached<TrabajadorLog>(
        'trabajadores',
        payload,
        [{ column: 'id', value: id }],
        'personal:trabajadores',
        `Personal ${draft.nombre}`,
        ['personal:trabajadores', 'personal:alertas', 'obras:trabajadores', 'maquinaria:operadores']
      );
      return;
    }
    const record = {
      id: newId(),
      ...payload,
      created_by: this.auth.currentStaff()?.id ?? null
    };
    await this.insertCached<TrabajadorLog>(
      'trabajadores',
      record,
      record as unknown as TrabajadorLog,
      'personal:trabajadores',
      `Personal ${draft.nombre}`,
      ['personal:trabajadores', 'personal:alertas', 'obras:trabajadores', 'maquinaria:operadores']
    );
  }

  async listCertificaciones(trabajadorId?: string): Promise<Certificacion[]> {
    const key = trabajadorId ? `personal:${trabajadorId}:certificaciones` : 'personal:certificaciones';
    return this.rows<Certificacion>(
      key,
      'trabajador_certificaciones',
      '*',
      trabajadorId
        ? { trabajador_id: trabajadorId, deleted_at: null }
        : { deleted_at: null },
      [['fecha_vencimiento', true]],
      'Sin certificaciones guardadas.'
    );
  }

  async createCertificacion(draft: CertificacionDraft): Promise<void> {
    if (!draft.trabajador_id || !draft.nombre.trim()) {
      throw new Error('Selecciona el trabajador y escribe el nombre de la certificación.');
    }
    const record = {
      id: newId(),
      trabajador_id: draft.trabajador_id,
      tipo: draft.tipo,
      nombre: draft.nombre.trim(),
      entidad_emisora: draft.entidad_emisora.trim() || null,
      fecha_emision: draft.fecha_emision || null,
      fecha_vencimiento: draft.fecha_vencimiento || null,
      observacion: draft.observacion.trim() || null,
      created_by: this.auth.currentStaff()?.id ?? null
    };
    await this.insertCached<Certificacion>(
      'trabajador_certificaciones',
      record,
      record as unknown as Certificacion,
      `personal:${draft.trabajador_id}:certificaciones`,
      `Certificación ${draft.nombre}`,
      [
        `personal:${draft.trabajador_id}:certificaciones`,
        'personal:certificaciones',
        'personal:alertas'
      ]
    );
  }

  async listPersonalAlertas(): Promise<PersonalAlerta[]> {
    return this.cache.readThrough(
      'personal:alertas',
      async () => {
        const { data, error } = await this.supabase.client
          .from('vw_personal_alertas')
          .select('*')
          .order('dias_restantes', { ascending: true });
        if (error) throw error;
        return (data ?? []) as unknown as PersonalAlerta[];
      },
      'Sin conexión y sin alertas de personal guardadas.'
    );
  }

  async listEpp(obraId?: number): Promise<EppEntrega[]> {
    const key = obraId ? `personal:${obraId}:epp` : 'personal:epp';
    return this.cache.readThrough(
      key,
      async () => {
        let query = this.supabase.client
          .from('epp_entregas')
          .select(EPP_SELECT)
          .is('deleted_at', null)
          .order('fecha', { ascending: false });
        if (obraId) query = query.eq('obra_id', obraId);
        const { data, error } = await query;
        if (error) throw error;
        return ((data ?? []) as unknown as Array<EppEntrega & {
          obra?: { title?: string } | null;
          trabajador?: { nombre?: string } | null;
        }>).map(row => ({
          ...row,
          obra: row.obra?.title ?? '',
          trabajador: row.trabajador?.nombre ?? null
        }));
      },
      'Sin conexión y sin entregas de EPP guardadas.'
    );
  }

  async createEpp(draft: EppDraft): Promise<void> {
    if (!draft.obra_id || !draft.epp.trim()) {
      throw new Error('Selecciona la obra y describe el EPP entregado.');
    }
    const record = {
      id: newId(),
      obra_id: draft.obra_id,
      trabajador_id: draft.trabajador_id || null,
      fecha: draft.fecha || today(),
      epp: draft.epp.trim(),
      cantidad: numberOrZero(draft.cantidad) || 1,
      talla: draft.talla.trim() || null,
      observacion: draft.observacion.trim() || null,
      fecha_reposicion: draft.fecha_reposicion || null,
      insumo_id: draft.insumo_id || null,
      costo: numberOrZero(draft.costo),
      centro_costo_id: draft.obra_id,
      created_by: this.auth.currentStaff()?.id ?? null
    };
    await this.insertCached<EppEntrega>(
      'epp_entregas',
      record,
      record as unknown as EppEntrega,
      'personal:epp',
      `EPP ${draft.epp}`,
      ['personal:epp', `personal:${draft.obra_id}:epp`, 'personal:epp:alertas']
    );
  }

  async listEppAlertas(): Promise<EppAlerta[]> {
    return this.cache.readThrough(
      'personal:epp:alertas',
      async () => {
        const { data, error } = await this.supabase.client
          .from('vw_epp_alertas')
          .select('*')
          .order('dias_restantes', { ascending: true });
        if (error) throw error;
        return (data ?? []) as unknown as EppAlerta[];
      },
      'Sin conexión y sin alertas de EPP guardadas.'
    );
  }

  // ---------------------------------------------------------------------------
  // Tareo diario (offline)
  // ---------------------------------------------------------------------------

  async listTareos(obraId?: number): Promise<TareoResumen[]> {
    const key = obraId ? `logistica:${obraId}:tareos` : 'logistica:tareos';
    return this.cache.readThrough(
      key,
      async () => {
        let query = this.supabase.client
          .from('vw_tareo_resumen')
          .select('*')
          .order('fecha', { ascending: false });
        if (obraId) query = query.eq('obra_id', obraId);
        const { data, error } = await query;
        if (error) throw error;
        return (data ?? []) as unknown as TareoResumen[];
      },
      'Sin conexión y sin tareos guardados.'
    );
  }

  async listTareoDetalle(tareoId: string): Promise<TareoDetalle[]> {
    return this.rows<TareoDetalle>(
      `logistica:tareo:${tareoId}:detalle`,
      'tareo_detalle',
      TAREO_DETALLE_SELECT,
      { tareo_id: tareoId, deleted_at: null },
      [['created_at', true]],
      'Sin detalle guardado para este tareo.'
    );
  }

  async createTareo(draft: TareoDraft, trabajadores: TrabajadorLog[]): Promise<string> {
    if (!draft.obra_id) throw new Error('Selecciona la obra del tareo.');
    if (!draft.fecha) throw new Error('Selecciona la fecha del tareo.');
    const rows = draft.detalles.filter(row =>
      row.trabajador_id
      && (numberOrZero(row.horas_normales) + numberOrZero(row.horas_extra)) > 0
    );
    if (rows.length === 0) throw new Error('Agrega al menos un trabajador con horas.');

    const id = newId();
    const obra = await this.cacheSnapshotObra(draft.obra_id);
    const workerMap = new Map(trabajadores.map(worker => [worker.id, worker]));
    const details = rows.map(row => {
      const worker = workerMap.get(row.trabajador_id);
      const costoHora = numberOrZero(row.costo_hora)
        || numberOrZero(worker?.tarifa_horaria)
        || numberOrZero(worker?.costo_hora)
        || round4(numberOrZero(worker?.tarifa_diaria) / 8);
      const costoTotal = round2(
        (numberOrZero(row.horas_normales) + numberOrZero(row.horas_extra) * 1.25) * costoHora
      );
      return {
        row,
        worker,
        costoHora,
        costoTotal
      };
    });

    const total = round2(details.reduce((sum, item) => sum + item.costoTotal, 0));
    const horasNormales = round2(details.reduce((sum, item) => sum + numberOrZero(item.row.horas_normales), 0));
    const horasExtra = round2(details.reduce((sum, item) => sum + numberOrZero(item.row.horas_extra), 0));

    const record = {
      id,
      numero: null,
      obra_id: draft.obra_id,
      fecha: draft.fecha,
      estado: 'BORRADOR',
      costo_total: total,
      observacion: draft.observacion.trim() || null,
      centro_costo_id: draft.obra_id,
      created_by: this.auth.currentStaff()?.id ?? null
    };
    const optimistic = {
      ...record,
      obra: obra?.title ?? '',
      aprobacion_id: null,
      aprobado_en: null,
      trabajadores: details.length,
      horas_normales: horasNormales,
      horas_extra: horasExtra
    } as unknown as TareoResumen;

    await this.insertCached<TareoResumen>(
      'tareos',
      record,
      optimistic,
      'logistica:tareos',
      `Tareo del ${draft.fecha}`,
      [
        'logistica:tareos',
        `logistica:${draft.obra_id}:tareos`,
        `obras:${draft.obra_id}:resumen`,
        'obras:list'
      ]
    );

    for (const item of details) {
      const detailRecord = {
        id: newId(),
        tareo_id: id,
        trabajador_id: item.row.trabajador_id,
        partida_id: item.row.partida_id || null,
        horas_normales: numberOrZero(item.row.horas_normales),
        horas_extra: numberOrZero(item.row.horas_extra),
        costo_hora: item.costoHora,
        costo_total: item.costoTotal,
        centro_costo_id: draft.obra_id,
        observacion: item.row.observacion.trim() || null,
        created_by: this.auth.currentStaff()?.id ?? null
      };
      const optimisticDetail = {
        ...detailRecord,
        trabajador: item.worker ? { id: item.worker.id, nombre: item.worker.nombre } : null,
        partida: null
      } as unknown as TareoDetalle;
      await this.insertCached<TareoDetalle>(
        'tareo_detalle',
        detailRecord,
        optimisticDetail,
        `logistica:tareo:${id}:detalle`,
        `Detalle de tareo ${draft.fecha}`,
        [`logistica:tareo:${id}:detalle`]
      );
    }

    return id;
  }

  async enviarTareo(id: string): Promise<void> {
    this.connectivity.assertOnline('Enviar un tareo a aprobación requiere conexión.');
    await this.queue.flush();
    const { error } = await this.supabase.client.rpc('enviar_tareo_aprobacion', { p_id: id });
    if (error) throw error;
    await this.cache.invalidate([
      'logistica:tareos',
      `logistica:tareo:${id}:detalle`,
      APPROVALS_CACHE_KEY,
      'obras:list'
    ]);
  }

  async anularTareo(row: TareoResumen): Promise<void> {
    await this.updateCached<TareoResumen>(
      'tareos',
      { estado: 'ANULADO' as LogTareoEstado },
      [{ column: 'id', value: row.id }],
      'logistica:tareos',
      `Anular tareo del ${row.fecha}`,
      ['logistica:tareos', `logistica:${row.obra_id}:tareos`, 'obras:list']
    );
  }

  // ---------------------------------------------------------------------------
  // Helpers
  // ---------------------------------------------------------------------------

  private async igvTasa(): Promise<number> {
    try {
      const { data, error } = await this.supabase.client
        .from('parametros')
        .select('igv_tasa')
        .eq('id', 1)
        .maybeSingle();
      if (error) throw error;
      return numberOrZero((data as { igv_tasa?: number } | null)?.igv_tasa) || 0.18;
    } catch {
      return 0.18;
    }
  }

  private async cacheSnapshotObra(obraId: number): Promise<ObraRefLog | null> {
    const obras = await this.cache.peek<ObraRefLog[]>('logistica:obras');
    return obras?.find(obra => obra.id === obraId) ?? null;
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
