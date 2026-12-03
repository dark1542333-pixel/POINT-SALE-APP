import { crearApi } from './api.js';

const $ = (s, r = document) => r.querySelector(s);
const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const bs = n => 'Bs ' + Number(n || 0).toLocaleString('es-BO', { minimumFractionDigits: 0, maximumFractionDigits: 2 });
const norm = s => String(s ?? '').normalize('NFD').replace(/[̀-ͯ]/g, '').toLowerCase();
const guardar = (k, v) => { try { localStorage.setItem(k, v); } catch (e) { /* sin almacenamiento: no pasa nada */ } };
const leer = k => { try { return localStorage.getItem(k); } catch (e) { return null; } };

const S = { api: null, perfil: null, cat: [], vend: [], medios: [], dtoMax: 0.1, cart: [], vendId: null, medio: null, fact: { on: false, doc: '', razon: '', contacto: '' }, enviando: false, hoy: [] };

/* ---------- arranque ---------- */
(async function () {
  try { S.api = await crearApi(window.EVERTOONS_CONFIG || { demo: true }); }
  catch (e) { return pantalla(`<div class="login"><h1>Evertoons</h1><p class="error">${esc(e.message)}</p></div>`); }
  if ('serviceWorker' in navigator && location.protocol !== 'file:') navigator.serviceWorker.register('sw.js').catch(() => {});
  if (await S.api.sesion()) return entrar(); login();
})();

function pantalla(html) { $('#app').innerHTML = html; }
function aviso(msg, tipo = 'ok') {
  const a = $('#aviso'); a.textContent = msg; a.className = 'aviso ' + tipo; a.hidden = false;
  clearTimeout(aviso.t); aviso.t = setTimeout(() => (a.hidden = true), tipo === 'ok' ? 7000 : 9000);
}
$('#aviso').addEventListener('click', e => (e.currentTarget.hidden = true));

