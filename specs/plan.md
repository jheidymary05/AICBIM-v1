# Plan de Arquitectura y Datos — Sistema Interno AIC BIM S.A.C.
**@planner** · v1.0 · Depende de `spec.md`

## 1. Decisión de arquitectura (justificación)

**Stack elegido: Supabase (PostgreSQL + Auth + PostgREST + Storage) como backend único**, en vez de construir un servidor Node/Express o FastAPI desde cero.

| Criterio | Backend propio (Node/FastAPI) | Supabase |
|---|---|---|
| Base de datos relacional | Hay que levantarla y administrarla | Ya es PostgreSQL real, administrado |
| Autenticación (JWT, hashing, recuperación de contraseña) | Hay que programarla | Ya existe y ya está en producción en la app Android |
| API REST | Hay que programar cada endpoint | PostgREST genera la API automáticamente a partir del esquema SQL |
| Autorización por fila (quién ve qué) | Hay que programar middlewares | Row Level Security (RLS) nativo de PostgreSQL |
| Estado actual del proyecto | Se empieza de cero | Ya integrado con la app Android y el panel Angular |
| Documentación de API | Hay que escribirla a mano | PostgREST expone un esquema OpenAPI automático en `/rest/v1/` |

**Decisión:** mantener Supabase. "Contratos de API REST" en este plan se documentan como **vistas y funciones SQL expuestas vía PostgREST**, no como rutas de Express escritas a mano. Esto cumple igual el requisito de "backend documentado antes de integrar clientes" (regla del harness), con una fracción del esfuerzo.

**Stack completo:**
- Base de datos: PostgreSQL 15 (Supabase)
- Autenticación: Supabase Auth (JWT)
- API: PostgREST (autogenerada) + funciones RPC para lógica transaccional (ej. aprobar cotización)
- Almacenamiento de archivos: Supabase Storage
- Admin/Backoffice: Angular 22 + Angular Material (ya existente)
- Cliente: Android nativo, Kotlin + Jetpack Compose (ya existente, pausado)
- Control de versiones: 2 repositorios Git separados (app móvil / sistema interno), backend es el proyecto Supabase compartido por ambos

## 2. Modelo de datos (DDL preliminar)

Extiende el esquema actual (`projects`, `staff_profiles`) sin duplicar entidades: `projects` sigue siendo la tabla central, discriminada por `service_line` entre consultoría y obra, con tablas satélite específicas de cada módulo.

