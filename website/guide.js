import { lang, t, localized } from './locale.js';
import { el, featureIcon } from './scenes/ui.js';
import information from './scenes/information.js';
import tools from './scenes/tools.js';
import system from './scenes/system.js';
import essentials from './scenes/essentials.js';

const groups = [
  { scope: 'guide', name: ['信息', 'Information'], items: information.filter(item => item.id !== 'tasks') },
  { scope: 'guide', name: ['待办', 'Tasks'], items: information.filter(item => item.id === 'tasks') },
  { scope: 'guide', name: ['工具', 'Tools'], items: tools },
  { scope: 'guide', name: ['系统', 'System'], items: system },
  { scope: 'start', name: ['使用入门', 'Getting started'], items: essentials }
];
const entries = new Map(groups.flatMap(group =>
  group.items.map(feature => [feature.id, { feature, group }])
));
const terms = {
  translate:'OCR screenshot markup pin translation 识别 标注 贴图 翻译 截屏',unattendedAuth:'deadline restore 截止 恢复',
  openList:'OpenList rclone mount 挂载',time:'timezone daylight saving Los Angeles 美西 洛杉矶 时区',
  weather:'forecast city Open-Meteo 城市 天气',markets:'NASDAQ SOL USD CNY 汇率 美元 纳斯达克 报价',
  githubContributions:'GitHub contributions heatmap calendar 热力图 贡献 日历',
  remote:'Xiaomi RC003 小米 遥控器 Volair VOS Typeless F13 F14 F15 按键 键位 预设 绑定 手势 遥控器收音',coverArchive:'Eagle Apple Music artwork 封面',tasks:'Reminders Todo 提醒事项',
  moleCleanup:'Mole cleanup 垃圾 清理', audioInput:'mic microphone USB priority order ranking 排序 优先级 无线麦 输入设备',audioOutput:'speaker headphones 耳机 扬声器',
  missionControlClose:'Mission Control 调度中心 窗口',windowDrag:'Option 辅助功能 拖动',keepAwake:'caffeinate 锁屏 唤醒',
  fan:'rpm temperature cooling 散热 温度 均衡 增强',panel:'menu bar 菜单栏 总览 导航',modules:'plugin reorder 插件 排序',
  install:'DMG Applications 安装 正式版',updates:'Sparkle upgrade 更新 升级',login:'start 登录项 开机',quickShutdown:'restart 重启 倒计时'
};
const get = id => document.getElementById(id);
const mount = get('scene-mount');
const library = get('full-guide');
const landing = get('landing');
const states = new Map();
const directories = {
  guide: { search: get('home-search'), list: get('home-feature-list'), count: get('home-count'), empty: get('home-empty') },
  start: { search: get('guide-search'), list: get('feature-list'), count: get('search-count'), empty: get('no-results') }
};
const aliases = {
  '#mic': '#top', '#demo': '#top', '#get': '#download', '#features': '#guide', '#all-modules': '#guide',
  '#clock': '#guide-time', '#time': '#guide-time', '#unattended': '#guide-unattendedAuth',
  '#capture': '#guide-translate', '#mic-order': '#guide-audioInput', '#remote-preview': '#guide-remote'
};
let route = null;
let selected = null;
let cleanups = [];
let renderedHash;
let homeOrigin = null;

function detailHash(id) {
  return '#' + entries.get(id).group.scope + '-' + id;
}

function readRoute(hash) {
  if (hash === '#start') return { scope: 'start', id: null };
  const match = /^#(guide|start)-(.+)$/.exec(hash);
  if (!match && hash === '#install') return null;
  const id = match ? match[2] : hash.slice(1);
  const entry = entries.get(id);
  if (!entry || (match?.[1] === 'start' && entry.group.scope !== 'start')) return null;
  return { scope: entry.group.scope, id };
}

