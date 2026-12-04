-- =====================================================================
--  EVERTOONS – asientos contables (PUCT) generados desde movimientos, egresos, retiros, traslados y pagos
--  Se aplica DESPUÉS de db/schema.sql y db/costos.sql. Porta buildAsientos / buildEgresos / buildRetiros /
--  buildTraslados y registrarPagosProv de Code.gs (v11). Cada comprobante cuadra (lo exige schema.sql).
--  Tipo de comprobante: CI = entra dinero (caja/bancos), CE = sale dinero, CT = traspaso. Numerado por tipo y gestión.
-- =====================================================================

alter table comprobante add column clase text not null default 'Normal' check (clase in ('Normal', 'Manual', 'Pago', 'Reversión', 'Cierre'));

insert into parametro (clave, valor, descripcion) values
  ('retencion', '"Sí"'::jsonb, '¿Retener IUE e IT en compras sin factura? (Sí/No)')
on conflict (clave) do nothing;

-- Plan de cuentas (subconjunto comercial del PUCT) y nombres clave que usa el programa
insert into plan_cuenta (codigo, nombre, nivel) values
  ('1.1.1.001.001', 'Caja ventas (efectivo)', 5), ('1.1.1.001.002', 'Caja chica', 5), ('1.1.1.002.001', 'Banco – cuenta única', 5),
  ('1.1.3.001.001', 'Mercadería en tienda (Kardex)', 5), ('1.1.3.001.002', 'Mercadería en otras sucursales', 5), ('1.1.6.001.001', 'IVA crédito fiscal', 5),
  ('2.1.2.001.001', 'Proveedores', 5), ('2.1.2.001.002', 'Producción propia por regularizar', 5), ('2.1.4.001.001', 'IVA débito fiscal', 5),
  ('2.1.4.004.001', 'IT por pagar', 5), ('2.1.4.008.001', 'IUE retenido por pagar', 5),
  ('3.1.1.001.001', 'Capital inicial', 5), ('3.1.1.001.002', 'Aportes del propietario', 5), ('3.1.1.001.003', 'Retiros del propietario', 5),
  ('3.1.3.001.001', 'Resultados acumulados', 5), ('3.1.4.001.001', 'Utilidad de la gestión', 5), ('3.1.4.002.001', 'Pérdida de la gestión', 5),
  ('4.1.1.001.001', 'Ventas de calzado', 5), ('4.1.1.010.001', 'Sobrantes de inventario', 5),
  ('5.1.1.001.001', 'Costo de mercaderías vendidas', 5), ('5.1.3.001.001', 'Devoluciones en ventas', 5), ('5.2.5.002.001', 'Impuesto a las transacciones (IT)', 5),
  ('5.3.1.001.001', 'Sueldo de la vendedora', 5), ('5.3.2.001.001', 'Energía eléctrica', 5), ('5.2.2.002.001', 'Agua', 5), ('5.2.2.003.001', 'Teléfono e Internet', 5),
  ('5.3.2.013.001', 'Alquiler del local', 5), ('5.3.6.007.001', 'Compras menores', 5), ('5.3.6.007.002', 'Otros gastos', 5),
  ('5.3.6.003.001', 'Baja en inventarios (faltantes)', 5), ('5.4.1.005.001', 'Comisiones bancarias', 5)
on conflict (codigo) do nothing;

