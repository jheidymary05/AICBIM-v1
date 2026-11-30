import { createClient } from 'npm:@supabase/supabase-js@2';

const CORS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS'
};

interface Comprobante {
  id: string;
  tipo: 'FACTURA' | 'BOLETA' | 'NOTA_CREDITO' | 'NOTA_DEBITO';
  origen: string;
  origen_id: string | null;
  cliente_id: string;
  obra_id: number | null;
  valorizacion_id: number | null;
  valorizacion_alquiler_id: number | null;
  nota_referencia_id: string | null;
  serie: string;
  numero: string | null;
  correlativo: number | null;
  fecha_emision: string;
  fecha_vencimiento: string | null;
  moneda: string;
  tipo_cambio: number;
  subtotal: number;
  igv: number;
  total: number;
  detraccion_codigo: string | null;
  detraccion_pct: number;
  detraccion_monto: number;
  retencion_pct: number;
  retencion_monto: number;
  neto_pagar: number;
  estado: string;
  observacion: string | null;
}

interface ComprobanteItem {
  orden: number;
  descripcion: string;
  unidad: string;
  cantidad: number;
  precio_unitario: number;
  subtotal: number;
}

interface Cliente {
  client_type: 'empresa' | 'natural';
  full_name: string;
  company_name: string | null;
  document_type: string | null;
  document_number: string | null;
  email: string | null;
}

interface Empresa {
  razon_social: string;
  ruc: string;
  domicilio_fiscal: string | null;
  email: string | null;
  telefono: string | null;
  cuenta_detracciones_bn: string | null;
  leyenda_detraccion: string | null;
}

interface Configuracion {
  proveedor: string;
  ambiente: string;
  endpoint: string | null;
  activo: boolean;
  credenciales_ref: string | null;
  retencion_tasa: number;
  leyenda_detraccion: string;
}

interface Obra {
  title: string;
  project_code: string | null;
}

interface EmisionResult {
  proveedor: string;
  hash: string;
  xml: string;
  cdr: string;
  pdf: Uint8Array;
  respuesta: Record<string, unknown>;
}

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...CORS, 'Content-Type': 'application/json' }
  });
}

function money(value: number | null | undefined): string {
  return (Number(value) || 0).toFixed(2);
}

function xmlEscape(value: unknown): string {
  return String(value ?? '').replace(/[&<>"']/g, char => ({
    '&': '&amp;',
    '<': '&lt;',
    '>': '&gt;',
    '"': '&quot;',
    "'": '&apos;'
  }[char] ?? char));
}

function plain(value: unknown): string {
  return String(value ?? '')
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
    .replace(/[^\x20-\x7E]/g, ' ')
    .replace(/\s+/g, ' ')
    .trim();
}

function nombreCliente(cliente: Cliente): string {
  return cliente.client_type === 'empresa'
    ? cliente.company_name || cliente.full_name
    : cliente.full_name;
}

function tipoCodigo(tipo: Comprobante['tipo']): string {
  switch (tipo) {
    case 'FACTURA': return '01';
    case 'BOLETA': return '03';
    case 'NOTA_CREDITO': return '07';
    case 'NOTA_DEBITO': return '08';
  }
}

function tipoNombre(tipo: Comprobante['tipo']): string {
  switch (tipo) {
    case 'FACTURA': return 'FACTURA ELECTRONICA';
    case 'BOLETA': return 'BOLETA DE VENTA ELECTRONICA';
    case 'NOTA_CREDITO': return 'NOTA DE CREDITO ELECTRONICA';
    case 'NOTA_DEBITO': return 'NOTA DE DEBITO ELECTRONICA';
  }
}

