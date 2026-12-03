#!/usr/bin/env python3
"""Migra el libro de Google Sheets/Excel v11 de Evertoons a SQL para el modelo PostgreSQL.

Uso:  python3 tools/migrar_libro.py LIBRO.xlsx carga.sql esperado.json
 - carga.sql   : INSERTs (marca, vendedora, producto, movimiento, egreso, retiro). Requiere db/schema.sql, db/costos.sql
                 y un perfil de migración (uuid fijo MIGRACION_UID, que debe existir también en auth.users).
 - esperado.json: lo que dice el propio libro (stock por producto, costo fijo por movimiento, valor del inventario)
                 para comparar luego con la base (tools/verificar_migracion.py).
El libro debe estar calculado (abierto y guardado por Excel/LibreOffice) para que existan los valores de las fórmulas.
"""
import sys, json, datetime as dt
import openpyxl

MIGRACION_UID = '00000000-0000-0000-0000-0000000000aa'
# Posiciones (base 0) en la hoja Movimientos del libro v11
M = dict(id=0, fecha=1, tipo=2, cod=3, letra=4, color=5, talla=6, cant=7, costo=8, resp=9, ndoc=10, prov=11, pu=12, medio=13, vend=14,
         fact=15, estado=16, obs=17, hora=32, grupo=33, nit=34, razon=35, contacto=36, costofijo=37, lista=46, dto=47)
P = dict(id=0, marca=1, cod=2, letra=3, desc=4, color=5, talla=6, origen=7, precio=8, fuente=9, stock=16, avg=20, valor=21)


def q(v):
    if v is None or v == '': return 'null'
    if isinstance(v, bool): return 'true' if v else 'false'
    if isinstance(v, (int, float)): return repr(round(v, 6)) if isinstance(v, float) else str(v)
    if isinstance(v, dt.datetime): return "'%s'" % v.date().isoformat()
    if isinstance(v, dt.date): return "'%s'" % v.isoformat()
    if isinstance(v, dt.time): return "'%s'" % v.strftime('%H:%M:%S')
    return "'" + str(v).replace("'", "''") + "'"

def qs(v):
    return "'" + str(v if v is not None else '').replace("'", "''") + "'"   # texto obligatorio: vacío es ''

def num(v):
    try: return float(v) if v not in (None, '') else None
    except (TypeError, ValueError): return None

def rows(ws, first=5):
    for r in ws.iter_rows(min_row=first, values_only=True):
        yield list(r) + [None] * 60