```sql
-- ================================================================
-- NÚCLEO ADMINISTRATIVO
-- ================================================================

create table public.clients (
  id uuid primary key default gen_random_uuid(),
  auth_user_id uuid unique references auth.users(id) on delete cascade,
  client_type text not null check (client_type in ('empresa','natural')),
  full_name text not null,
  company_name text,
  document_type text not null check (document_type in ('DNI','RUC')),
  document_number text not null,
  phone text,
  email text not null,
  created_at timestamptz not null default now()
);

-- NO se crea tabla "staff": se reutiliza la tabla existente "staff_profiles"
-- (evita duplicar la entidad). Solo se amplía el check de roles. [IMPLEMENTADO en T1.1]
alter table public.staff_profiles drop constraint if exists staff_profiles_role_check;
alter table public.staff_profiles add constraint staff_profiles_role_check
  check (role in ('admin','coordinador','gerencia','especialista_bim','residente_obra','supervisor'));

create table public.contracts (
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null references public.clients(id),
  contract_number text unique not null,
  service_line text not null check (service_line in ('consultoria','obra')),
  title text not null,
  signed_date date,
  total_amount numeric(14,2),
  status text not null default 'activo' check (status in ('activo','finalizado','suspendido')),
  created_at timestamptz not null default now()
);

create table public.quotations (
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null references public.clients(id),
  service_line text not null check (service_line in ('consultoria','obra')),
  title text not null,
  description text,
  discipline text,
  estimated_area numeric,
  status text not null default 'en_revision' check (status in ('en_revision','aprobada','rechazada')),
  contract_id uuid references public.contracts(id),
  rejection_reason text,
  created_at timestamptz not null default now()
);

-- La tabla "projects" YA EXISTÍA en producción con id de tipo BIGINT (no uuid).
-- No se recrea: se amplía. [IMPLEMENTADO en T1.3]
-- Consecuencia: toda FK hacia projects debe ser "project_id bigint".
alter table public.projects add column if not exists client_id uuid references public.clients(id);
alter table public.projects add column if not exists service_line text check (service_line in ('consultoria','obra'));
alter table public.projects add column if not exists contract_id uuid references public.contracts(id);

create table public.documents (
  id uuid primary key default gen_random_uuid(),
  project_id bigint references public.projects(id) on delete cascade,
  contract_id uuid references public.contracts(id) on delete cascade,
  uploaded_by uuid references auth.users(id),
  doc_type text not null check (doc_type in ('plano','informe','contrato','otro')),
  storage_path text not null,
  description text,
  created_at timestamptz not null default now()
);

create table public.payment_milestones (
  id uuid primary key default gen_random_uuid(),
  contract_id uuid not null references public.contracts(id) on delete cascade,
  description text not null,
  amount numeric(14,2) not null,
  due_date date,
  status text not null default 'pendiente' check (status in ('pendiente','pagado','vencido')),
  created_at timestamptz not null default now()
);

-- ================================================================
-- MÓDULO CONSULTORÍA / BIM (CIIU 7110)
-- ================================================================

create table public.bim_deliverables (
  id uuid primary key default gen_random_uuid(),
  project_id bigint not null references public.projects(id) on delete cascade,
  discipline text not null,
  lod_level text not null check (lod_level in ('LOD 200','LOD 300','LOD 350','LOD 400','LOD 500')),
  file_format text,
  version_label text,
  storage_path text,
  delivered_at timestamptz not null default now()
);

create table public.clash_detections (
  id uuid primary key default gen_random_uuid(),
  project_id bigint not null references public.projects(id) on delete cascade,
  description text not null,
  location text,
  priority text not null default 'media' check (priority in ('baja','media','alta')),
  status text not null default 'abierta' check (status in ('abierta','resuelta')),
  reported_by uuid references auth.users(id),
  created_at timestamptz not null default now()
);

create table public.project_specialists (
  project_id bigint not null references public.projects(id) on delete cascade,
  staff_id uuid not null references public.staff_profiles(id) on delete cascade,
  role_in_project text,
  primary key (project_id, staff_id)
);

-- ================================================================
-- MÓDULO OBRAS CIVILES (CIIU 4290)
-- ================================================================

create table public.crews (
  id uuid primary key default gen_random_uuid(),
  project_id bigint not null references public.projects(id) on delete cascade,
  name text not null,
  supervisor_staff_id uuid references public.staff_profiles(id)
);

create table public.daily_logs (
  id uuid primary key default gen_random_uuid(),
  project_id bigint not null references public.projects(id) on delete cascade,
  crew_id uuid references public.crews(id),
  log_date date not null,
  weather text,
  personnel_count int,
  machinery_used text,
  materials_used text,
  incidents text,
  created_by uuid references auth.users(id),
  created_at timestamptz not null default now()
);

create table public.bill_of_quantities_items (
  id uuid primary key default gen_random_uuid(),
  project_id bigint not null references public.projects(id) on delete cascade,
  item_code text not null,
  description text not null,
  unit text not null,
  planned_quantity numeric(12,2),
  executed_quantity numeric(12,2) not null default 0,
  unit_price numeric(12,2)
);

create table public.valuations (
  id uuid primary key default gen_random_uuid(),
  project_id bigint not null references public.projects(id) on delete cascade,
  period_month date not null,
  amount numeric(14,2) not null,
  status text not null default 'pendiente' check (status in ('pendiente','aprobada','pagada')),
  created_at timestamptz not null default now()
);

-- ================================================================
-- ÍNDICES
-- ================================================================
create index idx_projects_client on public.projects(client_id);
create index idx_projects_contract on public.projects(contract_id);
create index idx_quotations_client on public.quotations(client_id);
create index idx_documents_project on public.documents(project_id);
create index idx_documents_contract on public.documents(contract_id);
create index idx_bim_deliverables_project on public.bim_deliverables(project_id);
create index idx_clash_project on public.clash_detections(project_id);
create index idx_valuations_project on public.valuations(project_id);
create index idx_daily_logs_project on public.daily_logs(project_id);
create index idx_boq_project on public.bill_of_quantities_items(project_id);
```