/* ---------- ingreso ---------- */
function login() {
  pantalla(`<form class="login" id="fl"><h1>Evertoons</h1><p class="sub">Ventas y mercadería</p>
    ${S.api.demo ? '<p class="demo">Modo demostración: escriba cualquier correo y contraseña. No se guarda nada.</p>' : ''}
    <label>Correo<input type="email" id="em" autocomplete="username" required></label>
    <label>Contraseña<input type="password" id="pw" autocomplete="current-password" required></label>
    <p class="error" id="le" role="alert"></p><button class="primario" type="submit">Entrar</button></form>`);
  $('#fl').addEventListener('submit', async e => {
    e.preventDefault(); const b = e.submitter; b.disabled = true; $('#le').textContent = '';
    try { await S.api.login($('#em').value.trim(), $('#pw').value); await entrar(); }
    catch (err) { $('#le').textContent = err.message === 'Invalid login credentials' ? 'Correo o contraseña incorrectos.' : err.message; b.disabled = false; }
  });
}
async function entrar() {
  try {
    S.perfil = await S.api.perfil();
    if (S.perfil.rol === 'propietario') return propietario();
    [S.cat, S.dtoMax, S.vend, S.medios] = await Promise.all([S.api.catalogo(), S.api.descuentoMax(), S.api.vendedoras(), S.api.medios()]);
  } catch (e) { return pantalla(`<div class="login"><h1>Evertoons</h1><p class="error">${esc(e.message)}</p><button class="primario" id="re">Reintentar</button></div>`), $('#re').addEventListener('click', () => location.reload()); }
  S.vendId = Number(leer('vendedora')) || null; if (!S.vend.some(v => v.id === S.vendId)) S.vendId = null;
  montar();
}
async function propietario() {
  pantalla(`<header class="top"><div class="brand"><svg viewBox="0 0 32 32" width="26" height="26" aria-hidden="true"><rect width="32" height="32" rx="7" fill="#1f3a34"/><path d="M7 21c0-3 1-6 3-6 1.4 0 1.8 1.4 3.6 1.4 2.5 0 3.9-1.6 6.1-1.6 2 0 4.3 1.9 4.3 4.4v1.9c0 .8-.5 1.3-1.3 1.3H8.3c-.8 0-1.3-.5-1.3-1.3z" fill="#f6f4ef"/></svg><span>Evertoons</span></div>
    <div class="quien"><span>${esc(S.perfil.nombre)}</span><button class="link" id="salir">Salir</button></div></header>
    <main class="panel"><div class="ph"><div><h1>Panel</h1><p class="sub" id="pfecha"></p></div><button class="sec" id="pref">Actualizar</button></div><div id="pc"><p class="vacio">Cargando…</p></div></main>
    <dialog id="dlgr"><form method="dialog"><h2>Retiro o aporte</h2>
      <div class="chips" id="rtipo"><button type="button" class="chip on" data-v="Retiro">Retiro</button><button type="button" class="chip" data-v="Aporte">Aporte</button></div>
      <label class="campo">Monto (Bs)<input id="rmonto" inputmode="decimal" required></label>
      <div class="chips" id="rmedio"><button type="button" class="chip on" data-v="Efectivo">Efectivo</button><button type="button" class="chip" data-v="Banco">Banco</button></div>
      <label class="campo">Motivo (opcional)<input id="rmot" autocomplete="off"></label><p class="error" id="rerr" role="alert"></p>
      <div class="fila"><button value="no" class="sec" formnovalidate>Volver</button><button value="si" class="primario" id="rsi">Guardar</button></div></form></dialog>`);
  $('#salir').addEventListener('click', salir); $('#pref').addEventListener('click', panelCargar);
  for (const id of ['rtipo', 'rmedio']) $('#' + id).addEventListener('click', e => { const b = e.target.closest('.chip'); if (!b) return; document.querySelectorAll('#' + id + ' .chip').forEach(c => c.classList.toggle('on', c === b)); });
  const dlg = $('#dlgr');
  dlg.addEventListener('close', async () => {
    if (dlg.returnValue !== 'si') return;
    const monto = parseFloat(String($('#rmonto').value).replace(',', '.'));
    try { await S.api.registrarRetiro({ tipo: $('#rtipo .on').dataset.v, monto, medio: $('#rmedio .on').dataset.v, motivo: $('#rmot').value.trim() }); aviso('Guardado.'); }
    catch (e) { aviso(e.message, 'error'); }
    panelCargar();
  });
  panelCargar();
}
const pn = n => { const v = Number(n || 0); return `<span class="${v < 0 ? 'neg' : ''}">${bs(v)}</span>`; };
async function panelCargar() {
  const c = $('#pc'); $('#pref').disabled = true;
  let d; try { d = await S.api.panel(); } catch (e) { $('#pref').disabled = false; return (c.innerHTML = `<p class="error">${esc(e.message)}</p>`); }
  $('#pref').disabled = false;
  $('#pfecha').textContent = new Date(d.fecha + 'T12:00:00').toLocaleDateString('es-BO', { weekday: 'long', day: 'numeric', month: 'long' });
  const max = Math.max(1, ...d.serie.map(x => x.total)), W = 20;
  const barras = d.serie.map((x, i) => { const h = Math.max(2, Math.round(Math.max(0, x.total) / max * 70)); return `<rect x="${i * W + 2}" y="${76 - h}" width="${W - 5}" height="${h}" rx="3" class="${i === d.serie.length - 1 ? 'hoyb' : ''}"><title>${esc(x.fecha)}: ${bs(x.total)}</title></rect>`; }).join('');
  const lista = (arr, vacio) => arr.length ? arr.map(x => `<li><span>${esc(x.nombre)}${x.pares != null ? ' <small>' + x.pares + ' pares</small>' : ''}</span><b>${bs(x.total)}</b></li>`).join('') : `<li class="vacio">${vacio}</li>`;
  c.innerHTML = `<section class="hero"><span>Ventas de hoy</span><b>${bs(d.dia.ventas)}</b><small>${d.dia.pares} ${d.dia.pares === 1 ? 'par' : 'pares'}${d.dia.descuento > 0 ? ' · descuentos ' + bs(d.dia.descuento) : ''}</small>
      <div class="chips mini">${d.dia.por_medio.map(m => `<span class="tag">${esc(m.nombre)} ${bs(m.total)}</span>`).join('')}</div></section>
    <section class="card"><h2>Últimos 14 días</h2><svg viewBox="0 0 280 80" class="bars" role="img" aria-label="Ventas de los últimos 14 días">${barras}</svg></section>
    <div class="kpis">
      <div class="kpi"><span>Ventas del mes</span><b>${bs(d.mes.ventas)}</b><small>${d.mes.pares} pares</small></div>
      <div class="kpi"><span>Margen bruto estimado</span><b>${pn(d.mes.margen)}</b><small>${d.mes.sin_costo ? d.mes.sin_costo + ' ventas sin costo' : 'sin IVA, antes de gastos'}</small></div>
      <div class="kpi"><span>Caja (efectivo)</span><b>${pn(d.caja.efectivo)}</b><small>caja chica ${bs(d.caja.chica)}</small></div>
      <div class="kpi"><span>Banco</span><b>${pn(d.caja.banco)}</b></div>
      <div class="kpi"><span>Inventario a costo</span><b>${bs(d.inventario.valor)}</b><small>${d.inventario.pares} pares</small></div>
      <div class="kpi ${d.facturas.n ? 'alerta' : ''}"><span>Facturas pendientes</span><b>${d.facturas.n}</b><small>${bs(d.facturas.total)}</small></div>
      <div class="kpi"><span>Gastos del mes</span><b>${bs(d.gastos_mes)}</b></div>
      <div class="kpi"><span>Retiros / aportes del mes</span><b>${bs(d.retiros_mes.retiros)}</b><small>aportes ${bs(d.retiros_mes.aportes)}</small></div></div>
    <div class="dos"><section class="card"><h2>Hoy por vendedora</h2><ul class="lst">${lista(d.dia.por_vendedora, 'Sin ventas hoy')}</ul></section>
      <section class="card"><h2>Mes por marca</h2><ul class="lst">${lista(d.mes.por_marca, 'Sin ventas este mes')}</ul></section></div>
    <section class="card"><div class="ph"><h2>Retiros y aportes</h2><button class="primario" id="rnuevo">Anotar</button></div>
      <ul class="lst">${d.ultimos_retiros.length ? d.ultimos_retiros.map(r => `<li><span>${esc(r.tipo)} · ${esc(r.medio)}${r.motivo ? ' · ' + esc(r.motivo) : ''} <small>${esc(r.fecha)}</small></span><b>${bs(r.monto)}</b></li>`).join('') : '<li class="vacio">Todavía no hay registros</li>'}</ul></section>`;
  $('#rnuevo').addEventListener('click', () => { $('#rmonto').value = ''; $('#rmot').value = ''; $('#rerr').textContent = ''; $('#dlgr').showModal(); });
}
async function salir() { await S.api.logout(); location.reload(); }

