import { el, button, symbol } from './ui.js';

function action(key, label, activate, style = 'secondary') {
  const control = button(label, activate, 'demo-button ' + style);
  control.dataset.action = key;
  return control;
}

function controls(...items) {
  const bar = el('div', 'demo-controls sys-controls');
  bar.append(...items);
  return bar;
}

function reading(label, value) {
  const row = el('div', 'demo-row sys-reading');
  row.append(el('span', 'demo-label', label), el('strong', 'demo-value', value));
  return row;
}

function toggle(key, label, checked, change, isSwitch = true) {
  const row = el('label', 'demo-row sys-toggle');
  const input = el('input', isSwitch ? 'demo-switch sys-switch' : 'sys-check');
  input.type = 'checkbox';
  input.checked = checked;
  input.dataset.action = key;
  if (isSwitch) input.setAttribute('role', 'switch');
  input.addEventListener('change', () => change(input.checked));
  row.append(el('span', 'demo-label', label), input);
  return row;
}

let radioGroup = 0;
function choices(key, label, options, value, change, disabled = false) {
  const group = el('fieldset', 'demo-controls sys-choices');
  const name = 'vorsmate-system-choice-' + ++radioGroup;
  group.disabled = disabled;
  group.append(el('legend', 'sys-sr', label));
  for (const [id, title] of options) {
    const item = el('label', 'demo-choice sys-choice');
    const input = el('input', 'sys-radio');
    input.type = 'radio';
    input.name = name;
    input.value = id;
    input.checked = id === value;
    input.dataset.action = key + '-' + id;
    input.addEventListener('change', () => { if (input.checked) change(id); });
    item.append(input, el('span', '', title));
    group.append(item);
  }
  return group;
}

// Keep the live region in place and return focus to the same control after a local edit.
function scene(ctx, id, defaults, draw) {
  const { mount, state } = ctx;
  for (const [key, value] of Object.entries(defaults)) {
    if (!Object.hasOwn(state, key)) state[key] = value;
  }
  const root = el('div', 'sys-scene');
  root.dataset.systemScene = id;
  root.lang = ctx.lang === 'zh' ? 'zh-CN' : 'en';
  let body = el('div', 'sys-body');
  const status = el('p', 'demo-status sys-status');
  status.setAttribute('role', 'status');
  status.setAttribute('aria-live', 'polite');
  status.setAttribute('aria-atomic', 'true');
  root.append(body, status);
  mount.append(root);

  let active = true;
  const releases = [];
  function release() { for (const fn of releases.splice(0)) fn(); }
  ctx.onCleanup(() => { active = false; release(); });
  function paint(focusKey) {
    if (!active) return;
    const oldFocus = document.activeElement;
    const key = focusKey ?? (body.contains(oldFocus) ? oldFocus.dataset.action : null);
    release();
    const next = el('div', 'sys-body');
    const message = draw(next, paint, fn => releases.push(fn));
    body.replaceWith(next);
    body = next;
    if (status.textContent !== message) status.textContent = message;
    if (key) {
      const target = Array.from(body.querySelectorAll('[data-action]')).find(
        node => node.dataset.action === key && !node.matches(':disabled')
      );
      target?.focus({ preventScroll: true });
    }
  }
  paint();
}

const names = {
  abc: ['ABC', 'ABC'],
  pinyin: ['拼音 - 简体', 'Pinyin – Simplified'],
  romaji: ['日语 - 罗马字', 'Japanese – Romaji'],
  builtinMic: ['内置麦克风', 'Built-in mic'],
  usb: ['USB 麦克风', 'USB mic'],
  headphones: ['蓝牙耳机', 'Bluetooth headphones'],
  display: ['显示器扬声器', 'Display speakers'],
  speakers: ['内置扬声器', 'Built-in speakers']
};
const nameOf = (t, id) => t(...names[id]);

function channelState(order, current = order[0]) {
  return { order, current, systemDefault: current, mode: 'off', lock: null, online: Object.fromEntries(order.map(id => [id, true])) };
}

function route(s) {
  if (s.mode === 'off') {
    if (!s.online[s.current]) s.current = s.systemDefault;
    return;
  }
  if (s.mode === 'locked' && s.online[s.lock]) s.current = s.lock;
  else s.current = s.order.find(id => s.online[id]);
}

function choiceMenu(key, label, options, value, change, disabled = false) {
  const row = el('label', 'sys-field sys-inline-field', label);
  const menu = el('select', 'sys-select');
  menu.dataset.action = key;
  menu.disabled = disabled;
  for (const [id, title] of options) {
    const option = el('option', '', title);
    option.value = id;
    menu.append(option);
  }
  menu.value = value;
  menu.addEventListener('change', () => change(menu.value));
  row.append(menu);
  return row;
}

function modes(t, s, paint) {
  return choiceMenu('mode', t('管理模式', 'Management mode'), [
    ['off', t('关闭', 'Off')], ['auto', t('自动', 'Automatic')], ['locked', t('锁定', 'Locked')]
  ], s.mode, id => {
    s.mode = id;
    delete s.lastMoved;
    if (id === 'locked') s.lock = s.current;
    if (id === 'auto') s.lock = null;
    route(s);
    paint();
  });
}

function device(t, s, id, paint) {
  const title = nameOf(t, id);
  const current = s.current === id;
  const locked = s.mode === 'locked' && s.lock === id;
  const pick = action('select-' + id, '', () => {
    s.mode = 'locked';
    s.lock = id;
    delete s.lastMoved;
    route(s);
    paint();
  }, 'sys-pick');
  pick.disabled = !s.online[id];
  pick.setAttribute('aria-pressed', String(locked));
  const flag = !s.online[id] ? t('离线', 'Offline') : current ? t('当前使用', 'In use') : '';
  pick.append(el('span', 'sys-device-name', title));
  if (flag) pick.append(el('span', 'sys-device-flag', flag));
  pick.setAttribute('aria-label', [t('选择并锁定', 'Select and lock'), title, flag].filter(Boolean).join(' · '));
  return pick;
}

