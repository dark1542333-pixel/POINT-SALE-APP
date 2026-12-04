-- =====================================================================
--  EVERTOONS – modelo de datos v1 (PostgreSQL 15+ / Supabase)
--  Fase 1: datos, permisos por rol y venta atómica.
--  Sigue las reglas del libro v11 (Google Sheets) y añade lo que Sheets
--  no podía hacer cumplir: movimientos que no se borran ni se editan,
--  asientos que siempre cuadran y permisos aplicados en el servidor.
--  Requiere el esquema "auth" de Supabase (auth.users, auth.uid()).
-- =====================================================================

create type rol_usuario    as enum ('propietario', 'encargado', 'vendedora');
create type tipo_mov       as enum ('APERTURA', 'INGRESO', 'VENTA', 'SALIDA', 'DEVOL_VENTA', 'DEVOL_COMPRA', 'AJUSTE_POS', 'AJUSTE_NEG');
create type estado_mov     as enum ('VIGENTE', 'ANULADO');
create type estado_factura as enum ('No', 'Pendiente', 'Emitida');

-- ---------- usuarios y configuración ----------
create table perfil (
  id      uuid primary key references auth.users (id) on delete cascade,
  nombre  text not null unique,
  rol     rol_usuario not null,
  activo  boolean not null default true
);

create table parametro (          -- Config!C5:C33 del libro
  clave        text primary key,
  valor        jsonb not null,
  descripcion  text
);
insert into parametro (clave, valor, descripcion) values
  ('iva',           '0.13'::jsonb, 'IVA (crédito fiscal sobre compras con factura)'),
  ('it',            '0.03'::jsonb, 'Impuesto a las transacciones'),
  ('iue',           '0.05'::jsonb, 'IUE'),
  ('descuento_max', '0.10'::jsonb, 'Descuento máximo del encargado y de la vendedora sobre el precio de lista'),
  ('pago_defecto',  '"Efectivo"'::jsonb, 'Forma de pago por defecto en ingresos de mercadería');

create table marca (
  id            serial primary key,
  nombre        text not null unique check (length(btrim(nombre)) between 2 and 40 and nombre !~ '[|;=]'),
  codigo_propio boolean not null default false     -- ¿código generado por el sistema?
);
create table vendedora (
  id      serial primary key,
  nombre  text not null unique,
  activa  boolean not null default true
);
create table medio_pago (
  nombre text primary key,
  orden  int  not null default 0,
  activo boolean not null default true
);
insert into medio_pago (nombre, orden) values ('Efectivo', 1), ('QR', 2), ('Tarjeta', 3), ('Transferencia', 4);

-- Clientes que piden factura: se completan solos la próxima vez (NIT/CI único).
create table cliente (
  id           serial primary key,
  nit_ci       text not null unique check (length(btrim(nit_ci)) >= 4),
  razon_social text not null check (length(btrim(razon_social)) >= 2),
  contacto     text,
  creado       timestamptz not null default now(),
  actualizado  timestamptz not null default now()
);

-- ---------- catálogo ----------
create table producto (            -- una fila por variante: código + letra + color + talla
  id          serial primary key,
  marca_id    int not null references marca (id),
  codigo      text not null check (btrim(codigo) <> ''),
  letra       text not null default '',
  descripcion text not null default '',
  color       text not null,
  talla       numeric(4,1) not null check (talla > 0),
  origen      text,
  precio      numeric(12,2) check (precio is null or precio > 0),
  precio_nota text,
  creado      timestamptz not null default now(),
  unique (codigo, letra, color, talla)
);
create index producto_codigo_idx on producto (lower(codigo));

