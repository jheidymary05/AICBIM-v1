import { Injectable, inject } from '@angular/core';
import { SupabaseService } from './supabase.service';
import { AuthService } from './auth.service';
import { OfflineCacheService } from './offline-cache.service';
import { OfflineQueueService, WriteFilter } from './offline-queue.service';
import { ConnectivityService, isOfflineLike } from './connectivity.service';
import { deviceId } from '../sync/device-id';
import { newId } from '../ui/id';
import { splitIgvCents } from '@aicbim/shared/money';
import {
  AlquilerPendiente,
  AreaContratoFinanzas,
  CajaChica,
  CajaChicaDraft,
  CajaChicaMovimiento,
  CajaChicaRendicion,
  ClienteFinanzas,
  Cobro,
  CobroDraft,
  Comprobante,
  ComprobanteDraft,
  ComprobanteEstado,
  ConfiguracionFacturacion,
  ConstanciaDetraccion,
  CuentaPorCobrar,
  CuentaPorPagar,
  DashboardFinanzas,
  DetraccionTipo,
  GastoCajaDraft,
  HitoPendiente,
  IgvMensual,
  ObraFinanzas,
  PagoCuenta,
  PagoCuentaDraft,
  ProveedorFinanzas,
  RendicionDraft,
  RentabilidadObra,
  SencicoMensual,
  ValorizacionPendiente
} from '../models/finanzas.model';

const COMPROBANTE_SELECT = `
  *,
  cliente:clients(id, full_name, company_name),
  obra:projects(id, title, project_code),
  items:comprobante_items(id, descripcion, unidad, cantidad, precio_unitario, subtotal, orden)
`;

const CACHE = {
  comprobantes: 'finanzas:comprobantes',
  cxc: 'finanzas:cxc',
  cxp: 'finanzas:cxp',
  cajas: 'finanzas:cajas',
  config: 'finanzas:configuracion',
  valorizaciones: 'finanzas:valorizaciones-pendientes',
  alquileres: 'finanzas:alquileres-pendientes',
  hitos: 'finanzas:hitos-pendientes',
  clientes: 'finanzas:clientes',
  obras: 'finanzas:obras',
  proveedores: 'finanzas:proveedores',
  igv: 'finanzas:igv',
  sencico: 'finanzas:sencico',
  rentabilidad: 'finanzas:rentabilidad',
  dashboard: 'finanzas:dashboard'
} as const;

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
export class FinanzasService {
  private readonly supabase = inject(SupabaseService);
  private readonly auth = inject(AuthService);
  private readonly cache = inject(OfflineCacheService);
  private readonly queue = inject(OfflineQueueService);
  private readonly connectivity = inject(ConnectivityService);

  // ---------------------------------------------------------------------------
  // Catálogos
  // ---------------------------------------------------------------------------

  async listClientes(): Promise<ClienteFinanzas[]> {
    return this.cache.readThrough(
      CACHE.clientes,
      async () => {
        const { data, error } = await this.supabase.client
          .from('clients')
          .select('id, full_name, company_name, document_number, agente_retencion, retencion_pct')
          .order('company_name', { ascending: true, nullsFirst: false })
          .order('full_name', { ascending: true });
        if (error) throw error;
        return ((data ?? []) as unknown as ClienteFinanzas[]).map(row => ({
          ...row,
          agente_retencion: row.agente_retencion ?? false,
          retencion_pct: numberOrZero(row.retencion_pct)
        }));
      },
      'Sin conexión y sin clientes guardados.'
    );
  }

  async listObras(): Promise<ObraFinanzas[]> {
    return this.cache.readThrough(
      CACHE.obras,
      async () => {
        const { data, error } = await this.supabase.client
          .from('projects')
          .select('id, title, project_code, client_id')
          .is('deleted_at', null)
          .order('title', { ascending: true });
        if (error) throw error;
        return (data ?? []) as unknown as ObraFinanzas[];
      },
      'Sin conexión y sin obras guardadas.'
    );
  }

  async listObrasConPresupuesto(): Promise<ObraFinanzas[]> {
    const { data, error } = await this.supabase.client
      .from('projects')
      .select('id, title, project_code, client_id, contract_id, monto_contrato, linea_negocio, service_line, tipo, progress')
      .is('deleted_at', null)
      .order('title', { ascending: true });
    if (error) throw error;
    return (data ?? []) as unknown as ObraFinanzas[];
  }

  async listAreasPorContrato(contractIds: string[]): Promise<AreaContratoFinanzas[]> {
    if (contractIds.length === 0) return [];
    const { data, error } = await this.supabase.client
      .from('quotations')
      .select('contract_id, estimated_area, total, moneda')
      .in('contract_id', contractIds);
    if (error) throw error;
    return (data ?? []) as unknown as AreaContratoFinanzas[];
  }

  async listProveedores(): Promise<ProveedorFinanzas[]> {
    return this.cache.readThrough(
      CACHE.proveedores,
      async () => {
        const { data, error } = await this.supabase.client
          .from('proveedores')
          .select('id, razon_social, ruc')
          .eq('activo', true)
          .is('deleted_at', null)
          .order('razon_social', { ascending: true });
        if (error) throw error;
        return (data ?? []) as unknown as ProveedorFinanzas[];
      },
      'Sin conexión y sin proveedores guardados.'
    );
  }

