const ICONS = {
  play:'<polygon points="6 4 19 12 6 20 6 4"/>',
  trash:'<path d="M3 6h18M19 6l-1 14a2 2 0 0 1-2 2H8a2 2 0 0 1-2-2L5 6m3 0V4a2 2 0 0 1 2-2h4a2 2 0 0 1 2 2v2"/>',
  cash:'<line x1="12" x2="12" y1="2" y2="22"/><path d="M17 5H9.5a3.5 3.5 0 0 0 0 7h5a3.5 3.5 0 0 1 0 7H6"/>',
  bank:'<line x1="3" x2="21" y1="22" y2="22"/><line x1="6" x2="6" y1="18" y2="11"/><line x1="10" x2="10" y1="18" y2="11"/><line x1="14" x2="14" y1="18" y2="11"/><line x1="18" x2="18" y1="18" y2="11"/><polygon points="12 2 20 7 4 7"/>',
  job:'<rect width="20" height="14" x="2" y="7" rx="2"/><path d="M16 21V5a2 2 0 0 0-2-2h-4a2 2 0 0 0-2 2v16"/>',
  clock:'<circle cx="12" cy="12" r="10"/><polyline points="12 6 12 12 16 14"/>',
  eye:'<path d="M2 12s3-7 10-7 10 7 10 7-3 7-10 7-10-7-10-7z"/><circle cx="12" cy="12" r="3"/>',
  lock:'<rect width="18" height="11" x="3" y="11" rx="2"/><path d="M7 11V7a5 5 0 0 1 10 0v4"/>',
  sparkles:'<path d="M12 3l1.9 4.6L18.5 9.5l-4.6 1.9L12 16l-1.9-4.6L5.5 9.5l4.6-1.9z"/><path d="M19 14l.7 1.8 1.8.7-1.8.7-.7 1.8-.7-1.8-1.8-.7 1.8-.7z"/>',
  loader:'<path d="M21 12a9 9 0 1 1-6.219-8.56"/>',
  userPlus:'<path d="M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2"/><circle cx="9" cy="7" r="4"/><line x1="19" x2="19" y1="8" y2="14"/><line x1="22" x2="16" y1="11" y2="11"/>',
  check:'<polyline points="20 6 9 17 4 12"/>',
};
function ic(n){ return '<svg viewBox="0 0 24 24" aria-hidden="true" focusable="false">'+(ICONS[n]||'')+'</svg>'; }

const isGame = typeof GetParentResourceName !== 'undefined';
let uiSession = 0;
async function post(name, data){
  if(!isGame) return {};
  const payload = Object.assign({}, data || {}, { session: uiSession });
  try{ const r = await fetch('https://'+GetParentResourceName()+'/'+name, {method:'POST', headers:{'Content-Type':'application/json; charset=UTF-8'}, body:JSON.stringify(payload)}); return await r.json().catch(()=>({})); }catch(e){ return {}; }
}

const VPITCH = { 'rose-hot':1.0,'lilac':0.92,'mint':1.12,'butter':1.06,'sky':1.18,'peach':0.97 };
const DEFAULT_VIBES = ['rose-hot','lilac','mint','butter','sky','peach'];
const EMBLEMS = { flower:'✿', heart:'♥', star:'★', moon:'☾', sparkle:'✦' };

let DICT = {};
const T = (k) => (DICT[k] != null ? DICT[k] : k);
const $ = (s) => document.querySelector(s);
const $$ = (s) => document.querySelectorAll(s);
const reducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)');
let localeGeneration = 0;
let localePromise = Promise.resolve();
let queuedData = null;
let queuedError = null;

async function loadLang(l, generation){
  const selected = l === 'en' ? 'en' : 'es';
  let effective = selected;
  let dictionary = {};
  try{
    const r = await fetch(selected + '.json');
    if(!r.ok) throw new Error('locale');
    dictionary = await r.json();
  }catch(e){
    if(selected !== 'en'){
      try{
        const fallback = await fetch('en.json');
        if(!fallback.ok) throw new Error('locale');
        dictionary = await fallback.json();
        effective = 'en';
      }catch(fallbackError){
        dictionary = {};
      }
    }
  }
  if(generation !== localeGeneration) return false;
  document.documentElement.lang = effective;
  DICT = dictionary;
  applyI18n();
  return true;
}
function applyI18n(){
  $$('[data-i18n]').forEach((e) => { const k = e.dataset.i18n; if(!e.dataset.dynamic && DICT[k] != null && e.children.length === 0) e.textContent = DICT[k]; });
  $$('[data-i18n-aria-label]').forEach((e) => { const k = e.dataset.i18nAriaLabel; if(DICT[k] != null) e.setAttribute('aria-label', DICT[k]); });
  $$('[data-ic]').forEach((e) => { if(!e.dataset.done){ e.innerHTML = ic(e.dataset.ic); e.dataset.done = '1'; } });
}

