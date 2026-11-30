import { ClientIntelligence } from '../ml/client-intelligence';

export type ClientType = 'empresa' | 'natural';
export type DocumentType = 'RUC' | 'DNI';

export interface Client {
  id?: string;
  auth_user_id?: string | null;
  client_type: ClientType;
  /** Empresa: persona de contacto. Persona natural: su nombre completo. */
  full_name: string;
  /** Solo empresas o entidades: razón social. */
  company_name?: string | null;
  /** Empresa: RUC. Persona natural: no se exige documento (se identifica por nombre). */
  document_type?: DocumentType | null;
  document_number?: string | null;
  phone?: string | null;
  /** Opcional: solo hace falta si el cliente va a usar la app (se vincula por correo). */
  email?: string | null;
  created_at?: string;
}

/** Datos mínimos del cliente que acompañan a una cotización (embed de Supabase). */
export type ClientSummary = Pick<
  Client,
  'client_type' | 'full_name' | 'company_name' | 'document_type' | 'document_number' | 'phone' | 'email'
>;

/** Cliente con los datos ya calculados para mostrarlo en pantalla. */
export interface ClientRow extends Client {
  projectCount: number;
  activeProjectCount: number;
  contractCount: number;
  quoteCount: number;
  openQuoteCount: number;
  approvedQuoteCount: number;
  contractValue: number;
  avgProgress: number;
  hasAccount: boolean;
  lastActivityAt?: string | null;
  /** Empresa: razón social. Persona natural: nombre completo. */
  displayName: string;
  intelligence: ClientIntelligence;
}