  async listResponsables(): Promise<{ id: string; full_name: string }[]> {
    const { data, error } = await this.supabase.client
      .from('staff_profiles')
      .select('id, full_name')
      .order('full_name', { ascending: true });
    if (error) throw error;
    return (data ?? []) as unknown as { id: string; full_name: string }[];
  }

  async listValorizacionesPendientes(): Promise<ValorizacionPendiente[]> {
    return this.cache.readThrough(
      CACHE.valorizaciones,
      async () => {
        const { data, error } = await this.supabase.client
          .from('valorizaciones')
          .select('*, obra:projects(id, title, project_code, client_id)')
          .in('estado', ['APROBADO', 'PUBLICADO'])
          .eq('facturada', false)
          .is('deleted_at', null)
          .order('fecha', { ascending: false });
        if (error) throw error;
        return (data ?? []) as unknown as ValorizacionPendiente[];
      },
      'Sin conexión y sin valorizaciones pendientes guardadas.'
    );
  }

  async listAlquileresPendientes(): Promise<AlquilerPendiente[]> {
    return this.cache.readThrough(
      CACHE.alquileres,
      async () => {
        const { data, error } = await this.supabase.client
          .from('valorizaciones_alquiler')
          .select('*')
          .eq('estado', 'APROBADA')
          .is('deleted_at', null)
          .order('fecha_emision', { ascending: false });
        if (error) throw error;
        return (data ?? []) as unknown as AlquilerPendiente[];
      },
      'Sin conexión y sin alquileres pendientes guardados.'
    );
  }

  async listHitosPendientes(): Promise<HitoPendiente[]> {
    return this.cache.readThrough(
      CACHE.hitos,
      async () => {
        const { data: hitos, error } = await this.supabase.client
          .from('payment_milestones')
          .select('id, contract_id, description, amount, due_date')
          .eq('status', 'pendiente')
          .order('due_date', { ascending: true });
        if (error) throw error;
        const hitoIds = (hitos ?? []).map(row => String(row.id));
        const { data: facturados, error: facturadoError } = hitoIds.length > 0
          ? await this.supabase.client
              .from('comprobantes')
              .select('origen_id')
              .eq('origen', 'HITO')
              .neq('estado', 'ANULADA')
              .in('origen_id', hitoIds)
          : { data: [], error: null };
        if (facturadoError) throw facturadoError;
        const facturadoSet = new Set((facturados ?? []).map(row => String(row.origen_id)));
        const pendientes = (hitos ?? []).filter(row => !facturadoSet.has(String(row.id)));

        const contractIds = [...new Set(pendientes.map(row => row.contract_id).filter(Boolean))];
        if (contractIds.length === 0) return [];

        const { data: contracts, error: contractError } = await this.supabase.client
          .from('contracts')
          .select('id, contract_number, client_id')
          .in('id', contractIds);
        if (contractError) throw contractError;

        const clientIds = [...new Set((contracts ?? []).map(row => row.client_id).filter(Boolean))];
        const { data: clients, error: clientError } = clientIds.length > 0
          ? await this.supabase.client
              .from('clients')
              .select('id, client_type, full_name, company_name')
              .in('id', clientIds)
          : { data: [], error: null };
        if (clientError) throw clientError;

        const contractMap = new Map((contracts ?? []).map(row => [row.id, row]));
        const clientMap = new Map((clients ?? []).map(row => [row.id, row]));
        return pendientes.map(row => {
          const contract = contractMap.get(row.contract_id);
          const client = contract ? clientMap.get(contract.client_id) : null;
          const clientName = client?.client_type === 'empresa'
            ? client.company_name || client.full_name
            : client?.full_name;
          return {
            id: String(row.id),
            contract_id: String(row.contract_id),
            contract_number: contract?.contract_number ?? 'Contrato',
            cliente_id: String(contract?.client_id ?? ''),
            cliente_nombre: clientName ?? 'Cliente sin ficha',
            descripcion: String(row.description),
            monto: Number(row.amount) || 0,
            fecha_vencimiento: row.due_date ?? null
          };
        });
      },
      'Sin conexión y sin hitos de pago guardados.'
    );
  }

