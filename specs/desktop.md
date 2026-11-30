# Sistema de escritorio AIC BIM

## Decisiones cerradas

- **Plataforma:** Windows únicamente.
- **Shell:** Tauri 2 sobre Angular 22 (WebView2).
- **Backend:** Supabase Cloud (PostgreSQL + Auth + PostgREST + Storage).
- **Modo offline objetivo:** 100% local sobre SQLite cifrado (SQLCipher) con outbox; internet solo sincroniza y publica. **Estado actual:** parcial con IndexedDB (legacy), pendiente de migración en la Fase 9.
- **No se migra el motor de base de datos:** Supabase ya es PostgreSQL. Se agregan Edge Functions para `/sync` y `/portal/*`.

## Arquitectura

```
Angular 22 (WebView2)
├── Supabase JS (Auth, PostgREST, Storage)
├── IndexedDB (caché de lectura)
├── perfil de personal en localStorage
└── Tauri 2 (ventana, iconos, instalador, apertura de archivos)
        │
        ▼
Supabase Cloud
├── PostgreSQL + RLS
├── Auth
└── Storage (bucket contracts)
```

## Arquitectura objetivo (Fase 9)

```
Angular 22 (WebView2)
├── SQLite cifrado (SQLCipher) + migraciones locales
├── sync_outbox (orden de cambios)
├── device_id + UUID v7
├── archivos bajo demanda + hash SHA-256
└── Tauri 2
        │  POST /sync/push · GET /sync?desde=<cursor>
        ▼
Supabase Cloud
├── PostgreSQL + RLS + server_seq
├── Auth
├── Storage compatible S3
├── Edge Functions /sync y /portal/*
└── motor de publicación (snapshots PUBLICADO)
```

La app de clientes solo lee `/portal/*` con datos publicados. La facturación electrónica se integra con PSE/OSE únicamente en el servidor.

## Comportamiento offline

1. La app abre con una sesión válida y un perfil de personal guardado localmente.
2. Las consultas de listas se guardan en IndexedDB después de cada respuesta exitosa.
3. Si una consulta falla por red, se devuelve la última copia guardada.
4. El shell muestra una franja ámbar con la fecha/hora de la última sincronización.
5. Las escrituras sin conexión se guardan en una cola local (`OfflineQueueService`) y se reflejan de inmediato en la caché de lectura. El shell muestra cuántos cambios están pendientes.
6. Al recuperar la conexión, la cola se reproduce en orden y las pantallas se refrescan. Los altas usan UUID generado en el cliente y `upsert` idempotente para tolerar reintentos.
7. Aprobar/rechazar cotizaciones y subir/quitar PDFs requieren internet: son operaciones transaccionales o de archivos que no se encolan.
8. Cerrar sesión con cambios pendientes y sin conexión se bloquea con un aviso; con conexión se sincroniza antes de salir.
9. La primera carga de cada pantalla requiere internet.
10. PDFs: en esta fase se cachean solo los metadatos. El archivo firmado y su visor requieren conexión.

## Seguridad

- Solo se distribuye la `anon`/publishable key; nunca `service_role`.
- La autorización real vive en RLS y RPC de PostgreSQL.
- El caché y la cola de escrituras se limpian al cerrar sesión; si hay pendientes, se sincronizan antes o se bloquea el cierre sin conexión.
- El perfil local solo contiene `id`, nombre, rol y correo; no contiene tokens.
- CSP de Tauri restringida a recursos propios e IPC; conexiones únicamente a Supabase.
- Objetivo: sesión offline validada contra hash local con vencimiento de 7 días; después hay que reconectarse.
- Objetivo: permisos verificados en pantalla y en servidor al sincronizar; el servidor rechaza lo que el rol no podía hacer.
- Objetivo: bloqueo de pantalla por inactividad y registro de cada inicio de sesión.
- Objetivo: respaldo automático diario de SQLite local y respaldo del servidor.

## Empaquetado

- Instalador NSIS para Windows.
- WebView2 mediante bootstrapper silencioso si no está instalado.
- Iconos generados desde el logo institucional.
- Firma de código y auto-update quedan para la fase de distribución.

## Estado implementado

- `src-tauri/` inicializado con Tauri 2.
- Ventana 1440×900, mínimo 1180×720, centrada.
- Iconos de la app generados desde `logo-aicbim-hd.png`.
- Fuentes IBM Plex Sans/Mono y Material Icons empaquetadas localmente (sin Google Fonts).
- Caché de lectura en IndexedDB (`OfflineCacheService`).
- Cola de escrituras en IndexedDB con sincronización automática (`OfflineQueueService`).
- Estado de conectividad y última sincronización (`ConnectivityService`).
- Perfil de personal cacheado para abrir sin internet (`AuthService`).
- Franja de modo offline y contador de cambios pendientes en el shell.
- Indicador permanente en la barra superior: En línea / Sin conexión / N pendientes / N conflictos.
- UUID v7 en dispositivo (`newId`), `device_id` local y modelos de sincronización (`SyncFields`, `OutboxEntry`, `SyncConflict`).
- Apertura de URLs externas con el navegador del sistema dentro de Tauri (`DesktopService`).
- Build web de producción, build Tauri release e instalador NSIS verificados (`AIC BIM_0.1.0_x64-setup.exe`, 5.39 MiB, sin firma).

## Fase 2: pendientes para cerrar escritorio

- Migrar la base local a SQLite cifrado (SQLCipher), con migraciones y respaldo diario.
- Implementar `sync_outbox`, push/pull con `server_seq`, conflictos y numeración provisional.
- Cachear PDFs en disco con Tauri (plugin fs) y abrirlos con el visor del sistema.
- Auto-update firmado y canal de actualizaciones.
- Instalador NSIS/MSI firmado y prueba en equipo limpio.
- Manejo de segundo plano, instancia única y notificaciones nativas.
- Pruebas end-to-end del flujo offline/online y de roles.
- Migraciones SQL versionadas y respaldo/restauración probados.

## Criterios de aceptación

- La app instala y abre en Windows sin depender de Google Fonts.
- Con sesión previa, abre sin internet y muestra las últimas listas guardadas.
- Sin internet, guardar un cliente, proyecto, cotización o contrato muestra el cambio en pantalla y lo deja pendiente de sincronizar.
- Al volver internet, la cola se envía sola y las pantallas se actualizan al navegar o recargar.
- Cerrar sesión elimina perfil, caché y cola local; sin conexión y con pendientes, avisa y no cierra.
- El instalador incluye iconos, nombre, versión y editor correctos.