function renderDirectory(scope) {
  const { search, list, count: counter, empty } = directories[scope];
  const isGuide = scope === 'guide';
  const query = search.value.trim().toLocaleLowerCase();
  const sections = [];
  let count = 0;
  for (const group of groups.filter(group => group.scope === scope)) {
    const matches = group.items.filter(f =>
      [f.id, ...f.title, ...f.summary, terms[f.id] || ''].join(' ').toLocaleLowerCase().includes(query)
    );
    if (!matches.length) continue;
    count += matches.length;
    const section = el('div', 'catalog-group');
    if (isGuide) {
      const heading = el('h3', '', localized(group.name));
      heading.append(el('small', '', String(matches.length)));
      section.append(heading);
    } else section.classList.add('guide-collection');
    const rows = el('ul');
    for (const f of matches) {
      const link = el('a');
      link.href = detailHash(f.id);
      link.dataset.feature = f.id;
      link.append(featureIcon(f.id), el('span', '', localized(f.title)));
      const row = el('li');
      row.append(link);
      rows.append(row);
    }
    section.append(rows);
    sections.push(section);
  }
  list.replaceChildren(...sections);
  empty.hidden = count > 0;
  empty.textContent = t('没有找到匹配项，试试其他关键词。', 'No matches. Try another search.');
  counter.textContent = t('找到 ' + count + ' 项', count + (count === 1 ? ' result' : ' results'));
}

function releaseScene() {
  for(const cleanup of cleanups.splice(0)) cleanup();
}
function renderScene(keepFocus=false) {
  const feature=entries.get(selected).feature;
  const focusables='button,input,select,textarea,a[href],[tabindex="0"]';
  const active=document.activeElement;
  const oldIndex=keepFocus && mount.contains(active) ? [...mount.querySelectorAll(focusables)].indexOf(active) : -1;
  const id=selected;
  releaseScene();
  mount.replaceChildren();
  mount.closest('.demo-surface').hidden = !feature.render;
  if (!feature.render) {
    delete mount.dataset.scene;
    return;
  }
  if(!states.has(selected)) states.set(selected,{});
  mount.dataset.scene=id;
  feature.render({
    mount,lang,t,state:states.get(id),
    refresh:()=>{if(route?.id===id)renderScene(true);},
    onCleanup:fn=>cleanups.push(fn)
  });
  if(oldIndex>=0 && document.activeElement===document.body) {
    const candidate=mount.querySelectorAll(focusables)[oldIndex];
    if(candidate && !candidate.disabled)candidate.focus({preventScroll:true});
  }
}
function renderDetail(keepFocus = false) {
  const {feature,group}=entries.get(selected);
  get('feature-mark').replaceChildren(featureIcon(feature.id));
  const at=group.items.findIndex(item=>item.id===selected);
  const related=[];
  for(const [offset,label] of [[-1,t('上一个','Previous')],[1,t('下一个','Next')]]) {
    const neighbour=group.items[at+offset];
    if(!neighbour)continue;
    const link=el('a',offset<0?'previous':'next');
    link.href=detailHash(neighbour.id);
    link.append(el('small','',label),el('strong','',localized(neighbour.title)));
    related.push(link);
  }
  get('related').replaceChildren(...related);
  get('feature-title').textContent=localized(feature.title);
  get('feature-summary').textContent=localized(feature.summary);
  get('feature-steps').replaceChildren(...feature.guide.map(step=>el('li','',localized(step))));
  const req=get('feature-requirement');
  get('condition').hidden=!feature.requirement;
  req.textContent=feature.requirement?localized(feature.requirement):'';
  renderScene(keepFocus);
}
function paintLibrary(keepFocus = false) {
  const { id, scope } = route;
  const back = get('guide-back');
  back.href = id ? '#' + scope : (homeOrigin ? (homeOrigin.hash || '#top') : '#guide');
  get('back-label').textContent = id ? (scope === 'guide' ? t('返回功能总览', 'All features')
    : t('返回使用入门', 'Getting started')) : t('返回首页', 'Back to overview');
  const heading = id ? 'feature-title' : 'library-title';
  library.setAttribute('aria-labelledby', heading);
  document.querySelector('.skip-link').href = '#' + heading;
  get('guide-directory').hidden = Boolean(id);
  get('feature-detail').hidden = !id;
  if (id) renderDetail(keepFocus);
  else renderDirectory('start');
}

function restoreIndex(scope) {
  const dir = directories[scope];
  if (!dir.origin) return false;
  const link = dir.list.querySelector('[data-feature="' + dir.origin.id + '"]');
  if (!link) return false;
  window.scrollTo(0, dir.origin.y);
  link.focus({ preventScroll: true });
  return true;
}

