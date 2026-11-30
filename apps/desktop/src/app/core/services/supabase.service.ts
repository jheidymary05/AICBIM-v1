import { Injectable } from '@angular/core';
import { createClient, SupabaseClient } from '@supabase/supabase-js';
import { environment } from '../../../environments/environment';

/**
 * Cliente único de Supabase para todo el panel. Usa siempre la anon key
 * (nunca la service_role key: esa no debe existir en código de frontend).
 * La seguridad real la dan las políticas RLS configuradas en Supabase.
 */
@Injectable({ providedIn: 'root' })
export class SupabaseService {
  readonly client: SupabaseClient = createClient(environment.supabaseUrl, environment.supabaseKey);
}
