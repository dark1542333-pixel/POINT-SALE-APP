-- Prueba de clientes y estructura de facturación. Uso (desde la carpeta del repositorio):
--   createdb prueba3 && psql prueba3 -v ON_ERROR_STOP=1 -f db/test_facturacion.sql
-- Debe terminar con: ALL OK facturacion v1
create schema auth;
create table auth.users (id uuid primary key);
create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
do $$ begin if not exists (select 1 from pg_roles where rolname = 'authenticated') then create role authenticated nologin; end if; end $$;
\i db/schema.sql
\i db/facturacion.sql
grant usage on schema public, auth to authenticated;
grant select, insert, update, delete on all tables in schema public to authenticated;
grant usage on all sequences in schema public to authenticated;
grant execute on function auth.uid() to authenticated;

insert into auth.users values ('00000000-0000-0000-0000-000000000001'), ('00000000-0000-0000-0000-000000000002');
insert into perfil values ('00000000-0000-0000-0000-000000000001', 'Propietario', 'propietario', true),
                          ('00000000-0000-0000-0000-000000000002', 'Encargado', 'encargado', true);
insert into marca (nombre) values ('Evertoons');
insert into vendedora (nombre) values ('Ana');
insert into producto (marca_id, codigo, color, talla, precio) values (1, '2410', 'Negro', 37, 300), (1, '2410', 'Negro', 38, 300);
insert into movimiento (fecha, tipo, producto_id, cantidad, costo_unit, registrado_por) values
  (current_date, 'INGRESO', 1, 5, 100, '00000000-0000-0000-0000-000000000001'), (current_date, 'INGRESO', 2, 5, 100, '00000000-0000-0000-0000-000000000001');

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

select t_login(2);
set role authenticated;
-- venta con factura: crea el cliente
select registrar_venta(1, 'QR', '{"pide":true,"doc":"1234567","razon":"Perez SRL","contacto":"70011223"}', '[{"producto_id":1,"precio":300},{"producto_id":2,"precio":270}]');
-- segunda venta del mismo NIT con otra razón social y sin contacto: actualiza, no duplica, conserva el contacto
select registrar_venta(1, 'Efectivo', '{"pide":true,"doc":"1234567","razon":"Perez Sociedad"}', '[{"producto_id":1,"precio":300}]');
-- venta sin factura: no crea cliente
select registrar_venta(1, 'Efectivo', '{}', '[{"producto_id":2,"precio":300}]');
do $$ begin
  assert (select count(*) from cliente) = 1, 'un solo cliente por NIT';
  assert (select razon_social from cliente) = 'Perez Sociedad', 'razón social actualizada';
  assert (select contacto from cliente) = '70011223', 'contacto conservado';
  assert (select count(*) from movimiento where cliente_id is not null) = 3, 'tres líneas ligadas al cliente';
  assert (select count(*) from movimiento where tipo = 'VENTA' and cliente_id is null) = 1, 'venta sin factura no tiene cliente';
  assert (select count(*) from v_facturas_pendientes) = 2, 'dos ventas pendientes de factura';
  assert (select sum(total) from v_facturas_pendientes) = 870, 'total pendiente 300+270+300';
end $$;
-- nadie crea ni edita clientes ni facturas a mano
select t_espera_error($$insert into cliente (nit_ci, razon_social) values ('9999999', 'Falso')$$, 'row-level security');
select t_espera_error($$insert into factura (grupo_venta, total) values ('G1', 10)$$, 'row-level security');
update cliente set razon_social = 'Hackeado';
do $$ begin assert (select razon_social from cliente) = 'Perez Sociedad', 'el usuario no edita clientes'; end $$;
reset role;
-- el servicio (sin RLS) puede emitir y las tablas se relacionan bien
insert into factura (cliente_id, grupo_venta, total, estado) select cliente_id, grupo_venta, total, 'Emitida' from v_facturas_pendientes limit 1;
do $$ begin assert (select count(*) from factura) = 1; end $$;
select t_login(1);
set role authenticated;
do $$ begin assert (select count(*) from factura) = 1, 'el propietario ve las facturas'; end $$;
\echo 'ALL OK facturacion v1'