function showLocation() {
  const previous = route;
  const hash = aliases[location.hash] || location.hash;
  const next = readRoute(hash);
  const canonical = next?.id ? detailHash(next.id) : hash;
  if (canonical !== location.hash) history.replaceState(history.state, '', canonical);
  if (renderedHash === canonical) return;
  renderedHash = canonical;
  releaseScene();
  route = next;
  selected = next?.id ?? null;
  library.hidden = !next;
  landing.hidden = Boolean(next);
  if (next) {
    paintLibrary();
    if (next.id || previous?.scope !== 'start' || !restoreIndex('start')) {
      window.scrollTo(0, 0);
      get(next.id ? 'feature-title' : 'library-title').focus({ preventScroll: true });
    }
  } else {
    document.querySelector('.skip-link').href = '#product';
    const target = get(canonical.slice(1));
    const restored = canonical === '#guide' && previous?.scope === 'guide' && restoreIndex('guide');
    if (target && !restored) {
      target.scrollIntoView({ block: 'start' });
      if (previous && canonical === '#guide') get('catalog-title').focus({ preventScroll: true });
    } else if (!target && previous && homeOrigin) {
      const fromCatalog = homeOrigin.link?.dataset.feature && previous.scope === 'guide';
      if (!fromCatalog || !restoreIndex('guide')) {
        window.scrollTo(0, homeOrigin.y);
        homeOrigin.link?.focus({ preventScroll: true });
      }
    }
  }
  window.dispatchEvent(new Event('vorsmate-route'));
}

function navigate(hash, link) {
  if (!route) {
    homeOrigin = { hash: location.hash, y: window.scrollY, link };
    if (readRoute(hash)?.scope === 'guide' && !directories.guide.list.contains(link)) directories.guide.origin = null;
  }
  for (const dir of Object.values(directories)) {
    if (link?.dataset.feature && dir.list.contains(link)) dir.origin = { id: link.dataset.feature, y: window.scrollY };
  }
  if (location.hash !== hash) history.pushState(null, '', hash);
  showLocation();
}

document.addEventListener('click', event => {
  const link = event.target.closest('a[href^="#"]');
  if (!link || event.defaultPrevented || event.button !== 0 || event.metaKey || event.ctrlKey || event.altKey || event.shiftKey) return;
  if (link.matches('.skip-link')) {
    event.preventDefault();
    const target = get(link.hash.slice(1));
    target?.focus({ preventScroll: true });
    target?.scrollIntoView({ block: 'start' });
    return;
  }
  if (link.id === 'guide-back' && route && !route.id && homeOrigin) {
    event.preventDefault();
    const url = new URL(location.href);
    url.hash = homeOrigin.hash;
    history.pushState(null, '', url);
    showLocation();
    window.scrollTo(0, homeOrigin.y);
    homeOrigin.link?.focus({ preventScroll: true });
    return;
  }
  if (!readRoute(link.hash) && !(route && (aliases[link.hash] || landing.contains(get(link.hash.slice(1))) || link.hash === '#top'))) return;
  event.preventDefault();
  navigate(link.hash, link);
});

for (const [scope, dir] of Object.entries(directories)) {
  dir.search.addEventListener('input', () => renderDirectory(scope));
  dir.search.addEventListener('keydown', event => {
    if (event.key === 'Escape' && dir.search.value) {
      event.preventDefault();
      dir.search.value = '';
      renderDirectory(scope);
    }
    if (event.key === 'Enter') {
      const first = dir.list.querySelector('a');
      if (first) { event.preventDefault(); navigate(first.hash, first); }
    }
  });
}

get('demo-reset').addEventListener('click', () => { states.delete(selected); renderScene(); });
window.addEventListener('hashchange', showLocation);
window.addEventListener('popstate', showLocation);
window.addEventListener('vorsmate-language', () => {
  renderDirectory('guide');
  if (route) paintLibrary(true);
});
window.addEventListener('pagehide', releaseScene);
window.addEventListener('pageshow', event => { if (event.persisted && route?.id) renderScene(); });
renderDirectory('guide');
showLocation();