  async crearDesdeHito(hito: HitoPendiente, tipo: 'FACTURA' | 'BOLETA', serie: string): Promise<string> {
    this.connectivity.assertOnline('Emitir un hito de contrato requiere conexión.');
    const { data: existing, error: existingError } = await this.supabase.client
      .from('comprobantes')
      .select('id')
      .eq('origen', 'HITO')
      .eq('origen_id', hito.id)
      .neq('estado', 'ANULADA')
      .limit(1)
      .maybeSingle();
    if (existingError) throw existingError;
    if (existing) throw new Error('El hito ya tiene un comprobante activo.');
    const total = Number(hito.monto) || 0;
    const split = splitIgvCents(Math.round(total * 100));
    const subtotal = split.subtotalCents / 100;
    const igv = split.igvCents / 100;
    return this.crearComprobante({
      tipo,
      origen: 'HITO',
      origen_id: hito.id,
      cliente_id: hito.cliente_id,
      obra_id: null,
      valorizacion_id: null,
      valorizacion_alquiler_id: null,
      nota_referencia_id: null,
      serie,
      fecha_emision: today(),
      fecha_vencimiento: hito.fecha_vencimiento,
      moneda: 'PEN',
      subtotal,
      igv,
      total,
      detraccion_codigo: null,
      detraccion_pct: 0,
      detraccion_monto: 0,
      retencion_pct: 0,
      retencion_monto: 0,
      neto_pagar: total,
      observacion: `Hito ${hito.contract_number}: ${hito.descripcion}`,
      items: [{
        descripcion: `${hito.contract_number} · ${hito.descripcion}`,
        unidad: 'UND',
        cantidad: 1,
        precio_unitario: subtotal
      }]
    });
  }

  async getConfiguracionFacturacion(): Promise<ConfiguracionFacturacion | null> {
    return this.cache.readThrough(
      CACHE.config,
      async () => {
        const { data, error } = await this.supabase.client
          .from('configuracion_facturacion')
          .select('*')
          .eq('id', 1)
          .maybeSingle();
        if (error) throw error;
        return (data as unknown as ConfiguracionFacturacion | null) ?? null;
      },
      'Sin conexión y sin configuración de facturación guardada.'
    );
  }

  async saveConfiguracion(draft: Partial<ConfiguracionFacturacion>): Promise<void> {
    const { error } = await this.supabase.client
      .from('configuracion_facturacion')
      .update({ ...draft, device_id: deviceId() })
      .eq('id', 1);
    if (error) throw error;
    await this.cache.invalidate([CACHE.config]);
  }

  async listDetracciones(): Promise<DetraccionTipo[]> {
    const { data, error } = await this.supabase.client
      .from('detraccion_tipos')
      .select('*')
      .eq('activo', true)
      .is('deleted_at', null)
      .order('codigo', { ascending: true });
    if (error) throw error;
    return (data ?? []) as unknown as DetraccionTipo[];
  }

  async uploadCajaFile(cajaId: string, file: File): Promise<string> {
    this.connectivity.assertOnline('Subir comprobantes requiere conexión.');
    const safeName = file.name
      .normalize('NFD')
      .replace(/[̀-ͯ]/g, '')
      .replace(/[^a-zA-Z0-9._-]/g, '_');
    const path = `${cajaId}/${newId()}-${safeName}`;
    const upload = await this.supabase.client.storage
      .from('caja-chica')
      .upload(path, file, { upsert: false, contentType: file.type || undefined });
    if (upload.error) throw upload.error;
    return path;
  }

  async signedUrl(bucket: 'comprobantes' | 'caja-chica', path: string, expiresIn = 3600): Promise<string> {
    const { data, error } = await this.supabase.client.storage
      .from(bucket)
      .createSignedUrl(path, expiresIn);
    if (error) throw error;
    return data.signedUrl;
  }

  // ---------------------------------------------------------------------------
  // Comprobantes y cobranzas
  // ---------------------------------------------------------------------------

  async listComprobantes(): Promise<Comprobante[]> {
    return this.cache.readThrough(
      CACHE.comprobantes,
      async () => {
        const { data, error } = await this.supabase.client
          .from('comprobantes')
          .select(COMPROBANTE_SELECT)
          .is('deleted_at', null)
          .order('fecha_emision', { ascending: false })
          .order('created_at', { ascending: false });
        if (error) throw error;
        return (data ?? []) as unknown as Comprobante[];
      },
      'Sin conexión y sin comprobantes guardados.'
    );
  }

  async listCuentasPorCobrar(): Promise<CuentaPorCobrar[]> {
    return this.cache.readThrough(
      CACHE.cxc,
      async () => {
        const { data, error } = await this.supabase.client
          .from('vw_cuentas_por_cobrar')
          .select('*')
          .order('fecha_emision', { ascending: false });
        if (error) throw error;
        return (data ?? []) as unknown as CuentaPorCobrar[];
      },
      'Sin conexión y sin cuentas por cobrar guardadas.'
    );
  }

  async listCobros(comprobanteId: string): Promise<Cobro[]> {
    const { data, error } = await this.supabase.client
      .from('cobros_comprobante')
      .select('*')
      .eq('comprobante_id', comprobanteId)
      .is('deleted_at', null)
      .order('fecha', { ascending: false });
    if (error) throw error;
    return (data ?? []) as unknown as Cobro[];
  }

  async listConstancias(comprobanteId: string): Promise<ConstanciaDetraccion[]> {
    const { data, error } = await this.supabase.client
      .from('constancias_detraccion')
      .select('*')
      .eq('comprobante_id', comprobanteId)
      .is('deleted_at', null)
      .order('fecha', { ascending: false });
    if (error) throw error;
    return (data ?? []) as unknown as ConstanciaDetraccion[];
  }

