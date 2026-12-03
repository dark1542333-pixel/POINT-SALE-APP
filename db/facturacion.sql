-- =====================================================================
--  EVERTOONS – estructura para facturación (SIAT), SIN emitir todavía
--  Se aplica DESPUÉS de db/schema.sql. Fase 1: solo registra qué ventas están
--  pendientes de factura. Las tablas factura* quedan listas para cuando se conecte el SIAT
--  (p. ej. con go-siat como servicio aparte); las escrituras las hará ese servicio, no los usuarios.
-- =====================================================================

create table factura (
  id             bigint generated always as identity primary key,
  cliente_id     int references cliente (id),
  grupo_venta    text not null,                         -- enlaza con movimiento.grupo_venta
  modalidad      text check (modalidad in ('electronica', 'computarizada')),
  nro_factura    int,
  cuf            text unique,                           -- código único de factura (SIAT)
  cufd           text,                                  -- código único de facturación diaria
  cuis           text,                                  -- código de inicio de sistemas
  fecha_emision  timestamptz,
  total          numeric(14,2) not null check (total >= 0),
  estado         text not null default 'Pendiente' check (estado in ('Pendiente', 'Emitida', 'Observada', 'Anulada')),
  creado         timestamptz not null default now(),
  unique (grupo_venta)
);
create table factura_linea (
  id            bigint generated always as identity primary key,
  factura_id    bigint not null references factura (id),
  movimiento_id bigint not null references movimiento (id),
  descripcion   text   not null,
  cantidad      int    not null check (cantidad > 0),
  precio_unit   numeric(12,2) not null check (precio_unit > 0),
  descuento     numeric(12,2) not null default 0 check (descuento >= 0),
  subtotal      numeric(14,2) not null check (subtotal >= 0),
  unique (movimiento_id)
);
create table factura_evento (                           -- bitácora: envío, respuesta del SIAT, observación, anulación
  id         bigint generated always as identity primary key,
  factura_id bigint not null references factura (id),
  evento     text   not null,
  detalle    jsonb,
  creado     timestamptz not null default now()
);

alter table factura        enable row level security;
alter table factura_linea  enable row level security;
alter table factura_evento enable row level security;
create policy factura_ver  on factura        for select using (rol_actual() in ('propietario', 'encargado'));
create policy factlin_ver  on factura_linea  for select using (rol_actual() in ('propietario', 'encargado'));
create policy factevt_ver  on factura_evento for select using (rol_actual() in ('propietario', 'encargado'));
-- Sin políticas de escritura: solo el servicio de facturación (clave de servicio) puede escribir.

-- Ventas que piden factura y aún no tienen una emitida: la lista de trabajo del propietario.
create view v_facturas_pendientes with (security_invoker = true) as
select m.grupo_venta,
       min(m.fecha)                                   as fecha,
       m.cliente_id, max(m.nit_ci) as nit_ci, max(m.razon_social) as razon_social, max(m.contacto) as contacto,
       sum(m.precio_unit * m.cantidad)::numeric(14,2) as total,
       count(*)                                       as lineas
from movimiento m
where m.estado = 'VIGENTE' and m.factura = 'Pendiente' and m.tipo in ('VENTA', 'DEVOL_VENTA')
group by m.grupo_venta, m.cliente_id;
