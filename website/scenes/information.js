import { el, button } from './ui.js';

export function mark(node, action) {
  node.dataset.action = action;
  return node;
}

export function action(id, label, run, className = 'demo-button') {
  return mark(button(label, run, className), id);
}

export function field(label, input) {
  const wrapper = el('label', 'vi-field');
  wrapper.append(el('span', 'demo-label', label), input);
  return wrapper;
}

export function select(id, label, options, value, change) {
  const input = mark(el('select', 'vi-input'), id);
  input.setAttribute('aria-label', label);
  for (const [key, name] of options) {
    const option = el('option', '', name);
    option.value = key;
    input.append(option);
  }
  input.value = value;
  input.addEventListener('change', () => change(input.value));
  return input;
}

export function fact(label, value) {
  const row = el('div', 'demo-row vi-fact');
  row.append(el('span', 'demo-label', label), el('span', 'demo-value', value));
  return row;
}

export function disclosure(id, title, value, expanded, run) {
  const row = action(id, '', run, 'demo-row vi-disclosure');
  row.setAttribute('aria-expanded', String(expanded));
  const caret = el('i', 'vi-caret');
  caret.setAttribute('aria-hidden', 'true');
  row.append(el('strong', 'demo-label', title), el('span', 'demo-value', value), caret);
  return row;
}

// Each scene owns its DOM, focus and cleanup. Only the caller's state survives a remount.
export function scene(ctx, id, draw) {
  const root = el('section', 'vi-scene');
  root.dataset.vmScene = id;
  root.lang = ctx.lang === 'zh' ? 'zh-CN' : 'en';
  const body = el('div', 'vi-body');
  const status = el('div', 'demo-status vi-status');
  status.setAttribute('role', 'status');
  status.setAttribute('aria-live', 'polite');
  status.setAttribute('aria-atomic', 'true');
  root.append(body, status);
  ctx.mount.append(root);
  let cleanups = [];
  function clean() {
    const previous = cleanups;
    cleanups = [];
    previous.forEach(fn => fn());
  }
  function say(message = '') {
    status.textContent = message;
  }
  function paint(focusKey, message) {
    const active = body.contains(document.activeElement) ? document.activeElement.dataset.action : null;
    clean();
    body.replaceChildren();
    draw(body, paint, say, fn => cleanups.push(fn));
    const key = focusKey ?? active;
    if (key) body.querySelector('[data-action="' + CSS.escape(key) + '"]')?.focus({ preventScroll: true });
    say(message);
  }
  ctx.onCleanup(clean);
  paint();
  return root;
}

const MINUTE = 60_000;
const DAY = 1440 * MINUTE;
const PACIFIC = 'America/Los_Angeles';
const zones = {
  [PACIFIC]: ['美西', 'Los Angeles'],
  'America/New_York': ['美东', 'New York'],
  'Europe/London': ['伦敦', 'London'],
  'Asia/Tokyo': ['东京', 'Tokyo'],
  UTC: ['UTC', 'UTC'],
};
const zonePickerTitles = { [PACIFIC]: '美西 · 洛杉矶', 'America/New_York': '美东 · 纽约' };
const clockFormats = new Map();

export function clockParts(ms, zone) {
  if (!clockFormats.has(zone)) {
    clockFormats.set(zone, new Intl.DateTimeFormat(zone === 'Europe/London' ? 'en-GB' : 'en-US', {
      timeZone: zone, calendar: 'gregory', numberingSystem: 'latn', hourCycle: 'h23',
      year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit',
      timeZoneName: 'short', era: 'short',
    }));
  }
  const p = {};
  for (const part of clockFormats.get(zone).formatToParts(ms)) p[part.type] = part.value;
  const year = p.era === 'BC' ? 1 - Number(p.year) : Number(p.year);
  const civil = new Date(0);
  civil.setUTCFullYear(year, Number(p.month) - 1, Number(p.day));
  return {
    day: civil.getTime(), iso: String(year).padStart(4, '0') + '-' + p.month + '-' + p.day,
    time: p.hour + ':' + p.minute, minutes: Number(p.hour) * 60 + Number(p.minute),
    abbr: zone === 'Asia/Tokyo' ? 'JST' : p.timeZoneName,
  };
}

// Find the first actual minute belonging to a civil date, including zones that skip midnight.
function firstMinute(day, zone) {
  let low = day / MINUTE - 36 * 60;
  let high = day / MINUTE + 36 * 60;
  while (low < high) {
    const middle = Math.floor((low + high) / 2);
    if (clockParts(middle * MINUTE, zone).day < day) low = middle + 1;
    else high = middle;
  }
  return low * MINUTE;
}