function routeStatus(t, s, offHint) {
  const actual = nameOf(t, s.current);
  if (s.mode === 'off') return offHint;
  if (s.mode === 'auto') return t('自动 · 按优先级使用「' + actual + '」。', 'Automatically selected “' + actual + '” from your priority list.');
  const target = nameOf(t, s.lock);
  if (s.lock !== s.current) return t('等待「' + target + '」接入，暂用「' + actual + '」。', 'Waiting for “' + target + '” to reconnect. Using “' + actual + '” for now.');
  return t('已锁定「' + target + '」。', 'Locked to “' + target + '”.');
}

function swapSource(s, from, to) {
  const [moved] = s.order.splice(from, 1);
  s.order.splice(to, 0, moved);
  s.lastMoved = moved;
  route(s);
}

// Touch uses the grip so the names still scroll. A mouse can drag anywhere on the row.
// Only a drop inside the list commits. Arrow buttons offer the same move without dragging.
function reorder(list, s, paint, dispose) {
  let drag = null;
  let suppressClick = false;
  function destination(e) {
    const box = list.getBoundingClientRect();
    if (e.clientX < box.left || e.clientX > box.right || e.clientY < box.top || e.clientY >= box.bottom) return -1;
    return Array.from(list.children).findIndex(row => e.clientY < row.getBoundingClientRect().bottom);
  }
  function finish() {
    if (!drag) return;
    const { row, pointer } = drag;
    drag = null;
    for (const item of list.children) delete item.dataset.drop;
    delete row.dataset.dragging;
    if (row.hasPointerCapture(pointer)) row.releasePointerCapture(pointer);
  }
  function escape(e) {
    if (drag && e.key === 'Escape') {
      suppressClick = true;
      e.preventDefault();
      e.stopPropagation();
      finish();
    }
  }
  document.addEventListener('keydown', escape, true);
  dispose(() => { document.removeEventListener('keydown', escape, true); finish(); });
  list.addEventListener('click', e => {
    if (suppressClick && e.detail !== 0) {
      e.preventDefault();
      e.stopPropagation();
    }
  }, true);
  list.addEventListener('pointerdown', e => {
    if (!e.isPrimary || e.button !== 0) return;
    suppressClick = false;
    if (drag || e.target.closest('.sys-nudge')) return;
    if (e.pointerType !== 'mouse' && !e.target.closest('.sys-grip')) return;
    const row = e.target.closest('[data-source]');
    if (!row) return;
    drag = { row, pointer: e.pointerId, from: s.order.indexOf(row.dataset.source), y: e.clientY, moved: false };
    // Capture from the grip immediately; defer mouse capture so a click on a name still locks it.
    if (e.target.closest('.sys-grip')) row.setPointerCapture(e.pointerId);
  });
  list.addEventListener('pointermove', e => {
    if (!drag || e.pointerId !== drag.pointer) return;
    if (!e.buttons) { finish(); return; }
    if (!drag.moved && Math.abs(e.clientY - drag.y) < 4) return;
    drag.moved = true;
    suppressClick = true;
    drag.row.setPointerCapture(e.pointerId);
    drag.row.dataset.dragging = 'true';
    const to = destination(e);
    for (const [i, row] of Array.from(list.children).entries()) {
      if (i === to && to !== drag.from) row.dataset.drop = to < drag.from ? 'before' : 'after';
      else delete row.dataset.drop;
    }
  });
  list.addEventListener('pointerup', e => {
    if (!drag || e.pointerId !== drag.pointer) return;
    const { from, moved, row } = drag;
    const to = destination(e);
    finish();
    if (!moved || to < 0 || to === from) return;
    swapSource(s, from, to);
    paint('select-' + row.dataset.source);
  });
  list.addEventListener('pointercancel', finish);
  list.addEventListener('lostpointercapture', e => {
    if (drag && e.target === drag.row) finish();
  });
  list.addEventListener('pointerleave', () => { if (drag && !drag.moved && !drag.row.hasPointerCapture(drag.pointer)) finish(); });
}

function priorityList(t, s, paint, dispose, label) {
  const list = el('ol', 'demo-list sys-list');
  list.setAttribute('aria-label', label);
  s.order.forEach((id, index) => {
    const row = el('li', 'sys-source');
    row.dataset.source = id;
    const grip = el('span', 'sys-grip', String(index + 1));
    grip.setAttribute('aria-hidden', 'true');
    const arrows = el('div', 'sys-nudges');
    for (const [offset, key, glyph, title] of [
      [-1, 'up', '↑', t('提高优先级', 'Move up')], [1, 'down', '↓', t('降低优先级', 'Move down')]
    ]) {
      const next = index + offset;
      const enabled = next >= 0 && next < s.order.length;
      const nudge = action(key + '-' + id, glyph, () => {
        swapSource(s, index, next);
        const opposite = offset < 0 ? 'down' : 'up';
        paint((next === 0 || next === s.order.length - 1 ? opposite : key) + '-' + id);
      }, 'sys-nudge');
      nudge.disabled = !enabled;
      nudge.setAttribute('aria-label', title + ' · ' + nameOf(t, id));
      nudge.title = nudge.getAttribute('aria-label');
      arrows.append(nudge);
    }
    row.append(grip, device(t, s, id, paint), arrows);
    list.append(row);
  });
  reorder(list, s, paint, dispose);
  return list;
}

