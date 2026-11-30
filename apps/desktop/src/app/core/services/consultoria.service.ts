import { Injectable, inject } from '@angular/core';
import { SupabaseService } from './supabase.service';
import { AuthService } from './auth.service';
import { Project } from '../models/project.model';
import { StaffProfile } from '../models/staff.model';
import {
  ConsultaRfi,
  Entregable,
  EntregableDraft,
  EntregableRevision,
  HorasDraft,
  IncidenciaBim,
  IncidenciaDraft,
  ProyectoDocumento,
  ProyectoMiembro,
  RegistroHoras,
  RfiDraft,
  RolProyecto,
  TareaDraft,
  TareaEntregable
} from '../models/consultoria.model';

@Injectable({ providedIn: 'root' })
export class ConsultoriaService {
  private readonly supabase = inject(SupabaseService);
  private readonly auth = inject(AuthService);

  async getProject(id: number): Promise<Project> {
    const { data, error } = await this.supabase.client
      .from('projects')
      .select('*, contract:contracts!projects_contract_id_fkey(id, contract_number, status, title, linea_negocio, service_line, modalidad, signed_date, total_amount), client:clients(client_type, full_name, company_name, document_type, document_number, phone, email)')
      .eq('id', id)
      .single();
    if (error) throw error;
    return data as Project;
  }

  async listStaff(): Promise<StaffProfile[]> {
    const { data, error } = await this.supabase.client
      .from('staff_profiles')
      .select('id, full_name, role, tarifa_hora')
      .order('full_name');
    if (error) throw error;
    return (data ?? []) as unknown as StaffProfile[];
  }

  async listMembers(projectId: number): Promise<ProyectoMiembro[]> {
    const { data, error } = await this.supabase.client
      .from('proyecto_miembros')
      .select('*, staff:staff_profiles(id, full_name, role, tarifa_hora)')
      .eq('proyecto_id', projectId)
      .order('created_at');
    if (error) throw error;
    return (data ?? []) as unknown as ProyectoMiembro[];
  }

  async addMember(projectId: number, usuarioId: string, rol: RolProyecto): Promise<void> {
    const { error } = await this.supabase.client
      .from('proyecto_miembros')
      .insert({
        proyecto_id: projectId,
        usuario_id: usuarioId,
        rol_proyecto: rol,
        created_by: this.auth.currentStaff()?.id ?? null
      });
    if (error) throw error;
  }

  async removeMember(id: string): Promise<void> {
    const { error } = await this.supabase.client.from('proyecto_miembros').delete().eq('id', id);
    if (error) throw error;
  }

  async updateMemberRole(id: string, rol: RolProyecto): Promise<void> {
    const { error } = await this.supabase.client.from('proyecto_miembros').update({ rol_proyecto: rol }).eq('id', id);
    if (error) throw error;
  }

  async updateTarifa(staffId: string, tarifa: number): Promise<void> {
    const { error } = await this.supabase.client.rpc('actualizar_tarifa_staff', {
      p_staff_id: staffId,
      p_tarifa: tarifa
    });
    if (error) throw error;
  }

  async listEntregables(projectId: number): Promise<Entregable[]> {
    const { data, error } = await this.supabase.client
      .from('entregables')
      .select(`
        *,
        responsable:staff_profiles(id, full_name),
        revisiones:entregable_revisiones(
          *,
          aprobacion:aprobaciones(
            id, entidad, entidad_id, version, estado, titulo, obra_id,
            solicitado_por, solicitado_en, comentario, resuelto_en
          )
        )
      `)
      .eq('proyecto_id', projectId)
      .order('created_at', { ascending: true });
    if (error) throw error;

    return ((data ?? []) as unknown as Entregable[]).map(entregable => ({
      ...entregable,
      revisiones: [...(entregable.revisiones ?? [])].sort((a, b) => b.numero - a.numero)
    }));
  }

