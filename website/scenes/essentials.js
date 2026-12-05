import { el, featureIcon, symbol } from './ui.js';
import information, { action, disclosure, fact, field, mark, overviewReading, scene, select } from './information.js';

const categories = {
  information: ['信息', 'Information'], tasks: ['待办','Tasks'], tools: ['工具', 'Tools'], system: ['系统', 'System'],
};

// PluginCategory.orderedPlugins(in: PluginID.allCases), with the optional remote companion present.
const order = {
  information: ['time', 'weather', 'markets', 'githubContributions'],
  tasks: ['tasks'],
  tools: ['remote', 'translate', 'windowDrag', 'coverArchive', 'openList', 'missionControlClose', 'moleCleanup'],
  system: ['inputSource', 'audioInput', 'audioOutput', 'fan', 'quickShutdown', 'unattendedAuth', 'keepAwake'],
};
const names = {
  ...Object.fromEntries(information.map(item => [item.id, item.title])),
  remote: ['遥控器', 'Remote'], translate: ['截图', 'Screenshot'], windowDrag: ['窗口拖动', 'Window Drag'],
  coverArchive: ['收藏封面', 'Save Cover'], openList: ['网盘', 'OpenList'],
  missionControlClose: ['调度中心关闭窗口', 'Close windows in Mission Control'], moleCleanup: ['清理系统垃圾', 'System Cleanup'],
  inputSource: ['输入法', 'Input source'], audioInput: ['麦克风', 'Microphone'], audioOutput: ['播放设备', 'Audio output'],
  fan: ['风扇', 'Fan'], quickShutdown: ['一键关机', 'Quick Shutdown'],
  unattendedAuth: ['无人值守授权', 'Unattended Authorization'], keepAwake: ['防锁屏', 'Keep Awake'],
};
const infoScenes = Object.fromEntries(information.map(item => [item.id, item]));
const appIcon = new URL('../assets/app-icon.png', import.meta.url).href;
const wing = new URL('../assets/wing.svg', import.meta.url).href;
function icon(src, size) {
  const img = el('img', 'vi-brand');
  img.src = src;
  img.width = img.height = size;
  img.alt = '';
  img.draggable = false;
  return img;
}
function freshOrder() {
  return Object.fromEntries(Object.entries(order).map(([key, ids]) => [key, [...ids]]));
}
function moduleSettings(s) {
  s.order ??= freshOrder();
  s.enabled ??= Object.fromEntries(Object.keys(names).map(id => [id, id === 'time' || order.system.includes(id)]));
  return s;
}
function choices(id, label, options, chosen, change) {
  const nav = el('div', 'demo-controls vi-choices');
  nav.setAttribute('role', 'group');
  nav.setAttribute('aria-label', label);
  for (const [key, name] of options) {
    const b = action(id + '.' + key, name, () => change(key), 'demo-choice vi-choice');
    b.setAttribute('aria-pressed', String(chosen === key));
    b.tabIndex = chosen === key ? 0 : -1;
    nav.append(b);
  }
  nav.addEventListener('keydown', e => {
    if (e.altKey || e.metaKey || e.ctrlKey) return;
    const keys = options.map(([key]) => key);
    const i = keys.indexOf(chosen);
    const next = { Home: 0, End: keys.length - 1, ArrowLeft: i - 1, ArrowRight: i + 1 }[e.key];
    if (next === undefined) return;
    e.preventDefault();
    if (keys[next] !== undefined && next !== i) change(keys[next]);
  });
  return nav;
}
function toggle(id, label, checked, change) {
  const check = mark(el('input', 'demo-switch vi-switch'), id);
  check.type = 'checkbox';
  check.setAttribute('role', 'switch');
  check.setAttribute('aria-label', label);
  check.checked = checked;
  check.addEventListener('change', () => change(check.checked));
  return check;
}
function controlRow(...children) {
  const row = el('div', 'demo-controls vi-controls');
  row.append(...children);
  return row;
}
function renderModules(ctx) {
  const { state: s, t } = ctx;
  moduleSettings(s);
  s.category ??= 'information';
  scene(ctx, 'modules', (body, paint) => {
    const category = s.category;
    const ids = s.order[category];
    const enabled = ids.filter(id => s.enabled[id]);
    body.append(choices('modules.category', t('模块分类', 'Module category'),
      Object.entries(categories).map(([key, name]) => [key, t(...name)]), category,
      key => { s.category = key; paint('modules.category.' + key); }));
    const list = el('div', 'demo-list vi-module-list');
    for (const [i, id] of ids.entries()) {
      const name = t(...names[id]);
      const row = el('div', 'demo-row vi-module');
      row.dataset.module = id;
      const label = el('div', 'vi-stack');
      label.append(el('strong', 'demo-label', name));
      const moves = el('div', 'vi-moves');
      for (const [delta, dir, symbol] of [[-1, 'moveUp', '↑'], [1, 'moveDown', '↓']]) {
        const key = 'modules.' + dir + '.' + id;
        const dest = i + delta;
        const arrow = action(key, symbol, () => {
          [ids[i], ids[dest]] = [ids[dest], ids[i]];
          const next = dest + delta;
          const focus = ids[next] ? key : 'modules.toggle.' + id;
          paint(focus, t(name + '移至第 ' + (dest + 1) + ' 位', name + ' moved to position ' + (dest + 1)));
        }, 'demo-button vi-icon-button');
        arrow.disabled = dest < 0 || dest >= ids.length;
        arrow.title = delta < 0 ? t('上移' + name, 'Move ' + name + ' up') : t('下移' + name, 'Move ' + name + ' down');
        arrow.setAttribute('aria-label', arrow.title);
        moves.append(arrow);
      }
      const switchLabel = el('label', 'vi-switch-target');
      switchLabel.append(toggle('modules.toggle.' + id, t('启用' + name, 'Enable ' + name), s.enabled[id], on => {
        s.enabled[id] = on;
        paint('modules.toggle.' + id, on ? t(name + '已启用', name + ' enabled') : t(name + '已停用', name + ' disabled'));
      }));
      row.append(label, moves, switchLabel);
      list.append(row);
    }
    body.append(list);
    const preview = el('div', 'demo-visual vi-overview-order');
    preview.append(el('strong', 'demo-label', t('总览显示顺序', 'Order in the overview')),
      el('p', '', enabled.length ? enabled.map(id => t(...names[id])).join(' · ') : t('当前暂无已启用模块', 'No modules enabled')));
    body.append(preview);
    if (Object.keys(order).some(group => order[group].some((id, i) => s.order[group][i] !== id))) {
      body.append(action('modules.resetOrder', t('恢复默认', 'Restore default order'), () => {
        s.order = freshOrder();
        paint('modules.category.' + category, t('已恢复各分类的默认顺序。', 'Restored the default order in all categories.'));
      }, 'demo-button secondary'));
    }
  });
}