### Nota de migración (importante)

La tabla `projects` **ya existe en producción** con otra forma (columnas planas: `project_code`, `title`, `discipline`, `status`, `progress`, `delivery_date`, `user_id`, campos de feedback del cliente). Este DDL es el **esquema objetivo**, no un reemplazo inmediato. La migración real (Fase 1 de `tasks.md`) debe:
1. Crear las tablas nuevas (`clients`, `contracts`, `quotations`, etc.) sin tocar `projects` todavía.
2. Migrar los datos existentes de `projects.user_id` hacia `clients.auth_user_id` (un `insert` poblando `clients` a partir de los usuarios de Auth que ya tienen proyectos).
3. Agregar las columnas nuevas a `projects` (`contract_id`, `client_id`, `service_line`) como nullable al inicio, rellenarlas, y recién después volverlas `not null`.
4. Solo entonces actualizar la app Android y el panel Angular para usar los nombres/columnas nuevos.

## 2.1 Alta de clientes: dos flujos válidos [T1.6]

| Flujo | Cómo ocurre | Resultado |
|---|---|---|
| **A. App primero** | El cliente se registra en la app | Un trigger crea su fila en `clients` automáticamente |
| **B. Sistema primero** | El staff da de alta al cliente (fila en `clients` con `auth_user_id` nulo); el cliente se registra después en la app con el **mismo correo** | El trigger **vincula** la cuenta con la fila existente y enlaza sus proyectos; no se duplica |

```sql
create unique index if not exists clients_email_unique on public.clients (lower(email));

create policy "Staff crea clientes" on public.clients for insert
with check (exists (select 1 from public.staff_profiles where id = auth.uid()));

-- Trigger handle_new_user() en auth.users: script completo en supabase/functions.sql
```

**Regla de seguridad:** vincular por correo solo es seguro si Supabase exige **confirmar el correo** (Authentication → Providers → Email → *Confirm email*). Con la confirmación desactivada (útil en pruebas con correos falsos), cualquiera podría registrarse con el correo de un cliente ajeno y ver sus datos. **Debe activarse antes de uso real.**

## 3. Contratos de API (vía PostgREST + RPC)

PostgREST expone automáticamente cada tabla como endpoint REST (`GET/POST/PATCH/DELETE /rest/v1/<tabla>`), filtrado por RLS según el JWT del usuario. Los contratos a documentar son los que requieren lógica de negocio además del CRUD simple, implementados como funciones SQL (`security definer`) expuestas como RPC:

| Función RPC | Equivalente REST | Descripción |
|---|---|---|
| `approve_quotation(p_quotation_id, p_contract_number, p_coordinator_name, p_coordinator_phone)` *(firma real verificada en producción)* | `POST /rest/v1/rpc/approve_quotation` | Transacción: crea `contracts` + `projects`, actualiza `quotations.status` a `aprobada`. Atómico (todo o nada). |
| `reject_quotation(p_quotation_id, p_reason)` *(firma real verificada en producción)* | `POST /rest/v1/rpc/reject_quotation` | Actualiza estado y guarda el motivo en `quotations.rejection_reason`. |
| `calculate_physical_progress(project_id)` | `GET /rest/v1/rpc/calculate_physical_progress` | Calcula avance acumulado a partir de `bill_of_quantities_items` (ejecutado/planeado). |
| `register_daily_log(...)` | `POST /rest/v1/rpc/register_daily_log` | Inserta parte diario validando que el usuario pertenezca a la cuadrilla/proyecto. |

El resto de operaciones (listar proyectos, ver entregables BIM, editar perfil de cliente) usan el CRUD autogenerado de PostgREST directamente, protegido por RLS — no requieren función custom.

## 4. Capa de Machine Learning (fase 1)

La primera versión corre en el navegador para no añadir latencia ni depender de un servicio externo. Es un modelo logístico explicable con pesos fijos:

