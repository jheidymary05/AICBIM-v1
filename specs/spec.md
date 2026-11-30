# Especificación Funcional — Sistema Interno AIC BIM S.A.C.
**@planner** · Spec-Driven Development · v1.0

## 0. Contexto y alcance de esta fase

AIC BIM S.A.C. (RUC 20603778597) opera dos líneas de negocio:
- **CIIU 7110** (principal): Consultoría técnica, arquitectura e ingeniería — expedientes técnicos, modelado y coordinación BIM.
- **CIIU 4290** (secundaria): Obras civiles y construcción — ejecución física, valorizaciones, metrados, recursos de campo.

Esta especificación cubre el **Sistema Interno Base** (backend/core). La app móvil de clientes (`AICBIM_App`) queda pausada hasta que este núcleo esté completo, pero **ya existe y ya está parcialmente integrada** con el backend elegido (ver `plan.md` — decisión de arquitectura).

### Estado real del proyecto (corrige el diagnóstico inicial)

A diferencia del diagnóstico que asumía "no existe base de datos ni integración backend", el estado real es:
- Existe una base de datos PostgreSQL (gestionada por Supabase) con autenticación y una tabla `projects` en uso.
- La app Android (`AICBIM_App`) ya tiene login, registro, recuperación de contraseña y solicitud de cotizaciones funcionando contra esa base.
- Existe un panel web interno (Angular) con roles `admin`/`coordinador`, conectado a la misma base, con RLS activo.

Esta especificación **extiende** ese esquema — no lo reemplaza — para cubrir formalmente los dos CIIU y preparar el módulo de obras civiles, que aún no existe.

### 0.1 Contexto de la empresa (precargado en Configuración)

- **Razón social:** AIC BIM S.A.C.
- **RUC:** 20603778597
- **Tipo:** Sociedad Anónima Cerrada
- **Actividad principal:** CIIU 7110, actividades de arquitectura e ingeniería y consultoría técnica.
- **Actividad secundaria:** CIIU 4290, construcción de otras obras de ingeniería civil.
- **Domicilio fiscal:** Jr. Sarita Colonia S/N, Ayacucho, Huamanga, Ayacucho.
- **Régimen:** Régimen MYPE Tributario. Afecta a IGV y a SENCICO.
- **Comprobantes electrónicos:** hoy solo boleta. El sistema debe soportar factura electrónica desde el diseño para clientes con RUC (empresas, municipalidades, gobierno regional).

La empresa tiene dos líneas que comparten clientes, personal y dinero, pero se operan distinto:

- **Ingeniería / Consultoría BIM (CIIU 7110):** expedientes técnicos, modelado, planos y supervisión. Se mide en entregables y horas.
- **Obras civiles / Construcción civil (CIIU 4290):** construcción. Se mide en partidas, metrados, avance físico, materiales y maquinaria.

La maquinaria se usa en ambas líneas y también puede alquilarse a terceros.

### 0.2 Principios obligatorios

1. **Funciona sin internet:** la app de escritorio trabaja al 100% sobre una base de datos local. Internet solo se usa para sincronizar y publicar.
2. **Nada llega al cliente sin aprobación de Gerencia:** la app de clientes solo lee datos en estado `PUBLICADO`, desde una copia congelada (snapshot), nunca desde el borrador.
3. **Módulos separados por área:** cada módulo tiene sus propias tablas, servicios y pantallas. Los módulos se comunican por IDs y eventos; un módulo nunca modifica directamente las tablas de otro.
4. **Todo queda registrado:** quién creó, cambió, aprobó, publicó o anuló algo, cuándo y desde qué dispositivo.
5. **Nada se borra de verdad:** se anula o se archiva (soft delete). Un documento aprobado no se edita; se crea una nueva versión.
6. **Parámetros tributarios configurables:** IGV, detracciones, SENCICO, UIT, series de comprobantes y tipo de cambio viven en tablas de configuración, nunca escritos en el código.

> Estado actual del panel: la separación visual ya distingue Operación general, Ingeniería (CIIU 7110), Obras civiles y construcción civil (CIIU 4290), Administración y App de clientes. La app móvil se muestra aparte y pausada. La base local completa y el flujo de snapshots publicados aún son tareas pendientes; hoy el escritorio usa offline parcial.

---