  async crearComprobante(draft: ComprobanteDraft): Promise<string> {
    const id = newId();
    const online = this.connectivity.online();
    const payload: Record<string, unknown> = {
      id,
      tipo: draft.tipo,
      origen: draft.origen,
      origen_id: draft.origen_id ?? null,
      cliente_id: draft.cliente_id,
      obra_id: draft.obra_id ?? null,
      valorizacion_id: draft.valorizacion_id ?? null,
      valorizacion_alquiler_id: draft.valorizacion_alquiler_id ?? null,
      nota_referencia_id: draft.nota_referencia_id ?? null,
      serie: draft.serie,
      numero: null,
      correlativo: null,
      fecha_emision: draft.fecha_emision || today(),
      fecha_vencimiento: draft.fecha_vencimiento ?? null,
      moneda: draft.moneda || 'PEN',
      subtotal: draft.subtotal,
      igv: draft.igv,
      total: draft.total,
      detraccion_codigo: draft.detraccion_codigo ?? null,
      detraccion_pct: draft.detraccion_pct,
      detraccion_monto: draft.detraccion_monto,
      retencion_pct: draft.retencion_pct,
      retencion_monto: draft.retencion_monto,
      neto_pagar: draft.neto_pagar,
      estado: 'PENDIENTE_EMISION',
      observacion: draft.observacion ?? null,
      created_by: this.auth.currentStaff()?.id ?? null,
      device_id: deviceId(),
      sync_status: online ? 'SINCRONIZADO' : 'PENDIENTE',
      version: 1
    };

    await this.queue.flush();

    if (online) {
      const { error } = await this.supabase.client.from('comprobantes').insert(payload);
      if (error && !isOfflineLike(error)) throw error;
      if (error) this.connectivity.markOffline();

      if (!error) {
        const items = draft.items.map((item, index) => ({
          id: newId(),
          comprobante_id: id,
          orden: index + 1,
          descripcion: item.descripcion,
          unidad: item.unidad || 'UND',
          cantidad: item.cantidad,
          precio_unitario: item.precio_unitario,
          partida_id: item.partida_id ?? null,
          created_by: this.auth.currentStaff()?.id ?? null
        }));
        if (items.length > 0) {
          const itemsResult = await this.supabase.client.from('comprobante_items').insert(items);
          if (itemsResult.error) throw itemsResult.error;
        }
        await this.cache.invalidate([CACHE.comprobantes, CACHE.cxc, CACHE.dashboard]);
        return id;
      }
    }

    await this.queue.enqueue({
      label: `Comprobante ${draft.serie}`,
      table: 'comprobantes',
      action: 'insert',
      payload,
      invalidate: [CACHE.comprobantes, CACHE.cxc, CACHE.dashboard]
    });

    for (const [index, item] of draft.items.entries()) {
      await this.queue.enqueue({
        label: `Ítem de comprobante ${draft.serie}`,
        table: 'comprobante_items',
        action: 'insert',
        payload: {
          id: newId(),
          comprobante_id: id,
          orden: index + 1,
          descripcion: item.descripcion,
          unidad: item.unidad || 'UND',
          cantidad: item.cantidad,
          precio_unitario: item.precio_unitario,
          partida_id: item.partida_id ?? null,
          created_by: this.auth.currentStaff()?.id ?? null
        },
        invalidate: [CACHE.comprobantes]
      });
    }

    const optimistic: Comprobante = {
      id,
      tipo: draft.tipo,
      origen: draft.origen,
      origen_id: draft.origen_id ?? null,
      cliente_id: draft.cliente_id,
      obra_id: draft.obra_id ?? null,
      valorizacion_id: draft.valorizacion_id ?? null,
      valorizacion_alquiler_id: draft.valorizacion_alquiler_id ?? null,
      nota_referencia_id: draft.nota_referencia_id ?? null,
      serie: draft.serie,
      numero: null,
      correlativo: null,
      fecha_emision: draft.fecha_emision || today(),
      fecha_vencimiento: draft.fecha_vencimiento ?? null,
      moneda: draft.moneda || 'PEN',
      subtotal: draft.subtotal,
      igv: draft.igv,
      total: draft.total,
      detraccion_codigo: draft.detraccion_codigo ?? null,
      detraccion_pct: draft.detraccion_pct,
      detraccion_monto: draft.detraccion_monto,
      retencion_pct: draft.retencion_pct,
      retencion_monto: draft.retencion_monto,
      neto_pagar: draft.neto_pagar,
      estado: 'PENDIENTE_EMISION',
      proveedor_fe: 'SIMULADO',
      xml_path: null,
      cdr_path: null,
      pdf_path: null,
      hash_cpe: null,
      emitido_en: null,
      motivo_anulacion: null,
      anulado_en: null,
      observacion: draft.observacion ?? null,
      created_at: new Date().toISOString(),
      items: draft.items.map((item, index) => ({
        ...item,
        id: newId(),
        comprobante_id: id,
        orden: index + 1,
        subtotal: item.cantidad * item.precio_unitario
      }))
    };
    await this.cache.patch<Comprobante[]>(CACHE.comprobantes, current => [optimistic, ...(current ?? [])]);
    return id;
  }

