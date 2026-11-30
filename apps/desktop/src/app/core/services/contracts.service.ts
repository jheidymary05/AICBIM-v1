import { Injectable } from '@angular/core';
import jsPDF from 'jspdf';
import { COMPANY } from '../config/company.config';
import { SupabaseService } from './supabase.service';
import { OfflineCacheService } from './offline-cache.service';
import { OfflineQueueService } from './offline-queue.service';
import { ConnectivityService, isOfflineLike } from './connectivity.service';
import {
  Contract,
  ContractClient,
  ContractDocumentRef,
  ContractDraft,
  ContractLineaNegocio,
  ContractModalidad,
  ContractProjectRef,
  ContractServiceLine
} from '../models/contract.model';
import { Project } from '../models/project.model';
import { displayNameOf } from './clients.service';
import { errorText } from '../ui/format';

const CONTRACT_CACHE_KEYS = [
  'contracts:list',
  'contracts:documents',
  'clients:list',
  'clients:refs',
  'projects:list',
  'projects:refs'
];

const CONTRACT_SELECT = `
  *,
  client:clients(client_type, full_name, company_name, document_type, document_number, phone, email),
  projects:projects(id, project_code, title, status, progress, client_id, contract_id, service_line),
  quotations:quotations!contracts_cotizacion_id_fkey(
    id, title, description, tipo, service_line, servicio_codigo, servicio_nombre,
    servicio_unidad, subtotal, igv, total, moneda, status, estado_comercial
  ),
  solicitud:solicitudes_servicio!contracts_solicitud_id_fkey(
    id, titulo, descripcion, tipo, unidad, cantidad, ubicacion, fecha_deseada,
    precio_aprobado, estado
  )
`;

function comercialDefaults(serviceLine: ContractServiceLine): {
  linea_negocio: ContractLineaNegocio;
  modalidad: ContractModalidad;
} {
  switch (serviceLine) {
    case 'obra': return { linea_negocio: 'OBRA', modalidad: 'PRECIOS_UNITARIOS' };
    case 'alquiler': return { linea_negocio: 'ALQUILER', modalidad: 'ALQUILER' };
    case 'mixto': return { linea_negocio: 'MIXTO', modalidad: 'PRECIOS_UNITARIOS' };
    default: return { linea_negocio: 'BIM', modalidad: 'POR_HORAS' };
  }
}

function normalizeDraft(draft: ContractDraft): ContractDraft {
  const defaults = comercialDefaults(draft.service_line);
  return {
    ...draft,
    linea_negocio: draft.linea_negocio ?? defaults.linea_negocio,
    modalidad: draft.modalidad ?? defaults.modalidad
  };
}

type PdfTone = 'primary' | 'secondary' | 'text' | 'muted' | 'white';

interface PdfTextStyle {
  size?: number;
  bold?: boolean;
  tone?: PdfTone;
  align?: 'left' | 'center' | 'right';
}

const PDF_TONES: Record<PdfTone, [number, number, number]> = {
  primary: [11, 42, 84],
  secondary: [15, 116, 128],
  text: [20, 27, 38],
  muted: [91, 107, 128],
  white: [255, 255, 255]
};

let cachedLogoDataUrl: Promise<string | null> | null = null;

function loadLogoDataUrl(): Promise<string | null> {
  if (!cachedLogoDataUrl) {
    const logoUrl = new URL('assets/logo-aicbim-hd.png', document.baseURI).href;
    cachedLogoDataUrl = fetch(logoUrl)
      .then(response => {
        if (!response.ok) throw new Error('Logo no disponible');
        return response.blob();
      })
      .then(blob => new Promise<string>((resolve, reject) => {
        const reader = new FileReader();
        reader.onload = () => resolve(String(reader.result));
        reader.onerror = () => reject(reader.error);
        reader.readAsDataURL(blob);
      }))
      .catch(() => null);
  }
  return cachedLogoDataUrl;
}

function pdfPlain(value: string | null | undefined): string {
  return (value ?? '')
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
    .replace(/[^\x20-\x7E]/g, ' ')
    .replace(/\s+/g, ' ')
    .trim();
}

function pdfDate(value?: string | null): string {
  if (!value) return 'Por definir';
  const date = value.length === 10 ? new Date(`${value}T00:00:00`) : new Date(value);
  if (Number.isNaN(date.getTime())) return value || 'Por definir';
  return date.toLocaleDateString('es-PE', { day: '2-digit', month: 'long', year: 'numeric' });
}

