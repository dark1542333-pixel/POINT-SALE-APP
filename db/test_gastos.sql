-- Prueba de gastos. Uso: createdb prueba7 && psql prueba7 -v ON_ERROR_STOP=1 -f db/test_gastos.sql
-- Debe terminar con: ALL OK gastos v1
create schema auth;
create table auth.users (id uuid primary key);
create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
do $$ begin if not exists (select 1 from pg_roles where rolname = 'authenticated') then create role authenticated nologin; end if; end $$;
\i db/schema.sql
\i db/costos.sql
\i db/facturacion.sql
\i db/asientos.sql
\i db/panel.sql
\i db/gastos.sql
grant usage on schema public, auth to authenticated;
grant select, insert, update, delete on all tables in schema public to authenticated;
grant usage on all sequences in schema public to authenticated;
grant execute on function auth.uid() to authenticated;
insert into auth.users values ('00000000-0000-0000-0000-000000000001'), ('00000000-0000-0000-0000-000000000002');
insert into perfil values ('00000000-0000-0000-0000-000000000001', 'Propietario', 'propietario', true),
                          ('00000000-0000-0000-0000-000000000002', 'Encargado', 'encargado', true);
do $$
declare id1 bigint; falla boolean; r jsonb; d text;
begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
  set local role authenticated;
  id1 := registrar_egreso('Luz', 85.5, 'Efectivo', 'Factura');
  perform registrar_egreso('Compra menor', 20, 'Caja chica', 'Sin respaldo', 'Bolsas');
  perform registrar_egreso('Comisión bancaria', 12, 'Banco', 'Recibo');
  assert (select count(*) from egreso where fecha = (now() at time zone 'America/La_Paz')::date) = 3, 'tres gastos hoy';
  falla := false; begin perform registrar_egreso('Viaje', 10, 'Efectivo', 'Recibo'); exception when others then falla := true; end; assert falla, 'tipo inválido';
  falla := false; begin perform registrar_egreso('Luz', 0, 'Efectivo', 'Recibo'); exception when others then falla := true; end; assert falla, 'monto cero';
  falla := false; begin perform registrar_egreso('Luz', 5, 'QR', 'Recibo'); exception when others then falla := true; end; assert falla, 'medio inválido';
  falla := false; begin perform registrar_egreso('Comisión bancaria', 5, 'Efectivo', 'Recibo'); exception when others then falla := true; end; assert falla, 'comisión en efectivo';
  falla := false; begin perform registrar_egreso('Otro gasto', 5, 'Efectivo', 'Recibo', ''); exception when others then falla := true; end; assert falla, 'otro sin detalle';
  falla := false; begin perform registrar_egreso('Luz', 5, 'Efectivo', 'Nada'); exception when others then falla := true; end; assert falla, 'respaldo inválido';
  falla := false; begin insert into egreso (fecha, tipo, monto, medio, respaldo, registrado_por) values (current_date, 'Luz', 5, 'Efectivo', 'Recibo', auth.uid()); exception when others then falla := true; end; assert falla, 'insert directo cerrado';
  update egreso set deducible = 'Sí' where id = id1; assert (select deducible from egreso where id = id1) is null, 'encargado no marca deducible';
  -- propietario: no registra gastos, sí marca deducible, y los asientos cuadran
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
  falla := false; begin perform registrar_egreso('Luz', 5, 'Efectivo', 'Recibo'); exception when others then falla := true; end; assert falla, 'propietario no registra gastos';
  update egreso set deducible = 'Sí' where id = id1; assert (select deducible from egreso where id = id1) = 'Sí', 'propietario marca deducible';
  r := generar_asientos(); assert (r ->> 'creados')::int = 3, 'asientos de gastos: ' || r::text;
  assert (select coalesce(sum(debe), 0) = coalesce(sum(haber), 0) and sum(debe) = 117.5 from diario_linea), 'diario cuadra 117.50';
  -- anulación: gasto ya contabilizado (Luz 85.5) lo anula el propietario -> reversión; gasto sin contabilizar se anula sin asiento
  perform anular_egreso(id1, 'Error de monto');
  r := generar_asientos(); assert (r ->> 'creados')::int = 1, 'reversión creada: ' || r::text;
  assert (select count(*) from comprobante where clase = 'Reversión' and glosa like 'REVERSIÓN gasto%') = 1, 'comprobante de reversión';
  assert (select coalesce(sum(debe), 0) = coalesce(sum(haber), 0) from diario_linea), 'diario cuadra tras reversión';
  assert (select reversion is not null from egreso where id = id1), 'reversión enlazada';
  assert (select sum(d.debe) - sum(d.haber) from diario_linea d where d.cuenta = cta('LUZ')) = 0, 'la cuenta Luz queda en cero';
  r := generar_asientos(); assert (r ->> 'creados')::int = 0, 'no repite la reversión';
  falla := false; begin perform anular_egreso(id1, 'otra vez'); exception when others then falla := true; end; assert falla, 'ya anulado';
  falla := false; begin update egreso set estado = 'VIGENTE' where id = id1; exception when others then falla := true; end; assert falla, 'no se reactiva';
  assert (select gastos_mes from (select (panel_propietario() ->> 'gastos_mes')::numeric as gastos_mes) x) = 32, 'panel excluye el anulado (20 + 12)';
  -- encargado: anula el mismo día; no anula uno de otro día; motivo obligatorio
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
  id1 := registrar_egreso('Agua', 30, 'Efectivo', 'Recibo');
  falla := false; begin perform anular_egreso(id1, ''); exception when others then falla := true; end; assert falla, 'motivo obligatorio';
  perform anular_egreso(id1, 'Se anotó dos veces');
  assert (select estado from egreso where id = id1) = 'ANULADO' and (select count(*) from comprobante where glosa like '%Agua%') = 0, 'anulado sin asiento';
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
  perform generar_asientos();
  assert (select count(*) from comprobante where glosa like '%Agua%') = 0, 'un gasto anulado antes de contabilizar nunca genera asiento';
  reset role; alter table egreso disable trigger egreso_solo_deducible;       -- solo la prueba: simula un gasto de ayer
  update egreso set fecha = fecha - 1 where id = (select min(id) from egreso where estado = 'VIGENTE');
  alter table egreso enable trigger egreso_solo_deducible; set local role authenticated;
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
  falla := false; begin perform anular_egreso((select min(id) from egreso where estado = 'VIGENTE'), 'ayer'); exception when others then falla := true; end; assert falla, 'encargado no anula de otro día';
  reset role;
  raise notice 'ALL OK gastos v1';
end $$;
