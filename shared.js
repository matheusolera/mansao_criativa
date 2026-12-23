// ── SUPABASE CONFIG ──
const SUPA_URL = 'https://ctueqxlhbtfzvocwohjf.supabase.co';
const SUPA_KEY = 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6ImN0dWVxeGxoYnRmenZvY3dvaGpmIiwicm9sZSI6ImFub24iLCJpYXQiOjE3Nzk1NjQyMTMsImV4cCI6MjA5NTE0MDIxM30.VikphOEMgR4QgDOLQkneZWOC2XdgbFvoXyAn1rsDsec';

const SESSION_KEY = 'sb_session';

// ── SESSION HELPERS ──
function getSession() {
  try { return JSON.parse(sessionStorage.getItem(SESSION_KEY) || 'null'); }
  catch(e) { return null; }
}
function setSession(s) { sessionStorage.setItem(SESSION_KEY, JSON.stringify(s)); }
function clearSession() { sessionStorage.removeItem(SESSION_KEY); }

function isTokenExpired(session) {
  if (!session || !session.expires_at) return true;
  return session.expires_at * 1000 < Date.now();
}

// ── AUTH GUARD (chame no topo das páginas protegidas) ──
function requireAuth() {
  const s = getSession();
  if (!s || isTokenExpired(s)) {
    clearSession();
    window.location.href = 'index.html';
    return false;
  }
  return true;
}

// ── LOGIN / LOGOUT ──
async function loginEmail(email, password) {
  const res = await fetch(`${SUPA_URL}/auth/v1/token?grant_type=password`, {
    method: 'POST',
    headers: { 'apikey': SUPA_KEY, 'Content-Type': 'application/json' },
    body: JSON.stringify({ email, password })
  });
  const data = await res.json();
  if (!res.ok) throw new Error(data.error_description || data.msg || data.message || 'Falha no login');
  setSession(data);
  return data;
}

async function logout() {
  const s = getSession();
  if (s && s.access_token) {
    try {
      await fetch(`${SUPA_URL}/auth/v1/logout`, {
        method: 'POST',
        headers: { 'apikey': SUPA_KEY, 'Authorization': `Bearer ${s.access_token}` }
      });
    } catch(e) {}
  }
  clearSession();
  window.location.href = 'index.html';
}

// ── HEADERS PARA REST ──
function getHeaders() {
  const s = getSession();
  const token = (s && s.access_token) ? s.access_token : SUPA_KEY;
  return {
    'apikey': SUPA_KEY,
    'Authorization': `Bearer ${token}`,
    'Content-Type': 'application/json',
    'Prefer': 'return=representation'
  };
}

// Traduz os erros do banco que o usuário pode causar (ver sql/002_otimizacao.sql)
function mensagemErroBanco(err, method) {
  switch (err.code) {
    case 'PGRST202': return 'Função não encontrada no banco. Aplique os arquivos da pasta sql/ no Supabase.';
    case '23503': return method === 'DELETE'
      ? 'Não é possível excluir: este cadastro está em uso (por exemplo, em pedidos, compras ou produtos).'
      : 'Um dos itens escolhidos não existe mais. Recarregue a página e tente de novo.';
    case '23514': return 'Valor não permitido: confira os campos (valores não podem ser negativos e percentuais vão de 0 a 100).';
    case '23505': return 'Já existe um registro igual (por exemplo, parâmetros do mesmo mês).';
    case '22007': case '22008': return 'Data inválida.';
    default: return null;
  }
}

// Faz a chamada REST e trata os erros; devolve a resposta crua
async function supaFetch(path, options = {}) {
  const res = await fetch(`${SUPA_URL}/rest/v1/${path}`, { headers: getHeaders(), ...options });
  if (res.status === 401) {
    clearSession();
    window.location.href = 'index.html';
    throw new Error('Sessão expirada');
  }
  if (!res.ok) {
    const err = await res.json().catch(() => ({}));
    throw new Error(mensagemErroBanco(err, options.method) || err.message || err.hint || `HTTP ${res.status}`);
  }
  return res;
}

async function supa(path, options = {}) {
  const text = await (await supaFetch(path, options)).text();
  return text ? JSON.parse(text) : null;
}

// Lê TODAS as linhas de uma consulta. O Supabase corta cada resposta em 1.000 linhas
// sem avisar, então aqui buscamos página por página até completar o total.
// `pk` é a chave primária: deixa a ordem estável, para não repetir nem pular linhas.
async function supaAll(path, pk) {
  const ordem = (path.match(/[?&]order=([^&]*)/) || [])[1];
  let base = path;
  if (!ordem) base += `${path.includes('?') ? '&' : '?'}order=${pk}.asc`;
  else if (!ordem.split(',').some(c => c.startsWith(pk + '.'))) base = path.replace(`order=${ordem}`, `order=${ordem},${pk}.asc`);
  const headers = { ...getHeaders(), 'Prefer': 'count=exact' };
  const rows = [];
  while (true) {
    const res = await supaFetch(`${base}&limit=1000&offset=${rows.length}`, { headers });
    const page = await res.json();
    rows.push(...page);
    const total = parseInt((res.headers.get('Content-Range') || '').split('/')[1]);
    if (!page.length || rows.length >= total) return rows;
  }
}