## 1. Módulo Núcleo Administrativo / Clientes

| ID | Requisito Funcional |
|---|---|
| RF-001 | El sistema debe registrar clientes como **empresa** o **persona natural**, con documento de identidad (RUC u DNI respectivamente). |
| RF-002 | El sistema debe permitir que un cliente autenticado solicite una **cotización** indicando línea de servicio (consultoría u obra), tipo de proyecto y disciplinas involucradas. |
| RF-003 | El sistema debe permitir que el staff **apruebe o rechace** una cotización; al aprobarla, debe generarse un **contrato** y un **proyecto** vinculados. |
| RF-004 | El sistema debe mantener un **repositorio documental** por proyecto (planos, informes, contratos), con registro de quién subió cada archivo y cuándo. |
| RF-005 | El sistema debe registrar **hitos de pago** por contrato, con monto, fecha de vencimiento y estado (pendiente/pagado/vencido). |
| RF-006 | El sistema debe permitir editar el perfil del cliente (nombre, documento, teléfono) sin exponer datos de otros clientes. |
| RF-007 | El **staff** debe poder dar de alta un cliente manualmente (sin que este haya instalado la app), con sus datos comerciales y documento (RUC/DNI). |
| RF-008 | Cuando un cliente dado de alta por el staff se registre en la app con el **mismo correo**, el sistema debe **vincular** su cuenta a la ficha existente (con sus contratos y proyectos), sin crear un cliente duplicado. |
| RF-009 | Cuando un cliente se registre en la app sin ficha previa, el sistema debe crear su ficha de cliente automáticamente. |

**RNF:**
- RNF-001: Todo acceso a datos de clientes debe estar restringido por fila (RLS) según el usuario autenticado.
- RNF-002: Los documentos deben almacenarse cifrados en reposo (estándar de Supabase Storage).
- RNF-003: Las contraseñas nunca se almacenan en texto plano (delegado a Supabase Auth).
- RNF-004: Validación estricta de entradas en frontend y base de datos (restricciones `check`, tipos, longitudes) para mitigar inyección SQL, XSS y manipulación de parámetros (OWASP Top 10).
- RNF-005: El frontend jamás contiene la `service_role key`; solo la `anon key`, protegida por RLS.
- RNF-006: Los roles se verifican en cada operación en la base de datos (RLS y funciones `security definer` que validan `auth.uid()`), no solo ocultando botones en la interfaz.
- RNF-007: La confirmación de correo debe estar activa en producción, porque la vinculación de clientes por correo (RF-008) depende de ella.
- RNF-008: La aplicación se distribuye para Windows con Tauri 2 y WebView2. Debe abrir con una sesión válida y datos cacheados aunque no haya internet.
- RNF-009: La app de escritorio debe trabajar al 100% sobre una base de datos local; internet solo se usa para sincronizar y publicar. **Estado actual:** offline parcial (lectura desde caché y escrituras en cola local); la migración a base local completa es un requisito pendiente. Aprobar/rechazar cotizaciones y gestionar PDFs aún requieren conexión.
- RNF-010: El caché local se limpia al cerrar sesión y nunca contiene la `service_role key` ni tokens en texto plano fuera del almacenamiento propio de Supabase Auth.

---

## 2. Módulo Consultoría / Arquitectura / BIM (CIIU 7110)

| ID | Requisito Funcional |
|---|---|
| RF-010 | El sistema debe registrar **entregables BIM** por proyecto: disciplina, nivel LOD (200/300/350/400/500), formato (IFC/RVT), versión y archivo. |
| RF-011 | El sistema debe permitir registrar **interferencias detectadas** (clash detection): descripción, ubicación, prioridad y estado (abierta/resuelta). |
| RF-012 | El sistema debe permitir asignar **especialistas** (staff) a un proyecto de consultoría, con su rol dentro de ese proyecto. |
| RF-013 | El sistema debe permitir al cliente consultar el avance de modelado (nivel LOD actual) de forma **solo lectura**. |
| RF-014 | El sistema debe permitir registrar observaciones/consultas técnicas del cliente sobre un proyecto, para revisión del equipo. |

---

## 3. Módulo Obras Civiles / Ejecución (CIIU 4290)