-- ---------- registro único de movimientos (kardex) ----------
create table movimiento (
  id              bigint generated always as identity primary key,
  numero          text generated always as ('M' || lpad(id::text, 5, '0')) stored unique,
  fecha           date not null,
  hora            time,
  tipo            tipo_mov not null,
  producto_id     int not null references producto (id),
  cantidad        int not null check (cantidad > 0),
  costo_unit      numeric(14,4) check (costo_unit is null or costo_unit > 0),
  respaldo        text,
  nro_documento   text,
  proveedor       text,
  precio_unit     numeric(12,2) check (precio_unit is null or precio_unit > 0),
  precio_lista    numeric(12,2),
  descuento_par   numeric(12,2) not null default 0 check (descuento_par >= 0),
  medio_pago      text references medio_pago (nombre),
  vendedora_id    int references vendedora (id),
  factura         estado_factura not null default 'No',
  nro_factura     text,
  estado          estado_mov not null default 'VIGENTE',
  obs             text,
  grupo_venta     text,
  nit_ci          text,
  razon_social    text,
  contacto        text,
  cliente_id      int references cliente (id),
  migrado         boolean not null default false,   -- fila histórica traída del libro (puede faltarle medio de pago o vendedora)
  costo_fijo      numeric(14,4),     -- costo de la salida, fijado por el cierre nocturno
  registrado_por  uuid not null references perfil (id),
  creado          timestamptz not null default now(),
  anulado_por     uuid references perfil (id),
  anulado_en      timestamptz,
  motivo_anulacion text,
  check (migrado or tipo not in ('VENTA', 'DEVOL_VENTA') or (precio_unit is not null and medio_pago is not null and vendedora_id is not null)),
  check (estado = 'VIGENTE' or (anulado_por is not null and motivo_anulacion is not null))
);
create index movimiento_producto_idx on movimiento (producto_id) where estado = 'VIGENTE';
create index movimiento_fecha_idx    on movimiento (fecha);
create index movimiento_grupo_idx    on movimiento (grupo_venta);

-- Un movimiento no se borra; solo se anula (con quién y por qué), y el cierre fija el costo una vez.
create function movimiento_inmutable() returns trigger language plpgsql as $$
begin
  if tg_op = 'DELETE' then
    raise exception 'Los movimientos no se borran: se anulan.';
  end if;
  -- 'numero' es una columna generada: en un BEFORE UPDATE aún no está calculada en NEW, por eso se excluye.
  if (to_jsonb(new) - array['numero','estado','anulado_por','anulado_en','motivo_anulacion','costo_fijo','factura','nro_factura','obs'])
     is distinct from
     (to_jsonb(old) - array['numero','estado','anulado_por','anulado_en','motivo_anulacion','costo_fijo','factura','nro_factura','obs']) then
    raise exception 'Un movimiento no se edita: anúlelo y registre otro.';
  end if;
  if old.estado = 'ANULADO' and new.estado <> 'ANULADO' then
    raise exception 'Un movimiento anulado no se reactiva.';
  end if;
  if old.costo_fijo is not null and new.costo_fijo is distinct from old.costo_fijo then
    raise exception 'El costo fijado de una salida no cambia.';
  end if;
  return new;
end $$;
create trigger movimiento_inmutable before update or delete on movimiento
  for each row execute function movimiento_inmutable();

-- Stock vigente por variante (APERTURA, INGRESO, DEVOL_VENTA y AJUSTE_POS suman; el resto resta)
create view v_stock as
select p.id as producto_id,
       coalesce(sum(case when m.tipo in ('APERTURA','INGRESO','DEVOL_VENTA','AJUSTE_POS') then m.cantidad
                         when m.tipo in ('VENTA','SALIDA','DEVOL_COMPRA','AJUSTE_NEG')    then -m.cantidad end), 0)::int as stock
from producto p
left join movimiento m on m.producto_id = p.id and m.estado = 'VIGENTE'
group by p.id;

-- Catálogo para la pantalla de ventas: una fila por variante, con marca, precio de lista y stock.
create view v_catalogo with (security_invoker = true) as
select p.id, m.nombre as marca, p.codigo, p.letra, p.descripcion, p.color, p.talla, p.precio, s.stock
from producto p join marca m on m.id = p.marca_id join v_stock s on s.producto_id = p.id;

-- ---------- gastos y retiros ----------
create table egreso (
  id             bigint generated always as identity primary key,
  fecha          date not null,
  tipo           text not null,
  detalle        text,
  monto          numeric(14,2) not null check (monto > 0),
  medio          text not null,                -- Efectivo = caja de ventas
  respaldo       text not null,
  deducible      text check (deducible in ('Sí', 'No', 'Parcial')),   -- lo marca el propietario
  comprobante    text,
  comprobante_id bigint,                         -- asiento generado (para poder revertirlo si se anula)
  registrado_por uuid not null references perfil (id),
  creado         timestamptz not null default now(),
  estado         text not null default 'VIGENTE' check (estado in ('VIGENTE', 'ANULADO')),
  anulado_por    uuid references perfil (id),
  anulado_en     timestamptz,
  motivo_anulacion text,
  reversion      text,                           -- etiqueta del comprobante que revirtió el asiento
  check (estado = 'VIGENTE' or (anulado_por is not null and motivo_anulacion is not null))
);
create function egreso_solo_deducible() returns trigger language plpgsql as $$
begin
  if (to_jsonb(new) - 'deducible' - 'comprobante' - 'comprobante_id' - 'reversion' - 'estado' - 'anulado_por' - 'anulado_en' - 'motivo_anulacion')
     is distinct from (to_jsonb(old) - 'deducible' - 'comprobante' - 'comprobante_id' - 'reversion' - 'estado' - 'anulado_por' - 'anulado_en' - 'motivo_anulacion') then
    raise exception 'Un egreso solo admite cambiar el deducible o anularse.';
  end if;
  if old.estado = 'ANULADO' and new.estado <> 'ANULADO' then raise exception 'Un gasto anulado no se reactiva.';
  end if;
  return new;