function buildXml(
  comp: Comprobante,
  items: ComprobanteItem[],
  cliente: Cliente,
  empresa: Empresa,
  config: Configuracion,
  numero: string
): string {
  const clienteNombre = nombreCliente(cliente);
  const clienteDoc = cliente.document_number || '00000000';
  const docTipo = cliente.document_type === 'DNI' ? '1' : '6';
  const lines = items.map((item, index) => `
    <cac:InvoiceLine>
      <cbc:ID>${index + 1}</cbc:ID>
      <cbc:InvoicedQuantity unitCode="${xmlEscape(item.unidad || 'NIU')}">${Number(item.cantidad).toFixed(4)}</cbc:InvoicedQuantity>
      <cbc:LineExtensionAmount currencyID="${comp.moneda}">${money(item.subtotal)}</cbc:LineExtensionAmount>
      <cac:TaxTotal>
        <cbc:TaxAmount currencyID="${comp.moneda}">${money(Number(item.subtotal) * 0.18)}</cbc:TaxAmount>
        <cac:TaxSubtotal>
          <cbc:TaxableAmount currencyID="${comp.moneda}">${money(item.subtotal)}</cbc:TaxableAmount>
          <cbc:TaxAmount currencyID="${comp.moneda}">${money(Number(item.subtotal) * 0.18)}</cbc:TaxAmount>
          <cac:TaxCategory><cbc:ID>S</cbc:ID><cbc:Percent>18</cbc:Percent><cac:TaxScheme><cbc:ID>1000</cbc:ID><cbc:Name>IGV</cbc:Name></cac:TaxScheme></cac:TaxCategory>
        </cac:TaxSubtotal>
      </cac:TaxTotal>
      <cac:Item><cbc:Description>${xmlEscape(item.descripcion)}</cbc:Description></cac:Item>
      <cac:Price><cbc:PriceAmount currencyID="${comp.moneda}">${money(item.precio_unitario)}</cbc:PriceAmount></cac:Price>
    </cac:InvoiceLine>`).join('');

  const leyenda = Number(comp.detraccion_monto) > 0
    ? `<cbc:Note languageLocaleID="2000">${xmlEscape(config.leyenda_detraccion || empresa.leyenda_detraccion || 'Operación sujeta a detracción.')}</cbc:Note>`
    : '';

  return `<?xml version="1.0" encoding="UTF-8"?>
<Invoice xmlns="urn:oasis:names:specification:ubl:schema:xsd:Invoice-2"
  xmlns:cac="urn:oasis:names:specification:ubl:schema:xsd:CommonAggregateComponents-2"
  xmlns:cbc="urn:oasis:names:specification:ubl:schema:xsd:CommonBasicComponents-2">
  <cbc:UBLVersionID>2.1</cbc:UBLVersionID>
  <cbc:CustomizationID>2.0</cbc:CustomizationID>
  <cbc:ID>${xmlEscape(numero)}</cbc:ID>
  <cbc:IssueDate>${xmlEscape(comp.fecha_emision)}</cbc:IssueDate>
  <cbc:InvoiceTypeCode>${tipoCodigo(comp.tipo)}</cbc:InvoiceTypeCode>
  <cbc:DocumentCurrencyCode>${xmlEscape(comp.moneda)}</cbc:DocumentCurrencyCode>
  ${leyenda}
  <cac:AccountingSupplierParty>
    <cac:Party>
      <cac:PartyIdentification><cbc:ID schemeID="6">${xmlEscape(empresa.ruc)}</cbc:ID></cac:PartyIdentification>
      <cac:PartyName><cbc:Name>${xmlEscape(empresa.razon_social)}</cbc:Name></cac:PartyName>
      <cac:PartyLegalEntity><cbc:RegistrationName>${xmlEscape(empresa.razon_social)}</cbc:RegistrationName></cac:PartyLegalEntity>
    </cac:Party>
  </cac:AccountingSupplierParty>
  <cac:AccountingCustomerParty>
    <cac:Party>
      <cac:PartyIdentification><cbc:ID schemeID="${docTipo}">${xmlEscape(clienteDoc)}</cbc:ID></cac:PartyIdentification>
      <cac:PartyLegalEntity><cbc:RegistrationName>${xmlEscape(clienteNombre)}</cbc:RegistrationName></cac:PartyLegalEntity>
    </cac:Party>
  </cac:AccountingCustomerParty>
  <cac:TaxTotal>
    <cbc:TaxAmount currencyID="${comp.moneda}">${money(comp.igv)}</cbc:TaxAmount>
  </cac:TaxTotal>
  <cac:LegalMonetaryTotal>
    <cbc:LineExtensionAmount currencyID="${comp.moneda}">${money(comp.subtotal)}</cbc:LineExtensionAmount>
    <cbc:TaxInclusiveAmount currencyID="${comp.moneda}">${money(comp.total)}</cbc:TaxInclusiveAmount>
    <cbc:PayableAmount currencyID="${comp.moneda}">${money(comp.neto_pagar)}</cbc:PayableAmount>
  </cac:LegalMonetaryTotal>${lines}
</Invoice>`;
}

