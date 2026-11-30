# Handoff Frontend → SQL (Sistema AIC BIM)

> Objetivo: que otra IA (Claude) pueda **completar el SQL de Supabase** sin adivinar qué espera el frontend.
> Fuente de verdad del frontend: `apps/desktop/src/app/**` (modelos, servicios y rutas).
> Fuente de verdad del SQL actual: `supabase/*.sql`.
> Fecha del análisis: 2026-11-09.

---

## 1. Qué falta (resumen ejecutivo)

1. **CRÍTICO — Falta el DDL de las 7 tablas núcleo.** No existe en el repo ningún `create table` de:
   `projects`, `staff_profiles`, `clients`, `contracts`, `quotations`, `documents`, `payment_milestones`.
   Todos los scripts las usan/alteran pero **nadie puede crear la base desde cero**. `supabase/functions.sql` lo dice explícitamente: *“Pendiente de exportar al repo: DDL de tablas e índices”*.
2. **Falta `is_valid_ruc(text)`.** El frontend la referencia en `core/validators/peru-documents.ts` y los scripts la asumen, pero no está en el repo.
3. **`supabase/apply_pending.sql` está desactualizado.** Solo reúne cotizaciones, `projects.contract_number`, contratos y bucket `contracts`. Faltan 10 scripts (roles, sync, consultoría, obras, maquinaria, logística, finanzas, complementos, correcciones).
4. **No hay migraciones numeradas ni un bootstrap único.** El orden real de dependencias está en la sección 3.
5. **Duplicación de definiciones:** `functions.sql`, `quotations_control.sql` y `apply_pending.sql` redefinen `approve_quotation`/`reject_quotation`. Son idempotentes, pero hay que ejecutarlas en el orden correcto.
6. **Riesgo de orden:** `correcciones_documento.sql` referencia objetos de **todas** las partes (incluido `servicios_catalogo` y `vw_garantias_alertas` de la Parte 10). Debe ejecutarse **al final**.
7. **No hay esquema de Storage completo en un solo script**; los buckets están repartidos: `contracts`, `entregables`, `comprobantes`, `caja-chica`, `logistica`, `maquinaria`, `obras`.

---

## 2. Inventario SQL actual

| Archivo | Qué crea / hace | Estado |
|---|---|---|
| `functions.sql` | `approve_quotation`, `reject_quotation`, `handle_new_user` (export parcial) | Incompleto (faltan DDL) |
| `seguridad_projects.sql` | Endurece RLS de `projects`, trigger `protect_project_columns` | Correr antes de roles |
| `quotations_control.sql` | RLS + RPC de cotizaciones + backfill contrato | Correr antes de roles |
| `contracts_control.sql` | RLS de `contracts` | Correr antes de roles |
| `contracts_storage.sql` | Bucket privado `contracts` + `documents.contract_id` | Requerido |
| `roles_permisos_aprobacion.sql` | roles, permisos, usuario_rol, alcances, delegaciones, aprobaciones, observaciones, publicaciones, helpers y RPCs | Base del resto |
| `configuracion_sync.sql` | configuración empresa, parámetros, detracciones, series, monedas, tipo de cambio, archivos, auditoría, notificaciones, sync | Requerido |
| `consultoria_bim.sql` | miembros, entregables, revisiones, tareas, horas, RFI, incidencias + bucket `entregables` | Requerido |
| `obras_civiles.sql` | presupuestos/APU, insumos, maquinaria base, trabajadores, cronograma, cuaderno, partes, valorizaciones, calidad/SSOMA, requerimientos, documentos + bucket `obras` | Requerido |
| `maquinaria_equipos.sql` | proveedores, documentos/asignaciones/partes/combustible/mantenimiento/costos/alquileres + bucket `maquinaria` | Requerido |
| `logistica_personal.sql` | contactos/cuentas proveedor, requerimientos ítems, cotizaciones, OC, almacén/kardex, herramientas, tareo, certificaciones, EPP + bucket `logistica` | Requerido |
| `finanzas_reportes.sql` | facturación, comprobantes, cobros, detracciones, pagos, caja chica, vistas + buckets `comprobantes`/`caja-chica` | Requerido |
| `complementos_parte10.sql` | preferencias/notificaciones, catálogo servicios, subcontratos, fianzas, licencias, actas, liquidaciones, cierres | Requerido |
| `correcciones_documento.sql` | C1–C22: UUID dispositivo, línea de negocio única, obras hijas, centros de costo, contratos alquiler, revisión técnica, aprobación offline, validaciones, permisos, precisión, dashboard, detracción | **Último** |
| `portal_solo_publicaciones.sql` | Deja al cliente leyendo solo snapshots publicados | **NO ejecutar hasta Fase 5** |
| `*_verificacion.sql` | Preflight, objetos, RLS, integridad y flujos | Ejecutar al final |
| `prueba_seguridad.sql` | Pruebas manuales de seguridad | Opcional |

---

## 3. Orden recomendado de aplicación

```text
0.  [FALTA CREAR] 00_base_schema.sql
      projects, staff_profiles, clients, contracts, quotations,
      payment_milestones, documents + is_valid_ruc() + índice único
 1.  functions.sql                  (corregido: faltaban `;` tras `$function$`)
 2.  configuracion_sync.sql         (antes que roles: crea `quotations.created_by`)
 3.  seguridad_projects.sql         (antes que roles: sus políticas legadas se limpian después)
 4.  quotations_control.sql
 5.  contracts_control.sql
 6.  contracts_storage.sql
 7.  roles_permisos_aprobacion.sql
 8.  consultoria_bim.sql
 9.  obras_civiles.sql
10. maquinaria_equipos.sql
11. logistica_personal.sql
12. finanzas_reportes.sql
13. complementos_parte10.sql
14. correcciones_documento.sql      (siempre el último de las migraciones base)

> Orden ya aplicado en un único bloque en `supabase/00_ejecutar_todo.sql`.
> Después de ejecutar `00_ejecutar_todo.sql` NO vuelvas a ejecutar los scripts
> base individuales (`functions.sql`, `roles_permisos_aprobacion.sql`,
> `correcciones_documento.sql`, etc.): solo verificaciones y, si tu BD venía de
> una versión anterior, `07_integracion_comercial.sql`,
> `08_solicitudes_servicio.sql`, `09_publicaciones_archivos.sql`,
> `10_datos_demo_aprobaciones.sql`, `11_flujo_cliente_cotizacion.sql`,
> `11b_solicitudes_archivos.sql` y `12_datos_demo_cliente_cotizacion.sql`.
> No ejecutar `seguridad_projects.sql`, `quotations_control.sql` ni
> `contracts_control.sql` después de `roles_permisos_aprobacion.sql`:
> reintroducen políticas legales que se solapan con las de permisos.
> Si aparece `42P16 cannot drop columns from view`, vuelve a ejecutar el `00`
> actualizado: ahora elimina `vw_dashboard_finanzas` antes de recrearla.
> Si aparece `GER conserva aprobación de datos maestros`, significa que el `00`
> se detuvo antes de C10/C11; rerun del `00` lo corrige.
> Si aparece `servicios_catalogo_linea_negocio_check` con `MAQUINARIA`, vuelve a
> ejecutar el `00` actualizado: la semilla ya usa el valor canónico `ALQUILER`.
15. 03_precios_mercado_peru.sql     (catálogo con precios Perú 2026; usa ALQUILER)
16. 04_publicar_avance_cliente.sql  (publicación de prueba para el portal del cliente)
17. 05_precios_final.sql            (precios legacy; el canon lo fija después 16_precios_y_costos_100.sql)
18. 06_staff_email.sql              (columna email en staff_profiles; evita staff_profiles_1.email does not exist)
19. 07_integracion_comercial.sql    (propaga cotización → contrato → proyecto → obra y sincroniza montos)
20. 08_solicitudes_servicio.sql     (solicitudes del cliente, precio ING/GER y aprobación de Gerencia)
21. 09_publicaciones_archivos.sql   (descarga del cliente solo para archivos publicados)
22. 10_datos_demo_aprobaciones.sql  (3 por aprobar, 2 aprobados y 2 publicados con archivos)
23. 11_flujo_cliente_cotizacion.sql (publicación por Gerencia y respuesta del cliente)
24. 11b_solicitudes_archivos.sql (GER/ING suben archivos; GER aprueba y publica esos archivos)
25. 12_datos_demo_cliente_cotizacion.sql (solicitudes demo conectadas a cotización publicada)
26. 14_app_cliente_hardening.sql (idempotencia, simulación GER, notificaciones, auditoría, snapshot inmutable y contrato vinculado)
27. 15_datos_demo_obras_maquinaria.sql (5 obras con proyecto/centro de costo y 5 maquinarias con ficha técnica)
28. 16_precios_y_costos_100.sql (catálogo canónico, cotizaciones con total y maquinaria con costo/ingreso)
29. consultoria_bim_verificacion.sql
30. obras_civiles_verificacion.sql
31. maquinaria_equipos_verificacion.sql
32. logistica_personal_verificacion.sql
33. finanzas_reportes_verificacion.sql
34. complementos_verificacion.sql
35. correcciones_documento_verificacion.sql
36. 08_solicitudes_servicio_verificacion.sql
37. 09_publicaciones_archivos_verificacion.sql
38. 10_datos_demo_aprobaciones_verificacion.sql
39. 12_datos_demo_cliente_cotizacion_verificacion.sql
40. 14_app_cliente_hardening_verificacion.sql
41. 15_datos_demo_obras_maquinaria_verificacion.sql
42. 16_precios_y_costos_100_verificacion.sql
--- Fase 5 ---
43. portal_solo_publicaciones.sql  (solo cuando la app Android lea snapshots)
```

