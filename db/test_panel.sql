-- Prueba del panel del propietario. Uso (desde la carpeta del repositorio):
--   createdb prueba5 && psql prueba5 -v ON_ERROR_STOP=1 -f db/test_panel.sql
-- Debe terminar con: ALL OK panel v1
create schema auth;
create table auth.users (id uuid primary key);
create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
do $$ begin if not exists (select 1 from pg_roles where rolname = 'authenticated') then create role authenticated nologin; end if; end $$;
\i db/schema.sql
\i db/costos.sql
\i db/facturacion.sql
\i db/asientos.sql
\i db/panel.sql
grant usage on schema public, auth to authenticated;
grant select, insert, update, delete on all tables in schema public to authenticated;
grant usage on all sequences in schema public to authenticated;
grant execute on function auth.uid() to authenticated;

insert into auth.users values ('00000000-0000-0000-0000-000000000001'), ('00000000-0000-0000-0000-000000000002');
insert into perfil values ('00000000-0000-0000-0000-000000000001', 'Propietario', 'propietario', true),
                          ('00000000-0000-0000-0000-000000000002', 'Encargado', 'encargado', true);
insert into marca (nombre) values ('Evertoons');
insert into vendedora (nombre) values ('Ana');
insert into producto (marca_id, codigo, color, talla, precio) values (1, '2410', 'Negro', 37, 300);

-- M1..M9 (variante única). Costo promedio: ver comentarios.
insert into movimiento (fecha, tipo, producto_id, cantidad, costo_unit, respaldo, medio_pago, registrado_por) values
  (current_date, 'APERTURA', 1, 2, 100, 'Apertura / histórico', null, '00000000-0000-0000-0000-000000000001'),            -- M1: 200
  (current_date, 'INGRESO',  1, 10, 120, 'Factura', 'Efectivo', '00000000-0000-0000-0000-000000000001'),                  -- M2: neto 104.4 c/u
  (current_date, 'INGRESO',  1, 4, 50, 'Sin factura (retención)', 'Efectivo', '00000000-0000-0000-0000-000000000001');    -- M3: promedio -> 90.25
insert into movimiento (fecha, tipo, producto_id, cantidad, precio_unit, medio_pago, vendedora_id, factura, registrado_por) values
  (current_date, 'VENTA',       1, 1, 300, 'QR',       1, 'Pendiente', '00000000-0000-0000-0000-000000000002'),           -- M4
  (current_date, 'VENTA',       1, 1, 200, 'Efectivo', 1, 'No',        '00000000-0000-0000-0000-000000000002'),           -- M5
  (current_date, 'DEVOL_VENTA', 1, 1, 200, 'Efectivo', 1, 'No',        '00000000-0000-0000-0000-000000000002');           -- M6
insert into movimiento (fecha, tipo, producto_id, cantidad, registrado_por) values
  (current_date, 'SALIDA',     1, 1, '00000000-0000-0000-0000-000000000001'),                                              -- M7
  (current_date, 'AJUSTE_NEG', 1, 1, '00000000-0000-0000-0000-000000000001');                                              -- M8
insert into movimiento (fecha, tipo, producto_id, cantidad, precio_unit, medio_pago, vendedora_id, factura, registrado_por) values
  (current_date, 'VENTA',       1, 1, 300, 'Efectivo', 1, 'No',        '00000000-0000-0000-0000-000000000002');           -- M9 (se anulará)

insert into egreso (fecha, tipo, detalle, monto, medio, respaldo, registrado_por) values
  (current_date, 'Alquiler', 'Alquiler del local', 3500, 'Efectivo', 'Ninguno', '00000000-0000-0000-0000-000000000002'),
  (current_date, 'Compra menor', 'Bolsas', 50, 'Caja chica', 'Recibo', '00000000-0000-0000-0000-000000000002'),
  (current_date, 'Comisión bancaria', null, 10, 'Efectivo', 'Ninguno', '00000000-0000-0000-0000-000000000002');               -- no válido: debe ser Banco