function buildPdf(comp: Comprobante, cliente: Cliente, empresa: Empresa, numero: string): Uint8Array {
  const lines = [
    empresa.razon_social,
    `RUC ${empresa.ruc}`,
    empresa.domicilio_fiscal || '',
    '',
    tipoNombre(comp.tipo),
    `Numero: ${numero}`,
    `Fecha: ${comp.fecha_emision}`,
    `Cliente: ${nombreCliente(cliente)}`,
    `Documento: ${cliente.document_number || '-'}`,
    `Moneda: ${comp.moneda}`,
    '',
    `Subtotal: ${money(comp.subtotal)}`,
    `IGV: ${money(comp.igv)}`,
    `Total: ${money(comp.total)}`,
    `Detraccion: ${money(comp.detraccion_monto)}`,
    `Retencion: ${money(comp.retencion_monto)}`,
    `Neto a pagar: ${money(comp.neto_pagar)}`,
    '',
    comp.detraccion_codigo ? `Detraccion: ${comp.detraccion_codigo} (${(Number(comp.detraccion_pct) * 100).toFixed(2)}%)` : '',
    comp.observacion || '',
    '',
    'Representacion impresa del comprobante electronico.'
  ].filter(line => line !== null).map(plain);

  const content = `BT /F1 10 Tf 50 790 Td 15 TL ${lines.map(line => `(${line.replace(/[()\\]/g, '\\$&')}) Tj T*`).join(' ')} ET`;
  const objects = [
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>',
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
    `<< /Length ${content.length} >>\nstream\n${content}\nendstream`
  ];

  let pdf = '%PDF-1.4\n';
  const offsets: number[] = [0];
  objects.forEach((object, index) => {
    offsets.push(pdf.length);
    pdf += `${index + 1} 0 obj\n${object}\nendobj\n`;
  });
  const xref = pdf.length;
  pdf += `xref\n0 ${objects.length + 1}\n0000000000 65535 f \n`;
  for (let index = 1; index <= objects.length; index += 1) {
    pdf += `${String(offsets[index]).padStart(10, '0')} 00000 n \n`;
  }
  pdf += `trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\nstartxref\n${xref}\n%%EOF`;
  return new TextEncoder().encode(pdf);
}

async function sha256(value: string): Promise<string> {
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(value));
  return [...new Uint8Array(digest)].map(byte => byte.toString(16).padStart(2, '0')).join('');
}

async function emitirProveedor(
  comp: Comprobante,
  items: ComprobanteItem[],
  cliente: Cliente,
  empresa: Empresa,
  config: Configuracion,
  numero: string,
  xml: string,
  pdf: Uint8Array
): Promise<EmisionResult> {
  const hash = await sha256(xml);
  if (!config.activo || !config.endpoint || config.proveedor.toUpperCase() === 'SIMULADO') {
    return {
      proveedor: 'SIMULADO',
      hash,
      xml,
      cdr: `<?xml version="1.0" encoding="UTF-8"?><ApplicationResponse><ID>${xmlEscape(numero)}</ID><ResponseCode>0</ResponseCode><Description>El comprobante fue aceptado (simulado).</Description></ApplicationResponse>`,
      pdf,
      respuesta: { simulado: true, mensaje: 'Emisión simulada. Configura un PSE/OSE para producción.' }
    };
  }

  const apiKey = config.credenciales_ref ? Deno.env.get(config.credenciales_ref) : undefined;
  if (!apiKey) throw new Error(`Falta la variable de entorno ${config.credenciales_ref || 'PSE_API_KEY'}.`);

  const response = await fetch(config.endpoint, {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      Authorization: `Bearer ${apiKey}`
    },
    body: JSON.stringify({
      ambiente: config.ambiente,
      tipo: comp.tipo,
      serie: comp.serie,
      numero,
      comprobante: comp,
      items,
      cliente: { ...cliente, nombre: nombreCliente(cliente) },
      empresa,
      xml
    })
  });
  const payload = await response.json().catch(() => ({})) as Record<string, unknown>;
  if (!response.ok || payload.ok === false) {
    throw new Error(String(payload.error || payload.message || `El proveedor respondió HTTP ${response.status}.`));
  }

  return {
    proveedor: config.proveedor,
    hash: String(payload.hash || payload.hash_cpe || hash),
    xml: String(payload.xml || xml),
    cdr: String(payload.cdr || `<?xml version="1.0" encoding="UTF-8"?><ApplicationResponse><ResponseCode>0</ResponseCode><Description>Aceptado por ${config.proveedor}.</Description></ApplicationResponse>`),
    pdf,
    respuesta: payload
  };
}