> Las publicaciones demo apuntan a `<proyecto_id>/demo/modelo-bim-demo.rvt`,
> `<proyecto_id>/demo/modelo-bim-demo.ifc` y `<proyecto_id>/demo/avance-demo.pdf`
> en el bucket `entregables`. Sube esos archivos si quieres probar descargas reales.

> Los datos demo de obras usan `OBR-DEMO-001` a `OBR-DEMO-005`; las maquinarias usan
> `MAQ-DEMO-001` a `MAQ-DEMO-005`. El estado operativo de las tres primeras sigue siendo
> `ASIGNADO` a obras demo y las otras dos `DISPONIBLE` y `EN_MANTENIMIENTO`. Para que la
> flota muestre costo e ingreso real, las cinco tienen asignación activa de
> `ALQUILER_TERCERO`, parte aprobado del mes y costo cargado a `costos_obra`. Cada obra
> demo tiene presupuesto contractual y valorización aprobada para que no aparezca en `0`.

## 3b. Flujo de solicitudes de servicio y cotización al cliente

1. La app del cliente llama a `public.cliente_solicitar_servicio(p_titulo, p_descripcion, p_tipo, p_unidad, p_cantidad, p_ubicacion, p_fecha_deseada, p_cliente_id, p_solicitud_id)` con la sesión del cliente. El noveno parámetro es opcional y es el UUID generado localmente por la app para idempotencia offline: si se reenvía el mismo `p_solicitud_id`, el RPC devuelve la solicitud existente sin duplicarla. El `14_app_cliente_hardening.sql` elimina la firma anterior de 8 parámetros para que no exista una ruta sin idempotencia. El RPC valida que `clients.auth_user_id = auth.uid()` y crea la solicitud en `PENDIENTE_PRECIO`. El panel también puede capturar la misma entrada con `crear`+`preciar` como simulación interna.
2. Ingeniería propone alcance y precio con `public.preciar_solicitud_servicio(...)`; la solicitud pasa a `COTIZADA`.
3. Gerencia e Ingeniería suben archivos al bucket privado `entregables`, bajo `solicitudes/<solicitud_id>/...`, y los registran con `public.registrar_archivo_solicitud(...)`. Gerencia también puede eliminarlos con `public.eliminar_archivo_solicitud(...)` mientras la solicitud no esté publicada.
4. Gerencia revisa y ejecuta `public.aprobar_precio_solicitud_servicio(...)`. El RPC exige al menos un archivo registrado, congela el precio en una cotización `en_revision` (`estado_comercial = EN_REVISION`) con IGV 18% y deja la solicitud en `APROBADA`.
5. Gerencia ejecuta `public.publicar_cotizacion_solicitud(p_solicitud_id, p_mensaje)`. Esto congela los archivos registrados en `publicaciones.archivos_json` y `snapshot_json -> 'archivos'`, crea/actualiza la aprobación y la `public.publicaciones` de entidad `cotizacion`, vincula `publicacion_id`, marca la solicitud como `PUBLICADA` y deja `quotations.estado_comercial = ENVIADA`.
6. La publicación de una cotización dispara `COTIZACION_PUBLICADA` al usuario cliente vinculado y registra el evento en `public.cliente_eventos`. El snapshot queda protegido por `trg_proteger_publicacion_snapshot`: solo se permiten cambios de respuesta cliente, comentario y anulación; precio, archivos y rutas no se pueden alterar.
7. El cliente acepta o rechaza desde su app con `public.cliente_responder_solicitud(p_solicitud_id, p_acepta, p_cliente_id, p_motivo)`. Solo funciona si la solicitud está `PUBLICADA` y el usuario autenticado pertenece al `client_id`. La respuesta pasa la solicitud a `ACEPTADA`/`RECHAZADA`, actualiza `cliente_acepta`, `cliente_respuesta_en`, `motivo_rechazo`, la publicación (`CONFORME`/`OBSERVADO`) y el estado comercial de la cotización (`ACEPTADA_CLIENTE`/`RECHAZADA_CLIENTE`). También notifica a Gerencia, al cliente y registra auditoría.
8. El panel admin simula la respuesta del cliente con `public.gerente_simular_respuesta_cliente(p_solicitud_id, p_cliente_id, p_acepta, p_motivo)`, restringido a Gerencia. La app cliente real debe seguir usando `cliente_responder_solicitud(...)`; la simulación solo existe para probar el flujo sin una sesión CLI.
9. Después de la aceptación del cliente, Gerencia aprueba la cotización desde `/cotizaciones`: `approve_quotation(...)` crea contrato, proyecto/obra y propaga `monto_contrato`. El trigger `trg_sincronizar_solicitud_contrato` vincula `solicitudes_servicio.contrato_id`, notifica `CONTRATO_GENERADO` al cliente y deja auditoría. El cliente nunca aprobará cotizaciones ni creará contratos directamente.
10. Estados: `PENDIENTE_PRECIO → COTIZADA → APROBADA → PUBLICADA → ACEPTADA` o `RECHAZADA`. Ningún archivo, precio ni avance se muestra al cliente hasta la publicación controlada por Gerencia.
11. La política `publicaciones_archivos_select_cliente` permite URLs firmadas únicamente para las rutas publicadas y no anuladas; las políticas `solicitud_archivos_storage_*` permiten subir/borrar archivos solo a GER/ING. Los archivos de solicitud están limitados al bucket `entregables` y a 50 MB por archivo.

Dependencias duras comprobadas:

- `consultoria_bim` → `publicaciones`, `aprobaciones`, `staff_profiles` (roles script).
- `obras_civiles` → `aprobaciones`, `insumos`, `trabajadores`, `maquinaria`.
- `maquinaria_equipos` → `obras_civiles` (crea `trabajadores`) + `projects`.
- `logistica_personal` → `proveedores` (lo crea `maquinaria_equipos`) + `insumos` + `trabajadores`.
- `finanzas_reportes` → obras, maquinaria, logística.
- `complementos_parte10` → `proveedores`, obras, finanzas, `detraccion_tipos`.
- `correcciones_documento` → **todo lo anterior** (`servicios_catalogo`, `vw_garantias_alertas`, `valorizaciones`, `valorizaciones_alquiler`, `comprobantes`, `cuentas_por_pagar`, etc.).

---

## 4. Contrato del frontend

### 4.1 Rutas (features reales)

