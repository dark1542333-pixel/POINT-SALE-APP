-- Prueba de ingreso de mercadería y cambio de precios. Uso (desde la carpeta del repositorio):
--   createdb prueba6 && psql prueba6 -v ON_ERROR_STOP=1 -f db/test_mercaderia.sql
-- Debe terminar con: ALL OK mercaderia v1
create schema auth;
create table auth.users (id uuid primary key);
create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
do $$ begin if not exists (select 1 from pg_roles where rolname = 'authenticated') then create role authenticated nologin; end if; end $$;
\i db/schema.sql
\i db/costos.sql
\i db/facturacion.sql
\i db/asientos.sql
\i db/panel.sql
\i db/mercaderia.sql
grant usage on schema public, auth to authenticated;
grant select, insert, update, delete on all tables in schema public to authenticated;
grant usage on all sequences in schema public to authenticated;
grant execute on function auth.uid() to authenticated;

insert into auth.users values ('00000000-0000-0000-0000-000000000001'), ('00000000-0000-0000-0000-000000000002');
insert into perfil values ('00000000-0000-0000-0000-000000000001', 'Propietario', 'propietario', true),
                          ('00000000-0000-0000-0000-000000000002', 'Encargado', 'encargado', true);
insert into marca (nombre) values ('Vizzano');
insert into vendedora (nombre) values ('Ana');
insert into producto (marca_id, codigo, color, talla, precio) values (1, '1290', 'Negro', 36, 300);

do $$
declare r jsonb; n int; c numeric; s int; p numeric; h int; falla boolean;
begin
  -- ===== como propietario =====
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
  set local role authenticated;

  -- 1) compra con factura: 10 pares a 120 (neto 104.40 c/u) de una variante existente + 1 variante nueva (marca nueva)
  r := registrar_compra('Calzados Sur', 'Factura', 'F-123', 'Efectivo', jsonb_build_array(
        jsonb_build_object('producto_id', 1, 'cantidad', 10, 'costo', 120),
        jsonb_build_object('nuevo', jsonb_build_object('marca', 'Modare', 'codigo', '7001', 'letra', '', 'descripcion', 'Bota', 'color', 'Café', 'talla', 37, 'precio', 450), 'cantidad', 4, 'costo', 200)));
  assert (r ->> 'total')::numeric = 2000, 'total compra: ' || r::text;      -- 10*120 + 4*200
  assert (r ->> 'pares')::int = 14 and (r ->> 'productos_nuevos')::int = 1, 'pares/nuevos: ' || r::text;
  assert (select count(*) from producto) = 2 and (select count(*) from marca) = 2, 'producto y marca nuevos';
  assert (select count(*) from movimiento where tipo = 'INGRESO' and proveedor = 'Calzados Sur' and nro_documento = 'F-123') = 2, 'dos ingresos';

  -- 2) costo actual: variante 1 -> 104.40 ; variante 2 -> 200*(1-0.13)=174
  select costo, stock into c, s from costos_actuales() where producto_id = 1;
  assert round(c, 2) = 104.40 and s = 10, 'costo/stock v1: ' || c || '/' || s;
  select costo into c from costos_actuales() where producto_id = 2;
  assert round(c, 2) = 174.00, 'costo v2: ' || c;

  -- 3) segunda compra sin factura (retención): 5 pares a 100 sobre la variante 1 -> promedio (10*104.4 + 5*100)/15 = 102.9333
  perform registrar_compra('Taller Ana', 'Sin factura (retención)', null, 'Crédito', jsonb_build_array(jsonb_build_object('producto_id', 1, 'cantidad', 5, 'costo', 100)));
  select costo, stock into c, s from costos_actuales() where producto_id = 1;
  assert round(c, 4) = 102.9333 and s = 15, 'promedio v1: ' || c || '/' || s;

  -- 4) una variante nueva que ya existe se reutiliza (no se duplica)
  r := registrar_compra('Calzados Sur', 'Recibo', null, 'Efectivo', jsonb_build_array(
        jsonb_build_object('nuevo', jsonb_build_object('marca', 'modare', 'codigo', '7001', 'letra', '', 'color', 'café', 'talla', 37), 'cantidad', 2, 'costo', 180)));
  assert (r ->> 'productos_nuevos')::int = 0 and (select count(*) from producto) = 2, 'no duplica variante';

  -- 5) validaciones
  falla := false; begin perform registrar_compra('', 'Factura', 'F-1', 'Efectivo', '[{"producto_id":1,"cantidad":1,"costo":1}]'); exception when others then falla := true; end; assert falla, 'proveedor vacío';
  falla := false; begin perform registrar_compra('X Y', 'Factura', '', 'Efectivo', '[{"producto_id":1,"cantidad":1,"costo":1}]'); exception when others then falla := true; end; assert falla, 'factura sin número';
  falla := false; begin perform registrar_compra('X Y', 'Recibo', '', 'Efectivo', '[{"producto_id":1,"cantidad":0,"costo":1}]'); exception when others then falla := true; end; assert falla, 'cantidad cero';
  falla := false; begin perform registrar_compra('X Y', 'Recibo', '', 'Efectivo', '[{"producto_id":1,"cantidad":1,"costo":0}]'); exception when others then falla := true; end; assert falla, 'costo cero';
  falla := false; begin perform registrar_compra('X Y', 'Recibo', '', 'Efectivo', '[{"producto_id":99,"cantidad":1,"costo":5}]'); exception when others then falla := true; end; assert falla, 'producto inexistente';
  falla := false; begin perform registrar_compra('X Y', 'Recibo', '', 'Efectivo', '[]'); exception when others then falla := true; end; assert falla, 'compra vacía';

  -- 6) cambio de precios con historial
  n := cambiar_precios('[{"producto_id":1,"precio":350},{"producto_id":2,"precio":450}]'::jsonb, 'Temporada');
  assert n = 1, 'solo cambia el que difiere: ' || n;                       -- el 2 ya valía 450
  select precio into p from producto where id = 1; assert p = 350, 'precio nuevo';
  select count(*) into h from precio_historial where producto_id = 1 and precio_antes = 300 and precio_nuevo = 350 and nota = 'Temporada' and cambiado_por = '00000000-0000-0000-0000-000000000001';
  assert h = 1, 'historial de precio';
  falla := false; begin perform cambiar_precios('[{"producto_id":1,"precio":-5}]'::jsonb); exception when others then falla := true; end; assert falla, 'precio negativo';

  -- 7) los asientos de las compras cuadran y quedan generados
  r := generar_asientos();
  assert (r ->> 'creados')::int >= 4, 'asientos creados: ' || r::text;
  assert (select coalesce(sum(debe), 0) = coalesce(sum(haber), 0) from diario_linea), 'diario cuadra';

  -- ===== como encargado: no puede comprar, ni cambiar precios, ni ver costos =====
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
  falla := false; begin perform registrar_compra('X Y', 'Recibo', '', 'Efectivo', '[{"producto_id":1,"cantidad":1,"costo":5}]'); exception when others then falla := true; end; assert falla, 'encargado no compra';
  falla := false; begin perform cambiar_precios('[{"producto_id":1,"precio":10}]'::jsonb); exception when others then falla := true; end; assert falla, 'encargado no cambia precios';
  falla := false; begin perform * from costos_actuales(); exception when others then falla := true; end; assert falla, 'encargado no ve costos';
  assert (select count(*) from precio_historial) = 0, 'encargado no ve historial de precios';
  reset role;
  raise notice 'ALL OK mercaderia v1';
end $$;
