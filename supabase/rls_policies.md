# Políticas RLS — exportación desde Supabase (producción)

**Proyecto:** `jvygjhlkompzylxtaynf.supabase.co` · **Fecha:** 2026-10-08
**Query de origen:**

```sql
select tablename, policyname, cmd, qual, with_check
from pg_policies where schemaname = 'public' order by tablename;
```

| tablename | policyname | cmd | qual | with_check |
|---|---|---|---|---|
| clients | Cliente actualiza su propio perfil | UPDATE | (auth.uid() = auth_user_id) | (auth.uid() = auth_user_id) |
| clients | Cliente ve su propio perfil | SELECT | (auth.uid() = auth_user_id) | null |
| clients | Staff crea clientes | INSERT | null | (EXISTS (SELECT 1 FROM staff_profiles WHERE staff_profiles.id = auth.uid())) |
| clients | Staff gestiona todos los clientes | UPDATE | (EXISTS (SELECT 1 FROM staff_profiles WHERE staff_profiles.id = auth.uid())) | null |
| clients | Staff ve todos los clientes | SELECT | (EXISTS (SELECT 1 FROM staff_profiles WHERE staff_profiles.id = auth.uid())) | null |
| contracts | Cliente ve sus propios contratos | SELECT | (EXISTS (SELECT 1 FROM clients c WHERE c.id = contracts.client_id AND c.auth_user_id = auth.uid())) | null |
| contracts | Staff gestiona todos los contratos | ALL | (EXISTS (SELECT 1 FROM staff_profiles WHERE staff_profiles.id = auth.uid())) | null |
| documents | Cliente ve documentos de sus proyectos | SELECT | (EXISTS (SELECT 1 FROM projects p JOIN clients c ON c.id = p.client_id WHERE p.id = documents.project_id AND c.auth_user_id = auth.uid())) | null |
| documents | Staff gestiona todos los documentos | ALL | (EXISTS (SELECT 1 FROM staff_profiles WHERE staff_profiles.id = auth.uid())) | null |
| payment_milestones | Cliente ve hitos de pago de sus contratos | SELECT | (EXISTS (SELECT 1 FROM contracts ct JOIN clients c ON c.id = ct.client_id WHERE ct.id = payment_milestones.contract_id AND c.auth_user_id = auth.uid())) | null |
| payment_milestones | Staff gestiona todos los hitos de pago | ALL | (EXISTS (SELECT 1 FROM staff_profiles WHERE staff_profiles.id = auth.uid())) | null |
| projects | Clientes actualizan sus proyectos | UPDATE | (auth.uid() = user_id) | null |
| projects | Usuarios pueden actualizar sus propios proyectos | UPDATE | (auth.uid() = user_id) | null |
| projects | Usuarios pueden insertar sus propias solicitudes | INSERT | null | (auth.uid() = user_id) |
| projects | Usuarios pueden ver sus propios proyectos | SELECT | (auth.uid() = user_id) | null |
| projects | clientes ven sus proyectos | SELECT | (user_id = auth.uid()) | null |
| projects | Authenticated users can create projects | INSERT | null | (auth.uid() = user_id) |
| projects | Clientes registran sus solicitudes | INSERT | null | (auth.uid() = user_id) |
| projects | Clientes ven solo sus proyectos | SELECT | (auth.uid() = user_id) | null |
| projects | El staff actualiza todos los proyectos | UPDATE | (EXISTS (SELECT 1 FROM staff_profiles WHERE staff_profiles.id = auth.uid())) | null |
| projects | El staff ve todos los proyectos | SELECT | (EXISTS (SELECT 1 FROM staff_profiles WHERE staff_profiles.id = auth.uid())) | null |
| projects | Los clientes actualizan solo lo suyo | UPDATE | (auth.uid() = user_id) | (auth.uid() = user_id) |
| projects | Los clientes crean solicitudes propias | INSERT | null | (auth.uid() = user_id) |
| projects | Los clientes ven solo sus proyectos | SELECT | (auth.uid() = user_id) | null |
| projects | Users can only see their own projects | SELECT | (auth.uid() = user_id) | null |
| projects | Users can only update their own projects | UPDATE | (auth.uid() = user_id) | null |
| projects | Usuarios gestionan sus propios proyectos | ALL | (auth.uid() = user_id) | (auth.uid() = user_id) |
| quotations | Cliente ve sus propias cotizaciones | SELECT | (EXISTS (SELECT 1 FROM clients c WHERE c.id = quotations.client_id AND c.auth_user_id = auth.uid())) | null |
| quotations | Staff gestiona todas las cotizaciones | ALL | (EXISTS (SELECT 1 FROM staff_profiles WHERE staff_profiles.id = auth.uid())) | null |
| quotations | Cliente crea sus propias cotizaciones | INSERT | null | (EXISTS (SELECT 1 FROM clients c WHERE c.id = quotations.client_id AND c.auth_user_id = auth.uid())) |
| staff_profiles | El staff ve su propio perfil | SELECT | (auth.uid() = id) | null |

## Notas de análisis

- **Modelo de acceso:** políticas permisivas (se combinan con OR). Dos caminos: *cliente* (dueño vía `auth.uid()`) y *staff* (existe fila en `staff_profiles`).
- **`projects` tiene 16 políticas** con alta redundancia (5 SELECT de cliente casi idénticas, 3 INSERT idénticas, 5 UPDATE de cliente equivalentes). No rompen seguridad —PostgreSQL las une con OR— pero ensucian el catálogo y dificultan auditar. Candidatas a consolidar en 3: cliente CRUD propio, staff SELECT/UPDATE total, y eliminar duplicados.
- **`staff_profiles`**: solo existe visibilidad del propio perfil; ningún staff puede listar perfiles de otros (si el panel necesitaba un listado de personal, fallaría).
- **`projects` no tiene INSERT de staff** (solo cliente). No bloquea hoy porque `approve_quotation` es `SECURITY DEFINER`, pero sí bloquearía si el panel crea proyectos manualmente.
- **DELETE**: solo lo permiten las políticas `ALL` (staff sobre contratos/quotas/docs/hitos; cliente sobre sus propios proyectos). El resto de tablas no permite borrar.
