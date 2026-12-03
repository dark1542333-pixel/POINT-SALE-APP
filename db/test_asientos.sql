-- Prueba de asientos contables. Uso (desde la carpeta del repositorio):
--   createdb prueba4 && psql prueba4 -v ON_ERROR_STOP=1 -f db/test_asientos.sql
-- Debe terminar con: ALL OK asientos v1
create schema auth;
create table auth.users (id uuid primary key);
create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
do $$ begin if not exists (select 1 from pg_roles where rolname = 'authenticated') then create role authenticated nologin; end if; end $$;
\i db/schema.sql
\i db/costos.sql
\i db/asientos.sql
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

-- el encargado no genera asientos
select t_login(2);
set role authenticated;
select t_espera_error($$select generar_asientos()$$, 'Solo el propietario');
reset role;
select set_config('request.jwt.claim.sub', '', false);   -- vuelve a "sin sesión de usuario" (tarea programada)
select set_config('request.jwt.claim.sub', '', false);   -- vuelve a la sesión sin usuario (tarea programada)

-- primera corrida: 9 movimientos + 2 egresos + 2 retiros + 2 traslados + 1 pago = 16; 2 omitidos
create temp table r1 as select generar_asientos() as j;
do $$ declare j jsonb := (select j from r1); begin
  assert (j ->> 'creados')::int = 16, 'creados ' || j::text;
  assert jsonb_array_length(j -> 'omitidos') = 2, 'omitidos ' || (j -> 'omitidos')::text;
end $$;
create function saldo(p_cta text, p_col text) returns numeric language sql stable as $$
  select coalesce(sum(case when p_col = 'debe' then debe else haber end), 0) from diario_linea where cuenta = p_cta $$;
do $$ begin
  assert (select sum(debe) from diario_linea) = (select sum(haber) from diario_linea), 'el diario cuadra';
  assert saldo('1.1.3.001.001', 'debe') = 1534.25 and saldo('1.1.3.001.001', 'haber') = 451.25, 'inventario';
  assert saldo('1.1.6.001.001', 'debe') = 156, 'IVA crédito fiscal (compra con factura)';
  assert saldo('2.1.4.008.001', 'haber') = 10, 'IUE retenido';
  assert saldo('2.1.4.001.001', 'haber') = 39, 'IVA débito (venta con factura pendiente)';
  assert saldo('4.1.1.001.001', 'haber') = 761, 'ventas 261 + 200 + 300';
  assert saldo('2.1.4.004.001', 'haber') = 30 and saldo('2.1.4.004.001', 'debe') = 6, 'IT por pagar';
  assert saldo('5.1.3.001.001', 'debe') = 200, 'devolución en ventas';
  assert saldo('3.1.1.001.002', 'haber') = 1000 and saldo('2.1.2.001.001', 'debe') = 100, 'aporte y pago a proveedor';
  assert saldo('5.3.2.013.001', 'debe') = 3500 and saldo('5.3.6.007.001', 'debe') = 50, 'egresos';
  assert (select count(*) from comprobante where tipo = 'CT') = 5, 'CT: apertura, salida, ajuste y 2 traslados';
  assert (select count(*) from comprobante where tipo = 'CI') = 4, 'CI: M4, M5, M9 y el aporte';
  assert (select count(*) from comprobante where tipo = 'CE') = 7, 'CE: M2, M3, M6, alquiler, compra menor, retiro y pago';
  assert (select count(*) from comprobante) = 16;
  -- numeración correlativa por tipo y gestión
  assert not exists (select 1 from comprobante group by tipo, gestion having max(numero) <> count(*)), 'numeración correlativa';
  assert (select comprobante from egreso where tipo = 'Alquiler') like 'CE-%', 'el egreso queda ligado a su comprobante';
  assert (select count(*) from egreso where comprobante is null) = 1 and (select count(*) from pago_proveedor where comprobante is null) = 1;
end $$;

-- segunda corrida: no crea nada nuevo (solo reintenta los 2 omitidos, que siguen inválidos)
do $$ declare j jsonb := generar_asientos(); begin assert (j ->> 'creados')::int = 0, '2ª corrida ' || j::text; end $$;

-- anulación de M9 ya contabilizado: se revierte
update movimiento set estado = 'ANULADO', anulado_por = '00000000-0000-0000-0000-000000000002', motivo_anulacion = 'error' where numero = 'M00009';
do $$ declare j jsonb := generar_asientos(); begin assert (j ->> 'creados')::int = 1, 'reversión ' || j::text; end $$;
do $$ begin
  assert (select sum(debe) from diario_linea) = (select sum(haber) from diario_linea), 'cuadra tras la reversión';
  assert saldo('4.1.1.001.001', 'debe') = 300, 'ventas revertidas';
  assert saldo('1.1.3.001.001', 'debe') = 1624.5, 'inventario repuesto';
  assert (select count(*) from comprobante where clase = 'Reversión') = 1;
end $$;
do $$ declare j jsonb := generar_asientos(); begin assert (j ->> 'creados')::int = 0, 'sin más reversiones'; end $$;
\echo 'ALL OK asientos v1'