export function dayBounds(day, zone) {
  return { start: firstMinute(day, zone), end: firstMinute(day + DAY, zone) };
}

function civilTime(ms, zone) {
  const p = clockParts(ms, zone);
  return p.day + p.minutes * MINUTE;
}

export function instantAtWallTime(day, minutes, zone, previous) {
  const { start, end } = dayBounds(day, zone);
  if (start === end) return start; // A date-line change skipped this entire civil date.
  const wanted = day + minutes * MINUTE;
  if (civilTime(previous, zone) === wanted) return previous;
  // Try both UTC offsets. The first match selects the earlier fold. A gap moves forward by its width.
  const candidates = [start, end - MINUTE].map(ms => wanted - (civilTime(ms, zone) - ms));
  const inside = candidates.filter(ms => ms >= start && ms < end).sort((a, b) => a - b);
  return inside.find(ms => civilTime(ms, zone) === wanted)
    ?? inside.find(ms => civilTime(ms, zone) > wanted) ?? start;
}

function localZone() {
  return Intl.DateTimeFormat().resolvedOptions().timeZone || 'UTC';
}

function shortDate(ms, zone, lang, time = false) {
  const options = { timeZone: zone, month: 'short', day: 'numeric' };
  if (time) Object.assign(options, { hour: '2-digit', minute: '2-digit', hourCycle: 'h23' });
  return new Intl.DateTimeFormat(lang === 'en' ? 'en-US' : 'zh-CN', options).format(ms);
}

