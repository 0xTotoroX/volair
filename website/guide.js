import { lang, t, localized } from './locale.js';
import { el, button } from './scenes/ui.js';
import information from './scenes/information.js';
import tools from './scenes/tools.js';
import system from './scenes/system.js';
import essentials from './scenes/essentials.js';

const groups = [
  {id:'information',name:['信息','Info'],items:information},
  {id:'tools',name:['工具','Tools'],items:tools},
  {id:'system',name:['系统','System'],items:system},
  {id:'essentials',name:['入门','Essentials'],items:essentials}
];
const entries = new Map(groups.flatMap(group => group.items.map(feature => [feature.id,{feature,group}])));
const icons = {
  time:'clock',weather:'weather',markets:'market',tasks:'check',inputSource:'keys',audioInput:'mic',audioOutput:'sound',
  fan:'fan',quickShutdown:'power',unattendedAuth:'shield',keepAwake:'sun',remote:'remote',translate:'crop',
  windowDrag:'pointer',missionControlClose:'closewindow',coverArchive:'music',openList:'drive',moleCleanup:'clean',
  panel:'window',modules:'list',login:'login',updates:'update',install:'download',about:'info'
};
const aliases = {mic:'audioInput',capture:'translate',clock:'time'};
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
const select = get('feature-select');
const mount = get('scene-mount');
const states = new Map();
const lastChoice = new Map();
let selected = 'audioInput';
let cleanups = [];

function icon(id) {
  const ns = 'http://www.w3.org/2000/svg';
  const svg=document.createElementNS(ns,'svg');
  svg.classList.add('icon');
  svg.setAttribute('aria-hidden','true');
  const use=document.createElementNS(ns,'use');
  use.setAttribute('href','#i-'+(icons[id] || 'info'));svg.append(use);
  return svg;
}
function routeFeature() {
  const id=location.hash.slice(1);
  return entries.has(id) ? id : aliases[id];
}
function matching() {
  const query=search.value.trim().toLocaleLowerCase();
  if (!query) return entries.get(selected).group.items;
  return Array.from(entries.values(),entry=>entry.feature).filter(f=>
    [f.id,...f.title,...f.summary,terms[f.id]||''].join(' ').toLocaleLowerCase().includes(query)
  );
}
function renderNavigation() {
  const current=entries.get(selected).group;
  const groupNav=get('category-nav');
  groupNav.replaceChildren(...groups.map(group=>{
    const control=button(localized(group.name),()=>{
      search.value='';
      navigate(lastChoice.get(group.id)||group.items[0].id);
      groupNav.querySelector('[data-group="'+group.id+'"]')?.focus({preventScroll:true});
    },'category-choice');
    control.dataset.group=group.id;
    control.setAttribute('aria-pressed',String(group===current && !search.value.trim()));
    control.append(el('small','',String(group.items.length)));
    return control;
  }));
  const items=matching();
  list.replaceChildren(); select.replaceChildren();
  for(const item of items) {
    const link=el('a');link.href='#'+item.id;link.dataset.feature=item.id;
    link.append(icon(item.id),el('span','',localized(item.title)));
    if(item.id===selected) link.setAttribute('aria-current','page');
    list.append(link);
    const option=el('option','',localized(item.title));option.value=item.id;select.append(option);
  }
  select.value=selected;
  const hasItems = items.length>0;
  const none=get('no-results');none.hidden=hasItems;
  if(!hasItems) none.textContent=t('没有找到匹配的功能。请换个词，或清空搜索。','No features match. Try another word or clear the search.');
  get('search-count').textContent=t('找到 '+items.length+' 项',items.length===1?'1 feature found':items.length+' features found');
  get('feature-detail').hidden=!hasItems;select.disabled=!hasItems;
  return items;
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
    refresh:()=>{if(selected===id)renderScene(true);},
    onCleanup:fn=>cleanups.push(fn)
  });
  if(oldIndex>=0 && document.activeElement===document.body) {
    const candidate=mount.querySelectorAll(focusables)[oldIndex];
    if(candidate && !candidate.disabled)candidate.focus({preventScroll:true});
  }
}
function renderDetail() {
  const {feature,group}=entries.get(selected);
  get('feature-mark').replaceChildren(icon(feature.id));
  get('feature-detail').dataset.group=group.id;
  const at=group.items.findIndex(item=>item.id===selected);
  const related=[];
  for(const [offset,label] of [[-1,t('上一个','Previous')],[1,t('下一个','Next')]]) {
    const neighbour=group.items[at+offset];
    if(!neighbour)continue;
    const link=el('a',offset<0?'previous':'next');
    link.href='#'+neighbour.id;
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
  renderScene();
}
function choose(id) {
  selected=id;
  lastChoice.set(entries.get(id).group.id,id);
  renderNavigation();renderDetail();
}
function navigate(id, replace=false) {
  if(!entries.has(id))return;
  const url=new URL(location.href);url.hash=id;
  if(url.href!==location.href) {
    if(replace)history.replaceState(null,'',url);
    else history.pushState(null,'',url);
  }
  choose(id);
  window.dispatchEvent(new Event('vorsmate-route'));
}
function scrollToGuide() {
  const target=matchMedia('(max-width: 720px)').matches?'feature-detail':'features';
  get(target).scrollIntoView({block:'start',behavior:'instant'});
}
function showFromLink() {
  const id=routeFeature();
  if(!id)return;
  search.value='';choose(id);
  scrollToGuide();
}
document.addEventListener('click',event=>{
  const a=event.target.closest('a[href^="#"]');
  if(!a || event.defaultPrevented || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey || event.button!==0)return;
  const raw=a.hash.slice(1);const id=entries.has(raw)?raw:aliases[raw];
  if(!id)return;
  event.preventDefault();
  if(!list.contains(a))search.value='';
  const alreadyInside=list.contains(a);
  navigate(id);
  if(!alreadyInside)scrollToGuide();
  get('feature-title').focus({preventScroll:true});
});
select.addEventListener('change',()=>navigate(select.value));
search.addEventListener('input',()=>{
  const items=renderNavigation();
  if(items.length && !items.some(f=>f.id===selected))navigate(items[0].id,true);
});
search.addEventListener('keydown',event=>{
  if(event.key==='Escape' && search.value){search.value='';renderNavigation();}
  if(event.key==='Enter' && matching().length){event.preventDefault();navigate(matching()[0].id);get('feature-title').focus();}
});
get('demo-reset').addEventListener('click',()=>{states.delete(selected);renderScene();});
window.addEventListener('hashchange',showFromLink);
window.addEventListener('popstate',()=>{if(!routeFeature()){search.value='';choose('audioInput');}});
window.addEventListener('vorsmate-language',()=>{renderNavigation();renderDetail();});
window.addEventListener('pagehide',releaseScene);
window.addEventListener('pageshow',event=>{if(event.persisted)renderScene();});
choose('audioInput');
if(routeFeature()) requestAnimationFrame(showFromLink);
