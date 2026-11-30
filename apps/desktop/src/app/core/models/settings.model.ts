export interface Parametros {
  id: number;
  igv_tasa: number;
  uit_valor: number;
  sencico_tasa: number;
  limite_aprobacion_gerencia: number | null;
  limite_aprobacion_admin: number | null;
  limite_aprobacion_coordinador: number | null;
  moneda_base: string;
  vigente_desde: string;
  vigente_hasta: string | null;
  updated_at?: string;
  version?: number;
}

export interface ParametrosDraft {
  igv_tasa: number;
  uit_valor: number;
  sencico_tasa: number;
  limite_aprobacion_gerencia: number | null;
  limite_aprobacion_admin: number | null;
  limite_aprobacion_coordinador: number | null;
  moneda_base: string;
  vigente_desde: string;
}

export interface EmpresaConfig {
  id: number;
  razon_social: string;
  ruc: string;
  tipo_sociedad: string | null;
  actividad_principal_ciiu: string | null;
  actividad_secundaria_ciiu: string | null;
  domicilio_fiscal: string | null;
  regimen_tributario: string | null;
  email: string | null;
  telefono: string | null;
  cuentas_bancarias: unknown[];
  cuenta_detracciones_bn: string | null;
  factura_electronica_habilitada: boolean;
  notificaciones_email_habilitadas: boolean;
  updated_at?: string;
  version?: number;
}