function renderTime(ctx) {
  const { state: s, t, lang } = ctx;
  s.region ??= 'local';
  s.zone ??= PACIFIC;
  s.expanded ??= true;
  scene(ctx, 'time', (body, paint, say, clean) => {
    const head = disclosure('time.expand', t('时间对照', 'Time comparison'), '', s.expanded, () => {
      s.expanded = !s.expanded;
      paint('time.expand');
    });
    body.append(head);
    const grid = el('div', 'vi-clocks');
    const clocks = {};
    for (const region of ['local', 'pacific']) {
      const tile = action('time.' + region, '', () => {
        s.region = region;
        paint('time.' + region);
      }, 'demo-choice vi-clock');
      const label = el('span', 'vi-muted');
      const time = el('strong', 'vi-digits');
      const date = el('span', 'vi-muted');
      tile.append(label, time, date);
      grid.append(tile);
      clocks[region] = { tile, label, time, date };
    }
    const relation = el('p', 'vi-relation');
    const date = mark(el('input', 'vi-input'), 'time.date');
    date.type = 'date';
    date.min = '0001-01-01';
    date.max = '9999-12-31';
    const time = mark(el('input', 'vi-input'), 'time.wall');
    time.type = 'time';
    time.step = '60';
    const range = mark(el('input', 'vi-range'), 'time.slider');
    range.type = 'range';
    range.min = '0';
    range.step = '1';
    const scale = el('div', 'vi-scale');
    const ends = [el('span'), el('span'), el('span')];
    scale.append(...ends);
    const editor = el('div', 'demo-visual vi-time-editor');
    const regionName = s.region === 'local' ? t('当地', 'Local') : t(...zones[s.zone]);
    if (s.region === 'pacific') {
      const label = t('切换对比时区', 'Comparison time zone');
      const options = Object.entries(zones).map(([key, [zh, en]]) => [key, t(zonePickerTitles[key] ?? zh, en)]);
      editor.append(field(label, select('time.zone', label, options, s.zone, key => {
        s.zone = key;
        paint('time.zone');
      })));
    }
    const fields = el('div', 'vi-fields');
    fields.append(field(t(regionName + '日期', regionName + ' date'), date),
      field(t(regionName + '时间', regionName + ' time'), time));
    editor.append(fields, range, scale);
    const controls = el('div', 'demo-controls vi-controls vi-day-actions');
    function shift(n) {
      const p = clockParts(s.instant ?? Date.now(), editZone());
      const newDay = p.day + n * DAY;
      const year = new Date(newDay).getUTCFullYear();
      if (year > 0 && year <= 9999) setWall(newDay, p.minutes);
    }
    const now = action('time.now', t('现在', 'Now'), () => {
      s.instant = null;
      s.expanded = false;
      paint('time.expand', t('已回到当前时间。', 'Showing the current time.'));
    }, 'demo-button secondary');
    controls.append(action('time.previous', t('前一天', 'Previous day'), () => shift(-1)),
      action('time.next', t('后一天', 'Next day'), () => shift(1)), now,
      action('time.done', t('完成', 'Done'), () => { s.expanded = false; paint('time.expand'); }, 'demo-button primary'));
    if (s.expanded) body.append(grid, relation, editor, controls);

    let timeline, dayKey, local = localZone();
    const editZone = () => s.region === 'local' ? local : s.zone;
    function update(keepField) {
      const ms = s.instant ?? Date.now();
      const here = clockParts(ms, local);
      const away = clockParts(ms, s.zone);
      const zone = editZone();
      const current = s.region === 'local' ? here : away;
      const awayName = t(...zones[s.zone]);
      head.querySelector('.demo-value').textContent = s.expanded
        ? (s.instant == null ? t('当前时间', 'Current time') : t('换算', 'Converted time'))
        : here.time + ' / ' + away.time;
      if (!s.expanded) return;
      for (const [region, p, name, tz] of [['local', here, t('当地', 'Local'), local], ['pacific', away, awayName, s.zone]]) {
        const c = clocks[region];
        c.label.textContent = name + ' · ' + p.abbr;
        c.time.textContent = p.time;
        c.date.textContent = shortDate(ms, tz, lang);
        c.tile.setAttribute('aria-pressed', String(region === s.region));
        c.tile.setAttribute('aria-label', t('编辑' + name + '时间', 'Edit ' + (region === 'local' ? 'local' : name) + ' time') + ' · ' + p.iso + ' ' + p.time + ' ' + p.abbr);
      }
      const dayDiff = (away.day - here.day) / DAY;
      const offset = here.minutes - away.minutes - dayDiff * 1440;
      const hours = Math.floor(Math.abs(offset) / 60);
      const minutes = Math.abs(offset) % 60;
      const duration = [hours && t(hours + ' 小时', hours + 'h'), minutes && t(minutes + ' 分钟', minutes + 'm')].filter(Boolean).join(' ');
      const difference = !offset ? t('两地时间相同', 'Same time in both places')
        : offset > 0 ? t('当地快 ' + duration, 'Local time is ' + duration + ' ahead')
          : t('当地慢 ' + duration, 'Local time is ' + duration + ' behind');
      const dayLabel = dayDiff === 0 ? t('同一天', 'Same date')
        : dayDiff === -1 ? t(awayName + '前一天', 'Previous day in ' + awayName)
          : dayDiff === 1 ? t(awayName + '后一天', 'Next day in ' + awayName) : away.iso;
      relation.textContent = difference + ' · ' + dayLabel;
      if (dayKey !== zone + current.iso) {
        timeline = dayBounds(current.day, zone);
        dayKey = zone + current.iso;
      }
      if (keepField !== date) date.value = current.iso;
      if (keepField !== time) time.value = current.time;
      const length = (timeline.end - timeline.start) / MINUTE;
      range.max = String(length - 1);
      range.value = String(Math.floor((ms - timeline.start) / MINUTE));
      range.setAttribute('aria-label', t('对齐' + regionName + '当天时间', 'Time of day in ' + (s.region === 'local' ? 'your time zone' : regionName)));
      range.setAttribute('aria-valuetext', t('当地 ', 'Local ') + here.time + ' ' + here.abbr + ' · ' + awayName + ' ' + away.time + ' ' + away.abbr + ' · ' + dayLabel);
      ends[0].textContent = clockParts(timeline.start, zone).time;
      ends[1].textContent = t('当天 ' + length / 60 + ' 小时', length / 60 + '-hour day');
      ends[2].textContent = clockParts(timeline.end - MINUTE, zone).time;
      now.hidden = s.instant == null;
    }
    function setWall(day, minutes) {
      s.instant = instantAtWallTime(day, minutes, editZone(), s.instant ?? Date.now());
      update();
      say(range.getAttribute('aria-valuetext'));
    }
    date.addEventListener('change', () => {
      if (date.validity.valid && Number.isFinite(date.valueAsNumber)) {
        setWall(date.valueAsNumber, clockParts(s.instant ?? Date.now(), editZone()).minutes);
      } else update();
    });
    time.addEventListener('change', () => {
      if (time.validity.valid && Number.isFinite(time.valueAsNumber)) {
        setWall(clockParts(s.instant ?? Date.now(), editZone()).day, time.valueAsNumber / MINUTE);
      } else update();
    });
    range.addEventListener('input', () => { s.instant = timeline.start + range.valueAsNumber * MINUTE; update(); });
    range.addEventListener('change', () => say(range.getAttribute('aria-valuetext')));
    let timer;
    function tick() {
      local = localZone();
      update(document.activeElement);
      timer = setTimeout(tick, MINUTE - Date.now() % MINUTE + 10);
    }
    tick();
    clean(() => clearTimeout(timer));
  });
}

