-- =====================================================================
--  EVERTOONS – costo promedio móvil y costo fijo de salida (fase 1)
--  Se aplica DESPUÉS de db/schema.sql. Porta la función ledger() de Code.gs (v11).
--
--  Reglas (idénticas al libro v11):
--   * Promedio ponderado MÓVIL por variante (producto), en el orden de registro (id).
--   * Entradas: APERTURA, INGRESO, DEVOL_VENTA, AJUSTE_POS.  Salidas: VENTA, SALIDA, DEVOL_COMPRA, AJUSTE_NEG.
--   * Costo neto de una entrada = costo_unit * (1 - IVA) si el respaldo es 'Factura'; si no, costo_unit.
--   * DEVOL_VENTA y AJUSTE_POS sin costo entran al costo promedio vigente.
--   * Una entrada sin costo deja el costo "desconocido" hasta que el stock se agota.
--   * Una salida se valora al promedio vigente; si el costo es desconocido, no se fija (queda vacío).
--   * Los movimientos ANULADOS no cuentan.
--   * El cierre nocturno escribe el costo en movimiento.costo_fijo (una sola vez; el trigger lo protege).
-- =====================================================================

-- Cálculo puro: devuelve el costo de cada movimiento vigente: el costo neto de las entradas y el costo promedio de las salidas.
-- Uso interno: no se concede a los roles de la app (el encargado no debe ver costos).
create function calcular_costos(p_iva numeric default null)
returns table (movimiento_id bigint, tipo tipo_mov, costo numeric)
language plpgsql stable security definer set search_path = public as $$
declare
  v_iva numeric := coalesce(p_iva, (select (valor)::text::numeric from parametro where clave = 'iva'), 0);
  r record;
  v_prod int := -1;
  s numeric; v numeric; unk boolean; last numeric;
  c numeric; avg numeric;
begin
  for r in
    select m.id, m.producto_id, m.tipo, m.cantidad, m.costo_unit, m.respaldo
    from movimiento m
    where m.estado = 'VIGENTE'
    order by m.producto_id, m.id
  loop
    if r.producto_id <> v_prod then          -- nueva variante: estado en cero
      v_prod := r.producto_id; s := 0; v := 0; unk := false; last := null;
    end if;
    avg := case when unk then null when s > 0 then v / s else last end;

    if r.tipo in ('APERTURA', 'INGRESO', 'DEVOL_VENTA', 'AJUSTE_POS') then
      if r.tipo = 'DEVOL_VENTA' or (r.tipo = 'AJUSTE_POS' and r.costo_unit is null) then
        c := avg;
      elsif r.costo_unit is null then
        c := null;
      elsif r.respaldo = 'Factura' then
        c := r.costo_unit * (1 - v_iva);
      else
        c := r.costo_unit;
      end if;
      if c is not null then v := v + r.cantidad * c; else unk := true; end if;
      s := s + r.cantidad;
      if not unk and s > 0 then last := v / s; end if;
      movimiento_id := r.id; tipo := r.tipo; costo := c; return next;
    else                                      -- salida
      if avg is not null and s > 0 then v := v - least(r.cantidad, s) * avg; end if;
      s := s - r.cantidad;
      if avg is not null then last := avg; end if;
      if s <= 0 then v := 0; unk := false; end if;
      movimiento_id := r.id; tipo := r.tipo; costo := avg; return next;
    end if;
  end loop;
end $$;
revoke all on function calcular_costos(numeric) from public;

-- Cierre nocturno: fija el costo en las salidas (y devoluciones de venta) que aún no lo tienen.
-- Devuelve cuántos movimientos fijó. Puede llamarlo el propietario, el encargado o una tarea programada (sin sesión de usuario).
create function fijar_costos_salida() returns int
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  if auth.uid() is not null and rol_actual() is distinct from 'propietario' and rol_actual() is distinct from 'encargado' then
    raise exception 'No tiene permiso para fijar costos.';
  end if;
  perform pg_advisory_xact_lock(hashtext('evertoons_ventas'));
  update movimiento m
     set costo_fijo = round(c.costo, 4)
    from calcular_costos() c
   where m.id = c.movimiento_id and m.costo_fijo is null and c.costo is not null
     and c.tipo in ('VENTA', 'SALIDA', 'DEVOL_COMPRA', 'AJUSTE_NEG', 'DEVOL_VENTA');   -- las entradas se costean solas; solo se fijan salidas y devoluciones de venta
  get diagnostics n = row_count;
  return n;
end $$;
revoke all on function fijar_costos_salida() from public;
grant execute on function fijar_costos_salida() to authenticated;
