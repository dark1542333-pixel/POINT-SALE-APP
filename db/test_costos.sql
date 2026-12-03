-- Prueba del costo promedio móvil. Uso (desde la carpeta del repositorio):
--   createdb prueba2 && psql prueba2 -v ON_ERROR_STOP=1 -f db/test_costos.sql
-- Debe terminar con: ALL OK costos v1
create schema auth;
create table auth.users (id uuid primary key);
create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
do $$ begin if not exists (select 1 from pg_roles where rolname = 'authenticated') then create role authenticated nologin; end if; end $$;
\i db/schema.sql
\i db/costos.sql
grant usage on schema public, auth to authenticated;
grant select, insert, update, delete on all tables in schema public to authenticated;
grant execute on function auth.uid() to authenticated;

insert into auth.users values ('00000000-0000-0000-0000-000000000001'), ('00000000-0000-0000-0000-000000000002'), ('00000000-0000-0000-0000-000000000003');
insert into perfil values ('00000000-0000-0000-0000-000000000001', 'Propietario', 'propietario', true),
                          ('00000000-0000-0000-0000-000000000002', 'Encargado', 'encargado', true),
                          ('00000000-0000-0000-0000-000000000003', 'Vendedora Sonia', 'vendedora', true);
insert into marca (nombre) values ('Evertoons');
insert into vendedora (nombre) values ('Ana');
insert into producto (marca_id, codigo, color, talla, precio) values (1, '2410', 'Negro', 37, 300), (1, '2410', 'Negro', 38, 300);

-- Variante 1: ids 1..7
insert into movimiento (fecha, tipo, producto_id, cantidad, costo_unit, respaldo, registrado_por) values
  (current_date, 'INGRESO', 1, 10, 100, 'Sin respaldo', '00000000-0000-0000-0000-000000000001'),   -- M1: 10 a 100
  (current_date, 'INGRESO', 1, 10, 120, 'Factura',      '00000000-0000-0000-0000-000000000001');   -- M2: neto 104.4 -> prom 102.2
insert into movimiento (fecha, tipo, producto_id, cantidad, precio_unit, medio_pago, vendedora_id, registrado_por) values
  (current_date, 'VENTA', 1, 1, 300, 'Efectivo', 1, '00000000-0000-0000-0000-000000000002');       -- M3: sale a 102.2
insert into movimiento (fecha, tipo, producto_id, cantidad, precio_unit, medio_pago, vendedora_id, registrado_por) values
  (current_date, 'DEVOL_VENTA', 1, 1, 300, 'Efectivo', 1, '00000000-0000-0000-0000-000000000002');  -- M4: vuelve al prom 102.2
insert into movimiento (fecha, tipo, producto_id, cantidad, precio_unit, medio_pago, vendedora_id, registrado_por, estado, anulado_por, motivo_anulacion) values
  (current_date, 'VENTA', 1, 5, 300, 'Efectivo', 1, '00000000-0000-0000-0000-000000000002', 'ANULADO', '00000000-0000-0000-0000-000000000002', 'prueba');  -- M5: ignorada
insert into movimiento (fecha, tipo, producto_id, cantidad, registrado_por) values
  (current_date, 'INGRESO', 1, 5, '00000000-0000-0000-0000-000000000001');                         -- M6: sin costo -> desconocido
insert into movimiento (fecha, tipo, producto_id, cantidad, precio_unit, medio_pago, vendedora_id, registrado_por) values
  (current_date, 'VENTA', 1, 1, 300, 'Efectivo', 1, '00000000-0000-0000-0000-000000000002');       -- M7: costo desconocido, no se fija
-- Variante 2: ids 8..11 (el stock se agota y el promedio se reinicia)
insert into movimiento (fecha, tipo, producto_id, cantidad, costo_unit, respaldo, registrado_por) values
  (current_date, 'INGRESO', 2, 2, 50, 'Sin respaldo', '00000000-0000-0000-0000-000000000001');     -- M8
insert into movimiento (fecha, tipo, producto_id, cantidad, precio_unit, medio_pago, vendedora_id, registrado_por) values
  (current_date, 'VENTA', 2, 2, 300, 'Efectivo', 1, '00000000-0000-0000-0000-000000000002');       -- M9: sale a 50
insert into movimiento (fecha, tipo, producto_id, cantidad, costo_unit, respaldo, registrado_por) values
  (current_date, 'INGRESO', 2, 1, 80, 'Sin respaldo', '00000000-0000-0000-0000-000000000001');     -- M10
insert into movimiento (fecha, tipo, producto_id, cantidad, precio_unit, medio_pago, vendedora_id, registrado_por) values
  (current_date, 'VENTA', 2, 1, 300, 'Efectivo', 1, '00000000-0000-0000-0000-000000000002');       -- M11: sale a 80

create function t_login(u int) returns void language plpgsql as $$
begin perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000' || u, false); end $$;
create function t_espera_error(q text, patron text) returns void language plpgsql as $$
begin
  begin execute q; exception when others then
    if sqlerrm ~* patron then return; end if;
    raise exception 'Error distinto del esperado para [%]: %', q, sqlerrm;
  end;
  raise exception 'Debía fallar y no falló: %', q;
end $$;
grant execute on function t_login(int), t_espera_error(text, text) to authenticated;

-- cálculo puro (sin escribir nada)
do $$ begin
  assert (select costo from calcular_costos() where movimiento_id = 3) = 102.2, 'M3 prom 102.2';
  assert (select costo from calcular_costos() where movimiento_id = 4) = 102.2, 'M4 devolución al prom';
  assert not exists (select 1 from calcular_costos() where movimiento_id = 5), 'M5 anulado no cuenta';
  assert (select costo from calcular_costos() where movimiento_id = 7) is null, 'M7 costo desconocido';
  assert (select costo from calcular_costos() where movimiento_id = 9) = 50, 'M9 a 50';
  assert (select costo from calcular_costos() where movimiento_id = 11) = 80, 'M11 reinicia a 80';
  assert (select costo from calcular_costos(0) where movimiento_id = 3) = 110, 'sin IVA: (1000+1200)/20 = 110';
end $$;

-- la vendedora no puede fijar; los roles de la app no ven calcular_costos
select t_login(3);
set role authenticated;
select t_espera_error($$select fijar_costos_salida()$$, 'permiso');
select t_espera_error($$select * from calcular_costos()$$, 'permission denied');
reset role;

-- el encargado lo ejecuta: fija 4 costos (M3, M4, M9, M11); M5 y M7 quedan vacíos
select t_login(2);
set role authenticated;
do $$ begin assert fijar_costos_salida() = 4, 'debía fijar 4'; end $$;
reset role;
do $$ begin
  assert (select costo_fijo from movimiento where id = 3) = 102.2, 'costo_fijo M3';
  assert (select costo_fijo from movimiento where id = 4) = 102.2, 'costo_fijo M4';
  assert (select costo_fijo from movimiento where id = 9) = 50, 'costo_fijo M9';
  assert (select costo_fijo from movimiento where id = 11) = 80, 'costo_fijo M11';
  assert (select count(costo_fijo) from movimiento where id in (5, 7)) = 0, 'M5 y M7 sin costo';
end $$;

-- segunda corrida: no cambia nada, y un costo ya fijado no se modifica
do $$ begin assert fijar_costos_salida() = 0, 'segunda corrida no fija nada'; end $$;
select t_espera_error($$update movimiento set costo_fijo = 1 where id = 3$$, 'no cambia');

\echo 'ALL OK costos v1'
