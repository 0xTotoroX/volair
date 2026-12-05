import { el, button, symbol } from './ui.js';

// Keep the live region and keyboard focus in place while a scene changes.
function scene(ctx, id, defaults, draw) {
  const { mount, state, t, onCleanup } = ctx;
  for (const [key, value] of Object.entries(defaults)) state[key] ??= value;
  const root = el('div', 'vt-scene');
  root.dataset.tool = id;
  const body = el('div', 'vt-body');
  const live = el('div', 'demo-status vt-status');
  live.setAttribute('role', 'status');
  live.setAttribute('aria-live', 'polite');
  live.setAttribute('aria-atomic', 'true');
  root.append(body, live);
  mount.append(root);
  let cleanups = [];
  function release() {
    for (const cleanup of cleanups.splice(0)) cleanup();
  }
  function say(message = '') {
    if (live.textContent !== message) live.textContent = message;
  }
  function update(focus) {
    const restore = focus ?? (body.contains(document.activeElement) && document.activeElement.dataset.action);
    release();
    body.replaceChildren();
    say(draw({ body, state, t, update, say, cleanup: fn => cleanups.push(fn) }));
    if (restore) {
      const target = Array.from(body.querySelectorAll('[data-action]')).find(node => node.dataset.action === restore);
      target?.focus({ preventScroll: true });
    }
  }
  onCleanup(release);
  update();
}

function control(id, label, run, style = 'demo-button secondary') {
  const node = button(label, run, style);
  node.dataset.action = id;
  return node;
}

function group(className, ...children) {
  const node = el('div', className);
  node.append(...children);
  return node;
}

function controls(...children) {
  return group('demo-controls vt-controls', ...children);
}

function field(label, input) {
  const node = el('label', 'demo-row vt-field');
  node.append(el('span', 'demo-label', label), input);
  return node;
}

function select(id, label, options, selected, change) {
  const input = el('select', 'demo-choice vt-select');
  input.dataset.action = id;
  for (const [value, title, disabled] of options) {
    const option = el('option', '', title);
    option.value = value;
    option.disabled = Boolean(disabled);
    input.append(option);
  }
  input.value = selected;
  input.addEventListener('change', () => change(input.value));
  const row = field(label, input);
  row.dataset.field = id;
  return row;
}

function slider(id, label, min, max, value, change) {
  const input = el('input', 'vt-range');
  Object.assign(input, { type: 'range', min, max, step: 5, value });
  input.dataset.action = id;
  const readout = el('span', 'vt-percent', value + '%');
  readout.setAttribute('aria-hidden', 'true');
  input.setAttribute('aria-valuetext', value + '%');
  input.addEventListener('input', () => {
    readout.textContent = input.value + '%';
    input.setAttribute('aria-valuetext', input.value + '%');
    change(input.valueAsNumber);
  });
  return field(label, group('vt-slider', input, readout));
}

function titlebar(title) {
  const lights = el('span', 'vt-lights');
  lights.setAttribute('aria-hidden', 'true');
  lights.append(el('i'), el('i'), el('i'));
  return group('vt-titlebar', lights, el('span', '', title));
}

const clamp = (value, min, max) => Math.max(min, Math.min(value, max));
const localizedOptions = (t, rows) => rows.map(([id, zh, en]) => [id, t(zh, en)]);
const signText = {
  en: ['North Cove', 'Coast path · 2.4 km'],
  'zh-Hans': ['北湾', '海岸步道 · 2.4 公里'],
  ja: ['北の入り江', '海岸遊歩道 · 2.4 km'],
};
const targets = [
  ['auto', '自动（中英互译）', 'Auto (Chinese ↔ English)'],
  ['zh-Hans', '简体中文', 'Simplified Chinese'], ['en', '英语', 'English'], ['ja', '日语', 'Japanese'],
];
const markTools = [
  ['rect', '矩形', 'Rectangle'], ['arrow', '箭头', 'Arrow'], ['pen', '画笔', 'Pen'],
];
const inkColors = [
  ['coralRed', '珊瑚红', 'Coral red', '#ff3b30'], ['vibrantOrange', '活力橙', 'Orange', '#ff6b2c'],
  ['emeraldGreen', '翡翠绿', 'Emerald green', '#30d158'], ['electricBlue', '电光蓝', 'Electric blue', '#007aff'],
  ['indigoPurple', '靛蓝紫', 'Indigo', '#5e5ce6'], ['obsidianBlack', '深曜黑', 'Obsidian', '#1c1c1e'],
];
const strokeSizes = [['thin', '细', 'Thin', 2], ['medium', '中', 'Medium', 4], ['thick', '粗', 'Thick', 7]];
const samplePoints = {
  rect: [[23, 88], [171, 150]], arrow: [[210, 52], [154, 101]],
  pen: [[30, 147], [52, 143], [77, 147], [103, 142], [128, 145], [150, 139]],
};

function vector(tag, attributes) {
  const node = document.createElementNS('http://www.w3.org/2000/svg', tag);
  for (const [key, value] of Object.entries(attributes)) node.setAttribute(key, value);
  return node;
}

function markPath({ type, points }) {
  const [x, y] = points[0];
  const [endX, endY] = points.at(-1);
  if (type === 'rect') return 'M' + x + ' ' + y + 'H' + endX + 'V' + endY + 'H' + x + 'Z';
  if (type === 'pen') return 'M' + points.map(point => point.join(' ')).join('L');
  const angle = Math.atan2(endY - y, endX - x);
  const wing = offset => [
    endX - 10 * Math.cos(angle + offset), endY - 10 * Math.sin(angle + offset),
  ].join(' ');
  return 'M' + x + ' ' + y + 'L' + endX + ' ' + endY + 'M' + wing(-0.52) + 'L' + endX + ' ' + endY + 'L' + wing(0.52);
}

function markShape(mark) {
  const color = inkColors.find(([id]) => id === mark.color);
  const size = strokeSizes.find(([id]) => id === mark.size);
  return vector('path', { d: markPath(mark), stroke: (color ?? inkColors[0])[3], 'stroke-width': (size ?? strokeSizes[1])[3],
    'vector-effect': 'non-scaling-stroke' });
}

function drawingLayer(photo, state, finish) {
  const layer = vector('svg', { viewBox: '0 0 320 180', preserveAspectRatio: 'none', 'aria-hidden': 'true', class: 'vt-ink' });
  layer.append(...state.marks.map(markShape));
  photo.append(layer);
  if (state.mode !== 'edit' || !state.tool) return;
  photo.classList.add('vt-drawing');
  let stroke;
  function point(event) {
    const box = layer.getBoundingClientRect();
    return [Math.round(clamp((event.clientX - box.left) / box.width, 0, 1) * 320),
      Math.round(clamp((event.clientY - box.top) / box.height, 0, 1) * 180)];
  }
  function extend(event) {
    if (stroke?.id !== event.pointerId) return;
    const end = point(event);
    const points = stroke.mark.points;
    if (state.tool !== 'pen') points[1] = end;
    else if (end[0] !== points.at(-1)[0] || end[1] !== points.at(-1)[1]) points.push(end);
    stroke.path.setAttribute('d', markPath(stroke.mark));
  }
  layer.addEventListener('pointerdown', event => {
    if (stroke || !event.isPrimary || event.button !== 0) return;
    event.preventDefault();
    const mark = { type: state.tool, points: [point(event)], color: state.color, size: state.size };
    stroke = { id: event.pointerId, mark, path: markShape(mark) };
    layer.append(stroke.path);
    layer.setPointerCapture(event.pointerId);
  });
  layer.addEventListener('pointermove', extend);
  layer.addEventListener('pointerup', event => {
    if (stroke?.id !== event.pointerId) return;
    extend(event);
    const { mark, path } = stroke;
    stroke = null;
    if (mark.points.some(([x, y]) => x !== mark.points[0][0] || y !== mark.points[0][1])) finish(mark);
    else path.remove();
  });
  layer.addEventListener('lostpointercapture', () => {
    stroke?.path.remove();
    stroke = null;
  });
}

