-- Prueba local (sin Supabase): simula el esquema auth y verifica permisos, venta atómica y reglas.
-- Uso: createdb prueba && psql prueba -v ON_ERROR_STOP=1 -f db/test_schema.sql
create schema auth;
create table auth.users (id uuid primary key);
create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
do $$ begin if not exists (select 1 from pg_roles where rolname = 'authenticated') then create role authenticated nologin; end if; end $$;
\i db/schema.sql
grant usage on schema public, auth to authenticated;
grant select, insert, update, delete on all tables in schema public to authenticated;
grant select on all sequences in schema public to authenticated;
grant execute on function auth.uid() to authenticated;

insert into auth.users values ('00000000-0000-0000-0000-000000000001'), ('00000000-0000-0000-0000-000000000002'), ('00000000-0000-0000-0000-000000000003');
insert into perfil values ('00000000-0000-0000-0000-000000000001', 'Propietario', 'propietario', true),
                          ('00000000-0000-0000-0000-000000000002', 'Encargado', 'encargado', true),
                          ('00000000-0000-0000-0000-000000000003', 'Vendedora Sonia', 'vendedora', true);
insert into marca (nombre) values ('Evertoons');
insert into vendedora (nombre) values ('Ana'), ('Rosa');
insert into producto (marca_id, codigo, color, talla, precio) values (1, '2410', 'Negro', 37, 300), (1, '2410', 'Negro', 38, 300);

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

-- el propietario ingresa 3 + 1 pares
select t_login(1);
set role authenticated;
insert into movimiento (fecha, tipo, producto_id, cantidad, costo_unit, registrado_por) values
  (current_date, 'INGRESO', 1, 3, 100, '00000000-0000-0000-0000-000000000001'), (current_date, 'INGRESO', 2, 1, 100, '00000000-0000-0000-0000-000000000001');
select t_espera_error($$select registrar_venta(1, 'Efectivo', '{}', '[{"producto_id":1,"precio":300}]')$$, 'propietario no registra');
select t_espera_error($$insert into egreso (fecha, tipo, monto, medio, respaldo, registrado_por) values (current_date, 'Luz', 10, 'Efectivo', 'Ninguno', '00000000-0000-0000-0000-000000000001')$$, 'row-level security');

-- el encargado vende
reset role; select t_login(2); set role authenticated;
do $$ declare r jsonb; begin
  r := registrar_venta(1, 'Efectivo', '{}', '[{"producto_id":1,"precio":270}]');
  assert (r ->> 'total')::numeric = 270 and (r ->> 'descuento')::numeric = 30, 'total y descuento: ' || r::text;
  r := registrar_venta(2, 'QR', '{"pide":true,"doc":"1234567","razon":"Perez"}', '[{"producto_id":1,"precio":300},{"producto_id":2,"precio":300}]');
  assert (r ->> 'total')::numeric = 600, 'segunda venta';
end $$;
do $$ begin
  assert (select count(*) from cliente where nit_ci = '1234567' and razon_social = 'Perez') = 1, 'cliente creado';
  assert (select count(*) from movimiento where cliente_id is not null) = 2, 'ventas ligadas al cliente';
