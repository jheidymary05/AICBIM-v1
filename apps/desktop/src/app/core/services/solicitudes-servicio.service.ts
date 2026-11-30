import { Injectable, inject } from '@angular/core';
import { AuthService } from './auth.service';
import { ConnectivityService } from './connectivity.service';
import { OfflineCacheService } from './offline-cache.service';
import { SupabaseService } from './supabase.service';
import {
  SolicitudArchivo,
  SolicitudServicio,
  SolicitudServicioCliente,
  SolicitudServicioDraft,
  SolicitudServicioPrecio
} from '../models/solicitud-servicio.model';
import { newId } from '../ui/id';

const SELECT = `
  *,
  cliente:clients(id, client_type, full_name, company_name, document_type, document_number),
  ingeniero:staff_profiles(id, full_name, role)
`;

const CACHE_KEYS = [
  'solicitudes:list',
  'quotations:list',
  'clients:list',
  'contracts:list',
  'projects:list',
  'projects:refs'
];

@Injectable({ providedIn: 'root' })
export class SolicitudesServicioService {
  private readonly supabase = inject(SupabaseService);
  private readonly cache = inject(OfflineCacheService);
  private readonly connectivity = inject(ConnectivityService);
  private readonly auth = inject(AuthService);

  async list(): Promise<SolicitudServicio[]> {
    return this.cache.readThrough(
      'solicitudes:list',
      async () => {
        const { data, error } = await this.supabase.client
          .from('solicitudes_servicio')
          .select(SELECT)
          .order('created_at', { ascending: false });
        if (error) throw error;
        return (data ?? []) as unknown as SolicitudServicio[];
      },
      'Sin conexión y sin solicitudes guardadas todavía. Conéctate para hacer la primera carga.'
    );
  }

  async listClients(): Promise<Array<SolicitudServicioCliente & { id: string }>> {
    const { data, error } = await this.supabase.client
      .from('clients')
      .select('id, client_type, full_name, company_name, document_type, document_number')
      .order('company_name', { ascending: true });
    if (error) throw error;
    return (data ?? []) as Array<SolicitudServicioCliente & { id: string }>;
  }

  async listEngineers(): Promise<Array<{ id: string; full_name: string | null; role: string | null }>> {
    const { data, error } = await this.supabase.client
      .from('staff_profiles')
      .select('id, full_name, role')
      .in('role', ['admin', 'gerencia', 'coordinador', 'especialista_bim'])
      .order('full_name', { ascending: true });
    if (error) throw error;
    return (data ?? []) as Array<{ id: string; full_name: string | null; role: string | null }>;
  }

  async create(draft: SolicitudServicioDraft): Promise<void> {
    this.connectivity.assertOnline('Registrar una solicitud requiere conexión.');
    const record = {
      ...draft,
      id: newId(),
      estado: 'PENDIENTE_PRECIO',
      moneda: 'PEN',
      origen: 'INTERNO',
      creado_por: this.auth.currentStaff()?.id ?? null,
      created_at: new Date().toISOString(),
      updated_at: new Date().toISOString()
    };
    const { error } = await this.supabase.client
      .from('solicitudes_servicio')
      .insert(record)
      .select('id')
      .single();
    if (error) throw error;
    await this.invalidate();
  }

  async listFiles(solicitudId: string): Promise<SolicitudArchivo[]> {
    const { data, error } = await this.supabase.client
      .from('solicitud_archivos')
      .select('*')
      .eq('solicitud_id', solicitudId)
      .order('created_at', { ascending: true });
    if (error) throw error;
    return (data ?? []) as SolicitudArchivo[];
  }

  async uploadFile(solicitudId: string, file: File): Promise<void> {
    this.connectivity.assertOnline('Subir un archivo requiere conexión.');
    const nombre = file.name.replace(/[^a-zA-Z0-9._-]/g, '_').slice(-120);
    const ruta = `solicitudes/${solicitudId}/${Date.now()}-${newId().slice(0, 8)}-${nombre}`;
    const { error: uploadError } = await this.supabase.client.storage
      .from('entregables')
      .upload(ruta, file, { upsert: false, contentType: file.type || undefined });
    if (uploadError) throw uploadError;
    try {
      const { error } = await this.supabase.client.rpc('registrar_archivo_solicitud', {
        p_solicitud_id: solicitudId,
        p_nombre: nombre,
        p_ruta_storage: ruta,
        p_bucket: 'entregables',
        p_tipo_mime: file.type || null,
        p_tamano: file.size
      });
      if (error) throw error;
    } catch (e) {
      await this.supabase.client.storage.from('entregables').remove([ruta]);
      throw e;
    }
    await this.invalidate();
  }