function inputDemo(ctx) {
  const { t, state: s } = ctx;
  scene(ctx, 'inputSource', channelState(['abc', 'pinyin', 'romaji']), (body, paint, dispose) => {
    const list = priorityList(t, s, paint, dispose, t('输入法优先级', 'Input source priority'));
    body.append(reading(t('当前输入法', 'Current input source'), nameOf(t, s.current)), modes(t, s, paint), list);
    const status = routeStatus(t, s, t('点选输入法即可锁定。', 'Select an input source to lock it.'));
    if (s.lastMoved) {
      const moved = nameOf(t, s.lastMoved);
      const rank = s.order.indexOf(s.lastMoved) + 1;
      return t(moved + '已排到第 ' + rank + ' 位。', moved + ' is now number ' + rank + ' in the priority list.');
    }
    return status + t(' 拖动编号或点箭头调整顺序。', ' Drag a number or use the arrows to reorder.');
  });
}

export function micDemo(ctx) {
  const { t, state: s } = ctx;
  scene(ctx, 'audioInput', channelState(['builtinMic', 'usb']), (body, paint, dispose) => {
    const list = priorityList(t, s, paint, dispose, t('麦克风优先级', 'Microphone priority'));
    const cable = el('div', 'demo-visual sys-cable');
    cable.dataset.online = String(s.online.usb);
    const plug = el('span', 'sys-wire');
    plug.setAttribute('aria-hidden', 'true');
    cable.append(plug, el('strong', '', s.online.usb ? t('USB 已连接', 'USB connected') : t('USB 已拔出', 'USB unplugged')),
      action('toggle-usb', s.online.usb ? t('拔出 USB', 'Unplug USB') : t('接回 USB', 'Reconnect USB'), () => {
        s.online.usb = !s.online.usb;
        route(s);
        paint();
      }));
    body.append(reading(t('当前麦克风', 'Current microphone'), nameOf(t, s.current)), modes(t, s, paint), list, cable);
    const hint = s.online.usb ? t('点 USB 麦克风锁定，再拔出连接线。', 'Select the USB mic to lock it, then unplug the cable.')
      : t('接回 USB 后即可选择这支麦克风。', 'Reconnect the USB mic to make it available again.');
    return routeStatus(t, s, hint);
  });
}

function playbackDemo(ctx) {
  const { t, state: s } = ctx;
  scene(ctx, 'audioOutput', channelState(['headphones', 'display', 'speakers'], 'speakers'), (body, paint) => {
    const path = el('div', 'demo-visual sys-route');
    const arrow = el('span', 'sys-route-arrow', '→');
    arrow.setAttribute('aria-hidden', 'true');
    path.append(el('span', '', t('系统音频', 'System audio')), arrow, el('strong', '', nameOf(t, s.current)));
    const list = el('ol', 'demo-list sys-list');
    for (const [index, id] of s.order.entries()) {
      const row = el('li', 'sys-output');
      row.append(el('span', 'sys-rank', String(index + 1)), device(t, s, id, paint));
      list.append(row);
    }
    list.setAttribute('aria-label', t('播放优先级', 'Playback priority'));
    const links = el('fieldset', 'sys-connections');
    links.append(el('legend', 'demo-label', t('模拟设备连接', 'Simulated connections')));
    for (const id of ['headphones', 'display']) {
      links.append(toggle('connect-' + id, nameOf(t, id), s.online[id], online => {
        s.online[id] = online;
        route(s);
        paint();
      }));
    }
    body.append(path, modes(t, s, paint), list, links);
    return routeStatus(t, s, t('选「自动」使用第一台已连接的设备，也可点选输出直接锁定。', 'Choose Automatic for the first connected output, or select a device to lock it.'));
  });
}

const fanLoads = {
  // Settled samples for the documented Mac16,10 range; the two temperatures serve different purposes.
  idle: { reference: 48, hotspot: 54, system: 1000, balanced: null, enhanced: null },
  medium: { reference: 65, hotspot: 74, system: 1100, balanced: null, enhanced: 1585 },
  high: { reference: 80, hotspot: 91, system: 1550, balanced: 2170, enhanced: 3535 }
};
const fanProfiles = [
  ['auto', ['自动', 'Automatic']], ['balanced', ['均衡', 'Balanced']],
  ['enhanced', ['增强', 'Enhanced']], ['custom', ['自定义', 'Custom']]
];
export function fanReading(load, profile, fixed) {
  const sample = fanLoads[load];
  const target = profile === 'custom' ? fixed : sample[profile];
  return { sample, target, actual: target ? Math.max(1000, target - 8) : sample.system };
}