function pdfMoney(value?: number | null, currency = 'PEN'): string {
  if (value == null) return 'Por definir';
  const symbol = currency === 'PEN' ? 'S/' : currency;
  return `${symbol} ${Number(value).toLocaleString('es-PE', {
    minimumFractionDigits: 2,
    maximumFractionDigits: 2
  })}`;
}

function pdfClientName(contract: Contract): string {
  return displayNameOf(contract.client ?? null) || 'Cliente por confirmar';
}

function pdfClientDocument(contract: Contract): string {
  if (!contract.client?.document_number) return 'Sin documento';
  return `${contract.client.document_type ?? 'DOC'} ${contract.client.document_number}`;
}

function pdfTitle(contract: Contract): string {
  return contract.linea_negocio === 'ALQUILER'
    ? 'CONTRATO DE ALQUILER DE MAQUINARIA'
    : 'CONTRATO DE PRESTACIÓN DE SERVICIOS';
}

function pdfOrigin(contract: Contract): string {
  if (contract.origen === 'SOLICITUD') return 'Solicitud de servicio aprobada';
  if (contract.origen === 'COTIZACION') return 'Cotización aprobada';
  return 'Documento de origen no registrado';
}

function pdfModalidad(contract: Contract): string {
  const labels: Record<string, string> = {
    SUMA_ALZADA: 'Suma alzada',
    PRECIOS_UNITARIOS: 'Precios unitarios',
    POR_HORAS: 'Por horas',
    ALQUILER: 'Alquiler'
  };
  return labels[contract.modalidad ?? ''] ?? 'Por definir';
}

function applyPdfStyle(doc: jsPDF, style: PdfTextStyle = {}): void {
  doc.setFont('helvetica', style.bold ? 'bold' : 'normal');
  doc.setFontSize(style.size ?? 10);
  const tone = PDF_TONES[style.tone ?? 'text'];
  doc.setTextColor(tone[0], tone[1], tone[2]);
}

function paintPdfHeader(doc: jsPDF, logo: string | null): void {
  if (logo) {
    doc.addImage(logo, 'PNG', 18, 11, 25, 23);
  } else {
    doc.setFillColor(...PDF_TONES.primary);
    doc.roundedRect(18, 12, 25, 23, 3, 3, 'F');
    applyPdfStyle(doc, { size: 10, bold: true, tone: 'white', align: 'center' });
    doc.text('AIC BIM', 30.5, 26, { align: 'center' });
  }
  applyPdfStyle(doc, { size: 11, bold: true, tone: 'primary', align: 'right' });
  doc.text(COMPANY.legalName, 192, 16, { align: 'right' });
  applyPdfStyle(doc, { size: 8, tone: 'muted', align: 'right' });
  doc.text(`RUC ${COMPANY.ruc}`, 192, 22, { align: 'right' });
  doc.text(COMPANY.fiscalAddress, 192, 28, { align: 'right' });
  doc.text(COMPANY.taxRegime, 192, 34, { align: 'right' });
  doc.setDrawColor(...PDF_TONES.secondary);
  doc.setLineWidth(0.6);
  doc.line(18, 42, 192, 42);
}

function ensurePdfSpace(doc: jsPDF, logo: string | null, y: number, needed = 10): number {
  if (y + needed <= 268) return y;
  doc.addPage();
  paintPdfHeader(doc, logo);
  return 52;
}

function pdfSection(doc: jsPDF, logo: string | null, y: number, title: string): number {
  const nextY = ensurePdfSpace(doc, logo, y, 16);
  doc.setFillColor(228, 245, 247);
  doc.roundedRect(18, nextY, 174, 9, 2, 2, 'F');
  applyPdfStyle(doc, { size: 10, bold: true, tone: 'primary' });
  doc.text(title, 22, nextY + 6);
  return nextY + 14;
}

function pdfParagraph(
  doc: jsPDF,
  logo: string | null,
  text: string,
  y: number,
  style: PdfTextStyle = {},
  lineHeight = 5.2
): number {
  let currentY = y;
  const lines = doc.splitTextToSize(text || '—', 174) as string[];
  for (const line of lines) {
    currentY = ensurePdfSpace(doc, logo, currentY, lineHeight + 2);
    applyPdfStyle(doc, style);
    doc.text(line, 18, currentY);
    currentY += lineHeight;
  }
  return currentY + 2;
}

