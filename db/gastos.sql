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

-- Insert directo cerrado: solo por la función.
drop policy if exists egreso_crear on egreso;