// Grava um registro e seus itens em uma única transação (funções em sql/).
// `id` nulo cria; preenchido, edita. Devolve o id do registro.
function salvarComItens(funcao, id, dados, itens) {
  return supa(`rpc/${funcao}`, { method: 'POST', body: JSON.stringify({ p_id: id, p_dados: dados, p_itens: itens }) });
}

// Busca os itens de um registro antes de abrir a edição. Devolve null se a busca falhar
// ou se o usuário já tiver aberto outro registro: abrir sem os itens faria o
// "Salvar" apagá-los. Usa a variável `editReq` da página.
async function carregarItensParaEdicao(path) {
  const req = ++editReq;
  loadStart();
  try {
    const itens = await supa(path);
    return req === editReq ? (itens || []) : null;
  } catch(e) {
    if (req === editReq) toast('Não foi possível abrir para edição: ' + e.message, true);
    return null;
  } finally { loadDone(); }
}

// ── LOADING BAR ──
function loadStart() { const b = document.getElementById('loadingBar'); if (b) b.className = 'loading-bar active'; }
function loadDone()  { const b = document.getElementById('loadingBar'); if (b) { b.className = 'loading-bar done'; setTimeout(() => b.className = 'loading-bar', 400); } }

// ── TOAST ──
function toast(msg, isError = false) {
  const t = document.getElementById('toast');
  if (!t) return;
  t.textContent = msg;
  t.className = 'toast show' + (isError ? ' error' : '');
  clearTimeout(t._timer);
  t._timer = setTimeout(() => t.className = 'toast', 3200);
}

// ── FORMATTING ──
function fmtDate(d) {
  if (!d) return '—';
  const parts = d.split('T')[0].split('-');
  if (parts.length === 3 && parts[0].length === 4) return `${parts[2]}-${parts[1]}-${parts[0]}`;
  return d;
}
function toInputDate(d) {
  if (!d) return '';
  const s = d.split('T')[0];
  const parts = s.split('-');
  if (parts[0].length === 2) return `${parts[2]}-${parts[1]}-${parts[0]}`;
  return s;
}
// Data de hoje no fuso do usuário ("yyyy-mm-dd")
function todayLocal() { const d = new Date(); return `${d.getFullYear()}-${pad2(d.getMonth() + 1)}-${pad2(d.getDate())}`; }
function fmtMoney(v) { return Number(v || 0).toFixed(2).replace('.', ','); }

// ── MÊS CONTÁBIL ──
// Regra: o mês de referência X/AAAA cobre o período do dia 5/X até dia 4 do mês X+1.
// Ex: Junho/2026 = 05/06/2026 a 04/07/2026.
const DIA_FECHAMENTO = 5;

function pad2(n) { return String(n).padStart(2, '0'); }

// Recebe "yyyy-mm" (do input month) e devolve { inicio, fim } como "yyyy-mm-dd"
function fiscalRange(mesInput) {
  const [y, m] = mesInput.split('-').map(Number);
  const inicio = `${y}-${pad2(m)}-${pad2(DIA_FECHAMENTO)}`;
  // dia 4 do mês seguinte
  const nextY = m === 12 ? y + 1 : y;
  const nextM = m === 12 ? 1 : m + 1;
  const fim = `${nextY}-${pad2(nextM)}-${pad2(DIA_FECHAMENTO - 1)}`;
  return { inicio, fim };
}

// Recebe uma data ("yyyy-mm-dd" ou Date) e devolve o mês contábil ("yyyy-mm") a que ela pertence.
// Ex: 03/07/2026 ainda pertence a Junho/2026, pois Junho vai até 04/07.
function fiscalMonthOf(dateInput) {
  let y, m, d;
  if (typeof dateInput === 'string') {
    const parts = dateInput.split('T')[0].split('-');
    [y, m, d] = parts.map(Number);
  } else {
    y = dateInput.getFullYear(); m = dateInput.getMonth() + 1; d = dateInput.getDate();
  }
  // Se o dia for menor que o DIA_FECHAMENTO, ainda é o mês anterior
  if (d < DIA_FECHAMENTO) {
    if (m === 1) { y--; m = 12; } else { m--; }
  }
  return `${y}-${pad2(m)}`;
}

// Mês contábil atual (em formato "yyyy-mm" para inputs type=month)
function currentFiscalMonth() {
  return fiscalMonthOf(new Date());
}

