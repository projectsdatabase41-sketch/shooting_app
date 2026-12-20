-- Демо-миниприложение Nexus: «Счётчик и таймер».
-- Запускать ПОСЛЕ sql/miniapps.sql (в SQL Editor личной базы).
-- Владелец = первый пользователь auth.users (личная база одного владельца).
-- Если знаете свой auth uid — подставьте его вместо подзапроса.

insert into public.miniapps (owner_id, title, icon, version, code, permissions)
select (select id from auth.users order by created_at limit 1),
       'Счётчик и таймер', 'task', 1, $app$<!DOCTYPE html>
<html lang="ru">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<title>Счётчик и таймер</title>
<style>
  * { box-sizing: border-box; -webkit-tap-highlight-color: transparent; }
  html, body { margin: 0; padding: 0; background: var(--nexus-bg, #101014); }
  body {
    color: var(--nexus-text, #f2f2f5);
    font-family: system-ui, -apple-system, "Segoe UI", Roboto, sans-serif;
    padding: 16px 16px 32px;
    min-height: 100vh;
  }
  h1 { font-size: 20px; margin: 4px 0 2px; }
  .muted { color: var(--nexus-muted, #9a9aa5); font-size: 13px; }
  .card {
    background: var(--nexus-surface, #1b1b22);
    border: 1px solid var(--nexus-border, #2c2c36);
    border-radius: var(--nexus-radius, 16px);
    padding: 18px;
    margin-top: 14px;
  }
  .big {
    font-size: 64px;
    font-weight: 700;
    text-align: center;
    line-height: 1.1;
    margin: 6px 0 12px;
    font-variant-numeric: tabular-nums;
  }
  .row { display: flex; gap: 10px; justify-content: center; flex-wrap: wrap; }
  button {
    font: inherit;
    font-weight: 600;
    border: none;
    border-radius: 14px;
    padding: 14px 18px;
    min-width: 64px;
    min-height: 48px;
    background: var(--nexus-surface-2, #262630);
    color: var(--nexus-text, #f2f2f5);
    cursor: pointer;
  }
  button.primary { background: var(--nexus-primary, #6c8cff); color: var(--nexus-on-primary, #08101f); }
  button:active { transform: scale(0.97); }
  .timer { font-size: 36px; text-align: center; margin: 4px 0 12px; font-variant-numeric: tabular-nums; }
  .status { margin-top: 12px; min-height: 18px; font-size: 12px; color: var(--nexus-muted, #9a9aa5); text-align: center; }
  .screen { display: none; }
  .screen.active { display: block; }
  .nav { display: flex; gap: 8px; margin-top: 14px; }
  .nav button { flex: 1; }
</style>
</head>
<body>
  <div id="screen-home" class="screen active">
    <h1>Счётчик</h1>
    <div class="muted">Данные хранятся в вашей личной базе.</div>
    <div class="card">
      <div class="big" id="count">0</div>
      <div class="row">
        <button id="minus" aria-label="Уменьшить">−</button>
        <button id="plus" class="primary" aria-label="Увеличить">+</button>
        <button id="reset">Сброс</button>
      </div>
      <div class="status" id="status"></div>
    </div>
    <div class="nav">
      <button onclick="show('screen-timer')">Таймер →</button>
    </div>
  </div>

  <div id="screen-timer" class="screen">
    <h1>Таймер</h1>
    <div class="muted">Идёт на смартфоне, в базу не пишется.</div>
    <div class="card">
      <div class="timer" id="timer">00:00</div>
      <div class="row">
        <button id="t-start" class="primary">Старт</button>
        <button id="t-pause">Пауза</button>
        <button id="t-reset">Сброс</button>
      </div>
    </div>
    <div class="nav">
      <button onclick="show('screen-home')">← Счётчик</button>
    </div>
  </div>

<script>
(function () {
  'use strict';
  var state = { count: 0 };
  var rev = 1;
  var saving = false;

  function $(id) { return document.getElementById(id); }
  function setStatus(text) { $('status').textContent = text || ''; }
  function render() { $('count').textContent = String(state.count); }
  function show(id) {
    var all = document.querySelectorAll('.screen');
    for (var i = 0; i < all.length; i++) all[i].classList.remove('active');
    $(id).classList.add('active');
  }
  window.show = show;

  function adopt(data, newRev) {
    state = Object.assign({ count: 0 }, data || {});
    if (typeof state.count !== 'number' || !isFinite(state.count)) state.count = 0;
    rev = newRev || rev;
    render();
  }

  async function init() {
    try {
      var st = await Nexus.loadState();
      adopt(st.data, st.rev || 1);
      if (st.pending) setStatus('Есть несохранённые изменения');
      else setStatus('Загружено');
      var fresh = await Nexus.pullState();
      if (fresh) {
        adopt(fresh.data, fresh.rev || rev);
        if (fresh.offline) setStatus('Нет сети — данные с устройства');
        else if (fresh.conflict) setStatus('Данные обновлены с другого устройства');
        else setStatus('Данные актуальны');
      }
    } catch (e) {
      setStatus('Мост недоступен: ' + (e && e.message ? e.message : e));
    }
  }

  async function persist() {
    if (saving) return;
    saving = true;
    try {
      var r = await Nexus.saveState(state, rev);
      if (r && r.ok === false && r.conflict) {
        adopt(r.data, r.rev);
        setStatus('Данные изменились в другом месте — показаны свежие');
      } else {
        rev = r.rev || rev;
        setStatus(r.pending ? 'Сохранено на устройстве (нет сети)' : 'Сохранено');
      }
    } catch (e) {
      setStatus('Ошибка сохранения: ' + (e && e.message ? e.message : e));
    } finally {
      saving = false;
    }
  }

  $('plus').addEventListener('click', function () { state.count += 1; render(); persist(); });
  $('minus').addEventListener('click', function () { state.count -= 1; render(); persist(); });
  $('reset').addEventListener('click', function () {
    state.count = 0; render(); persist();
  });

  // Таймер — локальный, на устройстве.
  var timerLeft = 0;       // секунды
  var timerRunning = false;
  var timerHandle = null;
  var timerTotal = 0;

  function fmt(s) {
    var m = Math.floor(s / 60);
    var r = s % 60;
    return (m < 10 ? '0' : '') + m + ':' + (r < 10 ? '0' : '') + r;
  }
  function drawTimer() { $('timer').textContent = fmt(timerLeft); }
  function tick() {
    if (!timerRunning) return;
    timerLeft += 1;
    drawTimer();
  }
  $('t-start').addEventListener('click', function () {
    if (timerRunning) return;
    if (timerLeft === 0) timerTotal = 0;
    timerRunning = true;
    if (timerHandle) clearInterval(timerHandle);
    timerHandle = setInterval(tick, 1000);
  });
  $('t-pause').addEventListener('click', function () {
    timerRunning = false;
    if (timerHandle) { clearInterval(timerHandle); timerHandle = null; }
  });
  $('t-reset').addEventListener('click', function () {
    timerRunning = false;
    if (timerHandle) { clearInterval(timerHandle); timerHandle = null; }
    timerLeft = 0;
    drawTimer();
  });

  render();
  drawTimer();
  init();
})();
</script>
</body>
</html>
$app$, '{}'::jsonb
where not exists (
  select 1 from public.miniapps where title = 'Счётчик и таймер'
);

select id, title, version, length(code) as code_chars, rev
from public.miniapps order by updated_at desc;