  async crearDesdeValorizacion(
    valorizacionId: number,
    tipo: 'FACTURA' | 'BOLETA',
    serie: string
  ): Promise<string> {
    this.connectivity.assertOnline('Emitir una valorización requiere conexión.');
    const { data, error } = await this.supabase.client.rpc('crear_comprobante_desde_valorizacion', {
      p_valorizacion_id: valorizacionId,
      p_tipo: tipo,
      p_serie: serie
    });
    if (error) throw error;
    await this.cache.invalidate([
      CACHE.comprobantes, CACHE.cxc, CACHE.valorizaciones, CACHE.rentabilidad, CACHE.dashboard
    ]);
    return String(data);
  }

  async crearDesdeAlquiler(
    valorizacionId: number,
    tipo: 'FACTURA' | 'BOLETA',
    serie: string
  ): Promise<string> {
    this.connectivity.assertOnline('Emitir un alquiler requiere conexión.');
    const { data, error } = await this.supabase.client.rpc('crear_comprobante_desde_alquiler', {
      p_valorizacion_id: valorizacionId,
      p_tipo: tipo,
      p_serie: serie
    });
    if (error) throw error;
    await this.cache.invalidate([
      CACHE.comprobantes, CACHE.cxc, CACHE.alquileres, CACHE.rentabilidad, CACHE.dashboard
    ]);
    return String(data);
  }

  async emitirComprobante(id: string): Promise<void> {
    this.connectivity.assertOnline('La emisión electrónica requiere conexión.');
    const { data, error } = await this.supabase.client.functions.invoke('emitir-comprobante', {
      body: { comprobante_id: id }
    });
    if (error) throw error;
    const result = data as { ok?: boolean; error?: string } | null;
    if (result && result.ok === false) {
      throw new Error(result.error || 'El proveedor de facturación rechazó el comprobante.');
    }
    await this.cache.invalidate([
      CACHE.comprobantes, CACHE.cxc, CACHE.valorizaciones, CACHE.alquileres, CACHE.rentabilidad, CACHE.dashboard
    ]);
  }

  async emitirPendientes(): Promise<{ emitidos: number; fallidos: number }> {
    if (!this.connectivity.online()) return { emitidos: 0, fallidos: 0 };
    const comprobantes = await this.listComprobantes();
    const pendientes = comprobantes.filter(row => row.estado === 'PENDIENTE_EMISION');
    let emitidos = 0;
    let fallidos = 0;
    for (const row of pendientes) {
      try {
        await this.emitirComprobante(row.id);
        emitidos++;
      } catch {
        fallidos++;
      }
    }
    return { emitidos, fallidos };
  }

  async registrarCobro(draft: CobroDraft): Promise<string> {
    this.connectivity.assertOnline('Registrar un cobro requiere conexión.');
    const { data, error } = await this.supabase.client.rpc('registrar_cobro_comprobante', {
      p_comprobante_id: draft.comprobante_id,
      p_monto: draft.monto,
      p_fecha: draft.fecha || today(),
      p_medio_pago: draft.medio_pago,
      p_referencia: draft.referencia ?? null
    });
    if (error) throw error;
    await this.cache.invalidate([CACHE.comprobantes, CACHE.cxc, CACHE.dashboard]);
    return String(data);
  }

  async registrarConstancia(draft: Omit<ConstanciaDetraccion, 'id' | 'estado'>): Promise<void> {
    const { error } = await this.supabase.client.from('constancias_detraccion').insert({
      ...draft,
      device_id: deviceId()
    });
    if (error) throw error;
    await this.cache.invalidate([CACHE.comprobantes, CACHE.cxc]);
  }

  async anularComprobante(id: string, motivo: string): Promise<void> {
    this.connectivity.assertOnline('Anular un comprobante requiere conexión.');
    const { error } = await this.supabase.client.rpc('anular_comprobante', {
      p_comprobante_id: id,
      p_motivo: motivo
    });
    if (error) throw error;
    await this.cache.invalidate([
      CACHE.comprobantes, CACHE.cxc, CACHE.valorizaciones, CACHE.alquileres, CACHE.rentabilidad, CACHE.dashboard
    ]);
  }

  async crearNotaCredito(comprobanteId: string, motivo: string, serie: string): Promise<string> {
    this.connectivity.assertOnline('Emitir una nota de crédito requiere conexión.');
    const { data, error } = await this.supabase.client.rpc('crear_nota_credito', {
      p_comprobante_id: comprobanteId,
      p_motivo: motivo,
      p_serie: serie
    });
    if (error) throw error;
    await this.cache.invalidate([CACHE.comprobantes, CACHE.cxc, CACHE.dashboard]);
    return String(data);
  }

  // ---------------------------------------------------------------------------
  // Cuentas por pagar y pagos
  // ---------------------------------------------------------------------------

  async listCuentasPorPagar(): Promise<CuentaPorPagar[]> {
    return this.cache.readThrough(
      CACHE.cxp,
      async () => {
        const { data, error } = await this.supabase.client
          .from('vw_cuentas_por_pagar')
          .select('*')
          .order('fecha_emision', { ascending: false });
        if (error) throw error;
        return (data ?? []) as unknown as CuentaPorPagar[];
      },
      'Sin conexión y sin cuentas por pagar guardadas.'
    );
  }