let state = {
  chars: [], allowed: 0, hardMax: 8, storeUrl: '', deleteMode: 'peel',
  create: {}, allowDelete: true, vibes: DEFAULT_VIBES, emblems: Object.keys(EMBLEMS),
};
let focusIdx = -1, busy = false;
let form = { gender: 0, vibe: 'rose-hot', emblem: 'flower' };
let closeTimer = null;
let modalReturnFocus = null;

function normalizeList(value, fallback, known){
  if(!Array.isArray(value)) return fallback.slice();
  const result = [];
  value.forEach((item) => {
    if(typeof item === 'string' && known.includes(item) && !result.includes(item)) result.push(item);
  });
  return result.length ? result : fallback.slice();
}

function normalizeVibe(value){
  return state.vibes.includes(value) && DEFAULT_VIBES.includes(value) ? value : (state.vibes[0] || DEFAULT_VIBES[0]);
}
function vibeColor(value){ return 'var(--vibe-' + normalizeVibe(value) + ')'; }

function safeStoreUrl(value){
  if(typeof value !== 'string' || !value.trim()) return '';
  try{
    const url = new URL(value.trim());
    if((url.protocol !== 'https:' && url.protocol !== 'http:') || url.username || url.password) return '';
    return url.href;
  }catch(e){
    return '';
  }
}

function money(n){ return n == null ? '-' : ('$' + Number(n).toLocaleString('en-US')); }
function compactTime(sec){
  sec = Number(sec) || 0;
  if(sec < 60) return sec + 's';
  if(sec < 3600) return Math.floor(sec / 60) + 'm';
  if(sec < 86400) return Math.floor(sec / 3600) + 'h';
  return Math.floor(sec / 86400) + 'd';
}
function relSeen(ts){
  if(!ts) return T('never');
  const now = Math.floor(nowSec());
  const d = now - Number(ts);
  if(d < 45) return T('now');
  return compactTime(d);
}
let _seed = 1700000000;
function nowSec(){ return isGame ? (Date.now() / 1000) : _seed; }

function slotAt(slot){ return state.chars.find((c) => c.slot === slot); }

function chip(icon, val){
  const s = document.createElement('span');
  s.className = 'chip';
  s.innerHTML = '<span class="ic">' + ic(icon) + '</span>';
  const v = document.createElement('span');
  v.textContent = val;
  s.appendChild(v);
  return s;
}

function portEl(inner){
  const port = document.createElement('div');
  port.className = 'port';
  const fill = document.createElement('div');
  fill.className = 'fill';
  if(typeof inner === 'string') fill.innerHTML = inner; else if(inner) fill.appendChild(inner);
  port.appendChild(fill);
  return port;
}

