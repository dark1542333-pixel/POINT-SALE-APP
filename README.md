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
Pendiente: costo promedio y asientos (lógica a portar de `Code.gs`), migración desde el libro, pantallas.

## Probar el modelo localmente
```
createdb prueba && psql prueba -v ON_ERROR_STOP=1 -f db/test_schema.sql
```
Debe terminar con `ALL OK schema v1`.