function fanDemo(ctx) {
  const { t, state: s } = ctx;
  const rpm = n => n.toLocaleString(ctx.lang === 'en' ? 'en-US' : 'zh-CN') + ' RPM';
  scene(ctx, 'fan', { helper: false, profile: 'auto', load: 'idle', fixed: 1000 }, (body, paint) => {
    const { sample, target, actual } = fanReading(s.load, s.profile, s.fixed);
    const instrument = el('div', 'demo-visual sys-instrument');
    const dialLabel = t('实测转速', 'Measured speed');
    instrument.append(reading(dialLabel, rpm(actual)));
    const meter = el('meter', 'sys-tach');
    meter.min = 0;
    meter.max = 4900;
    meter.value = actual;
    meter.setAttribute('aria-label', dialLabel);
    meter.setAttribute('aria-valuetext', rpm(actual));
    const temps = el('div', 'sys-temps');
    temps.append(reading(t('核心热点', 'Core hotspot'), sample.hotspot + ' °C'),
      reading(t('调速参考', 'Control reference'), sample.reference + ' °C'));
    instrument.append(meter, temps);
    body.append(instrument);

    if (!s.helper) body.append(action('enable-helper', t('启用调速（模拟）', 'Enable fan control (demo)'), () => {
      s.helper = true;
      paint('profile');
    }, 'primary'));
    body.append(choiceMenu('profile', t('风扇模式', 'Fan mode'), fanProfiles.map(([id, title]) => [id, t(...title)]),
      s.profile, id => { s.profile = id; paint(); }, !s.helper));
    if (s.profile === 'custom') {
      const label = el('label', 'sys-field');
      const head = el('span', 'sys-range-heading');
      const value = el('strong', 'sys-numeric', rpm(s.fixed));
      head.append(el('span', 'demo-label', t('目标转速', 'Target speed')), value);
      const input = el('input', 'sys-range');
      input.type = 'range';
      input.min = '1000';
      input.max = '4900';
      input.step = '100';
      input.value = String(s.fixed);
      input.dataset.action = 'target-rpm';
      input.setAttribute('aria-label', t('目标转速', 'Target speed'));
      input.setAttribute('aria-valuetext', rpm(s.fixed));
      input.addEventListener('input', () => {
        value.textContent = rpm(input.valueAsNumber);
        input.setAttribute('aria-valuetext', value.textContent);
      });
      input.addEventListener('change', () => { s.fixed = input.valueAsNumber; paint(); });
      const scale = el('span', 'sys-scale');
      scale.setAttribute('aria-hidden', 'true');
      scale.append(el('span', '', rpm(1000)), el('span', '', rpm(4900)));
      label.append(head, input, scale);
      body.append(label);
    }
    body.append(el('div', 'demo-label sys-caption', t('模拟持续负载', 'Simulated sustained load')),
      choices('load', t('模拟持续负载', 'Simulated sustained load'), [
        ['idle', t('空闲', 'Idle')], ['medium', t('中载', 'Medium')], ['high', t('高载', 'High')]
      ], s.load, id => { s.load = id; paint(); }));
    if (!s.helper) return t('监控中。启用演示助手后可选择调速模式。', 'Monitoring only. Enable the demo helper to choose a fan mode.');
    if (s.profile === 'auto') return t('自动 · 当前转速由系统决定。', 'Automatic · macOS sets the fan speed.');
    if (!target) return t('当前由系统调速，所选曲线待命。', 'macOS controls the fan. Your selected curve is on standby.');
    return s.profile === 'custom'
      ? t('固定目标为 ' + rpm(target) + '，上方显示模拟实测值。', 'The fixed target is ' + rpm(target) + '. The meter shows the simulated readback.')
      : t('持续负载已稳定，曲线目标为 ' + rpm(target) + '。', 'The sustained load has settled. The curve targets ' + rpm(target) + '.');
  });
}

const shutdownApps = [
  ['notes', ['松纸笔记', 'Pine Notes']], ['player', ['潮汐播放器', 'Tide Player']], ['canvas', ['墨线画板', 'Inkpad Studio']]
];
const shutdownCountdownSeconds = 10;

function shutdownDemo(ctx) {
  const { t, state: s } = ctx;
  const title = id => id === 'restart' ? t('重启', 'Restart') : t('关机', 'Shut down');
  scene(ctx, 'quickShutdown', {
    included: ['notes', 'player', 'canvas'], force: true, noWindows: true, options: false,
    until: null, operation: 'shutdown', result: null
  }, (body, paint, dispose) => {
    function settle() {
      s.until = null;
      s.result = !s.force && s.included.includes('canvas') ? 'blocked' : 'done';
    }
    const now = Date.now();
    if (s.until !== null && now >= s.until) settle();
    const counting = s.until !== null;
    const selected = s.included.length;
    const name = title(s.operation);
    const operationName = s.operation === 'restart' ? t('重启', 'restart') : t('关机', 'shutdown');
    const visual = el('div', 'demo-visual sys-countdown');
    visual.dataset.completed = String(s.result === 'done');
    const clock = reading(t('模拟菜单栏', 'Simulated menu bar'), t('准备就绪', 'Ready'));
    clock.prepend(symbol('shutdown-mark'));
    visual.append(clock);
    const ticks = el('div', 'sys-ticks');
    ticks.setAttribute('aria-hidden', 'true');
    for (let i = 0; i < shutdownCountdownSeconds; i++) ticks.append(el('i'));
    visual.append(ticks);
    body.append(visual);
    function cancel() {
      if (Date.now() >= s.until) settle();
      else { s.until = null; s.result = null; }
      paint(s.operation);
    }
    if (counting) {
      function escape(e) {
        if (e.key === 'Escape' && !e.defaultPrevented) {
          e.preventDefault();
          e.stopPropagation();
          cancel();
        }
      }
      // Keep a pressed Cancel button in the DOM as the clock ticks. Reconcile the
      // absolute deadline on remount, even if this scene was closed for the full countdown.
      let timer;
      function tick(stamp) {
        const ms = s.until - stamp;
        const left = Math.ceil(ms / 1000);
        if (left <= 0) {
          const restoreFocus = body.contains(document.activeElement);
          settle();
          paint(restoreFocus ? s.operation : undefined);
          return;
        }
        clock.lastElementChild.textContent = t(left + ' 秒后' + name, name + ' in ' + left + ' s');
        Array.from(ticks.children).forEach((item, i) => item.classList.toggle('sys-lit', i < left));
        timer = setTimeout(() => tick(Date.now()), ms - (left - 1) * 1000);
      }
      tick(now);
      dispose(() => clearTimeout(timer));
      body.addEventListener('keydown', escape);
      const cancelLabel = t('取消' + name, 'Cancel ' + operationName);
      body.append(controls(action('cancel', cancelLabel, cancel, 'primary'),
        action('finish-countdown', t('模拟走完倒计时', 'Skip to zero'), () => { settle(); paint(s.operation); })));
      return t('正在模拟' + name + '，可按 Esc 取消。', 'Simulating ' + operationName + '. Press Esc to cancel.');
    }

    const start = id => {
      s.operation = id;
      s.until = Date.now() + shutdownCountdownSeconds * 1000;
      s.options = false;
      s.result = null;
      paint('cancel');
    };
    const section = el('fieldset', 'sys-apps');
    section.append(el('legend', 'demo-label', t('提前退出', 'Quit before shutdown') + ' · ' + selected + '/' + shutdownApps.length));
    for (const [id, label] of shutdownApps) {
      const appLabel = id === 'canvas' ? t(label[0] + '（有未存文稿）', label[1] + ' (unsaved work)') : t(...label);
      section.append(toggle('include-' + id, appLabel, s.included.includes(id), include => {
        s.included = include ? [...s.included, id] : s.included.filter(item => item !== id);
        s.result = null;
        paint();
      }, false));
    }
    const settings = el('details', 'sys-options');
    settings.open = s.options;
    const summary = el('summary', '', t('选项', 'Options'));
    summary.dataset.action = 'options';
    settings.append(summary,
      toggle('force', t('强制退出应用', 'Force quit apps'), s.force, value => { s.force = value; s.result = null; paint(); }),
      toggle('no-windows', t('下次开机不恢复窗口', 'Keep windows closed on next login'), s.noWindows, value => {
        s.noWindows = value; s.result = null; paint();
      }));
    settings.addEventListener('toggle', () => { if (settings.isConnected) s.options = settings.open; });
    body.append(section, settings, controls(
      action('shutdown', t('模拟关机', 'Simulate shutdown'), () => start('shutdown'), s.force && selected > 0 ? 'destructive' : 'primary'),
      action('restart', t('模拟重启', 'Simulate restart'), () => start('restart'))));
    if (s.result === 'blocked') return t('墨线画板仍有未存文稿，模拟' + name + '已停止。', 'Inkpad Studio kept its document open. The simulated ' + operationName + ' stopped.');
    if (s.result === 'done') {
      const windows = s.noWindows ? t('下次开机不恢复窗口。', 'Windows will stay closed on next login.') : t('窗口恢复沿用系统设置。', 'Window reopening follows the system setting.');
      return t('已完成模拟' + name + '，提前退出 ' + selected + ' 个应用。', 'Simulated ' + operationName + ' complete. ' + selected + (selected === 1 ? ' app quit early.' : ' apps quit early.')) + ' ' + windows;
    }
    return selected < shutdownApps.length
      ? t('未勾选的应用留到系统关机或重启时退出。', 'Unchecked apps quit with macOS at shutdown or restart.')
      : t('勾选要提前退出的应用，再试一次十秒倒计时。', 'Choose which apps quit first, then try the 10-second countdown.');
  });
}