/* ---------- estructura ---------- */
function montar() {
  pantalla(`<header class="top"><div class="brand"><svg viewBox="0 0 32 32" width="26" height="26" aria-hidden="true"><rect width="32" height="32" rx="7" fill="#1f3a34"/><path d="M7 21c0-3 1-6 3-6 1.4 0 1.8 1.4 3.6 1.4 2.5 0 3.9-1.6 6.1-1.6 2 0 4.3 1.9 4.3 4.4v1.9c0 .8-.5 1.3-1.3 1.3H8.3c-.8 0-1.3-.5-1.3-1.3z" fill="#f6f4ef"/></svg><span>Evertoons</span></div>
      <div class="quien"><span>${esc(S.perfil.nombre)}</span><button class="link" id="salir">Salir</button></div></header>
    <nav class="tabs" role="tablist"><button data-tab="vender" class="on" role="tab">Vender</button><button data-tab="hoy" role="tab">Hoy</button></nav>
    <main>
     <section id="vender" class="vista vender">
      <div class="col izq"><input id="q" type="search" placeholder="Código, modelo, color o talla  (ej. 4182 negro 37)" autocomplete="off" aria-label="Buscar producto"><div id="res" class="res"></div></div>
      <div class="col der"><div id="carrito" class="carrito"></div><div class="cobro">
        <label class="campo">Vendedora<select id="vend"><option value="">Elija…</option>${S.vend.map(v => `<option value="${v.id}" ${v.id === S.vendId ? 'selected' : ''}>${esc(v.nombre)}</option>`).join('')}</select></label>
        <div class="campo"><span class="et">Forma de pago</span><div class="chips" id="medios">${S.medios.map(m => `<button type="button" class="chip" data-medio="${esc(m)}">${esc(m)}</button>`).join('')}</div></div>
        <label class="check"><input type="checkbox" id="pide"> El cliente pide factura</label>
        <div id="factura" class="factura" hidden>
          <label class="campo">NIT / CI<input id="doc" inputmode="numeric" autocomplete="off"></label>
          <label class="campo">Razón social<input id="razon" autocomplete="off"></label>
          <label class="campo">Celular o correo (opcional)<input id="contacto" autocomplete="off"></label>
          <div id="sug" class="sug"></div></div>
        <div class="barra"><div class="resumen"><div><span>Descuento</span><b id="tdto">Bs 0</b></div><div class="total"><span>Total</span><b id="ttot">Bs 0</b></div></div>
        <p class="falta" id="falta"></p><button class="primario grande" id="reg" disabled>Registrar venta</button></div></div></div>
     </section>
     <section id="hoyv" class="vista" hidden><div id="hoylista"></div></section>
    </main>
    <dialog id="dlg"><form method="dialog"><h2>Anular venta</h2><p id="dlgt"></p><label class="campo">Motivo<input id="mot" autocomplete="off" required></label><p class="error" id="dlge" role="alert"></p>
      <div class="fila"><button value="no" class="sec" formnovalidate>Volver</button><button value="si" class="peligro" id="dsi">Anular</button></div></form></dialog>`);
  $('#salir').addEventListener('click', salir);
  document.querySelectorAll('.tabs button').forEach(b => b.addEventListener('click', () => pestana(b.dataset.tab)));
  $('#q').addEventListener('input', resultados);
  $('#res').addEventListener('click', e => { const b = e.target.closest('button[data-id]'); if (b) agregar(Number(b.dataset.id), b.dataset.tipo); });
  $('#carrito').addEventListener('click', e => {
    const i = e.target.closest('[data-i]'); if (!i) return; const k = Number(i.dataset.i);
    if (e.target.closest('.quitar')) { S.cart.splice(k, 1); carrito(); }
    else if (e.target.closest('.tipo')) { S.cart[k].tipo = S.cart[k].tipo === 'VENTA' ? 'DEVOL_VENTA' : 'VENTA'; carrito(); }
  });
  $('#carrito').addEventListener('input', e => { const i = e.target.closest('[data-i]'); if (!i || !e.target.matches('input')) return; S.cart[Number(i.dataset.i)].precio = parseFloat(String(e.target.value).replace(',', '.')) || 0; totales(); marcarPrecios(); });
  $('#vend').addEventListener('change', e => { S.vendId = Number(e.target.value) || null; if (S.vendId) guardar('vendedora', S.vendId); totales(); });
  $('#medios').addEventListener('click', e => { const b = e.target.closest('.chip'); if (!b) return; S.medio = b.dataset.medio; document.querySelectorAll('.chip').forEach(c => c.classList.toggle('on', c === b)); totales(); });
  $('#pide').addEventListener('change', e => { S.fact.on = e.target.checked; $('#factura').hidden = !S.fact.on; totales(); });
  ['doc', 'razon', 'contacto'].forEach(id => $('#' + id).addEventListener('input', e => { S.fact[id] = e.target.value; totales(); if (id !== 'contacto') sugerir(e.target.value); }));
  $('#sug').addEventListener('click', e => { const b = e.target.closest('button[data-k]'); if (!b) return; const c = S.sug[Number(b.dataset.k)]; Object.assign(S.fact, { doc: c.nit_ci, razon: c.razon_social, contacto: c.contacto || '' });
    $('#doc').value = S.fact.doc; $('#razon').value = S.fact.razon; $('#contacto').value = S.fact.contacto; $('#sug').innerHTML = ''; totales(); });
  $('#reg').addEventListener('click', registrar);
  resultados(); carrito();
}
function pestana(t) {
  document.querySelectorAll('.tabs button').forEach(b => b.classList.toggle('on', b.dataset.tab === t));
  $('#vender').hidden = t !== 'vender'; $('#hoyv').hidden = t !== 'hoy';
  if (t === 'hoy') hoy(); else $('#q').focus();
}