  async removeFile(archivo: SolicitudArchivo): Promise<void> {
    this.connectivity.assertOnline('Eliminar un archivo requiere conexión.');
    const { error } = await this.supabase.client.rpc('eliminar_archivo_solicitud', {
      p_archivo_id: archivo.id
    });
    if (error) throw error;
    await this.invalidate();
  }

  async fileUrl(archivo: SolicitudArchivo): Promise<string> {
    const { data, error } = await this.supabase.client.storage
      .from(archivo.bucket)
      .createSignedUrl(archivo.ruta_storage, 600);
    if (error) throw error;
    return data.signedUrl;
  }

  async price(id: string, payload: SolicitudServicioPrecio): Promise<void> {
    this.connectivity.assertOnline('Registrar el precio requiere conexión.');
    const { error } = await this.supabase.client.rpc('preciar_solicitud_servicio', {
      p_solicitud_id: id,
      p_precio: payload.precio,
      p_ingeniero_id: payload.ingeniero_id,
      p_observacion: payload.observacion
    });
    if (error) throw error;
    await this.invalidate();
  }

  async approve(id: string, precioFinal: number): Promise<string> {
    this.connectivity.assertOnline('Aprobar el precio requiere conexión.');
    const { data, error } = await this.supabase.client.rpc('aprobar_precio_solicitud_servicio', {
      p_solicitud_id: id,
      p_precio_final: precioFinal
    });
    if (error) throw error;
    await this.invalidate();
    return data as string;
  }

  async publish(id: string, mensaje: string | null): Promise<string> {
    this.connectivity.assertOnline('Publicar la cotización requiere conexión.');
    const { data, error } = await this.supabase.client.rpc('publicar_cotizacion_solicitud', {
      p_solicitud_id: id,
      p_mensaje: mensaje
    });
    if (error) throw error;
    await this.invalidate();
    return data as string;
  }

  async generateContract(
    id: string,
    contractNumber: string,
    coordinatorName: string | null,
    coordinatorPhone: string | null
  ): Promise<string> {
    this.connectivity.assertOnline('Generar el contrato requiere conexión.');
    const { data, error } = await this.supabase.client.rpc('generar_contrato_desde_solicitud', {
      p_solicitud_id: id,
      p_contract_number: contractNumber,
      p_coordinator_name: coordinatorName,
      p_coordinator_phone: coordinatorPhone
    });
    if (error) throw error;
    await this.invalidate();
    return data as string;
  }

  async respond(id: string, acepta: boolean, motivo: string | null): Promise<boolean> {
    this.connectivity.assertOnline('Registrar la respuesta del cliente requiere conexión.');
    const { data, error } = await this.supabase.client.rpc('cliente_responder_solicitud', {
      p_solicitud_id: id,
      p_acepta: acepta,
      p_cliente_id: null,
      p_motivo: motivo
    });
    if (error) throw error;
    await this.invalidate();
    return Boolean(data);
  }

  async respondAsManager(
    id: string,
    clienteId: string,
    acepta: boolean,
    motivo: string | null
  ): Promise<boolean> {
    this.connectivity.assertOnline('Registrar la respuesta del cliente requiere conexión.');
    const { data, error } = await this.supabase.client.rpc('gerente_simular_respuesta_cliente', {
      p_solicitud_id: id,
      p_cliente_id: clienteId,
      p_acepta: acepta,
      p_motivo: motivo
    });
    if (error) throw error;
    await this.invalidate();
    return Boolean(data);
  }

  async reject(id: string, motivo: string): Promise<void> {
    this.connectivity.assertOnline('Rechazar la solicitud requiere conexión.');
    const { error } = await this.supabase.client.rpc('rechazar_solicitud_servicio', {
      p_solicitud_id: id,
      p_motivo: motivo
    });
    if (error) throw error;
    await this.invalidate();
  }

  private async invalidate(): Promise<void> {
    await this.cache.invalidate(CACHE_KEYS);
  }
}
