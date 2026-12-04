-- =====================================================================
--  EVERTOONS – ingreso de mercadería (compras), costos actuales y cambio de precios
--  Se aplica DESPUÉS de schema.sql y costos.sql (y antes o después de asientos/panel: no depende de ellos).
--  Solo el propietario compra y cambia precios. Todo queda registrado: quién, cuándo, valor anterior.
-- =====================================================================

-- 'Crédito' (compra a plazo) no se ofrece en ventas, pero sí al comprar.
insert into medio_pago (nombre, orden, activo) values ('Crédito', 9, false) on conflict do nothing;

-- ---------- historial de precios ----------
create table precio_historial (
  id             bigint generated always as identity primary key,
  producto_id    int not null references producto (id),
  precio_antes   numeric(12,2),
  precio_nuevo   numeric(12,2),
  nota           text,
  cambiado_por   uuid,
  cambiado_en    timestamptz not null default now()
);
create index precio_historial_prod_idx on precio_historial (producto_id, cambiado_en desc);
alter table precio_historial enable row level security;
create policy ph_ver on precio_historial for select using (rol_actual() = 'propietario');

create function producto_precio_log() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.precio is distinct from old.precio then
    insert into precio_historial (producto_id, precio_antes, precio_nuevo, nota, cambiado_por)
    values (new.id, old.precio, new.precio, nullif(current_setting('evertoons.nota_precio', true), ''), auth.uid());
  end if;
  return new;
end $$;
create trigger producto_precio_log after update of precio on producto for each row execute function producto_precio_log();

-- ---------- costo actual por variante (promedio móvil vigente) ----------
-- Misma regla que calcular_costos(); devuelve el costo promedio al día de hoy. Solo el propietario.
create function costos_actuales(p_iva numeric default null)
returns table (producto_id int, stock int, costo numeric)
language plpgsql stable security definer set search_path = public as $$
declare
  v_iva numeric := coalesce(p_iva, (select (valor)::text::numeric from parametro where clave = 'iva'), 0);
  r record; v_prod int := -1; s numeric; v numeric; unk boolean; last numeric; c numeric; avg numeric;
begin
  if rol_actual() is distinct from 'propietario' then raise exception 'Solo el propietario ve los costos.'; end if;
  for r in
    select m.producto_id as pid, m.tipo, m.cantidad, m.costo_unit, m.respaldo
    from movimiento m where m.estado = 'VIGENTE' order by m.producto_id, m.id
  loop
    if r.pid <> v_prod then
      if v_prod <> -1 then
        producto_id := v_prod; stock := s::int; costo := case when unk then null when s > 0 then v / s else last end; return next;
      end if;
      v_prod := r.pid; s := 0; v := 0; unk := false; last := null;
    end if;
    avg := case when unk then null when s > 0 then v / s else last end;
    if r.tipo in ('APERTURA', 'INGRESO', 'DEVOL_VENTA', 'AJUSTE_POS') then
      if r.tipo = 'DEVOL_VENTA' or (r.tipo = 'AJUSTE_POS' and r.costo_unit is null) then c := avg;
      elsif r.costo_unit is null then c := null;
      elsif r.respaldo = 'Factura' then c := r.costo_unit * (1 - v_iva);
      else c := r.costo_unit; end if;
      if c is not null then v := v + r.cantidad * c; else unk := true; end if;
      s := s + r.cantidad;
      if not unk and s > 0 then last := v / s; end if;
    else
      if avg is not null and s > 0 then v := v - least(r.cantidad, s) * avg; end if;
      s := s - r.cantidad;
      if avg is not null then last := avg; end if;
      if s <= 0 then v := 0; unk := false; end if;
    end if;
  end loop;
  if v_prod <> -1 then
    producto_id := v_prod; stock := s::int; costo := case when unk then null when s > 0 then v / s else last end; return next;
  end if;
end $$;
revoke all on function costos_actuales(numeric) from public;
grant execute on function costos_actuales(numeric) to authenticated;