const cities = {
  shanghai: { name: ['上海', 'Shanghai'], region: ['中国', 'China'], sky: ['多云', 'Partly cloudy'], temp: 24, low: 19, high: 27, at: '2026-05-21T06:15:00Z' },
  losAngeles: { name: ['洛杉矶', 'Los Angeles'], region: ['加利福尼亚州 · 美国', 'California · USA'], sky: ['晴', 'Clear'], temp: 22, low: 16, high: 25, at: '2026-05-21T18:30:00Z' },
  london: { name: ['伦敦', 'London'], region: ['英国', 'United Kingdom'], sky: ['小雨', 'Light rain'], temp: 13, low: 9, high: 15, at: '2026-05-21T11:45:00Z' },
  tokyo: { name: ['东京', 'Tokyo'], region: ['日本', 'Japan'], sky: ['阴', 'Overcast'], temp: 20, low: 16, high: 22, at: '2026-05-21T07:00:00Z' },
};

// Local sample days, shared by the overview and the standalone guide.
const lastDay = new Date();
const todayUTC = Date.UTC(lastDay.getUTCFullYear(), lastDay.getUTCMonth(), lastDay.getUTCDate());
const contributionDays = Array.from({ length: 365 }, (_, index) => {
  const date = new Date(todayUTC - (364 - index) * 86_400_000);
  const count = (index * 13 + Math.floor(index / 7) * 5) % 17;
  return { date, count: count < 8 ? 0 : count - 7 };
});
const contributionTotal = contributionDays.reduce((sum, day) => sum + day.count, 0);

export function renderContributionCalendar(ctx) {
  const { t, state, mount } = ctx;
  const format = new Intl.DateTimeFormat(ctx.lang === 'zh' ? 'zh-CN' : 'en-US', { month: 'short', day: 'numeric', year: 'numeric', timeZone: 'UTC' });
  const reading = el('output', 'vi-contribution-reading');
  const grid = el('div', 'vi-heatmap');
  const cells = [];
  function label(day) {
    return format.format(day.date) + ' · ' + t(day.count + ' 次贡献', day.count + (day.count === 1 ? ' contribution' : ' contributions'));
  }
  function selectDay(index, focus = false) {
    if (cells[state.day]) cells[state.day].tabIndex = -1;
    state.day = index;
    cells[index].tabIndex = 0;
    reading.textContent = label(contributionDays[index]);
    if (focus) cells[index].focus();
  }
  const offset = contributionDays[0].date.getUTCDay();
  for (let blank = 0; blank < offset; blank++) grid.append(el('span'));
  contributionDays.forEach((day, index) => {
    const cell = action('github.day.' + index, '', () => selectDay(index), 'vi-day');
    cell.tabIndex = -1;
    cell.title = label(day);
    cell.setAttribute('aria-label', cell.title);
    cell.dataset.level = day.count ? Math.min(4, Math.ceil(day.count / 2.5)) : 0;
    cell.addEventListener('pointerenter', () => { reading.textContent = cell.title; });
    cell.addEventListener('focus', () => selectDay(index));
    cell.addEventListener('keydown', e => {
      const deltas = { ArrowRight: 7, ArrowLeft: -7, ArrowUp: -1, ArrowDown: 1, Home: -index, End: 364 - index };
      if (!(e.key in deltas)) return;
      e.preventDefault();
      selectDay(Math.max(0, Math.min(364, index + deltas[e.key])), true);
    });
    cells.push(cell);
    grid.append(cell);
  });
  grid.addEventListener('pointerleave', () => { reading.textContent = label(contributionDays[state.day]); });
  mount.append(grid, reading);
  selectDay(state.day ?? 364);
}
function renderContributions(ctx) {
  const { state, t } = ctx;
  state.expanded ??= true;
  scene(ctx, 'githubContributions', (body, paint) => {
    body.append(disclosure('github.summary', t('GitHub 贡献', 'GitHub contributions'), overviewReading('githubContributions', state, t), state.expanded,
      () => { state.expanded = !state.expanded; paint('github.summary'); }));
    if (state.expanded) renderContributionCalendar({ ...ctx, mount: body });
  });
}

