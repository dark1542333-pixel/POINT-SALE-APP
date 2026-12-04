// Acceso a datos. Dos implementaciones con la misma forma: Supabase (real) y demostración (en memoria).
const hoyBO = () => new Intl.DateTimeFormat('en-CA', { timeZone: 'America/La_Paz' }).format(new Date());   // AAAA-MM-DD
const norm = s => String(s ?? '').normalize('NFD').replace(/[̀-ͯ]/g, '').toLowerCase().trim();
const horaBO = () => new Intl.DateTimeFormat('es-BO', { timeZone: 'America/La_Paz', hour: '2-digit', minute: '2-digit', second: '2-digit', hour12: false }).format(new Date());

export async function crearApi(cfg) { return cfg.demo ? crearDemo() : crearSupabase(cfg); }

/* ------------------------- Supabase (real) ------------------------- */
async function crearSupabase(cfg) {
  if (!cfg.SUPABASE_URL || !cfg.SUPABASE_ANON_KEY) throw new Error('Falta configurar app/config.js (SUPABASE_URL y SUPABASE_ANON_KEY).');
  const { createClient } = await import('https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2.39.3/+esm');
  const sb = createClient(cfg.SUPABASE_URL, cfg.SUPABASE_ANON_KEY);
  const ok = ({ data, error }) => { if (error) throw new Error(error.message); return data; };
  return {
    demo: false, hoy: hoyBO,
    async sesion() { const { data } = await sb.auth.getSession(); return !!data.session; },
    async login(email, clave) { ok(await sb.auth.signInWithPassword({ email, password: clave })); },
    async logout() { await sb.auth.signOut(); },
    async perfil() {
      const { data: u } = await sb.auth.getUser();
      return ok(await sb.from('perfil').select('nombre, rol').eq('id', u.user.id).single());
    },
    async catalogo() {                                   // la base entrega 1000 filas por consulta: se pide por páginas
      let todo = [], desde = 0;
      for (;;) {
        const pag = ok(await sb.from('v_catalogo').select('*').order('codigo').range(desde, desde + 999));
        todo = todo.concat(pag); if (pag.length < 1000) return todo; desde += 1000;
      }
    },
    async descuentoMax() { const r = ok(await sb.from('parametro').select('valor').eq('clave', 'descuento_max').single()); return Number(r.valor); },
    async vendedoras() { return ok(await sb.from('vendedora').select('id, nombre').eq('activa', true).order('nombre')); },
    async medios() { return ok(await sb.from('medio_pago').select('nombre').eq('activo', true).order('orden')).map(m => m.nombre); },
    async clientes(q) {
      const t = String(q).replace(/[%,()*]/g, ' ').trim(); if (t.length < 3) return [];
      return ok(await sb.from('cliente').select('nit_ci, razon_social, contacto').or(`nit_ci.ilike.%${t}%,razon_social.ilike.%${t}%`).limit(6));
    },
    async registrarVenta({ vendedoraId, medio, factura, lineas }) {
      return ok(await sb.rpc('registrar_venta', { p_vendedora_id: vendedoraId, p_medio: medio, p_factura: factura, p_lineas: lineas }));
    },
    async ventasHoy() {
      return ok(await sb.from('movimiento')
        .select('numero, hora, tipo, precio_unit, estado, grupo_venta, medio_pago, factura, producto:producto_id(codigo, letra, color, talla, marca:marca_id(nombre)), vendedora:vendedora_id(nombre)')
        .eq('fecha', hoyBO()).in('tipo', ['VENTA', 'DEVOL_VENTA']).order('id', { ascending: false }));
    },
    async anular(numero, motivo) { ok(await sb.rpc('anular_movimiento', { p_numero: numero, p_motivo: motivo })); },
    async panel() { return ok(await sb.rpc('panel_propietario')); },
    async registrarRetiro({ tipo, monto, medio, motivo }) {
      const { data: u } = await sb.auth.getUser();
      ok(await sb.from('retiro').insert({ fecha: hoyBO(), tipo, monto, medio, motivo: motivo || null, registrado_por: u.user.id }));
    },
    async costos() {                                     // costo promedio y stock por variante (solo el propietario)
      let todo = [], desde = 0;
      for (;;) {
        const pag = ok(await sb.rpc('costos_actuales').range(desde, desde + 999));
        todo = todo.concat(pag); if (pag.length < 1000) return todo; desde += 1000;
      }
    },
    async marcas() { return ok(await sb.from('marca').select('nombre').order('nombre')).map(m => m.nombre); },
    async proveedores() {
      const r = ok(await sb.from('movimiento').select('proveedor').eq('tipo', 'INGRESO').not('proveedor', 'is', null).order('id', { ascending: false }).limit(300));
      return [...new Set(r.map(x => x.proveedor))];
    },
    async comprar({ proveedor, respaldo, nroDoc, medio, lineas }) {
      return ok(await sb.rpc('registrar_compra', { p_proveedor: proveedor, p_respaldo: respaldo, p_nro_doc: nroDoc || null, p_medio: medio, p_lineas: lineas }));
    },
    async cambiarPrecios(cambios, nota) { return ok(await sb.rpc('cambiar_precios', { p_cambios: cambios, p_nota: nota || null })); },
    async registrarGasto({ tipo, monto, medio, respaldo, detalle }) { return ok(await sb.rpc('registrar_egreso', { p_tipo: tipo, p_monto: monto, p_medio: medio, p_respaldo: respaldo, p_detalle: detalle || null })); },
    async gastos(desde) { return ok(await sb.from('egreso').select('id, fecha, tipo, detalle, monto, medio, respaldo, deducible, estado, motivo_anulacion').gte('fecha', desde).order('id', { ascending: false }).limit(300)); },
    async reposicion() { return ok(await sb.rpc('analisis_reposicion')); },
    async rebajas() { return ok(await sb.rpc('analisis_rebajas')); },
    async anularGasto(id, motivo) { ok(await sb.rpc('anular_egreso', { p_id: id, p_motivo: motivo })); },
    async marcarDeducible(id, valor) { const r = ok(await sb.from('egreso').update({ deducible: valor }).eq('id', id).select('id')); if (!r.length) throw new Error('No se pudo marcar: solo el propietario puede.'); }
  };
}