create table cuenta_clave (clave text primary key, codigo text not null references plan_cuenta (codigo));
insert into cuenta_clave (clave, codigo) values
  ('CAJA', '1.1.1.001.001'), ('CHICA', '1.1.1.001.002'), ('BANCOS', '1.1.1.002.001'), ('INV', '1.1.3.001.001'), ('OTRASUC', '1.1.3.001.002'),
  ('CF', '1.1.6.001.001'), ('PROV', '2.1.2.001.001'), ('CPP', '2.1.2.001.002'), ('DF', '2.1.4.001.001'), ('ITP', '2.1.4.004.001'), ('IUEP', '2.1.4.008.001'),
  ('CAPITAL', '3.1.1.001.001'), ('APORTES', '3.1.1.001.002'), ('RETIROS', '3.1.1.001.003'), ('ACUM', '3.1.3.001.001'), ('UTIL', '3.1.4.001.001'), ('PERD', '3.1.4.002.001'),
  ('VENTAS', '4.1.1.001.001'), ('SOBR', '4.1.1.010.001'), ('CMV', '5.1.1.001.001'), ('DEVV', '5.1.3.001.001'), ('ITG', '5.2.5.002.001'),
  ('SUELDO', '5.3.1.001.001'), ('LUZ', '5.3.2.001.001'), ('AGUA', '5.2.2.002.001'), ('TEL', '5.2.2.003.001'), ('ALQ', '5.3.2.013.001'),
  ('MENORES', '5.3.6.007.001'), ('OTROS', '5.3.6.007.002'), ('FALT', '5.3.6.003.001'), ('COMIS', '5.4.1.005.001');

-- Traslados entre caja, caja chica y banco, y pagos a proveedores (hojas Banco y Pagos_Prov del libro)
create table traslado (
  id bigint generated always as identity primary key,
  fecha date not null, tipo text not null check (tipo in ('Depósito de efectivo al banco', 'Retiro del banco a caja', 'Reposición de caja chica')),
  monto numeric(14,2) not null check (monto > 0), detalle text, comprobante text,
  registrado_por uuid not null references perfil (id), creado timestamptz not null default now());
create table pago_proveedor (
  id bigint generated always as identity primary key,
  fecha date not null, proveedor text not null, monto numeric(14,2) not null check (monto > 0), medio text not null default 'Efectivo',
  doc text, observacion text, comprobante text,
  registrado_por uuid not null references perfil (id), creado timestamptz not null default now());
-- Qué movimientos ya tienen asiento (el movimiento no se edita) y, si se anuló después, su reversión.
create table movimiento_asiento (
  movimiento_id bigint primary key references movimiento (id),
  comprobante_id bigint not null references comprobante (id),
  reversion_id bigint references comprobante (id));
alter table cuenta_clave enable row level security;  alter table traslado enable row level security;
alter table pago_proveedor enable row level security; alter table movimiento_asiento enable row level security;
create policy ck_ver on cuenta_clave for select using (rol_actual() = 'propietario');
create policy tras_ver on traslado for select using (rol_actual() = 'propietario');
create policy pago_ver on pago_proveedor for select using (rol_actual() = 'propietario');
create policy ma_ver on movimiento_asiento for select using (rol_actual() = 'propietario');

-- ---------- utilidades ----------
create function cta(p_clave text) returns text language sql stable as $$ select codigo from cuenta_clave where clave = p_clave $$;
-- Cuenta que se acredita en una compra o se usa en un pago: Efectivo→Caja; Crédito→Proveedores; QR/Tarjeta/Transferencia→Bancos.
create function cta_pago(p_medio text, p_defecto text default 'Efectivo') returns text language sql stable as $$
  select case coalesce(nullif(btrim(coalesce(p_medio, '')), ''), p_defecto, 'Efectivo')
           when 'Efectivo' then cta('CAJA') when 'Crédito' then cta('PROV') else cta('BANCOS') end $$;
-- (jsonb_build_object no se suma a una lista con ||: se envuelve en jsonb_build_array)
create function asiento_dr(l jsonb, p_cta text, v numeric) returns jsonb language sql immutable as $$
  select case when round(v, 2) > 0 then l || jsonb_build_array(jsonb_build_object('cta', p_cta, 'debe', round(v, 2), 'haber', 0)) else l end $$;