- **Señales:** conversión de cotizaciones, pipeline abierto, contratos, valor contratado, proyectos activos, avance del portafolio, actividad reciente, acceso a la app y calidad de ficha (RUC, correo, teléfono).
- **Salidas:** propensión de cierre/renovación (0–100), riesgo de inactividad (0–100), segmento de cartera, prioridad y siguiente mejor acción.
- **Uso:** tarjetas y ficha de Clientes, filtro «prioridad alta» y resumen de cartera en el Dashboard.
- **Evolución:** cuando exista historial suficiente, reemplazar los pesos fijos por un modelo entrenado (p. ej. regresión logística server-side o Supabase Edge Function) y versionar el scoring.

## 5. Escritorio Windows (Tauri 2)

- **Shell:** Tauri 2 sobre Angular 22 y WebView2. Instalador NSIS solo para Windows.
- **Backend:** Supabase Cloud. No se migra a PostgreSQL puro: Supabase ya usa PostgreSQL y aporta Auth, PostgREST, Storage y RLS.
- **Estado actual (legacy):** la app abre con sesión y perfil cacheados; las listas se leen desde IndexedDB si falla la red. Las escrituras se encolan en IndexedDB y se sincronizan en orden al recuperar la conexión; aprobar/rechazar cotizaciones y gestionar PDFs requieren internet. **Debe migrarse a SQLite cifrado y al protocolo de sincronización de la sección 6.**
- **Seguridad actual:** solo `anon`/publishable key en el binario; CSP restringida; caché limpiada al cerrar sesión.
- **Fase 2:** cachear PDFs en disco, auto-update firmado, instalador firmado y pruebas E2E offline/online.

Detalle completo en `specs/desktop.md`.

## 6. Arquitectura objetivo: offline-first, sincronización y publicación

### 6.1 Componentes (ajustados al stack existente)

| Componente | Implementación objetivo |
|---|---|
| App de escritorio (4 usuarios) | Tauri 2 + Angular 22 + **SQLite cifrado (SQLCipher)** + cola de cambios local. |
| API central | **Supabase PostgreSQL** + Storage compatible S3 + Auth + **Edge Functions** para `/sync` y `/portal/*`. |
| Motor de sincronización | Funciones SQL + Edge Functions: push/pull, `server_seq`, conflictos y numeración. |
| Motor de publicación | Función de publicación que congela un snapshot `PUBLICADO`; la app de clientes nunca lee borradores. |
| App de clientes | Android existente; solo consume `/portal/*` de solo lectura. |
| Facturación electrónica | Integración con PSE/OSE **solo desde el servidor**; nunca desde el dispositivo. |

No se migra el motor de base de datos: Supabase ya es PostgreSQL. Lo que se agrega es la capa de sincronización/publicación que PostgREST no cubre, usando Edge Functions y SQL.

### 6.2 Identificadores y campos comunes

- IDs **UUID v7 generados en el dispositivo**, ordenables por tiempo y sin colisiones al crear sin conexión.
- Toda tabla sincronizable lleva: `id`, `created_at`, `updated_at`, `created_by`, `updated_by`, `version` (entero), `deleted_at`, `device_id`, `sync_status` (`PENDIENTE | SINCRONIZADO | CONFLICTO`).
- El servidor agrega `server_seq` incremental para el cursor de recepción.

### 6.3 Envío y recepción

- Cada cambio local se guarda en `sync_outbox` (`id`, `entidad`, `entidad_id`, `operacion`, `payload`, `version_base`, `fecha`).
- Con conexión, los cambios se envían en el mismo orden en que se hicieron.
- `GET /sync?desde=<cursor>` devuelve cambios ordenados por `server_seq` incremental.
- El push debe ser idempotente: reintentar un cambio no duplica registros ni numeraciones.

### 6.4 Conflictos

- **Datos maestros** (`clientes`, `proveedores`, `equipos`, `trabajadores`): fusión campo por campo. Si el mismo campo cambió en ambos lados, gana el último cambio y el valor descartado queda en `sync_conflictos` para revisión.
- **Documentos con valor legal o económico** (`cotizaciones`, `contratos`, `valorizaciones`, `comprobantes`, `partes diarios aprobados`): **nunca** se fusionan. Se marcan `CONFLICTO` y decide la Gerente.