| Ruta | Feature | Permiso de guard |
|---|---|---|
| `/login` | Login | público |
| `/dashboard` | Resumen | auth |
| `/cotizaciones` | Cotizaciones | `cotizacion.leer` |
| `/servicios` | Catálogo de servicios | `servicio.leer` |
| `/notificaciones` | Notificaciones | `notificacion.leer` |
| `/proyectos` | Proyectos | `proyecto.leer` |
| `/proyectos/:id` | Ficha proyecto | `proyecto.leer` |
| `/obras` | Obras civiles | `ejecucion.leer` |
| `/obras/:id` | Ficha obra | `ejecucion.leer` |
| `/maquinaria` | Maquinaria y equipos | `maquinaria.leer` |
| `/maquinaria/:id` | Ficha equipo | `maquinaria.leer` |
| `/logistica` | Logística y almacén | `logistica.leer` |
| `/personal` | Personal y tareo | `personal.leer` |
| `/finanzas` | Finanzas | `finanzas.leer` |
| `/reportes` | Reportes | `reporte.leer` |
| `/clientes` | Clientes | `cliente.leer` |
| `/contratos` | Contratos | `contrato.leer` |
| `/por-aprobar` | Bandeja de aprobaciones | `approvalGuard` |
| `/modulos` | Catálogo de módulos | auth |
| `/configuracion` | Configuración | `configuracion.leer` |
| `/usuarios` | Usuarios (placeholder) | `usuario.leer` |

### 4.2 Permisos (catálogo canónico)

Módulos (`packages/core/src/permissions.ts`):

```text
configuracion, usuario, cliente, cotizacion, contrato, proyecto, presupuesto,
ejecucion, valorizacion, maquinaria, parte_maquinaria, mantenimiento, logistica,
personal, tareo, finanzas, comprobante, reporte, auditoria, aprobacion,
publicacion, delegacion, portal, servicio, subcontrato, subcontrato_valorizacion,
garantia, licencia, notificacion, cierre
```

Acciones:

```text
crear, leer, editar, enviar, aprobar, publicar, anular, ver, lote
```

Roles:

```text
GER, ING, RES, ADM, CLI
```

Mapeo legacy → nuevo:

```text
admin            -> GER + ADM
gerencia         -> GER
coordinador      -> ING
especialista_bim -> ING
residente_obra   -> RES
supervisor       -> RES
```

> El SQL `roles_permisos_aprobacion.sql` siembra los módulos base y `complementos_parte10.sql` añade `servicio`, `subcontrato`, `subcontrato_valorizacion`, `garantia`, `licencia`, `notificacion`, `cierre`. Mantener esta correspondencia en `permisos`, `rol_permiso` y `usuario_rol`.

### 4.3 Tablas, vistas, RPC y buckets que usa el frontend

**Tablas (52):**

```text
actas_obra, almacenes, aprobaciones, apu_partidas, asignacion_equipo,
caja_chica_movimientos, caja_chica_rendiciones, cajas_chicas,
carta_fianza_historial, cartas_fianza, cierres_proyecto, clients,
cobros_comprobante, comprobante_items, comprobantes, configuracion_empresa,
configuracion_facturacion, constancias_detraccion, consultas_rfi, contracts,
cotizacion_proveedor_items, cotizaciones_proveedor, cuentas_por_pagar,
detraccion_tipos, documentos_obra, documents, entregable_revisiones,
entregables, epp_entregas, facturas_alquiler, herramienta_entregas,
herramientas, incidencias_bim, insumos, licencias_obra, liquidaciones_obra,
maquinaria, notificaciones, obras, ordenes_compra, pagos_cuenta_pagar,
parametros, partes_diarios, partes_maquinaria, payment_milestones,
preferencias_notificacion, presupuesto_partidas, presupuestos, projects,
proveedores, proyecto_miembros, quotations, registros_horas, requerimientos,
servicios_catalogo, staff_profiles, subcontrato_valorizaciones, subcontratos,
tareas_entregable, trabajadores, valorizaciones, valorizaciones_alquiler
```

**Vistas (25):**

```text
vw_almacen_stock, vw_alquiler_facturable, vw_caja_chica_resumen,
vw_combustible_rendimiento, vw_cotizaciones_comparativo, vw_cuentas_por_cobrar,
vw_cuentas_por_pagar, vw_dashboard_finanzas, vw_documentos_equipo_alertas,
vw_epp_alertas, vw_flota_calendario, vw_flota_resumen, vw_garantias_alertas,
vw_herramientas_entregadas, vw_igv_mensual, vw_kardex,
vw_mantenimiento_alertas, vw_obras_resumen, vw_ordenes_compra_resumen,
vw_personal_alertas, vw_rentabilidad_obra, vw_requerimientos_resumen,
vw_sencico_mensual, vw_stock_minimo, vw_tareo_resumen
```

**RPC principales:**

```text
actualizar_tarifa_staff, actualizar_totales_presupuesto, anular_aprobacion,
anular_comprobante, approve_quotation, aprobaciones_pendientes,
aprobar_aprobacion, aprobar_aprobaciones_lote, aprobar_asiento_cuaderno,
aprobar_gasto_caja_chica, aprobar_precio_solicitud_servicio,
aprobar_rendicion_caja_chica, cliente_responder_solicitud,
cliente_solicitar_servicio, gerente_simular_respuesta_cliente,
aprobar_valorizacion_subcontrato, cerrar_obra, cerrar_proyecto,
crear_aprobacion, crear_comprobante_desde_alquiler,
crear_comprobante_desde_valorizacion, crear_nota_credito,
crear_obra_desde_contrato, crear_orden_compra, crear_presupuesto,
crear_rendicion_caja_chica, emitir_factura_alquiler, enviar_aprobacion,
enviar_orden_compra_aprobacion, enviar_parte_maquinaria_aprobacion,
enviar_presupuesto_aprobacion, enviar_requerimiento_aprobacion,
eliminar_archivo_solicitud, enviar_tareo_aprobacion, enviar_valorizacion_aprobacion,
generar_valorizacion, generar_valorizacion_alquiler,
guardar_preferencia_notificacion, marcar_todas_notificaciones_leidas,
mis_accesos, observar_aprobacion, preciar_solicitud_servicio,
publicar_aprobacion, publicar_consulta_rfi, publicar_cotizacion_solicitud,
recalcular_valorizacion_subcontrato, registrar_archivo_solicitud,
recibir_orden_compra, reemplazar_partidas_presupuesto,
registrar_cobro_comprobante, registrar_inicio_sesion,
registrar_movimiento_almacen, registrar_pago_cuenta_pagar, reject_quotation
```

> Todas existen en `supabase/*.sql` salvo las 7 tablas base y `is_valid_ruc`.

**Storage buckets usados por el frontend:**

```text
contracts     -> PDF de contratos
entregables   -> archivos de entregables
comprobantes  -> XML/CDR/PDF de comprobantes
obras         -> documentos de obra
```

Los scripts también crean `caja-chica`, `logistica`, `maquinaria`.

---

## 5. Modelos TypeScript = contrato de columnas

> Los campos marcados `derivado` no son columnas: los calcula la UI o vienen de una vista/embed.

### 5.1 `Project` — tabla `projects` (id **bigint**)

```ts
id: number (bigint) | project_code: text | title: text | discipline: text
status: text | progress: number | delivery_date: text (legado, varios formatos)
user_id?: uuid | client_id?: uuid | contract_id?: uuid
linea_negocio?: 'BIM'|'OBRA'|'ALQUILER'|'MIXTO'
service_line?: 'consultoria'|'obra'|'alquiler'|'mixto'
client_feedback?, feedback_type?, feedback_location?, feedback_priority?: text
current_version?: text | contract_number?: text
coordinator_name?: text | coordinator_phone?: text
tipo?: 'CONSULTORIA'|'OBRA'|'MIXTO'
ubicacion?: text | ubigeo?: text | latitud?: numeric | longitud?: numeric
responsable_id?: uuid | fecha_inicio?: date | fecha_fin?: date
estado?: 'PLANIFICADO'|'EN_EJECUCION'|'EN_REVISION'|'PAUSADO'|'CERRADO'|'CANCELADO'
centro_costo_id?: bigint | created_at?: timestamptz
// embeds: contract:contracts(contract_number,status), client:clients(...)
```