function pdfField(
  doc: jsPDF,
  logo: string | null,
  label: string,
  value: string,
  y: number,
  labelWidth = 44
): number {
  const valueLines = doc.splitTextToSize(value || '—', 174 - labelWidth) as string[];
  let currentY = ensurePdfSpace(doc, logo, y, valueLines.length * 5.2 + 3);
  applyPdfStyle(doc, { size: 9, bold: true, tone: 'muted' });
  doc.text(label, 18, currentY);
  applyPdfStyle(doc, { size: 9.5, tone: 'text' });
  doc.text(valueLines[0] ?? '—', 18 + labelWidth, currentY);
  currentY += 5.2;
  for (let index = 1; index < valueLines.length; index += 1) {
    currentY = ensurePdfSpace(doc, logo, currentY, 7);
    doc.text(valueLines[index], 18 + labelWidth, currentY);
    currentY += 5.2;
  }
  return currentY + 1.5;
}

async function buildContractDraftPdf(contract: Contract): Promise<jsPDF> {
  const logo = await loadLogoDataUrl();
  const doc = new jsPDF({ unit: 'mm', format: 'a4' });
  paintPdfHeader(doc, logo);

  doc.setFillColor(...PDF_TONES.primary);
  doc.roundedRect(18, 50, 174, 15, 2, 2, 'F');
  applyPdfStyle(doc, { size: 12, bold: true, tone: 'white', align: 'center' });
  doc.text(pdfTitle(contract), 105, 59.5, { align: 'center' });

  const quote = contract.quotations?.[0] ?? null;
  const solicitud = contract.solicitud ?? null;
  const project = contract.projects?.[0] ?? null;
  const clientName = pdfClientName(contract);
  const currency = quote?.moneda ?? 'PEN';
  const amount = quote?.total ?? contract.total_amount ?? solicitud?.precio_aprobado ?? null;
  const serviceName = quote?.servicio_nombre ?? quote?.title ?? solicitud?.titulo ?? contract.title;
  const approvedDescription = quote?.description ?? solicitud?.descripcion ?? 'Sin descripción aprobada registrada.';

  let y = 74;
  y = pdfField(doc, logo, 'Número de contrato', contract.contract_number || 'Por definir', y);
  y = pdfField(doc, logo, 'Fecha de firma', pdfDate(contract.signed_date), y);
  y = pdfField(doc, logo, 'Línea de negocio', contract.linea_negocio ?? contract.service_line, y);
  y = pdfField(doc, logo, 'Modalidad', pdfModalidad(contract), y);
  y = pdfField(doc, logo, 'Procedencia', pdfOrigin(contract), y);
  y = pdfField(
    doc,
    logo,
    'Proyecto',
    project ? `${project.project_code} - ${project.title}` : 'Sin proyecto asignado',
    y
  );
  y = pdfField(doc, logo, 'Servicio contratado', serviceName || 'Por definir', y);

  y = pdfSection(doc, logo, y + 3, '1. PARTES');
  y = pdfParagraph(
    doc,
    logo,
    `${COMPANY.legalName}, con RUC ${COMPANY.ruc}, en adelante LA CONTRATISTA, y ${clientName}, identificado con ${pdfClientDocument(contract)}, en adelante EL CLIENTE, suscriben el presente contrato conforme a los documentos aprobados por gerencia.`,
    y
  );

  y = pdfSection(doc, logo, y, '2. OBJETO Y DOCUMENTO APROBADO');
  y = pdfParagraph(
    doc,
    logo,
    `LA CONTRATISTA se obliga a ejecutar "${serviceName || 'el servicio aprobado'}" conforme a ${pdfOrigin(contract).toLowerCase()}, a las especificaciones técnicas registradas y a las instrucciones de gerencia.`,
    y
  );
  y = pdfField(doc, logo, 'Título aprobado', quote?.title ?? solicitud?.titulo ?? contract.title, y);
  y = pdfField(doc, logo, 'Código de servicio', quote?.servicio_codigo ?? 'No registrado', y);
  y = pdfField(doc, logo, 'Especificación', quote?.servicio_nombre ?? solicitud?.unidad ?? 'No registrada', y);
  y = pdfField(
    doc,
    logo,
    'Cantidad y unidad',
    solicitud?.cantidad != null
      ? `${solicitud.cantidad} ${solicitud.unidad ?? ''}`.trim()
      : quote?.servicio_unidad ?? 'No registrada',
    y
  );
  y = pdfField(doc, logo, 'Ubicación', solicitud?.ubicacion ?? 'Por definir', y);
  y = pdfField(doc, logo, 'Fecha deseada', pdfDate(solicitud?.fecha_deseada), y);
  y = pdfParagraph(doc, logo, `Descripción aprobada: ${approvedDescription}`, y, { tone: 'muted' });

  y = pdfSection(doc, logo, y, '3. MONTO Y FORMA DE PAGO');
  y = pdfField(doc, logo, 'Subtotal', pdfMoney(quote?.subtotal ?? null, currency), y);
  y = pdfField(doc, logo, 'IGV', pdfMoney(quote?.igv ?? null, currency), y);
  y = pdfField(doc, logo, 'Total contratado', pdfMoney(amount, currency), y);
  y = pdfParagraph(
    doc,
    logo,
    `El monto contratado es ${pdfMoney(amount, currency)}. La contratación es ${pdfModalidad(contract).toLowerCase()}. Los pagos se realizan contra conformidad del cliente y aprobación de gerencia.`,
    y
  );

  y = pdfSection(doc, logo, y, '4. PLAZO Y CONDICIONES');
  y = pdfParagraph(
    doc,
    logo,
    `4.1 La ejecución se desarrolla según el cronograma aprobado. La fecha de firma registrada es ${pdfDate(contract.signed_date)}.`,
    y
  );
  y = pdfParagraph(
    doc,
    logo,
    '4.2 Toda modificación de alcance, monto o plazo debe ser aprobada por gerencia y documentada antes de su ejecución.',
    y
  );
  y = pdfParagraph(
    doc,
    logo,
    '4.3 LA CONTRATISTA mantiene la información técnica, los entregables y la documentación del servicio bajo los estándares internos aprobados.',
    y
  );

  y = pdfSection(doc, logo, y, '5. ACEPTACIÓN');
  y = pdfParagraph(
    doc,
    logo,
    'Las partes declaran haber revisado el alcance, el documento aprobado, el monto y las condiciones del servicio antes de suscribir el presente contrato.',
    y
  );

  y = pdfSection(doc, logo, y + 2, '6. SUSCRIPCIÓN');
  y = ensurePdfSpace(doc, logo, y, 42);
  doc.setDrawColor(...PDF_TONES.secondary);
  doc.setLineWidth(0.4);
  doc.roundedRect(18, y, 78, 32, 2, 2);
  doc.roundedRect(114, y, 78, 32, 2, 2);
  applyPdfStyle(doc, { size: 9, bold: true, tone: 'primary', align: 'center' });
  doc.text('LA CONTRATISTA', 57, y + 8, { align: 'center' });
  doc.text('EL CLIENTE', 153, y + 8, { align: 'center' });
  applyPdfStyle(doc, { size: 8.5, tone: 'text', align: 'center' });
  doc.text(COMPANY.legalName, 57, y + 15, { align: 'center' });
  doc.text(clientName, 153, y + 15, { align: 'center' });
  doc.text(`RUC ${COMPANY.ruc}`, 57, y + 21, { align: 'center' });
  doc.text(pdfClientDocument(contract), 153, y + 21, { align: 'center' });
  doc.text('Firma: ________________________', 57, y + 28, { align: 'center' });
  doc.text('Firma: ________________________', 153, y + 28, { align: 'center' });

  const totalPages = doc.getNumberOfPages();
  for (let page = 1; page <= totalPages; page += 1) {
    doc.setPage(page);
    doc.setDrawColor(...PDF_TONES.secondary);
    doc.line(18, 282, 192, 282);
    applyPdfStyle(doc, { size: 7.5, tone: 'muted' });
    doc.text(`${COMPANY.legalName} · RUC ${COMPANY.ruc} · Documento generado electrónicamente`, 18, 287);
    doc.text(`Página ${page} de ${totalPages}`, 192, 287, { align: 'right' });
  }

  return doc;
}