function screenshot(ctx) {
  scene(ctx, 'translate', {
    mode: 'ready', target: 'auto', translated: false, hasTranslation: false, ocr: false,
    tool: '', marks: [], color: 'coralRed', size: 'medium', penOptions: false, zoom: 100, opacity: 100, notice: '',
  }, ({ body, state: s, t, update }) => {
    const pinned = s.mode === 'pin';
    const active = s.mode !== 'ready';
    const target = s.target === 'auto' ? 'zh-Hans' : s.target;
    const language = active && s.translated ? target : 'en';
    const [title, line] = signText[language];
    const sign = group('vt-sign', el('b', '', title), el('span', '', line));
    sign.lang = language;
    const photo = group('vt-postcard', sign);
    const frame = group('vt-photo-frame', photo);
    if (s.mode === 'edit') {
      frame.classList.add('crop-frame');
      for (let i = 0; i < 4; i++) {
        const handle = el('i', 'crop-handle');
        handle.setAttribute('aria-hidden', 'true');
        frame.append(handle);
      }
    }
    const stage = group('demo-visual vt-capture', frame);
    stage.dataset.mode = s.mode;
    const stamp = (mark, focus) => {
      s.marks.push(mark);
      s.notice = 'mark';
      update(focus);
    };
    drawingLayer(photo, s, stamp);
    function positionSticker() {
      frame.style.setProperty('--vt-zoom', s.zoom / 100);
      frame.style.opacity = s.opacity / 100;
    }
    if (pinned) positionSticker();
    body.append(stage);
    function restart(mode) {
      Object.assign(s, { mode, marks: [], tool: '', ocr: false, translated: false, hasTranslation: false,
        penOptions: false, color: 'coralRed', size: 'medium', zoom: 100, opacity: 100, notice: mode === 'edit' ? 'capture' : 'closed' });
      update(mode === 'edit' ? 'ocr' : 'capture');
    }
    if (!active) {
      body.append(controls(control('capture', t('开始截图', 'Start capture'), () => restart('edit'), 'demo-button primary')));
      return s.notice === 'closed' ? t('已关闭样例截图。', 'Sample capture closed.') : '';
    }
    function tool(id, icon, label, run) {
      const item = control(id, '', run, 'vt-tool');
      item.title = label;
      item.setAttribute('aria-label', label);
      item.append(symbol(icon));
      return item;
    }
    const ocr = tool('ocr', 'ocr', t('识别文字', 'Read text (OCR)'), () => {
      s.ocr = true; s.tool = ''; s.notice = 'ocr'; update();
    });
    ocr.setAttribute('aria-pressed', String(s.ocr && !s.tool && !s.translated));
    const translateLabel = !s.hasTranslation ? t('翻译选区', 'Translate selection')
      : s.translated ? t('查看原图', 'Show original') : t('查看译文', 'Show translation');
    const translate = tool('translate', 'translate', translateLabel, () => {
      s.translated = !s.translated; s.hasTranslation = true; s.tool = '';
      s.notice = s.translated ? 'translated' : 'original'; update();
    });
    translate.setAttribute('aria-pressed', String(s.translated && !s.tool));
    const actions = group('glass-toolbar vt-toolbar', ocr, translate);
    actions.setAttribute('role', 'group');
    actions.setAttribute('aria-label', t('选区工具', 'Selection tools'));
    if (!pinned) {
      const markup = tool('markup', 'markup', t('标注', 'Markup'), () => {
        s.tool = s.tool ? '' : 'rect'; s.notice = ''; update();
      });
      markup.setAttribute('aria-expanded', String(Boolean(s.tool)));
      actions.append(markup, tool('pin', 'pin', t('钉住贴图', 'Pin image'), () => {
        s.mode = 'pin'; s.tool = ''; s.notice = 'pinned'; update('zoom');
      }));
    }
    actions.append(tool('close', 'dismiss', pinned ? t('关闭贴图', 'Close pin') : t('关闭截图', 'Close capture'), () => restart('ready')));
    stage.append(actions);
    body.append(select('target', t('目标语种', 'Translate into'), localizedOptions(t, targets), s.target, value => {
      s.target = value; s.notice = s.translated ? 'translated' : ''; update();
    }));
    if (s.tool) {
      const tools = controls();
      for (const [key, zh, en] of markTools) {
        const item = control(key, t(zh, en), () => { s.tool = key; update(); });
        item.setAttribute('aria-pressed', String(s.tool === key));
        tools.append(item);
      }
      const undo = control('undo', t('撤销标注', 'Undo mark'), () => { s.marks.pop(); s.notice = 'undone'; update(); });
      undo.disabled = !s.marks.length;
      const options = el('details', 'vt-setup vt-pen-options');
      options.open = s.penOptions;
      options.addEventListener('toggle', () => { if (options.isConnected) s.penOptions = options.open; });
      options.append(el('summary', '', t('颜色和线宽', 'Color and stroke width')),
        select('ink-color', t('颜色', 'Color'), localizedOptions(t, inkColors), s.color, value => { s.color = value; s.penOptions = true; update(); }),
        select('ink-size', t('线宽', 'Stroke width'), localizedOptions(t, strokeSizes), s.size, value => { s.size = value; s.penOptions = true; update(); }));
      body.append(group('vt-mark-palette', tools, controls(control('sample-mark', t('插入示例标注', 'Add sample mark'),
        () => stamp({ type: s.tool, points: samplePoints[s.tool], color: s.color, size: s.size })), undo),
      el('p', 'vt-hint', t('在图上拖动绘制，也可插入示例。', 'Drag on the image to draw, or add a sample mark.')), options));
    }
    if (pinned) {
      body.append(slider('zoom', t('缩放', 'Zoom'), 25, 400, s.zoom, value => { s.zoom = value; positionSticker(); }),
        slider('opacity', t('透明度', 'Opacity'), 25, 100, s.opacity, value => { s.opacity = value; positionSticker(); }));
    }
    if (s.ocr) {
      const text = el('p', 'vt-excerpt', signText.en.join('\n'));
      text.lang = 'en';
      body.append(group('vt-readout', el('b', '', t('识别出的原文', 'Recognized text')), text));
    }
    const messages = {
      capture: t('已选中示例窗口。', 'Sample window selected.'),
      ocr: t('已识别出两行文字。', 'Two lines of text recognized.'),
      translated: target === 'en' ? t('选区原文已是英语。', 'The original text is already in English.')
        : t('译文已显示在原图位置。', 'The translation is in place on the image.'),
      original: t('正在显示原图。', 'Showing the original image.'),
      mark: t('已添加标注。', 'Mark added.'), undone: t('已撤销上一笔。', 'Last mark removed.'),
      pinned: t('已钉住。可调整贴图大小和透明度。', 'Image pinned. Adjust its zoom or opacity.'),
    };
    return messages[s.notice];
  });
}