/* ---------- búsqueda ---------- */
function resultados() {
  const q = norm($('#q').value).split(/\s+/).filter(Boolean);
  let lista = S.cat;
  if (q.length) lista = lista.filter(p => { const txt = norm(`${p.marca} ${p.codigo} ${p.letra} ${p.descripcion} ${p.color}`); return q.every(t => (/^\d{2}$/.test(t) && Number(t) >= 15 && Number(t) <= 50) ? Number(p.talla) === Number(t) || txt.includes(t) : txt.includes(t) || String(p.talla) === t); });
  const total = lista.length; lista = lista.slice().sort((a, b) => (b.stock > 0) - (a.stock > 0) || String(a.codigo).localeCompare(String(b.codigo), 'es', { numeric: true }) || a.talla - b.talla).slice(0, 40);
  $('#res').innerHTML = !q.length ? '<p class="vacio">Escriba parte del código, el modelo, el color o la talla.</p>' : !lista.length ? '<p class="vacio">No hay productos con esa búsqueda.</p>' :
    lista.map(p => `<div class="prod ${p.stock > 0 ? '' : 'agotado'}"><div class="pi"><b>${esc(p.marca)} ${esc(p.codigo)}${p.letra ? ' [' + esc(p.letra) + ']' : ''}</b><span>${esc(p.descripcion)} · ${esc(p.color)} · <b>T${esc(p.talla)}</b></span></div>
      <div class="pp"><b>${p.precio ? bs(p.precio) : 'sin precio'}</b><span class="stk">${p.stock > 0 ? p.stock + (p.stock === 1 ? ' par' : ' pares') : 'Agotado'}</span></div>
      <div class="pa"><button class="mas" data-id="${p.id}" data-tipo="VENTA" ${p.stock > 0 && p.precio ? '' : 'disabled'} aria-label="Agregar a la venta">+</button><button class="dev" data-id="${p.id}" data-tipo="DEVOL_VENTA" title="Cambio: el cliente devuelve este par" aria-label="Agregar como devolución">↩</button></div></div>`).join('') +
    (total > lista.length ? `<p class="vacio">Hay ${total - lista.length} más: afine la búsqueda.</p>` : '');
}