export function overviewReading(id, state, t) {
  if (id === 'githubContributions') return t(contributionTotal + ' 次贡献', contributionTotal + ' contributions');
  if (id === 'time') {
    const ms = state.instant ?? Date.now();
    return clockParts(ms, localZone()).time + ' / ' + clockParts(ms, state.zone ?? PACIFIC).time;
  }
  if (id === 'weather') {
    const city = cities[state.city ?? 'shanghai'];
    return t(...city.name) + ' · ' + city.temp + ' °C';
  }
  return t('纳指 100 · SOL · 美元汇率', 'NDX · SOL · USD/CNY');
}

function renderWeather(ctx) {
  const { state: s, t, lang } = ctx;
  s.city ??= 'shanghai';
  s.expanded ??= true;
  scene(ctx, 'weather', (body, paint, say) => {
    const city = cities[s.city];
    const name = t(...city.name);
    body.append(disclosure('weather.summary', t('天气', 'Weather'), name + ' · ' + city.temp + ' °C', s.expanded, () => {
      s.expanded = !s.expanded;
      s.searching = false;
      s.query = '';
      paint('weather.summary');
    }));
    if (!s.expanded) return;
    const visual = el('div', 'demo-visual vi-weather');
    const current = el('div', 'vi-line');
    current.append(el('strong', 'vi-reading', city.temp + ' °C'), el('span', '', t(...city.sky)));
    const scale = el('div', 'vi-temp-track');
    const point = el('span');
    point.style.left = (city.temp - city.low) / (city.high - city.low) * 100 + '%';
    scale.setAttribute('aria-hidden', 'true');
    scale.append(point);
    const ends = el('div', 'vi-scale');
    ends.append(el('span', '', t('最低 ', 'Low ') + city.low + '°'), el('span', '', t('最高 ', 'High ') + city.high + '°'));
    visual.append(current, scale, ends, fact(t('观测时间（你的时区）', 'Observed in your time zone'), shortDate(Date.parse(city.at), localZone(), lang, true)));
    body.append(visual, fact(t('虚构读数 · 实机数据源', 'Fictional reading · app source'), 'Open-Meteo'));
    if (!s.searching) {
      body.append(action('weather.changeCity', t('更换城市', 'Change city'), () => {
        s.searching = true;
        s.query = '';
        paint('weather.search');
      }, 'demo-button primary'));
      return;
    }
    const search = mark(el('input', 'vi-input'), 'weather.search');
    search.type = 'search';
    search.placeholder = t('例如，伦敦', 'Try London');
    search.value = s.query ?? '';
    const list = el('div', 'demo-list vi-list');
    const choose = key => {
      s.city = key;
      s.searching = false;
      s.query = '';
      paint('weather.changeCity', t('已切换到', 'Showing weather for ') + t(...cities[key].name));
    };
    function results() {
      const query = search.value.trim().toLowerCase();
      const matches = Object.entries(cities).filter(([, c]) => [...c.name, ...c.region].some(word => word.toLowerCase().includes(query)));
      list.replaceChildren();
      for (const [key, c] of matches) {
        const pick = action('weather.city.' + key, '', () => choose(key), 'demo-row vi-city');
        pick.setAttribute('aria-pressed', String(s.city === key));
        pick.append(el('strong', 'demo-label', t(...c.name)), el('span', 'demo-value', t(...c.region)));
        list.append(pick);
      }
      if (!matches.length) list.append(el('p', 'vi-muted', t('未找到城市。试试上海、洛杉矶、伦敦或东京。', 'No matches. Try Shanghai, Los Angeles, London or Tokyo.')));
      return matches;
    }
    function cancel() { s.searching = false; s.query = ''; paint('weather.changeCity'); }
    search.addEventListener('input', () => {
      s.query = search.value;
      const count = results().length;
      say(t('找到 ' + count + ' 个样例城市', count + (count === 1 ? ' matching city' : ' matching cities')));
    });
    search.addEventListener('keydown', e => {
      if (e.isComposing) return;
      if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); cancel(); }
      if (e.key === 'Enter') {
        const opts = list.querySelectorAll('button');
        if (opts.length === 1) { e.preventDefault(); opts[0].click(); }
      }
    });
    body.append(field(t('搜索样例城市', 'Search sample cities'), search), list, action('weather.cancel', t('取消', 'Cancel'), cancel, 'demo-button secondary'));
    results();
  });
}