@Injectable({ providedIn: 'root' })
export class ContractsService {
  constructor(
    private supabase: SupabaseService,
    private cache: OfflineCacheService,
    private queue: OfflineQueueService,
    private connectivity: ConnectivityService
  ) {}

  async list(): Promise<Contract[]> {
    return this.cache.readThrough(
      'contracts:list',
      () => this.loadList(),
      'Sin conexión y sin contratos guardados todavía. Conéctate para hacer la primera carga.'
    );
  }

  private async loadList(): Promise<Contract[]> {
    const { data, error } = await this.supabase.client
      .from('contracts')
      .select(CONTRACT_SELECT)
      .order('created_at', { ascending: false });
    if (error) throw error;
    return (data ?? []) as unknown as Contract[];
  }

  async listClients(): Promise<ContractClient[]> {
    return this.cache.readThrough(
      'clients:refs',
      () => this.loadClients(),
      'Sin conexión y sin clientes guardados todavía. Conéctate para hacer la primera carga.'
    );
  }

  private async loadClients(): Promise<ContractClient[]> {
    const { data, error } = await this.supabase.client
      .from('clients')
      .select('id, client_type, full_name, company_name, document_type, document_number, phone, email')
      .order('created_at', { ascending: false });
    if (error) throw error;
    return (data ?? []) as ContractClient[];
  }

