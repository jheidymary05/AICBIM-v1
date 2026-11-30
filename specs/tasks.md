# Tareas de Implementación — Sistema Interno AIC BIM S.A.C.
**@planner** · v1.1 · Depende de `spec.md` y `plan.md`

> Regla del harness: ninguna fase se da por aprobada con pruebas o compilación en rojo.
> `@implementer` ejecuta una tarea a la vez y actualiza `MEMORY.md` al cerrar cada bloque.
> `@reviewer` valida RF por RF antes de dar visto bueno para pasar a la fase siguiente.

---

## Fase 1 — Base de Datos y Autenticación (fundación)
- [x] T1.1 Crear tablas núcleo: `clients`, `contracts`, `quotations`, `payment_milestones`, `documents`. Ampliar roles de `staff_profiles`.
- [x] T1.2 Migrar usuarios existentes de `auth.users` hacia `clients`.
- [x] T1.3 Ampliar `projects` con `client_id`, `service_line`, `contract_id` (nullable; sin contratos retroactivos para datos de prueba).
- [x] T1.4 Políticas RLS de las 5 tablas nuevas (cliente ve lo suyo; staff ve todo).
- [x] T1.5 Funciones RPC `approve_quotation` y `reject_quotation` (probadas con datos reales). Se agregó `quotations.rejection_reason` tras detectar que el motivo no se guardaba.
- [ ] T1.6 Alta de clientes en dos flujos (índice único por correo, política de inserción para staff, trigger `handle_new_user` que crea o **vincula** la ficha; RF-007, RF-008, RF-009). Verificado: flujo A y el índice único. Falta: probar el flujo B con un correo nuevo.
- [ ] T1.9 Reglas de cliente: empresa o entidad con RUC válido (dígito verificador), persona natural solo con nombre; `projects.user_id` y `clients.email` opcionales. Script listo; falta ejecutarlo en Supabase.
- [x] T1.10 Seguridad de `projects`: 16 políticas duplicadas reemplazadas por un conjunto mínimo y candado por columna (`supabase/seguridad_projects.sql`). Verificado en producción: el trigger existe, es el único sobre la tabla y rechaza el cambio de estado de un cliente con el mensaje esperado. Falta confirmar desde el panel (edición como admin) y desde la app (enviar consulta).
- [ ] T1.7 Panel Angular: pantalla **Clientes** en grilla de tarjetas con alta/edición en cajón, KPIs clicables, búsqueda, filtros, orden por prioridad ML, ficha lateral, conteo de proyectos/contratos/cotizaciones, valor de cartera y accesos a nueva cotización y contratos. Implementado y compilado; falta probarlo en pantalla.
- [x] T1.12 **Machine Learning de cartera**: scoring local explicable de propensión, riesgo, segmento y siguiente mejor acción por cliente (`core/ml/client-intelligence.ts`), integrado en tarjetas, ficha y resumen del Dashboard. Compilado; falta validar visualmente.
- [ ] T1.8 Panel Angular: Cotizaciones lee `quotations` y usa las funciones RPC `approve_quotation` / `reject_quotation`. Ampliado a CRUD, búsqueda, filtros, detalle y contrato generado; acciones de gestión para `admin`/`gerencia`. Compilado; falta probarlo en pantalla y ejecutar `supabase/apply_pending.sql` (incluye Cotizaciones).
- [ ] T1.11 Panel Angular: módulo **Contratos** (`/contratos`) en grilla de tarjetas con cajón de detalle para alta, edición, búsqueda, filtros, monto, estado, asignación a proyectos sin contrato y **PDF del contrato** (subir, reemplazar, ver en visor y abrir en pestaña). Acceso para `admin`/`gerencia`; proyecto puede crear/asignar desde su ficha. Compilado; falta probarlo en pantalla y ejecutar `supabase/apply_pending.sql` (incluye Contratos y PDFs).

- [ ] T1.11 Contratos y PDF: columna `documents.contract_id`, bucket privado `contracts`, políticas de Storage y número de contrato en proyectos. Scripts listos (`01_contratos_documentos.sql`, `02_storage_contratos.sql`); falta ejecutarlos y verificar.

**Panel rediseñado:** login, resumen, cotizaciones, proyectos, clientes y módulos usan un solo lenguaje visual y el modelo nuevo (`clients`, `quotations`). Compilado y verificado con build de producción; falta revisarlo en pantalla.