  async listPagos(cuentaId: string): Promise<PagoCuenta[]> {
    const { data, error } = await this.supabase.client
      .from('pagos_cuenta_pagar')
      .select('*')
      .eq('cuenta_por_pagar_id', cuentaId)
      .is('deleted_at', null)
      .order('fecha_pago', { ascending: false, nullsFirst: false });
    if (error) throw error;
    return (data ?? []) as unknown as PagoCuenta[];
  }

  async crearCuentaPorPagar(draft: {
    proveedor_id: string;
    obra_id?: number | null;
    origen: string;
    origen_id: string;
    numero_factura?: string | null;
    fecha_emision: string;
    fecha_vencimiento?: string | null;
    fecha_programada_pago?: string | null;
    moneda: string;
    subtotal: number;
    igv: number;
    total: number;
    detraccion: number;
    neto_pagar: number;
    observacion?: string | null;
  }): Promise<string> {
    const id = newId();
    const online = this.connectivity.online();
    const payload: Record<string, unknown> = {
      id,
      ...draft,
      estado: 'PENDIENTE',
      created_by: this.auth.currentStaff()?.id ?? null,
      device_id: deviceId(),
      sync_status: online ? 'SINCRONIZADO' : 'PENDIENTE',
      version: 1
    };
    await this.queue.flush();
    if (online) {
      const { error } = await this.supabase.client.from('cuentas_por_pagar').insert(payload);
      if (!error) {
        await this.cache.invalidate([CACHE.cxp, CACHE.dashboard]);
        return id;
      }
      if (!isOfflineLike(error)) throw error;
      this.connectivity.markOffline();
    }
    await this.queue.enqueue({
      label: 'Cuenta por pagar',
      table: 'cuentas_por_pagar',
      action: 'insert',
      payload,
      invalidate: [CACHE.cxp, CACHE.dashboard]
    });
    return id;
  }

  async programarPago(draft: PagoCuentaDraft): Promise<string> {
    const id = newId();
    const online = this.connectivity.online();
    const payload: Record<string, unknown> = {
      id,
      cuenta_por_pagar_id: draft.cuenta_por_pagar_id,
      fecha_programada: draft.fecha_programada ?? null,
      fecha_pago: draft.fecha_pago ?? null,
      monto: draft.monto,
      medio_pago: draft.medio_pago,
      referencia: draft.referencia ?? null,
      observacion: draft.observacion ?? null,
      estado: 'PROGRAMADO',
      created_by: this.auth.currentStaff()?.id ?? null,
      device_id: deviceId(),
      sync_status: online ? 'SINCRONIZADO' : 'PENDIENTE',
      version: 1
    };
    await this.queue.flush();
    if (online) {
      const { error } = await this.supabase.client.from('pagos_cuenta_pagar').insert(payload);
      if (!error) {
        await this.cache.invalidate([CACHE.cxp, CACHE.dashboard]);
        return id;
      }
      if (!isOfflineLike(error)) throw error;
      this.connectivity.markOffline();
    }
    await this.queue.enqueue({
      label: 'Programación de pago',
      table: 'pagos_cuenta_pagar',
      action: 'insert',
      payload,
      invalidate: [CACHE.cxp, CACHE.dashboard]
    });
    return id;
  }

  async registrarPago(draft: PagoCuentaDraft): Promise<string> {
    this.connectivity.assertOnline('Registrar un pago requiere conexión.');
    const { data, error } = await this.supabase.client.rpc('registrar_pago_cuenta_pagar', {
      p_cuenta_id: draft.cuenta_por_pagar_id,
      p_monto: draft.monto,
      p_fecha: draft.fecha_pago || today(),
      p_medio_pago: draft.medio_pago,
      p_referencia: draft.referencia ?? null
    });
    if (error) throw error;
    await this.cache.invalidate([CACHE.cxp, CACHE.dashboard]);
    return String(data);
  }

  // ---------------------------------------------------------------------------
  // Caja chica
  // ---------------------------------------------------------------------------

  async listCajasChicas(): Promise<CajaChica[]> {
    return this.cache.readThrough(
      CACHE.cajas,
      async () => {
        const { data, error } = await this.supabase.client
          .from('vw_caja_chica_resumen')
          .select('*')
          .order('obra', { ascending: true });
        if (error) throw error;
        return (data ?? []) as unknown as CajaChica[];
      },
      'Sin conexión y sin cajas chicas guardadas.'
    );
  }

  async listMovimientos(cajaId: string): Promise<CajaChicaMovimiento[]> {
    return this.cache.readThrough(
      `finanzas:caja:${cajaId}:movimientos`,
      async () => {
        const { data, error } = await this.supabase.client
          .from('caja_chica_movimientos')
          .select('*')
          .eq('caja_id', cajaId)
          .is('deleted_at', null)
          .order('fecha', { ascending: false })
          .order('created_at', { ascending: false });
        if (error) throw error;
        return (data ?? []) as unknown as CajaChicaMovimiento[];
      },
      'Sin conexión y sin movimientos de caja chica guardados.'
    );
  }