const minute = 60000;
const demoMorning = Date.UTC(2026, 3, 16, 9);
const durationPresets = [15, 30, 60, 120];

function deadline(s) {
  if (s.choice === 'none') return null;
  if (s.choice === 'time') return s.exact ? Date.parse(s.exact + 'Z') : NaN;
  const minutes = Number(s.duration === 'custom' ? s.custom : s.duration);
  return Number.isInteger(minutes) && minutes >= 1 && minutes <= 1440 ? s.now + minutes * minute : NaN;
}

function deadlineEditor(t, s, paint, enable, locked, clockText) {
  const editor = el('div', 'sys-editor');
  editor.append(choices('deadline', t('截止方式', 'Deadline'), [
    ['none', t('不设截止', 'No deadline')], ['duration', t('按时长', 'Duration')], ['time', t('指定时刻', 'Date and time')]
  ], s.choice, id => { s.choice = id; s.notice = null; paint(); }, locked));
  const issue = el('p', 'sys-issue');
  issue.setAttribute('aria-live', 'polite');
  let field;
  function validate() {
    const end = deadline(s);
    const valid = end === null || Number.isFinite(end) && end > s.now;
    enable.disabled = !valid;
    field?.setAttribute('aria-invalid', String(!valid));
    issue.hidden = valid;
    issue.textContent = valid ? '' : s.choice === 'time'
      ? t('请选择晚于演示时钟的截止时刻。', 'Choose a deadline after the time on the demo clock.')
      : t('请输入 1 到 1440 之间的整数分钟。', 'Enter a whole number from 1 to 1,440 minutes.');
  }
  if (s.choice === 'duration') {
    const label = el('label', 'sys-field sys-inline-field', t('时长', 'Session length'));
    const select = el('select', 'sys-select');
    select.dataset.action = 'duration';
    for (const minutes of durationPresets) {
      const option = el('option', '', t(minutes + ' 分钟', minutes + ' min'));
      option.value = String(minutes);
      select.append(option);
    }
    const custom = el('option', '', t('自定', 'Custom'));
    custom.value = 'custom';
    select.append(custom);
    select.value = s.duration;
    select.disabled = locked;
    select.addEventListener('change', () => { s.duration = select.value; s.notice = null; paint(); });
    label.append(select);
    editor.append(label);
    if (s.duration === 'custom') {
      const amount = el('label', 'sys-field sys-inline-field', t('分钟', 'Minutes'));
      field = el('input', 'sys-number');
      field.type = 'number';
      field.min = '1';
      field.max = '1440';
      field.step = '1';
      field.value = s.custom;
      field.disabled = locked;
      field.dataset.action = 'custom-minutes';
      field.addEventListener('input', () => {
        s.custom = field.value;
        if (Number.isFinite(deadline(s))) s.lastCustom = s.custom;
        validate();
      });
      amount.append(field);
      editor.append(amount);
    }
  } else if (s.choice === 'time') {
    editor.append(reading(t('演示时钟', 'Demo clock'), clockText(s.now)));
    const label = el('label', 'sys-field', t('截止时刻', 'End session at'));
    field = el('input', 'sys-date');
    field.type = 'datetime-local';
    field.disabled = locked;
    field.value = s.exact;
    field.min = new Date(s.now + minute).toISOString().slice(0, 16);
    field.dataset.action = 'end-time';
    field.addEventListener('input', () => { s.exact = field.value; validate(); });
    label.append(field);
    editor.append(label);
  }
  validate();
  editor.append(issue);
  return editor;
}