**Criterio de salida de Fase 1:** un cliente puede cotizar desde la app, el staff aprueba desde el panel y se genera contrato + proyecto; y un cliente creado primero en el panel se vincula al registrarse en la app sin duplicarse.

**Pendiente de seguridad antes de uso real:** activar *Confirm email* en Supabase Auth (RNF-007).

---

## Fase 2 — Módulo Consultoría / BIM (CIIU 7110) — *BIM Studio & Dossier*
- [ ] T2.1 Crear tablas `bim_deliverables` (LOD 200–500), `clash_detections`, `project_specialists` (con `project_id bigint`).
- [ ] T2.2 RLS: especialista BIM solo ve/edita proyectos donde está asignado; cliente en solo lectura.
- [ ] T2.3 Vista `project_lod_summary` (último LOD entregado por proyecto).
- [ ] T2.4 Panel Angular: gestión de entregables BIM e interferencias.

**Criterio de salida:** un especialista registra un entregable y una interferencia; el cliente ve el LOD actualizado.

---

## Fase 3 — Módulo Obras Civiles (CIIU 4290) — *FieldOps & Works*
- [ ] T3.1 Crear tablas `crews`, `daily_logs`, `bill_of_quantities_items`, `valuations` (con `project_id bigint`).
- [ ] T3.2 RLS: residente gestiona sus proyectos; supervisor aprueba partes diarios.
- [ ] T3.3 Función RPC `calculate_physical_progress`.
- [ ] T3.4 Panel Angular: partes diarios, metrados y valorizaciones.

**Criterio de salida:** se registra un parte diario y una valorización; el avance físico se calcula desde los metrados.

---

## Fase 4 — Reportes y Panel Gerencial
- [ ] T4.1 Vistas agregadas: ingresos por línea de servicio, proyectos por estado, valorizaciones pendientes.
- [ ] T4.2 Dashboard Angular para rol `gerencia` con KPIs de ambas líneas de negocio.
- [ ] T4.3 Exportación básica (CSV).

---

## Fase 5 — Reconexión de la App Android
- [ ] T5.1 Actualizar modelos Kotlin a los nuevos nombres de columna.
- [ ] T5.2 "Mis Cotizaciones" debe crear registros en `quotations` en vez de `projects`.
- [ ] T5.3 Pruebas de regresión: login, cotizar, ver proyecto, perfil.
- [ ] T5.4 Quitar los proyectos de ejemplo de `HomeScreen` y mostrar un estado vacío. Entregado en `MainActivity.kt`; falta probarlo.
- [ ] T5.6 Corregir `Project.id` a `Long?` (la columna `projects.id` es bigint) para que la app lea los proyectos reales; los errores de lectura ahora se registran en Logcat (etiqueta `AIC_BIM`).
- [ ] T5.5 Registro: pedir el RUC cuando el cliente es empresa o entidad.

> **Importante:** hasta completar T5.2 la app sigue guardando las cotizaciones en `projects`, por lo que no aparecen en la pantalla Cotizaciones del panel (que ya lee `quotations`).

---

## Fase 6 — Personal y Nómina — *Talent & Payroll Hub*
- [ ] T6.1 Especificar tablas de personal, asignaciones y asistencia (RF-030 a RF-032) en `plan.md`.
- [ ] T6.2 Implementar tablas, RLS y pantallas del panel.

## Fase 7 — Maquinaria y Recursos — *Fleet & Asset Control*
- [ ] T7.1 Especificar tablas de equipos, uso diario y mantenimiento (RF-040 a RF-042) en `plan.md`.
- [ ] T7.2 Implementar tablas, RLS y pantallas del panel.

---

## Fase 8 — Escritorio Windows
- [x] T8.1 Inicializar Tauri 2 con Angular 22, Rust estable, ventana 1440×900, identificador, NSIS e iconos del logo.
- [x] T8.2 Empaquetar IBM Plex Sans/Mono y Material Icons localmente; eliminar la dependencia de Google Fonts.
- [x] T8.3 Modo offline parcial legacy: caché IndexedDB de listas, perfil de personal local, franja de estado, cola de escrituras con sincronización automática y contador de pendientes. **Se reemplaza por la Fase 9 (SQLite cifrado + sincronización).**
- [x] T8.4 Abrir URLs externas (PDF firmado) con el navegador del sistema mediante Tauri opener.
- [ ] T8.5 Cachear PDFs en disco con Tauri y abrirlos con el visor del sistema.
- [ ] T8.6 Auto-update firmado y canal de actualizaciones.
- [ ] T8.7 Firmar el instalador y probarlo en un equipo Windows limpio.
- [ ] T8.8 Pruebas end-to-end de los flujos offline/online y de roles.

