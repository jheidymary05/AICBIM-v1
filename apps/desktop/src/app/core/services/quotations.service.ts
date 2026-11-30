import { Injectable } from '@angular/core';
import { SupabaseService } from './supabase.service';
import { OfflineCacheService } from './offline-cache.service';
import { OfflineQueueService } from './offline-queue.service';
import { ConnectivityService, isOfflineLike } from './connectivity.service';
import { Quotation, QuotationClient, QuotationDraft } from '../models/quotation.model';
import { errorText } from '../ui/format';
import { newId } from '../ui/id';

const QUOTATION_SELECT = `
  *,
  client:clients(client_type, full_name, company_name, document_type, document_number, phone, email),
  contract:contracts!quotations_contract_id_fkey(contract_number, status, signed_date, total_amount)
`;

const QUOTATION_CACHE_KEYS = [
  'quotations:list',
  'clients:list',
  'clients:refs',
  'projects:list',
  'contracts:list'
];

@Injectable({ providedIn: 'root' })
export class QuotationsService {
  constructor(
    private supabase: SupabaseService,
    private cache: OfflineCacheService,
    private queue: OfflineQueueService,
    private connectivity: ConnectivityService
  ) {}

  /** Todas las cotizaciones, con los datos del cliente y del contrato generado. */
  async list(): Promise<Quotation[]> {
    return this.cache.readThrough(
      'quotations:list',
      () => this.loadList(),
      'Sin conexión y sin cotizaciones guardadas todavía. Conéctate para hacer la primera carga.'
    );
  }

  private async loadList(): Promise<Quotation[]> {
    const { data, error } = await this.supabase.client
      .from('quotations')
      .select(QUOTATION_SELECT)
      .order('created_at', { ascending: false });
    if (error) throw error;
    return (data ?? []) as unknown as Quotation[];
  }

  async latestByContract(contractId: string): Promise<Quotation | null> {
    const { data, error } = await this.supabase.client
      .from('quotations')
      .select(QUOTATION_SELECT)
      .eq('contract_id', contractId)
      .order('created_at', { ascending: false })
      .limit(1)
      .maybeSingle();
    if (error) throw error;
    return (data as unknown as Quotation | null) ?? null;
  }

  /** Clientes disponibles para registrar una cotización en su nombre. */
  async listClients(): Promise<QuotationClient[]> {
    return this.cache.readThrough(
      'clients:refs',
      () => this.loadClients(),
      'Sin conexión y sin clientes guardados todavía. Conéctate para hacer la primera carga.'
    );
  }

  private async loadClients(): Promise<QuotationClient[]> {
    const { data, error } = await this.supabase.client
      .from('clients')
      .select('id, client_type, full_name, company_name, document_type, document_number, phone, email')
      .order('created_at', { ascending: false });
    if (error) throw error;
    return (data ?? []) as QuotationClient[];
  }

  async create(draft: QuotationDraft): Promise<void> {
    const record: Quotation = {
      ...draft,
      id: newId(),
      status: 'en_revision',
      contract_id: null,
      rejection_reason: null,
      created_at: new Date().toISOString()
    };

    await this.queue.flush();
    if (this.connectivity.online()) {
      const { error } = await this.supabase.client
        .from('quotations')
        .insert(record)
        .select('id')
        .single();
      if (!error) {
        await this.invalidateQuotationData();
        return;
      }
      if (!isOfflineLike(error)) throw error;
      this.connectivity.markOffline();
    }

    await this.queue.enqueue({
      label: `Cotización ${record.title}`,
      table: 'quotations',
      action: 'insert',
      payload: record as unknown as Record<string, unknown>,
      invalidate: QUOTATION_CACHE_KEYS
    });

    const clients = await this.cache.peek<QuotationClient[]>('clients:refs');
    const client = clients?.find(row => row.id === record.client_id) ?? null;
    await this.cache.patch<Quotation[]>('quotations:list', current => [
      { ...record, client, contract: null },
      ...(current ?? [])
    ]);
  }