-- ---------- compra de mercadería ----------
-- p_lineas: [{"producto_id": 12, "cantidad": 6, "costo": 120}
--            {"nuevo": {"marca":"Vizzano","codigo":"1290","letra":"","descripcion":"Zapatilla","color":"Negro","talla":36,"precio":320}, "cantidad": 3, "costo": 150}]
-- "costo" es el costo unitario TAL COMO SE PAGA (con IVA si es con factura). El sistema descuenta el IVA al costear.
-- p_respaldo: 'Factura' | 'Sin factura (retención)' | 'Nota taller propio' | 'Recibo'
create function registrar_compra(p_proveedor text, p_respaldo text, p_nro_doc text, p_medio text, p_lineas jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_ln jsonb; v_n jsonb; v_pid int; v_mid int; v_cant int; v_costo numeric; v_num text; v_nums text[] := '{}';
  v_total numeric := 0; v_nuevos int := 0; v_fecha date := (now() at time zone 'America/La_Paz')::date; v_talla numeric; v_precio numeric;
  v_cod text; v_let text; v_col text;
begin
  if rol_actual() is distinct from 'propietario' then raise exception 'Solo el propietario ingresa mercadería.'; end if;
  if length(btrim(coalesce(p_proveedor, ''))) < 2 then raise exception 'Anote el proveedor.'; end if;
  if p_respaldo not in ('Factura', 'Sin factura (retención)', 'Nota taller propio', 'Recibo') then raise exception 'Elija el respaldo de la compra.'; end if;
  if not exists (select 1 from medio_pago where nombre = p_medio) then raise exception 'Elija cómo se paga la compra.'; end if;
  if p_respaldo = 'Factura' and length(btrim(coalesce(p_nro_doc, ''))) < 1 then raise exception 'Anote el número de factura.'; end if;
  if jsonb_typeof(p_lineas) <> 'array' or jsonb_array_length(p_lineas) = 0 then raise exception 'No hay productos en la compra.'; end if;
  if jsonb_array_length(p_lineas) > 80 then raise exception 'Máximo 80 líneas por compra.'; end if;

  perform pg_advisory_xact_lock(hashtext('evertoons_ventas'));       -- mismo candado que las ventas: el stock no se mueve a medias

  for v_ln in select * from jsonb_array_elements(p_lineas) loop
    v_cant  := (v_ln ->> 'cantidad')::int;
    v_costo := (v_ln ->> 'costo')::numeric;
    if v_cant is null or v_cant <= 0 or v_cant > 1000 then raise exception 'La cantidad debe estar entre 1 y 1000.'; end if;
    if v_costo is null or v_costo <= 0 then raise exception 'Falta el costo de una línea.'; end if;

    if v_ln ? 'nuevo' then                                              -- variante nueva: se crea (o se reutiliza si ya existía)
      v_n := v_ln -> 'nuevo';
      v_cod := btrim(coalesce(v_n ->> 'codigo', '')); v_let := btrim(coalesce(v_n ->> 'letra', '')); v_col := btrim(coalesce(v_n ->> 'color', ''));
      v_talla := (v_n ->> 'talla')::numeric; v_precio := nullif(v_n ->> 'precio', '')::numeric;
      if length(btrim(coalesce(v_n ->> 'marca', ''))) < 2 or v_cod = '' or v_col = '' or v_talla is null or v_talla <= 0 then
        raise exception 'Producto nuevo incompleto: marca, código, color y talla son obligatorios.';
      end if;
      select id into v_mid from marca where lower(nombre) = lower(btrim(v_n ->> 'marca'));
      if v_mid is null then insert into marca (nombre) values (btrim(v_n ->> 'marca')) returning id into v_mid; end if;
      select id into v_pid from producto where lower(codigo) = lower(v_cod) and lower(letra) = lower(v_let) and lower(color) = lower(v_col) and talla = v_talla;
      if v_pid is null then
        insert into producto (marca_id, codigo, letra, descripcion, color, talla, precio)
        values (v_mid, v_cod, v_let, btrim(coalesce(v_n ->> 'descripcion', '')), v_col, v_talla, v_precio) returning id into v_pid;
        v_nuevos := v_nuevos + 1;
      end if;
    else
      v_pid := (v_ln ->> 'producto_id')::int;
      if not exists (select 1 from producto where id = v_pid) then raise exception 'Producto no encontrado: %', v_ln ->> 'producto_id'; end if;
    end if;

    insert into movimiento (fecha, hora, tipo, producto_id, cantidad, costo_unit, respaldo, nro_documento, proveedor, medio_pago, registrado_por)
    values (v_fecha, (now() at time zone 'America/La_Paz')::time(0), 'INGRESO', v_pid, v_cant, round(v_costo, 4), p_respaldo,
            nullif(btrim(coalesce(p_nro_doc, '')), ''), btrim(p_proveedor), p_medio, auth.uid())
    returning numero into v_num;
    v_nums := v_nums || v_num; v_total := v_total + v_cant * v_costo;
  end loop;
  return jsonb_build_object('numeros', to_jsonb(v_nums), 'total', round(v_total, 2), 'pares', (select coalesce(sum((x ->> 'cantidad')::int), 0) from jsonb_array_elements(p_lineas) x), 'productos_nuevos', v_nuevos);
end $$;
revoke all on function registrar_compra(text, text, text, text, jsonb) from public;
grant execute on function registrar_compra(text, text, text, text, jsonb) to authenticated;

-- ---------- cambio de precios ----------
-- p_cambios: [{"producto_id": 12, "precio": 350}, ...]  (máx. 500). El historial guarda precio anterior, quién y la nota.
create function cambiar_precios(p_cambios jsonb, p_nota text default null) returns int
language plpgsql security definer set search_path = public as $$
declare v_c jsonb; n int := 0; v_precio numeric;
begin
  if rol_actual() is distinct from 'propietario' then raise exception 'Solo el propietario cambia precios.'; end if;
  if jsonb_typeof(p_cambios) <> 'array' or jsonb_array_length(p_cambios) = 0 then raise exception 'No hay precios para cambiar.'; end if;
  if jsonb_array_length(p_cambios) > 500 then raise exception 'Máximo 500 productos por cambio.'; end if;
  perform set_config('evertoons.nota_precio', coalesce(btrim(p_nota), ''), true);
  for v_c in select * from jsonb_array_elements(p_cambios) loop
    v_precio := (v_c ->> 'precio')::numeric;
    if v_precio is null or v_precio <= 0 then raise exception 'El precio debe ser mayor a cero.'; end if;
    update producto set precio = round(v_precio, 2) where id = (v_c ->> 'producto_id')::int and precio is distinct from round(v_precio, 2);
    if found then n := n + 1; end if;
  end loop;
  return n;
end $$;
revoke all on function cambiar_precios(jsonb, text) from public;
grant execute on function cambiar_precios(jsonb, text) to authenticated;