function buildCard(slot){
  const c = slotAt(slot);
  const locked = !c && (slot > state.allowed || state.chars.length >= state.allowed);
  const card = document.createElement(locked ? 'div' : 'button');
  if(!locked) card.type = 'button';
  card.className = 'card';
  card.dataset.slot = slot;

  if(locked){
    card.className = 'card locked';
    card.dataset.locked = '1';
    card.setAttribute('role', 'group');
    if(!state.storeUrl) card.setAttribute('aria-disabled', 'true');
    card.setAttribute('aria-label', T('locked'));
    card.appendChild(portEl('<span class="lk">' + ic('lock') + '</span>'));
    const meta = document.createElement('div'); meta.className = 'meta';
    const nm = document.createElement('div'); nm.className = 'nm'; nm.textContent = T('locked');
    meta.appendChild(nm);
    if(state.storeUrl){
      const buy = document.createElement('button');
      buy.type = 'button'; buy.className = 'buy'; buy.textContent = T('buySlot');
      buy.onclick = (e) => {
        e.stopPropagation(); Sfx.select();
        if(isGame && state.storeUrl && typeof window.invokeNative !== 'undefined'){ window.invokeNative('openUrl', state.storeUrl); }
        else if(!isGame && state.storeUrl){ window.open(state.storeUrl, '_blank', 'noopener,noreferrer'); }
        post('buySlot');
      };
      meta.appendChild(buy);
    }
    card.appendChild(meta);
    return card;
  }

  if(!c){
    card.className = 'card empty';
    card.dataset.empty = '1';
    card.setAttribute('aria-label', T('empty') + '. ' + T('emptyHint'));
    card.appendChild(portEl('<span class="plus">' + ic('userPlus') + '</span>'));
    const meta = document.createElement('div'); meta.className = 'meta';
    const nm = document.createElement('div'); nm.className = 'nm'; nm.textContent = T('empty');
    const sub = document.createElement('div'); sub.className = 'badge';
    sub.style.background = 'var(--rose-soft)'; sub.style.color = 'var(--rose)';
    sub.textContent = T('emptyHint');
    meta.appendChild(nm); meta.appendChild(sub);
    card.appendChild(meta);
    return card;
  }

  const vibe = normalizeVibe(c.vibe);
  card.classList.add('vibe-' + vibe);
  if(c.disabled){
    card.classList.add('locked', 'disabled-char');
    card.dataset.locked = '1';
    card.setAttribute('aria-disabled', 'true');
    card.disabled = true;
  }
  const initial = (c.firstname || c.name || '?').trim().charAt(0).toUpperCase() || '?';
  let port;
  if(c.portrait){ const img = document.createElement('img'); img.src = c.portrait; img.alt = ''; port = portEl(img); }
  else { const pi = document.createElement('span'); pi.className = 'pi'; pi.textContent = initial; port = portEl(pi); }
  const dot = document.createElement('span'); dot.className = 'dot'; port.appendChild(dot);
  card.appendChild(port);

  const meta = document.createElement('div'); meta.className = 'meta';
  const nm = document.createElement('div'); nm.className = 'nm';
  nm.textContent = ((c.firstname || '') + ' ' + (c.lastname || '')).trim() || c.name || '?';
  const badge = document.createElement('div'); badge.className = 'badge';
  badge.textContent = c.disabled ? T('disabled') : (c.job || T('unemployed'));
  const chips = document.createElement('div'); chips.className = 'chips';
  chips.appendChild(chip('cash', money(c.cash)));
  chips.appendChild(chip('bank', money(c.bank)));
  if(c.playtime != null) chips.appendChild(chip('clock', compactTime(c.playtime)));
  if(c.last_seen != null) chips.appendChild(chip('eye', relSeen(c.last_seen)));
  meta.appendChild(nm); meta.appendChild(badge); meta.appendChild(chips);
  card.appendChild(meta);
  card.setAttribute('aria-label', nm.textContent + '. ' + badge.textContent);

  const pill = document.createElement('div'); pill.className = 'act-pill';
  pill.innerHTML = '<span class="ic">' + ic('check') + '</span>';
  const pv = document.createElement('span'); pv.textContent = T('active'); pill.appendChild(pv);
  card.appendChild(pill);
  return card;
}

function render(){
  const roster = $('#roster');
  roster.innerHTML = '';
  const highestOccupied = state.chars.reduce((highest, c) => Math.max(highest, Number(c.slot) || 0), 0);
  const total = Math.min(state.hardMax, Math.max(Math.floor(state.allowed), highestOccupied, 0));
  let purchaseShown = false;
  for(let s = 1; s <= total; s++){
    const card = buildCard(s);
    if(card.querySelector('.buy')){
      if(purchaseShown){
        card.querySelector('.buy').remove();
        card.setAttribute('aria-disabled', 'true');
      }
      else purchaseShown = true;
    }
    if(!reducedMotion.matches) card.style.animationDelay = (0.04 * s) + 's';
    if(card.matches('button.card')) card.onclick = () => onCardClick(s, card);
    roster.appendChild(card);
  }
  if(!purchaseShown && state.storeUrl && state.allowed < state.hardMax && total < state.hardMax){
    const card = buildCard(total + 1);
    if(!reducedMotion.matches) card.style.animationDelay = (0.04 * (total + 1)) + 's';
    roster.appendChild(card);
  }
  $('#slots').textContent = state.chars.length + ' / ' + state.allowed;
  $('#slots').setAttribute('aria-label', T('slots') + ': ' + state.chars.length + ' / ' + state.allowed);
  const firstEnabled = state.chars.find((c) => !c.disabled);
  let emptySlot = null;
  for(let slot = 1; slot <= total; slot++){
    if(!slotAt(slot)){ emptySlot = slot; break; }
  }
  const f = firstEnabled ? firstEnabled.slot : (emptySlot || (state.chars.length ? state.chars[0].slot : 1));
  setFocus(f, true);
  const fc = slotAt(f);
  if(fc && !fc.disabled && isGame) post('focus', { slot: f, key: fc.key, vibe: fc.vibe });
}