  /** Solo se puede editar mientras siga en revisión. */
  async update(id: string, draft: QuotationDraft): Promise<void> {
    await this.queue.flush();
    if (this.connectivity.online()) {
      const { error } = await this.supabase.client
        .from('quotations')
        .update(draft)
        .eq('id', id)
        .eq('status', 'en_revision')
        .select('id')
        .single();
      if (!error) {
        await this.invalidateQuotationData();
        return;
      }
      if (!isOfflineLike(error)) throw error;
      this.connectivity.markOffline();
    }

    await this.queue.enqueue({
      label: 'Cotización actualizada',
      table: 'quotations',
      action: 'update',
      payload: draft as unknown as Record<string, unknown>,
      filters: [
        { column: 'id', value: id },
        { column: 'status', value: 'en_revision' }
      ],
      invalidate: QUOTATION_CACHE_KEYS
    });
    await this.cache.patch<Quotation[]>('quotations:list', current =>
      (current ?? []).map(item => (item.id === id ? { ...item, ...draft } : item))
    );
  }

  /** Solo se puede eliminar mientras siga en revisión. */
  async remove(id: string): Promise<void> {
    await this.queue.flush();
    if (this.connectivity.online()) {
      const { error } = await this.supabase.client
        .from('quotations')
        .delete()
        .eq('id', id)
        .eq('status', 'en_revision')
        .select('id')
        .single();
      if (!error) {
        await this.invalidateQuotationData();
        return;
      }
      if (!isOfflineLike(error)) throw error;
      this.connectivity.markOffline();
    }

    await this.queue.enqueue({
      label: 'Cotización eliminada',
      table: 'quotations',
      action: 'delete',
      filters: [
        { column: 'id', value: id },
        { column: 'status', value: 'en_revision' }
      ],
      invalidate: QUOTATION_CACHE_KEYS
    });
    await this.cache.patch<Quotation[]>('quotations:list', current =>
      (current ?? []).filter(item => item.id !== id)
    );
  }

  /**
   * Aprueba una cotización con la función `approve_quotation` de la base de datos:
   * en una sola transacción crea el contrato y el proyecto y marca la cotización como aprobada.
   * Devuelve el id del contrato creado.
   */
  async approve(id: string, contractNumber: string, coordinatorName: string, coordinatorPhone: string): Promise<string> {
    this.connectivity.assertOnline('Aprobar una cotización requiere conexión: crea contrato y proyecto en la nube.');
    const { data, error } = await this.supabase.client.rpc('approve_quotation', {
      p_quotation_id: id,
      p_contract_number: contractNumber,
      p_coordinator_name: coordinatorName || null,
      p_coordinator_phone: coordinatorPhone || null
    });
    if (error) throw error;
    await this.invalidateQuotationData();
    return data as string;
  }

  async reject(id: string, reason: string): Promise<void> {
    this.connectivity.assertOnline('Rechazar una cotización requiere conexión a internet.');
    const { error } = await this.supabase.client.rpc('reject_quotation', {
      p_quotation_id: id,
      p_reason: reason || null
    });
    if (error) throw error;
    await this.invalidateQuotationData();
  }

  private async invalidateQuotationData(): Promise<void> {
    await this.cache.invalidate(QUOTATION_CACHE_KEYS);
  }
}

/** Traduce los errores de PostgREST/SQL a mensajes útiles para la pantalla. */
export function quotationErrorText(e: unknown, fallback: string): string {
  const text = errorText(e, fallback);
  if (text.includes('contracts_contract_number_key') || text.includes('duplicate key')) {
    return 'Ese N° de contrato ya existe. Usa otro número.';
  }
  if (text.includes('No autorizado')) {
    return 'Solo Administración y Gerencia pueden aprobar o rechazar cotizaciones.';
  }
  if (text.includes('La solicitud debe estar aceptada')) {
    return 'El cliente debe aceptar la cotización antes de generar el contrato.';
  }
  if (text.includes('No se puede contratar') || text.includes('Cotización no encontrada o ya procesada') || text.includes('already been processed')) {
    return 'La cotización ya fue procesada, rechazada o no está lista para contratarse.';
  }
  if (text.includes('Todo contrato debe nacer') || text.includes('originado en solicitud')) {
    return 'El contrato debe generarse desde una solicitud aceptada o una cotización aprobada.';
  }
  if (text.includes('PGRST116') || text.includes('0 rows') || text.includes('JSON object requested')) {
    return 'La cotización ya no está en revisión. Actualiza la lista.';
  }
  return text;
}