const sampleValues = {
  remote: ['未连接', 'Disconnected'], translate: ['截图快捷键', 'Screenshot shortcut'], windowDrag: ['⌥ Option', '⌥ Option'],
  coverArchive: ['未收藏', 'Not saved'], openList: ['未挂载', 'Unmounted'], missionControlClose: ['关闭', 'Off'], moleCleanup: ['就绪', 'Ready'],
  inputSource: ['简体拼音', 'Pinyin – Simplified'], audioInput: ['内置麦克风', 'Built-in microphone'],
  audioOutput: ['内置扬声器', 'Built-in speakers'], fan: ['系统自动', 'System control'],
  quickShutdown: ['就绪', 'Ready'], unattendedAuth: ['关闭', 'Off'], keepAwake: ['关闭', 'Off'],
};

function renderPanel(ctx) {
  const { state: s, t } = ctx;
  if (!s.modules) {
    s.modules = moduleSettings({});
    s.modules.enabled.tasks = s.modules.enabled.githubContributions = s.modules.enabled.weather = s.modules.enabled.translate = true;
  }
  s.open ??= true;
  s.category ??= 'information';
  s.page ??= 'overview';
  s.children ??= {};
  let dismissTimer;
  const clearDismiss = () => clearTimeout(dismissTimer);
  let repaint;
  function close() {
    s.open = false;
    s.menu = false;
    s.page = 'overview';
    s.inline = null;
    if (s.children.time) Object.assign(s.children.time, { instant: null, region: 'local', expanded: false });
    repaint('panel.toggle');
  }
  const root = scene(ctx, 'panel', (stage, paint, say, clean) => {
    repaint = paint;
    const bar = el('div', 'vi-menubar');
    const togglePanel = action('panel.toggle', '', () => {
      if (s.quit) { s.quit = false; s.open = true; paint('panel.toggle'); }
      else if (s.open) close();
      else { s.open = true; paint('panel.toggle'); }
    }, 'demo-button vi-menubar-button');
    togglePanel.append(icon(wing, 23));
    if (s.quit) togglePanel.append(el('span', '', t('重新打开 Volair', 'Reopen Volair')));
    togglePanel.setAttribute('aria-label', s.quit ? t('重新打开 Volair', 'Reopen Volair')
      : s.open ? t('收起 Volair 面板', 'Close the Volair panel') : t('打开 Volair 面板', 'Open the Volair panel'));
    togglePanel.setAttribute('aria-expanded', String(s.open));
    bar.append(togglePanel, el('span', 'vi-muted', t('菜单栏', 'Menu bar')));
    stage.append(bar);
    if (!s.open) {
      stage.append(el('p', 'vi-closed', s.quit ? t('模拟应用已退出。', 'The simulated app has quit.') : t('面板已收起，后台管理继续。', 'Panel closed. Background management continues.')));
      return;
    }
    const body = el('div', 'glass-popover vi-popover');
    stage.append(body);
    const child = (where, key, render, state) => {
      const mount = el('div', 'vi-nested');
      where.append(mount);
      render({ ...ctx, mount, state: state ?? (s.children[key] ??= {}), onCleanup: clean });
    };
    if (s.page !== 'overview') {
      body.append(action('panel.back', t('‹ 返回总览', '‹ Back to overview'), () => {
        s.page = 'overview';
        paint('panel.more');
      }, 'demo-button secondary'));
      if (s.page === 'about') {
        body.append(aboutCard(t));
        return;
      }
      const views = { modules: renderModules, updates: renderUpdates, shortcuts: renderShortcuts };
      child(body, s.page, views[s.page], s.page === 'modules' ? s.modules : undefined);
      return;
    }
    const head = el('div', 'vi-line vi-panel-head');
    head.append(icon(wing, 40));
    const more = action('panel.more', t('更多', 'More'), () => {
      s.menu = !s.menu;
      paint(s.menu ? 'panel.menu.modules' : 'panel.more');
    }, 'demo-button secondary');
    more.setAttribute('aria-expanded', String(!!s.menu));
    more.setAttribute('aria-haspopup', 'menu');
    more.title = more.textContent;
    more.setAttribute('aria-label', more.title);
    more.replaceChildren(symbol('more'));
    head.append(more);
    body.append(head);
    if (s.menu) {
      const menu = el('div', 'demo-list vi-menu');
      menu.setAttribute('role', 'menu');
      menu.setAttribute('aria-label', t('更多', 'More'));
      const openPage = key => {
        s.menu = false;
        s.inline = null;
        s.page = key;
        paint('panel.back');
      };
      const items = [
        ['modules', t('功能模块…', 'Modules…'), () => openPage('modules')],
        ['shortcuts', t('快捷键…', 'Shortcuts…'), () => openPage('shortcuts')],
        ['login', t('登录时启动', 'Open at Login'), () => {
          s.login = !s.login; s.menu = false;
          paint('panel.more', s.login ? t('已开启登录时启动。', 'Open at Login enabled.') : t('已关闭登录时启动。', 'Open at Login disabled.'));
        }],
        ['updates', t('检查更新…', 'Check for Updates…'), () => openPage('updates')],
        ['about', t('关于 Volair', 'About Volair'), () => openPage('about')],
        ['quit', t('退出 Volair', 'Quit Volair'), () => { s.quit = true; close(); }],
      ];
      for (const [key, label, run] of items) {
        const b = action('panel.menu.' + key, label, run, 'demo-choice vi-menu-item');
        b.setAttribute('role', key === 'login' ? 'menuitemcheckbox' : 'menuitem');
        if (key === 'login') {
          b.setAttribute('aria-checked', String(!!s.login));
          if (s.login) b.append(el('span', '', '✓'));
        }
        menu.append(b);
      }
      menu.addEventListener('keydown', e => {
        const buttons = [...menu.children];
        const i = buttons.indexOf(e.target);
        const next = { ArrowDown: (i + 1) % buttons.length, ArrowUp: (i + buttons.length - 1) % buttons.length, Home: 0, End: buttons.length - 1 }[e.key];
        if (next !== undefined) { e.preventDefault(); buttons[next].focus(); }
      });
      body.append(menu);
    }
    const groups = Object.keys(order).filter(g => s.modules.order[g].some(id => s.modules.enabled[id]));
    if (!groups.includes(s.category)) s.category = groups[0] ?? 'information';
    const go = key => { s.category = key; s.inline = null; paint('panel.category.' + key); };
    const pages = el('div', 'vi-pages');
    if (groups.length > 1) {
      const tabs = choices('panel.category', t('面板分类', 'Panel category'),
        groups.map(key => [key, t(...categories[key])]), s.category, go);
      tabs.className = 'categories';
      for (const [i, tab] of Array.from(tabs.children).entries()) {
        tab.className = '';
        tab.title = tab.textContent;
        tab.setAttribute('aria-label', tab.title);
        tab.replaceChildren(symbol(({information:'info',tasks:'tasks'})[groups[i]] || groups[i]));
      }
      pages.append(tabs);
    }
    const list = el('div', 'demo-list vi-list');
    for (const id of s.modules.order[s.category].filter(id => s.modules.enabled[id])) {
      if (id === 'tasks') {
        child(list, id, infoScenes.tasks.render);
      } else if (infoScenes[id]) {
        if (s.inline === id) child(list, id, infoScenes[id].render);
        else {
          const state = s.children[id] ??= {};
          const row = disclosure('panel.row.' + id, t(...names[id]), overviewReading(id, state, t), false, () => {
            s.inline = id;
            state.expanded = true;
            paint(id === 'time' ? 'time.expand' : id + '.summary');
          });
          list.append(row);
          if (id === 'time' && state.instant == null) {
            let timer;
            function tick() {
              row.querySelector('.demo-value').textContent = overviewReading(id, state, t);
              timer = setTimeout(tick, 60_000 - Date.now() % 60_000 + 10);
            }
            tick();
            clean(() => clearTimeout(timer));
          }
        }
      } else list.append(fact(t(...names[id]), id === 'translate' ? '⌥⇧A' : t(...sampleValues[id])));
      const row = list.lastElementChild;
      if (!row.classList.contains('vi-nested')) {
        row.classList.add('vi-panel-row');
        row.prepend(featureIcon(id));
      }
    }
    if (!groups.length) list.append(el('p', 'vi-muted', t('当前暂无已启用模块', 'No modules enabled')),
      action('panel.emptyModules', t('功能模块…', 'Modules…'), () => { s.page = 'modules'; paint('panel.back'); }));
    pages.append(list);
    body.append(pages);
  });

  const categoryButtons = () => [...root.querySelectorAll('[data-action^="panel.category."]')];
  function step(delta) {
    const buttons = categoryButtons();
    const i = buttons.findIndex(b => b.getAttribute('aria-pressed') === 'true');
    if (i >= 0) buttons[i + delta]?.click();
  }
  const canPage = target => target instanceof Element && target.closest('.vi-pages')
    && !target.closest('input, select, textarea, [contenteditable=true]') && categoryButtons().length > 1;
  const listeners = new AbortController();
  const { signal } = listeners;
  ctx.onCleanup(() => listeners.abort());
  let wheel = { at: -Infinity };
  root.addEventListener('wheel', e => {
    if (!canPage(e.target) || e.ctrlKey || e.metaKey || e.altKey || e.buttons) return;
    if (e.timeStamp - wheel.at > 240) wheel = { x: 0, y: 0, locked: false, vertical: false };
    wheel.at = e.timeStamp;
    if (wheel.locked) { e.preventDefault(); return; }
    if (wheel.vertical) return;
    const scale = e.deltaMode === 1 ? 16 : e.deltaMode === 2 ? 100 : 1;
    wheel.x += e.deltaX * scale;
    wheel.y += e.deltaY * scale;
    if (Math.abs(wheel.y) >= 6 && Math.abs(wheel.y) > Math.abs(wheel.x) * 1.35) wheel.vertical = true;
    if (wheel.vertical || Math.abs(wheel.x) <= Math.abs(wheel.y) * 1.35) return;
    e.preventDefault();
    if (Math.abs(wheel.x) >= 24) { wheel.locked = true; step(Math.sign(wheel.x)); }
  }, { passive: false, signal });
  let touch;
  root.addEventListener('touchstart', e => {
    touch = canPage(e.target) && e.touches.length === 1 ? e.touches[0] : null;
  }, { passive: true, signal });
  root.addEventListener('touchcancel', () => { touch = null; }, { passive: true, signal });
  root.addEventListener('touchend', e => {
    if (!touch) return;
    const end = [...e.changedTouches].find(p => p.identifier === touch.identifier);
    if (end && !e.touches.length) {
      const dx = end.clientX - touch.clientX;
      const dy = end.clientY - touch.clientY;
      if (Math.abs(dx) >= 36 && Math.abs(dx) > Math.abs(dy) * 1.35) {
        if (e.cancelable) e.preventDefault();
        step(-Math.sign(dx));
      }
    }
    touch = null;
  }, { passive: false, signal });

  let keyboard = false;
  root.addEventListener('keydown', e => {
    clearDismiss();
    keyboard = true;
    if (e.key !== 'Escape' || e.defaultPrevented || e.isComposing || !s.open || e.target.closest('input, textarea, select')) return;
    e.preventDefault();
    if (s.menu) { s.menu = false; repaint('panel.more'); }
    else if (s.page !== 'overview') { s.page = 'overview'; repaint('panel.more'); }
    else close();
  }, { signal });
  root.addEventListener('pointerdown', () => { keyboard = false; clearDismiss(); }, { signal });
  root.addEventListener('pointerenter', clearDismiss, { signal });
  root.addEventListener('pointerleave', e => {
    clearDismiss();
    if (e.pointerType !== 'mouse' || !s.open || s.menu || keyboard || e.buttons || root.querySelector('input:focus, select:focus, textarea:focus')) return;
    dismissTimer = setTimeout(() => { if (s.open && !s.menu) close(); }, 500);
  }, { signal });
  ctx.onCleanup(clearDismiss);
}