Deno.serve(async request => {
  if (request.method === 'OPTIONS') return new Response('ok', { headers: CORS });
  if (request.method !== 'POST') return json({ ok: false, error: 'Método no permitido.' }, 405);

  const supabaseUrl = Deno.env.get('SUPABASE_URL');
  const anonKey = Deno.env.get('SUPABASE_ANON_KEY');
  const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if (!supabaseUrl || !anonKey || !serviceKey) {
    return json({ ok: false, error: 'Faltan variables de entorno de Supabase.' }, 500);
  }

  const authorization = request.headers.get('Authorization') ?? '';
  if (!authorization.startsWith('Bearer ')) return json({ ok: false, error: 'No autenticado.' }, 401);

  const userClient = createClient(supabaseUrl, anonKey, {
    global: { headers: { Authorization: authorization } },
    auth: { persistSession: false }
  });
  const { data: userData, error: userError } = await userClient.auth.getUser();
  if (userError || !userData.user) return json({ ok: false, error: 'Sesión inválida.' }, 401);

  const { data: allowed, error: permissionError } = await userClient.rpc('puede_gestionar_finanzas');
  if (permissionError) return json({ ok: false, error: permissionError.message }, 403);
  if (allowed !== true) return json({ ok: false, error: 'No tienes permiso para emitir comprobantes.' }, 403);

  let body: { comprobante_id?: string };
  try {
    body = await request.json();
  } catch {
    return json({ ok: false, error: 'Cuerpo JSON inválido.' }, 400);
  }
  const comprobanteId = body.comprobante_id;
  if (!comprobanteId) return json({ ok: false, error: 'Falta comprobante_id.' }, 400);

  const admin = createClient(supabaseUrl, serviceKey, { auth: { persistSession: false } });

  const { data: comp, error: compError } = await admin
    .from('comprobantes')
    .select('*')
    .eq('id', comprobanteId)
    .is('deleted_at', null)
    .single<Comprobante>();
  if (compError || !comp) return json({ ok: false, error: compError?.message || 'Comprobante no encontrado.' }, 404);
  if (comp.estado === 'EMITIDA') return json({ ok: true, comprobante_id: comp.id, numero: comp.numero, ya_emitido: true });
  if (comp.estado !== 'PENDIENTE_EMISION' && comp.estado !== 'OBSERVADA') {
    return json({ ok: false, error: `El comprobante está en estado ${comp.estado}.` }, 409);
  }

  const [{ data: cliente, error: clienteError }, { data: empresa, error: empresaError }, { data: config, error: configError }, { data: items, error: itemsError }] = await Promise.all([
    admin.from('clients').select('client_type, full_name, company_name, document_type, document_number, email').eq('id', comp.cliente_id).single<Cliente>(),
    admin.from('configuracion_empresa').select('razon_social, ruc, domicilio_fiscal, email, telefono, cuenta_detracciones_bn, leyenda_detraccion').eq('id', 1).maybeSingle<Empresa>(),
    admin.from('configuracion_facturacion').select('*').eq('id', 1).single<Configuracion>(),
    admin.from('comprobante_items').select('orden, descripcion, unidad, cantidad, precio_unitario, subtotal').eq('comprobante_id', comp.id).order('orden')
  ]);

  if (clienteError || !cliente) return json({ ok: false, error: clienteError?.message || 'Cliente no encontrado.' }, 404);
  if (empresaError) return json({ ok: false, error: empresaError.message }, 500);
  if (configError || !config) return json({ ok: false, error: configError?.message || 'Falta configuración de facturación.' }, 500);
  if (itemsError) return json({ ok: false, error: itemsError.message }, 500);
  if (!items || items.length === 0) return json({ ok: false, error: 'El comprobante no tiene ítems.' }, 400);

  const empresaData: Empresa = empresa ?? {
    razon_social: 'AIC BIM',
    ruc: '00000000000',
    domicilio_fiscal: null,
    email: null,
    telefono: null,
    cuenta_detracciones_bn: null,
    leyenda_detraccion: config.leyenda_detraccion
  };

  const { data: last } = await admin
    .from('comprobantes')
    .select('correlativo')
    .eq('serie', comp.serie)
    .not('correlativo', 'is', null)
    .order('correlativo', { ascending: false })
    .limit(1)
    .maybeSingle<{ correlativo: number }>();
  const correlativo = Number(last?.correlativo ?? 0) + 1;
  const numero = `${comp.serie}-${correlativo}`;

  const xml = buildXml(comp, items as ComprobanteItem[], cliente, empresaData, config, numero);
  const pdf = buildPdf(comp, cliente, empresaData, numero);

  let result: EmisionResult;
  try {
    result = await emitirProveedor(comp, items as ComprobanteItem[], cliente, empresaData, config, numero, xml, pdf);
  } catch (error) {
    const message = error instanceof Error ? error.message : String(error);
    await admin.from('comprobantes').update({
      estado: 'OBSERVADA',
      respuesta_json: { error: message, fecha: new Date().toISOString() },
      updated_by: userData.user.id
    }).eq('id', comp.id);
    return json({ ok: false, error: message }, 502);
  }

  const base = `${comp.fecha_emision.slice(0, 7)}/${comp.id}`;
  const xmlPath = `${base}/comprobante.xml`;
  const cdrPath = `${base}/cdr.xml`;
  const pdfPath = `${base}/comprobante.pdf`;

  const [xmlUpload, cdrUpload, pdfUpload] = await Promise.all([
    admin.storage.from('comprobantes').upload(xmlPath, new TextEncoder().encode(result.xml), { contentType: 'application/xml', upsert: true }),
    admin.storage.from('comprobantes').upload(cdrPath, new TextEncoder().encode(result.cdr), { contentType: 'application/xml', upsert: true }),
    admin.storage.from('comprobantes').upload(pdfPath, result.pdf, { contentType: 'application/pdf', upsert: true })
  ]);
  const uploadError = xmlUpload.error || cdrUpload.error || pdfUpload.error;
  if (uploadError) return json({ ok: false, error: `No se pudieron guardar los archivos: ${uploadError.message}` }, 500);

  const now = new Date().toISOString();
  const { error: updateError } = await admin.from('comprobantes').update({
    numero,
    correlativo,
    estado: 'EMITIDA',
    proveedor_fe: result.proveedor,
    xml_path: xmlPath,
    cdr_path: cdrPath,
    pdf_path: pdfPath,
    hash_cpe: result.hash,
    respuesta_json: result.respuesta,
    enviado_en: now,
    emitido_en: now,
    updated_by: userData.user.id
  }).eq('id', comp.id);
  if (updateError) return json({ ok: false, error: updateError.message }, 500);

  if (comp.valorizacion_id) {
    await admin.from('valorizaciones').update({ facturada: true, facturada_en: now }).eq('id', comp.valorizacion_id);
  }
  if (comp.valorizacion_alquiler_id) {
    await admin.from('valorizaciones_alquiler').update({ estado: 'FACTURADA', factura_id: comp.id }).eq('id', comp.valorizacion_alquiler_id);
  }

  return json({
    ok: true,
    comprobante_id: comp.id,
    numero,
    proveedor: result.proveedor,
    xml_path: xmlPath,
    cdr_path: cdrPath,
    pdf_path: pdfPath,
    hash_cpe: result.hash
  });
});