create function asiento_cr(l jsonb, p_cta text, v numeric) returns jsonb language sql immutable as $$
  select case when round(v, 2) > 0 then l || jsonb_build_array(jsonb_build_object('cta', p_cta, 'debe', 0, 'haber', round(v, 2))) else l end $$;

-- Crea un comprobante (cuadrado) y devuelve su id. El tipo sale del efecto en caja y bancos, salvo que se indique.
create function crear_comprobante(p_fecha date, p_glosa text, p_origen text, p_lineas jsonb, p_clase text default 'Normal', p_tipo text default null)
returns bigint language plpgsql security definer set search_path = public as $$
declare v_net numeric; v_d numeric; v_h numeric; v_tipo text; v_gest int := extract(year from p_fecha)::int; v_num int; v_id bigint;
begin
  select coalesce(sum((x ->> 'debe')::numeric), 0), coalesce(sum((x ->> 'haber')::numeric), 0),
         coalesce(sum(case when (x ->> 'cta') like '1.1.1.%' then (x ->> 'debe')::numeric - (x ->> 'haber')::numeric end), 0)
    into v_d, v_h, v_net from jsonb_array_elements(p_lineas) x;
  if v_d <> v_h then raise exception 'El asiento no cuadra (Debe % / Haber %): %', v_d, v_h, p_glosa; end if;
  v_tipo := coalesce(p_tipo, case when v_net > 0 then 'CI' when v_net < 0 then 'CE' else 'CT' end);
  select coalesce(max(numero), 0) + 1 into v_num from comprobante where tipo = v_tipo and gestion = v_gest;
  insert into comprobante (tipo, gestion, numero, fecha, glosa, origen, clase) values (v_tipo, v_gest, v_num, p_fecha, p_glosa, p_origen, p_clase) returning id into v_id;
  insert into diario_linea (comprobante_id, cuenta, debe, haber)
    select v_id, x ->> 'cta', (x ->> 'debe')::numeric, (x ->> 'haber')::numeric from jsonb_array_elements(p_lineas) x;
  return v_id;
end $$;
create function comprobante_etiqueta(p_id bigint) returns text language sql stable as $$
  select tipo || '-' || gestion || '-' || lpad(numero::text, 5, '0') from comprobante where id = p_id $$;
revoke all on function crear_comprobante(date, text, text, jsonb, text, text) from public;