function renderLogin(ctx) {
  const { state: s, t } = ctx;
  s.policy ??= 'allow';
  scene(ctx, 'login', (body, paint) => {
    const pending = s.registered && s.policy === 'ask';
    if (s.settings) {
      const box = el('div', 'demo-visual vi-sheet');
      box.append(el('h4', '', t('登录项 · 模拟系统设置', 'Login Items · simulated settings')),
        fact('Volair', t('需要允许', 'Approval required')),
        controlRow(action('login.approve', t('允许 Volair', 'Allow Volair'), () => {
          s.policy = 'allow'; s.settings = false; s.test = null;
          paint('login.toggle', t('Volair 将在下次登录时启动。', 'Volair will open the next time you log in.'));
        }, 'demo-button primary'), action('login.back', t('返回', 'Back'), () => {
          s.settings = false; paint('login.settings');
        }, 'demo-button secondary')));
      body.append(box);
      return;
    }
    const row = el('label', 'demo-row vi-login');
    row.append(el('strong', 'demo-label', t('登录时启动', 'Open at Login')), toggle('login.toggle',
      t('登录时启动', 'Open at Login'), !!s.registered, on => {
        s.registered = on; s.test = null;
        paint('login.toggle', on ? (s.policy === 'ask' ? t('等待系统允许。', 'Waiting for approval in Login Items.') : t('已开启登录时启动。', 'Open at Login enabled.'))
          : t('已关闭登录时启动。', 'Open at Login disabled.'));
      }));
    body.append(row, field(t('模拟系统响应', 'Simulated system response'), select('login.policy',
      t('模拟系统响应', 'Simulated system response'), [
        ['allow', t('已允许', 'Already approved')], ['ask', t('需要在登录项中允许', 'Ask for approval in Login Items')],
      ], s.policy, v => { s.policy = v; s.test = null; paint('login.policy'); })));
    if (pending) body.append(el('p', 'vi-notice', t('请在系统设置的登录项中允许 Volair。', 'Allow Volair in Login Items in System Settings.')),
      action('login.settings', t('打开登录项设置', 'Open Login Items settings'), () => { s.settings = true; paint('login.approve'); }, 'demo-button primary'));
    body.append(action('login.test', t('模拟下次登录', 'Try the next login'), () => {
      s.test = !s.registered ? 'off' : pending ? 'pending' : 'opened';
      paint('login.test', t('模拟登录已完成。', 'Simulated login complete.'));
    }, 'demo-button secondary'));
    if (s.test) {
      const results = { off: ['已关闭自动启动', 'Automatic launch is off'], pending: ['仍在等待系统允许', 'Still waiting for approval'], opened: ['Volair 已启动', 'Volair opened'] };
      body.append(fact(t('本次登录结果', 'Login result'), t(...results[s.test])));
    }
  });
}

