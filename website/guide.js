import { lang, t, localized } from './locale.js';
import { el, featureIcon } from './scenes/ui.js';
import information from './scenes/information.js';
import tools from './scenes/tools.js';
import system from './scenes/system.js';
import essentials from './scenes/essentials.js';

const groups = [
  { scope: 'guide', name: ['信息', 'Information'], items: information },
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
  remote:'Xiaomi RC003 小米 遥控器',coverArchive:'Eagle Apple Music artwork 封面',tasks:'Reminders Todo 提醒事项',
  moleCleanup:'Mole cleanup 垃圾 清理', audioInput:'mic microphone USB 无线麦 输入设备',audioOutput:'speaker headphones 耳机 扬声器',
  missionControlClose:'Mission Control 调度中心 窗口',windowDrag:'Option 辅助功能 拖动',keepAwake:'caffeinate 锁屏 唤醒',
  fan:'rpm temperature cooling 散热 温度 均衡 增强',panel:'menu bar 菜单栏 总览 导航',modules:'plugin reorder 插件 排序',
  install:'DMG Applications 安装 正式版',updates:'Sparkle upgrade 更新 升级',login:'start 登录项 开机',quickShutdown:'restart 重启 倒计时'
};
const get = id => document.getElementById(id);
const search = get('guide-search');
const list = get('feature-list');
const mount = get('scene-mount');
const library = get('full-guide');
const landing = get('landing');
const states = new Map();
const indices = new Map();
const homeAliases = { '#clock': '#time', '#get': '#install' };
let route = null;
let selected = null;
let cleanups = [];
let renderedHash;
let homeOrigin = null;

function detailHash(id) {
  return '#' + entries.get(id).group.scope + '-' + id;
}

function readRoute(hash) {
  if (hash === '#guide' || hash === '#start') return { scope: hash.slice(1), id: null };
  const match = /^#(guide|start)-(.+)$/.exec(hash);
  if (!match && ['#time', '#install'].includes(hash)) return null;
  const id = match ? match[2] : hash.slice(1);
  const entry = entries.get(id);
  if (!entry || (match?.[1] === 'start' && entry.group.scope !== 'start')) return null;
  return { scope: entry.group.scope, id };
}

function indexState(scope) {
  if (!indices.has(scope)) indices.set(scope, { query: '', scroll: 0, focus: null });
  return indices.get(scope);
}