  async createEntregable(projectId: number, draft: EntregableDraft): Promise<void> {
    const { error } = await this.supabase.client.from('entregables').insert({
      proyecto_id: projectId,
      codigo: draft.codigo?.trim() || null,
      nombre: draft.nombre.trim(),
      especialidad: draft.especialidad,
      formato: draft.formato,
      fecha_comprometida: draft.fecha_comprometida || null,
      responsable_id: draft.responsable_id || null,
      horas_presupuestadas: draft.horas_presupuestadas,
      created_by: this.auth.currentStaff()?.id ?? null
    });
    if (error) throw error;
  }

  async updateEntregable(id: string, changes: Partial<EntregableDraft>): Promise<void> {
    const { error } = await this.supabase.client.from('entregables').update(changes).eq('id', id);
    if (error) throw error;
  }

  async deleteEntregable(id: string): Promise<void> {
    const { error } = await this.supabase.client.from('entregables').delete().eq('id', id);
    if (error) throw error;
  }

  async uploadRevision(projectId: number, entregable: Entregable, file: File, notas: string): Promise<void> {
    const safeName = file.name.replace(/[^a-zA-Z0-9._-]+/g, '-').slice(-120);
    const path = `${projectId}/${entregable.id}/${Date.now()}-${safeName}`;

    const upload = await this.supabase.client.storage
      .from('entregables')
      .upload(path, file, { upsert: false, contentType: file.type || undefined });
    if (upload.error) throw upload.error;

    const { error } = await this.supabase.client.from('entregable_revisiones').insert({
      entregable_id: entregable.id,
      archivo_path: path,
      archivo_nombre: file.name,
      archivo_tipo: file.type || null,
      archivo_bytes: file.size,
      notas_cambio: notas.trim() || null,
      created_by: this.auth.currentStaff()?.id ?? null
    });

    if (error) {
      await this.supabase.client.storage.from('entregables').remove([path]);
      throw error;
    }
  }

  async signedUrl(path: string, expiresIn = 3600, bucket = 'entregables'): Promise<string> {
    const { data, error } = await this.supabase.client.storage.from(bucket).createSignedUrl(path, expiresIn);
    if (error) throw error;
    return data.signedUrl;
  }

  async listTareas(projectId: number): Promise<TareaEntregable[]> {
    const { data, error } = await this.supabase.client
      .from('tareas_entregable')
      .select('*, responsable:staff_profiles(id, full_name), entregable:entregables(id, nombre, codigo)')
      .eq('proyecto_id', projectId)
      .order('created_at', { ascending: false });
    if (error) throw error;
    return (data ?? []) as unknown as TareaEntregable[];
  }

  async createTarea(projectId: number, draft: TareaDraft): Promise<void> {
    const { error } = await this.supabase.client.from('tareas_entregable').insert({
      proyecto_id: projectId,
      entregable_id: draft.entregable_id || null,
      titulo: draft.titulo.trim(),
      descripcion: draft.descripcion?.trim() || null,
      responsable_id: draft.responsable_id || null,
      fecha_limite: draft.fecha_limite || null,
      created_by: this.auth.currentStaff()?.id ?? null
    });
    if (error) throw error;
  }

  async updateTarea(id: string, changes: Partial<TareaEntregable>): Promise<void> {
    const { error } = await this.supabase.client.from('tareas_entregable').update(changes).eq('id', id);
    if (error) throw error;
  }

  async deleteTarea(id: string): Promise<void> {
    const { error } = await this.supabase.client.from('tareas_entregable').delete().eq('id', id);
    if (error) throw error;
  }

  async listHoras(projectId: number): Promise<RegistroHoras[]> {
    const { data, error } = await this.supabase.client
      .from('registros_horas')
      .select(`
        *,
        usuario:staff_profiles(id, full_name),
        entregable:entregables(id, nombre, codigo),
        tarea:tareas_entregable(id, titulo)
      `)
      .eq('proyecto_id', projectId)
      .order('fecha', { ascending: false })
      .order('created_at', { ascending: false });
    if (error) throw error;
    return (data ?? []) as unknown as RegistroHoras[];
  }