### 5.2 `Client` — tabla `clients`

```ts
id?: uuid | auth_user_id?: uuid
client_type: 'empresa'|'natural'
full_name: text | company_name?: text
document_type?: 'RUC'|'DNI' | document_number?: text
phone?: text | email?: text | created_at?: timestamptz
linea_negocio?: 'BIM'|'OBRA'|'ALQUILER'|'MIXTO'   // agregada por correcciones
agente_retencion?: boolean | retencion_pct?: numeric // finanzas
```

### 5.3 `Contract` — tabla `contracts`

```ts
id?: uuid | client_id: uuid | contract_number: text (UNIQUE)
linea_negocio?: 'BIM'|'OBRA'|'ALQUILER'|'MIXTO'
service_line: 'consultoria'|'obra'|'alquiler'|'mixto'
modalidad?: 'SUMA_ALZADA'|'PRECIOS_UNITARIOS'|'POR_HORAS'|'ALQUILER'
title: text | signed_date?: date | total_amount?: numeric
status: 'activo'|'finalizado'|'suspendido' | created_at?: timestamptz
```

### 5.4 `Quotation` — tabla `quotations`

```ts
id: uuid | client_id: uuid
tipo?: 'BIM'|'OBRA'|'ALQUILER'|'MIXTO'
service_line: 'consultoria'|'obra'|'alquiler'|'mixto'
title: text | description?: text | discipline?: text | estimated_area?: numeric
status: 'en_revision'|'aprobada'|'rechazada'
estado_comercial?: 'EN_REVISION'|'ENVIADA'|'OBSERVADA_POR_CLIENTE'|'ACEPTADA'|'RECHAZADA'|'VENCIDA'|'ACEPTADA_CLIENTE'|'RECHAZADA_CLIENTE'
fecha_vencimiento_comercial?: date | version_comercial?: integer
publicada_en?: timestamptz | moneda?: text | subtotal?: numeric
igv?: numeric | total?: numeric | servicio_detraccion_id?: uuid
contract_id?: uuid | rejection_reason?: text | created_at: timestamptz
servicio_id?: uuid | servicio_codigo?: text | servicio_nombre?: text
servicio_unidad?: text | servicio_precio_referencial?: numeric
```

### 5.5 `StaffProfile` — tabla `staff_profiles` (id = `auth.users.id`)

```ts
id: uuid | full_name: text | role: legacy role | email?: text
tarifa_hora?: numeric | roles?: RoleCode[]
permissions?: PermissionCode[] | scopes?: UserScope[] | delegations?: UserDelegation[]
trabajador_id?: uuid   // agregada por correcciones
```

### 5.6 `payment_milestones` (¡columnas en inglés!)

```ts
id | contract_id | description | amount | due_date | status ('pendiente'...)
aprobado_ger_por?, aprobado_ger_en?, conformidad_cliente?,
conformidad_registrada_por?, conformidad_registrada_en?   // correcciones
```

### 5.7 `documents`

```ts
id | project_id (bigint) | contract_id (uuid) | uploaded_by (uuid)
doc_type | storage_path | description | created_at
```

### 5.8 `approval.model.ts` — `aprobaciones` / bandeja

```ts
ApprovalRow { id, entidad, entidad_id, version, estado, titulo, obra_id,
  solicitado_por, solicitado_en, comentario, puede_aprobar?, puede_publicar? }
ApprovalObservation { id?, aprobacion_id?, seccion_o_campo, texto, resuelto?, created_at? }
ApprovalState = BORRADOR|EN_REVISION|OBSERVADO|APROBADO|PUBLICADO|ANULADO
```

### 5.9 `consultoria.model.ts`

```ts
ProyectoMiembro { id, proyecto_id: bigint, usuario_id, rol_proyecto, staff? }
Entregable { id, proyecto_id: bigint, codigo?, nombre, especialidad,
  formato, fecha_comprometida?, responsable_id?, horas_presupuestadas,
  revisiones? }
EntregableRevision { id, entregable_id, proyecto_id, numero, version_label,
  archivo_path?, archivo_nombre?, archivo_tipo?, archivo_bytes?,
  notas_cambio?, aprobacion_id?, cliente_estado, cliente_comentario?,
  cliente_respondido_en?, publicada_en?, created_by? }
TareaEntregable { id, proyecto_id, entregable_id?, titulo, descripcion?,
  estado, origen, responsable_id?, fecha_limite? }
RegistroHoras { id, proyecto_id, entregable_id?, tarea_id?, usuario_id,
  fecha, horas, tarifa_hora, costo, centro_costo_id: bigint, notas? }
ConsultaRfi { id, proyecto_id, numero, asunto, pregunta, respuesta?,
  fecha_limite?, impacto_plazo_dias, impacto_costo, estado, origen,
  publicada_en?, publicada_por?, created_by? }
IncidenciaBim { id, proyecto_id, numero, especialidad, descripcion,
  captura_path?, estado, created_by? }
```

### 5.10 `obras.model.ts`

```ts
ObraResumen { id: bigint, project_code, title, status, estado, progress,
  client_id?, contract_id?, contract_number?, fecha_inicio?, fecha_fin?,
  fecha_entrega_terreno?, plazo_dias?, monto_contrato?, residente_id?,
  supervisor_externo?, cliente_nombre?, presupuesto_id?, presupuesto_revision?,
  presupuesto_estado?, presupuesto_total?, monto_valorizado?,
  ultima_valorizacion?, requerimientos_pendientes?, calidad_abiertos?,
  ssoma_abiertos? }
Presupuesto { id, obra_id: bigint, tipo, revision, estado, moneda, origen,
  gastos_generales_pct, utilidad_pct, igv_pct, costo_directo,
  gastos_generales, utilidad, subtotal, igv, total, aprobacion_id?,
  aprobado_en?, publicado_en? }
PresupuestoPartida { id, presupuesto_id, padre_id?, codigo, descripcion,
  unidad?, metrado?, precio_unitario?, parcial, es_titulo, nivel, orden,
  centro_costo_id? }
Insumo { id, codigo, nombre, tipo, unidad, costo_base, moneda, activo,
  stock_minimo?, punto_pedido? }
ApuPartida { id, partida_id, rendimiento, costo_unitario, observacion? }
ApuRecurso { id, apu_id, insumo_id?, tipo, descripcion, unidad, cantidad,
  precio, porcentaje, costo, orden }
Cronograma / CronogramaActividad
CuadernoAsiento { id, obra_id, numero, fecha, tipo, titulo?, descripcion,
  estado, creado_por_nombre?, aprobado_por?, aprobado_en? }
ParteDiario { id, obra_id, fecha, clima?, observaciones?, estado,
  aprobado_por?, aprobado_en?, partidas?, personal?, equipos? }
PartePartida / PartePersonal / ParteEquipo
Valorizacion { id: bigint, obra_id, numero, periodo_inicio, periodo_fin,
  fecha, estado, moneda, metrado_valorizado, acumulado_anterior,
  acumulado_actual, avance_pct, adelanto_pct, retencion_pct,
  amortizacion_adelanto, retencion, subtotal, igv_pct, igv, total,
  aprobacion_id?, cliente_estado, cliente_comentario?,
  cliente_respondido_en?, facturada, facturada_en? }
ValorizacionPartida { id, valorizacion_id: bigint, partida_id,
  metrado_anterior, metrado_periodo, metrado_acumulado, precio_unitario,
  monto_anterior, monto_periodo, monto_acumulado, avance_pct }
ProtocoloCalidad / NoConformidad / CharlaSsoma / InspeccionSsoma / IncidenteSsoma
Requerimiento { id, obra_id, codigo?, descripcion, material?, unidad?,
  cantidad, fecha_requerida?, prioridad, estado, aprobacion_id?,
  solicitado_por? }
DocumentoObra { id, obra_id, nombre, tipo, storage_path, descripcion? }
Trabajador { id, documento?, nombre, cargo?, costo_hora, estado, activo }
Maquinaria { id, codigo, nombre, tipo?, marca?, modelo?, costo_hora,
  estado, activo }
```