function cardEl(slot){ return $('#roster .card[data-slot="' + slot + '"]'); }

function setFocus(slot, silent){
  focusIdx = slot;
  $$('#roster .card').forEach((card) => {
    const selected = Number(card.dataset.slot) === slot;
    card.classList.toggle('on', selected);
    if(selected) card.setAttribute('aria-current', 'true'); else card.removeAttribute('aria-current');
  });
  const el = cardEl(slot);
  const c = slotAt(slot);
  const vibe = normalizeVibe(c && c.vibe);
  $('#stage').style.setProperty('--v', vibeColor(vibe));
  const canPlay = !!c && !c.disabled;
  $('#btnPlay').disabled = !canPlay;
  $('#btnDel').disabled = !canPlay || !state.allowDelete;
  if(el && el.scrollIntoView) el.scrollIntoView({ block: 'nearest' });
  if(!silent){
    if(el && el.focus) el.focus({ preventScroll: true });
    Sfx.move();
    if(c && !c.disabled && isGame) post('focus', { slot: slot, key: c.key, vibe: vibe });
  }
}

function onCardClick(slot, el){
  if(el.dataset.locked) return;
  if(el.dataset.empty){ setFocus(slot, true); openCreate(slot); return; }
  if(slot === focusIdx){ play(); return; }
  setFocus(slot);
}

function play(){
  const c = slotAt(focusIdx);
  if(!c || c.disabled || busy) return;
  busy = true;
  const vibe = normalizeVibe(c.vibe);
  Sfx.confirm(VPITCH[vibe] || 1);
  post('select', { slot: c.slot, key: c.key });
}

let deleteHoldTimer = null;
let deleteTarget = null;

function modalElement(name){
  return name === 'creating' ? $('#createModal') : $('#deleteModal');
}

function setPanelAvailable(available){
  if(available) $('#panel').removeAttribute('aria-hidden'); else $('#panel').setAttribute('aria-hidden', 'true');
  $('#panel').inert = !available;
}

function setModalVisibility(name, visible){
  const modal = modalElement(name);
  modal.setAttribute('aria-hidden', visible ? 'false' : 'true');
  if(visible){
    setPanelAvailable(false);
  }else if(!document.body.classList.contains(name === 'creating' ? 'deleting' : 'creating') && !document.body.classList.contains('loading') && !document.body.classList.contains('errored')){
    setPanelAvailable(true);
  }
}

function closeModal(name, restore = true){
  document.body.classList.remove(name);
  setModalVisibility(name, false);
  clearDeleteHold();
  if(name === 'deleting') deleteTarget = null;
  if(restore && modalReturnFocus && modalReturnFocus.focus) modalReturnFocus.focus({ preventScroll: true });
  modalReturnFocus = null;
}

function clearDeleteHold(){
  clearTimeout(deleteHoldTimer);
  deleteHoldTimer = null;
  $('#delConfirm').classList.remove('holding');
  $('#delConfirm').setAttribute('aria-busy', 'false');
}

function askDelete(){
  const c = slotAt(focusIdx);
  if(!c || c.disabled || state.allowDelete === false) return;
  Sfx.warn();
  $('#delTitle').textContent = (T('deleteTitle') || 'Delete %s').replace('%s', ((c.firstname || '') + ' ' + (c.lastname || '')).trim() || c.name || '?');
  $('#delConfirmText').textContent = T(state.deleteMode === 'peel' ? 'deleteHold' : 'confirm');
  $('#deleteModal').dataset.mode = state.deleteMode;
  $('#delConfirm').setAttribute('aria-busy', 'false');
  deleteTarget = { slot: c.slot, key: c.key };
  modalReturnFocus = document.activeElement;
  document.body.classList.add('deleting');
  setModalVisibility('deleting', true);
  setTimeout(() => $('#delCancel').focus(), 0);
}
function doDelete(){
  const target = deleteTarget;
  const c = target && slotAt(target.slot);
  if(!target || !c || c.disabled || c.key !== target.key || busy) return;
  const mode = state.deleteMode;
  closeModal('deleting', false);
  busy = true;
  if(mode === 'peel') Sfx.peel(); else Sfx.warn();
  post('delete', target);
}