### 6.5 Acciones que requieren conexión

Publicar al cliente, emitir comprobantes electrónicos, crear usuarios y cambiar permisos. Sin conexión quedan en cola con aviso visible y se ejecutan al reconectar.

### 6.6 Numeración

- Sin conexión: número provisional `TMP-<dispositivo>-<n>`.
- El servidor asigna el número oficial (por ejemplo `COT-2026-0042`) al sincronizar.
- Los comprobantes SUNAT se numeran **solo en el servidor**.

### 6.7 Archivos pesados

Modelos BIM, planos y fotos se suben por partes y con hash **SHA-256** para no duplicar. En la PC se descargan solo cuando se necesitan, no todos de una vez.

### 6.8 Indicador de estado

Siempre visible en la barra superior: **En línea / Sin conexión / N cambios pendientes / N conflictos**.

### 6.9 Seguridad

- Inicio de sesión con usuario y contraseña.
- Sin conexión, la sesión se valida contra un hash local con vencimiento: tras **7 días sin sincronizar**, el usuario debe reconectarse.
- Los permisos se verifican en la app (pantallas) **y en el servidor** al sincronizar; se rechaza lo que el rol no podía hacer.
- Respaldo automático diario de la base local y respaldo del servidor.
- Bloqueo de pantalla por inactividad.
- Registro de cada inicio de sesión.

### 6.10 Brecha actual y orden de migración

Hoy existe offline parcial con IndexedDB y cola de escrituras, pero **no** SQLite cifrado, ni `sync_outbox`, ni `/sync`, ni snapshots `PUBLICADO`, ni `/portal/*`. La migración se ejecuta en la Fase 9 de `tasks.md`; hasta completarla, el modo offline sigue siendo el legacy de la sección 5.

### 6.11 Tablas base de configuración, archivos y control

| Tabla | Propósito |
|---|---|
| `configuracion_empresa` | Datos fiscales, logo, firma de Gerencia, cuentas bancarias y cuenta de detracciones del Banco de la Nación. Fila única. |
| `parametros` | IGV, UIT, SENCICO, límites de aprobación, moneda base y vigencia. Fila única editable. |
| `detraccion_tipos` | Código, descripción, porcentaje y monto mínimo. |
| `series_comprobantes` | Tipo, serie, correlativo, ambiente y estado. |
| `monedas` | Códigos ISO, nombre y símbolo. |
| `tipo_cambio_diario` | Compra/venta por fecha y par de monedas. |
| `archivos` | Metadatos, hash SHA-256, ruta Storage, entidad, versión y etiquetas. |
| `auditoria` | Usuario, acción, entidad, antes/después, IP, dispositivo y fecha. Solo lectura. |
| `notificaciones` | Avisos por usuario, entidad y estado de lectura. |
| `sync_outbox` | Cola de cambios del servidor con `server_seq` incremental. |
| `sync_conflictos` | Valores local/servidor, campo, versiones y resolución. |
| `sync_cursor` | Último `server_seq` sincronizado por dispositivo. |

El DDL ejecutable está en `supabase/configuracion_sync.sql`, con RLS, triggers de auditoría, `updated_at`/`version` y datos iniciales.

### 6.12 Criterios de aceptación de esta parte

- Crear, editar y anular un registro de prueba sin internet; al reconectar se sincroniza sin perder datos.
- Dos PCs editan el mismo campo de un cliente sin conexión: gana el último cambio y el valor descartado aparece en `sync_conflictos`.
- Dos PCs editan la misma cotización sin conexión: queda `CONFLICTO` y no se fusiona.
- Un registro creado sin conexión recibe su número oficial al sincronizar.
- El indicador de conexión y pendientes refleja el estado real.
- Cada acción queda en auditoría con usuario, dispositivo y fecha.
- Los parámetros tributarios se cambian desde `/configuracion` sin tocar el código.

**Siguiente documento:** `tasks.md` — fases de implementación.