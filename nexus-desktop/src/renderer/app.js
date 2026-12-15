'use strict';
/* Nexus Desktop — интерфейс. Свой дизайн под ПК; данные — через мост window.nexus. */
(() => {
  const $ = (s, r = document) => r.querySelector(s);
  const $$ = (s, r = document) => Array.from(r.querySelectorAll(s));
  const esc = (v) => String(v ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));

  /* ---------- иконки ---------- */
  const I = {
    home: '<path d="M3 10.5 12 3l9 7.5"/><path d="M5 9.5V21h14V9.5"/><path d="M10 21v-6h4v6"/>',
    target: '<circle cx="12" cy="12" r="9"/><circle cx="12" cy="12" r="5"/><circle cx="12" cy="12" r="1.5"/>',
    heart: '<path d="M12 20s-7-4.35-9.33-8.33C.6 8.4 2.4 4.5 6 4.5c2.04 0 3.54 1.2 4.4 2.6.6.98.6.98 1.2 0C13.46 5.7 14.96 4.5 17 4.5c3.6 0 5.4 3.9 3.33 7.17C19 15.65 12 20 12 20Z"/>',
    book: '<path d="M4 5.5A2.5 2.5 0 0 1 6.5 3H20v15H6.5A2.5 2.5 0 0 0 4 20.5z"/><path d="M4 20.5A2.5 2.5 0 0 1 6.5 18H20v3H6.5A2.5 2.5 0 0 1 4 18.5"/>',
    chat: '<path d="M21 12a8 8 0 0 1-11.7 7.1L4 21l1.9-5.3A8 8 0 1 1 21 12Z"/>',
    code: '<path d="m8 8-4 4 4 4"/><path d="m16 8 4 4-4 4"/><path d="m13.5 5-3 14"/>',
    settings: '<circle cx="12" cy="12" r="3"/><path d="M19.4 15a1.65 1.65 0 0 0 .33 1.82l.06.06a2 2 0 1 1-2.83 2.83l-.06-.06a1.65 1.65 0 0 0-1.82-.33 1.65 1.65 0 0 0-1 1.51V21a2 2 0 1 1-4 0v-.09A1.65 1.65 0 0 0 9 19.4a1.65 1.65 0 0 0-1.82.33l-.06.06a2 2 0 1 1-2.83-2.83l.06-.06a1.65 1.65 0 0 0 .33-1.82 1.65 1.65 0 0 0-1.51-1H3a2 2 0 1 1 0-4h.09A1.65 1.65 0 0 0 4.6 9a1.65 1.65 0 0 0-.33-1.82l-.06-.06a2 2 0 1 1 2.83-2.83l.06.06a1.65 1.65 0 0 0 1.82.33H9a1.65 1.65 0 0 0 1-1.51V3a2 2 0 1 1 4 0v.09a1.65 1.65 0 0 0 1 1.51 1.65 1.65 0 0 0 1.82-.33l.06-.06a2 2 0 1 1 2.83 2.83l-.06.06a1.65 1.65 0 0 0-.33 1.82V9a1.65 1.65 0 0 0 1.51 1H21a2 2 0 1 1 0 4h-.09a1.65 1.65 0 0 0-1.51 1Z"/>',
    user: '<circle cx="12" cy="8" r="4"/><path d="M4 21v-1a6 6 0 0 1 6-6h4a6 6 0 0 1 6 6v1"/>',
    search: '<circle cx="11" cy="11" r="7"/><path d="m20 20-3.5-3.5"/>',
    ai: '<path d="M12 3v4M12 17v4M3 12h4M17 12h4M5.6 5.6l2.8 2.8M15.6 15.6l2.8 2.8M18.4 5.6l-2.8 2.8M8.4 15.6l-2.8 2.8"/>',
    chevron: '<path d="m9 6 6 6-6 6"/>',
    plus: '<path d="M12 5v14M5 12h14"/>',
    close: '<path d="M6 6l12 12M18 6 6 18"/>',
    refresh: '<path d="M20 11a8 8 0 0 0-14.9-3M4 4v4h4"/><path d="M4 13a8 8 0 0 0 14.9 3M20 20v-4h-4"/>',
    play: '<path d="M7 4.5v15l12-7.5z"/>',
    food: '<path d="M7 3v8M4 3v5a3 3 0 0 0 6 0V3M7 11v10M17 3c-1.7 1.5-2.5 3.5-2.5 6 0 2 .8 3.5 2.5 4.5V21"/>',
    activity: '<path d="M3 12h4l2.5-6 5 12L17 12h4"/>',
    bars: '<path d="M4 20V10M10 20V4M16 20v-7M22 20H2"/>',
    folder: '<path d="M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/>',
    cloud: '<path d="M7 18a4 4 0 0 1-.5-7.97A5.5 5.5 0 0 1 17 9.5 4.5 4.5 0 0 1 16.5 18z"/>',
    database: '<ellipse cx="12" cy="5.5" rx="8" ry="3"/><path d="M4 5.5v13c0 1.66 3.58 3 8 3s8-1.34 8-3v-13"/><path d="M4 12c0 1.66 3.58 3 8 3s8-1.34 8-3"/>',
    terminal: '<path d="m5 8 4 4-4 4"/><path d="M12 17h7"/>',
    link: '<path d="M10 13a5 5 0 0 0 7.07 0l2-2A5 5 0 0 0 12 4l-1 1"/><path d="M14 11a5 5 0 0 0-7.07 0l-2 2A5 5 0 0 0 12 20l1-1"/>',
    check: '<path d="m5 12 4.5 4.5L19 7"/>',
    alert: '<path d="M12 3 2.5 20h19z"/><path d="M12 9v5M12 17v.5"/>',
    info: '<circle cx="12" cy="12" r="9"/><path d="M12 11v5M12 8v.5"/>',
    external: '<path d="M14 4h6v6"/><path d="M20 4 10 14"/><path d="M18 14v5a1 1 0 0 1-1 1H5a1 1 0 0 1-1-1V7a1 1 0 0 1 1-1h5"/>',
    sun: '<circle cx="12" cy="12" r="4"/><path d="M12 2v2M12 20v2M2 12h2M20 12h2M5 5l1.5 1.5M17.5 17.5 19 19M19 5l-1.5 1.5M6.5 17.5 5 19"/>',
    moon: '<path d="M20 14A8.5 8.5 0 0 1 10 4a8.5 8.5 0 1 0 10 10Z"/>',
    panel: '<rect x="3" y="4" width="18" height="16" rx="2"/><path d="M9 4v16"/>',
    trophy: '<path d="M8 4h8v5a4 4 0 0 1-8 0z"/><path d="M8 5H4v3a3 3 0 0 0 4 3M16 5h4v3a3 3 0 0 1-4 3"/><path d="M12 13v4M8 21h8M9 21v-3h6v3"/>',
    notes: '<path d="M5 3h11l3 3v15H5z"/><path d="M9 9h6M9 13h6M9 17h4"/>',
    image: '<rect x="3" y="4" width="18" height="16" rx="2"/><circle cx="8.5" cy="9.5" r="1.5"/><path d="m21 16-5-5-9 9"/>',
    file: '<path d="M6 3h8l4 4v14H6z"/><path d="M14 3v4h4"/>',
    cpu: '<rect x="7" y="7" width="10" height="10" rx="2"/><path d="M9 3v4M15 3v4M9 17v4M15 17v4M3 9h4M3 15h4M17 9h4M17 15h4"/>',
    users: '<circle cx="9" cy="8" r="3.5"/><path d="M2.5 20v-1a5 5 0 0 1 5-5h3a5 5 0 0 1 5 5v1"/><path d="M16 4.5a3.5 3.5 0 0 1 0 7M21.5 20v-1a5 5 0 0 0-4-4.9"/>',
    link2: '<path d="M9 15 15 9"/><path d="M11 6l1-1a4 4 0 0 1 6 6l-1 1M13 18l-1 1a4 4 0 0 1-6-6l1-1"/>',
    dot: '<circle cx="12" cy="12" r="4" fill="currentColor" stroke="none"/>',
    shield: '<path d="M12 3 4 6v6c0 5 3.5 7.5 8 9 4.5-1.5 8-4 8-9V6z"/><path d="m9 12 2 2 4-4"/>',
    clock: '<circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/>',
    flag: '<path d="M5 21V4M5 4h11l-2 4 2 4H5"/>',
  };
  const icon = (name, size = 16) =>
    `<svg viewBox="0 0 24 24" width="${size}" height="${size}" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${I[name] || I.dot}</svg>`;

  /* ---------- формат ---------- */
  const pad2 = (n) => String(n).padStart(2, '0');
  function toDate(v) {
    if (!v) return null;
    if (typeof v === 'object' && v instanceof Date) return v;
    let s = String(v);
    // SQLite/Flytter: '2026-09-02T13:44:02.502484' — без зоны, считаем локальным.
    const d = new Date(s.length > 10 && !/[zZ]|[+-]\d\d:?\d\d$/.test(s) ? s.slice(0, 19) : s);
    return Number.isNaN(d.getTime()) ? null : d;
  }
  function fmtDate(v) { const d = toDate(v); return d ? `${pad2(d.getDate())}.${pad2(d.getMonth() + 1)}.${d.getFullYear()}` : '—'; }
  function fmtDateShort(v) { const d = toDate(v); return d ? `${pad2(d.getDate())}.${pad2(d.getMonth() + 1)}` : '—'; }
  function fmtDT(v) { const d = toDate(v); return d ? `${fmtDate(d)} ${pad2(d.getHours())}:${pad2(d.getMinutes())}` : '—'; }
  function fmtTime(v) { const d = toDate(v); return d ? `${pad2(d.getHours())}:${pad2(d.getMinutes())}` : '—'; }
  function fmtNum(v, digits = 2) { return v == null || Number.isNaN(Number(v)) ? '—' : Number(v).toFixed(digits); }
  function fmtSize(bytes) { return bytes >= 1048576 ? (bytes / 1048576).toFixed(2) + ' МБ' : Math.round((bytes || 0) / 1024) + ' КБ'; }
  function dayKey(d) { return `${d.getFullYear()}-${pad2(d.getMonth() + 1)}-${pad2(d.getDate())}`; }
  function todayKey() { return dayKey(new Date()); }

  /* ---------- пространства и разделы ---------- */
  const SPACES = [
    { id: 'home', title: 'Главная', icon: 'home', sections: [{ id: 'home', title: 'Главная', icon: 'home' }] },
    { id: 'shooting', title: 'Стрельба', icon: 'target', sections: [
      { id: 'trainings', title: 'Тренировки', icon: 'activity', count: (d) => d.overview.sessions },
      { id: 'stats', title: 'Статистика', icon: 'bars' },
      { id: 'athletes', title: 'Спортсмены', icon: 'users' },
      { id: 'finals', title: 'Финалы', icon: 'trophy' },
    ]},
    { id: 'health', title: 'Здоровье', icon: 'heart', sections: [
      { id: 'health', title: 'Сводка', icon: 'heart' },
      { id: 'health-activity', title: 'Дневник нагрузок', icon: 'activity' },
      { id: 'calories', title: 'Анализатор калорий', icon: 'food' },
      { id: 'medcard', title: 'Медкарта', icon: 'shield' },
    ]},
    { id: 'knowledge', title: 'Знания', icon: 'book', sections: [
      { id: 'refs', title: 'Справочники', icon: 'book' },
      { id: 'notes', title: 'Заметки', icon: 'notes', count: (d) => d.overview.inboxUnread + d.overview.notes || null },
      { id: 'drive', title: 'Google Диск', icon: 'cloud' },
      { id: 'pdf', title: 'PDF-инструменты', icon: 'file' },
      { id: 'models', title: '3D-модели', icon: 'cpu' },
    ]},
    { id: 'communication', title: 'Общение', icon: 'chat', sections: [
      { id: 'chats', title: 'Чаты', icon: 'chat', count: (d) => d.overview.messages || null },
      { id: 'news', title: 'Новости', icon: 'flag' },
    ]},
    { id: 'developer', title: 'Разработчик', icon: 'code', sections: [
      { id: 'dev-plugins', title: 'Плагины Cordis', icon: 'code' },
      { id: 'dev-data', title: 'Данные', icon: 'database' },
      { id: 'dev-services', title: 'Сервисы', icon: 'link' },
      { id: 'dev-tests', title: 'Тесты', icon: 'terminal' },
    ]},
    { id: 'settings', title: 'Настройки', icon: 'settings', sections: [
      { id: 'set-appearance', title: 'Внешний вид', icon: 'sun' },
      { id: 'set-ai', title: 'Ассистент', icon: 'ai' },
      { id: 'set-data', title: 'Данные', icon: 'database' },
      { id: 'set-modules', title: 'Модули', icon: 'panel' },
      { id: 'set-about', title: 'О программе', icon: 'info' },
    ]},
    { id: 'profile', title: 'Профиль', icon: 'user', sections: [
      { id: 'profile', title: 'Профиль', icon: 'user' },
    ]},
  ];
  const spaceById = (id) => SPACES.find((s) => s.id === id) || SPACES[0];
  const sectionById = (id) => { for (const s of SPACES) for (const sec of s.sections) if (sec.id === id) return { space: s, section: sec }; return null; };

  /* ---------- состояние ---------- */
  const LS_KEY = 'nexus.desktop.ui.v1';
  const saved = (() => { try { return JSON.parse(localStorage.getItem(LS_KEY) || '{}'); } catch { return {}; } })();
  const state = {
    space: saved.space || 'home',
    section: saved.section || 'home',
    sidebar: saved.sidebar !== false,
    ai: saved.ai !== false,
    theme: saved.theme || 'dark',
    hiddenSpaces: Array.isArray(saved.hiddenSpaces) ? saved.hiddenSpaces : [],
    data: null, info: null, status: null, devMode: false,
    sessionId: null, sessionDetail: null,
    aiMsgs: [], aiDraft: '', diag: null,
  };
  function saveUi() {
    try { localStorage.setItem(LS_KEY, JSON.stringify({ space: state.space, section: state.section, sidebar: state.sidebar, ai: state.ai, theme: state.theme, hiddenSpaces: state.hiddenSpaces })); } catch {}
  }
  const visibleSpaces = () => SPACES.filter((s) => !state.hiddenSpaces.includes(s.id));
  const spaceAllowed = (id) => !!visibleSpaces().find((s) => s.id === id);

  /* ---------- мелкие компоненты ---------- */
  const pageHead = (title, sub, actions = '') => `
    <div class="page-head">
      <div><h1>${esc(title)}</h1>${sub ? `<p>${esc(sub)}</p>` : ''}</div>
      ${actions ? `<div class="actions">${actions}</div>` : ''}
    </div>`;
  const kpi = (label, value, hint, cls = '') => `
    <div class="kpi"><div class="k-label">${esc(label)}</div>
      <div class="k-value ${cls}">${value}</div>
      ${hint ? `<div class="k-hint">${hint}</div>` : ''}</div>`;
  const kpiRow = (items) => `<div class="kpi-row">${items.map((x) => kpi(x[0], x[1], x[2], x[3] || '')).join('')}</div>`;
  const empty = (ico, title, text, actions = '') => `
    <div class="empty"><div class="e-ico">${icon(ico, 20)}</div>
      <h3>${esc(title)}</h3><p>${text}</p>${actions ? `<div class="e-actions">${actions}</div>` : ''}</div>`;
  const chip = (cls, text) => `<span class="chip ${cls}">${text}</span>`;

  function sparkline(values, opts = {}) {
    const w = 200, h = 44, pad = 4;
    const vals = values.filter((v) => typeof v === 'number' && Number.isFinite(v));
    if (vals.length < 2) return '';
    const min = Math.min(...vals), max = Math.max(...vals);
    const rng = max - min || 1;
    const step = (w - pad * 2) / (vals.length - 1);
    const pts = vals.map((v, i) => `${(pad + i * step).toFixed(1)},${(h - pad - ((v - min) / rng) * (h - pad * 2)).toFixed(1)}`);
    const color = opts.color || 'var(--accent)';
    const area = `${pad},${h - pad} ${pts.join(' ')} ${w - pad},${h - pad}`;
    return `<svg class="spark" viewBox="0 0 ${w} ${h}" preserveAspectRatio="none">
      <polygon points="${area}" fill="${color}" opacity="0.10"/>
      <polyline points="${pts.join(' ')}" fill="none" stroke="${color}" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/>
    </svg>`;
  }

  function lineChart(points, suffix = '') {
    if (!points.length) return '';
    const w = 660, h = 200, l = 40, r = 16, t = 14, b = 26;
    const vals = points.map((p) => p.value);
    const min = Math.min(...vals), max = Math.max(...vals);
    const lo = Math.min(min, max - 0.001) - (max - min || 1) * 0.15;
    const hi = max + (max - min || 1) * 0.15;
    const x = (i) => points.length === 1 ? (l + w - r) / 2 : l + (i * (w - l - r)) / (points.length - 1);
    const y = (v) => t + (1 - (v - lo) / (hi - lo || 1)) * (h - t - b);
    let grid = '';
    for (let g = 0; g <= 3; g++) {
      const yy = t + ((h - t - b) * g) / 3;
      grid += `<line x1="${l}" y1="${yy}" x2="${w - r}" y2="${yy}" stroke="var(--border-soft)" stroke-width="1"/>`;
      const v = hi - ((hi - lo) * g) / 3;
      grid += `<text x="${l - 6}" y="${yy + 3}" text-anchor="end" font-size="10" fill="var(--text-3)" font-family="var(--mono)">${v.toFixed(1)}${suffix}</text>`;
    }
    const path = points.map((p, i) => `${i === 0 ? 'M' : 'L'}${x(i).toFixed(1)},${y(p.value).toFixed(1)}`).join(' ');
    const dots = points.map((p, i) => `<circle cx="${x(i).toFixed(1)}" cy="${y(p.value).toFixed(1)}" r="3" fill="var(--accent)" stroke="var(--surface)" stroke-width="1.5"><title>${esc(p.label)}: ${p.value.toFixed(2)}${suffix}</title></circle>`).join('');
    const labels = points.length > 1 ? `<text x="${l}" y="${h - 6}" font-size="10" fill="var(--text-3)">${esc(points[0].label)}</text>
      <text x="${w - r}" y="${h - 6}" text-anchor="end" font-size="10" fill="var(--text-3)">${esc(points[points.length - 1].label)}</text>` : '';
    return `<svg class="chart" viewBox="0 0 ${w} ${h}" preserveAspectRatio="xMidYMid meet">${grid}${path ? `<path d="${path}" fill="none" stroke="var(--accent)" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/>` : ''}${dots}${labels}</svg>`;
  }

  function seriesStats(shots) {
    const map = new Map();
    for (const s of shots) {
      if (!s.counts) continue;
      const g = map.get(s.series) || { series: s.series, count: 0, sum: 0, best: null };
      g.count++; g.sum += s.score ?? 0;
      if (s.score != null && (g.best == null || s.score > g.best)) g.best = s.score;
      map.set(s.series, g);
    }
    return [...map.values()].sort((a, b) => a.series - b.series).map((g) => ({ ...g, avg: g.count ? g.sum / g.count : 0 }));
  }

  /** Мишень: бумага, чёрное поле и кольца, точки выстрелов (калибр в мм). */
  function targetSvg(face, shots) {
    if (!face) return `<svg viewBox="0 0 100 100"><text x="50" y="52" text-anchor="middle" font-size="6" fill="var(--text-3)">нет мишени</text></svg>`;
    const S = face.blankMm || 100, half = S / 2;
    const br = (face.bullseyeMm || S * 0.3) / 2;
    let rings = '';
    for (let i = 10; i >= 1; i--) {
      const rr = (br * i) / 10;
      rings += `<circle cx="0" cy="0" r="${rr.toFixed(2)}" fill="none" stroke="#ffffff" stroke-opacity="${i === 10 ? 0.35 : 0.16}" stroke-width="${(S * 0.0028).toFixed(3)}"/>`;
    }
    const shotsSvg = shots.map((sh) => {
      const r = Math.max(face.caliberMm / 2, S * 0.008);
      return `<circle cx="${sh.x.toFixed(2)}" cy="${(-sh.y).toFixed(2)}" r="${r.toFixed(2)}" fill="#ff5a5f" fill-opacity="0.82" stroke="#ffffff" stroke-opacity="0.65" stroke-width="${(S * 0.0022).toFixed(3)}"><title>Выстрел ${sh.shot} · серия ${sh.series} · ${sh.score != null ? sh.score.toFixed(1) : '—'}</title></circle>`;
    }).join('');
    return `<svg viewBox="${-half} ${-half} ${S} ${S}" preserveAspectRatio="xMidYMid meet">
      <rect x="${-half}" y="${-half}" width="${S}" height="${S}" fill="#f2f4f7"/>
      <rect x="${-half}" y="${-half}" width="${S}" height="${S}" fill="none" stroke="#c8cfd8" stroke-width="${S * 0.004}"/>
      <circle cx="0" cy="0" r="${br.toFixed(2)}" fill="#1b2027"/>
      ${rings}
      <line x1="-4" y1="0" x2="4" y2="0" stroke="#4f8cff" stroke-opacity="0.55" stroke-width="${S * 0.002}"/>
      <line x1="0" y1="-4" x2="0" y2="4" stroke="#4f8cff" stroke-opacity="0.55" stroke-width="${S * 0.002}"/>
      ${shotsSvg}
    </svg>`;
  }

  /* ---------- страницы ---------- */
  const PAGES = {};

  PAGES.home = () => {
    const d = state.data, o = d.overview;
    const hour = new Date().getHours();
    const hello = hour < 5 ? 'Доброй ночи' : hour < 12 ? 'Доброе утро' : hour < 18 ? 'Добрый день' : 'Добрый вечер';
    const last = o.lastSession;
    const lastTxt = last ? `${esc(last.exercise || 'без упражнения')} · ${fmtDate(last.startedAt ?? last.finishedAt)}` : 'тренировок пока нет';
    const card = (spaceId, sectionId, ico, title, metric, label, foot, extra = '') => `
      <div class="card clickable space-card" data-act="nav" data-space="${spaceId}" data-section="${sectionId}">
        <div class="sc-head"><div class="sc-ico">${icon(ico, 16)}</div><div class="sc-title">${title}</div>
          <span style="margin-left:auto;color:var(--text-3)">${icon('chevron', 15)}</span></div>
        ${extra}
        <div><span class="sc-metric">${metric}</span> <span class="sc-label">${label}</span></div>
        <div class="sc-foot">${foot}</div>
      </div>`;
    const recent = o.recent.map((s) => `
      <div class="list-row" data-act="session-open" data-id="${esc(s.id)}" style="cursor:pointer">
        <div class="lr-ico">${icon('target', 15)}</div>
        <div><div class="lr-title">${esc(s.exercise || 'без упражнения')}</div>
          <div class="lr-sub">${fmtDT(s.startedAt ?? s.finishedAt)} · ${s.shots} выстрелов · серий ${s.series}</div></div>
        <div class="lr-right">${s.avg != null ? s.avg.toFixed(2) : '—'}</div>
        <span class="dim">${icon('chevron', 14)}</span>
      </div>`).join('');
    return `
      ${pageHead('Главная', 'Сводка по локальной базе этого компьютера')}
      <div class="hero">
        <div><h1>${hello}</h1><p>${o.sessions ? `Тренировок: ${o.sessions} · последняя — ${lastTxt}` : 'Тренировок пока нет'}</p></div>
        <div class="row wrap">
          <button class="btn primary" data-act="nav" data-space="shooting" data-section="trainings">${icon('play', 14)} Начать тренировку</button>
          <button class="btn" data-act="nav" data-space="health" data-section="calories">${icon('food', 14)} Записать приём пищи</button>
        </div>
      </div>
      ${kpiRow([
        ['Тренировок', o.sessions, last ? `последняя ${fmtDateShort(last.startedAt ?? last.finishedAt)}` : ''],
        ['Выстрелов', o.shots, 'в зачётных выстрелах'],
        ['Средний результат', o.avg != null ? o.avg.toFixed(2) : '—', 'по тренировкам с оценкой', 'accent'],
        ['Лучший выстрел', o.best != null ? o.best.toFixed(1) : '—', 'максимум в базе', 'success'],
      ])}
      <div class="section-title"><h2>Пространства</h2><span>переход в раздел</span></div>
      <div class="grid-auto">
        ${card('shooting', 'trainings', 'target', 'Стрельба', o.sessions, 'тренировок', lastTxt, o.trend.length > 1 ? sparkline(o.trend.map((p) => p.avg)) : '')}
        ${card('health', 'health', 'heart', 'Здоровье', o.inboxUnread, 'неразобранных записей', `нагрузка ${o.workouts} · приёмы пищи ${o.meals} · медкарта ${o.medical}`)}
        ${card('knowledge', 'notes', 'book', 'Знания', o.notes + o.inbox, 'заметок и записей', `справочники ${o.knowledge} · Google Диск · PDF · 3D`)}
        ${card('communication', 'chats', 'chat', 'Общение', o.messages, 'сообщений', `контактов ${o.chats} · новости`)}
        ${card('developer', 'dev-tests', 'code', 'Разработчик', (state.status ? state.status.plugins.length : '—'), 'плагинов Cordis', 'ядро · база данных · диагностика')}
      </div>
      <div class="section-title"><h2>Последние тренировки</h2>${o.sessions > o.recent.length ? `<span>показано ${o.recent.length} из ${o.sessions}</span>` : ''}</div>
      ${recent ? `<div class="card tight">${recent}</div>` : empty('target', 'Тренировок пока нет', 'Запишите тренировку в мобильном приложении — она появится здесь после синхронизации локальной базы.')}
      <div class="ai-bar" data-act="focus-ai" style="cursor:pointer">
        <span style="color:var(--accent)">${icon('ai', 16)}</span>
        <input placeholder="Спросить ассистента про тренировки, записи, здоровье…" readonly />
        <span class="dim">${icon('chevron', 14)}</span>
      </div>`;
  };

  PAGES.trainings = () => {
    const d = state.data, sessions = d.sessions;
    const head = pageHead('Тренировки', `${sessions.length} тренировок · ${d.overview.shots} выстрелов в базе`,
      `<button class="btn" data-act="refresh">${icon('refresh', 14)} Обновить</button>`);
    if (!sessions.length) {
      return head + empty('target', 'Тренировок пока нет',
        'Запустите тренировку в мобильном приложении Nexus на телефоне. После сохранения она появится здесь — база на компьютере общая.');
    }
    const list = sessions.map((s) => `
      <button class="sess-item ${s.id === state.sessionId ? 'active' : ''}" data-act="session" data-id="${esc(s.id)}">
        <div class="s-top"><span class="s-name">${esc(s.exercise || 'без упражнения')}</span><span class="s-date">${fmtDate(s.startedAt ?? s.finishedAt)}</span></div>
        <div class="s-bottom"><span>${s.shots} выстр.</span><span>серий ${s.series}</span><span style="margin-left:auto">средний ${fmtNum(s.avg)}</span></div>
      </button>`).join('');
    const x = state.sessionDetail;
    let detail = '';
    if (!x) {
      detail = empty('target', 'Нет данных тренировки', 'Выберите тренировку слева');
    } else {
      const series = seriesStats(x.shotsRows);
      const stats = [
        ['средний', fmtNum(x.avg), 'accent'], ['лучший', x.best != null ? x.best.toFixed(1) : '—', 'success'],
        ['выстрелов', String(x.shots)], ['серий', String(x.series)],
      ];
      detail = `
        <div class="card-head">
          <div><div class="card-title" style="font-size:16px">${esc(x.exercise || 'без упражнения')} ${x.code ? `<span class="dim mono" style="font-weight:400">· код ${esc(x.code)}</span>` : ''}</div>
            <div class="card-sub">${fmtDT(x.startedAt)} — ${x.finishedAt ? fmtTime(x.finishedAt) : 'идёт'} · ${x.status === 'finished' ? 'завершена' : esc(x.status)}</div></div>
          <div class="row wrap">${chip('accent', `${x.shots} выстр.`)}${x.face ? chip('', `${esc(x.face.name)}`) : ''}</div>
        </div>
        <div class="detail-target">
          <div class="target-svg">${targetSvg(x.face, x.shotsRows.filter((s) => s.counts && !s.trashed))}</div>
          <div class="detail-stats">
            ${stats.map(([l, v, c]) => `<div class="mini-stat"><div class="m-label">${l}</div><div class="m-value ${c || ''}" ${c ? `style="color:var(--${c === 'accent' ? 'accent' : 'success'})"` : ''}>${v}</div></div>`).join('')}
            ${x.face ? `<div class="mini-stat" style="grid-column:1/-1"><div class="m-label">мишень</div><div class="m-value" style="font-size:13px;font-weight:600">${esc(x.face.name)}</div>
              <div class="sc-label">дистанция ${x.face.distanceM} м · калибр ${x.face.caliberMm} мм · ${x.face.blankMm}×${x.face.blankMm} мм</div></div>` : ''}
          </div>
        </div>
        <hr class="soft"/>
        <div class="grid-2">
          <div>
            <div class="card-title" style="margin-bottom:6px">Серии</div>
            ${series.length ? `<table class="tbl"><thead><tr><th>Серия</th><th class="num">Выстр.</th><th class="num">Средний</th><th class="num">Лучший</th></tr></thead><tbody>
              ${series.map((s) => `<tr><td>№ ${s.series}</td><td class="num">${s.count}</td><td class="num">${s.avg.toFixed(2)}</td><td class="num">${s.best != null ? s.best.toFixed(1) : '—'}</td></tr>`).join('')}
            </tbody></table>` : '<div class="dim">Нет серийных данных</div>'}
          </div>
          <div>
            <div class="card-title" style="margin-bottom:6px">Выстрелы</div>
            <div style="max-height:190px;overflow:auto"><table class="tbl"><thead><tr><th class="num">№</th><th class="num">Сер.</th><th class="num">X, мм</th><th class="num">Y, мм</th><th class="num">Оценка</th></tr></thead><tbody>
              ${x.shotsRows.slice(0, 60).map((s) => `<tr><td class="num">${s.shot}</td><td class="num">${s.series}</td><td class="num">${s.x.toFixed(2)}</td><td class="num">${s.y.toFixed(2)}</td><td class="num">${s.score != null ? s.score.toFixed(1) : '—'}</td></tr>`).join('')}
            </tbody></table></div>
          </div>
        </div>
        ${x.comments.length ? `<hr class="soft"/><div class="card-title" style="margin-bottom:6px">Комментарии</div>${x.comments.map((c) => `<div class="note-line">${esc(c.text)}<div class="dim" style="font-size:10px;margin-top:4px">${esc(c.role)} · ${fmtDT(c.at)}</div></div>`).join('')}` : ''}`;
    }
    return `${head}
      <div class="split">
        <div class="sess-list">${list}</div>
        <div class="card">${detail}</div>
      </div>`;
  };

  PAGES.stats = () => {
    const d = state.data, o = d.overview;
    const withAvg = d.sessions.filter((s) => s.avg != null).slice().reverse();
    const points = withAvg.map((s) => ({ label: fmtDateShort(s.startedAt ?? s.finishedAt), value: s.avg }));
    const byEx = new Map();
    for (const s of d.sessions) {
      const g = byEx.get(s.exercise) || { name: s.exercise || 'без упражнения', n: 0, shots: 0, sum: 0, avgN: 0, best: null };
      g.n++; g.shots += s.shots;
      if (s.avg != null) { g.sum += s.avg; g.avgN++; }
      if (s.best != null && (g.best == null || s.best > g.best)) g.best = s.best;
      byEx.set(s.exercise, g);
    }
    const rows = [...byEx.values()].sort((a, b) => b.n - a.n);
    return `${pageHead('Статистика', 'Результаты по тренировкам из локальной базы')}
      ${kpiRow([
        ['Тренировок', o.sessions, 'всего'],
        ['Выстрелов', o.shots, 'в зачётных'],
        ['Средний результат', o.avg != null ? o.avg.toFixed(2) : '—', 'по тренировкам', 'accent'],
        ['Лучший выстрел', o.best != null ? o.best.toFixed(1) : '—', 'максимум', 'success'],
      ])}
      <div class="section-title"><h2>Средний результат по тренировкам</h2><span>${points.length} точек</span></div>
      <div class="card">${points.length ? lineChart(points) : empty('bars', 'Недостаточно данных', 'Нужна хотя бы одна тренировка с оценёнными выстрелами.')}</div>
      <div class="section-title"><h2>По упражнениям</h2></div>
      ${rows.length ? `<div class="card tight"><table class="tbl"><thead><tr><th>Упражнение</th><th class="num">Тренировок</th><th class="num">Выстрелов</th><th class="num">Средний</th><th class="num">Лучший</th></tr></thead><tbody>
        ${rows.map((g) => `<tr><td>${esc(g.name)}</td><td class="num">${g.n}</td><td class="num">${g.shots}</td><td class="num">${g.avgN ? (g.sum / g.avgN).toFixed(2) : '—'}</td><td class="num">${g.best != null ? g.best.toFixed(1) : '—'}</td></tr>`).join('')}
      </tbody></table></div>` : empty('bars', 'Нет данных', 'Тренировки ещё не записаны.')}`;
  };

  PAGES.athletes = () => `${pageHead('Спортсмены', 'Подключённые спортсмены тренера')}
    ${empty('users', 'Спортсмены не подключены', 'Подключение тренеров и спортсменов выполняется в мобильном приложении: сервер личной базы, ключ доступа и токен делятся между устройствами. В настольной версии показываются только ваши тренировки.')}`;

  PAGES.finals = () => {
    const finals = state.data.finals || [];
    return `${pageHead('Финалы', 'Проведённые финалы')}
      ${finals.length ? `<div class="grid-auto">${finals.map((f) => `<div class="card"><div class="card-title">${esc(f.format_id || 'финал')}</div><div class="card-sub">${fmtDT(f.finished_at)}</div><div class="k-value" style="font-size:20px;margin-top:8px">${f.user_total ?? '—'}</div><div class="k-hint">${f.user_place ? 'место ' + esc(f.user_place) : ''}</div></div>`).join('')}</div>`
        : empty('trophy', 'Финалов пока нет', 'Проведённые на телефоне финалы появятся здесь после синхронизации базы.')}`;
  };

  /* --- здоровье --- */
  function healthSelfCard() {
    const reports = state.data.selfReports || [];
    const today = reports.find((r) => r.day === todayKey());
    if (!today) {
      return `<div class="card"><div class="card-head"><div><div class="card-title">Самочувствие сегодня</div><div class="card-sub">Отметок за сегодня пока нет</div></div>${icon('heart', 16)}</div>
        <p class="muted" style="margin:0;font-size:12px">Запись самочувствия делается в мобильном приложении (7 шкал: настроение, энергия, сон, стресс, боль, аппетит, концентрация).</p></div>`;
    }
    const scales = [['mood', 'Настроение'], ['energy', 'Энергия'], ['sleep', 'Сон'], ['stress', 'Стресс'], ['pain', 'Боль'], ['appetite', 'Аппетит'], ['focus', 'Концентрация']];
    const vals = scales.map(([k]) => Number(today[k] ?? 0)).filter((v) => v > 0);
    const avg = vals.length ? vals.reduce((a, b) => a + b, 0) / vals.length : null;
    return `<div class="card"><div class="card-head"><div><div class="card-title">Самочувствие · ${fmtDate(today.day)}</div><div class="card-sub">${today.note ? esc(today.note) : '7 шкал'}</div></div>${chip('accent', avg != null ? 'средний балл ' + avg.toFixed(1) : 'без оценок')}</div>
      <div class="grid-2">${scales.map(([k, l]) => `<div class="row"><span class="muted grow">${l}</span><span class="mono">${Number(today[k] ?? 0)}/5</span></div>`).join('')}</div></div>`;
  }
  PAGES.health = () => {
    const o = state.data.overview;
    return `${pageHead('Здоровье', 'Нагрузка, питание и самочувствие')}
      ${kpiRow([
        ['Нагрузка', o.workouts, 'записей тренировок'],
        ['Питание', o.meals, 'приёмов пищи'],
        ['Медкарта', o.medical, 'записей'],
        ['Напоминания', o.reminders, 'включено'],
      ])}
      <div class="section-title"><h2>Сегодня</h2></div>
      <div class="grid-2">${healthSelfCard()}
        <div class="card"><div class="card-head"><div><div class="card-title">Быстрый переход</div><div class="card-sub">разделы здоровья</div></div></div>
          <div class="row wrap">
            <button class="btn" data-act="nav" data-space="health" data-section="health-activity">${icon('activity', 14)} Дневник нагрузок</button>
            <button class="btn" data-act="nav" data-space="health" data-section="calories">${icon('food', 14)} Приём пищи</button>
            <button class="btn" data-act="nav" data-space="health" data-section="medcard">${icon('shield', 14)} Медкарта</button>
          </div>
          <p class="dim" style="margin:12px 0 0;font-size:11px">Это дневник, а не медицинское заключение.</p>
        </div></div>`;
  };
  function rowsTable(cols, rows) {
    return `<div class="card tight"><table class="tbl"><thead><tr>${cols.map((c) => `<th class="${c.num ? 'num' : ''}">${esc(c.label)}</th>`).join('')}</tr></thead><tbody>${rows}</tbody></table></div>`;
  }
  PAGES['health-activity'] = () => {
    const w = state.data.workouts || [];
    return `${pageHead('Дневник нагрузок', 'Силовые и функциональные тренировки')}
      ${w.length ? rowsTable([{ label: 'Дата' }, { label: 'Тренировка' }, { label: 'Подходы', num: true }, { label: 'Повторы', num: true }, { label: 'Вес, кг', num: true }, { label: 'RPE', num: true }, { label: 'Мин', num: true }],
        w.map((x) => `<tr><td>${fmtDate(x.occurred_at)}</td><td>${esc(x.title || '')}</td><td class="num">${x.sets ?? '—'}</td><td class="num">${x.reps ?? '—'}</td><td class="num">${fmtNum(x.weight_kg, 1)}</td><td class="num">${x.rpe ?? '—'}</td><td class="num">${x.duration_min ?? '—'}</td></tr>`).join(''))
        : empty('activity', 'Записей о нагрузке пока нет', 'Дневник нагрузок ведётся в мобильном приложении. Здесь появятся записи после синхронизации.')}`;
  };
  PAGES.calories = () => {
    const m = state.data.meals || [];
    const sum = m.reduce((a, x) => ({ kcal: a.kcal + (x.kcal || 0), p: a.p + (x.protein_g || 0), f: a.f + (x.fat_g || 0), c: a.c + (x.carbs_g || 0) }), { kcal: 0, p: 0, f: 0, c: 0 });
    return `${pageHead('Анализатор калорий', 'Приёмы пищи и макросы')}
      ${m.length ? kpiRow([['Калорий', Math.round(sum.kcal), 'по записанным приёмам'], ['Белки, г', Math.round(sum.p)], ['Жиры, г', Math.round(sum.f)], ['Углеводы, г', Math.round(sum.c)]]) + rowsTable([{ label: 'Дата' }, { label: 'Приём' }, { label: 'Граммы', num: true }, { label: 'Ккал', num: true }, { label: 'Б', num: true }, { label: 'Ж', num: true }, { label: 'У', num: true }],
          m.map((x) => `<tr><td>${fmtDT(x.occurred_at)}</td><td>${esc(x.description || '')}</td><td class="num">${fmtNum(x.grams, 0)}</td><td class="num">${fmtNum(x.kcal, 0)}</td><td class="num">${fmtNum(x.protein_g, 0)}</td><td class="num">${fmtNum(x.fat_g, 0)}</td><td class="num">${fmtNum(x.carbs_g, 0)}</td></tr>`).join(''))
        : empty('food', 'Приёмов пищи пока нет', 'Записывайте приёмы пищи в мобильном приложении — они появятся здесь с калориями и макросами.')}`;
  };
  PAGES.medcard = () => {
    const m = state.data.medical || [];
    return `${pageHead('Медкарта', 'Локальные медицинские записи')}
      ${m.length ? rowsTable([{ label: 'Дата' }, { label: 'Дисциплина' }, { label: 'Вид' }, { label: 'Запись' }, { label: 'Доза' }, { label: 'Дней', num: true }],
        m.map((x) => `<tr><td>${fmtDate(x.occurred_at)}</td><td>${esc(x.discipline || '')}</td><td>${esc(x.kind || '')}</td><td>${esc(x.title || '')}${x.note ? ` <span class="dim">· ${esc(x.note)}</span>` : ''}</td><td>${esc(x.dose || '—')}</td><td class="num">${x.days ?? '—'}</td></tr>`).join(''))
        : empty('shield', 'Медкарта пуста', 'Записи ведутся в мобильном приложении и хранятся в личной базе; здесь они появятся после синхронизации.')}`;
  };

  /* --- знания --- */
  PAGES.refs = () => {
    const k = state.data.knowledge || [];
    return `${pageHead('Справочники', 'Документы базы знаний для ассистента')}
      ${k.length ? rowsTable([{ label: 'Название' }, { label: 'Файл' }, { label: 'Дата' }], k.map((x) => `<tr><td>${esc(x.title || '')}</td><td class="mono">${esc(x.file_name || '')}</td><td>${fmtDate(x.created_at)}</td></tr>`).join(''))
        : empty('book', 'Справочников пока нет', 'Документы справочника загружаются в мобильном приложении (раздел «ИИ → База знаний»). Здесь отображаются документы из общей базы.')}`;
  };
  PAGES.notes = () => {
    const notes = state.data.notes || [], inbox = state.data.inbox || [];
    const notesHtml = notes.length
      ? notes.map((n) => `<div class="note-line"><div style="font-weight:600">${esc(n.topic || 'без темы')}</div><div style="margin-top:3px;white-space:pre-wrap">${esc(String(n.body || '').slice(0, 400))}</div><div class="dim" style="font-size:10px;margin-top:4px">${fmtDT(n.updated_at || n.created_at)}</div></div>`).join('')
      : empty('notes', 'Заметок пока нет', 'Заметки о тренировках ведутся в мобильном приложении и в «Записях».');
    const inboxHtml = inbox.length
      ? rowsTable([{ label: 'Дата' }, { label: 'Текст' }, { label: 'Статус' }, { label: 'Пространство' }],
        inbox.map((x) => `<tr><td style="white-space:nowrap">${fmtDate(x.created_at)}</td><td>${esc(String(x.raw_text || '').slice(0, 160))}</td><td>${chip(x.status === 'new' ? 'warn' : x.status === 'parsed_failed' ? 'err' : '', esc(x.status || ''))}</td><td>${esc(x.space || '—')}</td></tr>`).join(''))
      : empty('notes', 'Записей пока нет', 'Голосовые и текстовые записи попадают сюда из мобильного приложения.');
    return `${pageHead('Заметки и записи', 'Личные заметки и неразобранные записи')}
      <div class="section-title"><h2>Заметки</h2><span>${notes.length}</span></div>
      <div class="card">${notesHtml}</div>
      <div class="section-title"><h2>Неразобранные записи</h2><span>${inbox.length ? `неразобранных: ${state.data.overview.inboxUnread}` : ''}</span></div>
      ${inboxHtml}`;
  };
  PAGES.drive = () => `${pageHead('Google Диск', 'Резервные копии и файлы')}
    <div class="card"><div class="card-head"><div><div class="card-title">Подключение Google Диска</div><div class="card-sub">В настольной версии доступ к Диску пока не настроен</div></div>${icon('cloud', 18)}</div>
      <p class="muted" style="font-size:12px;margin:0 0 12px">В мобильном приложении Nexus уже есть резервное копирование переписок и файлов в папку Nexus на Google Диске. Подключение выполняется там же (Настройки → Google Диск).</p>
      <button class="btn" data-act="open-url" data-url="https://drive.google.com">${icon('external', 14)} Открыть Google Диск</button></div>`;
  PAGES.pdf = () => `${pageHead('PDF-инструменты', 'Отчёты и документы')}
    ${empty('file', 'PDF-инструменты доступны в мобильном приложении', 'Отчёты по тренировкам (с мишенью, сериями и СТП) формируются в мобильном приложении Nexus. В настольной версии просмотр PDF и отчёты — в плане следующих обновлений.')}`;
  PAGES.models = () => `${pageHead('3D-модели', 'Каталог моделей и просмотр')}
    ${empty('cpu', 'Каталог 3D-моделей — в мобильном приложении', 'Просмотр STEP/GLB и каталог моделей уже работают в мобильной версии. Настольный просмотрщик появится позже.')}`;

  /* --- общение --- */
  PAGES.chats = () => {
    const chats = state.data.chats || { contacts: [], messages: [] };
    if (!chats.contacts.length) {
      return `${pageHead('Чаты', 'Мессенджер')}${empty('chat', 'Чатов пока нет', 'Мессенджер работает через личную базу Supabase. Войдите в него в мобильном приложении — контакты и переписка появятся здесь после синхронизации локальной базы.')}`;
    }
    const list = chats.contacts.map((c) => {
      const last = chats.messages.find((m) => m.contact_id === c.id);
      return `<div class="list-row" style="cursor:default"><div class="lr-ico">${icon('user', 15)}</div>
        <div class="grow"><div class="lr-title">${esc(c.nickname || '')}</div><div class="lr-sub">${esc(last ? String(last.text || '').slice(0, 80) : (c.about || 'нет сообщений'))}</div></div>
        <div class="lr-right">${last ? fmtDate(last.created_at) : ''}</div></div>`;
    }).join('');
    return `${pageHead('Чаты', `${chats.contacts.length} контактов · ${chats.messages.length} сообщений в локальной базе`)}
      <div class="card tight">${list}</div>`;
  };
  PAGES.news = () => `${pageHead('Новости', 'Лента новостей Nexus')}${empty('flag', 'Новостей пока нет', 'Лента подключается вместе с сервером новостей (модуль «Новости» в мобильном приложении).')}`;

  /* --- разработчик --- */
  PAGES['dev-plugins'] = () => {
    const st = state.status || { plugins: [], startedAt: '' };
    return `${pageHead('Плагины Cordis', 'Ядро выполняется в главном процессе Electron', `<button class="btn" data-act="refresh">${icon('refresh', 14)} Проверить</button>`)}
      ${kpiRow([['Ядро', st.ready === false ? 'нет базы' : 'работает', 'Cordis'], ['Плагинов', st.plugins.length, 'загружено'], ['Соединение с базой', st.ready ? 'есть' : 'нет', st.ready ? 'SQLite (чтение)' : 'база недоступна']])}
      <div class="section-title"><h2>Загруженные плагины</h2></div>
      <div class="grid-auto">${st.plugins.map((name) => `<div class="card"><div class="card-head"><div><div class="card-title mono">${esc(name)}</div><div class="card-sub">Cordis · активен</div></div>${chip('success', 'ready')}</div></div>`).join('')}</div>
      <div class="section-title"><h2>Как это устроено</h2></div>
      <div class="card"><p class="muted" style="margin:0;font-size:12px">Ядро Nexus Desktop — Cordis: сервисы <span class="mono">data</span>, <span class="mono">assistant</span>, <span class="mono">sync</span>, <span class="mono">contracts</span>, <span class="mono">plugins</span>. Интерфейс общается с ядром только через мост <span class="mono">window.nexus</span> (IPC). При закрытии окна плагины выгружаются в обратном порядке, соединение с SQLite закрывается.</p></div>`;
  };
  PAGES['dev-data'] = () => {
    const d = state.data, info = state.info || {};
    const o = d.overview;
    return `${pageHead('Данные', 'Локальная база SQLite — общая с мобильным приложением')}
      ${kpiRow([['Тренировок', o.sessions], ['Выстрелов', o.shots], ['Упражнений', o.exercises], ['Таблиц', (d.tables || []).length]])}
      <div class="section-title"><h2>Файл базы</h2></div>
      <div class="card tight"><div class="mono" style="font-size:11px;word-break:break-all">${esc(info.dbPath || d.dbPath || '—')}</div>
        <div class="dim" style="font-size:11px;margin-top:6px">Размер: ${fmtSize(d.dbSizeBytes || 0)} · доступ только на чтение</div></div>
      <div class="section-title"><h2>Таблицы</h2><span>${(d.tables || []).length}</span></div>
      <div class="card tight" style="max-height:360px;overflow:auto"><table class="tbl"><thead><tr><th>Таблица</th><th class="num">Записей</th></tr></thead><tbody>
        ${(d.tables || []).map((t) => `<tr><td class="mono">${esc(t.name)}</td><td class="num">${t.rows}</td></tr>`).join('')}</tbody></table></div>`;
  };
  PAGES['dev-services'] = () => {
    const s = state.data.services || [];
    return `${pageHead('Сервисы', 'Пользовательские сервисы из мобильного приложения')}
      ${s.length ? rowsTable([{ label: 'Название' }, { label: 'Метод' }, { label: 'URL' }], s.map((x) => `<tr><td>${esc(x.name || '')}</td><td class="mono">${esc(x.method || '')}</td><td class="mono">${esc(x.url || '')}</td></tr>`).join(''))
        : empty('link', 'Сервисов пока нет', 'Свои сервисы (URL и методы) добавляются в мобильном приложении. Настольная версия покажет их здесь и будет вызывать из ядра.')}`;
  };
  PAGES['dev-tests'] = () => {
    const diag = state.diag;
    const checks = diag ? diag.checks.map((c) => `<div class="list-row"><div class="lr-ico" style="color:${c.ok ? 'var(--success)' : 'var(--error)'}">${icon(c.ok ? 'check' : 'alert', 15)}</div><div class="grow"><div class="lr-title">${esc(c.name)}</div><div class="lr-sub mono" style="word-break:break-all">${esc(c.detail)}</div></div>${chip(c.ok ? 'success' : 'err', c.ok ? 'OK' : 'ошибка')}</div>`).join('') : '';
    return `${pageHead('Тесты', 'Проверка ядра, базы и целостности SQLite', `<button class="btn primary" data-act="run-diag">${icon('play', 14)} Запустить проверку</button>`)}
      ${diag ? `<div class="card">${checks}<div class="dim" style="font-size:11px;margin-top:10px">Проверено: ${fmtDT(diag.at)}</div></div>` : `<div class="card">${empty('terminal', 'Проверка ещё не запускалась', 'Нажмите «Запустить проверку» — ядро прочитает базу и проверит целостность SQLite через PRAGMA integrity_check.')}</div>`}`;
  };

  /* --- настройки --- */
  PAGES['set-appearance'] = () => `${pageHead('Внешний вид', 'Тема и панели рабочего пространства')}
    <div class="setting-card"><div><div class="s-name">Тема</div><div class="s-desc">Тёмная по умолчанию; светлая — для дневной работы</div></div>
      <div class="s-control"><div class="seg"><button class="${state.theme === 'dark' ? 'active' : ''}" data-act="set-theme" data-theme="dark">Тёмная</button><button class="${state.theme === 'light' ? 'active' : ''}" data-act="set-theme" data-theme="light">Светлая</button></div></div></div>
    <div class="setting-card"><div><div class="s-name">Боковая панель разделов</div><div class="s-desc">Показать список разделов текущего пространства (Ctrl+B)</div></div>
      <div class="s-control"><button class="switch ${state.sidebar ? 'on' : ''}" data-act="toggle-sidebar" aria-label="Боковая панель"></button></div></div>
    <div class="setting-card"><div><div class="s-name">Панель ассистента</div><div class="s-desc">Правая колонка с локальным ассистентом (Ctrl+J)</div></div>
      <div class="s-control"><button class="switch ${state.ai ? 'on' : ''}" data-act="toggle-ai" aria-label="Панель ассистента"></button></div></div>
    <p class="dim" style="font-size:11px">Масштаб интерфейса меняется сочетанием Ctrl+= / Ctrl+- средствами окна.</p>`;

  PAGES['set-ai'] = () => `${pageHead('Ассистент', 'Локальные ответы по базе')}
    <div class="setting-card"><div><div class="s-name">Локальный ассистент</div><div class="s-desc">Отвечает на вопросы о среднем результате, последней тренировке, записях и здоровье, считая по SQLite. Работает без сети и ключей.</div></div>
      <div class="s-control">${chip('success', 'включён')}</div></div>
    <div class="setting-card"><div><div class="s-name">Модель ИИ</div><div class="s-desc">Подключение облачных и локальных моделей к настольному приложению пока не настроено. Ответы ассистента сейчас строятся только по локальным данным.</div></div>
      <div class="s-control">${chip('', 'не подключена')}</div></div>`;

  PAGES['set-data'] = () => {
    const info = state.info || {};
    return `${pageHead('Данные', 'Хранилище и синхронизация')}
      <div class="setting-card"><div><div class="s-name">Локальная база</div><div class="s-desc mono" style="word-break:break-all">${esc(info.dbPath || '—')}</div></div>
        <div class="s-control"><button class="btn" data-act="refresh">${icon('refresh', 14)} Обновить</button></div></div>
      <div class="setting-card"><div><div class="s-name">Доступ</div><div class="s-desc">Настольная версия открывает базу только на чтение — изменения делает мобильное приложение. Это защищает данные от случайной порчи.</div></div>
        <div class="s-control">${chip('accent', 'только чтение')}</div></div>
      <div class="setting-card"><div><div class="s-name">Синхронизация</div><div class="s-desc">Облачная синхронизация (личная база Supabase) выполняется в мобильном приложении. Настольная версия видит уже синхронизированные данные в общей локальной базе.</div></div>
        <div class="s-control">${chip('', 'через приложение')}</div></div>`;
  };

  PAGES['set-modules'] = () => {
    const mods = [
      ['developer', 'Разработчик', 'Плагины Cordis, данные, тесты'],
      ['communication', 'Общение', 'Чаты и новости'],
      ['knowledge', 'Знания', 'Справочники, заметки, Диск, PDF, 3D'],
      ['health', 'Здоровье', 'Нагрузка, питание, медкарта'],
    ];
    return `${pageHead('Модули', 'Какие пространства показывать в рейке')}
      ${mods.map(([id, name, desc]) => `<div class="setting-card"><div><div class="s-name">${name}</div><div class="s-desc">${desc}</div></div>
        <div class="s-control"><button class="switch ${state.hiddenSpaces.includes(id) ? '' : 'on'}" data-act="toggle-space" data-space="${id}" aria-label="${name}"></button></div></div>`).join('')}
      <p class="dim" style="font-size:11px">Скрытые пространства не удаляются: данные остаются в базе, а пространство можно вернуть этим переключателем.</p>`;
  };

  PAGES['set-about'] = () => {
    const info = state.info || {}, st = state.status || {};
    return `${pageHead('О программе', 'Nexus Desktop')}
      <div class="card"><div class="row" style="gap:14px"><div class="rail-logo" style="margin:0">N</div>
        <div><div class="card-title" style="font-size:16px">Nexus Desktop</div><div class="card-sub">Настольное приложение для Windows · Electron + Cordis</div></div></div>
        <hr class="soft"/>
        <table class="tbl"><tbody>
          <tr><td class="dim">Версия</td><td class="mono">${esc(info.version || '—')}</td></tr>
          <tr><td class="dim">Electron</td><td class="mono">${esc(info.electron || window.nexus.version || '—')}</td></tr>
          <tr><td class="dim">Node.js</td><td class="mono">${esc(info.node || '—')}</td></tr>
          <tr><td class="dim">Платформа</td><td class="mono">${esc(info.platform || window.nexus.platform || '—')}</td></tr>
          <tr><td class="dim">Ядро Cordis</td><td class="mono">${st.plugins ? st.plugins.length + ' плагинов' : '—'}</td></tr>
          <tr><td class="dim">База данных</td><td class="mono">${st.ready ? 'подключена (чтение)' : 'недоступна'}</td></tr>
        </tbody></table></div>
      <p class="dim" style="font-size:11px;margin-top:12px">Данные берутся из локальной SQLite-базы мобильного приложения Nexus. Интерфейс написан отдельно под ПК и не использует мобильную вёрстку.</p>`;
  };

  PAGES.profile = () => {
    const o = state.data.overview;
    return `${pageHead('Профиль', 'Локальный профиль пользователя')}
      <div class="card"><div class="row" style="gap:14px"><div class="rail-logo" style="margin:0">N</div>
        <div><div class="card-title" style="font-size:16px">Основной пользователь</div><div class="card-sub">Профиль хранится в мобильном приложении и личной базе</div></div></div>
        <hr class="soft"/>
        ${kpiRow([['Тренировок', o.sessions], ['Выстрелов', o.shots], ['Записей', o.inbox], ['Заметок', o.notes]])}
      </div>
      <div class="section-title"><h2>Доступ читателям</h2></div>
      <div class="card"><p class="muted" style="margin:0;font-size:12px">Выдача токенов читателям (тренер, врач) и аудит доступа выполняются в мобильном приложении, раздел «Доступ читателям». Настольная версия показывает данные из общей локальной базы.</p></div>`;
  };

  /* ---------- отрисовка оболочки ---------- */
  function renderRail() {
    const spaces = visibleSpaces();
    const top = spaces.filter((s) => s.id !== 'settings' && s.id !== 'profile');
    const html = [];
    html.push(`<button class="rail-logo" data-act="nav" data-space="home" title="Nexus · Главная">N</button>`);
    for (const s of top) {
      const badge = s.id === 'communication' && state.data?.overview?.messages ? `<span class="badge">${state.data.overview.messages > 99 ? '99+' : state.data.overview.messages}</span>` : '';
      html.push(`<button class="rail-item ${state.space === s.id ? 'active' : ''}" data-act="nav" data-space="${s.id}" title="${esc(s.title)}">${icon(s.icon, 19)}${badge}</button>`);
    }
    html.push('<div class="rail-spacer"></div>');
    if (state.devMode) html.push(`<button class="rail-item" data-act="feedback" title="Отзыв разработчику">${icon('edit', 18)}</button>`);
    const set = spaces.find((s) => s.id === 'settings');
    if (set) html.push(`<button class="rail-item ${state.space === 'settings' ? 'active' : ''}" data-act="nav" data-space="settings" title="Настройки">${icon('settings', 19)}</button>`);
    const prof = spaces.find((s) => s.id === 'profile');
    if (prof) html.push(`<button class="rail-item ${state.space === 'profile' ? 'active' : ''}" data-act="nav" data-space="profile" title="Профиль">${icon('user', 19)}</button>`);
    const rail = $('#rail');
    rail.innerHTML = html.join('');
  }

  function renderTitlebar() {
    const sp = spaceById(state.space);
    const sec = sp.sections.find((s) => s.id === state.section) || sp.sections[0];
    const crumb = state.space === 'home' ? '' : ` <span class="tb-crumb">/ ${esc(sp.title)}${sec && sp.sections.length > 1 ? ' / ' + esc(sec.title) : ''}</span>`;
    const lampOk = !!state.data?.ready;
    $('#titlebar').innerHTML = `
      <div class="tb-title">Nexus Desktop${crumb}</div>
      <div class="spacer"></div>
      <button class="tb-search" data-act="palette">${icon('search', 14)}<span>Поиск по разделам и данным</span><kbd>Ctrl K</kbd></button>
      <button class="tb-chip ${state.ai ? 'on' : ''}" data-act="toggle-ai" title="Панель ассистента (Ctrl+J)">${icon('ai', 15)} ИИ</button>
      <button class="tb-chip" data-act="toggle-sidebar" title="Панель разделов (Ctrl+B)">${icon('panel', 15)} Разделы</button>
      <span class="tb-chip" title="Состояние ядра и базы">${icon('cpu', 15)} <span class="tb-lamp ${lampOk ? '' : 'off'}"></span></span>`;
  }

  function renderSidebar() {
    const sp = spaceById(state.space);
    const d = state.data;
    if (!state.sidebar || state.space === 'home') { $('#sidebar').innerHTML = ''; return; }
    const items = sp.sections.map((sec) => {
      const n = sec.count && d ? sec.count(d) : null;
      return `<button class="nav-item ${state.section === sec.id ? 'active' : ''}" data-act="nav" data-space="${sp.id}" data-section="${sec.id}">
        ${icon(sec.icon || sp.icon, 16)}<span class="grow">${esc(sec.title)}</span>${n ? `<span class="n-badge">${n}</span>` : ''}</button>`;
    }).join('');
    $('#sidebar').innerHTML = `
      <div class="sidebar-head"><div class="over">раздел</div><h2>${esc(sp.title)}</h2></div>
      <nav class="sidebar-nav">${items}</nav>
      <div class="sidebar-foot">
        <div class="row" style="gap:6px">${icon('database', 13)} <span>SQLite · ${d?.tables ? d.tables.length : '—'} таблиц</span></div>
        <div class="row" style="gap:6px;margin-top:4px">${icon('cpu', 13)} <span>Cordis · ${state.status ? state.status.plugins.length : '—'} плагинов</span></div>
      </div>`;
  }

  function renderMain() {
    let space = spaceById(state.space);
    if (!spaceAllowed(space.id)) space = spaceById('home');
    let sec = space.sections.find((s) => s.id === state.section);
    if (!sec) sec = space.sections[0];
    if (space.id !== state.space || sec.id !== state.section) {
      state.space = space.id; state.section = sec.id; saveUi();
    }
    const page = PAGES[sec.id] || (() => pageHead(sec.title, '') + empty('info', 'Раздел пока не готов', 'Этот раздел появится в следующих обновлениях.'));
    $('#main').innerHTML = `<div class="page fade-in">${page()}</div>`;
  }

  function renderAI() {
    const sp = spaceById(state.space);
    const sec = sp.sections.find((s) => s.id === state.section) || sp.sections[0];
    const ctx = state.space === 'home' ? 'Главная' : `${sp.title} · ${sec.title}`;
    const msgs = state.aiMsgs.length ? state.aiMsgs : [{ who: 'assistant', text: 'Привет! Я локальный ассистент Nexus. Ответы строю по базе на этом компьютере: средний результат, последняя тренировка, записи, здоровье.' }];
    $('#ai').innerHTML = `
      <div class="ai-head">${icon('ai', 16)}<div class="ai-title">Ассистент</div><button class="icon-btn" data-act="toggle-ai" title="Скрыть панель (Ctrl+J)">${icon('close', 16)}</button></div>
      <div class="ai-ctx"><div class="over">контекст экрана</div><div class="ctx-line"><span class="grow" style="font-size:12px">${esc(ctx)}</span><span class="dim" style="font-size:10px">локально</span></div></div>
      <div class="ai-msgs" id="aiMsgs">${msgs.map((m) => `<div class="msg ${m.who === 'user' ? 'user' : 'assistant'}"><div class="who">${m.who === 'user' ? 'вы' : 'nexus · локально'}</div>${esc(m.text)}</div>`).join('')}</div>
      <div class="ai-quick">
        ${['Средний результат', 'Последняя тренировка', 'Что в записях?', 'Здоровье'].map((q) => `<button data-act="ai-ask" data-q="${esc(q)}">${esc(q)}</button>`).join('')}
      </div>
      <div class="ai-input"><input id="aiInput" placeholder="Спросить по локальным данным…" autocomplete="off" spellcheck="false" value="${esc(state.aiDraft)}" /><button data-act="ai-send" title="Отправить">${icon('chevron', 16)}</button></div>
      <div class="ai-note">Модель ИИ пока не подключена — ответы по вашей локальной базе.</div>`;
    const el = $('#aiInput');
    if (el) {
      el.addEventListener('input', () => { state.aiDraft = el.value; });
      el.addEventListener('keydown', (e) => { if (e.key === 'Enter') { e.preventDefault(); sendAi(); } });
    }
    const msgsEl = $('#aiMsgs');
    if (msgsEl) msgsEl.scrollTop = msgsEl.scrollHeight;
  }

  function renderStatus() {
    const st = state.status || { plugins: [] };
    const d = state.data;
    const info = state.info || {};
    const dbOk = !!d?.ready;
    $('#statusbar').innerHTML = `
      <span class="row" style="gap:6px"><span class="tb-lamp ${st.ready === false ? 'off' : ''}"></span> Ядро Cordis · <b>${st.plugins ? st.plugins.length : '—'}</b> плагинов</span>
      <span class="st-sep"></span>
      <span class="row" style="gap:6px">${icon('database', 12)} SQLite: <b class="${dbOk ? 'st-ok' : 'st-bad'}">${dbOk ? 'подключена' : 'нет доступа'}</b>${d ? ` · ${d.overview.sessions} тренировок` : ''}</span>
      <span class="st-sep"></span><span class="dim">${dbOk ? 'локальные данные' : 'запустите приложение на телефоне'}</span>
      <span class="spacer"></span>
      <span class="mono">${esc((state.theme === 'dark') ? 'dark' : 'light')}</span>
      <span class="st-sep"></span><span>RU</span><span class="st-sep"></span><span class="mono">v${esc(info.version || '0.1.0')} · Electron ${esc(info.electron || '')}</span>`;
  }

  function renderShell() {
    const app = $('#app');
    app.classList.toggle('no-sidebar', !state.sidebar || state.space === 'home');
    app.classList.toggle('no-ai', !state.ai);
    document.documentElement.dataset.theme = state.theme;
    renderRail(); renderTitlebar(); renderSidebar(); renderMain(); renderAI(); renderStatus();
  }

  /* ---------- действия ---------- */
  async function ensureData() {
    state.info = await window.nexus.appInfo();
    state.status = await window.nexus.status();
    state.data = await window.nexus.call('data', 'bundle');
  }
  async function ensureSession() {
    const sessions = state.data?.sessions || [];
    if (!sessions.length) { state.sessionDetail = null; return; }
    if (!state.sessionId || !sessions.find((s) => s.id === state.sessionId)) state.sessionId = sessions[0].id;
    state.sessionDetail = await window.nexus.call('data', 'sessionDetail', [state.sessionId]);
  }
  async function navigate(spaceId, sectionId) {
    let sp = spaceById(spaceId);
    if (!spaceAllowed(sp.id)) sp = spaceById('home');
    const sec = sp.sections.find((s) => s.id === sectionId) || sp.sections[0];
    state.space = sp.id; state.section = sec.id;
    saveUi();
    if (sec.id === 'trainings') await ensureSession();
    renderShell();
    $('#main')?.focus?.();
  }
  async function selectSession(id) {
    state.sessionId = id;
    state.sessionDetail = await window.nexus.call('data', 'sessionDetail', [id]);
    if (state.section !== 'trainings') { state.space = 'shooting'; state.section = 'trainings'; saveUi(); }
    renderShell();
  }
  async function refreshAll() {
    await ensureData();
    if (state.section === 'trainings') await ensureSession();
    if (state.section === 'dev-tests') state.diag = await window.nexus.call('data', 'diagnostics');
    renderShell();
  }
  function toast(text) {
    const t = document.createElement('div');
    t.className = 'toast'; t.textContent = text;
    $('#toasts').appendChild(t);
    setTimeout(() => t.remove(), 2600);
  }
  async function sendAi(text) {
    const q = (text ?? state.aiDraft ?? '').trim();
    if (!q) return;
    state.aiMsgs.push({ who: 'user', text: q });
    state.aiDraft = '';
    renderAI();
    const pageName = spaceById(state.space).sections.find((s) => s.id === state.section)?.title || state.section;
    let answer = 'Не удалось получить ответ.';
    try {
      const res = await window.nexus.call('assistant', 'answer', [q, pageName]);
      answer = res?.text || answer;
    } catch (e) { answer = String(e); }
    state.aiMsgs.push({ who: 'assistant', text: answer });
    renderAI();
    setTimeout(() => $('#aiInput')?.focus(), 0);
  }
  function openFeedback() {
    showModal(`<h3>Отзыв разработчику</h3><p class="dim" style="font-size:12px">Режим разработчика: текст сохраняется в файл отзывов профиля.</p>
      <textarea id="fbText" placeholder="Что улучшить?"></textarea>
      <div class="modal-actions"><button class="btn ghost" data-act="modal-close">Отмена</button><button class="btn primary" data-act="fb-send">Отправить</button></div>`);
  }
  function showModal(html) { $('#modalBody').innerHTML = html; $('#modal').hidden = false; }
  function closeModal() { $('#modal').hidden = true; $('#modalBody').innerHTML = ''; }

  /* ---------- палитра ---------- */
  const palette = { open: false, items: [], sel: 0, timer: null };
  function paletteItems(q) {
    const out = [];
    const query = q.trim().toLowerCase();
    for (const sp of visibleSpaces()) {
      for (const sec of sp.sections) {
        const label = sp.id === 'home' ? sp.title : `${sp.title} · ${sec.title}`;
        if (!query || label.toLowerCase().includes(query)) {
          out.push({ kind: 'section', group: 'Разделы', title: label, sub: '', icon: sec.icon || sp.icon, space: sp.id, section: sec.id });
        }
      }
    }
    return out;
  }
  function renderPaletteList() {
    const groups = new Map();
    for (const it of palette.items) { if (!groups.has(it.group)) groups.set(it.group, []); groups.get(it.group).push(it); }
    const list = $('#paletteList');
    const html = [];
    let idx = 0;
    for (const [g, items] of groups) {
      html.push(`<div class="palette-group">${esc(g)}</div>`);
      for (const it of items) {
        const i = idx++;
        html.push(`<button class="palette-item ${i === palette.sel ? 'sel' : ''}" data-act="palette-go" data-idx="${i}">
          ${icon(it.icon || 'search', 15)}<span class="grow"><span class="p-title">${esc(it.title)}</span>${it.sub ? `<div class="p-sub">${esc(it.sub)}</div>` : ''}</span>
          <span class="p-right">${esc(it.right || '')}</span></button>`);
      }
    }
    list.innerHTML = html.length ? html.join('') : `<div class="palette-group">Ничего не найдено</div>`;
    $$('.palette-item', list).forEach((el) => { if (+el.dataset.idx === palette.sel) el.scrollIntoView({ block: 'nearest' }); });
  }
  async function openPalette() {
    palette.open = true;
    $('#palette').hidden = false;
    const input = $('#paletteInput');
    input.value = '';
    palette.items = paletteItems('');
    palette.sel = 0;
    renderPaletteList();
    setTimeout(() => input.focus(), 0);
  }
  function closePalette() {
    palette.open = false;
    $('#palette').hidden = true;
  }
  async function paletteSearch(q) {
    palette.items = paletteItems(q);
    if (q.trim().length >= 2) {
      try {
        const extra = await window.nexus.call('data', 'search', [q]);
        for (const r of extra) {
          const groups = { 'Упражнение': 'Упражнения', 'Тренировка': 'Тренировки', 'Заметка': 'Заметки', 'Запись': 'Записи', 'Контакт': 'Контакты' };
          palette.items.push({ kind: 'data', group: groups[r.group] || r.group, title: r.title, sub: r.subtitle, icon: r.group === 'Тренировка' ? 'target' : 'file', action: r.action });
        }
      } catch {}
    }
    palette.sel = 0;
    renderPaletteList();
  }
  async function paletteGo(i) {
    const it = palette.items[i];
    if (!it) return;
    closePalette();
    if (it.kind === 'section') await navigate(it.space, it.section);
    else if (it.kind === 'data') {
      const a = it.action || {};
      if (a.open === 'session' && a.id) await selectSession(a.id);
      else if (a.open === 'exercises') await navigate('shooting', 'trainings');
      else if (a.space) await navigate(a.space, a.section);
    }
  }

  /* ---------- события ---------- */
  const ACTIONS = {
    'nav': (ds) => navigate(ds.space, ds.section),
    'session': (ds) => selectSession(ds.id),
    'session-open': (ds) => selectSession(ds.id),
    'refresh': () => refreshAll(),
    'toggle-sidebar': () => { state.sidebar = !state.sidebar; saveUi(); renderShell(); },
    'toggle-ai': () => { state.ai = !state.ai; saveUi(); renderShell(); },
    'focus-ai': () => { if (!state.ai) { state.ai = true; saveUi(); renderShell(); } setTimeout(() => $('#aiInput')?.focus(), 0); },
    'set-theme': (ds) => { state.theme = ds.theme; saveUi(); renderShell(); },
    'toggle-space': (ds) => {
      const id = ds.space;
      state.hiddenSpaces = state.hiddenSpaces.includes(id) ? state.hiddenSpaces.filter((x) => x !== id) : [...state.hiddenSpaces, id];
      saveUi(); renderShell();
    },
    'palette': () => openPalette(),
    'palette-go': (ds) => paletteGo(+ds.idx),
    'ai-ask': (ds) => sendAi(ds.q),
    'ai-send': () => sendAi(),
    'run-diag': async () => {
      try { state.diag = await window.nexus.call('data', 'diagnostics'); }
      catch (e) { toast('Ошибка диагностики: ' + String(e)); }
      renderShell();
    },
    'feedback': () => openFeedback(),
    'fb-send': () => {
      const text = ($('#fbText')?.value || '').trim();
      if (text) window.nexus.sendFeedback(text).then(() => toast('Отзыв сохранён'));
      closeModal();
    },
    'modal-close': () => closeModal(),
    'open-url': (ds) => window.nexus.openExternal(ds.url || ''),
    'win': (ds) => window.nexus.win(ds.action),
  };
  document.addEventListener('click', (e) => {
    const t = e.target.closest('[data-act]');
    if (!t) {
      if (e.target.id === 'modal') closeModal();
      return;
    }
    const act = t.dataset.act;
    if (ACTIONS[act]) { e.preventDefault(); try { ACTIONS[act](t.dataset, t, e); } catch (err) { toast(String(err)); } }
  });
  document.addEventListener('keydown', (e) => {
    const mod = e.ctrlKey || e.metaKey;
    if (mod && e.key.toLowerCase() === 'k') { e.preventDefault(); openPalette(); return; }
    if (mod && e.key.toLowerCase() === 'b') { e.preventDefault(); ACTIONS['toggle-sidebar'](); return; }
    if (mod && e.key.toLowerCase() === 'j') { e.preventDefault(); ACTIONS['toggle-ai'](); return; }
    if (e.key === 'Escape') { if (palette.open) closePalette(); else if (!$('#modal').hidden) closeModal(); return; }
    if (palette.open) {
      const list = $$('.palette-item');
      if (e.key === 'ArrowDown') { e.preventDefault(); palette.sel = Math.min(palette.sel + 1, palette.items.length - 1); renderPaletteList(); }
      else if (e.key === 'ArrowUp') { e.preventDefault(); palette.sel = Math.max(palette.sel - 1, 0); renderPaletteList(); }
      else if (e.key === 'Enter') { e.preventDefault(); paletteGo(palette.sel); }
    }
  });
  document.addEventListener('input', (e) => {
    if (e.target.id === 'paletteInput') {
      const v = e.target.value;
      clearTimeout(palette.timer);
      if (!v.trim()) palette.items = paletteItems('');
      palette.timer = setTimeout(() => paletteSearch(v), v.trim() ? 140 : 0);
    }
  });
  $('#palette').addEventListener('mousedown', (e) => { if (e.target.id === 'palette') closePalette(); });

  /* ---------- старт ---------- */
  async function boot() {
    if (window.nexus.platform === 'win32') document.body.classList.add('platform-win');
    try {
      await ensureData();
      if ((state.data?.sessions || []).length) await ensureSession();
    } catch (e) {
      console.error(e);
      state.data = { ready: false, error: String(e), overview: { sessions: 0, shots: 0, exercises: 0, inboxUnread: 0, inbox: 0, notes: 0, workouts: 0, meals: 0, medical: 0, reminders: 0, chats: 0, messages: 0, finals: 0, knowledge: 0, avg: null, best: null, lastSession: null, recent: [], trend: [] }, sessions: [], exercises: [], inbox: [], reminders: [], workouts: [], meals: [], selfReports: [], medical: [], notes: [], knowledge: [], chats: { contacts: [], messages: [] }, finals: [], services: [], comments: [], tables: [] };
    }
    if (!spaceAllowed(state.space)) { state.space = 'home'; state.section = 'home'; }
    if (state.section === 'trainings') await ensureSession();
    renderShell();
  }
  boot();
})();