function beginDeleteHold(e){
  if(state.deleteMode !== 'peel' || busy) return;
  if(e.type === 'keydown' && e.key !== 'Enter' && e.key !== ' ') return;
  if(e.type === 'pointerdown' && e.button !== 0) return;
  e.preventDefault();
  e.currentTarget.focus({ preventScroll: true });
  if(deleteHoldTimer) return;
  $('#delConfirm').classList.add('holding');
  $('#delConfirm').setAttribute('aria-busy', 'true');
  deleteHoldTimer = setTimeout(() => {
    deleteHoldTimer = null;
    doDelete();
  }, 900);
}

function endDeleteHold(e){
  if(state.deleteMode !== 'peel') return;
  if(e && e.type === 'keyup' && e.key !== 'Enter' && e.key !== ' ') return;
  if(e) e.preventDefault();
  clearDeleteHold();
}

let createSlot = 1;
function openCreate(slot){
  createSlot = slot;
  form = { gender: 0, vibe: state.vibes[0] || 'rose-hot', emblem: state.emblems[0] || 'flower' };
  $('#fFirst').value = ''; $('#fLast').value = ''; $('#fDob').value = ''; $('#fNat').value = '';
  const minName = Number(state.create.minNameLength) || 2;
  const maxName = Number(state.create.maxNameLength) || 24;
  $('#fFirst').minLength = minName; $('#fFirst').maxLength = maxName;
  $('#fLast').minLength = minName; $('#fLast').maxLength = maxName;
  const askDob = state.create.askDateOfBirth !== false;
  const askNat = state.create.askNationality !== false;
  $('#fldDob').hidden = !askDob;
  $('#fldNat').hidden = !askNat;
  $('#fDob').required = askDob;
  $('#fNat').required = askNat;
  $('#fDob').min = '1900-01-01';
  $('#fDob').max = new Date().toISOString().slice(0, 10);
  $$('#fGender button').forEach((button) => {
    const selected = button.dataset.v === '0';
    button.classList.toggle('on', selected);
    button.setAttribute('aria-pressed', selected ? 'true' : 'false');
  });
  buildPickers();
  modalReturnFocus = document.activeElement;
  document.body.classList.add('creating');
  setModalVisibility('creating', true);
  Sfx.open();
  setTimeout(() => $('#fFirst').focus(), 60);
}
function pickerName(value){ return value.replace(/-/g, ' ').replace(/\b\w/g, (letter) => letter.toUpperCase()); }
function buildPickers(){
  const vb = $('#fVibe'); vb.innerHTML = '';
  state.vibes.forEach((v) => {
    const el = document.createElement('button');
    el.type = 'button';
    el.className = 'vc' + (v === form.vibe ? ' on' : '');
    el.style.setProperty('--vc', vibeColor(v));
    el.setAttribute('aria-label', T('vibe') + ': ' + pickerName(v));
    el.setAttribute('aria-pressed', v === form.vibe ? 'true' : 'false');
    el.onclick = () => {
      form.vibe = v;
      $$('#fVibe .vc').forEach((button) => {
        const selected = button === el;
        button.classList.toggle('on', selected);
        button.setAttribute('aria-pressed', selected ? 'true' : 'false');
      });
      Sfx.move();
      previewVibe(v);
    };
    vb.appendChild(el);
  });
  const eb = $('#fEmblem'); eb.innerHTML = '';
  state.emblems.forEach((k) => {
    const el = document.createElement('button');
    el.type = 'button';
    el.className = 'ec' + (k === form.emblem ? ' on' : '');
    el.textContent = EMBLEMS[k];
    el.setAttribute('aria-label', T('emblem') + ': ' + pickerName(k));
    el.setAttribute('aria-pressed', k === form.emblem ? 'true' : 'false');
    el.onclick = () => {
      form.emblem = k;
      $$('#fEmblem .ec').forEach((button) => {
        const selected = button === el;
        button.classList.toggle('on', selected);
        button.setAttribute('aria-pressed', selected ? 'true' : 'false');
      });
      Sfx.move();
    };
    eb.appendChild(el);
  });
}
function previewVibe(v){ $('#stage').style.setProperty('--v', vibeColor(v)); }
function validDate(value){
  if(!/^\d{4}-\d{2}-\d{2}$/.test(value)) return false;
  const parts = value.split('-').map(Number);
  const date = new Date(Date.UTC(parts[0], parts[1] - 1, parts[2]));
  const today = new Date().toISOString().slice(0, 10);
  return parts[0] >= 1900 && value <= today && date.getUTCFullYear() === parts[0]
    && date.getUTCMonth() === parts[1] - 1 && date.getUTCDate() === parts[2];
}
function submitCreate(e){
  e.preventDefault();
  if(busy) return;
  const first = $('#fFirst').value.trim(), last = $('#fLast').value.trim();
  const minName = Number(state.create.minNameLength) || 2;
  const maxName = Number(state.create.maxNameLength) || 24;
  if(first.length < minName || first.length > maxName || last.length < minName || last.length > maxName){ Sfx.warn(); shake($('#createSheet')); return; }
  if(state.create.askDateOfBirth !== false && !validDate($('#fDob').value.trim())){ Sfx.warn(); shake($('#createSheet')); $('#fDob').focus(); return; }
  if(state.create.askNationality !== false && !$('#fNat').value.trim()){ Sfx.warn(); shake($('#createSheet')); return; }
  busy = true;
  Sfx.create();
  post('create', {
    slot: createSlot, firstname: first, lastname: last,
    gender: form.gender, dob: $('#fDob').value.trim(), nationality: $('#fNat').value.trim(),
    vibe: form.vibe, emblem: form.emblem,
  });
}
function shake(el){
  if(reducedMotion.matches) return;
  el.style.animation = 'none';
  void el.offsetWidth;
  el.style.animation = 'sheetIn .3s var(--pop)';
}