/* ------------------------- Demostración (sin base de datos) ------------------------- */
function crearDemo() {
  const marcas = ['Beira Río', 'Vizzano', 'Piccadilly', 'Modare'];
  const base = [
    [0, '4182.200', '', 'Napa Turim Verniz Premium', 'Negro', 348, [34, 35, 36, 37, 38], [1, 3, 2, 3, 2]],
    [0, '4241.200', 'B', 'Sandalia taco bajo', 'Beige', 280, [33, 34, 37], [1, 2, 1]],
    [1, '6472.201', '', 'Bailarina pelica', 'Blanco', 370, [34, 35, 36], [2, 0, 1]],
    [1, '1290.500', '', 'Zapatilla casual', 'Negro', 320, [35, 36, 37], [3, 2, 0]],
    [2, '5079.PL', '', 'Chinela plataforma', 'Rosado', 190, [34, 35, 36, 37], [1, 1, 2, 1]],
    [3, '23.70102', '', 'Zapato escolar', 'Negro', 260, [34, 35, 36], [4, 3, 2]]
  ];
  let id = 0; const cat = [];
  let gid = 2; const gastos = [{ id: 1, fecha: hoyBO(), tipo: 'Luz', detalle: null, monto: 85.5, medio: 'Efectivo', respaldo: 'Factura', deducible: null, estado: 'VIGENTE' }, { id: 2, fecha: hoyBO(), tipo: 'Compra menor', detalle: 'Bolsas', monto: 20, medio: 'Caja chica', respaldo: 'Sin respaldo', deducible: null, estado: 'VIGENTE' }];
  base.forEach(([m, cod, let_, des, col, pr, tallas, st]) => tallas.forEach((t, i) => cat.push({ id: ++id, marca: marcas[m], codigo: cod, letra: let_, descripcion: des, color: col, talla: t, precio: pr, stock: st[i] })));
  const vend = [{ id: 1, nombre: 'Ana' }, { id: 2, nombre: 'Rosa' }, { id: 3, nombre: 'Sonia' }];
  const clientes = [{ nit_ci: '1234567', razon_social: 'Pérez Sociedad', contacto: '70011223' }, { nit_ci: '4455667', razon_social: 'Lucía Mamani', contacto: '' }];
  let mov = [], n = 0, rol = 'encargado'; const maxDto = 0.10;
  const nombre = p => `${p.marca} ${p.codigo}${p.letra ? ' [' + p.letra + ']' : ''} ${p.color} T${p.talla}`;
  const espera = ms => new Promise(r => setTimeout(r, ms));
  return {
    demo: true, hoy: hoyBO,
    async sesion() { return false; },
    async login(email) { await espera(150); rol = /prop/i.test(email) ? 'propietario' : 'encargado'; },
    async logout() {},
    async perfil() { return { nombre: rol === 'propietario' ? 'Propietario (demostración)' : 'Encargado (demostración)', rol }; },
    async catalogo() { await espera(100); return cat.map(p => ({ ...p })); },
    async descuentoMax() { return maxDto; },
    async vendedoras() { return vend; },
    async medios() { return ['Efectivo', 'QR', 'Tarjeta', 'Transferencia']; },
    async clientes(q) { const t = String(q).trim().toLowerCase(); return t.length < 3 ? [] : clientes.filter(c => c.nit_ci.includes(t) || c.razon_social.toLowerCase().includes(t)); },
    async registrarVenta({ vendedoraId, medio, factura, lineas }) {
      await espera(250);
      if (!vend.some(v => v.id === vendedoraId)) throw new Error('Elija la vendedora que realizó la venta.');
      if (!medio) throw new Error('Elija el método de pago.');
      if (factura.pide && ((factura.doc || '').trim().length < 4 || (factura.razon || '').trim().length < 2)) throw new Error('Para la factura anote NIT/CI y razón social.');
      if (!lineas.length) throw new Error('No hay productos en la venta.');
      if (lineas.length > 10) throw new Error('Máximo 10 líneas por venta.');
      const usados = {}; let total = 0, dto = 0; const nuevos = []; const grupo = 'G' + Date.now();
      for (const l of lineas) {
        const p = cat.find(x => x.id === l.producto_id); if (!p) throw new Error('Producto no encontrado: ' + l.producto_id);
        if (!(l.precio > 0)) throw new Error('Falta el precio de ' + nombre(p));
        if (l.tipo === 'DEVOL_VENTA') { total -= l.precio; }
        else {
          if (l.precio < p.precio * (1 - maxDto) - 0.005) throw new Error(`Descuento mayor al permitido (${Math.round(maxDto * 100)} %) en ${p.codigo} T${p.talla}. Precio de lista Bs ${p.precio}`);
          usados[p.id] = (usados[p.id] || 0) + 1;
          if (usados[p.id] > p.stock) throw new Error(`Sin stock: ${p.codigo} ${p.color} T${p.talla} (disponible ${Math.max(p.stock, 0)})`);
          total += l.precio; dto += Math.max(0, p.precio - l.precio);
        }
        nuevos.push({ numero: 'M' + String(900 + (++n)).padStart(5, '0'), hora: horaBO(), tipo: l.tipo === 'DEVOL_VENTA' ? 'DEVOL_VENTA' : 'VENTA', precio_unit: l.precio, estado: 'VIGENTE', grupo_venta: grupo, medio_pago: medio,
          factura: factura.pide ? 'Pendiente' : 'No', producto: { codigo: p.codigo, letra: p.letra, color: p.color, talla: p.talla, marca: { nombre: p.marca } }, vendedora: { nombre: vend.find(v => v.id === vendedoraId).nombre }, _pid: p.id });
      }
      nuevos.forEach(m => { const p = cat.find(x => x.id === m._pid); p.stock += m.tipo === 'DEVOL_VENTA' ? 1 : -1; });
      mov = nuevos.reverse().concat(mov);
      return { numeros: nuevos.map(m => m.numero).reverse(), total, descuento: dto, grupo };
    },
    async panel() {                                   // datos de ejemplo (en el modo real los calcula la base de datos)
      await espera(200); const hoy = hoyBO(), serie = [];
      const base = [1240, 860, 1520, 0, 2310, 1780, 940, 1390, 2050, 1120, 1675, 880, 1960, 1430];
      for (let i = 13; i >= 0; i--) { const d = new Date(Date.now() - i * 864e5); serie.push({ fecha: new Intl.DateTimeFormat('en-CA', { timeZone: 'America/La_Paz' }).format(d), total: base[13 - i] }); }
      const ventasHoy = serie[13].total;
      return { fecha: hoy, dia: { ventas: ventasHoy, pares: 5, descuento: 96, por_medio: [{ nombre: 'Efectivo', total: 780 }, { nombre: 'QR', total: 650 }], por_vendedora: [{ nombre: 'Ana', total: 1010 }, { nombre: 'Rosa', total: 420 }] },
        mes: { ventas: 18240, pares: 61, margen: 6120.5, sin_costo: 2, por_marca: [{ nombre: 'Beira Río', total: 9860, pares: 29 }, { nombre: 'Vizzano', total: 5120, pares: 18 }, { nombre: 'Modare', total: 3260, pares: 14 }] },
        serie, caja: { efectivo: 4180, chica: 250, banco: 12840.5 }, inventario: { pares: 633, valor: 102659.63 }, facturas: { n: 3, total: 1480 }, gastos_mes: 6300,
        retiros_mes: { retiros: 1500, aportes: 0 }, ultimos_retiros: [{ fecha: hoy, tipo: 'Retiro', monto: 1500, medio: 'Efectivo', motivo: 'Uso personal' }] };
    },
    async registrarRetiro({ monto }) { await espera(150); if (!(monto > 0)) throw new Error('Anote un monto mayor a cero.'); },
    async costos() { await espera(80); return cat.map(p => ({ producto_id: p.id, stock: p.stock, costo: p.precio ? Math.round(p.precio * 0.45 * 100) / 100 : null })); },   // costos de ejemplo
    async marcas() { return [...new Set(cat.map(p => p.marca))].sort(); },
    async proveedores() { return ['Calzados Sur', 'Taller Ana']; },
    async comprar({ proveedor, respaldo, nroDoc, medio, lineas }) {
      await espera(250);
      if ((proveedor || '').trim().length < 2) throw new Error('Anote el proveedor.');
      if (!['Factura', 'Sin factura (retención)', 'Nota taller propio', 'Recibo'].includes(respaldo)) throw new Error('Elija el respaldo de la compra.');
      if (!medio) throw new Error('Elija cómo se paga la compra.');
      if (respaldo === 'Factura' && !(nroDoc || '').trim()) throw new Error('Anote el número de factura.');
      if (!lineas.length) throw new Error('No hay productos en la compra.');
      let total = 0, pares = 0, nuevos = 0;
      for (const l of lineas) {
        if (!(l.cantidad >= 1 && l.cantidad <= 1000)) throw new Error('La cantidad debe estar entre 1 y 1000.');
        if (!(l.costo > 0)) throw new Error('Falta el costo de una línea.');
      }
      for (const l of lineas) {
        let p;
        if (l.nuevo) {
          const n = l.nuevo; if (!n.marca || !n.codigo || !n.color || !(n.talla > 0)) throw new Error('Producto nuevo incompleto: marca, código, color y talla son obligatorios.');
          p = cat.find(x => norm(x.marca) === norm(n.marca) && norm(x.codigo) === norm(n.codigo) && norm(x.letra) === norm(n.letra || '') && norm(x.color) === norm(n.color) && x.talla === Number(n.talla));
          if (!p) { p = { id: ++id, marca: n.marca.trim(), codigo: n.codigo.trim(), letra: (n.letra || '').trim(), descripcion: (n.descripcion || '').trim(), color: n.color.trim(), talla: Number(n.talla), precio: n.precio || null, stock: 0 }; cat.push(p); nuevos++; }
        } else { p = cat.find(x => x.id === l.producto_id); if (!p) throw new Error('Producto no encontrado: ' + l.producto_id); }
        p.stock += l.cantidad; total += l.cantidad * l.costo; pares += l.cantidad;
      }
      return { numeros: [], total: Math.round(total * 100) / 100, pares, productos_nuevos: nuevos };
    },
    async cambiarPrecios(cambios) {
      await espera(150); let n = 0;
      for (const c of cambios) { if (!(c.precio > 0)) throw new Error('El precio debe ser mayor a cero.'); const p = cat.find(x => x.id === c.producto_id); if (p && p.precio !== c.precio) { p.precio = c.precio; n++; } }
      return n;
    },
    async registrarGasto({ tipo, monto, medio, respaldo, detalle }) {
      await espera(150);
      if (!(monto > 0)) throw new Error('Anote un monto mayor a cero.');
      if (tipo === 'Comisión bancaria' && medio !== 'Banco') throw new Error('La comisión bancaria sale del banco.');
      if (['Otro gasto', 'Compra menor'].includes(tipo) && (detalle || '').trim().length < 3) throw new Error('Escriba en qué se gastó.');
      gastos.unshift({ id: ++gid, fecha: hoyBO(), tipo, detalle: (detalle || '').trim() || null, monto, medio, respaldo, deducible: null, estado: 'VIGENTE' }); return gid;
    },
    async gastos(desde) { await espera(80); return gastos.filter(g => g.fecha >= desde).map(g => ({ ...g })); },
    async reposicion() {
      await espera(120); const filas = cat.filter(p => p.stock <= 2 && p.precio).slice(0, 14).map((p, i) => ({ id: p.id, prio: ['A', 'A', 'B', 'C'][i % 4], marca: p.marca, descripcion: p.descripcion, codigo: p.codigo, letra: p.letra, color: p.color, talla: p.talla,
        stock: p.stock, w: 4 + (i % 5), vel: Math.round((4 + (i % 5)) / 12.86 * 1000) / 1000, cob_sem: p.stock ? Math.round(p.stock / ((4 + (i % 5)) / 12.86) * 10) / 10 : 0, sug: 3 + (i % 4), estado: p.stock ? 'BAJO' : 'AGOTADO' }));
      return { ventana: 90, semanas_objetivo: 6, total: filas.length, filas };
    },
    async rebajas() {
      await espera(120); const seen = new Set(), out = [];
      for (const p of cat) { const k = [p.marca, p.codigo, p.letra].join('|'); if (seen.has(k) || !p.precio || p.stock < 2) continue; seen.add(k); if (out.length < 6) { const dias = 100 + out.length * 40, costo = Math.round(p.precio * 0.45 * 100) / 100, piso = Math.ceil(costo * 1.2 / 0.97), tasa = dias >= 210 ? 0.35 : dias >= 150 ? 0.25 : 0.15, sug = Math.max(piso, Math.round(p.precio * (1 - tasa) / 5) * 5);
        out.push({ marca: p.marca, codigo: p.codigo, letra: p.letra, descripcion: p.descripcion, stock: p.stock, dias, precio: p.precio, costo, capital: Math.round(costo * p.stock * 100) / 100, rebaja: Math.round((1 - sug / p.precio) * 10000) / 10000, sugerido: sug, piso, nota: sug === piso ? 'Limitado por el piso de margen' : '' }); } }
      return out;
    },
    async anularGasto(id, motivo) { await espera(100); if ((motivo || '').trim().length < 3) throw new Error('Escriba el motivo de la anulación.'); const g = gastos.find(x => x.id === id); if (g) { g.estado = 'ANULADO'; g.motivo_anulacion = motivo.trim(); } },
    async marcarDeducible(id, valor) { const g = gastos.find(x => x.id === id); if (g) g.deducible = valor; },
    async ventasHoy() { await espera(80); return mov.map(m => ({ ...m })); },
    async anular(numero, motivo) {
      if ((motivo || '').trim().length < 3) throw new Error('Escriba el motivo de la anulación.');
      const m = mov.find(x => x.numero === numero); if (!m) throw new Error('No se encontró el movimiento.'); if (m.estado === 'ANULADO') throw new Error('Ya estaba anulado.');
      m.estado = 'ANULADO'; const p = cat.find(x => x.id === m._pid); p.stock += m.tipo === 'DEVOL_VENTA' ? -1 : 1;
    }
  };
}
