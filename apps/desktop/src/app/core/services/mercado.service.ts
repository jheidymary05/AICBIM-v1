import { Injectable, computed, signal } from '@angular/core';
import {
  PRECIOS_MERCADO_PERU_2026,
  PrecioMercadoPeruRow,
  precioMercadoPorCodigo,
  precioMercadoPorLinea
} from '../data/precios-mercado-peru-2026';

export type ZonaMercado = 'LIMA' | 'AYACUCHO';

export interface ZonaMercadoConfig {
  value: ZonaMercado;
  label: string;
  shortLabel: string;
  factorBIM: number;
  factorObra: number;
  factorAlquiler: number;
  nota: string;
}

export interface CostoManoObraZona {
  rol: string;
  unidad: string;
  tarifa: number;
}

export const ZONAS_MERCADO: ZonaMercadoConfig[] = [
  {
    value: 'LIMA',
    label: 'Lima Metropolitana',
    shortLabel: 'Lima',
    factorBIM: 1,
    factorObra: 1,
    factorAlquiler: 1,
    nota: 'Precios base de mercado Perú 2026, sin flete foráneo.'
  },
  {
    value: 'AYACUCHO',
    label: 'Ayacucho',
    shortLabel: 'Ayacucho',
    factorBIM: 1.05,
    factorObra: 1.12,
    factorAlquiler: 1.1,
    nota: 'Ajuste referencial por traslado y logística regional; validar con proveedores locales.'
  }
];

export const COSTOS_MANO_OBRA_ZONA: Record<ZonaMercado, CostoManoObraZona[]> = {
  LIMA: [
    { rol: 'Supervisor de obra', unidad: 'día', tarifa: 450 },
    { rol: 'Oficial', unidad: 'día', tarifa: 130 },
    { rol: 'Maestro', unidad: 'día', tarifa: 95 },
    { rol: 'Peón', unidad: 'día', tarifa: 70 }
  ],
  AYACUCHO: [
    { rol: 'Supervisor de obra', unidad: 'día', tarifa: 500 },
    { rol: 'Oficial', unidad: 'día', tarifa: 145 },
    { rol: 'Maestro', unidad: 'día', tarifa: 105 },
    { rol: 'Peón', unidad: 'día', tarifa: 80 }
  ]
};

function round(value: number): number {
  return Math.round(value * 100) / 100;
}

function factorFor(linea: string, zona: ZonaMercado): number {
  const config = ZONAS_MERCADO.find(row => row.value === zona) ?? ZONAS_MERCADO[0];
  if (linea === 'OBRA') return config.factorObra;
  if (linea === 'ALQUILER') return config.factorAlquiler;
  return config.factorBIM;
}

@Injectable({ providedIn: 'root' })
export class MercadoService {
  private readonly storageKey = 'aicbim:zona-mercado';
  readonly zonas = ZONAS_MERCADO;
  readonly zona = signal<ZonaMercado>(this.readZona());

  readonly precios = computed<PrecioMercadoPeruRow[]>(() =>
    PRECIOS_MERCADO_PERU_2026.map(row => this.aplicarZona(row, this.zona()))
  );

  readonly manoObra = computed<CostoManoObraZona[]>(() => COSTOS_MANO_OBRA_ZONA[this.zona()]);

  readonly config = computed<ZonaMercadoConfig>(() =>
    ZONAS_MERCADO.find(row => row.value === this.zona()) ?? ZONAS_MERCADO[0]
  );

  setZona(zona: ZonaMercado): void {
    this.zona.set(zona);
    try {
      localStorage.setItem(this.storageKey, zona);
    } catch {
      this.zona.set(zona);
    }
  }

  aplicarZona<T extends PrecioMercadoPeruRow>(row: T, zona: ZonaMercado = this.zona()): T {
    const factor = factorFor(row.linea_negocio, zona);
    return {
      ...row,
      precio_referencial: round(row.precio_referencial * factor),
      rango_min: row.rango_min === null ? null : round(row.rango_min * factor),
      rango_max: row.rango_max === null ? null : round(row.rango_max * factor),
      nota: zona === 'AYACUCHO' ? `${row.nota} Ajuste Ayacucho ×${factor}.` : row.nota
    };
  }

  precioPorCodigo(codigo?: string | null, zona: ZonaMercado = this.zona()): PrecioMercadoPeruRow | null {
    const row = precioMercadoPorCodigo(codigo);
    return row ? this.aplicarZona(row, zona) : null;
  }

  precioPorLinea(linea?: string | null, zona: ZonaMercado = this.zona()): PrecioMercadoPeruRow | null {
    const row = precioMercadoPorLinea(linea);
    return row ? this.aplicarZona(row, zona) : null;
  }

  private readZona(): ZonaMercado {
    try {
      const stored = localStorage.getItem(this.storageKey);
      return stored === 'LIMA' || stored === 'AYACUCHO' ? stored : 'AYACUCHO';
    } catch {
      return 'AYACUCHO';
    }
  }
}