// Same 460 × 1440 projection and hit regions as RemoteFaceLayout in the Mac app.
function ringSector(rotation) {
  const d = 'M-104.51 -104.51 A147.8 147.8 0 0 1 104.51 -104.51 L56.29 -56.29 A79.6 79.6 0 0 0 -56.29 -56.29 Z';
  return vector('path', { d, transform: 'translate(230 338.92) rotate(' + rotation + ')' });
}
const remoteKeys = [
  ['power', '电源键', 'Power', () => vector('circle', {cx:138.3, cy:118.8, r:41})],
  ['voice', '语音键', 'Voice', () => vector('circle', {cx:321.7, cy:118.8, r:41})],
  ['up', '上键', 'Up', () => ringSector(0)], ['left', '左键', 'Left', () => ringSector(-90)],
  ['ok', '确定键', 'OK', () => vector('circle', {cx:230, cy:338.92, r:76.4})],
  ['right', '右键', 'Right', () => ringSector(90)], ['down', '下键', 'Down', () => ringSector(180)],
  ['back', '返回键', 'Back', () => vector('circle', {cx:154.3, cy:556.8, r:57.7})],
  ['volume_up', '音量 +', 'Volume up', () => vector('path', {d:'M249.8 623.6v-66.8a55.85 55.85 0 0 1 111.7 0v66.8z'})],
  ['home', '主页键', 'Home', () => vector('circle', {cx:154.3, cy:690.4, r:57.7})],
  ['volume_down', '音量 −', 'Volume down', () => vector('path', {d:'M249.8 623.6h111.7v66.8a55.85 55.85 0 0 1 -111.7 0z'})],
  ['menu', '菜单键', 'Menu', () => vector('circle', {cx:154.3, cy:824, r:57.7})],
  ['tv', 'TV 键', 'TV', () => vector('circle', {cx:305.7, cy:824, r:57.7})],
];
const gestures = [['single', '单击', 'Single press'], ['double', '双击', 'Double press'], ['long', '长按', 'Long press']];
const actions = [
  ['none', '无动作', 'No action'], ['shortcut', '自定义快捷键', 'Shortcut'],
  ['app', '打开应用…', 'Open an app…'], ['volumeUp', '增大音量', 'Volume up'],
  ['volumeDown', '减小音量', 'Volume down'], ['mute', '静音', 'Mute'],
  ['playPause', '播放 / 暂停', 'Play / pause'], ['previousTrack', '上一首', 'Previous track'], ['nextTrack', '下一首', 'Next track'],
];
// Match the four sections of the RC003 action editor. Only sample bindings are saved here.
const remoteGroups = [
  ['tools', '工具', 'Tools'], ['system', '系统', 'System'], ['media', '媒体', 'Media'], ['general', '通用', 'General'],
];
const inputTargets = {
  input: [['pinyin', '简体拼音', 'Pinyin – Simplified'], ['abc', 'ABC', 'ABC']],
  mic: [['builtin', '内置麦克风', 'Built-in mic'], ['usb', 'USB 麦克风', 'USB mic']],
  output: [['builtin', '内置扬声器', 'Built-in speakers'], ['headphones', '蓝牙耳机', 'Bluetooth headphones']],
};
const remoteMenus = {
  tools: [['host.screenshot','截图','Screenshot'],['host.translate','截图翻译','Screenshot translation'],['group.typeless','Typeless','Typeless'],['host.cleanup','清理系统垃圾','System cleanup'],['host.cover','收藏音乐封面','Save music cover'],['group.drive','网盘','Drive']],
  typeless: [['typeless.dictate','语音输入 · F13','Voice input · F13'],['typeless.translate','翻译 · F14','Translate · F14'],['typeless.ask','问任何问题 · F15','Ask anything · F15']],
  system: [['group.fan','风扇','Fan'],['group.input','输入法','Input source'],['group.mic','麦克风','Microphone'],['group.output','播放设备','Playback devices'],['host.awake','切换防锁屏','Toggle Keep Awake'],['group.power','电源','Power']],
  drive: [['host.driveOpen','打开网盘','Open drive'],['host.driveClose','关闭网盘','Close drive']],
  fan: [['host.fanAuto','自动','Automatic'],['host.fanBalanced','均衡','Balanced'],['host.fanEnhanced','增强','Enhanced']],
  power: [['host.shutdown','关机','Shut down'],['host.restart','重启','Restart'],['host.cancelPower','取消电源操作','Cancel power action']],
  media: actions.filter(([key]) => !['none','shortcut','app'].includes(key)),
  general: [['record','自定义快捷键','Record shortcut'],['group.apps','打开应用','Open an app'],['none','无动作','No action']],
  apps: [['app.music','音乐','Music'],['app.notes','备忘录','Notes']],
};
for (const [channel, targets] of Object.entries(inputTargets)) {
  remoteMenus[channel] = [
    ['host.' + channel + '-auto','自动选择','Select automatically'],['host.' + channel + '-lock','锁定当前','Lock current'],
    ['host.' + channel + '-off','关闭管理','Turn management off'],
    ...targets.map(([id, zh, en]) => ['host.' + channel + '-' + id, zh, en])
  ];
}
const remoteActionNames = new Map(Object.values(remoteMenus).flat().map(([id, zh, en]) => [id, [zh, en]]));
function repeatable(value) { return value !== 'none' && !value.startsWith('host.'); }
const shortcuts = [
  ['dictation', '左 Control + 左 Option + V', 'Left Control + Left Option + V'],
  ['f18', 'F18', 'F18'], ['commandK', '左 Command + K', 'Left Command + K'],
];
const appChoices = [['music', '音乐', 'Music'], ['notes', '备忘录', 'Notes']];
const holdModes = [
  ['once', '执行一次', 'Run once'], ['repeatSingle', '连发单击动作', 'Repeat single press'],
  ['repeatLong', '连发长按动作', 'Repeat long press'],
];

function nameOf(table, id, t) {
  const [, zh, en] = table.find(([key]) => key === id);
  return t(zh, en);
}

function remoteFace(t, selected, choose, zoom, enlarged) {
  const face = vector('svg', {viewBox: '0 0 460 1440', class: 'vt-remote', role: 'group',
    'aria-label': t('RC003 实体键', 'RC003 buttons')});
  const photo = vector('image', {href: new URL('../assets/rc003.png', import.meta.url).href, width: 460, height: 1440, role: 'button', tabindex: 0,
    'aria-label': enlarged ? t('缩小遥控器','Zoom out on remote') : t('放大遥控器','Zoom in on remote'), 'aria-pressed': String(enlarged), 'data-action':'zoom-remote'});
  photo.addEventListener('click', zoom);
  photo.addEventListener('keydown', event => {
    if (event.key === 'Enter' || event.key === ' ') { event.preventDefault(); zoom(); }
  });
  face.append(photo);
  for (const [id, zh, en, region] of remoteKeys) {
    const key = region();
    key.classList.add('vt-hardware-key');
    key.dataset.key = id;
    key.dataset.action = 'key-' + id;
    key.setAttribute('tabindex', '0');
    key.setAttribute('role', 'button');
    key.setAttribute('aria-label', t(zh, en));
    key.setAttribute('aria-pressed', String(selected === id));
    const title = vector('title', {});
    title.textContent = t(zh, en);
    key.append(title);
    key.addEventListener('click', () => choose(id));
    key.addEventListener('keydown', event => {
      if (event.key === ' ' || event.key === 'Enter') {
        event.preventDefault();
        if (!event.repeat) choose(id);
      }
    });
    face.append(key);
  }
  return face;
}

function resolveBinding(s, gesture, buttonKey = s.key) {
  const key = buttonKey + '/' + gesture;
  const fallback = gesture === 'hold' ? 'once' : buttonKey === 'ok' && gesture === 'single' ? 'shortcut.dictation' : 'none';
  return s.bindings[s.profile + '/' + key] ?? s.bindings['default/' + key] ?? fallback;
}

function actionName(value, t) {
  const [kind, target] = value.split('.');
  if (kind === 'shortcut' && target.startsWith('keys:')) return chordName(target, t);
  if (kind === 'shortcut') return nameOf(shortcuts, target, t);
  if (kind === 'app') return t('打开', 'Open ') + nameOf(appChoices, target, t);
  const title = t(...remoteActionNames.get(value));
  const group = ['fan', 'input', 'mic', 'output', 'typeless'].find(key => remoteMenus[key].some(([id]) => id === value));
  return group ? t(...remoteActionNames.get('group.' + group)) + ' · ' + title : title;
}

const chordModifiers = [['Control', 'Control'], ['Alt', 'Option'], ['Shift', 'Shift'], ['Meta', 'Command']];
function chordName(chord, t) {
  const names = { Space: t('空格', 'Space'), Enter: t('回车', 'Return'), Backspace: t('退格', 'Backspace'),
    ArrowLeft: '←', ArrowUp: '↑', ArrowRight: '→', ArrowDown: '↓', Comma: ',', Period: '.', Slash: '/',
    Backslash: t('反斜杠', 'Backslash'), Minus: '−', Equal: '=', BracketLeft: '[', BracketRight: ']',
    Backquote: t('反引号', 'Backtick'), Quote: t('引号', 'Quote'), Semicolon: t('分号', 'Semicolon') };
  return chord.slice(5).split('+').map(code => {
    const mod = chordModifiers.find(([prefix]) => code === prefix + 'Left' || code === prefix + 'Right');
    if (mod) return (code.endsWith('Left') ? t('左 ', 'Left ') : t('右 ', 'Right ')) + mod[1];
    return names[code] ?? code.replace(/^(Key|Digit)/, '');
  }).join(' + ');
}

// Listen only inside the explicitly focused one-shot recorder. Tab remains usable for navigation.
function shortcutRecorder(t, finish, cancel) {
  const input = el('input', 'vt-recorder');
  input.type = 'text'; input.readOnly = true; input.dataset.action = 'recorder';
  input.placeholder = t('请按下快捷键', 'Press a shortcut');
  input.setAttribute('aria-label', t('录入一次快捷键，按 Esc 取消', 'Record one shortcut. Press Escape to cancel.'));
  const held = new Set();
  let chord = [];
  input.addEventListener('blur', () => { held.clear(); chord = []; });
  input.addEventListener('keydown', event => {
    if (event.key === 'Tab') return;
    event.preventDefault(); event.stopPropagation();
    if (event.key === 'Escape') { cancel(); return; }
    if (event.repeat || !/^[A-Za-z0-9]+$/.test(event.code)) return;
    if (chordModifiers.some(([key]) => event.code === key + 'Left' || event.code === key + 'Right')) {
      held.add(event.code); chord = [...held]; return;
    }
    const modifiers = chordModifiers.flatMap(([key]) => {
      if (!event.getModifierState(key)) return [];
      const sides = [...held].filter(code => code.startsWith(key));
      return sides.length ? sides : [key + 'Left'];
    });
    finish('keys:' + [...modifiers, event.code].join('+'));
  });
  input.addEventListener('keyup', event => {
    if (held.delete(event.code) && !held.size && chord.length) finish('keys:' + chord.join('+'));
  });
  return group('vt-recorder-row', input, control('cancel-recording', t('取消录入', 'Cancel recording'), cancel));
}