def main(xlsx, out_sql, out_json):
    wb = openpyxl.load_workbook(xlsx, data_only=True, read_only=True)
    aviso = []
    sql = ['-- Carga generada por tools/migrar_libro.py desde ' + xlsx, 'begin;']
    # --- parámetros (Config!C6..C11 y C33) ---
    cc = {}
    for i, r in enumerate(wb['Config'].iter_rows(min_row=5, max_row=33, values_only=True), start=5): cc[i] = r[2] if len(r) > 2 else None
    for clave, fila in (('iva', 6), ('iue', 7), ('it', 8), ('descuento_max', 11)):
        if num(cc.get(fila)) is not None: sql.append("update parametro set valor = '%s'::jsonb where clave = '%s';" % (repr(num(cc[fila])), clave))
    sql.append("insert into parametro (clave, valor) values ('retencion', %s::jsonb) on conflict (clave) do update set valor = excluded.valor;" % q('"%s"' % ('Sí' if str(cc.get(9)) == 'Sí' else 'No')))
    sql.append("update parametro set valor = %s::jsonb where clave = 'pago_defecto';" % q('"%s"' % ('Crédito' if str(cc.get(33)) == 'Crédito' else 'Efectivo')))
    # --- marcas y vendedoras (Config) ---
    cfg = list(wb['Config'].iter_rows(min_row=13, max_row=60, values_only=True))
    marcas = {}
    for r in cfg:
        r = list(r) + [None] * 30
        if r[17]: marcas[str(r[17]).strip()] = (str(r[18]).strip() == 'Sí')
    vendedoras = [str(r[9]).strip() for r in cfg if len(r) > 9 and r[9]]
    # --- productos ---
    prods, esp_stock, esp_avg, esp_valor = [], {}, {}, 0.0
    key2id = {}
    for r in rows(wb['Productos']):
        if not r[P['id']]: continue
        pid = int(str(r[P['id']])[1:])
        marcas.setdefault(str(r[P['marca']]).strip(), False)
        talla = float(r[P['talla']])
        key2id[(str(r[P['cod']]).strip(), str(r[P['letra']] or '').strip(), str(r[P['color']]).strip(), talla)] = pid
        prods.append((pid, r)); esp_stock[pid] = int(num(r[P['stock']]) or 0)
        esp_avg[pid] = num(r[P['avg']]); esp_valor += num(r[P['valor']]) or 0
    mlist = sorted(marcas)
    sql.append('insert into marca (nombre, codigo_propio) values ' + ','.join('(%s,%s)' % (q(m), q(marcas[m])) for m in mlist) + ';')
    # --- movimientos: primera pasada para saber vendedoras y medios usados ---
    movs = [r for r in rows(wb['Movimientos']) if r[M['id']] and str(r[M['id']]).startswith('M')]
    usados_v = {str(r[M['vend']]).strip() for r in movs if r[M['vend']]}
    for v in sorted(usados_v - set(vendedoras)): vendedoras.append(v)
    sin_vend = any(r[M['tipo']] in ('VENTA', 'DEVOL_VENTA') and not r[M['vend']] for r in movs)
    if sin_vend: vendedoras.append('Sin asignar'); aviso.append("Hay ventas sin vendedora en el libro: se asignan a 'Sin asignar'.")
    vendedoras = list(dict.fromkeys(vendedoras))
    sql.append('insert into vendedora (nombre) values ' + ','.join('(%s)' % q(v) for v in vendedoras) + ';')
    sql.append("insert into medio_pago (nombre, orden, activo) values ('Crédito', 9, false) on conflict do nothing;")
    sql.append("insert into perfil (id, nombre, rol, activo) values ('%s', 'Migración', 'propietario', false);" % MIGRACION_UID)
    # --- producto ---
    vals = []
    for pid, r in prods:
        vals.append('(%d,(select id from marca where nombre=%s),%s,%s,%s,%s,%s,%s,%s,%s)' % (
            pid, q(str(r[P['marca']]).strip()), q(str(r[P['cod']]).strip()), qs(str(r[P['letra']] or '').strip()), qs(r[P['desc']]),
            q(str(r[P['color']]).strip()), q(float(r[P['talla']])), q(r[P['origen']]), q(num(r[P['precio']]) or None), q(r[P['fuente']])))
    sql.append('insert into producto (id, marca_id, codigo, letra, descripcion, color, talla, origen, precio, precio_nota) values\n' + ',\n'.join(vals) + ';')
    sql.append("select setval('producto_id_seq', (select max(id) from producto));")
    # --- movimientos ---
    vals, esp_fijo, ids, pend, n_sin_medio = [], {}, [], [], 0
    for r in movs:
        mid = int(str(r[M['id']])[1:]); ids.append(mid)
        k = (str(r[M['cod']]).strip(), str(r[M['letra']] or '').strip(), str(r[M['color']]).strip(), float(r[M['talla']] or 0))
        pid = key2id.get(k)
        if pid is None:                      # producto sin identificar en el libro: no se pierde, queda en migracion_pendiente
            pend.append((str(r[M['id']]), {i: (str(v) if v is not None else None) for i, v in enumerate(r[:48]) if v is not None})); continue
        tipo = str(r[M['tipo']]); estado = str(r[M['estado']] or 'VIGENTE')
        cant = int(num(r[M['cant']]) or 0)
        if cant <= 0: aviso.append('Movimiento %s: cantidad %s (se omite)' % (r[M['id']], r[M['cant']])); continue
        costo = num(r[M['costo']]); costo = costo if costo and costo > 0 else None
        pu = num(r[M['pu']]); pu = pu if pu and pu > 0 else None
        vend = str(r[M['vend']]).strip() if r[M['vend']] else ('Sin asignar' if tipo in ('VENTA', 'DEVOL_VENTA') else None)
        medio = str(r[M['medio']]).strip() if r[M['medio']] else None
        if tipo in ('VENTA', 'DEVOL_VENTA') and (pu is None or medio is None): n_sin_medio += 1
        f = str(r[M['fact']] or '').strip(); fact = 'Emitida' if f == 'Sí' else ('Pendiente' if f == 'Pendiente' else 'No')
        lista = num(r[M['lista']]); dto = num(r[M['dto']]) or 0
        anul = estado == 'ANULADO'
        cf = num(r[M['costofijo']])
        if cf is not None and not anul: esp_fijo[mid] = cf
        vals.append('(%d,%s,%s,%s,%d,%d,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,true)' % (
            mid, q(r[M['fecha']]), q(r[M['hora']] if isinstance(r[M['hora']], (dt.time, dt.datetime)) else None), q(tipo), pid, cant, q(costo), q(r[M['resp']]), q(r[M['ndoc']]), q(r[M['prov']]),
            q(pu), q(lista), q(dto), q(medio if medio else None), ('(select id from vendedora where nombre=%s)' % q(vend)) if vend else 'null',
            q(fact), q(r[M['grupo']]), q(r[M['nit']]), q(r[M['razon']]), q(r[M['contacto']]), q(r[M['obs']]),
            "'ANULADO'" if anul else "'VIGENTE'", "'%s'" % MIGRACION_UID if anul else 'null', q('Anulado en el libro (migrado)') if anul else 'null', "'%s'" % MIGRACION_UID))
    if not all(a < b for a, b in zip(ids, ids[1:])): aviso.append('ATENCIÓN: los IDs de Movimientos no están en orden creciente; el costo promedio podría diferir.')
    cols = 'id, fecha, hora, tipo, producto_id, cantidad, costo_unit, respaldo, nro_documento, proveedor, precio_unit, precio_lista, descuento_par, medio_pago, vendedora_id, factura, grupo_venta, nit_ci, razon_social, contacto, obs, estado, anulado_por, motivo_anulacion, registrado_por, migrado'
    for i in range(0, len(vals), 500):
        sql.append('insert into movimiento (%s) overriding system value values\n' % cols + ',\n'.join(vals[i:i + 500]) + ';')
    sql.append("create table migracion_pendiente (numero text primary key, datos jsonb not null);  -- movimientos del libro con producto sin identificar")
    sql.append("alter table migracion_pendiente enable row level security;")
    sql.append("create policy pend_ver on migracion_pendiente for select using (rol_actual() = 'propietario');")
    if pend: sql.append('insert into migracion_pendiente (numero, datos) values ' + ','.join("(%s,%s::jsonb)" % (q(n), q(json.dumps(d, ensure_ascii=False))) for n, d in pend) + ';')
    sql.append("select setval(pg_get_serial_sequence('movimiento','id'), (select max(id) from movimiento));")
    # --- egresos y retiros ---
    ev = []
    for r in rows(wb['Egresos']):
        if not r[0] or not r[3]: continue
        ded = r[6] if r[6] in ('Sí', 'No', 'Parcial') else None
        ev.append('(%s,%s,%s,%s,%s,%s,%s,%s,\'%s\')' % (q(r[0]), q(r[1] or 'Otros'), q(r[2]), q(num(r[3])), q(r[4] or 'Efectivo'), q(r[5] or 'Ninguno'), q(ded), 'null', MIGRACION_UID))
    if ev: sql.append('insert into egreso (fecha, tipo, detalle, monto, medio, respaldo, deducible, comprobante, registrado_por) values\n' + ',\n'.join(ev) + ';')
    rv = []
    for r in rows(wb['Retiros']):
        if not r[0] or not r[2]: continue
        rv.append('(%s,%s,%s,%s,%s,%s,\'%s\')' % (q(r[0]), q(r[1]), q(num(r[2])), q('Banco' if str(r[3]) == 'Banco' else 'Efectivo'), q(r[4]), 'null', MIGRACION_UID))
    if rv: sql.append('insert into retiro (fecha, tipo, monto, medio, motivo, comprobante, registrado_por) values\n' + ',\n'.join(rv) + ';')
    # --- traslados (Banco) y pagos a proveedores (Pagos_Prov) ---
    tv = ["(%s,%s,%s,%s,'%s')" % (q(r[0]), q(r[1]), q(num(r[2])), q(r[3]), MIGRACION_UID) for r in rows(wb['Banco']) if r[0] and num(r[2])]
    if tv: sql.append('insert into traslado (fecha, tipo, monto, detalle, registrado_por) values\n' + ',\n'.join(tv) + ';')
    pv = ["(%s,%s,%s,%s,%s,%s,'%s')" % (q(r[0]), q(r[1]), q(num(r[2])), q(r[3] or 'Efectivo'), q(r[4]), q(r[5]), MIGRACION_UID) for r in rows(wb['Pagos_Prov']) if r[0] and num(r[2])]
    if pv: sql.append('insert into pago_proveedor (fecha, proveedor, monto, medio, doc, observacion, registrado_por) values\n' + ',\n'.join(pv) + ';')
    # --- asientos manuales que no se pueden derivar (saldo inicial de caja y bancos, fondo de caja chica) ---
    import re
    man = {}
    for r in rows(wb['Diario']):
        if r[0] and re.match(r'^C[IET]-\d{4}-\d+$', str(r[0])) and str(r[5]).startswith(('Saldo inicial de caja', 'Fondo inicial de caja')):
            man.setdefault(str(r[0]), []).append(r)
    for cid, ls in man.items():
        t, g, n_ = cid.split('-')
        sql.append("with c as (insert into comprobante (tipo, gestion, numero, fecha, glosa, origen, clase) values (%s,%s,%s,%s,%s,%s,'Manual') returning id) "
                   "insert into diario_linea (comprobante_id, cuenta, debe, haber) select c.id, x.cta, x.d, x.h from c, (values %s) as x(cta, d, h);" % (
                       q(t), g, int(n_), q(ls[0][1]), q(ls[0][5]), q(ls[0][2]),
                       ','.join('(%s,%s,%s)' % (q(l[3]), num(l[6]) or 0, num(l[7]) or 0) for l in ls)))
    # --- balance de comprobación del libro (hoja Contabilidad), para comparar ---
    balance = {}
    for r in wb['Contabilidad'].iter_rows(min_row=7, values_only=True):
        if r[0] and re.match(r'^\d(\.\d+)+$', str(r[0])): balance[str(r[0])] = [num(r[2]) or 0.0, num(r[3]) or 0.0]
    sql.append('commit;')
    if pend: aviso.append('%d movimientos con producto sin identificar quedan en migracion_pendiente (no afectan el stock, igual que en el libro).' % len(pend))
    if n_sin_medio: aviso.append('%d ventas históricas sin precio o medio de pago se migran marcadas migrado=true.' % n_sin_medio)
    open(out_sql, 'w', encoding='utf-8').write('\n'.join(sql) + '\n')
    json.dump(dict(stock=esp_stock, costo_fijo=esp_fijo, valor_inventario=round(esp_valor, 2), n_movimientos=len(vals), n_pendientes=len(pend), n_productos=len(prods),
                   n_egresos=len(ev), n_retiros=len(rv), balance=balance, avisos=aviso), open(out_json, 'w'), ensure_ascii=False, indent=1)
    print('Productos %d | Movimientos %d | Egresos %d | Retiros %d | Avisos %d' % (len(prods), len(vals), len(ev), len(rv), len(aviso)))
    for a in aviso[:15]: print(' -', a)

if __name__ == '__main__':
    main(*sys.argv[1:4])