| ID | Requisito Funcional |
|---|---|
| RF-020 | El sistema debe registrar **partes diarios de obra**: fecha, cuadrilla, clima, personal, maquinaria, materiales usados e incidentes. |
| RF-021 | El sistema debe registrar **metrados** (partida, unidad, cantidad planeada, cantidad ejecutada) por proyecto de obra. |
| RF-022 | El sistema debe registrar **valorizaciones mensuales**: periodo, monto, estado (pendiente/aprobada/pagada). |
| RF-023 | El sistema debe permitir definir **cuadrillas** de trabajo, con un responsable (staff) asignado. |
| RF-024 | El sistema debe calcular y mostrar el **avance físico acumulado** de un proyecto de obra a partir de los partes diarios y metrados ejecutados. |

---

## 3.1 Módulo Personal y Nómina — *Talent & Payroll Hub* (fase posterior)

| ID | Requisito Funcional |
|---|---|
| RF-030 | El sistema debe registrar al personal interno (administradores, gerencia, especialistas BIM, residentes, supervisores) con su rol y datos de contacto. |
| RF-031 | El sistema debe permitir asignar personal a proyectos y a cuadrillas de obra. |
| RF-032 | El sistema debe registrar asistencia/jornadas del personal en obra (base para nómina). |

## 3.2 Módulo Maquinaria y Recursos — *Fleet & Asset Control* (fase posterior)

| ID | Requisito Funcional |
|---|---|
| RF-040 | El sistema debe registrar maquinaria pesada, vehículos y equipos, con su estado y ubicación (frente de obra). |
| RF-041 | El sistema debe registrar el uso diario de maquinaria (horas, operador, proyecto) vinculado a los partes diarios. |
| RF-042 | El sistema debe mantener trazabilidad de mantenimiento y disponibilidad de cada equipo. |

## 3.3 Nombres comerciales de los módulos

| Módulo | Nombre comercial |
|---|---|
| Clientes y Contratos Comerciales | *Nexus CRM & Contracts* |
| Consultoría y Modelado BIM (CIIU 7110) | *BIM Studio & Dossier* |
| Obras Civiles y Ejecución (CIIU 4290) | *FieldOps & Works* |
| Personal y Nómina | *Talent & Payroll Hub* |
| Maquinaria y Recursos | *Fleet & Asset Control* |
| Repositorio Documental | *Vault & DataCore* |

## 3.4 Dirección visual (panel interno)

- Paleta estricta del logo: marino `#0B2A54`, turquesa `#1B9DA9`, plata `#B8B7BD`, sobre fondos limpios.
- Interfaz ejecutiva: tarjetas con elevación sutil al pasar el cursor, microinteracciones suaves, KPIs gerenciales; destellos de luz corporativos solo como acento en paneles clave.
- Evitar el aspecto de plantilla genérica: jerarquía clara, un dato protagonista por pantalla.

## 4. Matriz de Roles y Permisos

| Rol | Clientes/Contratos | Cotizaciones | Proyectos Consultoría (BIM) | Proyectos Obra | Valorizaciones | Reportes Gerenciales |
|---|---|---|---|---|---|---|
| **Administrador** | CRUD total | CRUD total | CRUD total | CRUD total | CRUD total | Sí |
| **Gerencia** | Lectura | Aprobar/Rechazar | Lectura | Lectura | Aprobar | Sí |
| **Especialista BIM/Diseñador** | — | — | CRUD en proyectos asignados | — | — | No |
| **Residente de Obra** | — | — | — | CRUD en proyectos asignados | Crear (pendiente aprobación) | No |
| **Supervisor** | — | — | — | Lectura + aprobar partes diarios | Lectura | No |
| **Cliente** (app móvil) | Lectura/edición de su propio perfil | Crear las propias, leer las propias | Lectura de sus proyectos | Lectura de sus proyectos | — | No |

> Nota de Planner: "Coordinador" (rol ya existente en el sistema actual) se interpreta como equivalente operativo a **Especialista BIM** o **Residente de Obra** según a qué proyectos esté asignado — no se elimina, se detalla.

---

## 5. Fuera de alcance de esta fase

- Facturación electrónica / integración SUNAT.
- Notificaciones push en tiempo real.
- App móvil para staff de campo (solo se especifica el dato que alimentará esa futura app).

**Siguiente documento:** `plan.md` — arquitectura técnica, modelo de datos (DDL) y contratos de API.