function renderIndex() {
  const isGuide = route.scope === 'guide';
  get('library-title').textContent = isGuide ? t('功能总览', 'All features') : t('使用入门', 'Getting started');
  search.placeholder = isGuide ? t('查找功能', 'Find a feature') : t('查找指南', 'Find a guide');
  const query = search.value.trim().toLocaleLowerCase();
  const sections = [];
  let count = 0;
  for (const group of groups.filter(group => group.scope === route.scope)) {
    const matches = group.items.filter(f =>
      [f.id, ...f.title, ...f.summary, terms[f.id] || ''].join(' ').toLocaleLowerCase().includes(query)
    );
    if (!matches.length) continue;
    count += matches.length;
    const section = el('div', 'catalog-group');
    if (isGuide) {
      const heading = el('h2', '', localized(group.name));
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
  get('no-results').hidden = count > 0;
  get('no-results').textContent = t('没有找到匹配项，试试其他关键词。', 'No matches. Try another search.');
  get('search-count').textContent = t('找到 ' + count + ' 项', count + (count === 1 ? ' result' : ' results'));
}

function releaseScene() {
  for(const cleanup of cleanups.splice(0)) cleanup();
}
function renderScene(keepFocus=false) {
  const feature=entries.get(selected).feature;
  if(!states.has(selected)) states.set(selected,{});
  const focusables='button,input,select,textarea,a[href],[tabindex="0"]';
  const active=document.activeElement;
  const oldIndex=keepFocus && mount.contains(active) ? [...mount.querySelectorAll(focusables)].indexOf(active) : -1;
  const id=selected;
  releaseScene();
  mount.replaceChildren();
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
  const { scope, id } = route;
  const isGuide = scope === 'guide';
  const back = get('guide-back');
  const homeHash = homeOrigin ? (homeOrigin.hash || '#top') : (isGuide ? '#all-modules' : '#install');
  back.href = id ? '#' + scope : homeHash;
  get('back-label').textContent = id
    ? (isGuide ? t('返回功能总览', 'All features') : t('返回使用入门', 'Getting started'))
    : t('返回首页', 'Back to overview');
  const heading = id ? 'feature-title' : 'library-title';
  library.setAttribute('aria-labelledby', heading);
  document.querySelector('.skip-link').href = '#' + heading;
  get('guide-directory').hidden = Boolean(id);
  get('feature-detail').hidden = !id;
  if (id) renderDetail(keepFocus);
  else renderIndex();
}

function showLocation(restore = false) {
  const old = route;
  const next = readRoute(location.hash);
  const canonical = next?.id ? detailHash(next.id) : homeAliases[location.hash];
  if (canonical && canonical !== location.hash) history.replaceState(history.state, '', canonical);
  if (renderedHash === location.hash) return;
  renderedHash = location.hash;
  releaseScene();
  route = next;
  selected = next?.id ?? null;
  library.hidden = !next;
  landing.hidden = Boolean(next);
  if (next) {
    const index = indexState(next.scope);
    const returningToIndex = !next.id && (restore || old?.scope === next.scope);
    if (!next.id && !returningToIndex) {
      index.query = ''; index.focus = null; index.scroll = 0;
    }
    search.value = index.query;
    paintLibrary();
    const heading = get(next.id ? 'feature-title' : 'library-title');
    const origin = returningToIndex && index.focus ? list.querySelector('[data-feature="' + index.focus + '"]') : null;
    (origin || heading).focus({ preventScroll: true });
    window.scrollTo(0, returningToIndex ? index.scroll : 0);
  } else {
    document.querySelector('.skip-link').href = '#product';
    const target = get(location.hash.slice(1));
    if (location.hash === '#mic') window.dispatchEvent(new Event('vorsmate-home-shown'));
    if (target) target.scrollIntoView({ block: 'start' });
    else if (old) window.scrollTo(0, homeOrigin?.scroll ?? 0);
    if (old && target) {
      const first = target === document.body ? document.querySelector('.masthead .brand')
        : target.matches('a,button,[tabindex]') ? target : target.querySelector('a,button');
      first?.focus({ preventScroll: true });
    }
  }
  window.dispatchEvent(new Event('vorsmate-route'));
}

function rememberIndex() {
  if (!route || route.id) return;
  const index = indexState(route.scope);
  index.query = search.value;
  index.scroll = window.scrollY;
  const active = document.activeElement?.closest('[data-feature]');
  if (active) index.focus = active.dataset.feature;
}

function navigate(hash, link) {
  if (!route) homeOrigin = { hash: location.hash, scroll: window.scrollY, link };
  rememberIndex();
  if (link?.dataset.feature && route && !route.id) indexState(route.scope).focus = link.dataset.feature;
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
  if (link.id === 'guide-back' && !route?.id && homeOrigin) {
    event.preventDefault();
    const url = new URL(location.href);
    url.hash = homeOrigin.hash;
    history.pushState(null, '', url);
    showLocation();
    window.scrollTo(0, homeOrigin.scroll);
    homeOrigin.link?.focus({ preventScroll: true });
    return;
  }
  if (!readRoute(link.hash) && !(route && (homeAliases[link.hash] || landing.contains(get(link.hash.slice(1))) || link.hash === '#top'))) return;
  event.preventDefault();
  navigate(link.hash, link);
});

search.addEventListener('input', () => {
  indexState(route.scope).query = search.value;
  renderIndex();
});
search.addEventListener('keydown', event => {
  if (event.key === 'Escape' && search.value) {
    event.preventDefault();
    search.value = '';
    indexState(route.scope).query = '';
    renderIndex();
  }
  if (event.key === 'Enter') {
    const first = list.querySelector('a');
    if (first) { event.preventDefault(); navigate(first.hash, first); }
  }
});
get('demo-reset').addEventListener('click', () => { states.delete(selected); renderScene(); });
window.addEventListener('scroll', rememberIndex, { passive: true });
window.addEventListener('hashchange', () => showLocation(true));
window.addEventListener('popstate', () => showLocation(true));
window.addEventListener('vorsmate-language', () => { if (route) paintLibrary(true); });
window.addEventListener('pagehide', releaseScene);
window.addEventListener('pageshow', event => { if (event.persisted && route?.id) renderScene(); });
showLocation();