### 5.11 `maquinaria.model.ts`

```ts
Equipo { id, codigo, codigo_interno, nombre, tipo, clase, marca, modelo,
  anio, serie_chasis, placa, foto_paths[], propiedad, proveedor_id,
  valor_adquisicion, vida_util, tipo_medidor, lectura_actual,
  ubicacion_actual, obra_actual_id, tarifa_interna_hora,
  tarifa_comercial_hora, tarifa_comercial_dia, costo_operador_hora,
  costo_combustible_hora, costo_mantenimiento_hora,
  costo_depreciacion_hora, costo_hora, estado, activo }
EquipoDocumento { id, equipo_id, tipo, nombre, numero_documento?,
  entidad_emisora?, fecha_emision?, fecha_vencimiento?, storage_path?,
  obligatorio, observacion? }
AsignacionEquipo { id, equipo_id, obra_id?, cliente_id?, proveedor_id?,
  operador_id?, modalidad, fecha_inicio, fecha_fin_prevista, fecha_fin_real?,
  tarifa_unidad, con_operador, con_combustible, estado,
  forzado_por_gerencia, motivo_forzado?, observacion? }
ParteMaquinaria { id, numero?, equipo_id, operador_id?, obra_id?,
  asignacion_id?, partida_id?, frente_trabajo?, fecha, horometro_inicial,
  horometro_final, horas_trabajadas, horas_espera, horas_paradas_falla,
  combustible_galones, actividades?, firma_operador_path?,
  firma_residente_path?, foto_horometro_path?, estado, aprobacion_id?,
  aprobado_por?, aprobado_en?, alerta_horometro, alerta_detalle?,
  modalidad, cliente_id?, proveedor_id?, tarifa_aplicada,
  tarifa_facturable, es_facturable, costo_hora, costo_total,
  monto_facturable }
CombustibleMovimiento { id, equipo_id, obra_id?, parte_id?, proveedor_id?,
  tipo, fecha, galones, precio_unitario, monto, lectura_medidor?, observacion? }
PlanMantenimiento { id, equipo_id, nombre, tipo_intervalo,
  intervalo_valor, alerta_antes, ultimo_servicio_lectura?,
  ultimo_servicio_fecha?, proximo_servicio_lectura?,
  proximo_servicio_fecha?, activo, observacion? }
OrdenTrabajo { id, codigo, equipo_id, plan_id?, obra_id?, proveedor_id?,
  responsable_id?, tipo, estado, fecha_apertura, fecha_cierre?,
  descripcion, reporte_falla?, costo_repuestos, costo_mano_obra,
  costo_total, dias_fuera_servicio?, observacion?, repuestos?, mano_obra? }
OrdenRepuesto / OrdenManoObra
CostoObra { id, obra_id?, equipo_id?, origen, origen_id, fecha,
  categoria, descripcion?, monto }
ValorizacionAlquiler { id: bigint, numero, cliente_id, periodo_inicio,
  periodo_fin, fecha_emision, moneda, subtotal, igv, total,
  detraccion_pct, detraccion_monto, neto_pagar, estado, factura_id? }
FacturaAlquiler { id, valorizacion_id: bigint, cliente_id, serie, numero,
  fecha_emision, moneda, subtotal, igv, total, detraccion_pct,
  detraccion_monto, neto_pagar, estado }
```

### 5.12 `logistica.model.ts`

```ts
Proveedor { id, ruc?, razon_social, nombre_comercial?, tipo?, contacto?,
  telefono?, email?, direccion?, activo, rubro?, es_buen_contribuyente,
  es_agente_retencion, calificacion_puntualidad, calificacion_calidad,
  observacion? }
ProveedorContacto / ProveedorCuenta
RequerimientoResumen { id, codigo?, obra_id: bigint, obra, project_code?,
  descripcion, fecha_requerida?, prioridad, estado, aprobacion_id?,
  solicitado_por?, solicitante?, centro_costo_id?, items,
  monto_estimado, cotizaciones, ordenes }
RequerimientoItem { id, requerimiento_id, insumo_id?, partida_id?,
  descripcion, unidad, cantidad, precio_estimado, fecha_requerida?,
  centro_costo_id?, orden }
CotizacionResumen { id, numero?, requerimiento_id, requerimiento_codigo?,
  proveedor_id, proveedor, fecha, moneda, subtotal, igv, total,
  plazo_dias, validez_dias, estado, observacion?, archivo_path?,
  centro_costo_id?, ranking }
CotizacionItem { id, cotizacion_id, requerimiento_item_id?, descripcion,
  unidad, cantidad, precio_unitario, subtotal, orden }
OrdenCompraResumen { id, numero?, tipo, requerimiento_id?,
  requerimiento_codigo?, proveedor_id, proveedor, fecha_emision,
  fecha_entrega?, moneda, subtotal, igv, total, estado, aprobacion_id?,
  aprobacion_estado?, centro_costo_id?, obra?, items, recibido }
OrdenCompraItem { id, orden_id, requerimiento_item_id?, insumo_id?,
  partida_id?, descripcion, unidad, cantidad, precio_unitario,
  cantidad_recibida, subtotal, centro_costo_id?, orden }
Almacen { id, codigo, nombre, tipo, obra_id?, centro_costo_id?,
  direccion?, responsable_id?, activo }
StockAlmacen (vista vw_almacen_stock)
KardexMovimiento (vista vw_kardex)
MovimientoAlmacen { id, tipo, fecha, almacen_origen_id?, almacen_destino_id?,
  insumo_id, cantidad, costo_unitario, costo_total, centro_costo_id?,
  obra_id?, partida_id?, orden_trabajo_id?, orden_compra_id?,
  requerimiento_id?, guia?, observacion? }
StockMinimo (vista vw_stock_minimo)
Herramienta { id, codigo, nombre, insumo_id?, marca?, modelo?, serie?,
  costo, estado, activo, observacion? }
HerramientaEntrega (vista vw_herramientas_entregadas + tabla herramienta_entregas)
TrabajadorLog { id, documento?, nombre, cargo?, costo_hora, estado, activo,
  tipo, categoria?, tarifa_diaria, tarifa_horaria, sctr_vencimiento?,
  es_operador?, licencia_conducir?, licencia_categoria?,
  licencia_vigente_hasta? }
Certificacion { id, trabajador_id, tipo, nombre, entidad_emisora?,
  fecha_emision?, fecha_vencimiento?, archivo_path?, observacion? }
PersonalAlerta (vista vw_personal_alertas)
TareoResumen (vista vw_tareo_resumen)
TareoDetalle { id, tareo_id, trabajador_id, partida_id?, horas_normales,
  horas_extra, costo_hora, costo_total, centro_costo_id?, observacion? }
EppEntrega { id, obra_id, obra, trabajador_id?, trabajador?, fecha, epp,
  cantidad, talla?, observacion?, firma_path?, fecha_reposicion?,
  insumo_id?, costo, centro_costo_id? }
EppAlerta (vista vw_epp_alertas)
```

### 5.13 `finanzas.model.ts`