const baseVersion = '0.8.0';
const release = '1.0.0';
function renderUpdates(ctx) {
  const { state: s, t } = ctx;
  s.stage ??= 'idle';
  s.feed ??= 'available';
  s.installed ??= baseVersion;
  scene(ctx, 'updates', (body, paint) => {
    function check() {
      if (s.feed === 'offline') { s.stage = 'failed'; s.failure = 'offline'; }
      else if (s.feed === 'current' || s.installed === release) s.stage = 'current';
      else s.stage = 'offered';
      paint(s.stage === 'failed' ? 'updates.retry' : s.stage === 'offered' ? 'updates.download' : 'updates.close',
        t('检查完成。', 'Check complete.'));
    }
    function dismiss() { s.stage = 'idle'; paint('updates.check'); }
    body.append(fact(t('已安装的样例版本', 'Installed sample version'), (s.installed === baseVersion ? 'Vorsmate ' : 'Volair ') + s.installed));
    const feedOptions = [
      ['available', t('提供 v1.0.0', 'v1.0.0 available')], ['current', t('已是最新版本', 'Already up to date')],
      ['offline', t('离线', 'Offline')], ['signature', t('安装包签名无效', 'Invalid package signature')],
    ];
    body.append(field(t('模拟更新源', 'Simulated update feed'), select('updates.feed', t('模拟更新源', 'Simulated update feed'),
      feedOptions, s.feed, key => { s.feed = key; if (s.stage !== 'failed') s.stage = 'idle'; paint('updates.feed'); })));
    const box = el('div', 'demo-visual vi-sheet');
    const later = () => {
      s.stage = 'idle';
      paint('updates.check', t('已推迟更新，当前版本为 ', 'Update deferred. You’re still on version ') + s.installed);
    };
    const defer = () => action('updates.later', t('稍后', 'Later'), later, 'demo-button secondary');
    function header(zh, en, detail) { box.append(el('h4', '', t(zh, en))); if (detail) box.append(el('p', 'vi-muted', detail)); }
    switch (s.stage) {
      case 'idle':
        box.append(action('updates.check', t('检查更新…', 'Check for Updates…'), check, 'demo-button primary'));
        break;
      case 'offered':
        header('新版本已就绪', 'An update is available', s.installed + ' → ' + release);
        box.append(fact(t('更新清单签名', 'Update feed signature'), t('通过', 'Verified')),
          controlRow(action('updates.download', t('更新', 'Update'), () => {
            if (s.feed === 'signature') {
              s.stage = 'failed'; s.failure = 'signature';
              paint('updates.retry', t('安装包签名验证失败。', 'Package signature verification failed.'));
            } else {
              s.stage = 'ready'; paint('updates.restart', t('样例安装包已准备好。', 'The sample update is ready.'));
            }
          }, 'demo-button primary'), defer()));
        break;
      case 'ready':
        header('可以更新了', 'Ready to update', t('重启后继续使用现有设置。', 'Your settings carry over after relaunch.'));
        box.append(fact(t('安装包签名', 'Package signature'), t('通过', 'Verified')),
          controlRow(action('updates.restart', t('重启更新', 'Relaunch to update'), () => {
            s.installed = release; s.stage = 'done';
            paint('updates.close', t('模拟应用已重启。', 'The simulated app has relaunched.'));
          }, 'demo-button primary'), defer()));
        break;
      case 'failed':
        header(s.failure === 'offline' ? '暂时无法完成更新' : '更新验签失败', s.failure === 'offline' ? 'Cannot reach the update feed' : 'Update signature verification failed',
          s.failure === 'offline' ? t('切回可用的样例更新源后重试。', 'Select an available sample feed and retry.')
            : t('安装已停止。选择有效的样例更新源后重试。', 'Installation stopped. Select a valid sample feed and retry.'));
        box.append(controlRow(action('updates.retry', t('重试', 'Retry'), check, 'demo-button primary'),
          action('updates.close', t('关闭', 'Close'), dismiss, 'demo-button secondary')));
        break;
      case 'done':
      case 'current':
        if (s.stage === 'done') header('更新完成', 'Update complete', (s.installed === baseVersion ? 'Vorsmate ' : 'Volair ') + s.installed);
        else header('已是最新版本', 'You’re up to date', (s.installed === baseVersion ? 'Vorsmate ' : 'Volair ') + s.installed);
        box.append(action('updates.close', t('好', 'OK'), dismiss));
        break;
    }
    body.append(box);
    if (s.installed !== baseVersion) body.append(action('updates.reset', t('重置样例版本', 'Reset sample version'), () => {
      s.installed = baseVersion; s.stage = 'idle'; s.feed = 'available'; paint('updates.check');
    }, 'demo-button secondary'));
  });
}

