# Aplicación Evertoons (PWA)

Pantallas hechas: **Vender** (búsqueda por código, modelo, color o talla; cambios/devoluciones; descuento máximo; vendedora; forma de pago; factura con clientes que se completan solos) y **Hoy** (ventas del día y anulación con motivo). El propietario (en demostración, un correo que contenga "prop") ve el **Panel** y puede anotar retiros y aportes; no registra ventas ni gastos.

## Probarla ahora (demostración, sin base de datos)
Abra `app/index.html` desde un servidor local (`python3 -m http.server` dentro de `app/` y vaya a `http://localhost:8000`). Con `demo: true` en `config.js` funciona con datos de ejemplo y no guarda nada.

## Ponerla en marcha de verdad
1. Cree un proyecto en Supabase. En el editor SQL ejecute, en este orden: `db/schema.sql`, `db/costos.sql`, `db/facturacion.sql`, `db/asientos.sql`, `db/panel.sql`, `db/mercaderia.sql`, `db/gastos.sql`, `db/analisis.sql`.
2. En *Authentication → Users* cree un usuario por persona (propietario, encargado). Luego inserte su fila en `perfil` con el mismo `id` y el rol (`propietario`, `encargado` o `vendedora`).
3. Cargue las marcas, vendedoras y productos (migración desde el libro: `tools/migrar_libro.py`).
4. En `app/config.js` ponga `demo: false` y las dos claves de *Project Settings → API* (URL y clave `anon`).
5. Publique la carpeta `app/` en un alojamiento estático (Netlify, GitHub Pages o Cloudflare Pages). Desde Edge o Chrome se instala como aplicación en Windows y en el celular.