  async createHoras(projectId: number, draft: HorasDraft): Promise<void> {
    const { error } = await this.supabase.client.from('registros_horas').insert({
      proyecto_id: projectId,
      usuario_id: draft.usuario_id,
      entregable_id: draft.entregable_id || null,
      tarea_id: draft.tarea_id || null,
      fecha: draft.fecha,
      horas: draft.horas,
      notas: draft.notas?.trim() || null,
      created_by: this.auth.currentStaff()?.id ?? null
    });
    if (error) throw error;
  }

  async deleteHoras(id: string): Promise<void> {
    const { error } = await this.supabase.client.from('registros_horas').delete().eq('id', id);
    if (error) throw error;
  }

  async listRfis(projectId: number): Promise<ConsultaRfi[]> {
    const { data, error } = await this.supabase.client
      .from('consultas_rfi')
      .select('*')
      .eq('proyecto_id', projectId)
      .order('numero', { ascending: false });
    if (error) throw error;
    return (data ?? []) as unknown as ConsultaRfi[];
  }

  async createRfi(projectId: number, draft: RfiDraft): Promise<void> {
    const { error } = await this.supabase.client.from('consultas_rfi').insert({
      proyecto_id: projectId,
      numero: 0,
      asunto: draft.asunto.trim(),
      pregunta: draft.pregunta.trim(),
      fecha_limite: draft.fecha_limite || null,
      impacto_plazo_dias: draft.impacto_plazo_dias,
      impacto_costo: draft.impacto_costo,
      created_by: this.auth.currentStaff()?.id ?? null
    });
    if (error) throw error;
  }

  async answerRfi(id: string, respuesta: string): Promise<void> {
    const { error } = await this.supabase.client
      .from('consultas_rfi')
      .update({ respuesta: respuesta.trim(), estado: 'RESPONDIDA' })
      .eq('id', id);
    if (error) throw error;
  }

  async setRfiEstado(id: string, estado: ConsultaRfi['estado']): Promise<void> {
    const { error } = await this.supabase.client.from('consultas_rfi').update({ estado }).eq('id', id);
    if (error) throw error;
  }

  async publishRfi(id: string): Promise<void> {
    const { error } = await this.supabase.client.rpc('publicar_consulta_rfi', { p_id: id });
    if (error) throw error;
  }

  async listIncidencias(projectId: number): Promise<IncidenciaBim[]> {
    const { data, error } = await this.supabase.client
      .from('incidencias_bim')
      .select('*')
      .eq('proyecto_id', projectId)
      .order('numero', { ascending: false });
    if (error) throw error;
    return (data ?? []) as unknown as IncidenciaBim[];
  }

  async createIncidencia(projectId: number, draft: IncidenciaDraft): Promise<void> {
    const { error } = await this.supabase.client.from('incidencias_bim').insert({
      proyecto_id: projectId,
      numero: 0,
      especialidad: draft.especialidad,
      descripcion: draft.descripcion.trim(),
      created_by: this.auth.currentStaff()?.id ?? null
    });
    if (error) throw error;
  }

  async updateIncidencia(id: string, estado: IncidenciaBim['estado']): Promise<void> {
    const { error } = await this.supabase.client.from('incidencias_bim').update({ estado }).eq('id', id);
    if (error) throw error;
  }

  async listDocuments(projectId: number): Promise<ProyectoDocumento[]> {
    const { data, error } = await this.supabase.client
      .from('documents')
      .select('id, project_id, contract_id, doc_type, storage_path, description, created_at')
      .eq('project_id', projectId)
      .order('created_at', { ascending: false });
    if (error) throw error;
    return (data ?? []) as unknown as ProyectoDocumento[];
  }
}