  /** Proyectos que todavía no tienen contrato; sirven para asignarlos a uno. */
  async listProjects(): Promise<ContractProjectRef[]> {
    return this.cache.readThrough(
      'projects:refs',
      () => this.loadProjects(),
      'Sin conexión y sin proyectos guardados todavía. Conéctate para hacer la primera carga.'
    );
  }

  private async loadProjects(): Promise<ContractProjectRef[]> {
    const { data, error } = await this.supabase.client
      .from('projects')
      .select('id, project_code, title, status, progress, client_id, contract_id, service_line')
      .order('created_at', { ascending: false });
    if (error) throw error;
    return (data ?? []) as ContractProjectRef[];
  }

  async update(id: string, draft: ContractDraft): Promise<void> {
    const payload = normalizeDraft(draft);
    const projectPatch = this.projectPatchFor(payload);
    await this.queue.flush();
    if (this.connectivity.online()) {
      const { error } = await this.supabase.client
        .from('contracts')
        .update(payload)
        .eq('id', id)
        .select('id')
        .single();
      if (!error) {
        const { error: projectError } = await this.supabase.client
          .from('projects')
          .update(projectPatch)
          .eq('contract_id', id);
        if (!projectError) {
          await this.invalidateContractData();
          return;
        }
        if (!isOfflineLike(projectError)) {
          await this.invalidateContractData();
          throw projectError;
        }
        this.connectivity.markOffline();
        await this.enqueueProjectPatch(id, projectPatch);
        await this.cache.patch<Contract[]>('contracts:list', current =>
          (current ?? []).map(item => (item.id === id ? { ...item, ...payload } : item))
        );
        await this.patchProjectNumber(id, projectPatch);
        return;
      }
      if (!isOfflineLike(error)) throw error;
      this.connectivity.markOffline();
    }

    await this.queue.enqueue({
      label: `Contrato ${draft.contract_number}`,
      table: 'contracts',
      action: 'update',
      payload: payload as unknown as Record<string, unknown>,
      filters: [{ column: 'id', value: id }],
      invalidate: CONTRACT_CACHE_KEYS
    });
    await this.enqueueProjectPatch(id, projectPatch);
    await this.cache.patch<Contract[]>('contracts:list', current =>
      (current ?? []).map(item => (item.id === id ? { ...item, ...payload } : item))
    );
    await this.patchProjectNumber(id, projectPatch);
  }

  private projectPatchFor(draft: ContractDraft): Record<string, unknown> {
    return {
      contract_number: draft.contract_number,
      ...(draft.total_amount == null ? {} : { monto_contrato: draft.total_amount })
    };
  }

  private async enqueueProjectPatch(contractId: string, patch: Record<string, unknown>): Promise<void> {
    await this.queue.enqueue({
      label: `Proyecto del contrato ${String(patch.contract_number ?? '')}`,
      table: 'projects',
      action: 'update',
      payload: patch,
      filters: [{ column: 'contract_id', value: contractId }],
      invalidate: CONTRACT_CACHE_KEYS
    });
  }

  private async patchProjectNumber(contractId: string, patch: Record<string, unknown>): Promise<void> {
    await this.cache.patch<Project[]>('projects:list', current =>
      (current ?? []).map(project =>
        project.contract_id === contractId ? { ...project, ...patch } : project
      )
    );
  }

  /** Documentos PDF vinculados a contratos. Tolera que aún no exista la columna contract_id. */
  async listDocuments(): Promise<ContractDocumentRef[]> {
    return this.cache.readThrough(
      'contracts:documents',
      () => this.loadDocuments(),
      'Sin conexión y sin PDFs guardados todavía. Conéctate para hacer la primera carga.'
    );
  }