-- ---------- generación ----------
-- Crea los asientos que faltan. Devuelve {"creados": n, "omitidos": [{"origen": ..., "motivo": ...}]}.
-- Puede ejecutarla el propietario o una tarea programada (sin sesión de usuario).
create function generar_asientos() returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_iva numeric := coalesce((select (valor)::text::numeric from parametro where clave = 'iva'), 0.13);
  v_iue numeric := coalesce((select (valor)::text::numeric from parametro where clave = 'iue'), 0.05);
  v_it  numeric := coalesce((select (valor)::text::numeric from parametro where clave = 'it'), 0.03);
  v_ret boolean := coalesce((select valor #>> '{}' from parametro where clave = 'retencion'), 'Sí') = 'Sí';
  v_def text := case when coalesce((select valor #>> '{}' from parametro where clave = 'pago_defecto'), 'Efectivo') = 'Crédito' then 'Crédito' else 'Efectivo' end;
  r record; L jsonb; v_glosa text; v_id bigint; n int := 0; omit jsonb := '[]'::jsonb;
  amt numeric; df numeric; ne numeric; itx numeric; cost numeric; cash text; raw numeric; tot numeric; cf numeric; iue numeric; itr numeric; c numeric; v numeric; p numeric;
  cuenta_g text; cuenta_m text;
begin
  if auth.uid() is not null and rol_actual() is distinct from 'propietario' then raise exception 'Solo el propietario genera asientos.'; end if;
  perform pg_advisory_xact_lock(hashtext('evertoons_asientos'));

  -- 1) movimientos vigentes sin asiento
  for r in
    select m.*, pr.codigo, pr.letra, pr.color, pr.talla, cc.costo as costo_calc, vd.nombre as vend
    from movimiento m
    join producto pr on pr.id = m.producto_id
    left join vendedora vd on vd.id = m.vendedora_id
    left join calcular_costos() cc on cc.movimiento_id = m.id
    left join movimiento_asiento ma on ma.movimiento_id = m.id
    where m.estado = 'VIGENTE' and ma.movimiento_id is null
    order by m.id
  loop
    L := '[]'::jsonb;
    v_glosa := r.tipo || ' ' || r.codigo || case when r.letra <> '' then ' [' || r.letra || ']' else '' end || ' ' || r.color || ' T' || trim_scale(r.talla)::text;
    if r.tipo in ('VENTA', 'DEVOL_VENTA') then
      p := r.precio_unit;
      c := case when r.tipo = 'VENTA' then coalesce(r.costo_fijo, r.costo_calc) else r.costo_calc end;
      if p is null or p <= 0 then omit := omit || jsonb_build_array(jsonb_build_object('origen', r.numero, 'motivo', 'sin precio')); continue; end if;
      if c is null then omit := omit || jsonb_build_array(jsonb_build_object('origen', r.numero, 'motivo', 'sin costo')); continue; end if;
      amt := round(p * r.cantidad, 2);
      df := case when r.factura in ('Emitida', 'Pendiente') then round(amt * v_iva, 2) else 0 end;
      ne := round(amt - df, 2); itx := round(amt * v_it, 2); cost := round(c * r.cantidad, 2);
      cash := case when coalesce(r.medio_pago, '') = 'Efectivo' then cta('CAJA') else cta('BANCOS') end;
      v_glosa := v_glosa || ' – ' || coalesce(r.vend, '') || ' ' || coalesce(r.medio_pago, '');
      if r.tipo = 'VENTA' then
        L := asiento_dr(L, cash, amt); L := asiento_cr(L, cta('VENTAS'), ne); L := asiento_cr(L, cta('DF'), df);
        L := asiento_dr(L, cta('ITG'), itx); L := asiento_cr(L, cta('ITP'), itx); L := asiento_dr(L, cta('CMV'), cost); L := asiento_cr(L, cta('INV'), cost);
      else
        L := asiento_cr(L, cash, amt); L := asiento_dr(L, cta('DEVV'), ne); L := asiento_dr(L, cta('DF'), df);
        L := asiento_cr(L, cta('ITG'), itx); L := asiento_dr(L, cta('ITP'), itx); L := asiento_dr(L, cta('INV'), cost); L := asiento_cr(L, cta('CMV'), cost);
      end if;
    elsif r.tipo in ('APERTURA', 'INGRESO', 'AJUSTE_POS') then
      c := r.costo_calc;
      if c is null then omit := omit || jsonb_build_array(jsonb_build_object('origen', r.numero, 'motivo', 'sin costo')); continue; end if;
      raw := r.costo_unit; tot := case when raw is not null then round(r.cantidad * raw, 2) else round(r.cantidad * c, 2) end;
      if r.tipo = 'APERTURA' then
        L := asiento_dr(L, cta('INV'), r.cantidad * c); L := asiento_cr(L, cta('CAPITAL'), r.cantidad * c);
      elsif r.tipo = 'AJUSTE_POS' then
        L := asiento_dr(L, cta('INV'), r.cantidad * c); L := asiento_cr(L, cta('SOBR'), r.cantidad * c);
      elsif r.respaldo = 'Factura' then
        cf := round(tot * v_iva, 2);
        L := asiento_dr(L, cta('INV'), tot - cf); L := asiento_dr(L, cta('CF'), cf); L := asiento_cr(L, cta_pago(r.medio_pago, v_def), tot);
      elsif r.respaldo = 'Sin factura (retención)' then
        iue := case when v_ret then round(tot * v_iue, 2) else 0 end; itr := case when v_ret then round(tot * v_it, 2) else 0 end;
        L := asiento_dr(L, cta('INV'), tot); L := asiento_cr(L, cta('IUEP'), iue); L := asiento_cr(L, cta('ITP'), itr); L := asiento_cr(L, cta_pago(r.medio_pago, v_def), tot - iue - itr);
      elsif r.respaldo = 'Nota taller propio' then
        L := asiento_dr(L, cta('INV'), tot); L := asiento_cr(L, cta('CPP'), tot);
      else
        L := asiento_dr(L, cta('INV'), tot); L := asiento_cr(L, cta_pago(r.medio_pago, v_def), tot);
      end if;
    else   -- SALIDA, DEVOL_COMPRA, AJUSTE_NEG
      c := coalesce(r.costo_fijo, r.costo_calc);
      if c is null then omit := omit || jsonb_build_array(jsonb_build_object('origen', r.numero, 'motivo', 'sin costo')); continue; end if;
      v := round(c * r.cantidad, 2);
      if r.tipo = 'SALIDA' then L := asiento_dr(L, cta('OTRASUC'), v);
      elsif r.tipo = 'DEVOL_COMPRA' then L := asiento_dr(L, cta_pago(r.medio_pago, v_def), v);
      else L := asiento_dr(L, cta('FALT'), v); end if;
      L := asiento_cr(L, cta('INV'), v);
    end if;
    if jsonb_array_length(L) = 0 then continue; end if;
    v_id := crear_comprobante(r.fecha, v_glosa, r.numero, L);
    insert into movimiento_asiento (movimiento_id, comprobante_id) values (r.id, v_id); n := n + 1;
  end loop;

  -- 2) reversión de movimientos ya contabilizados que luego se anularon
  for r in select m.id, m.numero, m.fecha, ma.comprobante_id from movimiento m join movimiento_asiento ma on ma.movimiento_id = m.id
           where m.estado = 'ANULADO' and ma.reversion_id is null order by m.id
  loop
    select jsonb_agg(jsonb_build_object('cta', cuenta, 'debe', haber, 'haber', debe) order by id) into L from diario_linea where comprobante_id = r.comprobante_id;
    v_id := crear_comprobante(r.fecha, 'REVERSIÓN ' || r.numero || ' (anulado)', r.numero, L, 'Reversión');
    update movimiento_asiento set reversion_id = v_id where movimiento_id = r.id; n := n + 1;
  end loop;

  -- 3) egresos
  for r in select * from egreso where comprobante is null and estado = 'VIGENTE' order by id loop
    cuenta_g := case r.tipo when 'Alquiler' then cta('ALQ') when 'Sueldo vendedora' then cta('SUELDO') when 'Luz' then cta('LUZ') when 'Agua' then cta('AGUA')
                  when 'Teléfono e Internet' then cta('TEL') when 'Compra menor' then cta('MENORES') when 'Comisión bancaria' then cta('COMIS') when 'Otro gasto' then cta('OTROS') end;
    cuenta_m := case r.medio when 'Efectivo' then cta('CAJA') when 'Caja chica' then cta('CHICA') when 'Banco' then cta('BANCOS') end;
    if cuenta_g is null or cuenta_m is null or (r.tipo = 'Comisión bancaria' and r.medio <> 'Banco') then
      omit := omit || jsonb_build_array(jsonb_build_object('origen', 'egreso ' || r.id, 'motivo', 'tipo o medio no válido')); continue; end if;
    L := asiento_dr('[]'::jsonb, cuenta_g, r.monto); L := asiento_cr(L, cuenta_m, r.monto);
    v_id := crear_comprobante(r.fecha, r.tipo || case when coalesce(r.detalle, '') <> '' then ' – ' || btrim(r.detalle) else '' end || ' [' || coalesce(nullif(btrim(r.respaldo), ''), 'sin respaldo') || ']', 'EGRESO', L);
    update egreso set comprobante = comprobante_etiqueta(v_id), comprobante_id = v_id where id = r.id; n := n + 1;
  end loop;
  -- 3b) reversión de egresos ya contabilizados que luego se anularon
  for r in select id, fecha, comprobante_id, comprobante from egreso where estado = 'ANULADO' and comprobante_id is not null and reversion is null order by id loop
    select jsonb_agg(jsonb_build_object('cta', cuenta, 'debe', haber, 'haber', debe) order by id) into L from diario_linea where comprobante_id = r.comprobante_id;
    v_id := crear_comprobante(r.fecha, 'REVERSIÓN gasto ' || r.comprobante || ' (anulado)', 'EGRESO', L, 'Reversión');
    update egreso set reversion = comprobante_etiqueta(v_id) where id = r.id; n := n + 1;
  end loop;

  -- 4) retiros y aportes del propietario
  for r in select * from retiro where comprobante is null order by id loop
    cuenta_m := case r.medio when 'Efectivo' then cta('CAJA') when 'Banco' then cta('BANCOS') end;
    if r.tipo = 'Retiro' then L := asiento_dr('[]'::jsonb, cta('RETIROS'), r.monto); L := asiento_cr(L, cuenta_m, r.monto);
    else L := asiento_dr('[]'::jsonb, cuenta_m, r.monto); L := asiento_cr(L, cta('APORTES'), r.monto); end if;
    v_id := crear_comprobante(r.fecha, case when r.tipo = 'Retiro' then 'Retiro del propietario' else 'Aporte del propietario' end || case when coalesce(r.motivo, '') <> '' then ' – ' || btrim(r.motivo) else '' end,
                              upper(r.tipo), L);
    update retiro set comprobante = comprobante_etiqueta(v_id) where id = r.id; n := n + 1;
  end loop;

  -- 5) traslados entre caja, caja chica y banco
  for r in select * from traslado where comprobante is null order by id loop
    L := case r.tipo when 'Depósito de efectivo al banco' then asiento_dr('[]'::jsonb, cta('BANCOS'), r.monto)
                     when 'Retiro del banco a caja' then asiento_dr('[]'::jsonb, cta('CAJA'), r.monto)
                     else asiento_dr('[]'::jsonb, cta('CHICA'), r.monto) end;
    L := asiento_cr(L, case r.tipo when 'Depósito de efectivo al banco' then cta('CAJA') when 'Retiro del banco a caja' then cta('BANCOS') else cta('CAJA') end, r.monto);
    v_id := crear_comprobante(r.fecha, r.tipo || case when coalesce(r.detalle, '') <> '' then ' – ' || btrim(r.detalle) else '' end, 'TRASLADO', L);
    update traslado set comprobante = comprobante_etiqueta(v_id) where id = r.id; n := n + 1;
  end loop;

  -- 6) pagos a proveedores (el pago no puede ser "Crédito")
  for r in select * from pago_proveedor where comprobante is null order by id loop
    if r.medio = 'Crédito' then omit := omit || jsonb_build_array(jsonb_build_object('origen', 'pago ' || r.id, 'motivo', 'un pago no puede ser Crédito')); continue; end if;
    L := asiento_dr('[]'::jsonb, cta('PROV'), r.monto); L := asiento_cr(L, cta_pago(r.medio, 'Efectivo'), r.monto);
    v_id := crear_comprobante(r.fecha, 'Pago a proveedor ' || btrim(r.proveedor) || case when coalesce(r.doc, '') <> '' then ' doc ' || r.doc else '' end, 'PAGO', L, 'Pago');
    update pago_proveedor set comprobante = comprobante_etiqueta(v_id) where id = r.id; n := n + 1;
  end loop;

  return jsonb_build_object('creados', n, 'omitidos', omit);
end $$;
revoke all on function generar_asientos() from public;
grant execute on function generar_asientos() to authenticated;