function testRemote(s) {
  const hold = resolveBinding(s, 'hold');
  const repeats = s.gesture === 'long' && hold !== 'once';
  const gesture = repeats && hold === 'repeatSingle' ? 'single' : s.gesture;
  const action = resolveBinding(s, gesture);
  const count = repeats && repeatable(action) ? 3 : 1;
  switch (action) {
    case 'volumeUp': s.volume = clamp(s.volume + count * 5, 0, 100); break;
    case 'volumeDown': s.volume = clamp(s.volume - count * 5, 0, 100); break;
    case 'mute': s.muted = !s.muted; break;
    case 'playPause': s.playing = !s.playing; break;
    case 'previousTrack': s.track = (s.track - count + tracks.length) % tracks.length; break;
    case 'nextTrack': s.track = (s.track + count) % tracks.length; break;
  }
  s.result = { key: s.key, gesture: s.gesture, action, count };
}

function voiceEditor(s, t, say, cleanup) {
  const bars = el('div', 'vt-audio-bars');
  bars.setAttribute('aria-hidden', 'true');
  for (const height of [4, 8, 15, 9, 23, 31, 14, 19, 28, 13, 7, 11]) {
    const bar = el('i');
    bar.style.height = height + 'px';
    bars.append(bar);
  }
  const demo = group('vt-voicebox', bars, el('b', '', 'MiRemoteV 2ch'));
  const endMessage = t('示例收音已结束。', 'Sample voice input ended.');
  function stop() { demo.dataset.active = 'false'; s.voiceTested = true; say(endMessage); }
  function start() { demo.dataset.active = 'true'; say(t('语音样例正在输入 MiRemoteV 2ch。', 'Sample voice input is flowing to MiRemoteV 2ch.')); }
  const talk = control('talk', t('按住说话（模拟）', 'Hold to talk (demo)'), stop, 'demo-button primary vt-talk');
  talk.addEventListener('pointerdown', event => {
    if (event.button !== 0) return;
    talk.setPointerCapture(event.pointerId); start();
  });
  talk.addEventListener('lostpointercapture', stop);
  talk.addEventListener('keydown', event => {
    if (event.key === ' ' || event.key === 'Enter') {
      event.preventDefault();
      if (!event.repeat) start();
    }
  });
  talk.addEventListener('keyup', event => {
    if (event.key === ' ' || event.key === 'Enter') { event.preventDefault(); stop(); }
  });
  function interrupt() { if (demo.dataset.active === 'true') stop(); }
  talk.addEventListener('blur', interrupt);
  window.addEventListener('blur', interrupt);
  cleanup(() => window.removeEventListener('blur', interrupt));
  return group('vt-editor', el('strong', '', t('语音键', 'Voice button')), demo, talk);
}

function remote(ctx) {
  const compact = Boolean(ctx.compact);
  scene(ctx, 'remote', {
    key: 'ok', gesture: 'single', profile: 'default', profiles: ['music'], bindings: {}, edit: false, category: 'tools', submenu: '',
    recording: false, enlarged: false, volume: 50, muted: false, track: 0, playing: false, result: null, voiceTested: false,
  }, ({ body, state: s, t, update, say, cleanup }) => {
    const cellID = (key, gesture) => 'binding-' + key + '-' + gesture;
    function selectCell(key, gesture, toggle = true) {
      s.edit = !(toggle && s.edit && s.key === key && s.gesture === gesture);
      Object.assign(s, { key, gesture, recording: false, submenu: '', result: null, voiceTested: false });
      update(cellID(key, gesture));
    }
    const profileNames = { music: ['音乐','Music'], notes: ['备忘录','Notes'] };
    const profileOptions = [['default',t('默认方案','Default preset')], ...s.profiles.map(id => [id,t(...profileNames[id])])];
    for (const [id, name] of Object.entries(profileNames)) {
      if (!s.profiles.includes(id)) profileOptions.push(['add-' + id, t('添加方案 · ','Add preset · ') + t(...name)]);
    }
    if (s.profile !== 'default') profileOptions.push(['remove', t('移除当前方案','Remove current preset')]);
    const preset = select('profile', t('预设','Presets'), profileOptions, s.profile, value => {
      if (value === 'remove') {
        s.profiles = s.profiles.filter(id => id !== s.profile);
        for (const key of Object.keys(s.bindings)) if (key.startsWith(s.profile + '/')) delete s.bindings[key];
        s.profile = 'default';
      } else {
        const id = value.replace(/^add-/, '');
        if (value.startsWith('add-')) s.profiles.push(id);
        s.profile = id;
      }
      Object.assign(s, { edit: false, recording: false, result: null, submenu: '' });
      ctx.openPresets?.();
      update('profile');
      ctx.presetSlot?.querySelector('select').focus({ preventScroll: true });
    });
    const top = group('vt-remote-head');
    if (ctx.presetSlot) {
      const menu = preset.querySelector('select');
      menu.className = 'panel-mode';
      menu.setAttribute('aria-label', t('遥控器预设', 'Remote presets'));
      menu.addEventListener('pointerdown', ctx.openPresets);
      ctx.presetSlot.replaceChildren(menu);
    } else {
      top.append(preset);
    }
    if (compact) top.append(select('physical-key', t('实体键','Button'), localizedOptions(t, remoteKeys), s.key, key => selectCell(key, 'single', false)));
    const face = remoteFace(t, s.key, key => selectCell(key, 'single', false), () => { s.enlarged = !s.enlarged; update('zoom-remote'); }, s.enlarged);
    const layout = group('vt-remote-board', face, top);
    layout.dataset.enlarged = String(s.enlarged);
    layout.dataset.compact = String(compact);
    body.append(layout);
    const table = el('table', 'vt-matrix');
    table.setAttribute('aria-label', t('RC003 键位方案','RC003 button mappings'));
    const head = table.createTHead().insertRow();
    for (const label of [t('实体键','Button'), ...gestures.map(([,zh,en])=>t(zh,en))]) {
      const th = el('th','',label); th.scope = 'col'; head.append(th);
    }
    const rows = table.createTBody();
    function write(gesture, value) {
      const name = [s.profile, s.key, gesture].join('/');
      if (value === 'inherit') delete s.bindings[name]; else s.bindings[name] = value;
      s.edit = false; s.recording = false; s.result = null;
      update(cellID(s.key, s.gesture));
    }
    function editor() {
      const box = el('div', 'vt-inline-editor');
      const close = () => { s.edit = false; s.recording = false; update(cellID(s.key, s.gesture)); };
      const title = nameOf(remoteKeys, s.key, t) + ' · ' + nameOf(gestures, s.gesture, t);
      box.append(group('vt-edit-title', el('strong','',title), control('cancel-edit', t('取消','Cancel'), close, 'vt-text-button')));
      if (s.key === 'voice') { box.append(voiceEditor(s, t, say, cleanup)); return box; }
      if (s.gesture === 'long') {
        const options = localizedOptions(t, holdModes).map(([key, name]) => [key, name,
          key !== 'once' && !repeatable(resolveBinding(s, key === 'repeatSingle' ? 'single' : 'long'))]);
        const own = s.bindings[[s.profile, s.key, 'hold'].join('/')];
        if (s.profile !== 'default') options.unshift(['inherit',t('沿用默认','Use default')]);
        box.append(select('hold', t('连发','Repeat'), options, own ?? (s.profile === 'default' ? 'once' : 'inherit'), value => write('hold',value)));
      }
      if (s.recording) {
        box.append(shortcutRecorder(t, chord => write(s.gesture, 'shortcut.' + chord), () => { s.recording = false; update('choose-record'); }));
        return box;
      }
      const nav = group('vt-action-groups');
      for (const [id,zh,en] of remoteGroups) {
        const button = control('category-' + id,t(zh,en), () => { s.category = id; s.submenu = ''; update('category-' + id); },'vt-text-button');
        button.setAttribute('aria-pressed',String(id === s.category));
        nav.append(button);
      }
      box.append(nav);
      if (s.submenu) box.append(control('back-actions','‹ ' + nameOf(remoteGroups,s.category,t), () => { const from = s.submenu; s.submenu = ''; update('choose-group.' + from); },'vt-text-button'));
      const list = group('vt-action-list');
      const options = [...remoteMenus[s.submenu || s.category]];
      if (s.profile !== 'default' && s.category === 'general' && !s.submenu) options.unshift(['inherit','沿用默认动作','Use default action']);
      for (const [id, zh, en] of options) {
        const sub = id.startsWith('group.');
        const btn = control('choose-' + id, t(zh,en) + (sub ? ' ›' : ''), () => {
          if (sub) { s.submenu = id.slice(6); update('back-actions'); }
          else if (id === 'record') { s.recording = true; update('recorder'); }
          else write(s.gesture, id);
        },'vt-option');
        if (!sub && resolveBinding(s,s.gesture) === id) btn.setAttribute('aria-pressed','true');
        list.append(btn);
      }
      box.append(list);
      return box;
    }
    for (const [key,zh,en] of remoteKeys.filter(([id]) => !compact || s.key === id)) {
      const row = rows.insertRow();
      const keyName = t(zh,en);
      const th = el('th','',keyName); th.scope = 'row'; row.append(th);
      const voice = key === 'voice';
      for (const [gesture, c, e] of voice ? gestures.slice(0,1) : gestures) {
        const hold = gesture === 'long' ? resolveBinding(s,'hold',key) : 'once';
        const value = resolveBinding(s,hold === 'repeatSingle' ? 'single' : gesture,key);
        const name = voice ? t('按住说话','Hold to talk') : value === 'none' ? '—' : actionName(value,t);
        const cell = row.insertCell();
        if (voice) cell.colSpan = 3;
        const btn = control(cellID(key,gesture), name + (hold !== 'once' && repeatable(value) ? t(' · 连发',' · Repeat') : ''),
          () => selectCell(key,gesture), 'vt-matrix-cell');
        btn.setAttribute('aria-label',[keyName,voice ? '' : t(c,e),value === 'none' && !voice ? t('无动作','No action') : name].filter(Boolean).join(' · '));
        btn.setAttribute('aria-expanded',String(s.edit && key === s.key && gesture === s.gesture));
        cell.append(btn);
      }
      if (s.edit && s.key === key) { const cell = rows.insertRow().insertCell(); cell.colSpan = 4; cell.append(editor()); }
    }
    layout.append(table);
    if (s.key !== 'voice') layout.append(control('test', t('试按','Test') + ' · ' + nameOf(remoteKeys,s.key,t) + ' · ' + nameOf(gestures,s.gesture,t),
      () => { testRemote(s); update('test'); },'demo-button secondary vt-test'));
    const result = s.result;
    if (!result) return '';
    const media = ['volumeUp', 'volumeDown', 'mute', 'playPause', 'previousTrack', 'nextTrack'].includes(result.action);
    if (media) {
      body.append(group('vt-player-result', el('strong', '', t(...tracks[s.track].title)),
        el('span', '', s.playing ? t('播放中', 'Playing') : t('已暂停', 'Paused')),
        el('span', '', s.muted ? t('已静音', 'Muted') : t('音量 ', 'Volume ') + s.volume + '%')));
    }
    return [nameOf(remoteKeys, result.key, t), nameOf(gestures, result.gesture, t)].join(' · ') + ' → '
      + actionName(result.action, t) + (result.count > 1 ? ' × ' + result.count : '');
  });
}