// A real pointer drag and a two-button keyboard/touch path share the same copy operation.
function installerDisk(body, s, t, paint, say, clean) {
  const disk = el('div', 'demo-visual vi-disk');
  disk.append(el('h4', '', 'Volair-1.0.0.dmg'));
  const targets = el('div', 'vi-disk-targets');
  function copy() {
    if (s.stage !== 'mounted') return;
    s.stage = 'copied'; s.selected = false;
    paint('install.launch', t('Volair.app 已拷贝到样例「应用程序」。', 'Volair.app was copied to the sample Applications folder.'));
  }
  const source = action('install.app', '', () => {
    s.selected = true;
    source.setAttribute('aria-pressed', 'true');
    say(t('已选中 Volair.app。点「应用程序」拷贝。', 'Volair.app selected. Choose Applications to copy it.'));
  }, 'demo-choice vi-disk-target vi-file');
  source.setAttribute('aria-pressed', String(!!s.selected));
  source.append(icon(appIcon, 44), el('span', '', 'Volair.app'));
  const target = action('install.copy', '', copy, 'demo-choice vi-disk-target');
  target.setAttribute('aria-label', t('拷贝到应用程序', 'Copy to Applications'));
  target.append(el('span', 'vi-folder'), el('span', '', t('应用程序', 'Applications')));
  targets.append(source, target);
  disk.append(targets, el('p', 'vi-muted', t('把应用拖到文件夹，或点「应用程序」拷贝。', 'Drag the app into the folder, or choose Applications to copy it.')));
  body.append(disk);
  let drag;
  const hits = (x, y) => {
    const r = target.getBoundingClientRect();
    return x >= r.left && x <= r.right && y >= r.top && y <= r.bottom;
  };
  function stop() {
    if (!drag) return;
    const { id } = drag;
    drag = null;
    if (source.hasPointerCapture(id)) source.releasePointerCapture(id);
    source.style.removeProperty('transform');
    source.classList.remove('vi-dragging');
    target.classList.remove('vi-drop-ready');
  }
  source.addEventListener('pointerdown', e => {
    if (!e.isPrimary || e.button !== 0) return;
    drag = { id: e.pointerId, x: e.clientX, y: e.clientY, moved: false };
    source.setPointerCapture(e.pointerId);
  });
  source.addEventListener('pointermove', e => {
    if (!drag || e.pointerId !== drag.id) return;
    const x = e.clientX - drag.x, y = e.clientY - drag.y;
    if (!drag.moved && Math.hypot(x, y) < 6) return;
    drag.moved = true;
    source.classList.add('vi-dragging');
    source.style.transform = 'translate(' + x + 'px,' + y + 'px)';
    target.classList.toggle('vi-drop-ready', hits(e.clientX, e.clientY));
  });
  source.addEventListener('pointerup', e => {
    if (!drag || e.pointerId !== drag.id) return;
    const dropped = drag.moved && hits(e.clientX, e.clientY);
    stop();
    if (dropped) copy();
  });
  source.addEventListener('pointercancel', stop);
  source.addEventListener('lostpointercapture', stop);
  source.addEventListener('keydown', e => {
    if (e.key === 'Escape') {
      e.preventDefault(); stop(); s.selected = false;
      source.setAttribute('aria-pressed', 'false'); say(t('已取消选择。', 'Selection cleared.'));
    }
  });
  clean(stop);
}