**Estado:** builds de Angular producción, Tauri debug y release verificados. Instalador NSIS generado en `src-tauri/target/release/bundle/nsis/AIC BIM_0.1.0_x64-setup.exe` (5.39 MiB). Falta prueba visual, firma y prueba en equipo limpio.

---

## Fase 9 — Offline-first, sincronización, publicación y seguridad
> Depende de la arquitectura objetivo de `plan.md` §6. Reemplaza el offline parcial de T8.3.
> Regla: los documentos legales/económicos nunca se fusionan; decide Gerencia.

- [x] T9.1 UUID v7 en dispositivo, `device_id` local y modelo común de sincronización (`SyncFields`, `OutboxEntry`, `SyncConflict`).
- [x] T9.2 Indicador de estado siempre visible en la barra superior: En línea / Sin conexión / N pendientes / N conflictos.
- [ ] T9.3 SQLite cifrado (SQLCipher) en Tauri, con migraciones locales y respaldo diario automático.
- [ ] T9.4 Tabla local `sync_outbox` y reproducción ordenada; migrar las escrituras de IndexedDB al outbox SQLite.
- [ ] T9.5 Servidor: tablas `sync_outbox`, `sync_conflicts`, `sync_cursors`, `server_seq` y funciones de push/pull.
- [ ] T9.6 Endpoints `POST /sync/push` y `GET /sync?desde=<cursor>` (Edge Functions) con idempotencia y control de permisos.
- [ ] T9.7 Motor de conflictos: fusión campo por campo para maestros y bloqueo `CONFLICTO` para documentos legales/económicos.
- [ ] T9.8 Numeración provisional `TMP-<dispositivo>-<n>` y asignación oficial en servidor; SUNAT solo en servidor.
- [ ] T9.9 Archivos por partes con SHA-256, deduplicación y descarga bajo demanda.
- [ ] T9.10 Motor de publicación: snapshots `PUBLICADO` congelados y endpoints `/portal/*` de solo lectura para la app de clientes.
- [ ] T9.11 Integración PSE/OSE desde el servidor para boleta y factura electrónica.
- [ ] T9.12 Seguridad: hash local de sesión con vencimiento a 7 días, bloqueo por inactividad y registro de inicios de sesión.
- [ ] T9.13 Respaldo del servidor y restauración probada.
- [ ] T9.14 Pruebas E2E: crear sin conexión, sincronizar en orden, resolver conflictos, publicar y leer desde `/portal/*`.
- [x] T9.15 Crear tablas base `configuracion_empresa`, `parametros`, `detraccion_tipos`, `series_comprobantes`, `monedas`, `tipo_cambio_diario`, `archivos`, `auditoria`, `notificaciones`, `sync_outbox`, `sync_conflictos` y `sync_cursor`, con RLS, auditoría y datos iniciales (`supabase/configuracion_sync.sql`). **Falta ejecutarlo en Supabase.**
- [x] T9.16 Configuración editable de parámetros tributarios en `/configuracion` (IGV, UIT, SENCICO, límites, moneda y vigencia), con guardado online/offline y auditoría.
- [ ] T9.17 Ejecutar y verificar `supabase/configuracion_sync.sql` en producción: tablas, RLS, triggers de auditoría y seed.
- [ ] T9.18 Probar los criterios de aceptación de sincronización y conflictos de `plan.md` §6.12.
- [x] T9.19 Registrar cada inicio de sesión en `auditoria` con usuario, email, IP y dispositivo mediante el RPC `registrar_inicio_sesion(p_device_id)`.

**Criterio de salida:** dos dispositivos pueden crear y sincronizar sin colisiones; un documento legal en conflicto queda bloqueado para Gerencia; la app de clientes solo ve snapshots publicados; y el estado de sincronización es visible en todo momento.

---

## Antes de entregar el proyecto
- [ ] Borrar cuentas y datos de prueba (Authentication → Users y tablas `projects`, `quotations`, `contracts`, `clients`).
- [ ] Dejar 1 cliente demo y 1 staff demo funcionales.
- [ ] Verificar que las políticas RLS sigan activas en todas las tablas.