const windows = [
  ['map', '路线图', 'Trail map'], ['notes', '观潮笔记', 'Tide notes'],
];

function notePaper(t) {
  return group('vt-notepaper', el('b', '', t('观潮记录', 'Tide log')), el('span', '', t('北湾 · 低潮', 'North Cove · Low tide')),
    el('i', 'vt-rule'), el('i', 'vt-rule'));
}

function missionControl(ctx) {
  scene(ctx, 'missionControlClose', { closed: [], prompt: false, notice: '' }, ({ body, state: s, t, update }) => {
    const desktop = el('div', 'demo-visual vt-mission');
    const strip = el('div', 'vt-spaces', t('桌面 1', 'Desktop 1'));
    const overview = el('div', 'vt-thumbs');
    desktop.append(strip, overview);
    body.append(desktop);
    function close(id, reason) {
      s.closed.push(id); s.prompt = false; s.notice = reason;
      const remaining = windows.find(([key]) => !s.closed.includes(key));
      update(remaining ? 'close-' + remaining[0] : 'restore');
    }
    for (const [id, zh, en] of windows) {
      if (s.closed.includes(id)) continue;
      const title = t(zh, en);
      const thumb = el('div', 'vt-thumb');
      thumb.dataset.window = id;
      const content = id === 'notes' ? notePaper(t) : el('div', 'vt-map', t('北湾', 'North Cove'));
      const card = group('vt-mini-window', titlebar(title), content);
      const remove = control('close-' + id, '×', () => {
        if (id === 'notes') { s.prompt = true; s.notice = ''; update('cancel'); }
        else close(id, 'closedMap');
      }, 'vt-window-close');
      remove.setAttribute('aria-label', t('关闭', 'Close ') + title);
      remove.title = remove.getAttribute('aria-label');
      remove.disabled = s.prompt;
      thumb.append(card, remove, el('span', 'vt-appname', id === 'map' ? t('预览', 'Preview') : t('文本编辑', 'TextEdit')));
      overview.append(thumb);
    }
    if (s.closed.length === windows.length) overview.append(el('span', 'vt-empty-windows', t('此桌面没有打开的窗口', 'No open windows on this desktop')));
    if (s.prompt) {
      const prompt = el('div', 'vt-save-sheet');
      prompt.setAttribute('role', 'group');
      const question = t('存储对“观潮笔记”的更改？', 'Save changes to “Tide notes”?');
      prompt.setAttribute('aria-label', question);
      const cancel = () => { s.prompt = false; s.notice = 'cancel'; update('close-notes'); };
      prompt.append(el('strong', '', question), controls(
        control('save', t('存储并关闭', 'Save and close'), () => close('notes', 'saved'), 'demo-button primary'),
        control('discard', t('不存储', 'Don’t save'), () => close('notes', 'discarded')),
        control('cancel', t('取消', 'Cancel'), cancel)));
      prompt.addEventListener('keydown', event => {
        if (event.key === 'Escape') { event.preventDefault(); event.stopPropagation(); cancel(); }
      });
      body.append(prompt);
    }
    const restore = control('restore', t('恢复示例窗口', 'Restore sample windows'), () => {
      s.closed = []; s.prompt = false; s.notice = 'restored'; update('close-map');
    });
    restore.disabled = s.prompt;
    if (s.closed.length) body.append(controls(restore));
    const hint = matchMedia('(hover: hover) and (pointer: fine)').matches
      ? t('移到窗口上或按 Tab 聚焦，点左上角 × 关闭。', 'Hover over a window or tab to its × to close it.')
      : t('点窗口左上角的 × 关闭它。', 'Tap the × at the top left of a window to close it.');
    return ({
      closedMap: t('已关闭路线图窗口。', 'Trail map closed.'),
      saved: t('观潮笔记已存储并关闭。', 'Tide notes saved and closed.'),
      discarded: t('已关闭观潮笔记并放弃示例更改。', 'Tide notes closed. Sample changes discarded.'),
      cancel: t('观潮笔记仍然打开。', 'Tide notes is still open.'),
      restored: t('两个示例窗口已恢复。', 'Both sample windows restored.'),
    })[s.notice] || (s.prompt ? '' : hint);
  });
}

const modifiers = [
  ['option', '⌥ Option', ['Alt']], ['command', '⌘ Command', ['Meta']], ['shift', '⇧ Shift', ['Shift']],
  ['control', '⌃ Control', ['Control']], ['function', 'fn', ['Fn']],
  ['commandOption', '⌥⌘ Option + Command', ['Alt', 'Meta']], ['controlOption', '⌃⌥ Control + Option', ['Control', 'Alt']],
];
const arrows = { ArrowLeft: [-1, 0], ArrowRight: [1, 0], ArrowUp: [0, -1], ArrowDown: [0, 1] };
const dragOrigin = { x: 0.22, y: 0.38 };