insert into retiro (fecha, tipo, monto, medio, motivo, registrado_por) values
  (current_date, 'Retiro', 500, 'Efectivo', 'Uso personal', '00000000-0000-0000-0000-000000000001'),
  (current_date, 'Aporte', 1000, 'Banco', null, '00000000-0000-0000-0000-000000000001');
insert into traslado (fecha, tipo, monto, registrado_por) values
  (current_date, 'Depósito de efectivo al banco', 400, '00000000-0000-0000-0000-000000000001'),
  (current_date, 'Reposición de caja chica', 300, '00000000-0000-0000-0000-000000000001');
insert into pago_proveedor (fecha, proveedor, monto, medio, doc, registrado_por) values
  (current_date, 'Vizzano', 100, 'Transferencia', 'REC-1', '00000000-0000-0000-0000-000000000001'),
  (current_date, 'Otro', 50, 'Crédito', null, '00000000-0000-0000-0000-000000000001');                                       -- no válido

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


select set_config('request.jwt.claim.sub', '', false);
-- el encargado no ve el panel
select t_login(2);
set role authenticated;
select t_espera_error($$select panel_propietario()$$, 'Solo el propietario');
reset role;
-- el propietario sí (y la consulta pone al día los asientos por su cuenta)
select t_login(1);
set role authenticated;
create temp table pj as select panel_propietario() as j;
reset role;
grant select on pj to public;
do $$ declare j jsonb := (select j from pj); begin
  assert (j #>> '{dia,ventas}')::numeric = 600, 'ventas del día: 300 + 200 - 200 + 300 ' || (j #>> '{dia,ventas}');
  assert (j #>> '{dia,pares}')::int = 2, 'pares del día';
  assert (j #>> '{dia,descuento}')::numeric = 0, 'descuento (los datos de prueba no traen descuento_par)';
  assert (select t from jsonb_to_recordset(j #> '{dia,por_medio}') as x(nombre text, total numeric) cross join lateral (select total as t) q where nombre = 'QR') = 300, 'QR';
  assert (select total from jsonb_to_recordset(j #> '{dia,por_medio}') as x(nombre text, total numeric) where nombre = 'Efectivo') = 300, 'Efectivo 200 - 200 + 300';
  assert (j #>> '{mes,ventas}')::numeric = 600 and (j #>> '{mes,pares}')::int = 2, 'mes';
  assert (j #>> '{mes,margen}')::numeric = 380.5, 'margen: 170.75 + 109.75 - 109.75 + 209.75 = ' || (j #>> '{mes,margen}');
  assert (j #>> '{mes,por_marca,0,nombre}') = 'Evertoons' and (j #>> '{mes,por_marca,0,total}')::numeric = 600, 'por marca';
  assert jsonb_array_length(j -> 'serie') = 14 and (j #>> '{serie,13,total}')::numeric = 600, 'serie de 14 días';
  assert (j #>> '{caja,efectivo}')::numeric = -5784 and (j #>> '{caja,chica}')::numeric = 250 and (j #>> '{caja,banco}')::numeric = 1600, 'caja: ' || (j -> 'caja')::text;
  assert (j #>> '{inventario,pares}')::int = 12 and (j #>> '{inventario,valor}')::numeric = 1083, 'inventario ' || (j -> 'inventario')::text;
  assert (j #>> '{facturas,n}')::int = 1 and (j #>> '{facturas,total}')::numeric = 300, 'facturas pendientes';
  assert (j ->> 'gastos_mes')::numeric = 3560, 'gastos del mes';
  assert (j #>> '{retiros_mes,retiros}')::numeric = 500 and (j #>> '{retiros_mes,aportes}')::numeric = 1000, 'retiros y aportes';
  assert jsonb_array_length(j -> 'ultimos_retiros') = 2, 'últimos retiros';
end $$;
\echo 'ALL OK panel v1'