/* ---------- carrito ---------- */
const prod = id => S.cat.find(p => p.id === id);
const nombre = p => `${p.marca} ${p.codigo}${p.letra ? ' [' + p.letra + ']' : ''} ${p.color} T${p.talla}`;
const minimo = p => (p.precio ? Math.ceil(p.precio * (1 - S.dtoMax) * 100 - 0.5) / 100 : 0);   // precio mínimo permitido
function agregar(id, tipo) {
  const p = prod(id); if (!p) return;
  if (S.cart.length >= 10) return aviso('Máximo 10 productos por venta. Registre esta y haga otra.', 'error');
  if (tipo === 'VENTA') { const ya = S.cart.filter(l => l.id === id && l.tipo === 'VENTA').length; if (ya + 1 > p.stock) return aviso(`Sin stock: solo hay ${p.stock} de ${nombre(p)}.`, 'error'); }
  S.cart.push({ id, tipo, precio: p.precio || 0 }); carrito();
}
function carrito() {
  $('#carrito').innerHTML = !S.cart.length ? '<p class="vacio">La venta está vacía. Busque un producto y toque +</p>' :
    S.cart.map((l, i) => { const p = prod(l.id); return `<div class="lin ${l.tipo === 'DEVOL_VENTA' ? 'devl' : ''}" data-i="${i}"><div class="ln"><b>${esc(nombre(p))}</b><span>${l.tipo === 'DEVOL_VENTA' ? 'Devolución (cambio)' : 'Lista ' + bs(p.precio)}</span></div>
      <input class="pr" inputmode="decimal" value="${l.precio}" aria-label="Precio"><button class="tipo" title="Cambiar entre venta y devolución">${l.tipo === 'DEVOL_VENTA' ? '↩' : '⇄'}</button><button class="quitar" aria-label="Quitar">×</button></div>`; }).join('');
  marcarPrecios(); totales();
}
function marcarPrecios() {
  document.querySelectorAll('#carrito .lin').forEach(el => { const l = S.cart[Number(el.dataset.i)], p = prod(l.id); el.classList.toggle('mal', precioMal(l, p)); });
}
const precioMal = (l, p) => !(l.precio > 0) || (l.tipo === 'VENTA' && p.precio && l.precio < minimo(p) - 0.005);
function totales() {
  let tot = 0, dto = 0;
  S.cart.forEach(l => { const p = prod(l.id); if (l.tipo === 'VENTA') { tot += l.precio; if (p.precio && l.precio < p.precio) dto += p.precio - l.precio; } else tot -= l.precio; });
  $('#tdto').textContent = bs(dto); $('#ttot').textContent = bs(tot);
  let falta = '';
  if (!S.cart.length) falta = 'Agregue al menos un producto.';
  else { const mal = S.cart.find(l => precioMal(l, prod(l.id)));
    if (mal) falta = mal.precio > 0 ? `Descuento mayor al permitido (${Math.round(S.dtoMax * 100)} %): el mínimo de ${nombre(prod(mal.id))} es ${bs(minimo(prod(mal.id)))}.` : 'Hay un producto sin precio.';
    else if (!S.vendId) falta = 'Elija la vendedora.'; else if (!S.medio) falta = 'Elija la forma de pago.';
    else if (S.fact.on && (S.fact.doc.trim().length < 4 || S.fact.razon.trim().length < 2)) falta = 'Anote el NIT/CI y la razón social para la factura.'; }
  $('#falta').textContent = falta; $('#reg').disabled = !!falta || S.enviando;
}
async function sugerir(txt) {
  const t = ++sugerir.n; try { const r = await S.api.clientes(txt); if (t !== sugerir.n) return; S.sug = r;
    $('#sug').innerHTML = r.map((c, k) => `<button type="button" data-k="${k}"><b>${esc(c.nit_ci)}</b> ${esc(c.razon_social)}</button>`).join(''); } catch (e) { /* sin sugerencias */ }
}
sugerir.n = 0;

