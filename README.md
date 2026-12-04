# Evertoons App

Inventario, ventas y contabilidad de la zapatería Evertoons: aplicación web instalable (PWA) sobre PostgreSQL.
Reemplaza al libro de Google Sheets v11 conservando sus reglas.

## Decisiones de partida
- En la nube (PostgreSQL / Supabase): el propietario revisa desde el celular; la PC del local y los celulares usan la misma base.
- Aplicación web instalable (Edge/Chrome en Windows, celular). Sin modo sin conexión por ahora (WiFi estable).
- Roles: propietario (panel, compras, precios; no registra ventas ni gastos), encargado (ventas, gastos, mercadería, anulaciones), vendedora.
- Facturación (SIAT) fuera de la fase 1.

## Estado
Fase 1 en curso: modelo de datos y permisos (`db/schema.sql`), venta atómica y anulación, probados con `db/test_schema.sql`.
Costo promedio móvil y costo fijo de salida: `db/costos.sql`, probados con `db/test_costos.sql` (debe terminar con `ALL OK costos v1`).
Clientes (NIT/CI único, se completan solos) y estructura de facturación: `db/facturacion.sql` con `db/test_facturacion.sql` (`ALL OK facturacion v1`). La vista `v_facturas_pendientes` lista las ventas que piden factura; las tablas `factura*` quedan listas para el SIAT.
Orden de instalación: `schema.sql`, luego `costos.sql` y `facturacion.sql`.
Migración del libro v11: `tools/migrar_libro.py` genera la carga SQL y `tools/verificar_migracion.py` compara con lo que dice el libro. Con el libro DEMO (recalculado): 521 productos, 735 movimientos, 54 egresos y 10 retiros; el stock de los 521 productos y los 206 costos de salida coinciden con el libro. Las filas históricas sin medio de pago o vendedora se marcan `migrado` y los 63 movimientos con producto sin identificar quedan en `migracion_pendiente`. No se suben archivos de carga con datos reales a este repositorio (es público).
Asientos contables (PUCT): `db/asientos.sql` con `db/test_asientos.sql` (`ALL OK asientos v1`). `generar_asientos()` crea los comprobantes CI/CE/CT de movimientos, gastos, retiros, traslados y pagos; las anulaciones se revierten. Con el libro DEMO genera 811 comprobantes y el balance de comprobación coincide con el del libro en las 31 cuentas (Debe = Haber = 520.366,34).
Orden de instalación: `schema.sql`, `costos.sql`, `facturacion.sql`, `asientos.sql`, `panel.sql`, `mercaderia.sql`, `gastos.sql`, `analisis.sql`.
Aplicación: `app/` (PWA instalable). Hecha la pantalla de ventas del encargado y la lista de ventas del día con anulación; funciona en modo demostración (ver `app/README.md`).
Panel del propietario: `db/panel.sql` (`panel_propietario()`, con `db/test_panel.sql`, `ALL OK panel v1`) y pantalla en `app/` (ventas del día y del mes, margen, caja, banco, inventario a costo, facturas pendientes, gastos, retiros y aportes con alta desde el celular). Con el libro DEMO responde en unos 26 ms.
Mercadería y precios del propietario: `db/mercaderia.sql` (`registrar_compra()` con productos nuevos, `costos_actuales()`, `cambiar_precios()` con historial en `precio_historial`; solo el propietario) con `db/test_mercaderia.sql` (`ALL OK mercaderia v1`). En la app, pestañas "Mercadería" (compra con proveedor, respaldo, forma de pago incl. crédito, producto nuevo por tallas) y "Precios" (por modelo y color, con ganancia estimada).
Gastos: `db/gastos.sql` (`registrar_egreso()`, solo el encargado; valida tipo, medio y respaldo; la comisión bancaria sale solo del banco) con `db/test_gastos.sql` (`ALL OK gastos v1`). En la app, el encargado tiene la pestaña "Gastos" y el propietario revisa los del mes y marca el deducible (Sí / No / Parcial).
Anulación de gastos: `anular_egreso()` (el encargado el mismo día, el propietario cualquier día; motivo obligatorio; nunca se borra). Si el gasto ya tenía asiento, `generar_asientos()` crea el comprobante de reversión.
Análisis del propietario (portado del libro v11): `db/analisis.sql` con `analisis_reposicion()` (velocidad de venta, cobertura, pares sugeridos y prioridad A/B/C por talla) y `analisis_rebajas()` (modelos parados, tramo 15/25/35 %, precio sugerido con piso de margen), parámetros en la tabla `parametro`; prueba `db/test_analisis.sql` (`ALL OK analisis v1`). En la app, pestaña "Análisis": "Preparar compra (A y B)" pasa lo sugerido a la compra y "Aplicar marcados" cambia los precios con historial.
Pendiente: valor del inventario con costo de reposición, ingreso de mercadería por el encargado, SIAT.

## Probar el modelo localmente
```
createdb prueba && psql prueba -v ON_ERROR_STOP=1 -f db/test_schema.sql
```
Debe terminar con `ALL OK schema v1`.