// Sample observations are deliberately independent. An exchange rate has no daily percentage.
const markets = {
  nasdaq100: { name: ['纳斯达克 100', 'Nasdaq-100'], source: 'Nasdaq', unit: ['点', 'points'], digits: 2, quotes: [
    ['2026-05-19T20:00:00Z', 21736.48, 0.45], ['2026-05-20T20:00:00Z', 21691.27, -0.21], ['2026-05-21T20:00:00Z', 21842.16, 0.70],
  ] },
  solana: { name: ['SOL / USD', 'SOL / USD'], source: 'CoinGecko', unit: ['美元', 'USD'], digits: 2, quotes: [
    ['2026-05-21T21:05:00Z', 149.72, -2.16], ['2026-05-21T21:20:00Z', 150.64, -1.72], ['2026-05-21T21:35:00Z', 151.08, -1.48],
  ] },
  dollarYuan: { name: ['USD / CNY', 'USD / CNY'], source: 'ExchangeRate-API', unit: ['人民币 / 美元', 'CNY per USD'], digits: 4, quotes: [
    ['2026-05-19T00:02:00Z', 7.2043], ['2026-05-20T00:04:00Z', 7.1987], ['2026-05-21T00:03:00Z', 7.2016],
  ] },
};

function renderMarkets(ctx) {
  const { state: s, t, lang } = ctx;
  s.expanded ??= true;
  s.indices ??= {};
  scene(ctx, 'markets', (body, paint) => {
    body.append(disclosure('markets.summary', t('行情', 'Markets'), t('纳指 100 · SOL · 美元汇率', 'NDX · SOL · USD/CNY'), s.expanded, () => {
      s.expanded = !s.expanded;
      paint('markets.summary');
    }));
    if (!s.expanded) return;
    const list = el('div', 'demo-list vi-tape');
    for (const [key, series] of Object.entries(markets)) {
      const index = s.indices[key] ?? series.quotes.length - 1;
      const [at, value, change] = series.quotes[index];
      const name = t(...series.name);
      const stamp = date => key === 'nasdaq100'
        ? shortDate(Date.parse(date), 'America/New_York', lang, true) + t(' 美东', ' ET')
        : shortDate(Date.parse(date), localZone(), lang, true) + t(' 本地', ' local');
      const number = n => n.toLocaleString(lang === 'en' ? 'en-US' : 'zh-CN', {
        minimumFractionDigits: series.digits, maximumFractionDigits: series.digits,
      });
      const item = el('div', 'vi-instrument');
      item.dataset.instrument = key;
      const inspect = action('markets.' + key, '', () => {
        s.inspect = s.inspect === key ? null : key;
        paint('markets.' + key);
      }, 'demo-row vi-quote');
      inspect.setAttribute('aria-expanded', String(s.inspect === key));
      const left = el('span', 'vi-stack');
      left.append(el('strong', 'demo-label', name), el('span', 'vi-muted', series.source));
      const right = el('span', 'vi-stack vi-quote-value');
      right.append(el('strong', 'vi-digits', number(value)), el('span', 'vi-muted', stamp(at)));
      if (change !== undefined) right.append(el('span', 'vi-change', (key === 'solana' ? t('24 小时 ', '24h ') : '') + (change > 0 ? '+' : '') + change.toFixed(2) + '%'));
      inspect.append(left, right);
      item.append(inspect);
      if (s.inspect === key) {
        const picker = select('markets.observation.' + key, t(name + '样例报价记录', 'Sample observations for ' + name),
          series.quotes.map(([date, price], i) => [String(i), stamp(date) + ' · ' + number(price)]), String(index),
          v => { s.indices[key] = Number(v); paint('markets.observation.' + key, name + ' · ' + number(series.quotes[Number(v)][1]) + ' ' + t(...series.unit)); });
        item.append(field(t('样例报价记录', 'Sample observations') + ' · ' + t(...series.unit), picker));
      }
      list.append(item);
    }
    body.append(list, el('p', 'vi-muted', t('点一项查看这组虚构报价的记录。', 'Choose a quote to explore its fictional sample history.')));
  });
}

const projects = { studio: ['工作室', 'Studio'], field: ['采风', 'Field trip'] };
const taskTitles = {
  proof: ['校对海报上的日期', 'Proofread the dates on the poster'],
  paper: ['拿印刷纸样', 'Pick up the paper samples'],
  lens: ['带上备用镜头', 'Pack the spare lens'],
};