let toastT = null;
function toast(msg){
  const el = $('#toast');
  el.innerHTML = '<span class="spark">' + ic('sparkles') + '</span>';
  const t = document.createElement('span'); t.textContent = msg; el.appendChild(t);
  void el.offsetWidth; el.classList.add('on');
  clearTimeout(toastT); toastT = setTimeout(() => el.classList.remove('on'), 2200);
}

document.addEventListener('mouseover', (e) => {
  const el = e.target.closest('.card,.act,.mini,.vc,.ec,.seg button,.buy');
  if(el && el !== lastHover){ lastHover = el; Sfx.hover(); }
});
let lastHover = null;
document.addEventListener('keydown', (e) => {
  if(document.body.classList.contains('hidden')) return;
  if(document.body.classList.contains('creating')){
    if(e.key === 'Escape'){ e.preventDefault(); closeModal('creating'); setFocus(focusIdx, true); Sfx.move(); }
    else if(e.key === 'Tab') trapFocus(e, $('#createModal'));
    return;
  }
  if(document.body.classList.contains('deleting')){
    if(e.key === 'Escape'){ e.preventDefault(); closeModal('deleting'); }
    else if(e.key === 'Tab') trapFocus(e, $('#deleteModal'));
    return;
  }
  if(document.body.classList.contains('loading') || document.body.classList.contains('errored')) return;
  const slots = Array.from($$('#roster button.card:not(:disabled)')).map((el) => Number(el.dataset.slot));
  const i = slots.indexOf(focusIdx);
  if(e.key === 'ArrowDown' || e.key === 'ArrowRight'){ e.preventDefault(); if(i < slots.length - 1) setFocus(slots[i + 1]); }
  else if(e.key === 'ArrowUp' || e.key === 'ArrowLeft'){ e.preventDefault(); if(i > 0) setFocus(slots[i - 1]); }
  else if(e.key === 'Delete'){ e.preventDefault(); if(slotAt(focusIdx)) askDelete(); }
});

let pedDrag = null, rotAccum = 0, rotRAF = 0;
function flushRot(){ rotRAF = 0; if(Math.abs(rotAccum) > 0.4) post('rotate', { delta: rotAccum * 0.45 }); rotAccum = 0; }
document.addEventListener('mousedown', (e) => {
  if(document.body.classList.contains('hidden')) return;
  if(e.target.closest('.panel, .modal, .toast, .state')) return;
  pedDrag = { x: e.clientX };
});
document.addEventListener('mousemove', (e) => {
  if(!pedDrag) return;
  rotAccum += e.clientX - pedDrag.x; pedDrag.x = e.clientX;
  if(!rotRAF) rotRAF = requestAnimationFrame(flushRot);
});
document.addEventListener('mouseup', () => { pedDrag = null; if(rotRAF){ cancelAnimationFrame(rotRAF); rotRAF = 0; } rotAccum = 0; });

