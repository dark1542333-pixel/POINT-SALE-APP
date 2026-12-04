-- Prueba de análisis. Uso: createdb prueba8 && psql prueba8 -v ON_ERROR_STOP=1 -f db/test_analisis.sql
-- Debe terminar con: ALL OK analisis v1
create schema auth;
create table auth.users (id uuid primary key);
create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
do $$ begin if not exists (select 1 from pg_roles where rolname = 'authenticated') then create role authenticated nologin; end if; end $$;
\i db/schema.sql
\i db/costos.sql
\i db/mercaderia.sql
\i db/analisis.sql
grant usage on schema public, auth to authenticated;
grant select, insert, update, delete on all tables in schema public to authenticated;
grant usage on all sequences in schema public to authenticated;
grant execute on function auth.uid() to authenticated;
insert into auth.users values ('00000000-0000-0000-0000-000000000001'), ('00000000-0000-0000-0000-000000000002');
insert into perfil values ('00000000-0000-0000-0000-000000000001', 'Propietario', 'propietario', true), ('00000000-0000-0000-0000-000000000002', 'Encargado', 'encargado', true);
insert into marca (nombre) values ('Vizzano');
insert into vendedora (nombre) values ('Ana');
-- productos: 1 = talla 36 (vende mucho), 2 = talla 37 (vende poco), 3 = parado (compra vieja, sin ventas, precio 300), 4 = parado barato (precio 40)
insert into producto (marca_id, codigo, color, talla, precio) values (1, '100', 'Negro', 36, 200), (1, '100', 'Negro', 37, 200), (1, '200', 'Rojo', 38, 300), (1, '300', 'Azul', 35, 40);
insert into movimiento (fecha, tipo, producto_id, cantidad, costo_unit, respaldo, medio_pago, registrado_por) values
  (current_date - 200, 'INGRESO', 3, 4, 100, 'Recibo', 'Efectivo', '00000000-0000-0000-0000-000000000001'),      -- parado hace 200 días -> tramo 2 (25 %)
  (current_date - 100, 'INGRESO', 4, 6, 30,  'Recibo', 'Efectivo', '00000000-0000-0000-0000-000000000001'),      -- parado hace 100 días -> tramo 1 (15 %)
  (current_date - 30,  'INGRESO', 1, 20, 100, 'Recibo', 'Efectivo', '00000000-0000-0000-0000-000000000001'),
  (current_date - 30,  'INGRESO', 2, 20, 100, 'Recibo', 'Efectivo', '00000000-0000-0000-0000-000000000001');
-- ventas: producto 1 -> 18 pares en 30 días (queda 2); producto 2 -> 2 pares
insert into movimiento (fecha, tipo, producto_id, cantidad, precio_unit, medio_pago, vendedora_id, registrado_por)
  select current_date - 10, 'VENTA', 1, 1, 200, 'Efectivo', 1, '00000000-0000-0000-0000-000000000001' from generate_series(1, 18);
insert into movimiento (fecha, tipo, producto_id, cantidad, precio_unit, medio_pago, vendedora_id, registrado_por) values (current_date - 5, 'VENTA', 2, 2, 200, 'Efectivo', 1, '00000000-0000-0000-0000-000000000001');
do $$
declare r jsonb; f jsonb; x jsonb; falla boolean;
begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
  set local role authenticated;
  -- REPOSICIÓN: producto 1: w=18 en 90 días -> vel = 18/(90/7) = 1.4 por semana; objetivo 6 sem -> 8.4 - 2 = 6.4 -> 7
  r := analisis_reposicion(); f := r -> 'filas';
  select e into x from jsonb_array_elements(f) e where (e ->> 'id')::int = 1;
  assert x is not null and (x ->> 'sug')::int = 7 and x ->> 'estado' = 'BAJO' and x ->> 'prio' = 'A', 'reposición producto 1: ' || coalesce(x::text, 'null');
  assert round((x ->> 'vel')::numeric, 2) = 1.40 and (x ->> 'cob_sem')::numeric = 1.4, 'velocidad y cobertura: ' || x::text;
  -- producto 2: w=2 -> vel 0.1556; 6 sem -> 0.93 - 18 stock < 0 -> no sugiere
  assert not exists (select 1 from jsonb_array_elements(f) e where (e ->> 'id')::int = 2), 'producto 2 con stock de sobra no se repone';
  -- REBAJAS
  r := analisis_rebajas();
  -- modelo 200 (precio 300, costo 100 neto, parado 200 días -> 25 %): raw = round(225/5)*5 = 225; piso = ceil(100*1.2/0.97) = 124 -> sugerido 225
  select e into x from jsonb_array_elements(r) e where e ->> 'codigo' = '200';
  assert (x ->> 'dias')::int = 200 and (x ->> 'sugerido')::numeric = 225 and (x ->> 'piso')::numeric = 124 and (x ->> 'rebaja')::numeric = 0.25, 'rebaja 200: ' || coalesce(x::text, 'null');
  -- modelo 300 (precio 40, costo 30, parado 100 días -> 15 %): raw = round(34/1) = 34; piso = ceil(30*1.2/0.97) = 38 -> limitado al piso 38
  select e into x from jsonb_array_elements(r) e where e ->> 'codigo' = '300';
  assert (x ->> 'sugerido')::numeric = 38 and x ->> 'nota' = 'Limitado por el piso de margen', 'piso 300: ' || coalesce(x::text, 'null');
  -- los modelos con movimiento reciente no aparecen
  assert not exists (select 1 from jsonb_array_elements(r) e where e ->> 'codigo' = '100'), 'modelo 100 se mueve: no se rebaja';
  assert (select (e ->> 'codigo') from jsonb_array_elements(r) e limit 1) = '200', 'ordenado por capital inmovilizado';
  -- encargado no ve nada
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
  falla := false; begin perform analisis_reposicion(); exception when others then falla := true; end; assert falla, 'encargado no ve reposición';
  falla := false; begin perform analisis_rebajas(); exception when others then falla := true; end; assert falla, 'encargado no ve rebajas';
  reset role;
  raise notice 'ALL OK analisis v1';
end $$;