export function renderTasks(ctx) {
  const { state: s, t } = ctx;
  s.items ??= [
    { id: 'proof', project: 'studio' }, { id: 'paper', project: 'studio' }, { id: 'lens', project: 'field' },
  ];
  s.nextId ??= 1;
  s.drafts ??= {};
  s.completed ??= [];
  const title = item => item.text ?? t(...taskTitles[item.id]);
  scene(ctx, 'tasks', (body, paint) => {
    const count = s.items.filter(i => !i.done).length;
    body.append(fact(t('Project 分组', 'Project group'), t(count + ' 项未完成', count + ' incomplete')));
    function begin(key, project, item) {
      s.drafts[key] ??= { project, item: item?.id ?? null, text: null };
      paint('tasks.input.' + key);
    }
    function editor(key) {
      const draft = s.drafts[key];
      const original = s.items.find(i => i.id === draft.item);
      const form = el('form', 'vi-task-editor');
      const input = mark(el('input', 'vi-input'), 'tasks.input.' + key);
      input.setAttribute('aria-label', t('待办标题', 'Task title'));
      input.placeholder = t('记一条待办…', 'Add a task…');
      input.value = draft.text ?? (original ? title(original) : '');
      const cancel = () => {
        delete s.drafts[key];
        paint(original ? 'tasks.edit.' + original.id : 'tasks.add.' + draft.project);
      };
      const save = mark(el('button', 'demo-button primary', t('保存', 'Save')), 'tasks.save.' + key);
      save.type = 'submit';
      save.disabled = !input.value.trim();
      input.addEventListener('input', () => { draft.text = input.value; save.disabled = !draft.text.trim(); });
      input.addEventListener('keydown', e => {
        if (e.key === 'Escape' && !e.isComposing) { e.preventDefault(); e.stopPropagation(); cancel(); }
      });
      form.addEventListener('submit', e => {
        e.preventDefault();
        const text = input.value.trim();
        if (!text) return;
        let item = original;
        if (!item) { item = { id: 'user-' + s.nextId++, project: draft.project, text }; s.items.push(item); }
        else if (text !== title(item)) item.text = text;
        delete s.drafts[key];
        paint('tasks.edit.' + item.id, t('已保存', 'Saved') + ' · ' + text);
      });
      form.append(input, save, action('tasks.cancel.' + key, t('取消', 'Cancel'), cancel, 'demo-button secondary'));
      return form;
    }
    for (const [project, label] of Object.entries(projects)) {
      const bucket = el('section', 'vi-project');
      const header = el('div', 'vi-line');
      const plus = action('tasks.add.' + project, '+', () => begin(project, project), 'demo-button vi-icon-button');
      plus.setAttribute('aria-label', t('在' + t(...label) + '添加待办', 'Add a task to ' + t(...label)));
      header.append(el('h4', '', t(...label)), plus);
      bucket.append(header);
      if (s.drafts[project]) bucket.append(editor(project));
      const items = s.items.filter(i => i.project === project && !i.done);
      if (!items.length && !s.drafts[project]) bucket.append(el('p', 'vi-muted', t('没有未完成的待办', 'No open tasks')));
      for (const item of items) {
        const row = el('div', 'vi-task-row');
        const complete = action('tasks.complete.' + item.id, '', () => {
          item.done = true;
          s.completed.push(item.id);
          paint('tasks.undo', t('已完成', 'Completed') + ' · ' + title(item));
        }, 'demo-choice vi-complete');
        complete.disabled = !!s.drafts[item.id];
        complete.setAttribute('aria-label', t('完成 ', 'Complete ') + title(item));
        const edit = action('tasks.edit.' + item.id, title(item), () => begin(item.id, project, item), 'demo-choice vi-task-title');
        edit.setAttribute('aria-label', t('编辑 ', 'Edit ') + title(item));
        row.append(complete, s.drafts[item.id] ? editor(item.id) : edit);
        bucket.append(row);
      }
      body.append(bucket);
    }
    if (s.completed.length) body.append(action('tasks.undo', t('撤销上次完成', 'Undo last completion'), () => {
      const last = s.completed.pop();
      const item = s.items.find(i => i.id === last);
      item.done = false;
      paint('tasks.complete.' + item.id, t('已恢复', 'Restored') + ' · ' + title(item));
    }, 'demo-button secondary'));
  });
}

