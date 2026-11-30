# Sistema de Gestión Integral AIC BIM S.A.C.

Sistema interno empresarial y portal desacoplado de gestión para **Consultoría BIM, Ejecución de Obras Civiles, Maquinaria, Logística, Personal, Finanzas y Aprobación Gerencial**.

- **Autora / Desarrolladora:** Quispe Rodriguez, Sheidy Marycielo
- **Carrera:** Ingeniería de Software con Inteligencia Artificial — SENATI (V Semestre)
- **Empresa:** AIC BIM S.A.C.

---

## Arquitectura y Stack Tecnológico

| Capa | Tecnología | Versión | Propósito |
| :--- | :--- | :---: | :--- |
| **Frontend Web / Panel Interno** | Angular + TypeScript | Angular 22 / TS 6.0 | Interfaz modular reactiva (Signals, Standalone Components) |
| **Estilos y Componentes UI** | Tailwind CSS + Angular Material | Tailwind 3.4 / Material 22 | Diseño empresarial, tablas densas y formularios accesibles |
| **Aplicación de Escritorio** | Tauri + Rust + WebView2 | Tauri 2.12 (Rust 2021) | Empaquetado nativo ligero y seguro para Windows |
| **Base de Datos y Backend** | Supabase (PostgreSQL + PostgREST) | PostgreSQL 15 / `@supabase/supabase-js` 2.45 | Persistencia relacional, funciones RPC, Triggers y Row Level Security (RLS) |
| **Almacenamiento y Archivos** | Supabase Storage | Buckets Privados | Resguardo de planos, contratos PDF, comprobantes y entregables BIM (límite 50 MB) |
| **Validación y Pruebas** | Zod + Node.js Test Runner (`tsx`) | Zod 4.6 / Node 22+ | 42 pruebas unitarias de dominio (APU, IGV, detracciones SUNAT, valorizaciones y permisos) |
| **App Móvil Clientes** | Kotlin + Jetpack Compose | Android Nativo | Consumo seguro de avances publicados (`publicaciones` con snapshots JSON inmutables) |

---

## Módulos Principales

1. **Comercial y Clientes (`/solicitudes`, `/cotizaciones`, `/contratos`, `/clientes`):**
   - Flujo trazable desde solicitud del cliente hasta cotización con snapshot de precios del catálogo y generación de contrato con procedencia validada.
2. **Consultoría BIM (`/proyectos`):**
   - Gestión de entregables técnicos, revisiones, control de horas, RFI e incidencias BIM.
3. **Obras Civiles (`/obras`):**
   - Presupuestos y Análisis de Precios Unitarios (APU), cronograma, partes diarios con soporte offline (IndexedDB), metrados y valorizaciones con cálculo de amortizaciones, retenciones y detracciones SUNAT.
4. **Maquinaria y Equipos (`/maquinaria`):**
   - Control de flota, horómetros, abastecimiento de combustible, mantenimiento preventivo/correctivo y contratos de alquiler.
5. **Logística y Personal (`/logistica`, `/personal`):**
   - Requerimientos, órdenes de compra, almacén/kardex, tareo de personal, control de EPP y alertas de certificaciones.
6. **Finanzas y Reportes (`/finanzas`, `/reportes`):**
   - Comprobantes electrónicos, cuentas por cobrar/pagar, caja chica, cartas fianza, liquidación de obra y exportación de reportes en Excel y PDF formato A4.
7. **Bandeja Central de Aprobaciones y Publicación (`/por-aprobar`):**
   - Ciclo de registro, edición, **vista previa navegable**, aprobación gerencial, publicación mediante **snapshot JSON inmutable** hacia la app móvil del cliente y anulación/desactivación inmediata con motivo de auditoría.

---

## Instalación y Ejecución

```bash
# 1. Instalar dependencias
npm install

# 2. Levantar el servidor de desarrollo web (http://localhost:4200)
npm start

# 3. Ejecutar la suite de 42 pruebas unitarias de dominio
npm test

# 4. Ejecutar como aplicación nativa de escritorio con Tauri
npm run desktop:dev
```