end $$;
create trigger egreso_solo_deducible before update on egreso for each row execute function egreso_solo_deducible();

create table retiro (                 -- retiros y aportes del propietario
  id             bigint generated always as identity primary key,
  fecha          date not null,
  tipo           text not null check (tipo in ('Retiro', 'Aporte')),
  monto          numeric(14,2) not null check (monto > 0),
  medio          text not null check (medio in ('Efectivo', 'Banco')),
  motivo         text,
  comprobante    text,
  registrado_por uuid not null references perfil (id),
  creado         timestamptz not null default now()
);

-- ---------- contabilidad (PUCT) ----------
create table plan_cuenta (
  codigo text primary key,
  nombre text not null,
  nivel  int  not null,
  activa boolean not null default true
);
create table comprobante (
  id      bigint generated always as identity primary key,
  tipo    text not null check (tipo in ('CI', 'CE', 'CT')),
  gestion int  not null,
  numero  int  not null,
  fecha   date not null,
  glosa   text not null,
  origen  text,                         -- número de movimiento, EGRESO, PAGO, CIERRE…
  unique (tipo, gestion, numero)
);
create table diario_linea (
  id             bigint generated always as identity primary key,
  comprobante_id bigint not null references comprobante (id),
  cuenta         text   not null references plan_cuenta (codigo),
  debe           numeric(14,2) not null default 0 check (debe >= 0),
  haber          numeric(14,2) not null default 0 check (haber >= 0),
  check ((debe = 0) <> (haber = 0))
);
-- Cada comprobante debe cuadrar (Debe = Haber) al cerrar la transacción.
create function comprobante_cuadra() returns trigger language plpgsql as $$
declare d numeric; h numeric; cid bigint := coalesce(new.comprobante_id, old.comprobante_id);
begin
  select coalesce(sum(debe), 0), coalesce(sum(haber), 0) into d, h from diario_linea where comprobante_id = cid;
  if d <> h then raise exception 'El comprobante % no cuadra (Debe % / Haber %).', cid, d, h; end if;
  return null;
end $$;
create constraint trigger comprobante_cuadra after insert or update or delete on diario_linea
  deferrable initially deferred for each row execute function comprobante_cuadra();

-- ---------- permisos por rol (aplicados en la base de datos) ----------
create function rol_actual() returns rol_usuario language sql stable security definer set search_path = public as
$$ select rol from perfil where id = auth.uid() and activo $$;

alter table perfil        enable row level security;
alter table parametro     enable row level security;
alter table marca         enable row level security;
alter table vendedora     enable row level security;
alter table medio_pago    enable row level security;
alter table producto      enable row level security;
alter table movimiento    enable row level security;
alter table cliente       enable row level security;
alter table egreso        enable row level security;
alter table retiro        enable row level security;
alter table plan_cuenta   enable row level security;
alter table comprobante   enable row level security;
alter table diario_linea  enable row level security;

create policy perfil_ver on perfil for select using (rol_actual() is not null);
create policy parametro_ver on parametro for select using (rol_actual() is not null);
create policy parametro_editar on parametro for update using (rol_actual() = 'propietario');
create policy marca_ver on marca for select using (rol_actual() is not null);
create policy marca_crear on marca for insert with check (rol_actual() in ('propietario', 'encargado'));
create policy vendedora_ver on vendedora for select using (rol_actual() is not null);
create policy vendedora_admin on vendedora for all using (rol_actual() = 'propietario') with check (rol_actual() = 'propietario');
create policy medio_ver on medio_pago for select using (rol_actual() is not null);
create policy cliente_ver on cliente for select using (rol_actual() is not null);   -- altas y cambios solo por registrar_venta
create policy producto_ver on producto for select using (rol_actual() is not null);
create policy producto_crear on producto for insert with check (rol_actual() in ('propietario', 'encargado'));
create policy producto_precio on producto for update using (rol_actual() = 'propietario') with check (rol_actual() = 'propietario');