/* ---------- registrar ---------- */
async function registrar() {
  if (S.enviando) return; S.enviando = true; totales(); $('#reg').textContent = 'Registrando…';
  try {
    const r = await S.api.registrarVenta({ vendedoraId: S.vendId, medio: S.medio,
      factura: S.fact.on ? { pide: true, doc: S.fact.doc.trim(), razon: S.fact.razon.trim(), contacto: S.fact.contacto.trim() } : {},
      lineas: S.cart.map(l => ({ producto_id: l.id, tipo: l.tipo, precio: l.precio })) });
    S.cart.forEach(l => { const p = prod(l.id); p.stock += l.tipo === 'DEVOL_VENTA' ? 1 : -1; });
    aviso(`Venta registrada · ${bs(r.total)}${r.descuento > 0 ? ' (descuento ' + bs(r.descuento) + ')' : ''} · ${r.numeros.join(', ')}`);
    S.cart = []; S.medio = null; document.querySelectorAll('.chip').forEach(c => c.classList.remove('on'));
    S.fact = { on: false, doc: '', razon: '', contacto: '' }; $('#pide').checked = false; $('#factura').hidden = true; ['doc', 'razon', 'contacto'].forEach(i => ($('#' + i).value = '')); $('#sug').innerHTML = '';
    carrito(); resultados();
  } catch (e) { aviso(e.message, 'error'); }
  S.enviando = false; $('#reg').textContent = 'Registrar venta'; totales();
}