end $$;
select t_espera_error($$select registrar_venta(1, 'QR', '{}', '[{"producto_id":2,"precio":300}]')$$, 'Sin stock');
select t_espera_error($$select registrar_venta(1, 'QR', '{}', '[{"producto_id":1,"precio":200}]')$$, 'Descuento mayor');
select t_espera_error($$select registrar_venta(1, 'QR', '{"pide":true,"doc":"1"}', '[{"producto_id":1,"precio":300}]')$$, 'NIT/CI');
select t_espera_error($$select registrar_venta(99, 'QR', '{}', '[{"producto_id":1,"precio":300}]')$$, 'vendedora');
select t_espera_error($$insert into movimiento (fecha, tipo, producto_id, cantidad, precio_unit, medio_pago, vendedora_id, registrado_por) values (current_date, 'VENTA', 1, 1, 300, 'QR', 1, '00000000-0000-0000-0000-000000000002')$$, 'row-level security');
-- sin política de borrado/edición el encargado no afecta ninguna fila
delete from movimiento; update movimiento set cantidad = 99;
do $$ begin assert (select count(*) from movimiento) = 5 and (select max(cantidad) from movimiento) = 3, 'el encargado no borra ni edita'; end $$;
do $$ begin assert (select stock from v_stock where producto_id = 1) = 1, 'stock 1 = 3 - 1 - 1'; assert (select stock from v_stock where producto_id = 2) = 0, 'stock 2'; end $$;
-- descuento atómico: si una línea falla no queda nada
select t_espera_error($$select registrar_venta(1, 'QR', '{}', '[{"producto_id":1,"precio":300},{"producto_id":2,"precio":300}]')$$, 'Sin stock');
do $$ begin assert (select count(*) from movimiento where tipo = 'VENTA') = 3, 'sin ventas a medias'; end $$;
-- anular: restituye stock y exige motivo
select t_espera_error($$select anular_movimiento('M00003', 'x')$$, 'motivo');
select anular_movimiento('M00003', 'Error de talla');
do $$ begin assert (select stock from v_stock where producto_id = 1) = 2, 'el stock vuelve al anular'; end $$;
select t_espera_error($$select anular_movimiento('M00003', 'otra vez')$$, 'Ya estaba anulado');
-- egreso: el encargado lo crea, no lo marca deducible
insert into egreso (fecha, tipo, monto, medio, respaldo, registrado_por) values (current_date, 'Alquiler', 3500, 'Efectivo', 'Sin respaldo', '00000000-0000-0000-0000-000000000002');
update egreso set deducible = 'Sí';
do $$ begin assert (select deducible from egreso) is null, 'el encargado no marca deducible'; end $$;
do $$ begin assert (select count(*) from retiro) = 0; end $$;
do $$ begin assert (select count(*) from v_catalogo) = 2 and (select marca from v_catalogo where id = 1) = 'Evertoons' and (select stock from v_catalogo where id = 1) = 2, 'v_catalogo'; end $$;
-- el propietario marca deducible, pero no cambia el monto
reset role; select t_login(1); set role authenticated;
update egreso set deducible = 'No';
select t_espera_error($$update egreso set monto = 1$$, 'solo admite cambiar el deducible');
-- el disparador protege incluso a quien salta los permisos (administrador de la base)
reset role;
select t_espera_error($$delete from movimiento$$, 'no se borran');
select t_espera_error($$update movimiento set cantidad = 99$$, 'no se edita');
select t_login(1); set role authenticated;
insert into retiro (fecha, tipo, monto, medio, motivo, registrado_por) values (current_date, 'Retiro', 500, 'Efectivo', 'Personal', '00000000-0000-0000-0000-000000000001');
-- comprobantes cuadrados
reset role;
insert into plan_cuenta values ('1.1.1.001', 'Caja', 4, true), ('4.1.1.001', 'Ventas', 4, true);
begin;
  insert into comprobante (tipo, gestion, numero, fecha, glosa) values ('CI', 2026, 1, current_date, 'prueba');
  insert into diario_linea (comprobante_id, cuenta, debe, haber) values (1, '1.1.1.001', 100, 0), (1, '4.1.1.001', 0, 100);
commit;
select t_espera_error($q$do $$ begin
  insert into comprobante (tipo, gestion, numero, fecha, glosa) values ('CI', 2026, 2, current_date, 'descuadrado');
  insert into diario_linea (comprobante_id, cuenta, debe, haber) values (2, '1.1.1.001', 100, 0);
  set constraints comprobante_cuadra immediate;
end $$$q$, 'no cuadra');
\echo 'ALL OK schema v1'
