import { PartidaImportada } from '../../core/models/obras.model';

type Cell = unknown;
type Row = Cell[];

const HEADER_ALIASES = {
  codigo: ['codigo', 'item', 'item codigo', 'n item', 'nro', 'nro item', 'n'],
  descripcion: ['descripcion', 'descripcion de partida', 'partida', 'concepto', 'detalle'],
  unidad: ['unidad', 'und', 'u', 'unidad medida'],
  metrado: ['metrado', 'cantidad', 'cant'],
  precio: ['precio unitario', 'precio unit', 'pu', 'p.u.', 'costo unitario', 'precio'],
  parcial: ['parcial', 'total', 'importe', 'subtotal'],
  padre: ['padre', 'padre codigo', 'codigo padre', 'item padre'],
  titulo: ['es titulo', 'titulo', 'es_titulo']
} as const;

type ColumnKey = keyof typeof HEADER_ALIASES;

function normalize(value: Cell): string {
  return String(value ?? '')
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
    .toLowerCase()
    .replace(/[^a-z0-9.]+/g, ' ')
    .trim();
}

function text(value: Cell): string {
  if (value === null || value === undefined) return '';
  return String(value).replace(/\s+/g, ' ').trim();
}

function decimal(value: Cell): number | null {
  if (typeof value === 'number') return Number.isFinite(value) ? value : null;
  const raw = text(value).replace(/[^\d.,-]/g, '');
  if (!raw || raw === '-') return null;

  const lastComma = raw.lastIndexOf(',');
  const lastDot = raw.lastIndexOf('.');
  let normalized = raw;

  if (lastComma >= 0 && lastDot >= 0) {
    normalized = lastComma > lastDot
      ? raw.replace(/\./g, '').replace(',', '.')
      : raw.replace(/,/g, '');
  } else if (lastComma >= 0) {
    const decimals = raw.length - lastComma - 1;
    normalized = decimals === 3 ? raw.replace(/,/g, '') : raw.replace(',', '.');
  }

  const parsed = Number(normalized);
  return Number.isFinite(parsed) ? parsed : null;
}

function findHeader(rows: Row[]): { index: number; columns: Partial<Record<ColumnKey, number>> } | null {
  for (let index = 0; index < Math.min(rows.length, 30); index += 1) {
    const cells = rows[index] ?? [];
    const columns: Partial<Record<ColumnKey, number>> = {};

    cells.forEach((cell, columnIndex) => {
      const label = normalize(cell);
      if (!label) return;
      for (const key of Object.keys(HEADER_ALIASES) as ColumnKey[]) {
        if (columns[key] !== undefined) continue;
        if (HEADER_ALIASES[key].includes(label as never)) columns[key] = columnIndex;
      }
    });

    if (columns.descripcion !== undefined && (columns.metrado !== undefined || columns.precio !== undefined)) {
      return { index, columns };
    }
  }
  return null;
}

function inferParent(code: string): string | null {
  const separator = code.includes('.') ? '.' : code.includes('-') ? '-' : null;
  if (!separator) return null;
  const parts = code.split(separator).filter(Boolean);
  if (parts.length < 2) return null;
  return parts.slice(0, -1).join(separator);
}

function isTitleLike(description: string): boolean {
  return /^(titulo|capitulo|subcapitulo|rubro|seccion)\b/i.test(description)
    || (/^[^a-z]+$/.test(description) && description.length > 3);
}

/** Lee la primera hoja y devuelve las partidas en el formato que espera `crear_presupuesto`. */
export async function parsePresupuestoExcel(file: File): Promise<PartidaImportada[]> {
  const XLSX = await import('xlsx');
  const workbook = XLSX.read(await file.arrayBuffer(), { type: 'array' });
  const sheetName = workbook.SheetNames[0];
  if (!sheetName) throw new Error('El archivo no tiene hojas.');

  const sheet = workbook.Sheets[sheetName];
  const rows = XLSX.utils.sheet_to_json<Row>(sheet, { header: 1, raw: true, defval: null });
  const header = findHeader(rows);
  if (!header) {
    throw new Error('No se encontró una fila de encabezados con Descripción y Metrado/Precio unitario.');
  }

  const { index: headerIndex, columns } = header;
  const parsed: PartidaImportada[] = [];
  const usedCodes = new Set<string>();
  let fallback = 0;

  for (let index = headerIndex + 1; index < rows.length; index += 1) {
    const row = rows[index] ?? [];
    const description = text(columns.descripcion !== undefined ? row[columns.descripcion] : null);
    if (!description) continue;

    const explicitCode = text(columns.codigo !== undefined ? row[columns.codigo] : null);
    const unit = text(columns.unidad !== undefined ? row[columns.unidad] : null) || null;
    const metrado = decimal(columns.metrado !== undefined ? row[columns.metrado] : null);
    const precio = decimal(columns.precio !== undefined ? row[columns.precio] : null);
    const parcial = decimal(columns.parcial !== undefined ? row[columns.parcial] : null);
    const explicitParent = text(columns.padre !== undefined ? row[columns.padre] : null) || null;
    const titleCell = normalize(columns.titulo !== undefined ? row[columns.titulo] : null);

    if (/^(partida|descripcion|concepto)$/i.test(description)) continue;

    fallback += 1;
    let code = explicitCode || `P-${String(fallback).padStart(4, '0')}`;
    if (usedCodes.has(code)) {
      let suffix = 2;
      while (usedCodes.has(`${code}-${suffix}`)) suffix += 1;
      code = `${code}-${suffix}`;
    }
    usedCodes.add(code);

    const noAmounts = metrado === null && precio === null && parcial === null;
    const title = ['1', 'si', 'true', 'x'].includes(titleCell)
      || (titleCell === '' && !unit && noAmounts)
      || (titleCell === '' && !unit && isTitleLike(description));

    parsed.push({
      codigo: code,
      padre_codigo: explicitParent || inferParent(code),
      descripcion: description,
      unidad: title ? null : unit,
      metrado: title ? null : metrado,
      precio_unitario: title ? null : precio,
      es_titulo: title,
      orden: index - headerIndex
    });
  }

  if (parsed.length === 0) throw new Error('La hoja no tiene partidas con descripción.');

  const codes = new Set(parsed.map(row => row.codigo));
  for (const row of parsed) {
    if (row.padre_codigo && !codes.has(row.padre_codigo)) row.padre_codigo = null;
  }

  return parsed;
}