```ts
ConfiguracionFacturacion { id, proveedor, ambiente, endpoint?,
  activo, credenciales_ref?, retencion_tasa, leyenda_detraccion,
  serie_factura, serie_boleta, serie_nota_credito, serie_nota_debito }
DetraccionTipo { id, codigo, descripcion, porcentaje, monto_minimo, activo }
Comprobante { id, tipo, origen, origen_id?, cliente_id, obra_id?,
  valorizacion_id?, valorizacion_alquiler_id?, nota_referencia_id?,
  serie, numero?, correlativo?, fecha_emision, fecha_vencimiento?,
  moneda, subtotal, igv, total, detraccion_codigo?, detraccion_pct,
  detraccion_monto, retencion_pct, retencion_monto, neto_pagar, estado,
  proveedor_fe?, xml_path?, cdr_path?, pdf_path?, hash_cpe?, emitido_en?,
  motivo_anulacion?, anulado_en?, observacion?, items? }
ComprobanteItem { id, comprobante_id, descripcion, unidad, cantidad,
  precio_unitario, partida_id?, orden, subtotal }
CuentaPorCobrar (vista vw_cuentas_por_cobrar)
Cobro { id, comprobante_id, fecha, monto, medio_pago, referencia?,
  cuenta_bancaria?, observacion? }
ConstanciaDetraccion { id, comprobante_id, numero, fecha, monto,
  cuenta_bn?, archivo_path?, estado, observacion? }
CuentaPorPagar (vista vw_cuentas_por_pagar)
PagoCuenta { id, cuenta_por_pagar_id, fecha_programada?, fecha_pago?,
  monto, medio_pago, referencia?, observacion?, estado }
CajaChica (vista vw_caja_chica_resumen)
CajaChicaMovimiento { id, caja_id, fecha, tipo, categoria, descripcion,
  proveedor?, numero_comprobante?, monto, centro_costo_id?,
  comprobante_path?, estado, aprobado_por?, aprobado_en?, observacion? }
CajaChicaRendicion { id, caja_id, periodo_inicio, periodo_fin,
  monto_gastos, monto_reposicion, estado, aprobado_por?, aprobado_en?,
  observacion? }
IgvMensual (vw_igv_mensual) | SencicoMensual (vw_sencico_mensual)
RentabilidadObra (vw_rentabilidad_obra)
DashboardFinanzas (vw_dashboard_finanzas)
HitoPendiente (payment_milestones + contracts + clients)
```

### 5.14 `complementos.model.ts`

```ts
NotificacionRow { id, usuario_id, tipo, evento, titulo, mensaje?, entidad?,
  entidad_id?, leida, fecha, por_correo, correo_enviado_en? }
PreferenciaNotificacion { id?, usuario_id?, evento, en_app, por_correo }
ServicioCatalogoRow { id, codigo, nombre, linea_negocio, unidad,
  precio_referencial, tipo_detraccion_id?, descripcion_para_cotizacion?,
  activo, detraccion? }
Subcontrato / SubcontratoPartida / SubcontratoValorizacion /
SubcontratoValorizacionPartida
CartaFianza { id, tipo, banco_o_aseguradora, numero, monto, moneda,
  fecha_emision, fecha_vencimiento, contrato_id?, obra_id?, estado,
  storage_path?, observacion? }
CartaFianzaHistorial
LicenciaObra
ActaObra { id, obra_id, tipo, fecha, descripcion?, storage_path?, estado,
  aprobacion_id?, observaciones? }
ObservacionRecepcion
LiquidacionObra { id, obra_id, monto_contrato, monto_final,
  total_valorizado, adelantos_amortizados, penalidades, fondo_garantia,
  saldo_final, estado, aprobacion_id?, snapshot_json, observacion? }
CierreProyecto { id, project_id, tipo, cerrado_en, rentabilidad_json,
  acta_path?, observacion? }
```

### 5.15 `solicitud-servicio.model.ts` — `public.solicitudes_servicio`

```text
SolicitudServicioEstado =
  PENDIENTE_PRECIO | COTIZADA | APROBADA | PUBLICADA | ACEPTADA | RECHAZADA
SolicitudServicio { id, cliente_id, titulo, descripcion, tipo, unidad, cantidad,
  ubicacion?, fecha_deseada?, estado, moneda, precio_ingeniero?, precio_aprobado?,
  precio_observacion?, motivo_rechazo?, origen, creado_por?, aprobado_por?,
  aprobado_en?, preciado_por?, preciado_en?, ingeniero_responsable_id?,
  cotizacion_id?, publicacion_id?, publicada_por?, publicada_en?,
  cliente_respuesta_en?, cliente_acepta?, contrato_id?, created_at, updated_at }
SolicitudArchivo { id, solicitud_id, nombre, ruta_storage, bucket, tipo_mime?,
  tamano?, uploaded_by?, created_at }
```

`QuotationEstadoComercial` incluye `EN_REVISION`, `ENVIADA`, `ACEPTADA_CLIENTE` y `RECHAZADA_CLIENTE` para sostener el flujo anterior.

---

## 6. Esquema base que Claude debe reconstruir (`00_base_schema.sql`)

> Inferido de modelos, servicios y de los `alter table` existentes. **Verificar contra la base real** (`\d public.projects`, etc.) antes de fijarlo como definitivo.

### 6.1 `is_valid_ruc(text)`

Algoritmo módulo 11 SUNAT (mismo que `core/validators/peru-documents.ts`):

```sql
create or replace function public.is_valid_ruc(p_ruc text)
returns boolean language plpgsql immutable as $$
declare
  v_sum int := 0;
  v_check int;
  v_weights int[] := array[5,4,3,2,7,6,5,4,3,2];
  i int;
begin
  if p_ruc is null or p_ruc !~ '^\d{11}$' then return false; end if;
  for i in 1..10 loop
    v_sum := v_sum + substr(p_ruc, i, 1)::int * v_weights[i];
  end loop;
  v_check := 11 - (v_sum % 11);
  if v_check = 10 then v_check := 0; end if;
  if v_check = 11 then v_check := 1; end if;
  return v_check = substr(p_ruc, 11, 1)::int;
end $$;
```

### 6.2 `clients`

```text
id uuid PK default gen_random_uuid()
auth_user_id uuid UNIQUE references auth.users(id) on delete set null
client_type text not null default 'empresa' check in ('empresa','natural')
full_name text not null
company_name text
document_type text check in ('RUC','DNI')
document_number text
phone text | email text
linea_negocio text not null default 'BIM' check in ('BIM','OBRA','ALQUILER','MIXTO')
agente_retencion boolean not null default false
retencion_pct numeric(6,4) not null default 0.0300
created_at/updated_at timestamptz not null default now()
created_by/updated_by uuid
version integer not null default 1
deleted_at timestamptz | device_id text
sync_status text not null default 'SINCRONIZADO'
  check in ('PENDIENTE','SINCRONIZADO','CONFLICTO')
-- Índices/constraints:
-- unique index on lower(email) where email is not null (evita duplicados por correo)
-- check empresa => is_valid_ruc(document_number); natural => DNI opcional
```

### 6.3 `staff_profiles`

```text
id uuid PK references auth.users(id) on delete cascade
full_name text not null
role text not null default 'coordinador'
  check in ('admin','gerencia','coordinador','especialista_bim','residente_obra','supervisor')
email text
tarifa_hora numeric(14,4)
trabajador_id uuid references public.trabajadores(id) on delete set null
created_at/updated_at timestamptz not null default now()
```

### 6.4 `projects`

```text
id bigint PK (identity/generated)
project_code text not null unique
title text not null
discipline text
status text not null default 'En progreso'
progress numeric(5,2) not null default 0
delivery_date text                        -- legado
user_id uuid references auth.users(id) on delete set null
client_id uuid references public.clients(id) on delete set null
service_line text check in ('consultoria','obra','alquiler','mixto')
linea_negocio text not null default 'BIM' check in ('BIM','OBRA','ALQUILER','MIXTO')
contract_id uuid references public.contracts(id) on delete set null
client_feedback text | feedback_type text | feedback_location text | feedback_priority text
current_version text | contract_number text
coordinator_name text | coordinator_phone text
tipo text check in ('CONSULTORIA','OBRA','MIXTO')
ubicacion text | ubigeo text | latitud numeric(10,7) | longitud numeric(10,7)
responsable_id uuid references public.staff_profiles(id) on delete set null
fecha_inicio date | fecha_fin date
estado text check in ('PLANIFICADO','EN_EJECUCION','EN_REVISION','PAUSADO','CERRADO','CANCELADO')
centro_costo_id bigint
created_at/updated_at timestamptz not null default now()
created_by/updated_by uuid | version integer default 1
deleted_at timestamptz | device_id text
sync_status text not null default 'SINCRONIZADO'
```

### 6.5 `contracts`