/* ---------- ventas de hoy ---------- */
async function hoy() {
  const cont = $('#hoylista'); cont.innerHTML = '<p class="vacio">Cargando…</p>';
  try { S.hoy = await S.api.ventasHoy(); } catch (e) { return (cont.innerHTML = `<p class="error">${esc(e.message)}</p>`); }
  const grupos = new Map(); S.hoy.forEach(m => { if (!grupos.has(m.grupo_venta)) grupos.set(m.grupo_venta, []); grupos.get(m.grupo_venta).push(m); });
  let suma = 0, n = 0;
  const html = [...grupos.values()].map(g => {
    const vig = g.filter(m => m.estado === 'VIGENTE'), anul = vig.length === 0;
    const tot = vig.reduce((s, m) => s + (m.tipo === 'VENTA' ? 1 : -1) * Number(m.precio_unit || 0), 0); if (!anul) { suma += tot; n++; }
    const f = g[0].factura; const factura = f === 'Pendiente' ? '<span class="tag aviso-f">Factura pendiente</span>' : f === 'Emitida' ? '<span class="tag ok-f">Facturada</span>' : '';
    return `<article class="venta ${anul ? 'anulada' : ''}"><div class="vc"><b>${esc((g[0].hora || '').slice(0, 5))}</b><span>${esc(g[0].vendedora?.nombre || '')} · ${esc(g[0].medio_pago || '—')}</span>${factura}${anul ? '<span class="tag">Anulada</span>' : ''}</div>
      <ul>${g.map(m => `<li class="${m.estado === 'ANULADO' ? 'x' : ''}">${m.tipo === 'DEVOL_VENTA' ? '↩ ' : ''}${esc(m.producto.marca.nombre)} ${esc(m.producto.codigo)} ${esc(m.producto.color)} T${esc(m.producto.talla)} <i>${bs(m.precio_unit)}</i></li>`).join('')}</ul>
      <div class="vp"><b>${bs(tot)}</b>${anul ? '' : `<button class="link rojo" data-g="${esc(g[0].grupo_venta)}">Anular</button>`}</div></article>`;
  }).join('');
  cont.innerHTML = `<div class="dia"><span>Hoy</span><b>${bs(suma)}</b><small>${n} ${n === 1 ? 'venta' : 'ventas'}</small></div>` + (html || '<p class="vacio">Todavía no hay ventas hoy.</p>');
  cont.onclick = e => { const b = e.target.closest('button[data-g]'); if (b) anular(b.dataset.g); };
}
function anular(grupo) {
  const g = S.hoy.filter(m => m.grupo_venta === grupo && m.estado === 'VIGENTE'); if (!g.length) return;
  const dlg = $('#dlg'); $('#dlgt').textContent = `Se anulan ${g.length} ${g.length === 1 ? 'línea' : 'líneas'} de esta venta y el stock vuelve. Esto queda registrado con su nombre.`; $('#mot').value = ''; $('#dlge').textContent = '';
  dlg.onclose = async () => {
    if (dlg.returnValue !== 'si') return;
    const motivo = $('#mot').value.trim();
    try { for (const m of g) await S.api.anular(m.numero, motivo); S.cat = await S.api.catalogo(); aviso('Venta anulada.'); }
    catch (e) { aviso(e.message, 'error'); }
    hoy(); resultados();
  };
  dlg.showModal();
}