-- Movimientos: el propietario y el encargado ven todo; la vendedora, lo suyo.
create policy mov_ver on movimiento for select using (
  rol_actual() in ('propietario', 'encargado') or (rol_actual() = 'vendedora' and registrado_por = auth.uid()));
-- Solo se insertan ingresos directamente (propietario o encargado). Ventas y anulaciones, por las funciones de abajo.
create policy mov_ingreso on movimiento for insert with check (
  tipo = 'INGRESO' and rol_actual() in ('propietario', 'encargado') and registrado_por = auth.uid());
create policy mov_ajuste on movimiento for insert with check (
  tipo in ('APERTURA', 'AJUSTE_POS', 'AJUSTE_NEG') and rol_actual() = 'propietario' and registrado_por = auth.uid());
create policy mov_facturar on movimiento for update using (rol_actual() = 'propietario');

-- Egresos: los registra el encargado; el propietario los ve y marca el deducible.
create policy egreso_ver on egreso for select using (rol_actual() in ('propietario', 'encargado'));
create policy egreso_crear on egreso for insert with check (rol_actual() = 'encargado' and registrado_por = auth.uid());
create policy egreso_deducible on egreso for update using (rol_actual() = 'propietario');

-- Retiros y aportes: solo el propietario (pendiente de decidir si los anota en la app o en una hoja).
create policy retiro_prop on retiro for all using (rol_actual() = 'propietario') with check (rol_actual() = 'propietario' and registrado_por = auth.uid());

create policy plan_ver on plan_cuenta for select using (rol_actual() = 'propietario');
create policy comp_ver on comprobante for select using (rol_actual() = 'propietario');
create policy diario_ver on diario_linea for select using (rol_actual() = 'propietario');

