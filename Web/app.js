(() => {
  'use strict';

  const byId = id => document.getElementById(id);
  const all = selector => document.querySelectorAll(selector);
  const themes = [...all('[data-theme-btn]')];
  const modes = [...all('[data-mode]')];
  const storageKey = 'focus_space_state_v1';
  const circumference = 2 * Math.PI * 96;
  const state = {
    theme: 'midnight',
    activeTaskId: 't1',
    tasks: [
      { id: 't1', title: '整理今天的核心待办事项', done: false },
      { id: 't2', title: '深度阅读或编写代码 25 分钟', done: false }
    ]
  };

  // Swift owns the current session and all statistics.
  function send(action, value) {
    const message = value === undefined ? { action } : { action, value };
    window.webkit?.messageHandlers?.tomato?.postMessage(message);
  }

  let toastTimeout;
  function showToast(message) {
    const toast = byId('toast');
    toast.textContent = message;
    toast.hidden = false;
    clearTimeout(toastTimeout);
    toastTimeout = setTimeout(() => { toast.hidden = true; }, 2600);
  }
  window.showToast = showToast;

  // The timer stays mounted while browsing history, so the sound mixer and drafts survive.
  const reviewPage = byId('reviewPage');
  const frame = document.querySelector('.frame');
  let focusTitle = null;
  let currentStatus = '';
  function updateMiniTimer() {
    const label = byId('reviewTimer');
    if (label) {
      label.hidden = !currentStatus;
      label.textContent = currentStatus;
    }
  }
  function requestReview() { send('review'); }
  const orbSwitch = byId('showOrbBtn');
  orbSwitch.addEventListener('click', () => send('toggleOrb'));
  function updateOrbSwitch(enabled) {
    if (!orbSwitch.disabled && orbSwitch.getAttribute('aria-checked') === String(enabled)) return;
    orbSwitch.setAttribute('aria-checked', String(enabled));
    orbSwitch.title = enabled ? '关闭悬浮球（⌘3）' : '开启悬浮球并始终置顶（⌘3）';
    orbSwitch.disabled = false;
  }
  byId('openReviewBtn').addEventListener('click', requestReview);
  byId('todayStats').addEventListener('click', requestReview);
  window.saveReviewNote = (day, text) => send('note', { day, text });
  window.receiveReview = (payload, resetDate) => {
    const opening = reviewPage.hidden;
    frame.hidden = true;
    reviewPage.hidden = false;
    document.body.classList.add('review-open');
    if (opening) byId('toast').hidden = true;
    window.renderReview(payload, resetDate);
    updateMiniTimer();
    if (opening) {
      window.scrollTo(0, 0);
      reviewPage.querySelector('.review-back')?.focus({preventScroll: true});
    }
  };
  window.closeReview = () => {
    if (reviewPage.hidden) return;
    reviewPage.hidden = true;
    frame.hidden = false;
    document.body.classList.remove('review-open');
    window.scrollTo(0, 0);
    send('reviewClosed');
    byId('openReviewBtn').focus({preventScroll: true});
  };
  document.addEventListener('keydown', event => {
    if (event.key === 'Escape' && !event.isComposing && !reviewPage.hidden) {
      event.preventDefault();
      window.closeReview();
    }
  });

  function loadPreferences() {
    try {
      const saved = JSON.parse(localStorage.getItem(storageKey));
      if (!saved) return;
      if (themes.some(b => b.dataset.themeBtn === saved.theme)) {
        state.theme = saved.theme;
      }
      if (Array.isArray(saved.tasks)) {
        state.tasks = saved.tasks
          .filter(t => t && typeof t.id === 'string' && typeof t.title === 'string')
          .map(t => ({ id: t.id, title: t.title.slice(0, 60), done: t.done === true }));
        state.activeTaskId = state.tasks.some(t => t.id === saved.activeTaskId)
          ? saved.activeTaskId : state.tasks[0]?.id ?? null;
      }
    } catch {
      showToast('未能读取上次的主题和清单');
    }
  }

  function persistState() {
    try {
      localStorage.setItem(storageKey, JSON.stringify(state));
    } catch {
      showToast('无法保存主题和清单，退出后可能丢失更改');
    }
  }

  function applyTheme(name) {
    state.theme = name;
    document.body.classList.add('changing-theme');
    document.body.dataset.theme = name;
    for (const btn of themes) {
      btn.setAttribute('aria-pressed', String(btn.dataset.themeBtn === name));
    }
    send('theme', name);
    // Commit text, icons and backgrounds together even if WebKit suspends animations.
    void document.body.offsetWidth;
    document.body.classList.remove('changing-theme');
  }

  const pad = n => String(n).padStart(2, '0');
  function updateClock() {
    const now = new Date();
    const time = pad(now.getHours()) + ':' + pad(now.getMinutes());
    const text = '本地时间 ' + time;
    if (byId('clockTime').textContent !== text) byId('clockTime').textContent = text;
  }

  function drawDial() {
    for (let i = 0; i < 60; i++) {
      const line = document.createElementNS('http://www.w3.org/2000/svg', 'path');
      const major = i % 5 === 0;
      line.setAttribute('d', major ? 'M110 25v6' : 'M110 25v2');
      line.setAttribute('transform', 'rotate(' + i * 6 + ' 110 110)');
      if (major) line.classList.add('major');
      byId('ticks').append(line);
    }
    byId('progressRing').setAttribute('stroke-dasharray', String(circumference));
  }

  window.receiveTimer = s => {
    updateOrbSwitch(s.orbEnabled);
    const remaining = Math.max(0, s.remainingSec);
    const ratio = s.durationSec > 0 ? Math.min(remaining / s.durationSec, 1) : 0;
    const paused = !s.isRunning && remaining < s.durationSec;
    const phase = s.mode === 'focus' ? '专注' : '休息';
    byId('timerDisplay').textContent = pad(Math.floor(remaining / 60)) + ':' + pad(remaining % 60);
    currentStatus = s.isRunning || paused
      ? (paused ? '已暂停' : phase) + ' ' + byId('timerDisplay').textContent : '';
    updateMiniTimer();
    if (focusTitle !== (s.focusTitle ?? null)) {
      focusTitle = s.focusTitle ?? null;
      renderTarget();
    }
    byId('progressRing').setAttribute('stroke-dashoffset', String(circumference * (1 - ratio)));
    byId('toggleIcon').setAttribute('href', s.isRunning ? '#pause' : '#play');
    byId('toggleLabel').textContent = s.isRunning ? '暂停计时' : (paused ? '继续' : '开始') + phase;
    byId('timerStatus').textContent = s.isRunning ? phase + '中' : (paused ? '已暂停' : '准备' + phase);
    byId('timerStatus').classList.toggle('running', s.isRunning);
    byId('completedCount').textContent = s.completedSessions;
    byId('totalMinutes').textContent = s.totalFocusMinutes;
    byId('minusMinBtn').disabled = s.isRunning || s.durationSec <= 300;
    byId('plusMinBtn').disabled = s.isRunning || s.durationSec >= 5400;
    for (const btn of modes) {
      btn.setAttribute('aria-pressed', String(btn.dataset.mode === s.mode));
    }
    if (s.message) showToast(s.message);
    updateClock();
  };

  for (const btn of themes) {
    btn.addEventListener('click', () => {
      applyTheme(btn.dataset.themeBtn);
      persistState();
    });
  }
  for (const btn of modes) {
    btn.addEventListener('click', () => {
      if (btn.getAttribute('aria-pressed') !== 'true') send('select', btn.dataset.mode);
    });
  }
  byId('toggleTimerBtn').addEventListener('click', () => send('toggle'));
  byId('resetTimerBtn').addEventListener('click', () => send('reset'));
  byId('skipTimerBtn').addEventListener('click', () => send('skip'));
  byId('minusMinBtn').addEventListener('click', () => send('adjust', -5));
  byId('plusMinBtn').addEventListener('click', () => send('adjust', 5));

  // Audio is synthesized entirely on-device. The native app plays completion sounds.
  let audioCtx;
  let suspendTimeout;
  const soundNodes = {};
  function ensureAudioCtx() {
    clearTimeout(suspendTimeout);
    if (!audioCtx) audioCtx = new (window.AudioContext || window.webkitAudioContext)();
    if (audioCtx.state !== 'running') audioCtx.resume().catch(() => showToast('未能播放环境音'));
    return audioCtx;
  }

  function createNoiseChannel(type) {
    const ctx = ensureAudioCtx();
    if (!ctx) return null;
    if (soundNodes[type]) return soundNodes[type];

    const bufferSize = ctx.sampleRate * 3;
    const buffer = ctx.createBuffer(1, bufferSize, ctx.sampleRate);
    const data = buffer.getChannelData(0);

    let lastOut = 0.0;
    for (let i = 0; i < bufferSize; i++) {
      const white = Math.random() * 2 - 1;
      if (type === 'brown') {
        data[i] = (lastOut + 0.02 * white) / 1.02;
        lastOut = data[i];
        data[i] *= 3.2;
      } else {
        data[i] = white * 0.6;
      }
    }

    const source = ctx.createBufferSource();
    source.buffer = buffer;
    source.loop = true;

    const filter = ctx.createBiquadFilter();
    if (type === 'rain') {
      filter.type = 'bandpass';
      filter.frequency.value = 1100;
      filter.Q.value = 0.7;
    } else if (type === 'wind') {
      filter.type = 'lowpass';
      filter.frequency.value = 420;
      filter.Q.value = 1.8;
    } else {
      filter.type = 'lowpass';
      filter.frequency.value = 260;
    }

    const gain = ctx.createGain();
    gain.gain.value = 0;

    source.connect(filter);
    filter.connect(gain);
    gain.connect(ctx.destination);
    source.start();

    soundNodes[type] = { source, filter, gain, volume: 0 };
    return soundNodes[type];
  }

  function setSoundVolume(type, percent) {
    let val = Math.max(0, Math.min(100, Number(percent) || 0));
    const slider = byId(type);
    const label = document.querySelector('[data-vol-label="' + type + '"]');
    const toggle = document.querySelector('[data-sound="' + type + '"]');

    try {
      const node = val > 0 ? createNoiseChannel(type) : soundNodes[type];
      if (node) {
        node.volume = val;
        node.gain.gain.setTargetAtTime(val / 100 * 0.25, audioCtx.currentTime, 0.08);
      }
      if (audioCtx && Object.values(soundNodes).every(node => node.volume === 0)) {
        clearTimeout(suspendTimeout);
        suspendTimeout = setTimeout(() => {
          if (audioCtx.state === 'running') audioCtx.suspend().catch(() => {});
        }, 500);
      }
    } catch {
      val = 0;
      showToast('未能播放环境音');
    }

    slider.value = String(val);
    slider.style.setProperty('--level', val + '%');
    label.textContent = val + '%';
    toggle.setAttribute('aria-pressed', String(val > 0));
  }

  for (const slider of all('[data-sound-slider]')) {
    slider.addEventListener('input', () => setSoundVolume(slider.dataset.soundSlider, slider.value));
  }
  for (const btn of all('[data-sound]')) {
    const type = btn.dataset.sound;
    btn.addEventListener('click', () => {
      setSoundVolume(type, Number(byId(type).value) > 0 ? 0 : 45);
    });
  }
  byId('muteAllBtn').addEventListener('click', () => {
    for (const type of ['rain', 'wind', 'brown']) setSoundVolume(type, 0);
    showToast('已关闭所有白噪音');
  });

  function renderTarget() {
    const active = state.tasks.find(t => t.id === state.activeTaskId);
    const target = focusTitle ?? active?.title ?? '未选择具体任务';
    byId('targetLabel').textContent = focusTitle === null ? '当前目标' : '本轮目标';
    byId('activeTaskLabel').textContent = target;
    byId('activeTaskLabel').title = target;
  }
  let previousSelection;
  function updateTasks() {
    const done = state.tasks.filter(t => t.done).length;
    const active = state.tasks.find(t => t.id === state.activeTaskId);
    byId('taskSummary').textContent = done + ' / ' + state.tasks.length + ' 完成';
    if (previousSelection !== (active?.id ?? null)) {
      previousSelection = active?.id ?? null;
      send('task', {id: active?.id ?? '', title: active?.title ?? ''});
      if (focusTitle !== null) showToast('已更新下轮目标，本轮仍按开始时的任务记录');
    }
    renderTarget();
    const rows = byId('taskList').children;
    state.tasks.forEach((task, i) => {
      const row = rows[i];
      row.classList.toggle('done', task.done);
      row.classList.toggle('active', task === active);
      row.querySelector('.check').setAttribute('aria-checked', String(task.done));
      row.querySelector('.task-title').setAttribute('aria-pressed', String(task === active));
    });
  }

  function renderTasks() {
    const list = byId('taskList');
    const contents = document.createDocumentFragment();
    if (state.tasks.length === 0) {
      const empty = document.createElement('li');
      empty.className = 'empty';
      empty.textContent = '暂无任务，添加一个小目标开始吧';
      contents.append(empty);
    }
    for (const task of state.tasks) {
      const row = byId('taskTemplate').content.firstElementChild.cloneNode(true);
      const title = row.querySelector('.task-title');
      const check = row.querySelector('.check');
      const del = row.querySelector('.delete');
      title.textContent = task.title;
      title.title = task.title;
      check.setAttribute('aria-label', '完成任务 ' + task.title);
      del.setAttribute('aria-label', '删除任务 ' + task.title);
      row.addEventListener('click', event => {
        if (del.contains(event.target)) {
          state.tasks = state.tasks.filter(t => t !== task);
          if (task.id === state.activeTaskId) {
            state.activeTaskId = state.tasks.find(t => !t.done)?.id ?? state.tasks[0]?.id ?? null;
          }
          renderTasks();
        } else {
          if (check.contains(event.target)) task.done = !task.done;
          else state.activeTaskId = task.id;
          updateTasks();
        }
        persistState();
      });
      contents.append(row);
    }
    list.replaceChildren(contents);
    updateTasks();
  }

  byId('taskForm').addEventListener('submit', event => {
    event.preventDefault();
    const input = byId('taskInput');
    const title = input.value.trim();
    if (!title) {
      input.focus();
      return;
    }
    const task = { id: 't_' + Date.now(), title, done: false };
    state.tasks.unshift(task);
    state.activeTaskId = task.id;
    input.value = '';
    persistState();
    renderTasks();
    byId('taskList').scrollTop = 0;
  });

  loadPreferences();
  applyTheme(state.theme);
  drawDial();
  renderTasks();
  updateClock();
  // Only the header's local clock is refreshed here. The countdown comes from Swift.
  setInterval(updateClock, 15000);
  document.addEventListener('visibilitychange', updateClock);
  send('ready');
})();