function windowDrag(ctx) {
  scene(ctx, 'windowDrag', { ...dragOrigin, modifier: 'option', latched: false, notice: '' }, ({ body, state: s, t, update, say, cleanup }) => {
    const selected = modifiers.find(([id]) => id === s.modifier);
    const win = group('vt-drag-window', titlebar(t('观潮笔记', 'Tide notes')), notePaper(t));
    win.dataset.action = 'drag-window';
    win.tabIndex = 0;
    win.setAttribute('role', 'group');
    win.setAttribute('aria-label', t('观潮笔记。可拖动，或用方向键移动。', 'Tide notes. Drag or use the arrow keys to move this window.'));
    const desktop = group('demo-visual vt-dragdesk', win);
    const location = el('span', 'vt-location');
    location.setAttribute('aria-hidden', 'true');
    desktop.append(location);
    function drawPosition() {
      const x = (100 * s.x).toFixed(2) + '%';
      const y = (100 * s.y).toFixed(2) + '%';
      win.style.left = x; win.style.top = y;
      win.style.transform = 'translate(-' + x + ', -' + y + ')';
      location.textContent = Math.round(s.x * 100) + '% / ' + Math.round(s.y * 100) + '%';
    }
    function positionMessage() {
      return t('水平位置 ', 'Horizontal position ') + Math.round(s.x * 100) + t('%，垂直位置 ', '%, vertical position ') + Math.round(s.y * 100) + t('%。', '%.');
    }
    function matches(event) {
      return ['Alt', 'Meta', 'Shift', 'Control', 'Fn'].every(key => Boolean(event.getModifierState(key)) === selected[2].includes(key));
    }
    const needsKey = t('按住 ', 'Hold ') + selected[1] + t(' 拖动，或勾选下方的代按选项。', ' while dragging, or use the on-screen modifier below.');
    let drag;
    function move(origin, dx, dy) {
      const travelX = desktop.clientWidth - win.offsetWidth;
      const travelY = desktop.clientHeight - win.offsetHeight;
      s.x = clamp(origin.x + dx / Math.max(1, travelX), 0, 1);
      s.y = clamp(origin.y + dy / Math.max(1, travelY), 0, 1);
      drawPosition();
    }
    function stop(cancel = false) {
      if (!drag) return;
      const { id, x, y } = drag;
      drag = null;
      if (cancel) { s.x = x; s.y = y; drawPosition(); }
      win.classList.remove('vt-grabbed');
      if (win.hasPointerCapture(id)) win.releasePointerCapture(id);
      s.notice = 'position'; say(positionMessage());
    }
    win.addEventListener('pointerdown', event => {
      if (drag || !event.isPrimary || event.button !== 0) return;
      const assisted = s.latched || event.pointerType === 'touch' || event.pointerType === 'pen';
      if (!assisted && !matches(event)) { s.notice = 'key'; say(needsKey); return; }
      event.preventDefault();
      win.focus({ preventScroll: true });
      drag = { id: event.pointerId, assisted, x: s.x, y: s.y, startX: event.clientX, startY: event.clientY };
      win.setPointerCapture(drag.id); win.classList.add('vt-grabbed');
    });
    function follow(event) {
      if (drag?.id !== event.pointerId) return;
      if (!drag.assisted && !matches(event)) { stop(); return; }
      move(drag, event.clientX - drag.startX, event.clientY - drag.startY);
    }
    win.addEventListener('pointermove', follow);
    win.addEventListener('pointerup', event => { if (drag?.id === event.pointerId) { follow(event); stop(); } });
    win.addEventListener('pointercancel', () => stop(true));
    win.addEventListener('lostpointercapture', () => stop());
    function onKeyUp(event) { if (drag && !drag.assisted && !matches(event)) stop(); }
    const blur = () => stop();
    window.addEventListener('keyup', onKeyUp);
    window.addEventListener('blur', blur);
    cleanup(() => {
      window.removeEventListener('keyup', onKeyUp);
      window.removeEventListener('blur', blur);
      stop();
    });
    win.addEventListener('keydown', event => {
      if (event.key === 'Escape' && drag) { event.preventDefault(); event.stopPropagation(); stop(true); return; }
      const direction = arrows[event.key];
      if (!direction || drag) return;
      event.preventDefault(); event.stopPropagation();
      move(s, direction[0] * 12, direction[1] * 12);
      s.notice = 'position'; say(positionMessage());
    });
    drawPosition();
    const latch = el('input', 'vt-check');
    latch.type = 'checkbox'; latch.checked = s.latched; latch.dataset.action = 'hold-modifier';
    latch.addEventListener('change', () => { s.latched = latch.checked; s.notice = ''; update(); });
    const hint = t('鼠标按住修饰键拖动窗口内部。触屏直接拖动，键盘聚焦窗口后用方向键。',
      'Hold the modifier and drag inside the window. On touch, drag directly. With a keyboard, focus the window and use the arrow keys.');
    body.append(desktop, el('p', 'vt-hint', hint),
      select('modifier', t('修饰键', 'Modifier'), modifiers.map(([key, title]) => [key, title]), s.modifier, value => {
        s.modifier = value; s.notice = ''; update();
      }), field(t('演示中代按 ', 'Hold ') + selected[1] + t('', ' for me'), latch),
      controls(control('reset-position', t('位置复位', 'Reset position'), () => { Object.assign(s, dragOrigin); s.notice = 'position'; update('drag-window'); })));
    return s.notice === 'position' ? positionMessage() : s.notice === 'key' ? needsKey : '';
  });
}

const records = {
  inlet: { title: ['潮间带', 'Intertidal'], artist: ['苇岸', 'Reedbank'] },
  lamp: { title: ['夜航灯', 'Harbor Lights'], artist: ['远岬', 'Far Cape'] },
};
const tracks = [
  { id: 'tide', title: ['退潮时', 'At Low Tide'], album: 'inlet' },
  { id: 'jetty', title: ['木栈桥', 'The Jetty'], album: 'inlet' },
  { id: 'crossing', title: ['渡口微光', 'Ferry Glow'], album: 'lamp' },
];

function sleeve(album, t, small = false) {
  const record = records[album];
  const art = el('div', 'vt-sleeve' + (small ? ' vt-sleeve-small' : ''));
  art.dataset.album = album;
  art.setAttribute('aria-hidden', 'true');
  art.append(el('i', 'vt-record-grooves'));
  if (!small) art.append(el('span', 'vt-sleeve-title', t(...record.title)));
  return art;
}

function coverArchive(ctx) {
  scene(ctx, 'coverArchive', { song: 'tide', library: [], notice: '' }, ({ body, state: s, t, update }) => {
    const song = tracks.find(item => item.id === s.song);
    const record = records[song.album];
    const playing = group('demo-visual vt-record', sleeve(song.album, t), group('vt-trackinfo',
      el('span', '', t('音乐 · 当前歌曲', 'Music · Current track')), el('strong', '', t(...song.title)),
      el('span', '', t(...record.artist) + ' · ' + t(...record.title))));
    body.append(playing, select('track', t('示例歌曲', 'Sample track'), tracks.map(item => [item.id, t(...item.title)]), s.song, value => {
      s.song = value; s.notice = ''; update();
    }), controls(control('archive', t('收藏当前封面', 'Save current artwork'), () => {
      const duplicate = s.library.some(id => tracks.find(item => item.id === id).album === song.album);
      if (!duplicate) s.library.push(s.song);
      s.notice = duplicate ? 'duplicate' : 'saved'; update();
    }, 'demo-button primary')));
    const library = el('div', 'demo-list vt-library');
    library.append(group('vt-library-head', el('b', '', t('Eagle · 音乐封面', 'Eagle · Music Covers')), el('span', 'vt-count', String(s.library.length))));
    for (const id of s.library) {
      const archived = tracks.find(item => item.id === id);
      const album = records[archived.album];
      library.append(group('demo-row vt-library-item', sleeve(archived.album, t, true),
        group('vt-library-copy', el('b', '', t(...archived.title)), el('span', '', t(...album.artist) + ' · ' + t(...album.title)))));
    }
    if (!s.library.length) library.append(el('p', 'vt-hint', t('还没有收藏封面。', 'No artwork saved yet.')));
    body.append(library);
    if (s.library.length) body.append(controls(control('reset-library', t('清空示例收藏', 'Clear sample library'), () => {
      s.library = []; s.notice = 'cleared'; update('archive');
    })));
    return ({
      saved: t('已收藏封面和歌曲信息。', 'Artwork and track details saved.'),
      duplicate: t('封面已存在，已跳过重复收藏。', 'This artwork is already in the folder. Duplicate skipped.'),
      cleared: t('示例收藏已清空。', 'Sample library cleared.'),
    })[s.notice];
  });
}

function sampleSetup(s, t, id, name, checked, changed) {
  const details = el('details', 'vt-setup');
  details.open = Boolean(s.setupOpen);
  details.addEventListener('toggle', () => { if (details.isConnected) s.setupOpen = details.open; });
  const summary = el('summary', '', t('示例环境', 'Sample setup'));
  const input = el('input', 'vt-check');
  input.type = 'checkbox'; input.checked = checked; input.dataset.action = id;
  input.addEventListener('change', () => { s.setupOpen = true; changed(input.checked); });
  details.append(summary, field(name, input));
  return details;
}

const volumes = [['field', '田野资料', 'Field notes'], ['sound', '声音收藏', 'Sound library']];

function fileRow(title, detail, kind = 'drive') {
  const icon = el('i', 'vt-' + kind);
  icon.setAttribute('aria-hidden', 'true');
  return group('vt-file', icon, el('strong', '', title), el('span', '', detail));
}

