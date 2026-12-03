#!/usr/bin/env python3
"""Compara lo que dice el libro (esperado.json) con lo que calcula la base. Uso: verificar_migracion.py esperado.json stock.csv costos.csv
 stock.csv : producto_id,stock        costos.csv : id,costo_fijo   (después de ejecutar fijar_costos_salida())
 balance.csv: cuenta,debe,haber (después de generar_asientos()); se compara con la hoja Contabilidad del libro"""
import sys, json, csv
e = json.load(open(sys.argv[1]))
stock = {int(r[0]): int(r[1]) for r in csv.reader(open(sys.argv[2])) if r and r[0].isdigit()}
costo = {int(r[0]): float(r[1]) for r in csv.reader(open(sys.argv[3])) if r and r[0].isdigit() and r[1] not in ('',)}
ok = True
dif = [(int(p), s, stock.get(int(p))) for p, s in e['stock'].items() if stock.get(int(p)) != s]
print('Stock: %d productos, %d diferencias' % (len(e['stock']), len(dif))); ok &= not dif
for d in dif[:10]: print('  producto', d[0], 'libro', d[1], 'base', d[2])
dc = []; faltan = []
for m, c in e['costo_fijo'].items():
    m = int(m)
    if m not in costo: faltan.append(m)
    elif abs(costo[m] - c) > 0.0002: dc.append((m, c, costo[m]))
print('Costos de salida: %d en el libro, %d sin costo en la base, %d diferentes' % (len(e['costo_fijo']), len(faltan), len(dc))); ok &= not dc and not faltan
for d in dc[:10]: print('  M%05d libro %s base %s' % d)
extra = [m for m in costo if str(m) not in e['costo_fijo']]
print('Costos que la base fijó y el libro no tiene: %d' % len(extra))
if len(sys.argv) > 4:
    bal = {r[0]: (float(r[1]), float(r[2])) for r in csv.reader(open(sys.argv[4])) if r}
    db_ = []
    for cta, (d, h) in e['balance'].items():
        bd, bh = bal.get(cta, (0.0, 0.0))
        if abs(bd - d) > 0.015 or abs(bh - h) > 0.015: db_.append((cta, d, h, bd, bh))
    extra_c = [c for c in bal if c not in e['balance'] and (bal[c][0] or bal[c][1])]
    print('Balance de comprobación: %d cuentas en el libro, %d diferentes, %d cuentas extra en la base' % (len(e['balance']), len(db_), len(extra_c))); ok &= not db_ and not extra_c
    for d in db_[:12]: print('  %s libro D%.2f H%.2f | base D%.2f H%.2f' % d)
    tot = lambda x: (sum(v[0] for v in x.values()), sum(v[1] for v in x.values()))
    print('  Totales libro Debe/Haber: %.2f / %.2f | base: %.2f / %.2f' % (tot(e['balance']) + tot(bal)))
print('RESULTADO:', 'COINCIDE' if ok else 'HAY DIFERENCIAS')
sys.exit(0 if ok else 1)
