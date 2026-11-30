export interface CompanyLine {
  key: 'consultoria' | 'obra';
  name: string;
  ciiu: string;
  description: string;
  measures: string[];
}

export const COMPANY = {
  legalName: 'AIC BIM S.A.C.',
  ruc: '20603778597',
  type: 'Sociedad Anónima Cerrada',
  mainActivity: {
    code: '7110',
    label: 'Actividades de arquitectura e ingeniería y consultoría técnica'
  },
  secondaryActivity: {
    code: '4290',
    label: 'Construcción de otras obras de ingeniería civil'
  },
  fiscalAddress: 'Jr. Sarita Colonia S/N, Ayacucho, Huamanga, Ayacucho',
  taxRegime: 'Régimen MYPE Tributario',
  taxes: ['IGV', 'SENCICO'],
  eInvoicing: {
    current: 'Boleta electrónica',
    planned: 'Factura electrónica'
  }
} as const;

export const COMPANY_LINES: CompanyLine[] = [
  {
    key: 'consultoria',
    name: 'Ingeniería y Consultoría BIM',
    ciiu: '7110',
    description: 'Expedientes técnicos, modelado, planos y supervisión. Se mide en entregables y horas.',
    measures: ['Entregables', 'Horas', 'Supervisión']
  },
  {
    key: 'obra',
    name: 'Obras civiles y construcción civil',
    ciiu: '4290',
    description: 'Construcción. Se mide en partidas, metrados, avance físico, materiales y maquinaria.',
    measures: ['Partidas', 'Metrados', 'Avance físico', 'Materiales', 'Maquinaria']
  }
];

export const CONFIGURATION_KEYS = [
  'igv',
  'detraccion',
  'sencico',
  'uit',
  'tipo_cambio',
  'series_comprobantes'
] as const;