function openList(ctx) {
  scene(ctx, 'openList', {
    connector: true, mounted: false, connected: false, view: 'drives', folder: '', queued: false, notice: '',
  }, ({ body, state: s, t, update }) => {
    const disconnect = () => Object.assign(s, { mounted: false, connected: false, queued: false, folder: '', view: 'drives' });
    function perform(action) {
      if (action === 'stop' && s.queued) { s.notice = 'busy'; update(); return; }
      if (action === 'stop') disconnect();
      else {
        s.connected = true;
        if (action === 'start') s.mounted = true;
        s.view = ({ start: 'drives', site: 'site', web: 'login' })[action];
        s.folder = '';
      }
      s.notice = action; update();
    }
    const view = el('div', 'demo-visual vt-files');
    let title = s.mounted ? t('Finder · 网盘', 'Finder · Cloud drives') : t('网盘挂载状态', 'Drive status');
    const list = el('div', 'vt-filelist');
    if (!s.connector) {
      title = s.view === 'config' ? t('Finder · Connector 文件夹', 'Finder · Connector folder') : t('本机连接器', 'Local connector');
      list.append(el('p', 'vt-hint', s.view === 'config' ? t('此目录需要 runner.py 和 mounts.py。', 'This folder needs runner.py and mounts.py.')
        : t('尚未配置按需挂载连接器。', 'The on-demand connector has not been configured.')));
    } else if (s.view === 'site') {
      title = 'OpenList';
      if (s.folder) {
        const folderName = nameOf(volumes, s.folder, t);
        list.append(control('back', t('‹ 首页', '‹ Home'), () => { s.folder = ''; s.notice = ''; update('folder-' + volumes[0][0]); }),
          fileRow(s.folder === 'field' ? t('样地笔记.pdf', 'Field journal.pdf') : t('北湾.wav', 'North Cove.wav'), folderName, 'document'));
      } else {
        for (const [id, zh, en] of volumes) {
          const item = control('folder-' + id, '', () => { s.folder = id; s.notice = ''; update('back'); }, 'vt-folder-link');
          item.append(fileRow(t(zh, en), '›', 'folder')); list.append(item);
        }
      }
    } else if (s.view === 'login' || s.view === 'jobs') {
      title = t('rclone 管理', 'rclone manager');
      if (s.view === 'login') {
        list.append(el('b', '', t('本机网页登录入口', 'Local web sign-in')),
          control('jobs', t('预览传输列表', 'Preview transfers'), () => { s.view = 'jobs'; s.notice = ''; update('queue'); }));
      } else {
        list.append(fileRow(t('上传队列', 'Upload queue'), s.queued ? t('北湾.wav', 'North Cove.wav') : t('空', 'Empty'), 'folder'),
          control('queue', s.queued ? t('完成示例上传', 'Finish sample upload') : t('加入示例上传', 'Queue a sample upload'),
            () => { s.queued = !s.queued; s.notice = s.queued ? 'queued' : 'finished'; update(); }));
      }
    } else {
      for (const [, zh, en] of volumes) list.append(fileRow(t(zh, en), s.mounted ? t('已挂载', 'Mounted') : t('未挂载', 'Unmounted')));
    }
    view.append(titlebar(title), list);
    body.append(view);
    if (!s.connector) {
      body.append(controls(control('settings', t('打开配置目录', 'Open configuration folder'), () => { s.view = 'config'; update(); }, 'demo-button primary')));
    } else {
      body.append(group('vt-connection', el('b', '', s.connected ? t('专用连接已开启', 'Connected') : t('专用连接已关闭', 'Disconnected')),
        el('span', '', (s.mounted ? volumes.length : 0) + ' / ' + volumes.length + t(' 个卷已挂载', ' volumes mounted'))),
      controls(control('start', t('开启网盘', 'Mount drives'), () => perform('start'), 'demo-button primary'),
        control('stop', t('关闭网盘', 'Stop drives'), () => perform('stop')),
        control('site', t('打开 OpenList', 'Open OpenList'), () => perform('site')),
        control('web', t('rclone 管理', 'Manage rclone'), () => perform('web'))));
    }
    body.append(sampleSetup(s, t, 'connector', t('已配置本机连接器', 'Local connector configured'), s.connector, checked => {
      disconnect(); s.connector = checked; s.notice = ''; update();
    }));
    return ({
      start: t('网盘已挂载，Finder 已打开。', 'Drives mounted and opened in Finder.'),
      stop: t('网盘和专用连接已关闭。', 'Drives unmounted and the dedicated connection closed.'),
      site: t('OpenList 首页已打开。', 'OpenList home is open.'),
      web: t('rclone 管理入口已打开。', 'The rclone sign-in page is open.'),
      busy: t('还有待上传文件。请到 rclone 管理完成示例上传，再关闭网盘。', 'A sample upload is pending. Finish it in the rclone manager, then stop the drives.'),
      queued: t('一个示例文件等待上传。', 'One sample file is queued.'),
      finished: t('示例上传已完成。', 'Sample upload finished.'),
    })[s.notice];
  });
}

const cleanupBuckets = [
  ['ai', 'AI 工具缓存', 'AI tool caches', 216],
  ['apps', '应用缓存', 'App caches', 148],
  ['old', '旧版本文件', 'Old versions', 64],
];
const recoverable = cleanupBuckets.reduce((sum, entry) => sum + entry[3], 0);

function moleCleanup(ctx) {
  scene(ctx, 'moleCleanup', { installed: true, cleaned: false, result: '' }, ({ body, state: s, t, update }) => {
    const available = s.cleaned ? 0 : recoverable;
    const free = 800 - available;
    const meter = el('div', 'vt-storage-bar');
    meter.setAttribute('aria-hidden', 'true');
    for (const [kind, size] of [['used', 1200], ...cleanupBuckets.map(([kind,,, size]) => [kind, s.cleaned ? 0 : size]), ['free', free]]) {
      const segment = el('i', 'vt-segment');
      segment.dataset.bucket = kind; segment.style.width = (size / 20) + '%'; meter.append(segment);
    }
    const volume = group('demo-visual vt-storage',
      group('vt-storage-head', el('strong', '', t('示例磁盘', 'Sample disk')), el('span', '', t('共 2 GB', '2 GB total'))),
      meter, group('vt-storage-values', el('span', '', t('可清理 ', 'Reclaimable ') + available + ' MB'),
        el('b', '', t('可用 ', 'Free ') + free + ' MB')));
    const buckets = el('div', 'vt-buckets');
    for (const [id, zh, en, size] of cleanupBuckets) {
      const dot = el('i', 'vt-segment vt-dot'); dot.dataset.bucket = id;
      buckets.append(group('vt-bucket', dot, el('span', '', t(zh, en)), el('b', '', (s.cleaned ? 0 : size) + ' MB')));
    }
    volume.append(buckets);
    body.append(volume, controls(control('clean', t('清理系统垃圾', 'Clean system junk'), () => {
      if (!s.installed) s.result = 'missing';
      else { s.result = s.cleaned ? 'zero' : 'done'; s.cleaned = true; }
      update();
    }, 'demo-button primary'),
    control('reset-disk', t('还原示例磁盘', 'Restore sample disk'), () => { s.cleaned = false; s.result = 'restored'; update(); })));
    body.append(sampleSetup(s, t, 'installed', t('已安装 Mole CLI', 'Mole CLI installed'), s.installed, checked => {
      s.installed = checked; s.result = ''; update();
    }));
    return ({
      done: t('已清理 ', 'Freed ') + recoverable + ' MB', zero: t('本次清理 0 KB', 'No additional space freed (0 KB).'),
      missing: t('未找到 Mole CLI。可用 brew install mole 安装。', 'Mole CLI was not found. The Mac app requires Mole (brew install mole).'),
      restored: t('示例磁盘已还原。', 'Sample disk restored.'),
    })[s.result];
  });
}