  async listRendiciones(cajaId: string): Promise<CajaChicaRendicion[]> {
    const { data, error } = await this.supabase.client
      .from('caja_chica_rendiciones')
      .select('*')
      .eq('caja_id', cajaId)
      .is('deleted_at', null)
      .order('periodo_fin', { ascending: false });
    if (error) throw error;
    return (data ?? []) as unknown as CajaChicaRendicion[];
  }

  async crearCaja(draft: CajaChicaDraft): Promise<string> {
    const id = newId();
    const online = this.connectivity.online();
    const payload: Record<string, unknown> = {
      id,
      ...draft,
      created_by: this.auth.currentStaff()?.id ?? null,
      device_id: deviceId(),
      sync_status: online ? 'SINCRONIZADO' : 'PENDIENTE',
      version: 1
    };
    await this.queue.flush();
    if (online) {
      const { error } = await this.supabase.client.from('cajas_chicas').insert(payload);
      if (!error) {
        await this.cache.invalidate([CACHE.cajas, CACHE.dashboard]);
        return id;
      }
      if (!isOfflineLike(error)) throw error;
      this.connectivity.markOffline();
    }
    await this.queue.enqueue({
      label: 'Caja chica',
      table: 'cajas_chicas',
      action: 'insert',
      payload,
      invalidate: [CACHE.cajas, CACHE.dashboard]
    });
    return id;
  }

  async crearGasto(draft: GastoCajaDraft): Promise<string> {
    const id = newId();
    const online = this.connectivity.online();
    const payload: Record<string, unknown> = {
      id,
      ...draft,
      created_by: this.auth.currentStaff()?.id ?? null,
      device_id: deviceId(),
      sync_status: online ? 'SINCRONIZADO' : 'PENDIENTE',
      version: 1
    };
    await this.queue.flush();
    if (online) {
      const { error } = await this.supabase.client.from('caja_chica_movimientos').insert(payload);
      if (!error) {
        await this.cache.invalidate([`finanzas:caja:${draft.caja_id}:movimientos`, CACHE.cajas, CACHE.rentabilidad]);
        return id;
      }
      if (!isOfflineLike(error)) throw error;
      this.connectivity.markOffline();
    }
    await this.queue.enqueue({
      label: 'Gasto de caja chica',
      table: 'caja_chica_movimientos',
      action: 'insert',
      payload,
      invalidate: [`finanzas:caja:${draft.caja_id}:movimientos`, CACHE.cajas, CACHE.rentabilidad]
    });
    return id;
  }

  async enviarGasto(id: string, cajaId: string): Promise<void> {
    await this.updateCached<CajaChicaMovimiento>(
      'caja_chica_movimientos',
      { estado: 'EN_REVISION' },
      [{ column: 'id', value: id }],
      `finanzas:caja:${cajaId}:movimientos`,
      'Enviar gasto de caja chica a revisión',
      [`finanzas:caja:${cajaId}:movimientos`, CACHE.cajas]
    );
  }

  async anularGasto(id: string, cajaId: string): Promise<void> {
    await this.updateCached<CajaChicaMovimiento>(
      'caja_chica_movimientos',
      { estado: 'ANULADO' },
      [{ column: 'id', value: id }],
      `finanzas:caja:${cajaId}:movimientos`,
      'Anular gasto de caja chica',
      [`finanzas:caja:${cajaId}:movimientos`, CACHE.cajas, CACHE.rentabilidad]
    );
  }

  async aprobarGasto(id: string, cajaId: string): Promise<void> {
    this.connectivity.assertOnline('Aprobar un gasto requiere conexión.');
    const { error } = await this.supabase.client.rpc('aprobar_gasto_caja_chica', {
      p_movimiento_id: id,
      p_observacion: null
    });
    if (error) throw error;
    await this.cache.invalidate([
      `finanzas:caja:${cajaId}:movimientos`, CACHE.cajas, CACHE.rentabilidad, CACHE.dashboard
    ]);
  }

  async crearRendicion(draft: RendicionDraft): Promise<string> {
    this.connectivity.assertOnline('Rendir caja chica requiere conexión.');
    const { data, error } = await this.supabase.client.rpc('crear_rendicion_caja_chica', {
      p_caja_id: draft.caja_id,
      p_periodo_inicio: draft.periodo_inicio,
      p_periodo_fin: draft.periodo_fin,
      p_monto_reposicion: draft.monto_reposicion ?? null
    });
    if (error) throw error;
    await this.cache.invalidate([CACHE.cajas, CACHE.dashboard]);
    return String(data);
  }

  async aprobarRendicion(id: string): Promise<void> {
    this.connectivity.assertOnline('Aprobar una rendición requiere conexión.');
    const { error } = await this.supabase.client.rpc('aprobar_rendicion_caja_chica', {
      p_rendicion_id: id,
      p_observacion: null
    });
    if (error) throw error;
    await this.cache.invalidate([CACHE.cajas, CACHE.rentabilidad, CACHE.dashboard]);
  }