function renderInstall(ctx) {
  const { state: s, t } = ctx;
  s.os ??= '14';
  s.chip ??= 'arm64';
  s.stage ??= 'image';
  scene(ctx, 'install', (body, paint, say, clean) => {
    function machine(key, value) {
      s[key] = value; s.stage = 'image'; s.selected = false;
      paint('install.' + key);
    }
    const fields = el('div', 'vi-fields');
    fields.append(field(t('样例系统', 'Sample macOS'), select('install.os', t('样例系统', 'Sample macOS'),
      ['13', '14', '15', '26'].map(v => [v, 'macOS ' + v]), s.os, v => machine('os', v))),
      field(t('处理器', 'Processor'), select('install.chip', t('处理器', 'Processor'),
        [['arm64', t('Apple 芯片', 'Apple silicon')], ['x86_64', 'Intel']], s.chip, v => machine('chip', v))));
    body.append(fields);
    const supported = Number(s.os) >= 14;
    if (!supported) {
      body.append(el('p', 'vi-notice', t('macOS 13 无法运行 Volair。选择 macOS 14 或更新版本继续练习。', 'Volair requires macOS 14 or later. Choose a supported version to continue.')));
      return;
    }
    const architecture = s.chip === 'arm64' ? 'arm64' : 'x86_64';
    body.append(fact(t('适用安装包', 'Compatible package'), 'Universal · ' + architecture));
    switch (s.stage) {
      case 'image':
        body.append(action('install.mount', t('打开 Volair-1.0.0.dmg', 'Open Volair-1.0.0.dmg'), () => {
          s.stage = 'mounted'; paint('install.app', t('样例磁盘镜像已打开。', 'Sample disk image opened.'));
        }, 'demo-button primary'));
        break;
      case 'mounted':
        installerDisk(body, s, t, paint, say, clean);
        break;
      case 'copied': {
        const folder = el('div', 'demo-visual vi-sheet');
        folder.append(el('h4', '', t('应用程序', 'Applications')), fact('Volair.app', 'v' + release),
          action('install.launch', t('从应用程序打开', 'Open from Applications'), () => {
            s.stage = 'running'; paint('install.panel', t('Volair 已出现在样例菜单栏。', 'Volair appeared in the sample menu bar.'));
          }, 'demo-button primary'));
        body.append(folder);
        break;
      }
      case 'running':
      case 'panel': {
        const open = action('install.panel', '', () => {
          s.stage = s.stage === 'panel' ? 'running' : 'panel'; paint('install.panel');
        }, 'demo-button vi-menubar-button');
        open.setAttribute('aria-expanded', String(s.stage === 'panel'));
        open.append(icon(wing, 25), el('span', '', t('菜单栏中的 Volair', 'Volair in the menu bar')));
        body.append(open);
        if (s.stage === 'panel') body.append(fact(t('信息 · 时间对照', 'Information · Time comparison'), t('当地 / 美西', 'Local / Pacific')));
        break;
      }
    }
    if (s.stage !== 'image') body.append(action('install.reset', t('重新练习安装', 'Start the installation again'), () => {
      s.stage = 'image'; s.selected = false; paint('install.mount');
    }, 'demo-button secondary'));
  });
}

function aboutCard(t) {
  const card = el('div', 'demo-visual vi-about');
  card.append(icon(appIcon, 48));
  const text = el('div', 'vi-stack');
  text.append(el('strong', '', 'Volair'), el('span', 'vi-muted', t('版本 ', 'Version ') + release));
  card.append(text);
  return card;
}
function renderAbout(ctx) {
  const { state: s, t } = ctx;
  s.view ??= 'menu';
  scene(ctx, 'about', (body, paint) => {
    if (s.view === 'about') {
      body.append(aboutCard(t), action('about.close', t('关闭关于窗口', 'Close About window'), () => {
        s.view = 'menu'; paint('about.open');
      }, 'demo-button secondary'));
    } else if (s.view === 'quit') {
      body.append(el('p', '', t('模拟应用已退出，菜单栏图标已移除。', 'The simulated app has quit and its menu bar icon is gone.')),
        action('about.reopen', t('重新打开 Volair', 'Reopen Volair'), () => { s.view = 'menu'; paint('about.open'); }, 'demo-button primary'));
    } else {
      const menu = el('div', 'demo-list vi-menu');
      menu.setAttribute('role', 'group');
      menu.setAttribute('aria-label', t('更多', 'More'));
      menu.append(action('about.open', t('关于 Volair', 'About Volair'), () => { s.view = 'about'; paint('about.close'); }, 'demo-choice vi-menu-item'),
        action('about.quit', t('退出 Volair', 'Quit Volair'), () => {
          s.view = 'quit'; paint('about.reopen', t('模拟应用已退出。', 'The simulated app has quit.'));
        }, 'demo-choice vi-menu-item'));
      body.append(menu);
    }
    body.append(disclosure('about.feedback', t('README · 问题反馈', 'README · Issues'), 'GitHub', !!s.feedback, () => {
      s.feedback = !s.feedback; paint('about.feedback');
    }));
    if (!s.feedback) return;
    const draft = mark(el('textarea', 'vi-input'), 'about.draft');
    draft.rows = 3;
    draft.placeholder = t('写下版本、操作和看到的结果…', 'Describe the version, what you did and what happened…');
    draft.value = s.draft ?? '';
    draft.addEventListener('input', () => { s.draft = draft.value; });
    body.append(el('p', 'vi-muted', '0xTotoroX/volair · GitHub Issues'),
      field(t('网页内的反馈草稿', 'Feedback draft on this page'), draft));
  });
}