export default [
  {
    id: 'translate', title: ['截图', 'Screenshot'],
    summary: ['截取窗口或选区，标注细节、提取文字，或在原图上对照译文。', 'Capture a window or region, mark details, extract text, and compare a translation in place.'],
    guide: [
      ['在「更多 → 功能模块…」开启「截图」，回到「工具 → 截图」。', 'Enable Screenshot (截图) in More → Modules (更多 → 功能模块…), then open it under Tools (工具).'],
      ['点「开始截图」或按默认快捷键 ⌥⇧A。点选吸附的窗口，或拖出选区。', 'Choose Start capture (开始截图) or press ⌥⇧A. Click the highlighted window or drag out a region.'],
      ['用矩形、箭头或画笔标注。点「识别文字并复制」提取原文，点「翻译选区」就地翻译，再点「对照」查看原图。', 'Mark up the image with a rectangle, arrow, or pen. Use 识别文字并复制 to copy the text, or 翻译选区 to translate it in place. Choose 对照 to see the original.'],
      ['点图钉将选区留在桌面，再调缩放和透明度。翻译引擎和语种在截图行内设置，触发键位于「更多 → 快捷键…」。', 'Pin the selection to your desktop, then adjust its zoom and opacity. Set the engine and language in the Screenshot row. Change the shortcut in More → Shortcuts.'],
    ],
    requirement: ['可选，默认关闭。截图需屏幕录制权限。默认的系统离线翻译需 macOS 15 及适用语言包，也可设置自定义模型接口。', 'Optional and off by default. Capture requires Screen Recording permission. Apple’s default offline translator needs macOS 15 or later and the appropriate language packs. A custom model endpoint is also available.'],
    render: screenshot,
  },
  {
    id: 'remote', title: ['遥控器', 'Xiaomi Remote'],
    summary: ['把截图翻译、Typeless 或常用设备绑到小米 RC003 的单击、双击和长按。', 'Bind screenshot translation, Typeless or device choices to single, double and long presses on a Xiaomi RC003.'],
    guide: [
      ['在 Mac 上配对 RC003，将 VorsmateRemote.app 放在主应用旁，在「更多 → 功能模块…」启用遥控器。', 'Pair the RC003 on your Mac, place VorsmateRemote.app beside the main app, and enable Remote in More → Modules.'],
      ['在「工具 → 遥控器」点标题或「预设」。点实体键所在行的手势格，就能在原行下选择工具、系统、媒体或通用动作。', 'In Tools → Remote, choose a preset or expand the title. Click a gesture in the button matrix and pick a Tools, System, Media or General action in place.'],
      ['「截图翻译」会在框选后翻译。「工具 → Typeless」的语音输入、翻译和问任何问题分别对应 F13、F14、F15，需在 Typeless 绑定同一个键。', 'Screenshot translation translates a selected region. Under Tools → Typeless, Voice input, Translate and Ask anything send F13, F14 and F15. Assign the matching key in Typeless.'],
      ['应用预设可沿用默认动作或覆盖单个手势。长按格里可设置连发。实体语音键按住收音，松开结束。', 'App presets inherit default actions and can override a single gesture. Set repeat in the long-press cell. Hold the physical voice button to speak and release to stop.'],
    ],
    requirement: ['按键映射需配套应用和输入监控权限，发送快捷键需辅助功能权限。遥控器收音另需蓝牙访问与 MiRemoteV 2ch。网页使用示例方案。', 'Button mapping requires the companion app and Input Monitoring. Sending shortcuts requires Accessibility. Voice input also needs Bluetooth access and MiRemoteV 2ch. This page uses sample presets.'],
    render: remote,
  },
  {
    id: 'missionControlClose', title: ['调度中心关闭窗口', 'Close windows in Mission Control'],
    summary: ['在调度中心直接关闭指定窗口，未存储的文稿由原应用提示处理。', 'Close an individual window from Mission Control and let its app handle unsaved changes.'],
    guide: [
      ['在「更多 → 功能模块…」开启「调度中心关闭窗口」。如果工具行显示「授权」，点它打开辅助功能设置。', 'Enable 调度中心关闭窗口 in More → Modules (功能模块…). If the Tools row shows 授权, use it to open Accessibility settings.'],
      ['进入 macOS 调度中心，把指针移到要关闭的窗口缩略图上。', 'Enter Mission Control and move the pointer over the window you want to close.'],
      ['点缩略图左上角的 ×。如有未存储更改，在原应用的提示中选择存储、放弃或取消。', 'Click × at the top left of the thumbnail. If the document has edits, use its app’s prompt to save, discard, or cancel.'],
    ],
    requirement: ['可选，默认关闭，需要辅助功能权限。能确认目标窗口并执行关闭时才会显示 ×。', 'Optional and off by default. Requires Accessibility permission. The × appears when Volair can identify the window and its close action.'],
    render: missionControl,
  },
  {
    id: 'windowDrag', title: ['窗口拖动', 'Window dragging'],
    summary: ['按住修饰键，从可移动窗口内部拖动它，松键即可停下。', 'Hold a modifier and drag from inside a movable window. Release the key to stop.'],
    guide: [
      ['在「更多 → 功能模块…」开启「窗口拖动」，从「工具 → 窗口拖动」打开辅助功能设置并授权。', 'Enable Window dragging (窗口拖动) in More → Modules (功能模块…). Open its row under Tools (工具) to grant Accessibility access if prompted.'],
      ['在「更多 → 快捷键…」保留默认 ⌥ Option 或更改窗口拖动的触发键。', 'Keep ⌥ Option or change the window drag modifier in More → Shortcuts.'],
      ['按住该键，用鼠标左键从窗口内部拖动。松开鼠标或修饰键后窗口停在当前位置。', 'Hold that modifier, then left-drag anywhere inside a movable window. Release the mouse or the modifier to leave it in place.'],
    ],
    requirement: ['可选，默认关闭，需要辅助功能权限。可选 Option、Command、Shift、Control、fn、Option + Command 或 Control + Option。', 'Optional and off by default. Requires Accessibility permission. Choose Option, Command, Shift, Control, fn, Option + Command, or Control + Option.'],
    render: windowDrag,
  },
  {
    id: 'coverArchive', title: ['收藏封面', 'Save album artwork'],
    summary: ['将当前歌曲的原始封面和歌曲信息收藏到 Eagle，自动跳过重复封面。', 'Save original album art and track details to Eagle, with duplicate covers skipped automatically.'],
    guide: [
      ['在「更多 → 功能模块…」开启「收藏封面」。打开 Eagle 并载入目标素材库。', 'Enable Save album artwork (收藏封面) in More → Modules (功能模块…). Open Eagle and load the destination library.'],
      ['在「音乐」中播放或选中歌曲。在「工具 → 收藏封面」点「收藏」。', 'Play or select a track in Music. In Tools → Save Cover (工具 → 收藏封面), choose Save (收藏).'],
      ['在 Eagle 的「音乐封面」查看封面、歌名、歌手和专辑。同名或同歌手同专辑的封面会跳过。', 'Look in Eagle’s Music Covers (音乐封面) folder for the artwork, title, artist, and album. A matching item name or artist-and-album pair counts as a duplicate.'],
    ],
    requirement: ['可选，默认关闭。需运行 Eagle 并载入素材库，首次需允许 Volair 自动化控制「音乐」。', 'Optional and off by default. Eagle must be running with a library loaded. Grant Volair Automation access to Music on first use.'],
    render: coverArchive,
  },
  {
    id: 'openList', title: ['网盘', 'Cloud drives'],
    summary: ['在 Finder 挂载网盘，或单独打开 OpenList 首页和 rclone 管理页。', 'Mount cloud drives in Finder, or open the OpenList site and rclone manager independently.'],
    guide: [
      ['在「更多 → 功能模块…」开启「网盘」，展开「工具 → 网盘」。若显示「未配置」，点「打开配置目录」找到本机连接器目录。', 'Enable Cloud drives (网盘) in More → Modules (功能模块…). Expand Tools → Cloud drives. If it shows 未配置, choose 打开配置目录 to locate the connector folder.'],
      ['点「开启网盘」挂载各卷并打开 Finder。只想浏览时，可直接点「打开 OpenList」。', 'Choose Mount drives (开启网盘) to mount the volumes and open Finder. For the site alone, choose Open OpenList (打开 OpenList).'],
      ['点「rclone 管理」打开本机网页登录入口。结束后点「关闭网盘」，连接器会检查任务和待上传文件，再关闭专用连接。', 'Use rclone 管理 to reach the local rclone sign-in page. Stop drives (关闭网盘) checks active jobs and pending uploads before closing the dedicated connection.'],
    ],
    requirement: ['可选，默认关闭。需自行配置本机 OpenList 连接器、rclone 和挂载配置。单独打开首页需连接器支持 site 命令。', 'Optional and off by default. Supply a configured local OpenList connector, rclone, and mount definitions. Opening the site on its own requires connector support for the site command.'],
    render: openList,
  },
  {
    id: 'moleCleanup', title: ['清理系统垃圾', 'Clean system junk'],
    summary: ['运行 Mole 的默认清理，收起面板也会继续，完成后查看释放空间。', 'Run Mole’s default cleanup in the background and see how much disk space it frees.'],
    guide: [
      ['安装 Mole CLI，在「更多 → 功能模块…」开启「清理系统垃圾」。', 'Install Mole CLI and enable Clean system junk (清理系统垃圾) in More → Modules (功能模块…).'],
      ['点「工具 → 清理系统垃圾」立即执行 mo clean，使用 Mole 自带的清理规则。', 'Click Tools → Clean system junk (工具 → 清理系统垃圾) to run mo clean immediately with Mole’s default rules.'],
      ['可以收起面板。回到工具页，在该行查看释放空间或错误提示。', 'You can close the panel while it runs. Return to Tools to see the space reclaimed or an error in the same row.'],
    ],
    requirement: ['可选，默认关闭。需单独安装 Mole CLI（brew install mole）。清理范围与废纸篓处理遵循 Mole 默认规则。', 'Optional and off by default. Install Mole CLI separately with brew install mole. Mole’s defaults determine which files and Trash items are cleaned.'],
    render: moleCleanup,
  },
];