export default [
  {
    id: 'time', title: ['时间对照', 'Time comparison'],
    summary: ['查看同一时刻在当地和洛杉矶的日期与时间，换算时自动计入夏令时。', 'Find the local and Los Angeles times for the same moment, even across midnight or a daylight saving change.'],
    guide: [
      ['点击菜单栏图标，在「信息」点开「时间对照」。', 'Click the menu bar icon, then open Time comparison (时间对照) under Information (信息).'],
      ['点「当地」或「美西」时钟，修改日期和时间，或拖动滑杆。点「美西」还能选其他对比时区。', 'Select the Local (当地) or Pacific (美西) clock, then edit the date and time or move the slider. The Pacific clock also lets you change the comparison zone.'],
      ['点「完成」保留换算结果。点「现在」或关闭面板可回到当前时间。', 'Choose Done (完成) to keep the conversion. Choose Now (现在) or close the panel to return to the current time.'],
    ], render: renderTime,
  },
  {
    id: 'weather', title: ['天气', 'Weather'],
    summary: ['选择城市，查看气温、天气状况、当天高低温和观测时间。', 'Choose a city to see its temperature, conditions, daily range and observation time.'],
    guide: [
      ['在「更多 → 功能模块…」启用「天气」，回到「信息」点开天气行。', 'Enable Weather (天气) under More (更多) → Modules (功能模块…), then open its row in Information (信息).'],
      ['在「搜索城市」输入城市名，按地区选中结果。已有城市时先点「更换城市」。', 'Enter a name in Search cities (搜索城市) and choose the matching region. For a saved city, choose Change city (更换城市) first.'],
      ['对照今日温度范围与观测时间，再点天气行收起。', 'Read the daily range and observation time. Click the weather row again to collapse it.'],
    ], requirement: ['默认关闭。正式版在面板可见时从 Open-Meteo 获取数据，无需账号。', 'Off by default. The app reads Open-Meteo while the panel is visible. No account is required.'], render: renderWeather,
  },
  {
    id: 'markets', title: ['行情', 'Markets'],
    summary: ['对照纳斯达克 100、SOL 美元价和美元兑人民币参考汇率，逐项核对来源和报价时间。', 'Compare the Nasdaq-100, SOL in US dollars and the USD/CNY reference rate, each with its own source and quote time.'],
    guide: [
      ['在「更多 → 功能模块…」启用「行情」，回到「信息」点开行情行。', 'Enable Markets (行情) under More (更多) → Modules (功能模块…), then open it in Information (信息).'],
      ['逐行看数值、来源和报价时间。纳指标注美东时间，SOL 的百分比是 24 小时涨跌。', 'Read each source and timestamp alongside its quote. Nasdaq uses Eastern time. The SOL percentage covers the past 24 hours.'],
      ['再点「行情」收起三项报价。', 'Click Markets (行情) again to collapse the quotes.'],
    ], requirement: ['默认关闭。正式版展开后分别读取三个数据源，无需账号。', 'Off by default. Expanding the module reads three independent sources. No account is required.'], render: renderMarkets,
  },
  {
    id: 'githubContributions', title: ['GitHub 贡献', 'GitHub contributions'],
    summary: ['按天查看近一年的贡献，点选或悬停可读当天的次数。', 'Explore a year of GitHub contributions and inspect an individual day.'],
    guide: [
      ['在本机 GitHub CLI 登录后，到「更多 → 功能模块…」启用「GitHub 贡献」。', 'Sign in to GitHub CLI on your Mac, then enable GitHub contributions in More → Modules.'],
      ['在「信息」点标题展开日历，将指针移到某一天查看贡献次数。', 'In Information, click the title to expand the calendar. Hover over a day to see its contribution count.'],
    ], requirement: ['默认关闭。网页使用示例贡献记录。', 'Off by default. The website displays sample contributions.'], render: renderContributions,
  },
  {
    id: 'tasks', title: ['待办', 'Tasks'],
    summary: ['在项目清单旁新增待办，点标题改名，点圆圈完成。', 'Add a reminder to its project, click a title to rename it, or check the circle to complete it.'],
    guide: [
      ['在「更多 → 功能模块…」启用「待办」，点顶部「待办」直接查看清单。', 'Enable Tasks (待办) under More (更多) → Modules (功能模块…), then open the Tasks tab to see your lists.'],
      ['若提示连接，点「打开连接器」并允许读取提醒事项。详情按 Project 分组中的项目列出待办。', 'If prompted, choose Open connector (打开连接器) and allow Reminders access. The detail view shows lists from the Project group.'],
      ['点项目名旁的「＋」新增，点标题原地编辑。回车保存，Esc 取消，左侧圆圈用于完成。', 'Choose + beside a project to add a task, or click an existing title to edit it. Return saves, Escape cancels, and the circle completes the task.'],
    ], requirement: ['Volair 1.0 内置提醒事项连接器，首次使用需允许访问提醒事项。只读清单可查看。', 'Volair 1.0 includes the Reminders connector. Grant Reminders access on first use. Read-only lists can be viewed.'], render: renderTasks,
  },
];