function trapFocus(e, modal){
  const items = Array.from(modal.querySelectorAll('button:not(:disabled),input:not(:disabled),textarea:not(:disabled),[tabindex]:not([tabindex="-1"])'))
    .filter((item) => !item.closest('[hidden]'));
  if(!items.length) return;
  const first = items[0], last = items[items.length - 1];
  if(e.shiftKey && document.activeElement === first){ e.preventDefault(); last.focus(); }
  else if(!e.shiftKey && document.activeElement === last){ e.preventDefault(); first.focus(); }
}

$('#btnPlay').onclick = play;
$('#btnDel').onclick = () => { if(slotAt(focusIdx)) askDelete(); };
$('#btnRetry').onclick = () => { document.body.classList.remove('errored'); document.body.classList.add('loading'); post('retry'); };
$('#createSheet').onsubmit = submitCreate;
$('#createCancel').onclick = () => { closeModal('creating'); setFocus(focusIdx, true); Sfx.move(); };
$('#delCancel').onclick = () => closeModal('deleting');
$('#delConfirm').onclick = (e) => { if(state.deleteMode === 'peel') e.preventDefault(); else doDelete(); };
$('#delConfirm').addEventListener('pointerdown', beginDeleteHold);
$('#delConfirm').addEventListener('pointerup', endDeleteHold);
$('#delConfirm').addEventListener('pointerleave', endDeleteHold);
$('#delConfirm').addEventListener('pointercancel', endDeleteHold);
$('#delConfirm').addEventListener('keydown', beginDeleteHold);
$('#delConfirm').addEventListener('keyup', endDeleteHold);
window.addEventListener('blur', () => endDeleteHold());
document.addEventListener('visibilitychange', () => { if(document.hidden) endDeleteHold(); });
$$('#fGender button').forEach((button) => button.onclick = () => {
  $$('#fGender button').forEach((item) => {
    const selected = item === button;
    item.classList.toggle('on', selected);
    item.setAttribute('aria-pressed', selected ? 'true' : 'false');
  });
  form.gender = Number(button.dataset.v);
  Sfx.move();
});

function openUI(d){
  clearTimeout(closeTimer); closeTimer = null;
  clearDeleteHold();
  deleteTarget = null;
  modalReturnFocus = null;
  busy = false;
  uiSession = Number(d.session) || 0;
  document.body.classList.remove('hidden', 'closing', 'errored', 'creating', 'deleting');
  document.body.classList.add('loading');
  $('#createModal').setAttribute('aria-hidden', 'true');
  $('#deleteModal').setAttribute('aria-hidden', 'true');
  setPanelAvailable(false);
  $('#panel').setAttribute('aria-busy', 'true');
  $('#roster').innerHTML = '';
  $('#errorText').removeAttribute('data-dynamic');
  const config = d && typeof d.config === 'object' ? d.config : {};
  const maxSlots = Math.floor(Number(config.maxSlots));
  state.chars = [];
  state.allowed = 0;
  state.storeUrl = safeStoreUrl(config.storeUrl);
  state.hardMax = Number.isFinite(maxSlots) && maxSlots > 0 ? maxSlots : 8;
  state.deleteMode = config.deleteMode === 'modal' ? 'modal' : 'peel';
  state.allowDelete = config.allowDelete !== false;
  state.create = config.create && typeof config.create === 'object' ? config.create : {};
  state.vibes = normalizeList(config.vibes, DEFAULT_VIBES, DEFAULT_VIBES);
  state.emblems = normalizeList(config.emblems, Object.keys(EMBLEMS), Object.keys(EMBLEMS));
  if(typeof Sfx.setEnabled === 'function') Sfx.setEnabled(config.sounds !== false);
  $('#btnDel').hidden = !state.allowDelete;
  Sfx.open();
}
function showData(d){
  state.chars = Array.isArray(d.characters) ? d.characters : [];
  const hardMax = Math.floor(Number(d.hardMax));
  if(Number.isFinite(hardMax) && hardMax > 0) state.hardMax = hardMax;
  const supplied = d.slots != null ? d.slots : (d.allowed != null ? d.allowed : (state.chars.length || 1));
  const allowed = Math.floor(Number(supplied));
  state.allowed = Number.isFinite(allowed) ? Math.min(Math.max(allowed, 0), state.hardMax) : 1;
  document.body.classList.remove('loading', 'errored');
  if(!document.body.classList.contains('creating') && !document.body.classList.contains('deleting')) setPanelAvailable(true);
  $('#panel').setAttribute('aria-busy', 'false');
  render();
  busy = false;
}
function closeUI(){
  clearTimeout(closeTimer);
  localeGeneration += 1;
  queuedData = null;
  queuedError = null;
  clearDeleteHold();
  deleteTarget = null;
  modalReturnFocus = null;
  document.body.classList.remove('creating', 'deleting');
  $('#createModal').setAttribute('aria-hidden', 'true');
  $('#deleteModal').setAttribute('aria-hidden', 'true');
  setPanelAvailable(true);
  document.body.classList.add('closing');
  Sfx.move();
  closeTimer = setTimeout(() => {
    document.body.className = isGame ? 'hidden' : 'hidden preview';
    closeTimer = null;
  }, reducedMotion.matches ? 0 : 240);
}