function authDemo(ctx) {
  const { t, state: s } = ctx;
  // An independent, fictional clock makes expiry testable in one click in any time zone.
  const formatter = new Intl.DateTimeFormat(ctx.lang === 'en' ? 'en-GB' : 'zh-CN', {
    timeZone: 'UTC', month: 'short', day: 'numeric', hour: '2-digit', minute: '2-digit', hourCycle: 'h23'
  });
  const clockText = value => formatter.format(value);
  scene(ctx, 'unattendedAuth', {
    choice: 'duration', duration: '30', custom: '45', lastCustom: '45', exact: '2026-04-16T09:45',
    now: demoMorning, end: null, phase: 'off', request: 'none', notice: null
  }, (body, paint) => {
    const on = s.phase === 'on';
    const confirming = s.phase === 'confirm';
    function close(reason) {
      s.phase = 'off';
      s.end = null;
      s.request = 'none';
      s.notice = reason;
    }
    function relaunch(locked) {
      s.request = 'none';
      if (s.duration === 'custom') s.custom = s.lastCustom;
      if (!on) close('relaunch');
      else if (s.end !== null && s.now >= s.end) close('expired');
      else {
        s.phase = locked ? 'waiting' : 'on';
        s.notice = 'resumed';
      }
      paint(locked ? 'unlock' : 'relaunch');
    }
    const reopen = action('relaunch', t('模拟重开应用', 'Simulate relaunch'), () => relaunch(false));
    const expire = action('expire', t('推进到截止时刻', 'Jump to deadline'), () => {
      s.now = s.end;
      close('expired');
      paint('enable');
    });
    const status = on ? t('已开启', 'On') : confirming ? t('待本人确认', 'Awaiting your confirmation')
      : s.phase === 'waiting' ? t('等待解锁', 'Waiting for unlock') : t('关闭', 'Off');
    body.append(reading(t('授权会话', 'Authorization session'), status));
    if (s.phase === 'waiting') {
      if (s.end !== null) body.append(reading(t('原截止时刻', 'Original deadline'), clockText(s.end)));
      const buttons = controls(action('unlock', t('模拟解锁', 'Simulate unlock'), () => {
        s.phase = 'on'; s.notice = 'resumed'; paint('relaunch');
      }, 'primary'), action('stay-off', t('保持关闭', 'Keep off'), () => { close('manual'); paint('enable'); }));
      if (s.end !== null) buttons.append(expire);
      body.append(buttons);
      return t('锁屏时重开会等到解锁，原截止时间仍然有效。', 'When the app reopens on a locked Mac, the session waits for unlock. Its original deadline still applies.');
    }
    if (on) {
      if (s.end === null) {
        body.append(el('div', 'demo-visual sys-session', t('手动关闭', 'Open until you turn it off')));
      } else {
        const session = el('div', 'demo-visual sys-session');
        const minutes = Math.ceil((s.end - s.now) / minute);
        session.append(reading(t('至', 'Ends at'), clockText(s.end)),
          reading(t('剩余时长', 'Time left'), t(minutes + ' 分钟', minutes + ' min')));
        body.append(session);
      }
      const request = el('div', 'sys-request');
      if (s.request === 'pending') {
        request.append(el('span', 'demo-label', t('示例请求 · 保留本人确认', 'Sample request · needs your review')),
          controls(action('review-request', t('记录本人已确认', 'Mark as personally reviewed'), () => {
            s.request = 'reviewed'; paint('sample-request');
          }, 'primary')));
      } else {
        request.append(action('sample-request', t('模拟需本人确认的请求', 'Try a request that needs your review'), () => {
          s.request = 'pending'; paint('review-request');
        }));
      }
      const stop = action('disable', t('关闭会话', 'Turn session off'), () => { close('manual'); paint('enable'); });
      const footer = controls(stop, reopen, action('relaunch-locked', t('模拟锁屏时重开', 'Relaunch while locked'), () => relaunch(true)));
      if (s.end !== null) footer.append(expire);
      body.append(request, footer);
      if (s.request === 'pending') return t('示例请求已留给本人处理。', 'The sample request is waiting for your decision.');
      if (s.request === 'reviewed') return t('已记录本人确认。会话仍在运行。', 'Your review was recorded. The demo session is still on.');
      if (s.notice === 'resumed') return s.end === null
        ? t('已自动续用，会话仍不设截止。', 'The session resumed automatically with no deadline.')
        : t('已自动续用，仍在原截止时刻结束。', 'The session resumed automatically and will end at its original deadline.');
      return t('演示会话已开启。可试一次本人确认或重开应用。', 'The demo session is on. Try a manual review or relaunch the app.');
    }

    const begin = action('enable', t('开启演示会话', 'Start demo session'), () => {
        s.phase = 'confirm';
        s.notice = null;
        paint('confirm');
      }, 'primary');
    body.append(deadlineEditor(t, s, paint, begin, confirming, clockText));
    if (confirming) {
      body.append(controls(action('confirm', t('本人确认开启', 'Confirm demo session'), () => {
        s.end = deadline(s);
        s.phase = 'on';
        s.request = 'none';
        paint('sample-request');
      }, 'primary'), action('cancel-enable', t('取消开启', 'Cancel start'), () => {
        s.phase = 'off';
        s.notice = 'cancelled';
        paint('enable');
      })));
      return t('请本人确认是否开始这次演示会话。', 'Confirm that you want to start this demo session.');
    }
    body.append(controls(begin, reopen));
    if (s.notice === 'expired') return t('已到截止时间，会话已关闭。', 'The deadline was reached. The session is off.');
    if (s.notice === 'relaunch') return t('应用已重开，截止设置已保留。', 'The app reopened with your deadline choice saved.');
    if (s.notice === 'cancelled') return t('已取消开启。', 'Session start cancelled.');
    if (s.notice === 'manual') return t('会话已关闭，截止设置已保留。', 'Session off. Your deadline choice is saved.');
    return t('先选截止方式，再开启演示会话。', 'Choose a deadline, then start a demo session.');
  });
}

