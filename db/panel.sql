-- =====================================================================
--  EVERTOONS – panel del propietario (una sola consulta para el celular)
--  Se aplica DESPUÉS de schema.sql, costos.sql, facturacion.sql y asientos.sql.
--  Solo el propietario. Antes de calcular, pone al día los asientos (generar_asientos es incremental).
-- =====================================================================
create function panel_propietario(p_fecha date default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  hoy date := coalesce(p_fecha, (now() at time zone 'America/La_Paz')::date);
  mes_ini date; v_iva numeric := coalesce((select (valor)::text::numeric from parametro where clave = 'iva'), 0.13);
  r jsonb;
begin
  if rol_actual() is distinct from 'propietario' then raise exception 'Solo el propietario ve el panel.'; end if;
  perform generar_asientos();
  mes_ini := date_trunc('month', hoy)::date;
  with v as (                                   -- ventas y devoluciones vigentes con su costo y signo
    select m.fecha, m.cantidad, m.medio_pago, m.vendedora_id, pr.marca_id,
           case when m.tipo = 'VENTA' then 1 else -1 end                                         as sg,
           m.cantidad * coalesce(m.precio_unit, 0)                                               as monto,
           case when m.factura in ('Emitida', 'Pendiente') then m.cantidad * coalesce(m.precio_unit, 0) * (1 - v_iva) else m.cantidad * coalesce(m.precio_unit, 0) end as neto,
           coalesce(m.costo_fijo, cc.costo) * m.cantidad                                         as costo,
           case when m.tipo = 'VENTA' then m.descuento_par * m.cantidad else 0 end              as dto
    from movimiento m
    join producto pr on pr.id = m.producto_id
    left join calcular_costos() cc on cc.movimiento_id = m.id
    where m.estado = 'VIGENTE' and m.tipo in ('VENTA', 'DEVOL_VENTA') and m.fecha >= least(mes_ini, hoy - 13) and m.fecha <= hoy
  ), saldo as (
    select cuenta, coalesce(sum(debe - haber), 0) as s from diario_linea group by cuenta
  )
  select jsonb_build_object(
    'fecha', hoy,
    'dia', jsonb_build_object(
      'ventas', coalesce((select sum(sg * monto) from v where fecha = hoy), 0),
      'pares', coalesce((select sum(sg * cantidad) from v where fecha = hoy), 0),
      'descuento', coalesce((select sum(dto) from v where fecha = hoy), 0),
      'por_medio', coalesce((select jsonb_agg(jsonb_build_object('nombre', coalesce(medio_pago, 'Sin dato'), 'total', t) order by t desc)
                             from (select medio_pago, sum(sg * monto) as t from v where fecha = hoy group by 1) x), '[]'),
      'por_vendedora', coalesce((select jsonb_agg(jsonb_build_object('nombre', n, 'total', t) order by t desc)
                             from (select coalesce(vd.nombre, 'Sin asignar') as n, sum(sg * monto) as t from v left join vendedora vd on vd.id = v.vendedora_id where fecha = hoy group by 1) x), '[]')),
    'mes', jsonb_build_object(
      'ventas', coalesce((select sum(sg * monto) from v where fecha >= mes_ini), 0),
      'pares', coalesce((select sum(sg * cantidad) from v where fecha >= mes_ini), 0),
      'margen', round(coalesce((select sum(sg * (neto - coalesce(costo, 0))) from v where fecha >= mes_ini), 0), 2),
      'sin_costo', coalesce((select count(*) from v where fecha >= mes_ini and costo is null), 0),
      'por_marca', coalesce((select jsonb_agg(jsonb_build_object('nombre', n, 'total', t, 'pares', q) order by t desc)
                             from (select ma.nombre as n, sum(sg * monto) as t, sum(sg * cantidad) as q from v join marca ma on ma.id = v.marca_id where fecha >= mes_ini group by 1) x), '[]')),
    'serie', (select jsonb_agg(jsonb_build_object('fecha', d, 'total', coalesce((select sum(sg * monto) from v where fecha = d), 0)) order by d)
              from generate_series(hoy - 13, hoy, interval '1 day') g(d2), lateral (select d2::date as d) q),
    'caja', jsonb_build_object(
      'efectivo', coalesce((select s from saldo where cuenta = cta('CAJA')), 0),
      'chica', coalesce((select s from saldo where cuenta = cta('CHICA')), 0),
      'banco', coalesce((select s from saldo where cuenta = cta('BANCOS')), 0)),
    'inventario', jsonb_build_object('pares', (select coalesce(sum(stock), 0) from v_stock), 'valor', coalesce((select s from saldo where cuenta = cta('INV')), 0)),
    'facturas', (select jsonb_build_object('n', count(*), 'total', coalesce(sum(total), 0)) from v_facturas_pendientes),
    'gastos_mes', coalesce((select sum(monto) from egreso where estado = 'VIGENTE' and fecha >= mes_ini and fecha <= hoy), 0),
    'retiros_mes', jsonb_build_object(
      'retiros', coalesce((select sum(monto) from retiro where tipo = 'Retiro' and fecha >= mes_ini and fecha <= hoy), 0),
      'aportes', coalesce((select sum(monto) from retiro where tipo = 'Aporte' and fecha >= mes_ini and fecha <= hoy), 0)),
    'ultimos_retiros', coalesce((select jsonb_agg(to_jsonb(x)) from (select fecha, tipo, monto, medio, motivo from retiro order by fecha desc, id desc limit 5) x), '[]')
  ) into r;
  return r;
end $$;
revoke all on function panel_propietario(date) from public;
grant execute on function panel_propietario(date) to authenticated;