function flushQueuedData(generation){
  if(generation !== localeGeneration || queuedError || !queuedData) return;
  const data = queuedData;
  queuedData = null;
  showData(data);
}

function beginOpen(d){
  const generation = ++localeGeneration;
  queuedData = null;
  queuedError = null;
  uiSession = Number(d.session) || 0;
  document.body.classList.remove('closing', 'errored', 'creating', 'deleting');
  document.body.classList.add('loading');
  localePromise = loadLang(d.locale || 'es', generation);
  localePromise.then(() => {
    if(generation !== localeGeneration) return;
    openUI(d);
    if(queuedError){
      const text = queuedError;
      queuedError = null;
      showError(text);
      return;
    }
    flushQueuedData(generation);
  });
}

function receiveData(d){
  const generation = localeGeneration;
  queuedData = d;
  localePromise.then(() => flushQueuedData(generation));
}

function showError(text){
  busy = false;
  document.body.classList.remove('loading', 'creating', 'deleting');
  $('#createModal').setAttribute('aria-hidden', 'true');
  $('#deleteModal').setAttribute('aria-hidden', 'true');
  clearDeleteHold();
  deleteTarget = null;
  modalReturnFocus = null;
  $('#errorText').dataset.dynamic = 'true';
  $('#errorText').textContent = text || T('error');
  document.body.classList.add('errored');
  setPanelAvailable(false);
  $('#panel').setAttribute('aria-busy', 'false');
  $('#btnRetry').focus();
}

window.addEventListener('message', (e) => {
  const d = e.data || {};
  if(d.action === 'open'){ beginOpen(d); }
  else if(d.action === 'data'){ receiveData(d); }
  else if(d.action === 'loading'){ document.body.classList.remove('errored'); document.body.classList.add('loading'); setPanelAvailable(false); $('#panel').setAttribute('aria-busy', 'true'); }
  else if(d.action === 'error'){
    const generation = localeGeneration;
    queuedError = d.text || '';
    localePromise.then(() => {
      if(generation !== localeGeneration || queuedError == null) return;
      const text = queuedError;
      queuedError = null;
      showError(text);
    });
  }
  else if(d.action === 'toast'){ toast(d.text || ''); busy = false; }
  else if(d.action === 'busyOff'){ busy = false; }
  else if(d.action === 'close'){ closeUI(); }
});

if(!isGame){
  document.body.classList.add('preview');
  beginOpen({ locale: 'es', config: { storeUrl: 'https://example.com/slots', maxSlots: 5, deleteMode: 'peel', vibes: DEFAULT_VIBES, emblems: Object.keys(EMBLEMS), sounds: true } });
  setTimeout(() => receiveData({
      slots: 3, hardMax: 5,
      characters: [
        { slot: 1, key: 'A1', firstname: 'Jaramiyo', lastname: 'Sol', job: 'Policia', cash: 12480, bank: 148900, playtime: 43200, last_seen: 1699998000, vibe: 'rose-hot', gender: 1 },
        { slot: 2, key: 'B2', firstname: 'Kai', lastname: 'Rivera', job: 'Mecanico', cash: 640, bank: 8300, playtime: 5400, last_seen: 1699900000, vibe: 'sky', gender: 0 },
      ],
    }), 400);
}