function renderShortcuts(ctx) {
  const { t, state } = ctx;
  state.modifier ??= 'option';
  scene(ctx, 'shortcuts', (body, paint) => {
    body.append(fact(t('截图','Screenshot'), '⌥⇧A'),
      field(t('窗口拖动触发键','Window drag modifier'), select('shortcuts.modifier', t('触发键','Modifier'),
        [['option','⌥ Option'],['control','⌃ Control'],['command','⌘ Command'],['shift','⇧ Shift']], state.modifier,
        value => { state.modifier = value; paint('shortcuts.modifier'); })),
      action('shortcuts.check', t('检查 Typeless','Check Typeless'), () => {
        state.checked = true; paint('shortcuts.check', t('示例检查完成','Sample check complete'));
      },'demo-button secondary'));
    if (state.checked) body.append(fact('Typeless', t('示例快捷键已就绪','Sample shortcut ready')));
  });
}
function renderAirBrowser(ctx) {
  const { t, state } = ctx;
  const bookmarks = [['docs','文档','Docs'],['maps','地图','Maps'],['music','音乐','Music']];
  state.query ??= '';
  scene(ctx, 'airBrowser', body => {
    const input = mark(el('input','vi-input'), 'air.search');
    input.type = 'search'; input.value = state.query; input.placeholder = t('搜索收藏','Search bookmarks');
    const list = el('ul','vi-air-links');
    function filter() {
      state.query = input.value;
      const matches = bookmarks.filter(row => row.join(' ').toLowerCase().includes(state.query.trim().toLowerCase()));
      list.replaceChildren(...matches.map(([,zh,en]) => el('li','',t(zh,en))));
      if (!matches.length) list.append(el('li','vi-muted',t('没有匹配的收藏','No matching bookmarks')));
    }
    input.addEventListener('input',filter); filter();
    body.append(field(t('新标签页收藏','New tab bookmarks'), input),list);
  });
}
function renderAirObsidian(ctx) {
  const { t, state } = ctx;
  state.room ??= 'projects';
  const rooms = [['projects', t('项目','Projects')],['reading', t('阅读','Reading')]];
  scene(ctx, 'airObsidian', (body, paint) => {
    body.append(choices('air.room', t('房间','Room'), rooms, state.room, key => {
      state.room = key; paint('air.room.' + key);
    }), fact(t('当前房间','Current room'), rooms.find(([id]) => id === state.room)[1]));
  });
}

