-- =====================================================================
--  EVERTOONS – análisis del propietario: reposición (qué comprar) y rebajas (qué rebajar)
--  Portado de analytics() del libro v11. Se aplica DESPUÉS de schema.sql y mercaderia.sql (usa costos_actuales()).
--  Solo lectura; solo el propietario.
-- =====================================================================
insert into parametro (clave, valor, descripcion) values
  ('semanas_objetivo', '6'::jsonb,    'Semanas de venta que se quiere tener en almacén al reponer'),
  ('ventana_demanda',  '90'::jsonb,   'Días de ventas que se miran para medir la demanda'),
  ('ventana_curva',    '365'::jsonb,  'Días de ventas para clasificar tallas A/B/C'),
  ('rebaja1_dias',     '90'::jsonb,   'Días sin movimiento para la primera rebaja'),   ('rebaja1_pct', '0.15'::jsonb, 'Primera rebaja'),
  ('rebaja2_dias',     '150'::jsonb,  'Días sin movimiento para la segunda rebaja'),   ('rebaja2_pct', '0.25'::jsonb, 'Segunda rebaja'),
  ('rebaja3_dias',     '210'::jsonb,  'Días sin movimiento para la tercera rebaja'),   ('rebaja3_pct', '0.35'::jsonb, 'Tercera rebaja'),
  ('margen_minimo',    '0.20'::jsonb, 'Margen mínimo sobre costo: ninguna rebaja baja el precio de ese piso')
on conflict (clave) do nothing;