// ── PAGINATION ──
function buildPagination(containerId, currentPage, totalItems, pageSize, onGo) {
  const container = document.getElementById(containerId);
  if (!container) return;
  const totalPages = Math.ceil(totalItems / pageSize);
  if (totalPages <= 1) { container.innerHTML = ''; return; }
  let btns = `<button class="page-btn" onclick="${onGo}(${currentPage - 1})" ${currentPage === 1 ? 'disabled' : ''}>‹</button>`;
  for (let i = 1; i <= totalPages; i++) {
    if (totalPages > 7 && i > 2 && i < totalPages - 1 && Math.abs(i - currentPage) > 1) {
      if (i === 3 || i === totalPages - 2) btns += `<span class="page-info">…</span>`;
      continue;
    }
    btns += `<button class="page-btn ${i === currentPage ? 'active' : ''}" onclick="${onGo}(${i})">${i}</button>`;
  }
  btns += `<button class="page-btn" onclick="${onGo}(${currentPage + 1})" ${currentPage === totalPages ? 'disabled' : ''}>›</button>`;
  btns += `<span class="page-info">${totalItems} registros</span>`;
  container.innerHTML = btns;
}

// ── MENU HAMBÚRGUER (mobile) ──
// Injeta o botão e o overlay, e liga os eventos. Chamado automaticamente.
function setupMobileMenu() {
  const sidebar = document.querySelector('.sidebar');
  if (!sidebar || document.getElementById('menuToggle')) return;

  const btn = document.createElement('button');
  btn.id = 'menuToggle';
  btn.className = 'menu-toggle';
  btn.setAttribute('aria-label', 'Abrir menu');
  btn.innerHTML = '<span></span>';

  const overlay = document.createElement('div');
  overlay.id = 'sidebarOverlay';
  overlay.className = 'sidebar-overlay';

  function toggle(open) {
    const isOpen = open === undefined ? !sidebar.classList.contains('open') : open;
    sidebar.classList.toggle('open', isOpen);
    overlay.classList.toggle('visible', isOpen);
    btn.classList.toggle('open', isOpen);
  }

  btn.addEventListener('click', () => toggle());
  overlay.addEventListener('click', () => toggle(false));
  // Fecha ao clicar num link da navegação
  sidebar.querySelectorAll('nav a').forEach(a => a.addEventListener('click', () => toggle(false)));

  document.body.appendChild(btn);
  document.body.appendChild(overlay);
}

// ── TEMA CLARO / ESCURO ──
// A escolha fica salva no navegador (localStorage 'mc_theme'). Sem escolha salva,
// segue o tema do sistema. O <head> de cada página aplica o tema antes de desenhar
// a tela, para não piscar; aqui ficam o botão e a troca.
const THEME_KEY = 'mc_theme';
const ICON_MOON = '<svg viewBox="0 0 20 20" fill="none"><path d="M16.5 12.3A7 7 0 0 1 7.7 3.5a7 7 0 1 0 8.8 8.8z" stroke="currentColor" stroke-width="1.7" stroke-linejoin="round"/></svg>';
const ICON_SUN  = '<svg viewBox="0 0 20 20" fill="none"><circle cx="10" cy="10" r="3.6" stroke="currentColor" stroke-width="1.7"/><path d="M10 1.8v2M10 16.2v2M1.8 10h2M16.2 10h2M4.2 4.2l1.4 1.4M14.4 14.4l1.4 1.4M4.2 15.8l1.4-1.4M14.4 5.6l1.4-1.4" stroke="currentColor" stroke-width="1.7" stroke-linecap="round"/></svg>';

function currentTheme() { return document.documentElement.dataset.theme === 'dark' ? 'dark' : 'light'; }

function applyTheme(theme) {
  if (theme === 'dark') document.documentElement.dataset.theme = 'dark';
  else delete document.documentElement.dataset.theme;
  const btn = document.getElementById('themeToggle');
  if (btn) {
    const dark = theme === 'dark';
    btn.innerHTML = (dark ? ICON_SUN : ICON_MOON) + `<span>${dark ? 'Tema claro' : 'Tema escuro'}</span>`;
    btn.setAttribute('aria-label', dark ? 'Mudar para o tema claro' : 'Mudar para o tema escuro');
    btn.setAttribute('aria-pressed', String(dark));
  }
  // Páginas com gráficos escutam este evento para redesenhar com as novas cores
  document.dispatchEvent(new CustomEvent('themechange', { detail: { theme } }));
}

function toggleTheme() {
  const next = currentTheme() === 'dark' ? 'light' : 'dark';
  try { localStorage.setItem(THEME_KEY, next); } catch (e) {}
  applyTheme(next);
}

// Lê uma cor do tema atual (ex: themeColor('--text-mid')), para gráficos e canvas
function themeColor(name) { return getComputedStyle(document.documentElement).getPropertyValue(name).trim(); }

function setupThemeToggle() {
  if (document.getElementById('themeToggle')) return;
  const btn = document.createElement('button');
  btn.id = 'themeToggle';
  btn.type = 'button';
  btn.className = 'theme-toggle';
  btn.addEventListener('click', toggleTheme);
  const sidebar = document.querySelector('.sidebar');
  if (sidebar) sidebar.appendChild(btn);
  else { btn.classList.add('floating'); document.body.appendChild(btn); }
  applyTheme(currentTheme());
}

// Chama o setup assim que o DOM estiver pronto
function setupUI() { setupMobileMenu(); setupThemeToggle(); }
if (document.readyState === 'loading') {
  document.addEventListener('DOMContentLoaded', setupUI);
} else {
  setupUI();
}