export default [
  {
    id: 'panel', title: ['菜单栏面板', 'Menu bar panel'],
    summary: ['从展翼图标打开总览，横向切换分类，再从「更多」进入设置。', 'Open the overview from the gull icon, move between categories and reach settings from More.'],
    guide: [
      ['点击菜单栏的 Volair 图标，从顶部选择信息、待办、工具或系统。有已启用模块的分类才会显示。', 'Click the Volair menu bar icon. Choose Information, Tasks, Tools or System. Categories appear when they contain an enabled module.'],
      ['在总览上横滚鼠标或用触控板双指左右滑动。一次手势移动一个分类，到边界停止。', 'Scroll horizontally with a mouse or swipe sideways with two fingers on a trackpad. Each gesture moves one category and stops at the end.'],
      ['点右上「更多」进入常用设置。按 Esc 或移开鼠标收起面板，已开启的后台管理会继续。', 'Open More (更多) at the top right for settings. Press Escape or move the pointer away to close the panel. Background management continues.'],
    ], requirement: ['样例已启用待办、天气、GitHub 贡献和截图，可在四个分类间切换。', 'Tasks, Weather, GitHub contributions and Screenshot are enabled here so you can try all four tabs.'], render: renderPanel,
  },
  {
    id: 'modules', title: ['功能模块', 'Modules'],
    summary: ['挑选总览里要显示的模块，在分类内排好顺序，随时恢复默认排列。', 'Choose which modules appear in the overview, arrange each category and restore the default order.'],
    guide: [
      ['在面板右上角选「更多 → 功能模块…」，找到要调整的分类。', 'Open More (更多) → Modules (功能模块…) at the top right of the panel and find a category.'],
      ['用行末开关启停模块。用上下箭头调整分类内顺序。启用待办后，顶部会出现独立分类。', 'Use a row’s switch to enable or disable it. The arrows reorder the category. Enabling Tasks adds its own tab.'],
      ['调整后可点「恢复默认」恢复顺序，已选开关会保留。点左上「Volair」返回总览。', 'After a move, Restore defaults (恢复默认) restores the order and keeps your switches. Choose Volair at the top left to go back.'],
    ], requirement: ['初始显示时间对照和七个系统模块。遥控器需要配套应用，本样例按已安装展示。', 'Time comparison and the seven System modules start enabled. Remote appears when its companion app is present, as in this sample.'], render: renderModules,
  },
  {
    id: 'shortcuts', title: ['快捷键','Shortcuts'],
    summary: ['在同一处管理截图和窗口拖动的快捷键，也可以检查 Typeless。','Manage screenshot and window drag shortcuts and check Typeless in one place.'],
    guide: [
      ['点菜单栏图标，在「更多 → 快捷键…」选择要设置的工具。','Open the menu bar panel and choose More → Shortcuts.'],
      ['修改截图快捷键或窗口拖动的触发键。需要排查听写时，在 Typeless 行点「检查」。','Change the screenshot shortcut or window drag modifier. To troubleshoot dictation, choose Check beside Typeless.']
    ], render: renderShortcuts,
  },
  {
    id: 'airBrowser', title: ['Air 浏览器扩展','Air for Chromium'],
    summary: ['在新标签页搜索本机收藏、调整分组顺序，并在同一窗口复用新标签页。','Search local bookmarks, reorder groups and reuse a New Tab in the same window.'],
    guide: [
      ['浏览器扩展单独分发为 Air-Browser.zip。解压后在 Chromium 的扩展管理页加载该目录。','The extension ships separately as Air-Browser.zip. Extract it and load the folder from Chromium’s extensions page.'],
      ['打开一个新标签页查看收藏和分组。升级解压版时沿用原有扩展目录和浏览器配置。','Open a new tab to see your bookmarks and groups. When upgrading an unpacked copy, keep its directory and browser profile.']
    ], requirement: ['属于 Volair 1.0 的配套项目，独立安装。','A Volair 1.0 companion, installed separately.'], render: renderAirBrowser,
  },
  {
    id: 'airObsidian', title: ['Air Obsidian 插件','Air for Obsidian'],
    summary: ['在笔记库内切换房间、复用标签，或将笔记和文件夹拖给 Codex。','Switch rooms, reuse tabs and drag notes or folders from a vault into Codex.'],
    guide: [
      ['Air-Obsidian.zip 独立分发。在目标笔记库安装后，到 Obsidian 的第三方插件中启用 Air。','Air-Obsidian.zip is distributed separately. Install it in the target vault and enable Air under Community plugins.'],
      ['打开 Air 切换房间。升级已有 Chibi 时使用随项目提供的迁移安装方式，可保留房间顺序、工作区标签和快捷键。','Open Air to switch rooms. Use the project’s migration installer when upgrading from Chibi to keep room order, workspace tabs and shortcuts.']
    ], requirement: ['需要 Obsidian 与目标笔记库。','Requires Obsidian and a vault.'], render: renderAirObsidian,
  },
  {
    id: 'login', title: ['登录时启动', 'Open at Login'],
    summary: ['选择 Volair 是否随登录启动，核对需要系统允许时的开关状态。', 'Choose whether Volair opens when you log in and see how a pending approval affects startup.'],
    guide: [
      ['从菜单栏打开 Volair，在右上「更多」勾选「登录时启动」。', 'Open Volair from the menu bar, then choose Open at Login (登录时启动) in More (更多).'],
      ['若面板提示需要允许，点「打开登录项设置」，在 macOS 登录项中允许 Volair。', 'If approval is needed, choose Open Login Items settings (打开登录项设置) and allow Volair in macOS.'],
      ['回到同一个菜单取消勾选，即可关闭登录启动。', 'Clear the same menu item to turn automatic launch off.'],
    ], requirement: ['正式应用由用户主动注册登录项。待系统允许时，菜单开关仍显示已勾选。', 'You enable the login item yourself in the release app. Its switch stays checked while macOS approval is pending.'], render: renderLogin,
  },
  {
    id: 'updates', title: ['检查更新', 'Check for updates'],
    summary: ['检查签名更新、推迟安装或确认重启，也能练习从断网和无效签名中恢复。', 'Check for a signed update, defer it or confirm a relaunch. Try recovering from an offline feed or an invalid signature.'],
    guide: [
      ['在正式版右上选「更多 → 检查更新…」。应用启动一分钟后也会自动检查，之后每 12 小时一次。', 'In the release app, choose More (更多) → Check for Updates (检查更新…). Automatic checks run one minute after launch and every 12 hours after that.'],
      ['有新版时核对版本号，选「更新」下载，或选「稍后」。失败时可在同一窗口点「重试」。', 'Review the offered version. Choose Update (更新) to download it, Later (稍后) to defer, or Retry (重试) after a failure.'],
      ['看到「可以更新了」后选「重启更新」。更新保留配置和风扇助手授权。', 'When the update is ready (可以更新了), choose Relaunch to update (重启更新). Your settings and fan helper authorization carry over.'],
    ], requirement: ['正式版分别验证更新清单与安装包签名。v0.3.2 及以前需先手动安装一次 v0.4.0 或更高版本。', 'The release app verifies both the feed and the package. For v0.3.2 or earlier, manually install v0.4.0 or later once.'], render: renderUpdates,
  },
  {
    id: 'install', title: ['安装 Volair', 'Install Volair'],
    summary: ['核对系统与处理器，练习把应用从磁盘镜像拖到「应用程序」，再从菜单栏打开。', 'Check your Mac’s compatibility, copy the app from its disk image to Applications, then open its menu bar panel.'],
    guide: [
      ['在项目发布页确认版本并下载对应 DMG。此处演练的是 Volair 1.0。', 'Check the version on the project’s Releases page and download its DMG. This walkthrough uses the Volair 1.0 sample.'],
      ['打开磁盘镜像，把 Volair.app 拖入「应用程序」。', 'Open the disk image and drag Volair.app into Applications (应用程序).'],
      ['从「应用程序」启动 Volair，再点菜单栏的展翼图标。', 'Launch Volair from Applications, then click the gull icon in the menu bar.'],
    ], requirement: ['Volair 需要 macOS 14 或更高版本。Apple 芯片与 Intel 机型共用一个 Universal 安装包，应用界面为简体中文。', 'Volair requires macOS 14 or later. Apple silicon and Intel Macs use the same Universal disk image. The app interface is in Simplified Chinese.'], render: renderInstall,
  },
  {
    id: 'about', title: ['关于与退出', 'About and quit'],
    summary: ['查看版本、退出 Volair，或找到 README 中的反馈入口。', 'Look up your version, quit Volair or find the project’s feedback channel in the README.'],
    guide: [
      ['在菜单栏面板打开「更多 → 关于 Volair」，查看版本后关闭关于窗口。', 'Open More (更多) → About Volair (关于 Volair) in the panel to check the version, then close the About window.'],
      ['需要退出时，在「更多」选择「退出 Volair」。之后可从「应用程序」重新打开。', 'Choose Quit Volair (退出 Volair) in More to quit. You can reopen it from Applications.'],
      ['要反馈问题，在仓库 README 顶部点「问题反馈」进入 GitHub Issues，附上版本和复现步骤。', 'To report a problem, use Issues (问题反馈) at the top of the project README. Include the version and steps to reproduce it.'],
    ], render: renderAbout,
  },
];