  private async loadDocuments(): Promise<ContractDocumentRef[]> {
    const { data, error } = await this.supabase.client
      .from('documents')
      .select('id, contract_id, doc_type, storage_path, description, created_at')
      .not('contract_id', 'is', null)
      .order('created_at', { ascending: false });
    if (error) throw error;
    return (data ?? []) as ContractDocumentRef[];
  }

  async createDraftPdfUrl(contract: Contract): Promise<string> {
    const doc = await buildContractDraftPdf(contract);
    return URL.createObjectURL(doc.output('blob'));
  }

  async downloadDraftPdf(contract: Contract): Promise<void> {
    const url = await this.createDraftPdfUrl(contract);
    const safeNumber = pdfPlain(contract.contract_number) || 'contrato';
    const anchor = document.createElement('a');
    anchor.href = url;
    anchor.download = `Borrador-${safeNumber}.pdf`;
    anchor.click();
    window.setTimeout(() => URL.revokeObjectURL(url), 1000);
  }

  async uploadPdf(contract: Contract, file: File): Promise<ContractDocumentRef> {
    this.connectivity.assertOnline('Subir un PDF requiere conexión a internet.');
    if (!contract.id) throw new Error('El contrato no tiene identificador.');

    const safeName = file.name
      .normalize('NFD')
      .replace(/[̀-ͯ]/g, '')
      .replace(/[^A-Za-z0-9._-]+/g, '-')
      .replace(/^-+|-+$/g, '')
      .slice(0, 90) || 'contrato.pdf';
    const path = `${contract.id}/${Date.now()}-${safeName}`;

    const { data: userData } = await this.supabase.client.auth.getUser();
    const projectId = contract.projects?.[0]?.id ?? null;

    const upload = await this.supabase.client.storage
      .from('contracts')
      .upload(path, file, { contentType: 'application/pdf', cacheControl: '3600', upsert: false });
    if (upload.error) throw upload.error;

    const { data, error } = await this.supabase.client
      .from('documents')
      .insert({
        contract_id: contract.id,
        project_id: projectId,
        uploaded_by: userData.user?.id ?? null,
        doc_type: 'contrato',
        storage_path: upload.data.path,
        description: file.name
      })
      .select('id, contract_id, doc_type, storage_path, description, created_at')
      .single();

    if (error) {
      await this.supabase.client.storage.from('contracts').remove([upload.data.path]);
      throw error;
    }
    await this.cache.invalidate(['contracts:documents', 'contracts:list']);
    return data as ContractDocumentRef;
  }

  async signedPdfUrl(path: string): Promise<string> {
    this.connectivity.assertOnline('Ver el PDF del contrato requiere conexión a internet.');
    const { data, error } = await this.supabase.client.storage
      .from('contracts')
      .createSignedUrl(path, 600);
    if (error) throw error;
    return data.signedUrl;
  }

  async removeDocument(document: ContractDocumentRef): Promise<void> {
    this.connectivity.assertOnline('Quitar un PDF requiere conexión a internet.');
    const { error: storageError } = await this.supabase.client.storage
      .from('contracts')
      .remove([document.storage_path]);
    if (storageError) throw storageError;

    const { error } = await this.supabase.client
      .from('documents')
      .delete()
      .eq('id', document.id)
      .select('id')
      .single();
    if (error) throw error;
    await this.cache.invalidate(['contracts:documents', 'contracts:list']);
  }

  async remove(id: string): Promise<void> {
    await this.queue.flush();
    if (this.connectivity.online()) {
      const { error } = await this.supabase.client
        .from('contracts')
        .delete()
        .eq('id', id)
        .select('id')
        .single();
      if (!error) {
        await this.invalidateContractData();
        return;
      }
      if (!isOfflineLike(error)) throw error;
      this.connectivity.markOffline();
    }

    await this.queue.enqueue({
      label: 'Contrato eliminado',
      table: 'contracts',
      action: 'delete',
      filters: [{ column: 'id', value: id }],
      invalidate: CONTRACT_CACHE_KEYS
    });
    await this.cache.patch<Contract[]>('contracts:list', current =>
      (current ?? []).filter(contract => contract.id !== id)
    );
  }

