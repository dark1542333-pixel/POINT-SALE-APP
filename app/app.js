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
    <nav class="tabs" id="ptabs"><button data-t="panel" class="on">Panel</button><button data-t="compra">Mercadería</button><button data-t="precios">Precios</button><button data-t="gastos">Gastos</button><button data-t="analisis">Análisis</button></nav>
    <main><div id="pv"></div></main>
    <dialog id="dlgp"><form method="dialog"><h2 id="pgt">Precio</h2><p class="et" id="pgs"></p>
      <div class="et">Colores</div><div class="chips" id="pgc"></div>
      <label class="campo">Nuevo precio de lista (Bs)<input id="pgp" inputmode="decimal" autocomplete="off"></label><p id="pgv" class="et"></p>
      <label class="campo">Motivo (opcional)<input id="pgn" autocomplete="off" placeholder="Ej.: temporada, nuevo costo"></label><p class="error" id="pge" role="alert"></p>
      <div class="fila"><button value="no" class="sec" formnovalidate>Volver</button><button value="si" class="primario" id="pgok">Guardar precio</button></div></form></dialog>
    <dialog id="dlgn"><form method="dialog"><h2>Producto nuevo</h2><p class="et">Se crea al guardar la compra. Una línea por talla.</p>
      <label class="campo">Marca<input id="nmarca" list="lmarcas" autocomplete="off"></label><datalist id="lmarcas"></datalist>
      <label class="campo">Código<input id="ncod" autocomplete="off"></label>
      <label class="campo">Letra (opcional)<input id="nlet" autocomplete="off" maxlength="3"></label>
      <label class="campo">Descripción<input id="ndes" autocomplete="off"></label>
      <label class="campo">Color<input id="ncol" autocomplete="off"></label>
      <label class="campo">Tallas y cantidades<input id="ntal" autocomplete="off" placeholder="34:2, 35:3, 36:1"></label>
      <label class="campo">Costo por par (Bs, como lo paga)<input id="ncos" inputmode="decimal" autocomplete="off"></label>
      <label class="campo">Precio de lista (Bs, opcional)<input id="npre" inputmode="decimal" autocomplete="off"></label><p class="error" id="nerr" role="alert"></p>
      <div class="fila"><button value="no" class="sec" formnovalidate>Volver</button><button value="si" class="primario" id="nok">Agregar a la compra</button></div></form></dialog>
    <dialog id="dlgr"><form method="dialog"><h2>Retiro o aporte</h2>
      <div class="chips" id="rtipo"><button type="button" class="chip on" data-v="Retiro">Retiro</button><button type="button" class="chip" data-v="Aporte">Aporte</button></div>
      <label class="campo">Monto (Bs)<input id="rmonto" inputmode="decimal" required></label>
      <div class="chips" id="rmedio"><button type="button" class="chip on" data-v="Efectivo">Efectivo</button><button type="button" class="chip" data-v="Banco">Banco</button></div>
      <label class="campo">Motivo (opcional)<input id="rmot" autocomplete="off"></label><p class="error" id="rerr" role="alert"></p>
      <div class="fila"><button value="no" class="sec" formnovalidate>Volver</button><button value="si" class="primario" id="rsi">Guardar</button></div></form></dialog>`);
  $('#salir').addEventListener('click', salir);
  $('#ptabs').addEventListener('click', e => { const b = e.target.closest('button'); if (b) pestanaProp(b.dataset.t); });
  for (const id of ['rtipo', 'rmedio']) $('#' + id).addEventListener('click', e => { const b = e.target.closest('.chip'); if (!b) return; document.querySelectorAll('#' + id + ' .chip').forEach(c => c.classList.toggle('on', c === b)); });
  const dlg = $('#dlgr');
  dlg.addEventListener('close', async () => {
    if (dlg.returnValue !== 'si') return;
    const monto = parseFloat(String($('#rmonto').value).replace(',', '.'));
    try { await S.api.registrarRetiro({ tipo: $('#rtipo .on').dataset.v, monto, medio: $('#rmedio .on').dataset.v, motivo: $('#rmot').value.trim() }); aviso('Guardado.'); }
    catch (e) { aviso(e.message, 'error'); }
    panelCargar();
  });
  pestanaProp('panel');
}
function pestanaProp(t) {
  document.querySelectorAll('#ptabs button').forEach(b => b.classList.toggle('on', b.dataset.t === t));
  const v = $('#pv');
  if (t === 'panel') {
    v.innerHTML = '<div class="panel"><div class="ph"><div><h1>Panel</h1><p class="sub" id="pfecha"></p></div><button class="sec" id="pref">Actualizar</button></div><div id="pc"><p class="vacio">Cargando…</p></div></div>';
    $('#pref').addEventListener('click', panelCargar); panelCargar();
  } else if (t === 'compra') compraVista(); else if (t === 'gastos') gastosProp(); else if (t === 'analisis') analisisVista(); else preciosVista();
}
/* ---------- gastos ---------- */
const TIPOS_GASTO = ['Alquiler', 'Sueldo vendedora', 'Luz', 'Agua', 'Teléfono e Internet', 'Compra menor', 'Comisión bancaria', 'Otro gasto'];
const MEDIOS_GASTO = ['Efectivo', 'Caja chica', 'Banco'], RESP_GASTO = ['Factura', 'Recibo', 'Sin respaldo'];
const G = { tipo: '', medio: 'Efectivo', resp: 'Recibo', enviando: false };
const chipsG = (id, arr, sel) => `<div class="chips" id="${id}">${arr.map(x => `<button type="button" class="chip ${x === sel ? 'on' : ''}" data-v="${esc(x)}">${esc(x)}</button>`).join('')}</div>`;
const anul = g => g.estado === 'ANULADO';
const filaGasto = g => `<li data-id="${g.id}" class="${anul(g) ? 'x' : ''}"><span>${esc(g.tipo)}${g.detalle ? ' · ' + esc(g.detalle) : ''} <small>${esc(g.medio)} · ${esc(g.respaldo)}${anul(g) ? ' · ANULADO: ' + esc(g.motivo_anulacion || '') : ''}</small></span><span class="ded"><b>${bs(g.monto)}</b>${anul(g) ? '' : '<button class="link rojo ang">Anular</button>'}</span></li>`;
function pedirMotivo(titulo, texto) {
  return new Promise(res => {
    const d = document.createElement('dialog'); d.innerHTML = `<form method="dialog"><h2>${esc(titulo)}</h2><p>${esc(texto)}</p><label class="campo">Motivo<input id="pmot" autocomplete="off"></label><p class="error" id="perr" role="alert"></p>
      <div class="fila"><button value="no" class="sec" formnovalidate>Volver</button><button value="si" class="peligro" id="pok">Anular</button></div></form>`;
    document.body.appendChild(d); let hecho = false;
    d.querySelector('#pok').addEventListener('click', e => { e.preventDefault(); const m = d.querySelector('#pmot').value.trim(); if (m.length < 3) return (d.querySelector('#perr').textContent = 'Escriba el motivo de la anulación.'); hecho = true; d.close(); res(m); });
    d.addEventListener('close', () => { d.remove(); if (!hecho) res(null); }); d.showModal();
  });
}
async function anularGastoUI(id, g, despues) {
  const m = await pedirMotivo('Anular gasto', `${g.tipo} por ${bs(g.monto)}. El gasto queda registrado como anulado y su asiento se revierte.`); if (!m) return;
  try { await S.api.anularGasto(id, m); aviso('Gasto anulado.'); } catch (e) { aviso(e.message, 'error'); } despues();
}
async function gastoVista() {
  const v = $('#gastov');
  v.innerHTML = `<div class="panel"><div class="ph"><div><h1>Gastos</h1><p class="sub">Anote cada gasto del local cuando lo paga.</p></div></div>
    <section class="card"><div class="campo"><span class="et">Tipo de gasto</span>${chipsG('gtipo', TIPOS_GASTO, G.tipo)}</div>
      <label class="campo">Monto (Bs)<input id="gmonto" inputmode="decimal" autocomplete="off"></label>
      <div class="campo"><span class="et">De dónde salió el dinero</span>${chipsG('gmedio', MEDIOS_GASTO, G.medio)}</div>
      <div class="campo"><span class="et">Respaldo</span>${chipsG('gresp', RESP_GASTO, G.resp)}</div>
      <label class="campo">Detalle <span id="gdreq"></span><input id="gdet" autocomplete="off" placeholder="Ej.: bolsas, cinta, pasaje"></label>
      <p class="falta" id="gfalta"></p><button class="primario grande" id="greg" disabled>Registrar gasto</button></section>
    <section class="card"><h2>Gastos de hoy <span id="gtot"></span></h2><ul class="lst" id="glista"><li class="vacio">Cargando…</li></ul></section></div>`;
  for (const [id, k] of [['gtipo', 'tipo'], ['gmedio', 'medio'], ['gresp', 'resp']]) $('#' + id).addEventListener('click', e => { const b = e.target.closest('.chip'); if (!b) return; G[k] = b.dataset.v;
    if (k === 'tipo' && G.tipo === 'Comisión bancaria') { G.medio = 'Banco'; document.querySelectorAll('#gmedio .chip').forEach(c => c.classList.toggle('on', c.dataset.v === 'Banco')); }
    document.querySelectorAll('#' + id + ' .chip').forEach(c => c.classList.toggle('on', c === b)); gastoCheck(); });
  $('#gmonto').addEventListener('input', gastoCheck); $('#gdet').addEventListener('input', gastoCheck);
  $('#greg').addEventListener('click', gastoRegistrar);
  $('#glista').addEventListener('click', e => { if (!e.target.closest('.ang')) return; const id = Number(e.target.closest('li').dataset.id); anularGastoUI(id, S.gastosHoy.find(g => g.id === id), gastoLista); });
  gastoCheck(); gastoLista();
}
function gastoCheck() {
  const m = num($('#gmonto').value), det = $('#gdet').value.trim(), pide = ['Otro gasto', 'Compra menor'].includes(G.tipo);
  $('#gdreq').textContent = pide ? '(obligatorio)' : '(opcional)';
  const falta = !G.tipo ? 'Elija el tipo de gasto.' : !(m > 0) ? 'Anote el monto.' : G.tipo === 'Comisión bancaria' && G.medio !== 'Banco' ? 'La comisión bancaria sale del banco.' : pide && det.length < 3 ? 'Escriba en qué se gastó.' : '';
  $('#gfalta').textContent = falta; $('#greg').disabled = !!falta || G.enviando;
}
async function gastoLista() {
  let l; try { l = await S.api.gastos(S.api.hoy()); } catch (e) { return ($('#glista').innerHTML = `<li class="error">${esc(e.message)}</li>`); }
  if (!$('#glista')) return;
  const vig = l.filter(g => !anul(g)); $('#gtot').textContent = vig.length ? '· ' + bs(vig.reduce((a, g) => a + Number(g.monto), 0)) : '';
  S.gastosHoy = l; $('#glista').innerHTML = l.length ? l.map(filaGasto).join('') : '<li class="vacio">Todavía no hay gastos hoy</li>';
}

async function gastoRegistrar() {
  if (G.enviando) return; G.enviando = true; $('#greg').disabled = true;
  try { await S.api.registrarGasto({ tipo: G.tipo, monto: num($('#gmonto').value), medio: G.medio, respaldo: G.resp, detalle: $('#gdet').value.trim() });
    aviso(`Gasto registrado: ${G.tipo} ${bs(num($('#gmonto').value))}.`); G.tipo = ''; G.enviando = false; gastoVista(); }
  catch (e) { G.enviando = false; aviso(e.message, 'error'); gastoCheck(); }
}
/* el propietario revisa los gastos del mes y marca cuáles son deducibles */
async function gastosProp() {
  const v = $('#pv'); v.innerHTML = '<p class="vacio">Cargando…</p>';
  const hoy = S.api.hoy(); let l; try { l = await S.api.gastos(hoy.slice(0, 8) + '01'); } catch (e) { return (v.innerHTML = `<p class="error">${esc(e.message)}</p>`); }
  const vig = l.filter(g => !anul(g)), total = vig.reduce((a, g) => a + Number(g.monto), 0), sin = vig.filter(g => !g.deducible).length;
  v.innerHTML = `<div class="panel"><div class="ph"><div><h1>Gastos del mes</h1><p class="sub">${vig.length} gastos · ${bs(total)}${sin ? ' · <b>' + sin + ' sin marcar</b>' : ''}</p></div></div>
    <section class="card"><ul class="lst gl">${l.length ? l.map(g => `<li data-id="${g.id}" class="${anul(g) ? 'x' : ''}"><span>${esc(g.tipo)}${g.detalle ? ' · ' + esc(g.detalle) : ''} <small>${esc(g.fecha)} · ${esc(g.medio)} · ${esc(g.respaldo)}${anul(g) ? ' · ANULADO: ' + esc(g.motivo_anulacion || '') : ''}</small></span>
      <span class="ded"><b>${bs(g.monto)}</b>${anul(g) ? '' : `<button class="link rojo ang">Anular</button><select aria-label="Deducible">${['', 'Sí', 'No', 'Parcial'].map(o => `<option value="${o}" ${(g.deducible || '') === o ? 'selected' : ''}>${o || 'Deducible…'}</option>`).join('')}</select>`}</span></li>`).join('') : '<li class="vacio">No hay gastos este mes</li>'}</ul></section></div>`;
  v.querySelector('.gl').addEventListener('click', e => { if (!e.target.closest('.ang')) return; const id = Number(e.target.closest('li').dataset.id); anularGastoUI(id, l.find(g => g.id === id), gastosProp); });
  v.querySelector('.gl').addEventListener('change', async e => { const li = e.target.closest('li[data-id]'); if (!li) return;
    try { await S.api.marcarDeducible(Number(li.dataset.id), e.target.value || null); aviso('Guardado.'); } catch (err) { aviso(err.message, 'error'); } });
}

/* ---------- análisis: qué reponer y qué rebajar (propietario) ---------- */
const A = { sec: 'repo' };
async function analisisVista() {
  const v = $('#pv');
  v.innerHTML = `<div class="panel"><div class="ph"><div><h1>Análisis</h1><p class="sub" id="asub"></p></div></div>
    <div class="chips" id="asec" style="margin-bottom:12px"><button class="chip ${A.sec === 'repo' ? 'on' : ''}" data-s="repo">Qué reponer</button><button class="chip ${A.sec === 'reb' ? 'on' : ''}" data-s="reb">Qué rebajar</button></div><div id="ac"><p class="vacio">Cargando…</p></div></div>`;
  $('#asec').addEventListener('click', e => { const b = e.target.closest('.chip'); if (!b) return; A.sec = b.dataset.s; document.querySelectorAll('#asec .chip').forEach(c => c.classList.toggle('on', c === b)); analisisCargar(); });
  analisisCargar();
}
async function analisisCargar() {
  const c = $('#ac'); c.innerHTML = '<p class="vacio">Cargando…</p>';
  try { if (A.sec === 'repo') await reposicionVer(c); else await rebajasVer(c); } catch (e) { if ($('#ac')) $('#ac').innerHTML = `<p class="error">${esc(e.message)}</p>`; }
}
async function reposicionVer(c) {
  const [d] = await Promise.all([S.api.reposicion(), datosProp()]); if (!$('#asub')) return;
  $('#asub').textContent = `Demanda de los últimos ${d.ventana} días · meta: ${d.semanas_objetivo} semanas de venta en almacén`;
  const f = d.filas, ab = f.filter(x => x.prio !== 'C'), tot = ab.reduce((s, x) => s + x.sug, 0);
  c.innerHTML = !f.length ? '<section class="card"><p class="vacio">No hay nada que reponer: el stock cubre la demanda.</p></section>' :
    `<section class="card"><div class="ph"><div><b>${d.total} variantes por reponer</b>${d.total > f.length ? ` <small>(se muestran ${f.length})</small>` : ''}<br><small>A y B: ${ab.length} variantes, ${tot} pares</small></div><button class="primario" id="aprep" ${ab.length ? '' : 'disabled'}>Preparar compra (A y B)</button></div>
      <ul class="lst">${f.map(x => `<li><span><span class="tag">${esc(x.prio)}</span> <b>${esc(x.marca)} ${esc(x.codigo)}${x.letra ? ' [' + esc(x.letra) + ']' : ''}</b> ${esc(x.color)} <b>T${esc(x.talla)}</b><br><small>${x.estado === 'AGOTADO' ? '<b class="neg">Agotado</b>' : 'Quedan ' + x.stock} · vende ${Number(x.vel).toFixed(1)} por semana${x.stock > 0 ? ' · alcanza ' + x.cob_sem + ' sem' : ''}</small></span><b>Pedir ${x.sug}</b></li>`).join('')}</ul></section>
      <p class="et">Prioridad A: tallas que más se venden (70 % de las ventas); B: hasta el 90 %; C: el resto.</p>`;
  const bt = $('#aprep'); if (bt) bt.addEventListener('click', () => {
    for (const x of ab) { const ya = C.lineas.find(l => l.id === x.id); if (ya) ya.cantidad = Math.max(ya.cantidad, x.sug); else C.lineas.push({ id: x.id, cantidad: x.sug, costo: S.costo.get(x.id) ? Math.round(S.costo.get(x.id) * 100) / 100 : 0 }); }
    aviso(`${ab.length} variantes pasaron a la compra. Complete proveedor y costos.`); pestanaProp('compra'); });
}
async function rebajasVer(c) {
  const [r] = await Promise.all([S.api.rebajas(), datosProp()]); if (!$('#asub')) return;
  $('#asub').textContent = 'Modelos con stock y sin movimiento; el precio sugerido respeta el margen mínimo';
  const cap = r.reduce((s, x) => s + (Number(x.capital) || 0), 0), aplicables = x => x.sugerido > 0 && x.precio > 0 && x.sugerido < x.precio;
  c.innerHTML = !r.length ? '<section class="card"><p class="vacio">No hay modelos parados por ahora.</p></section>' :
    `<section class="card"><div class="ph"><div><b>${r.length} modelos parados</b><br><small>Capital inmovilizado: ${bs(cap)}</small></div><button class="primario" id="rapl" disabled>Aplicar marcados</button></div>
      <ul class="lst">${r.map((x, i) => `<li><span class="rb"><input type="checkbox" class="rk" data-i="${i}" ${aplicables(x) ? '' : 'disabled'} aria-label="Marcar"><span><b>${esc(x.marca)} ${esc(x.codigo)}${x.letra ? ' [' + esc(x.letra) + ']' : ''}</b> ${esc(x.descripcion || '')}<br><small>${x.stock} pares · ${x.dias} días sin movimiento · costo ${x.costo != null ? bs(x.costo) : '—'}${x.nota ? ' · ' + esc(x.nota) : ''}</small></span></span>
        <span class="ded"><b>${aplicables(x) ? bs(x.precio) + ' → ' + bs(x.sugerido) : bs(x.precio)}</b>${aplicables(x) ? `<small>−${Math.round(x.rebaja * 100)} %</small>` : ''}</span></li>`).join('')}</ul></section>`;
  const ck = () => ($('#rapl').disabled = !document.querySelector('.rk:checked'));
  c.addEventListener('change', e => { if (e.target.matches('.rk')) ck(); });
  $('#rapl').addEventListener('click', async () => {
    const cambios = []; document.querySelectorAll('.rk:checked').forEach(k => { const x = r[Number(k.dataset.i)]; for (const p of S.cat) if (p.marca === x.marca && p.codigo === x.codigo && p.letra === x.letra && p.precio) cambios.push({ producto_id: p.id, precio: x.sugerido }); });
    $('#rapl').disabled = true;
    try { const n = await S.api.cambiarPrecios(cambios, 'Rebaja por falta de movimiento'); aviso(`Rebaja aplicada: ${n} variantes con precio nuevo.`); await datosProp(true); analisisCargar(); } catch (e) { aviso(e.message, 'error'); ck(); } });
}

/* ---------- mercadería y precios (propietario) ---------- */
const RESPALDOS = ['Factura', 'Sin factura (retención)', 'Nota taller propio', 'Recibo'];
const IVA = 0.13;                                           // referencia para avisos; el costeo usa el parámetro de la base
const num = v => parseFloat(String(v ?? '').replace(',', '.')) || 0;
const C = { prov: '', resp: 'Factura', doc: '', medio: 'Efectivo', lineas: [], enviando: false };
async function datosProp(forzar) {
  if (S.propListo && !forzar) return;
  const [cat, medios, costos, marcas, provs] = await Promise.all([S.api.catalogo(), S.api.medios(), S.api.costos(), S.api.marcas(), S.api.proveedores()]);
  S.cat = cat; S.medios = [...medios.filter(m => m !== 'Crédito'), 'Crédito']; S.costo = new Map(costos.map(c => [c.producto_id, c.costo])); S.marcas = marcas; S.provs = provs; S.propListo = true;
}
const nomLin = l => l.nuevo ? `${l.nuevo.marca} ${l.nuevo.codigo}${l.nuevo.letra ? ' [' + l.nuevo.letra + ']' : ''} ${l.nuevo.color} T${l.nuevo.talla}` : nombre(prod(l.id));

async function compraVista() {
  const v = $('#pv'); v.innerHTML = '<p class="vacio">Cargando…</p>';
  try { await datosProp(); } catch (e) { return (v.innerHTML = `<p class="error">${esc(e.message)}</p>`); }
  v.innerHTML = `<div class="panel"><div class="ph"><div><h1>Ingreso de mercadería</h1><p class="sub">Anote lo que compró y lo que pagó por cada par.</p></div></div>
    <div class="vender">
      <section class="card"><h2>Productos</h2><input id="cq" type="search" placeholder="Código, modelo, color o talla  (ej. 4182 negro 37)" autocomplete="off" aria-label="Buscar producto"><div id="cres" class="res"></div>
        <p class="et" style="margin:12px 0 6px">¿Es un modelo que nunca tuvo?</p><button class="sec" id="cnuevo">+ Producto nuevo</button></section>
      <section class="card der"><h2>Esta compra</h2><div id="clin" class="res"></div>
        <label class="campo">Proveedor<input id="cprov" list="lprovs" autocomplete="off" value="${esc(C.prov)}"></label><datalist id="lprovs">${S.provs.map(p => `<option value="${esc(p)}">`).join('')}</datalist>
        <div class="campo"><span class="et">Respaldo</span><div class="chips" id="cresp">${RESPALDOS.map(r => `<button type="button" class="chip ${r === C.resp ? 'on' : ''}" data-v="${esc(r)}">${esc(r)}</button>`).join('')}</div></div>
        <label class="campo" id="cdocw">Número de factura<input id="cdoc" autocomplete="off" value="${esc(C.doc)}"></label>
        <div class="campo"><span class="et">Forma de pago</span><div class="chips" id="cmed">${S.medios.map(m => `<button type="button" class="chip ${m === C.medio ? 'on' : ''}" data-v="${esc(m)}">${esc(m)}</button>`).join('')}</div></div>
        <div class="barra"><div class="resumen"><div><span>Pares</span><b id="cpares">0</b></div><div class="total"><span>Total</span><b id="ctot">Bs 0</b></div></div>
          <p class="falta" id="cfalta"></p><button class="primario grande" id="creg" disabled>Registrar compra</button></div></section></div></div>`;
  $('#cq').addEventListener('input', compraBuscar);
  $('#cres').addEventListener('click', e => { const b = e.target.closest('button[data-id]'); if (!b) return; const id = Number(b.dataset.id);
    const ya = C.lineas.find(l => l.id === id); if (ya) ya.cantidad++; else C.lineas.push({ id, cantidad: 1, costo: S.costo.get(id) ? Math.round(S.costo.get(id) * 100) / 100 : 0 }); compraLineas(); });
  $('#clin').addEventListener('click', e => { const b = e.target.closest('.quitar'); if (b) { C.lineas.splice(Number(b.closest('[data-i]').dataset.i), 1); compraLineas(); } });
  $('#clin').addEventListener('input', e => { const f = e.target.closest('[data-i]'); if (!f) return; const l = C.lineas[Number(f.dataset.i)]; if (e.target.matches('.cn')) l.cantidad = Math.floor(num(e.target.value)); else l.costo = num(e.target.value); compraTotales(); });
  $('#cprov').addEventListener('input', e => { C.prov = e.target.value; compraTotales(); });
  $('#cdoc').addEventListener('input', e => { C.doc = e.target.value; compraTotales(); });
  for (const [id, k] of [['cresp', 'resp'], ['cmed', 'medio']]) $('#' + id).addEventListener('click', e => { const b = e.target.closest('.chip'); if (!b) return; C[k] = b.dataset.v; document.querySelectorAll('#' + id + ' .chip').forEach(c => c.classList.toggle('on', c === b)); compraTotales(); });
  $('#cnuevo').addEventListener('click', () => { for (const id of ['nmarca', 'ncod', 'nlet', 'ndes', 'ncol', 'ntal', 'ncos', 'npre']) $('#' + id).value = ''; $('#nerr').textContent = ''; $('#lmarcas').innerHTML = S.marcas.map(m => `<option value="${esc(m)}">`).join(''); $('#dlgn').showModal(); });
  $('#nok').addEventListener('click', e => { e.preventDefault(); nuevoProducto(); });
  $('#creg').addEventListener('click', compraRegistrar);
  compraBuscar(); compraLineas();
}
function compraBuscar() {
  const q = norm($('#cq').value).split(/\s+/).filter(Boolean);
  if (!q.length) return ($('#cres').innerHTML = '<p class="vacio">Escriba parte del código, el modelo, el color o la talla.</p>');
  let lista = S.cat.filter(p => { const txt = norm(`${p.marca} ${p.codigo} ${p.letra} ${p.descripcion} ${p.color}`); return q.every(t => txt.includes(t) || String(p.talla) === t); });
  const total = lista.length; lista = lista.sort((a, b) => String(a.codigo).localeCompare(String(b.codigo), 'es', { numeric: true }) || a.talla - b.talla).slice(0, 30);
  $('#cres').innerHTML = !lista.length ? '<p class="vacio">No hay productos así. Si es nuevo, use “Producto nuevo”.</p>' :
    lista.map(p => { const c = S.costo.get(p.id); return `<div class="prod"><div class="pi"><b>${esc(p.marca)} ${esc(p.codigo)}${p.letra ? ' [' + esc(p.letra) + ']' : ''}</b><span>${esc(p.descripcion)} · ${esc(p.color)} · <b>T${esc(p.talla)}</b></span></div>
      <div class="pp"><b>${p.stock} ${p.stock === 1 ? 'par' : 'pares'}</b><span class="stk">${c ? 'costo ' + bs(c) : 'sin costo'}</span></div><div class="pa"><button class="mas" data-id="${p.id}" aria-label="Agregar a la compra">+</button></div></div>`; }).join('') +
    (total > lista.length ? `<p class="vacio">Hay ${total - lista.length} más: afine la búsqueda.</p>` : '');
}
function compraLineas() {
  $('#clin').innerHTML = !C.lineas.length ? '<p class="vacio">Todavía no agregó productos. Búsquelos a la izquierda y toque +</p>' :
    C.lineas.map((l, i) => `<div class="lin lc" data-i="${i}"><div class="ln"><b>${esc(nomLin(l))}</b><span>${l.nuevo ? 'Producto nuevo' : 'En almacén: ' + prod(l.id).stock}</span></div>
      <label class="mini"><span>Pares</span><input class="cn" inputmode="numeric" value="${l.cantidad}" aria-label="Cantidad"></label>
      <label class="mini"><span>Costo c/u</span><input class="cc pr" inputmode="decimal" value="${l.costo || ''}" aria-label="Costo por par"></label><button class="quitar" aria-label="Quitar">×</button></div>`).join('');
  compraTotales();
}
function compraTotales() {
  const pares = C.lineas.reduce((s, l) => s + (l.cantidad > 0 ? l.cantidad : 0), 0), total = C.lineas.reduce((s, l) => s + (l.cantidad > 0 ? l.cantidad : 0) * (l.costo > 0 ? l.costo : 0), 0);
  $('#cpares').textContent = pares; $('#ctot').textContent = bs(total);
  $('#cdocw').hidden = C.resp !== 'Factura';
  const falta = !C.lineas.length ? 'Agregue al menos un producto.' : C.lineas.some(l => !(l.cantidad >= 1 && l.cantidad <= 1000)) ? 'Revise las cantidades (1 a 1000).' : C.lineas.some(l => !(l.costo > 0)) ? 'Falta el costo de algún producto.' :
    C.prov.trim().length < 2 ? 'Anote el proveedor.' : C.resp === 'Factura' && !C.doc.trim() ? 'Anote el número de factura.' : '';
  $('#cfalta').textContent = falta || (C.resp === 'Factura' ? 'Con factura, el sistema descuenta el IVA al calcular el costo.' : '');
  $('#creg').disabled = !!falta || C.enviando;
}
function nuevoProducto() {
  const marca = $('#nmarca').value.trim(), cod = $('#ncod').value.trim(), col = $('#ncol').value.trim(), costo = num($('#ncos').value), precio = num($('#npre').value);
  const err = m => ($('#nerr').textContent = m);
  if (marca.length < 2 || !cod || !col) return err('Marca, código y color son obligatorios.');
  const tallas = []; for (const t of $('#ntal').value.split(/[,;]+/).map(x => x.trim()).filter(Boolean)) {
    const [a, b] = t.split(/[:x*]/); const talla = num(a), cant = b === undefined ? 1 : Math.floor(num(b));
    if (!(talla >= 15 && talla <= 50) || !(cant >= 1 && cant <= 1000)) return err(`No entiendo “${t}”. Use talla:cantidad, por ejemplo 36:2, 37:3.`);
    tallas.push({ talla, cant });
  }
  if (!tallas.length) return err('Anote las tallas, por ejemplo 36:2, 37:3.');
  if (!(costo > 0)) return err('Anote el costo por par.');
  for (const t of tallas) {
    const nuevo = { marca, codigo: cod, letra: $('#nlet').value.trim(), descripcion: $('#ndes').value.trim(), color: col, talla: t.talla, precio: precio > 0 ? precio : null };
    const ya = C.lineas.find(l => l.nuevo && norm(nomLin(l)) === norm(nomLin({ nuevo })));
    if (ya) { ya.cantidad += t.cant; } else C.lineas.push({ nuevo, cantidad: t.cant, costo });
  }
  $('#dlgn').close(); compraLineas();
}
async function compraRegistrar() {
  if (C.enviando) return; C.enviando = true; $('#creg').disabled = true;
  try {
    const lineas = C.lineas.map(l => l.nuevo ? { nuevo: l.nuevo, cantidad: l.cantidad, costo: l.costo } : { producto_id: l.id, cantidad: l.cantidad, costo: l.costo });
    const r = await S.api.comprar({ proveedor: C.prov.trim(), respaldo: C.resp, nroDoc: C.resp === 'Factura' ? C.doc.trim() : '', medio: C.medio, lineas });
    aviso(`Compra registrada: ${r.pares} pares, ${bs(r.total)}${r.productos_nuevos ? ' · ' + r.productos_nuevos + ' productos nuevos' : ''}.`);
    Object.assign(C, { doc: '', lineas: [] }); C.enviando = false; await datosProp(true); if ($('#ptabs .on')?.dataset.t === 'compra') compraVista();
  } catch (e) { C.enviando = false; aviso(e.message, 'error'); compraTotales(); }
}

/* precios: se cambian por modelo (todas las tallas) y, si se quiere, solo por color */
async function preciosVista() {
  const v = $('#pv'); v.innerHTML = '<p class="vacio">Cargando…</p>';
  try { await datosProp(); } catch (e) { return (v.innerHTML = `<p class="error">${esc(e.message)}</p>`); }
  v.innerHTML = `<div class="panel"><div class="ph"><div><h1>Precios</h1><p class="sub">Los cambios valen para las ventas nuevas; las ya hechas no cambian.</p></div></div>
    <section class="card"><input id="pq" type="search" placeholder="Código, modelo o marca  (ej. 4182 o Vizzano)" autocomplete="off" aria-label="Buscar modelo"><div id="pres" class="res"></div></section></div>`;
  $('#pq').addEventListener('input', preciosLista);
  $('#pres').addEventListener('click', e => { const b = e.target.closest('button[data-k]'); if (b) precioAbrir(b.dataset.k); });
  const d = $('#dlgp'); d.onclose = null;
  $('#pgc').onclick = e => { const b = e.target.closest('.chip'); if (!b) return; b.classList.toggle('on'); precioCalc(); };
  $('#pgp').oninput = precioCalc;
  $('#pgok').onclick = e => { e.preventDefault(); precioGuardar(); };
  preciosLista();
}
const modelos = () => { const m = new Map(); for (const p of S.cat) { const k = [p.marca, p.codigo, p.letra].join('|'); if (!m.has(k)) m.set(k, { k, marca: p.marca, codigo: p.codigo, letra: p.letra, descripcion: p.descripcion, vars: [] }); m.get(k).vars.push(p); } return [...m.values()]; };
function rangoPrecio(vars) { const ps = vars.map(p => p.precio).filter(Boolean); if (!ps.length) return '<b class="neg">sin precio</b>'; const a = Math.min(...ps), b = Math.max(...ps); return `<b>${a === b ? bs(a) : bs(a) + ' – ' + bs(b)}</b>`; }
function preciosLista() {
  const q = norm($('#pq').value).split(/\s+/).filter(Boolean);
  let lista = modelos().filter(m => { const t = norm(`${m.marca} ${m.codigo} ${m.letra} ${m.descripcion}`); return q.every(x => t.includes(x)); });
  const total = lista.length;
  lista.sort((a, b) => (b.vars.some(p => !p.precio) - a.vars.some(p => !p.precio)) || String(a.codigo).localeCompare(String(b.codigo), 'es', { numeric: true }));
  lista = lista.slice(0, 40);
  $('#pres').innerHTML = !lista.length ? '<p class="vacio">No hay modelos con esa búsqueda.</p>' : lista.map(m => { const st = m.vars.reduce((s, p) => s + p.stock, 0), sin = m.vars.filter(p => !p.precio).length;
    return `<div class="prod"><div class="pi"><b>${esc(m.marca)} ${esc(m.codigo)}${m.letra ? ' [' + esc(m.letra) + ']' : ''}</b><span>${esc(m.descripcion)} · ${m.vars.length} variantes · ${st} pares${sin ? ' · <b class="neg">' + sin + ' sin precio</b>' : ''}</span></div>
      <div class="pp">${rangoPrecio(m.vars)}</div><div class="pa"><button class="sec" data-k="${esc(m.k)}">Cambiar</button></div></div>`; }).join('') + (total > lista.length ? `<p class="vacio">Hay ${total - lista.length} más: afine la búsqueda.</p>` : '');
}
function precioAbrir(k) {
  const m = modelos().find(x => x.k === k); if (!m) return; S.pm = m;
  const colores = [...new Set(m.vars.map(p => p.color))].sort();
  $('#pgt').textContent = `${m.marca} ${m.codigo}${m.letra ? ' [' + m.letra + ']' : ''}`; $('#pgs').textContent = m.descripcion;
  $('#pgc').innerHTML = colores.map(c => { const ps = m.vars.filter(p => p.color === c); return `<button type="button" class="chip on" data-c="${esc(c)}">${esc(c)} <small>${rangoPrecio(ps).replace(/<[^>]+>/g, '')}</small></button>`; }).join('');
  const ps = m.vars.map(p => p.precio).filter(Boolean); $('#pgp').value = ps.length ? String(Math.max(...ps)) : ''; $('#pgn').value = ''; $('#pge').textContent = ''; precioCalc(); $('#dlgp').showModal();
}
const preciosSel = () => { const cs = [...document.querySelectorAll('#pgc .chip.on')].map(b => b.dataset.c); return S.pm.vars.filter(p => cs.includes(p.color)); };
function precioCalc() {
  const sel = preciosSel(), pr = num($('#pgp').value), costos = sel.map(p => S.costo.get(p.id)).filter(Boolean);
  let t = `${sel.length} variantes seleccionadas.`;
  if (pr > 0 && costos.length) { const c = costos.reduce((a, b) => a + b, 0) / costos.length, neto = pr * (1 - IVA), g = neto - c;
    t += ` Costo promedio ${bs(c)} · ganancia por par ${bs(g)} (${Math.round(g / neto * 100)}% del precio sin IVA).${g < 0 ? ' ¡Ojo: queda por debajo del costo!' : ''}`; }
  else if (pr > 0) t += ' No hay costo registrado para comparar.';
  $('#pgv').textContent = t; $('#pgok').disabled = !sel.length || !(pr > 0);
}
async function precioGuardar() {
  const sel = preciosSel(), pr = Math.round(num($('#pgp').value) * 100) / 100;
  if (!sel.length || !(pr > 0)) return;
  $('#pgok').disabled = true;
  try {
    const n = await S.api.cambiarPrecios(sel.map(p => ({ producto_id: p.id, precio: pr })), $('#pgn').value.trim());
    $('#dlgp').close(); aviso(n ? `Precio actualizado en ${n} ${n === 1 ? 'variante' : 'variantes'}.` : 'Ya tenían ese precio: no hubo cambios.');
    await datosProp(true); if ($('#pq')) preciosLista();
  } catch (e) { $('#pge').textContent = e.message; $('#pgok').disabled = false; }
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
    <nav class="tabs" role="tablist"><button data-tab="vender" class="on" role="tab">Vender</button><button data-tab="hoy" role="tab">Hoy</button><button data-tab="gasto" role="tab">Gastos</button></nav>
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
     <section id="gastov" class="vista" hidden></section>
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
  $('#vender').hidden = t !== 'vender'; $('#hoyv').hidden = t !== 'hoy'; $('#gastov').hidden = t !== 'gasto';
  if (t === 'hoy') hoy(); else if (t === 'gasto') gastoVista(); else $('#q').focus();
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