function awakeDemo(ctx) {
  const { t, state: s } = ctx;
  scene(ctx, 'keepAwake', { enabled: false, display: 'active', reopened: false }, (body, paint) => {
    const asleep = s.display === 'asleep';
    const idle = s.display !== 'active';
    const monitor = el('div', 'demo-visual sys-monitor');
    monitor.dataset.display = s.display;
    const screen = el('div', 'sys-screen');
    const icon = el('span', 'sys-screen-icon');
    icon.setAttribute('aria-hidden', 'true');
    screen.append(icon, el('strong', '', asleep ? t('空闲 · 屏幕已熄灭', 'Idle · display asleep') : idle
      ? t('空闲 · 屏幕仍亮着', 'Idle · display awake') : t('正在使用屏幕', 'Display in use')));
    monitor.append(screen);
    const power = toggle('keep-awake', t('防锁屏', 'Keep Awake'), s.enabled, enabled => {
      s.enabled = enabled;
      s.reopened = false;
      s.display = 'active';
      paint();
    });
    body.append(power, monitor, controls(action('idle', idle ? t('恢复操作', 'Resume activity') : t('模拟空闲超时', 'Simulate idle timeout'), () => {
      s.display = idle ? 'active' : s.enabled ? 'held' : 'asleep';
      s.reopened = false;
      paint();
    }, 'primary'), action('relaunch', t('模拟重开应用', 'Simulate relaunch'), () => {
      s.enabled = false;
      s.display = 'active';
      s.reopened = true;
      paint();
    })));
    if (s.reopened) return t('应用已重开，本次防锁屏已关闭。', 'The app has reopened. Keep Awake starts off for this session.');
    if (idle) return s.enabled
      ? t('已超过模拟空闲时限，防锁屏正让屏幕保持唤醒。', 'The idle timeout elapsed. Keep Awake is holding the display awake.')
      : t('已超过模拟空闲时限，屏幕按系统设置熄灭。', 'The idle timeout elapsed. The display went to sleep as scheduled.');
    return s.enabled ? t('本次运行期间保持空闲屏幕唤醒。', 'The idle display will stay awake for this session.')
      : t('屏幕按系统的空闲时间设置休眠。', 'The display follows the system idle timer.');
  });
}