create function parametro_num(p_clave text, p_def numeric) returns numeric language sql stable security definer set search_path = public as
$$ select coalesce((select (valor #>> '{}')::numeric from parametro where clave = p_clave), p_def) $$;

-- ---------- reposición ----------
-- Variantes con ventas en la ventana: velocidad semanal, cobertura en semanas y pares sugeridos para llegar a las semanas objetivo.
-- Prioridad A/B/C según la talla: A = tallas que suman el 70 % de las ventas, B hasta el 90 %, C el resto.
create function analisis_reposicion() returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_hoy date := (now() at time zone 'America/La_Paz')::date;
  v_win int := parametro_num('ventana_demanda', 90)::int; v_winc int := parametro_num('ventana_curva', 365)::int; v_sem numeric := parametro_num('semanas_objetivo', 6);
  v_filas jsonb; v_total int;
begin
  if rol_actual() is distinct from 'propietario' then raise exception 'Solo el propietario ve el análisis.'; end if;
  with venta as (
    select m.producto_id, p.talla, (v_hoy - m.fecha) as edad, case m.tipo when 'VENTA' then m.cantidad else -m.cantidad end as q
    from movimiento m join producto p on p.id = m.producto_id
    where m.estado = 'VIGENTE' and m.tipo in ('VENTA', 'DEVOL_VENTA') and m.fecha <= v_hoy
  ),
  tallas as (select talla, greatest(sum(q), 0) as v from venta where edad >= 0 and edad < v_winc group by talla),
  clase as (
    select talla, case when v <= 0 then 'C' when coalesce(sum(v) over (order by v desc, talla rows between unbounded preceding and 1 preceding), 0) / nullif(sum(v) over (), 0) < 0.70 then 'A'
                       when coalesce(sum(v) over (order by v desc, talla rows between unbounded preceding and 1 preceding), 0) / nullif(sum(v) over (), 0) < 0.90 then 'B' else 'C' end as prio
    from tallas
  ),
  dem as (select producto_id, sum(q) as w from venta where edad >= 0 and edad < v_win group by producto_id having sum(q) > 0),
  calc as (
    select p.id, mk.nombre as marca, p.descripcion, p.codigo, p.letra, p.color, p.talla, s.stock, d.w, d.w / (v_win / 7.0) as vel,
           coalesce(c.prio, 'C') as prio
    from dem d join producto p on p.id = d.producto_id join marca mk on mk.id = p.marca_id join v_stock s on s.producto_id = p.id left join clase c on c.talla = p.talla
  ),
  fin as (
    select *, greatest(0, ceil(vel * v_sem - stock))::int as sug0, case when stock > 0 then round(stock / vel, 1) else 0 end as cob_sem from calc
  ),
  sel as (
    select *, greatest(sug0, case when stock <= 0 then 1 else 0 end) as sug, case when stock <= 0 then 'AGOTADO' else 'BAJO' end as estado from fin where stock <= 0 or sug0 > 0
  )
  select count(*), coalesce(jsonb_agg(to_jsonb(x) - 'o1' - 'o2' - 'rn' - 'sug0' order by x.o1, x.o2, x.vel desc) filter (where x.rn <= 300), '[]'::jsonb)
    into v_total, v_filas
  from (select sel.*, row_number() over (order by case prio when 'A' then 0 when 'B' then 1 else 2 end, case when estado = 'AGOTADO' then 0 else 1 end, vel desc) as rn,
               case prio when 'A' then 0 when 'B' then 1 else 2 end as o1, case when estado = 'AGOTADO' then 0 else 1 end as o2 from sel) x;
  return jsonb_build_object('ventana', v_win, 'semanas_objetivo', v_sem, 'total', v_total, 'filas', v_filas);
end $$;
revoke all on function analisis_reposicion() from public;
grant execute on function analisis_reposicion() to authenticated;

-- ---------- rebajas ----------
-- Modelos (marca + código + letra) con stock y sin movimiento hace más de N días. El precio sugerido baja según el tramo, redondeado
-- (de 5 en 5 desde Bs 60, de 1 en 1 debajo) y nunca por debajo del piso: costo × (1 + margen mínimo) / (1 − IT).
create function analisis_rebajas() returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_hoy date := (now() at time zone 'America/La_Paz')::date;
  v_it numeric := parametro_num('it', 0.03); v_mmin numeric := parametro_num('margen_minimo', 0.20);
  d1 int := parametro_num('rebaja1_dias', 90); d2 int := parametro_num('rebaja2_dias', 150); d3 int := parametro_num('rebaja3_dias', 210);
  r1 numeric := parametro_num('rebaja1_pct', 0.15); r2 numeric := parametro_num('rebaja2_pct', 0.25); r3 numeric := parametro_num('rebaja3_pct', 0.35);
  v_out jsonb := '[]'::jsonb; g record; dias int; tasa numeric; costo numeric; piso numeric; precio numeric; paso numeric; raw numeric; nota text; sug numeric; rb numeric;
begin
  if rol_actual() is distinct from 'propietario' then raise exception 'Solo el propietario ve el análisis.'; end if;
  for g in
    with ref as (   -- última venta o entrada por variante
      select m.producto_id, max(m.fecha) as f from movimiento m
      where m.estado = 'VIGENTE' and m.fecha <= v_hoy and m.tipo in ('VENTA', 'APERTURA', 'INGRESO', 'DEVOL_VENTA', 'AJUSTE_POS') group by m.producto_id
    ), co as (select c.producto_id, c.costo from costos_actuales() c)
    select mk.nombre as marca, p.codigo, p.letra, max(p.descripcion) as descripcion, max(p.precio) as precio,
           sum(s.stock) as st, sum(s.stock * co.costo) as val, sum(s.stock) filter (where co.costo is not null) as st_costo, max(r.f) as ref
    from producto p join marca mk on mk.id = p.marca_id join v_stock s on s.producto_id = p.id left join ref r on r.producto_id = p.id left join co on co.producto_id = p.id
    where s.stock > 0 group by mk.nombre, p.codigo, p.letra
  loop
    if g.ref is null then continue; end if;
    dias := v_hoy - g.ref; if dias < d1 then continue; end if;
    tasa := case when dias >= d3 then r3 when dias >= d2 then r2 else r1 end;
    costo := case when coalesce(g.st_costo, 0) > 0 then g.val / g.st_costo end; piso := null; nota := ''; sug := null; rb := null; precio := g.precio;
    if costo is not null then piso := ceil(costo * (1 + v_mmin) / (1 - v_it)); end if;
    if precio is null or not precio > 0 then nota := 'Sin precio de lista';
    else
      paso := case when precio >= 60 then 5 else 1 end; raw := floor(precio * (1 - tasa) / paso + 0.5) * paso;
      if piso is not null and raw < piso then raw := piso; nota := 'Limitado por el piso de margen'; end if;
      if costo is null then nota := 'Falta costo: verifique el piso antes de aplicar'; end if;
      if raw >= precio then nota := 'Ya está en el piso: no hay rebaja'; sug := precio; rb := 0; else sug := raw; rb := round(1 - raw / precio, 4); end if;
    end if;
    v_out := v_out || jsonb_build_array(jsonb_build_object('marca', g.marca, 'codigo', g.codigo, 'letra', g.letra, 'descripcion', g.descripcion, 'stock', g.st, 'dias', dias,
             'precio', precio, 'costo', round(costo, 2), 'capital', case when g.st_costo > 0 then round(g.val, 2) end, 'rebaja', rb, 'sugerido', sug, 'piso', piso, 'nota', nota));
  end loop;
  return (select coalesce(jsonb_agg(x order by coalesce((x ->> 'capital')::numeric, 0) desc, (x ->> 'dias')::int desc), '[]'::jsonb) from jsonb_array_elements(v_out) x);
end $$;
revoke all on function analisis_rebajas() from public;
grant execute on function analisis_rebajas() to authenticated;
