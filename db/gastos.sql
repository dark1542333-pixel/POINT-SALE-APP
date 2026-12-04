-- =====================================================================
--  EVERTOONS – gastos (egresos) registrados por el encargado; el propietario marca el deducible
--  Se aplica DESPUÉS de schema.sql (y antes o después de asientos.sql: los tipos son los que esa función reconoce).
-- =====================================================================

-- El encargado registra con esta función (no inserta directo): valida tipo, medio y respaldo y fija la fecha de hoy.
create function registrar_egreso(p_tipo text, p_monto numeric, p_medio text, p_respaldo text, p_detalle text default null)
returns bigint language plpgsql security definer set search_path = public as $$
declare v_id bigint;
begin
  if rol_actual() is distinct from 'encargado' then raise exception 'Solo el encargado registra gastos.'; end if;
  if p_tipo not in ('Alquiler', 'Sueldo vendedora', 'Luz', 'Agua', 'Teléfono e Internet', 'Compra menor', 'Comisión bancaria', 'Otro gasto') then raise exception 'Elija el tipo de gasto.'; end if;
  if p_monto is null or p_monto <= 0 or p_monto > 1000000 then raise exception 'Anote un monto mayor a cero.'; end if;
  if p_medio not in ('Efectivo', 'Caja chica', 'Banco') then raise exception 'Elija de dónde salió el dinero.'; end if;
  if p_tipo = 'Comisión bancaria' and p_medio <> 'Banco' then raise exception 'La comisión bancaria sale del banco.'; end if;
  if p_respaldo not in ('Factura', 'Recibo', 'Sin respaldo') then raise exception 'Elija el respaldo del gasto.'; end if;
  if p_tipo in ('Otro gasto', 'Compra menor') and length(btrim(coalesce(p_detalle, ''))) < 3 then raise exception 'Escriba en qué se gastó.'; end if;
  insert into egreso (fecha, tipo, detalle, monto, medio, respaldo, registrado_por)
  values ((now() at time zone 'America/La_Paz')::date, p_tipo, nullif(btrim(coalesce(p_detalle, '')), ''), round(p_monto, 2), p_medio, p_respaldo, auth.uid())
  returning id into v_id;
  return v_id;
end $$;
revoke all on function registrar_egreso(text, numeric, text, text, text) from public;
grant execute on function registrar_egreso(text, numeric, text, text, text) to authenticated;

-- Anulación: el encargado solo el mismo día; el propietario (control) cualquier día. Nunca se borra: queda quién, cuándo y por qué.
-- Si el gasto ya tenía asiento, la próxima generación de asientos crea el comprobante de reversión.
create function anular_egreso(p_id bigint, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare v_rol rol_usuario := rol_actual(); e egreso%rowtype;
begin
  if v_rol is null or v_rol = 'vendedora' then raise exception 'Solo el encargado o el propietario anulan gastos.'; end if;
  if length(btrim(coalesce(p_motivo, ''))) < 3 then raise exception 'Escriba el motivo de la anulación.'; end if;
  select * into e from egreso where id = p_id for update;
  if not found then raise exception 'No se encontró el gasto.'; end if;
  if e.estado = 'ANULADO' then raise exception 'Ya estaba anulado.'; end if;
  if v_rol = 'encargado' and e.fecha <> (now() at time zone 'America/La_Paz')::date then raise exception 'Solo se anula el mismo día. Avise al propietario.'; end if;
  update egreso set estado = 'ANULADO', anulado_por = auth.uid(), anulado_en = now(), motivo_anulacion = btrim(p_motivo) where id = p_id;
end $$;
revoke all on function anular_egreso(bigint, text) from public;
grant execute on function anular_egreso(bigint, text) to authenticated;

-- Insert directo cerrado: solo por la función.
drop policy if exists egreso_crear on egreso;