export default [
  {
    id: 'inputSource', title: ['输入法', 'Input Sources'],
    summary: ['锁定常用输入法，也可以按自己的顺序自动选择。', 'Lock a favorite input source or let your priority list choose one.'],
    guide: [
      ['打开菜单栏的 Volair，点「系统」里的「输入法」。', 'Open Volair in the menu bar. Under System (系统), expand Input Sources (输入法).'],
      ['点一个输入法即可切换并锁定，右侧显示系统当前使用的输入法。', 'Select a source to switch to it and lock it. The value on the right shows the source in use.'],
      ['选「自动」，把首选输入法拖到第一行，松手保存。拖出列表或按 Esc 可取消排序。', 'Choose Automatic (自动), drag your preferred source to the top, and release to save. Drop outside the list or press Esc to cancel the move.']
    ],
    requirement: ['管理默认关闭。列表显示 Mac 已启用的输入法。', 'Management starts off. The list uses the input sources enabled on your Mac.'],
    render: inputDemo
  },
  {
    id: 'audioInput', title: ['麦克风', 'Microphone'],
    summary: ['把常用麦克风排在前面，按顺序自动切换，也可以锁定一支麦克风。', 'Rank your microphones for automatic switching, or lock the input to a single mic.'],
    guide: [
      ['在菜单栏打开 Volair，点「系统」里的「麦克风」。', 'Open Volair in the menu bar. Under System (系统), expand Microphone (麦克风).'],
      ['选「自动」，将常用麦克风拖到首位并松手。Mac 使用排在最前的可用输入。', 'Choose Automatic (自动), then drag your preferred mic to the top and release. Your Mac uses the first available input.'],
      ['点 USB 麦克风锁定，核对右侧的当前设备。', 'Select the USB mic to lock it. Check the current device on the right.'],
      ['拔出麦克风，查看备用输入和「等待接入」。接回后，当前设备会回到 USB 麦克风。', 'Unplug the mic. Check the fallback input and the waiting status (等待接入). Reconnect the mic to return to it.']
    ],
    requirement: ['管理默认关闭。录音应用需跟随系统默认输入，支持的无线接收器还需连上发射器。', 'Management starts off. Set your recording app to the system default input. Supported wireless receivers also need a connected transmitter.'],
    render: micDemo
  },
  {
    id: 'audioOutput', title: ['播放设备', 'Playback Devices'],
    summary: ['在耳机和扬声器之间切换，按优先级把系统音频送到可用输出。', 'Switch between headphones and speakers, or route system audio to the first available output.'],
    guide: [
      ['在菜单栏打开 Volair，展开「系统」里的「播放设备」。', 'Open Volair in the menu bar. Under System (系统), expand Playback Devices (播放设备).'],
      ['点一个设备即可锁定。要按顺序切换，选「自动」并把耳机拖到最上面。', 'Select a device to lock it. For automatic switching, choose Automatic (自动) and drag your headphones to the top.'],
      ['断开耳机，查看当前输出移到下一台可用设备。接回后观察输出恢复。', 'Disconnect the headphones and check which output takes over. Reconnect them to return to your first choice.']
    ],
    requirement: ['管理默认关闭。播放器使用「系统默认」输出时会跟随切换。', 'Management starts off. Players set to the system default output follow these changes.'],
    render: playbackDemo
  },
  {
    id: 'fan', title: ['风扇', 'Fan Control'],
    summary: ['比较不同负载下的档位和实测转速，也可以设置固定转速。', 'Compare measured speeds under different loads or set a fixed fan speed.'],
    guide: [
      ['在菜单栏打开 Volair，展开「系统」里的「风扇」，查看实测转速和核心热点温度。', 'Open Volair in the menu bar. Under System (系统), expand Fan (风扇) to see the measured speed and core hotspot temperature.'],
      ['点「启用调速」授权助手后，选「均衡」或「增强」。持续负载下核对转速，冷却后由系统接手。', 'Authorize the helper with Enable Fan Control (启用调速). Try Balanced (均衡) or Enhanced (增强) under sustained load. After cooling, macOS takes over.'],
      ['选「自定义」，拖动转速滑杆并松手，对照目标与实测。选「自动」交还系统。', 'Choose Custom (自定义), drag the slider, and release to compare the target with the measured speed. Choose Automatic (自动) to return control to macOS.']
    ],
    requirement: ['默认自动。调速需要已授权的助手和可控风扇。均衡与增强已核验的机型为 M4 Mac mini（Mac16,10）。', 'Automatic is the default. Speed control needs an authorized helper and a controllable fan. The two curves are verified on the M4 Mac mini (Mac16,10).'],
    render: fanDemo
  },
  {
    id: 'quickShutdown', title: ['一键关机', 'Quick Shutdown'],
    summary: ['选择要提前退出的应用，试走十秒关机或重启倒计时，取消后保留设置。', 'Choose which apps quit first and try a 10-second shutdown or restart countdown. Cancelling keeps your settings.'],
    guide: [
      ['打开菜单栏里的 Volair，在「系统」点「一键关机」标题展开设置。', 'Open Volair in the menu bar. Under System (系统), click the Quick Shutdown (一键关机) heading for its settings.'],
      ['在「提前退出」勾选应用。点「选项」设置强制退出和下次开机的窗口恢复。', 'Select apps under Quit Before Shutdown (提前退出). Open Options (选项) to set force quitting and window reopening.'],
      ['从「电源」菜单选「关机」或「重启」，菜单栏会出现十秒倒计时。点「取消」或按 Esc 即可撤销，勾选和选项会保留。', 'Choose Shut Down (关机) or Restart (重启) from the Power (电源) menu. Click Cancel or press Esc during the 10-second countdown to keep your choices.']
    ],
    requirement: ['默认开启「强制退出应用」和「下次开机不恢复窗口」。网页使用虚构应用。', 'Force quitting and keeping windows closed at next login are on by default. The demo uses fictional apps.'],
    render: shutdownDemo
  },
  {
    id: 'unattendedAuth', title: ['无人值守授权', 'Unattended Authorization'],
    summary: ['设置截止时间，试试重开应用或锁屏后，会话如何沿用上次的选择。', 'Set a deadline and see what happens when you reopen the app on an unlocked or locked Mac.'],
    guide: [
      ['在菜单栏打开 Volair，进入「系统」里的「无人值守授权」。', 'Open Volair in the menu bar. Under System (系统), open Unattended Authorization (无人值守授权).'],
      ['选「不设截止」「按时长」或「指定时刻」。开启时可在本机验证期间点「取消开启」。', 'Choose No Deadline (不设截止), Duration (按时长), or Date and Time (指定时刻). You can cancel startup during local verification (取消开启).'],
      ['重开后，上次开启的有效会话通过本机检查便自动续用，保留原截止时刻或「不设截止」。锁屏时会等到解锁。手动关闭或到期后保持关闭。', 'When you reopen Volair, an active session resumes after local checks with its original deadline or no deadline. A locked Mac waits for unlock. Ended and expired sessions stay off.']
    ],
    requirement: ['默认关闭，首次按时长 30 分钟。正式版需辅助功能权限及本机钥匙串中已验证的管理员凭据。演示使用虚构请求。', 'Sessions start off. The initial duration is 30 minutes. The Mac app requires Accessibility permission and verified local admin credentials in Keychain. The demo uses fictional requests.'],
    render: authDemo
  },
  {
    id: 'keepAwake', title: ['防锁屏', 'Keep Awake'],
    summary: ['让空闲屏幕在本次运行期间保持唤醒，随时切回系统休眠设置。', 'Keep an idle display awake for this session and return to the system sleep timer at any time.'],
    guide: [
      ['打开菜单栏的 Volair，切到「系统」，打开「防锁屏」一行的开关。', 'Open Volair in the menu bar. Under System (系统), turn on the Keep Awake switch (防锁屏).'],
      ['屏幕空闲时仍亮着，需要时仍可手动锁屏。关掉同一开关即可恢复系统空闲设置。', 'The idle display stays awake. You can still lock it manually. Turn the switch off to restore the system idle timer.'],
      ['退出再打开 Volair，回到「系统」可看到开关已关闭。', 'Quit and reopen Volair. Return to System to see the switch off again.']
    ],
    requirement: ['默认关闭，仅对本次运行有效。停用模块或退出应用会释放保持唤醒的请求。', 'Off by default and limited to the current app session. Disabling the module or quitting releases the wake request.'],
    render: awakeDemo
  }
];