  // ---------------------------------------------------------------------------
  // Impuestos, rentabilidad y dashboard
  // ---------------------------------------------------------------------------

  async listIgvMensual(): Promise<IgvMensual[]> {
    return this.cache.readThrough(
      CACHE.igv,
      async () => {
        const { data, error } = await this.supabase.client
          .from('vw_igv_mensual')
          .select('*');
        if (error) throw error;
        return (data ?? []) as unknown as IgvMensual[];
      },
      'Sin conexión y sin resumen de IGV guardado.'
    );
  }

  async listSencicoMensual(): Promise<SencicoMensual[]> {
    return this.cache.readThrough(
      CACHE.sencico,
      async () => {
        const { data, error } = await this.supabase.client
          .from('vw_sencico_mensual')
          .select('*');
        if (error) throw error;
        return (data ?? []) as unknown as SencicoMensual[];
      },
      'Sin conexión y sin resumen de SENCICO guardado.'
    );
  }

  async listRentabilidad(): Promise<RentabilidadObra[]> {
    return this.cache.readThrough(
      CACHE.rentabilidad,
      async () => {
        const { data, error } = await this.supabase.client
          .from('vw_rentabilidad_obra')
          .select('*')
          .order('title', { ascending: true });
        if (error) throw error;
        return (data ?? []) as unknown as RentabilidadObra[];
      },
      'Sin conexión y sin rentabilidad guardada.'
    );
  }

  async getDashboardFinanzas(): Promise<DashboardFinanzas | null> {
    return this.cache.readThrough(
      CACHE.dashboard,
      async () => {
        const { data, error } = await this.supabase.client
          .from('vw_dashboard_finanzas')
          .select('*')
          .maybeSingle();
        if (error) throw error;
        if (!data) return null;
        const row = data as unknown as DashboardFinanzas;
        return {
          aprobaciones_pendientes: numberOrZero(row.aprobaciones_pendientes),
          obras_atrasadas: numberOrZero(row.obras_atrasadas),
          cobros_mes: numberOrZero(row.cobros_mes),
          pagos_mes: numberOrZero(row.pagos_mes),
          cxc_vencidas: numberOrZero(row.cxc_vencidas),
          equipos_disponibles: numberOrZero(row.equipos_disponibles),
          documentos_por_vencer: numberOrZero(row.documentos_por_vencer),
          comprobantes_por_emitir: numberOrZero(row.comprobantes_por_emitir),
          garantias_por_vencer: numberOrZero(row.garantias_por_vencer)
        };
      },
      'Sin conexión y sin resumen financiero guardado.'
    );
  }

  async listPartesPendientesHoy(): Promise<number> {
    const { count, error } = await this.supabase.client
      .from('partes_diarios')
      .select('id', { count: 'exact', head: true })
      .eq('fecha', today())
      .in('estado', ['BORRADOR', 'ENVIADO']);
    if (error) return 0;
    return count ?? 0;
  }

  async listOrdenesCompraPendientes(): Promise<number> {
    const { count, error } = await this.supabase.client
      .from('ordenes_compra')
      .select('id', { count: 'exact', head: true })
      .in('estado', ['EMITIDA', 'RECIBIDA_PARCIAL'])
      .is('deleted_at', null);
    if (error) return 0;
    return count ?? 0;
  }

  async listRequerimientosPendientes(): Promise<number> {
    const { count, error } = await this.supabase.client
      .from('requerimientos')
      .select('id', { count: 'exact', head: true })
      .in('estado', ['EN_REVISION', 'APROBADO'])
      .is('deleted_at', null);
    if (error) return 0;
    return count ?? 0;
  }

  async listStockBajoMinimo(): Promise<number> {
    const { count, error } = await this.supabase.client
      .from('vw_stock_minimo')
      .select('insumo_id', { count: 'exact', head: true })
      .in('nivel', ['CRITICO', 'REPONER']);
    if (error) return 0;
    return count ?? 0;
  }

  // ---------------------------------------------------------------------------
  // Helpers
  // ---------------------------------------------------------------------------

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

  /** Utilidad para pantallas que necesitan el saldo vigente de un comprobante. */
  async saldoComprobante(id: string): Promise<number> {
    const rows = await this.listCuentasPorCobrar();
    return numberOrZero(rows.find(row => row.id === id)?.saldo);
  }

  /** Utilidad para pantallas que necesitan el saldo vigente de una cuenta por pagar. */
  async saldoCuentaPorPagar(id: string): Promise<number> {
    const rows = await this.listCuentasPorPagar();
    return numberOrZero(rows.find(row => row.id === id)?.saldo);
  }

  estadoLabel(estado: ComprobanteEstado): string {
    const labels: Record<ComprobanteEstado, string> = {
      PENDIENTE_EMISION: 'Pendiente de emisión',
      EMITIDA: 'Emitida',
      OBSERVADA: 'Observada',
      RECHAZADA: 'Rechazada',
      ANULADA: 'Anulada'
    };
    return labels[estado] ?? estado;
  }
}