```text
id uuid PK default gen_random_uuid()
client_id uuid not null references public.clients(id) on delete restrict
contract_number text not null UNIQUE
service_line text not null check in ('consultoria','obra','alquiler','mixto')
linea_negocio text not null default 'BIM' check in ('BIM','OBRA','ALQUILER','MIXTO')
modalidad text not null default 'SUMA_ALZADA'
  check in ('SUMA_ALZADA','PRECIOS_UNITARIOS','POR_HORAS','ALQUILER')
title text not null
signed_date date | total_amount numeric(14,2)
status text not null default 'activo' check in ('activo','finalizado','suspendido')
created_at/updated_at/created_by/updated_by/version/deleted_at/device_id/sync_status
```

### 6.6 `quotations`

```text
id uuid PK default gen_random_uuid()
client_id uuid not null references public.clients(id) on delete cascade
service_line text not null check in ('consultoria','obra','alquiler','mixto')
tipo text check in ('BIM','OBRA','ALQUILER','MIXTO')
title text not null | description text | discipline text
estimated_area numeric(14,2)
status text not null default 'en_revision' check in ('en_revision','aprobada','rechazada')
estado_comercial text check in ('EN_REVISION','ENVIADA','OBSERVADA_POR_CLIENTE','ACEPTADA','RECHAZADA','VENCIDA','ACEPTADA_CLIENTE','RECHAZADA_CLIENTE')
fecha_vencimiento_comercial date | version_comercial integer not null default 1
publicada_en timestamptz
moneda text not null default 'PEN'
subtotal numeric(14,2) not null default 0
igv numeric(14,2) not null default 0
total numeric(14,2) not null default 0
servicio_detraccion_id uuid references public.detraccion_tipos(id) on delete set null
servicio_id uuid references public.servicios_catalogo(id) on delete set null
servicio_codigo text | servicio_nombre text | servicio_unidad text
servicio_precio_referencial numeric(14,2)
contract_id uuid references public.contracts(id) on delete set null
rejection_reason text
created_at/updated_at/created_by/updated_by/version/deleted_at/device_id/sync_status
```

### 6.7 `payment_milestones`

```text
id uuid PK default gen_random_uuid()
contract_id uuid not null references public.contracts(id) on delete cascade
description text not null
amount numeric(14,2) not null check (amount >= 0)
due_date date
status text not null default 'pendiente'  -- usado por el frontend: 'pendiente'
aprobado_ger_por uuid references auth.users(id) on delete set null
aprobado_ger_en timestamptz
conformidad_cliente boolean not null default false
conformidad_registrada_por uuid references auth.users(id) on delete set null
conformidad_registrada_en timestamptz
created_at/updated_at/created_by/updated_by/version/deleted_at/device_id/sync_status
```

### 6.8 `documents`

```text
id uuid PK default gen_random_uuid()
project_id bigint references public.projects(id) on delete cascade
contract_id uuid references public.contracts(id) on delete cascade
uploaded_by uuid references auth.users(id) on delete set null
doc_type text not null
storage_path text not null
description text
created_at/updated_at/created_by/updated_by/version/deleted_at/device_id/sync_status
-- index on contract_id, index on project_id
```

---

## 7. Correspondencia módulo → tablas/vistas/RPC (para RLS y triggers)

| Módulo UI | Tablas propias | Vistas | RPC principal |
|---|---|---|---|
| Clientes | `clients` | — | — |
| Cotizaciones | `quotations`, `servicios_catalogo`, `detraccion_tipos` | — | `approve_quotation`, `reject_quotation` |
| Contratos | `contracts`, `documents`, `payment_milestones` | — | — |
| Proyectos | `projects` | — | — |
| Aprobaciones | `aprobaciones`, `observaciones`, `publicaciones`, `publicaciones_pendientes` | — | `aprobaciones_pendientes`, `crear_aprobacion`, `enviar_aprobacion`, `aprobar_aprobacion`, `aprobar_aprobaciones_lote`, `observar_aprobacion`, `publicar_aprobacion`, `anular_aprobacion` |
| Consultoría BIM | `proyecto_miembros`, `entregables`, `entregable_revisiones`, `tareas_entregable`, `registros_horas`, `consultas_rfi`, `incidencias_bim` | `v_costos_entregable`, `v_costos_persona` | `actualizar_tarifa_staff`, `publicar_consulta_rfi` |
| Obras | `obras`, `presupuestos`, `presupuesto_partidas`, `insumos`, `insumo_precios`, `apu_partidas`, `apu_recursos`, `cronogramas`, `cronograma_actividades`, `cronograma_dependencias`, `cuaderno_obra`, `cuaderno_obra_fotos`, `partes_diarios`, `parte_*`, `valorizaciones`, `valorizacion_partidas`, `protocolos_calidad`, `ensayos_laboratorio`, `no_conformidades`, `charlas_ssoma`, `charla_asistentes`, `ats_iperc`, `inspecciones_ssoma`, `incidentes_ssoma`, `requerimientos`, `documentos_obra` | `vw_obras_resumen` | `crear_obra_desde_contrato`, `crear_presupuesto`, `reemplazar_partidas_presupuesto`, `actualizar_totales_presupuesto`, `enviar_presupuesto_aprobacion`, `aprobar_asiento_cuaderno`, `generar_valorizacion`, `enviar_valorizacion_aprobacion` |
| Maquinaria | `maquinaria`, `proveedores`, `equipo_documentos`, `asignacion_equipo`, `partes_maquinaria`, `combustible_movimientos`, `planes_mantenimiento`, `ordenes_trabajo`, `orden_trabajo_repuestos`, `orden_trabajo_mano_obra`, `costos_obra`, `cuentas_por_pagar`, `eventos_modulo`, `cotizaciones_alquiler`, `cotizacion_alquiler_items`, `valorizaciones_alquiler`, `valorizacion_alquiler_detalle`, `facturas_alquiler` | `vw_flota_*`, `vw_documentos_equipo_alertas`, `vw_mantenimiento_alertas`, `vw_combustible_rendimiento`, `vw_alquiler_facturable`, `vw_equipo_costos` | `enviar_parte_maquinaria_aprobacion`, `generar_valorizacion_alquiler`, `emitir_factura_alquiler` |
| Logística | `proveedor_contactos`, `proveedor_cuentas`, `requerimiento_items`, `cotizaciones_proveedor`, `cotizacion_proveedor_items`, `ordenes_compra`, `orden_compra_items`, `almacenes`, `almacen_stock`, `movimientos_almacen`, `kardex_movimientos`, `herramientas`, `herramienta_entregas`, `requerimientos` | `vw_requerimientos_resumen`, `vw_cotizaciones_comparativo`, `vw_ordenes_compra_resumen`, `vw_almacen_stock`, `vw_kardex`, `vw_stock_minimo`, `vw_herramientas_entregadas` | `enviar_requerimiento_aprobacion`, `crear_orden_compra`, `enviar_orden_compra_aprobacion`, `recibir_orden_compra`, `registrar_movimiento_almacen` |
| Personal | `trabajadores`, `trabajador_certificaciones`, `epp_entregas`, `tareos`, `tareo_detalle`, `obra_personal` | `vw_personal_alertas`, `vw_epp_alertas`, `vw_tareo_resumen` | `enviar_tareo_aprobacion` |
| Finanzas | `configuracion_facturacion`, `comprobantes`, `comprobante_items`, `cobros_comprobante`, `constancias_detraccion`, `cuentas_por_pagar`, `pagos_cuenta_pagar`, `cajas_chicas`, `caja_chica_movimientos`, `caja_chica_rendiciones` | `vw_cuentas_por_cobrar`, `vw_cuentas_por_pagar`, `vw_caja_chica_resumen`, `vw_igv_mensual`, `vw_sencico_mensual`, `vw_rentabilidad_obra`, `vw_dashboard_finanzas` | `crear_comprobante_desde_valorizacion`, `crear_comprobante_desde_alquiler`, `registrar_cobro_comprobante`, `anular_comprobante`, `crear_nota_credito`, `registrar_pago_cuenta_pagar`, `aprobar_gasto_caja_chica`, `crear_rendicion_caja_chica`, `aprobar_rendicion_caja_chica` |
| Complementos | `preferencias_notificacion`, `notificaciones`, `servicios_catalogo`, `subcontratos`, `subcontrato_partidas`, `subcontrato_valorizaciones`, `subcontrato_valorizacion_partidas`, `cartas_fianza`, `carta_fianza_historial`, `licencias_obra`, `actas_obra`, `observaciones_recepcion`, `liquidaciones_obra`, `cierres_proyecto` | `vw_garantias_alertas`, `vw_licencias_obra_alertas`, `vw_dashboard_finanzas` | `guardar_preferencia_notificacion`, `marcar_todas_notificaciones_leidas`, `recalcular_valorizacion_subcontrato`, `aprobar_valorizacion_subcontrato`, `cerrar_obra`, `cerrar_proyecto` |
| Configuración | `configuracion_empresa`, `parametros`, `detraccion_tipos`, `series_comprobantes`, `monedas`, `tipo_cambio_diario` | — | `registrar_inicio_sesion` |
| Sincronización | `sync_outbox`, `sync_conflictos`, `sync_cursor`, `archivos`, `auditoria` | — | `mis_accesos` |