-- ---------- venta atómica ----------
-- p_lineas: [{"producto_id": 12, "tipo": "VENTA"|"DEVOL_VENTA", "precio": 270}, ...]
-- p_factura: {"pide": true, "doc": "...", "razon": "...", "contacto": "..."}
create function registrar_venta(p_vendedora_id int, p_medio text, p_factura jsonb, p_lineas jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_rol rol_usuario := rol_actual();
  v_max numeric := coalesce((select (valor)::text::numeric from parametro where clave = 'descuento_max'), 0);
  v_pide boolean := coalesce((p_factura ->> 'pide')::boolean, false);
  v_grupo text; v_ln jsonb; v_p producto%rowtype; v_precio numeric; v_tipo tipo_mov;
  v_disp int; v_usado int; v_total numeric := 0; v_dto numeric := 0; v_dpar numeric; v_nums text[] := '{}'; v_num text;
  v_usados jsonb := '{}'::jsonb; v_cambio boolean := false; v_cli int;
begin
  if v_rol is null or v_rol = 'propietario' then
    raise exception 'El propietario no registra ventas: las registra el encargado.';
  end if;
  if not exists (select 1 from vendedora where id = p_vendedora_id and activa) then
    raise exception 'Elija la vendedora que realizó la venta.';
  end if;
  if not exists (select 1 from medio_pago where nombre = p_medio and activo) then
    raise exception 'Elija el método de pago.';
  end if;
  if v_pide and (length(btrim(coalesce(p_factura ->> 'doc', ''))) < 4 or length(btrim(coalesce(p_factura ->> 'razon', ''))) < 2) then
    raise exception 'Para la factura anote NIT/CI y razón social.';
  end if;
  if jsonb_typeof(p_lineas) <> 'array' or jsonb_array_length(p_lineas) = 0 then raise exception 'No hay productos en la venta.'; end if;
  if jsonb_array_length(p_lineas) > 10 then raise exception 'Máximo 10 líneas por venta.'; end if;

  perform pg_advisory_xact_lock(hashtext('evertoons_ventas'));      -- una venta a la vez: el stock no se vende dos veces
  v_grupo := 'G' || to_char(now() at time zone 'America/La_Paz', 'YYYYMMDDHH24MISSMS');

  if v_pide then                                  -- crea o actualiza el cliente (el NIT/CI es único)
    insert into cliente (nit_ci, razon_social, contacto)
    values (btrim(p_factura ->> 'doc'), btrim(p_factura ->> 'razon'), nullif(btrim(coalesce(p_factura ->> 'contacto', '')), ''))
    on conflict (nit_ci) do update
      set razon_social = excluded.razon_social, contacto = coalesce(excluded.contacto, cliente.contacto), actualizado = now()
    returning id into v_cli;
  end if;

  for v_ln in select * from jsonb_array_elements(p_lineas) loop
    select * into v_p from producto where id = (v_ln ->> 'producto_id')::int;
    if not found then raise exception 'Producto no encontrado: %', v_ln ->> 'producto_id'; end if;
    v_precio := (v_ln ->> 'precio')::numeric;
    v_tipo := case when v_ln ->> 'tipo' = 'DEVOL_VENTA' then 'DEVOL_VENTA' else 'VENTA' end;
    if v_precio is null or v_precio <= 0 then raise exception 'Falta el precio de % %', v_p.codigo, v_p.color; end if;
    v_dpar := 0;
    if v_tipo = 'VENTA' then
      if v_p.precio is not null and v_precio < v_p.precio then v_dpar := round(v_p.precio - v_precio, 2); end if;
      if v_rol <> 'propietario' and v_p.precio is not null and v_precio < v_p.precio * (1 - v_max) - 0.005 then
        raise exception 'Descuento mayor al permitido (% %%) en % T%. Precio de lista Bs %', round(v_max * 100), v_p.codigo, v_p.talla, v_p.precio;
      end if;
      v_usado := coalesce((v_usados ->> v_p.id::text)::int, 0) + 1;
      v_usados := v_usados || jsonb_build_object(v_p.id::text, v_usado);
      select stock into v_disp from v_stock where producto_id = v_p.id;
      if v_usado > coalesce(v_disp, 0) then
        raise exception 'Sin stock: % % T% (disponible %)', v_p.codigo, v_p.color, v_p.talla, greatest(coalesce(v_disp, 0), 0);
      end if;
      v_total := v_total + v_precio; v_dto := v_dto + v_dpar;
    else
      v_cambio := true; v_total := v_total - v_precio;
    end if;
    insert into movimiento (fecha, hora, tipo, producto_id, cantidad, precio_unit, precio_lista, descuento_par, medio_pago, vendedora_id,
                            factura, grupo_venta, nit_ci, razon_social, contacto, cliente_id, obs, registrado_por)
    values ((now() at time zone 'America/La_Paz')::date, (now() at time zone 'America/La_Paz')::time(0), v_tipo, v_p.id, 1, v_precio, v_p.precio,
            case when v_tipo = 'VENTA' then v_dpar else 0 end, p_medio, p_vendedora_id,
            (case when v_pide then 'Pendiente' else 'No' end)::estado_factura, v_grupo,
            case when v_pide then btrim(p_factura ->> 'doc') end, case when v_pide then btrim(p_factura ->> 'razon') end,
            case when v_pide then btrim(coalesce(p_factura ->> 'contacto', '')) end, v_cli,
            nullif(concat_ws(' | ', case when v_tipo = 'DEVOL_VENTA' then 'Cambio de producto' end,
                             case when v_p.precio is not null and v_precio <> v_p.precio then 'Precio modificado (lista ' || v_p.precio || ')' end), ''),
            auth.uid())
    returning numero into v_num;
    v_nums := v_nums || v_num;
  end loop;
  return jsonb_build_object('numeros', to_jsonb(v_nums), 'total', v_total, 'descuento', v_dto, 'grupo', v_grupo);
end $$;

-- ---------- anulación ----------
-- El encargado anula el mismo día; el propietario no anula desde la app (lo pide al encargado).
create function anular_movimiento(p_numero text, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare v_rol rol_usuario := rol_actual(); m movimiento%rowtype;
begin
  if v_rol is distinct from 'encargado' and v_rol is distinct from 'vendedora' then
    raise exception 'Solo el encargado anula movimientos.';
  end if;
  if length(btrim(coalesce(p_motivo, ''))) < 3 then raise exception 'Escriba el motivo de la anulación.'; end if;
  select * into m from movimiento where numero = p_numero for update;
  if not found then raise exception 'No se encontró el movimiento.'; end if;
  if m.estado = 'ANULADO' then raise exception 'Ya estaba anulado.'; end if;
  if v_rol = 'vendedora' and m.registrado_por <> auth.uid() then raise exception 'Solo puede anular sus propias ventas.'; end if;
  if m.fecha <> (now() at time zone 'America/La_Paz')::date then raise exception 'Solo se anula el mismo día. Avise al propietario.'; end if;
  update movimiento set estado = 'ANULADO', anulado_por = auth.uid(), anulado_en = now(), motivo_anulacion = btrim(p_motivo) where id = m.id;
end $$;

revoke all on function registrar_venta(int, text, jsonb, jsonb) from public;
revoke all on function anular_movimiento(text, text) from public;
grant execute on function registrar_venta(int, text, jsonb, jsonb) to authenticated;
grant execute on function anular_movimiento(text, text) to authenticated;