  /** Vincula un contrato existente a un proyecto del mismo cliente. */
  async assignToProject(contract: Contract, projectId: number): Promise<void> {
    if (!contract.id) throw new Error('El contrato no tiene identificador.');
    const changes = {
      contract_id: contract.id,
      contract_number: contract.contract_number,
      client_id: contract.client_id
    };

    await this.queue.flush();
    if (this.connectivity.online()) {
      const { error } = await this.supabase.client
        .from('projects')
        .update(changes)
        .eq('id', projectId)
        .select('id')
        .single();
      if (!error) {
        await this.invalidateContractData();
        return;
      }
      if (!isOfflineLike(error)) throw error;
      this.connectivity.markOffline();
    }

    await this.queue.enqueue({
      label: `Proyecto #${projectId} → contrato ${contract.contract_number}`,
      table: 'projects',
      action: 'update',
      payload: changes,
      filters: [{ column: 'id', value: projectId }],
      invalidate: CONTRACT_CACHE_KEYS
    });

    const project = (await this.cache.peek<Project[]>('projects:list'))?.find(row => row.id === projectId);
    const projectRef: ContractProjectRef = project
      ? {
          id: projectId,
          project_code: project.project_code,
          title: project.title,
          status: project.status,
          progress: project.progress,
          client_id: contract.client_id,
          contract_id: contract.id
        }
      : {
          id: projectId,
          project_code: '',
          title: '',
          status: '',
          progress: 0,
          client_id: contract.client_id,
          contract_id: contract.id
        };

    await this.cache.patch<Contract[]>('contracts:list', current =>
      (current ?? []).map(item => {
        if (item.id !== contract.id) return item;
        const projects = item.projects ?? [];
        return {
          ...item,
          projects: projects.some(row => row.id === projectId) ? projects : [...projects, projectRef]
        };
      })
    );
    await this.cache.patch<Project[]>('projects:list', current =>
      (current ?? []).map(item =>
        item.id === projectId
          ? {
              ...item,
              ...changes,
              contract: { contract_number: contract.contract_number, status: contract.status }
            }
          : item
      )
    );
    await this.cache.patch<ContractProjectRef[]>('projects:refs', current =>
      (current ?? []).map(item => (item.id === projectId ? { ...item, ...changes } : item))
    );
  }

  private async invalidateContractData(): Promise<void> {
    await this.cache.invalidate(CONTRACT_CACHE_KEYS);
  }
}

/** Traduce los errores de PostgREST/SQL a mensajes útiles para la pantalla. */
export function contractErrorText(e: unknown, fallback: string): string {
  const text = errorText(e, fallback);
  if (text.includes('contracts_contract_number_key') || text.includes('duplicate key')) {
    return 'Ese N° de contrato ya existe. Usa otro número.';
  }
  if (text.includes('Todo contrato debe nacer') || text.includes('originado en solicitud')) {
    return 'Los contratos solo se pueden generar desde una solicitud aceptada o una cotización aprobada.';
  }
  if (text.includes('foreign key') || text.includes('violates foreign key')) {
    return 'El contrato tiene datos vinculados y no se puede eliminar o modificar así.';
  }
  if (text.includes('42501') || text.includes('permission denied')) {
    return 'Solo Administración y Gerencia pueden gestionar contratos.';
  }
  if (text.includes('PGRST116') || text.includes('0 rows') || text.includes('JSON object requested')) {
    return 'El contrato ya no existe. Actualiza la lista.';
  }
  return text;
}

/** Error específico de la carga/visión del PDF del contrato. */
export function contractPdfErrorText(e: unknown, fallback: string): string {
  const text = errorText(e, fallback);
  if (text.includes('Bucket not found') || text.includes('bucket')) {
    return 'Falta crear el bucket «contracts». Ejecuta supabase/contracts_storage.sql en Supabase.';
  }
  if (text.includes('contract_id') || text.includes('schema cache') || text.includes('PGRST204')) {
    return 'Falta preparar la tabla documents. Ejecuta supabase/contracts_storage.sql en Supabase.';
  }
  if (text.includes('Payload too large') || text.includes('maximum allowed size') || text.includes('exceeded')) {
    return 'El PDF supera el máximo permitido de 15 MB.';
  }
  if (text.includes('mime') || text.includes('content type')) {
    return 'Solo se permiten archivos PDF.';
  }
  if (text.includes('42501') || text.includes('permission denied')) {
    return 'Solo Administración y Gerencia pueden subir o ver contratos.';
  }
  return text;
}