---

## 8. Operaciones que el SQL debe soportar (payloads reales)

### Cotización

- Insert/update desde `QuotationDraft`: `client_id, tipo, service_line, title, description, discipline, estimated_area, servicio_*`.
- `approve_quotation(p_quotation_id uuid, p_contract_number text, p_coordinator_name text, p_coordinator_phone text)`:
  crea `contracts` + `projects` y actualiza `quotations` en una transacción.
- `contracts.contract_number` debe ser **UNIQUE** (el frontend traduce `contracts_contract_number_key`).

### Contrato

- Insert: `id (UUID v7 cliente), client_id, contract_number, linea_negocio, service_line, modalidad, title, signed_date, total_amount, status, created_at`.
- Al editar, el frontend actualiza `projects.contract_number` por `contract_id`.

### Aprobaciones

- `crear_aprobacion(p_entidad, p_entidad_id, p_titulo, p_obra_id)`.
- `enviar_aprobacion(p_id)`.
- `aprobar_aprobacion(p_id, p_comentario, p_snapshot jsonb, p_archivos jsonb, p_cliente_id)`.
- `aprobar_aprobaciones_lote(p_ids uuid[], p_comentario)`.
- `observar_aprobacion(p_id, p_comentario, p_observaciones jsonb)`.
- `publicar_aprobacion(p_id, p_snapshot, p_archivos, p_cliente_id)`.
- `anular_aprobacion(p_id, p_motivo)`.
- Regla: nadie aprueba lo que creó salvo Gerencia; lote máximo 10.

### Obras

- `crear_obra_desde_contrato(p_contract_id, p_nombre, p_fecha_inicio, p_plazo_dias, p_monto_contrato)`.
- `crear_presupuesto(p_obra_id, p_tipo, p_partidas jsonb, p_gg_pct, p_utilidad_pct, p_igv_pct, p_origen)`.
- `generar_valorizacion(p_obra_id, p_periodo_inicio, p_periodo_fin, p_adelanto_pct, p_retencion_pct, p_igv_pct)`.

### Maquinaria

- `enviar_parte_maquinaria_aprobacion(p_id)`.
- `generar_valorizacion_alquiler(p_cliente_id, p_periodo_inicio, p_periodo_fin)`.
- `emitir_factura_alquiler(p_valorizacion_id, p_serie, p_numero)`.
- Trigger de bloqueo de asignación si hay documentos vencidos (salvo `forzado_por_gerencia`).

### Logística

- `enviar_requerimiento_aprobacion(p_id)`.
- `crear_orden_compra(p_requerimiento_id, p_cotizacion_id, p_tipo, p_fecha_entrega, p_observacion)`.
- `recibir_orden_compra(p_orden_id, p_almacen_id, p_fecha)` → debe mover stock y kardex.
- `registrar_movimiento_almacen(p_tipo, p_almacen_origen_id, p_almacen_destino_id, p_insumo_id, p_cantidad, p_costo_unitario, p_fecha, p_partida_id, p_obra_id, p_orden_trabajo_id)`.

### Personal / tareo

- `enviar_tareo_aprobacion(p_id)`.
- Tabla `tareos` + `tareo_detalle` con cálculo de costo (`costo_hora`, normales/extra).

### Finanzas

- `crear_comprobante_desde_valorizacion(p_valorizacion_id, p_tipo, p_serie)`.
- `crear_comprobante_desde_alquiler(p_valorizacion_id, p_tipo, p_serie)`.
- `registrar_cobro_comprobante(p_comprobante_id, p_monto, p_fecha, p_medio_pago, p_referencia)`.
- `anular_comprobante(p_comprobante_id, p_motivo)`.
- `crear_nota_credito(p_comprobante_id, p_motivo, p_serie)`.
- `registrar_pago_cuenta_pagar(p_cuenta_id, p_monto, p_fecha, p_medio_pago, p_referencia)`.
- `aprobar_gasto_caja_chica(p_movimiento_id, p_observacion)`.
- `crear_rendicion_caja_chica(p_caja_id, p_periodo_inicio, p_periodo_fin, p_monto_reposicion)`.
- `aprobar_rendicion_caja_chica(p_rendicion_id, p_observacion)`.
- Numeración por serie: el código actual usa `max(correlativo)+1`; revisar concurrencia.

### Complementos

- `recalcular_valorizacion_subcontrato(p_id)`.
- `aprobar_valorizacion_subcontrato(p_id)`.
- `cerrar_obra(p_obra_id, p_liquidacion_id)`.
- `cerrar_proyecto(p_project_id)`.

### Auth / acceso

- `mis_accesos()` → `{ roles: [], permisos: [], alcances: [], delegaciones? }`.
- `registrar_inicio_sesion(p_device_id text)` → inserta en `auditoria`.
- Trigger `handle_new_user()`: vincula por email o crea `clients`.

---

## 9. Verificaciones que deben pasar

1. `select proname from pg_proc where pronamespace='public'::regnamespace` contiene las RPC del frontend, incluidas `cliente_solicitar_servicio`, `cliente_responder_solicitud` y `gerente_simular_respuesta_cliente`.
2. `select tablename from pg_tables where schemaname='public'` contiene las 52 tablas del frontend.
3. `select viewname from pg_views where schemaname='public'` contiene las 25 vistas.
4. `select id from storage.buckets` contiene `contracts, entregables, comprobantes, obras` (y `caja-chica, logistica, maquinaria`).
5. `information_schema.columns` confirma `payment_milestones.description/amount/due_date/status`.
6. `projects.id` es `bigint`; todas las FK a proyectos son `bigint`.
7. `contracts.contract_number` tiene índice único.
8. `clients` tiene índice único por `lower(email)` (parcial) y validación de RUC.
9. RLS activo en todas las tablas operativas y políticas por permiso (`tiene_permiso`) o rol (`GER/ADM/ING/RES`).
10. `correcciones_documento_verificacion.sql` en verde antes de probar pantallas.

---

## 10. Prompt corto para Claude

```text
Actúa como DBA de PostgreSQL/Supabase. En el repo D:\AIC BIM\Sistema-AICBIM:
1) Lee docs/handoff_frontend_sql.md (contrato completo del frontend).
2) Lee supabase/*.sql en el orden de la sección 3.
3) Genera supabase/00_base_schema.sql con el DDL de las 7 tablas núcleo,
   is_valid_ruc(), índices únicos, RLS base y triggers handle_new_user.
   No dupliques objetos que ya crean los scripts existentes.
4) Actualiza supabase/apply_pending.sql para que reúna TODOS los scripts
   pendientes en orden idempotente, o crea migraciones numeradas.
5) No ejecutes portal_solo_publicaciones.sql.
6) Al terminar, ejecuta las verificaciones de la sección 9 (o entrega las
   consultas SQL para hacerlo en el SQL Editor de Supabase).
```
