(() => {
  'use strict';

  const root = document.getElementById('reviewPage');
  const find = selector => root.querySelector(selector);
  const el = (tag, className, text) => {
    const node = document.createElement(tag);
    if (className) node.className = className;
    if (text !== undefined) node.textContent = text;
    return node;
  };

  // Only constant markup goes through innerHTML. Notes and task snapshots are plain text.
  root.innerHTML = `
    <div class="review-heading">
      <div class="review-logo">
        <svg aria-hidden="true" viewBox="0 0 24 24"><path d="M4 4v14a2 2 0 0 0 2 2h15M9 15V10m5 5V5m5 10V8" /></svg>
      </div>
      <h1>每日回顾</h1>
      <span id="reviewTimer" hidden></span>
      <button type="button" class="review-back secondary">
        <svg aria-hidden="true" viewBox="0 0 24 24"><path d="M20 12H4m7-7-7 7 7 7"/></svg>返回计时器
      </button>
    </div>
    <div class="review-content">
      <div class="review-left">
        <section class="review-overview card" aria-label="专注时长">
          <div class="review-summary" aria-live="polite">
            <div class="review-date"></div>
            <div class="review-duration"></div>
            <div class="review-stats"></div>
          </div>
          <div class="review-chart">
            <div class="review-axis"><span>最近 7 天</span><span>单位 · 分钟</span></div>
            <div class="review-week" role="group" aria-label="最近七天的专注时长"></div>
          </div>
        </section>
        <section class="review-detail card" aria-labelledby="reviewRecordsTitle">
          <div class="review-subhead">
            <h2 id="reviewRecordsTitle">
              <svg aria-hidden="true" viewBox="0 0 24 24"><circle cx="12" cy="12" r="9"/><path d="M12 7v5l3.7 2.2"/></svg>专注记录
            </h2>
            <div class="review-tabs" role="group" aria-label="记录分组">
              <button type="button" data-review-mode="tasks" aria-pressed="true">按任务</button>
              <button type="button" data-review-mode="time" aria-pressed="false">按时间</button>
            </div>
          </div>
          <div class="review-records" aria-live="polite" tabindex="0"></div>
        </section>
      </div>
      <div class="review-right">
        <section class="review-month card" aria-label="月度日历">
          <div class="review-month-head">
            <button type="button" class="review-prev-month" aria-label="上个月" title="上个月">
              <svg aria-hidden="true" viewBox="0 0 24 24"><path d="m15 5-7 7 7 7"/></svg>
            </button>
            <h2 class="review-month-title" aria-live="polite"></h2>
            <button type="button" class="review-next-month" aria-label="下个月" title="下个月">
              <svg aria-hidden="true" viewBox="0 0 24 24"><path d="m9 5 7 7-7 7"/></svg>
            </button>
            <button type="button" class="review-today" aria-label="回到今天">今天</button>
          </div>
          <div class="review-month-stats"></div>
          <div class="review-weekdays" aria-hidden="true">
            <span>一</span><span>二</span><span>三</span><span>四</span><span>五</span><span>六</span><span>日</span>
          </div>
          <div class="review-calendar" role="group" aria-label="按日期查看专注记录"></div>
          <div class="review-key" aria-hidden="true">
            <span><i class="review-focus-dot"></i>有专注记录</span>
            <span><i class="review-note-dot"></i>有复盘</span>
          </div>
        </section>
        <section class="review-memo card">
          <div class="review-subhead">
            <label for="reviewNote">
              <svg aria-hidden="true" viewBox="0 0 24 24"><path d="m16.5 4.5 3 3M4 20l4.2-1L21 6.2a2.1 2.1 0 0 0-3-3L5 16Z"/></svg>一句话复盘
            </label>
            <span class="review-note-status">自动保存</span>
          </div>
          <textarea id="reviewNote" rows="3" maxlength="500" spellcheck="false" placeholder="今天有什么想记下来？"></textarea>
        </section>
      </div>
    </div>`;

  const calendar = find('.review-calendar');
  const week = find('.review-week');
  const records = find('.review-records');
  const note = find('#reviewNote');
  const tabs = [...root.querySelectorAll('[data-review-mode]')];
  const palette = ['var(--accent)', 'var(--review-mint)', 'var(--review-violet)', 'var(--review-gold)', 'var(--review-pink)'];
  const drafts = new Map();
  let today, selected, month;
  let days = {};
  let mode = 'tasks';

  // A day is a calendar key from Swift. UTC arithmetic avoids local DST shifts.
  const dateOf = key => new Date(key + 'T12:00:00Z');
  const keyOf = date => date.toISOString().slice(0, 10);
  const firstOfMonth = key => key.slice(0, 7) + '-01';
  const weekday = key => '周' + '日一二三四五六'[dateOf(key).getUTCDay()];
  function shift(key, days, months = 0) {
    const date = dateOf(key);
    if (months) date.setUTCMonth(date.getUTCMonth() + months);
    if (days) date.setUTCDate(date.getUTCDate() + days);
    return keyOf(date);
  }
  function labelDay(key) {
    const [year, month, day] = key.split('-').map(Number);
    return (year !== Number(today.slice(0, 4)) ? year + ' 年 ' : '') + month + ' 月 ' + day + ' 日';
  }
  function labelDuration(minutes) {
    const parts = [];
    if (minutes >= 60) parts.push(Math.floor(minutes / 60) + ' 小时');
    if (minutes % 60 || !minutes) parts.push(minutes % 60 + ' 分钟');
    return parts.join(' ');
  }

  const noteFor = key => drafts.get(key) ?? days[key]?.note ?? '';
  const sumMinutes = entries => entries.reduce((sum, e) => sum + e.minutes, 0);
  function totals(key) {
    const day = days[key];
    const entries = day?.entries || [];
    return {
      minutes: day?.minutes ?? sumMinutes(entries),
      sessions: day?.sessions ?? entries.length
    };
  }

  function drawSummary() {
    const { minutes, sessions } = totals(selected);
    const previous = totals(shift(selected, -1)).minutes;
    const diff = minutes - previous;
    const comparison = selected === today ? '昨天全天 ' + previous + ' 分钟'
      : diff ? '比前一天' + (diff > 0 ? '多 ' : '少 ') + Math.abs(diff) + ' 分钟' : '与前一天持平';
    find('.review-date').replaceChildren(
      labelDay(selected), el('span', '', weekday(selected) + (selected === today ? ' · 今天' : ''))
    );
    const duration = find('.review-duration');
    duration.replaceChildren();
    if (minutes >= 60) duration.append(el('strong', '', Math.floor(minutes / 60)), ' 小时 ');
    if (minutes % 60 || !minutes) duration.append(el('strong', '', minutes % 60), ' 分钟');
    find('.review-stats').replaceChildren(
      el('strong', '', sessions + ' 个番茄'), el('span', '', comparison)
    );
  }

  function markDay(button) {
    const key = button.dataset.day;
    const { minutes, sessions } = totals(key);
    const memo = Boolean(noteFor(key).trim());
    const label = [labelDay(key), weekday(key)];
    if (key === today) label.push('今天');
    if (key <= today) label.push('专注 ' + minutes + ' 分钟', sessions + ' 个番茄');
    if (memo) label.push('有复盘');
    button.title = label.join('，');
    button.setAttribute('aria-label', button.title);
    button.classList.toggle('has-record', Boolean(sessions || minutes));
    button.classList.toggle('has-note', memo);
  }

  function dayButton(key) {
    const button = el('button');
    button.type = 'button';
    button.dataset.day = key;
    button.disabled = key > today;
    button.setAttribute('aria-pressed', String(key === selected));
    if (key === today) button.setAttribute('aria-current', 'date');
    markDay(button);
    return button;
  }

  function drawWeek() {
    const weekDays = Array.from({length: 7}, (_, i) => shift(today, i - 6));
    const max = Math.max(1, ...weekDays.map(key => totals(key).minutes));
    week.replaceChildren(...weekDays.map(key => {
      const minutes = totals(key).minutes;
      const button = dayButton(key);
      const track = el('span', 'review-bar');
      const bar = el('i');
      bar.style.height = (minutes / max * 100) + '%';
      if (!minutes) bar.className = 'is-zero';
      track.append(bar);
      button.append(el('span', '', minutes), track,
        el('span', 'review-day-label', key === today ? '今天' : Number(key.slice(-2)) + '日'));
      return button;
    }));
  }

  function drawMonth() {
    const first = dateOf(month);
    const year = first.getUTCFullYear();
    const number = first.getUTCMonth() + 1;
    find('.review-month-title').textContent = year + ' 年 ' + number + ' 月';
    find('.review-next-month').disabled = month >= firstOfMonth(today);
    find('.review-prev-month').disabled = month <= '0001-01-01';
    const offset = (first.getUTCDay() + 6) % 7;
    const count = dateOf(shift(shift(month, 0, 1), -1)).getUTCDate();
    let minutes = 0, sessions = 0;
    const dates = document.createDocumentFragment();
    const tabDay = firstOfMonth(selected) === month ? selected : month;
    for (let i = 0; i < count; i++) {
      const key = shift(month, i);
      const button = dayButton(key);
      const dots = el('span', 'review-dot-pair');
      dots.append(el('i', 'review-focus-dot'), el('i', 'review-note-dot'));
      button.append(String(i + 1), dots);
      button.tabIndex = key === tabDay ? 0 : -1;
      if (!i) button.style.gridColumnStart = String(offset + 1);
      if (!button.disabled) {
        const total = totals(key);
        minutes += total.minutes;
        sessions += total.sessions;
      }
      dates.append(button);
    }
    calendar.replaceChildren(dates);
    find('.review-month-stats').replaceChildren(
      '月累计 ', el('strong', '', labelDuration(minutes)), ' · ', el('strong', '', sessions + ' 个番茄')
    );
  }

  function titleCell(title, color) {
    const cell = el('span', 'review-task-name');
    const swatch = el('i');
    swatch.style.backgroundColor = color;
    cell.append(swatch, el('span', '', title));
    return cell;
  }
  function timeCell(entry) {
    const { start, end } = entry;
    const clock = wall => wall.slice(11, 16);
    const cell = el('span', 'review-time');
    cell.title = start + ' – ' + end;
    if (start.slice(0, 10) !== end.slice(0, 10)) {
      const dateTime = wall => wall.slice(5, 10).replace('-', '/') + ' ' + clock(wall);
      cell.append(el('span', '', dateTime(start)), el('span', '', '至 ' + dateTime(end)));
    } else {
      cell.textContent = clock(start) + ' – ' + clock(end);
    }
    return cell;
  }
  function recordRow(name, count, minutes, time = null) {
    const row = el('div', time ? 'review-row review-by-time' : 'review-row');
    if (time) row.append(time, name);
    else row.append(name, el('span', 'review-count', count + ' 个番茄'));
    row.append(el('strong', 'review-minutes', minutes + ' 分钟'));
    return row;
  }
  const titleOf = e => e.taskID ? (e.title || '未命名任务') : '未指定任务';
  function drawRecords() {
    const { minutes, sessions } = totals(selected);
    const entries = [...(days[selected]?.entries || [])].sort((a, b) => a.start.localeCompare(b.start));
    find('.review-tabs').hidden = !entries.length;
    for (const tab of tabs) tab.setAttribute('aria-pressed', String(tab.dataset.reviewMode === mode));
    if (!entries.length) {
      const legacy = minutes || sessions;
      const empty = el('div', 'review-empty');
      empty.append(
        el('strong', '', legacy ? '仅有当日汇总' : '这一天没有完成的番茄'),
        el('span', '', legacy ? '旧版只保存了番茄数和总时长，没有每轮的时间与任务。' : '休息或跳过的时段不计入专注时间。')
      );
      records.replaceChildren(empty);
      return;
    }
    const groups = new Map();
    for (const entry of entries) {
      if (!groups.has(entry.taskID)) groups.set(entry.taskID, { minutes: 0, sessions: 0 });
      const group = groups.get(entry.taskID);
      group.title = titleOf(entry);
      group.minutes += entry.minutes;
      group.sessions++;
    }
    const ranked = [...groups.values()].sort((a, b) => b.minutes - a.minutes);
    ranked.forEach((g, i) => { g.color = palette[i % palette.length]; });
    const missingCount = Math.max(0, sessions - entries.length);
    const missingMinutes = Math.max(0, minutes - sumMinutes(entries));
    const legacy = missingCount || missingMinutes;
    const output = document.createDocumentFragment();
    if (mode === 'tasks') {
      const stack = el('div', 'review-stack');
      stack.setAttribute('aria-hidden', 'true');
      const segment = (title, color, length) => {
        if (!length) return;
        const bar = el('i');
        bar.style.flexGrow = String(length);
        bar.style.backgroundColor = color;
        bar.title = title + ' · ' + length + ' 分钟';
        stack.append(bar);
      };
      output.append(stack);
      for (const group of ranked) {
        segment(group.title, group.color, group.minutes);
        output.append(recordRow(titleCell(group.title, group.color), group.sessions, group.minutes));
      }
      if (legacy) segment('旧版汇总', 'var(--muted)', missingMinutes);
    } else {
      for (const e of entries) {
        const title = titleCell(titleOf(e), groups.get(e.taskID).color);
        output.append(recordRow(title, 1, e.minutes, timeCell(e)));
      }
    }
    if (legacy) {
      const row = recordRow(titleCell('旧版汇总（无明细）', 'var(--muted)'), missingCount, missingMinutes);
      row.classList.add('review-legacy');
      output.append(row);
    }
    records.replaceChildren(output);
  }

  function noteStatus() {
    const when = selected === today ? '今天' : selected.slice(5).replace('-', '/');
    find('.review-note-status').textContent = when + ' · 自动保存 · ' + note.value.length + '/500';
  }
  function draw({ replaceNote = true, scrollTop = false } = {}) {
    drawSummary();
    drawWeek();
    drawMonth();
    drawRecords();
    if (scrollTop) records.scrollTop = 0;
    if (replaceNote && note.value !== noteFor(selected)) note.value = noteFor(selected);
    note.placeholder = selected === today ? '今天有什么想记下来？' : '这一天有什么想记下来？';
    noteStatus();
  }

  function selectDay(day) {
    if (day > today || day < '0001-01-01') return;
    const changed = day !== selected;
    selected = day;
    month = firstOfMonth(day);
    draw({ replaceNote: changed, scrollTop: changed });
  }
  function moveMonth(delta) {
    const next = shift(month, 0, delta);
    if (next < '0001-01-01' || next > firstOfMonth(today)) return;
    month = next;
    drawMonth();
  }
  find('.review-back').addEventListener('click', () => window.closeReview());
  find('.review-today').addEventListener('click', () => selectDay(today));
  find('.review-prev-month').addEventListener('click', () => moveMonth(-1));
  find('.review-next-month').addEventListener('click', () => moveMonth(1));
  for (const area of [calendar, week]) {
    area.addEventListener('click', event => {
      const button = event.target.closest('[data-day]');
      if (!button || button.disabled) return;
      const focused = document.activeElement === button;
      selectDay(button.dataset.day);
      if (focused) area.querySelector('[aria-pressed="true"]')?.focus({preventScroll: true});
    });
  }
  calendar.addEventListener('keydown', event => {
    const steps = { ArrowLeft: -1, ArrowRight: 1, ArrowUp: -7, ArrowDown: 7 };
    const delta = steps[event.key];
    if (!delta || !event.target.dataset.day) return;
    event.preventDefault();
    const day = shift(event.target.dataset.day, delta);
    if (day > today || day < '0001-01-01') return;
    selectDay(day);
    calendar.querySelector('[aria-pressed="true"]').focus({preventScroll: true});
  });
  for (const tab of tabs) {
    tab.addEventListener('click', () => {
      mode = tab.dataset.reviewMode;
      drawRecords();
      records.scrollTop = 0;
    });
  }

  note.addEventListener('input', () => {
    if (!selected) return;
    drafts.set(selected, note.value);
    noteStatus();
    for (const button of root.querySelectorAll('[aria-pressed="true"][data-day]')) markDay(button);
    window.saveReviewNote(selected, note.value);
  });

  window.renderReview = (payload, resetDate = false) => {
    today = payload.today;
    days = payload.days || {};
    // Keep local edits if a timer update crosses an in-flight note save.
    for (const [key, value] of drafts) {
      if (value === (days[key]?.note || '')) drafts.delete(key);
    }
    const reset = !selected || resetDate || selected > today;
    if (reset) {
      selected = today;
      month = firstOfMonth(today);
      mode = 'tasks';
    } else if (month > firstOfMonth(today)) {
      month = firstOfMonth(today);
    }
    draw({ replaceNote: reset || document.activeElement !== note, scrollTop: reset });
  };
})();
