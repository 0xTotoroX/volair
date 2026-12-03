import { t } from './locale.js';
import { el } from './scenes/ui.js';

const panel = document.getElementById('hero-panel');
const wing = document.getElementById('hero-wing');
const cable = document.getElementById('hero-cable');
const rows = document.getElementById('hero-rows');
const tabs = [...document.querySelectorAll('[data-hero-group]')];
const groups = ['information','tools','system'];
let group = 'system';
let connected = true;
let open = true;

function clock(zone) {
  return new Intl.DateTimeFormat('en-GB', {hour:'2-digit',minute:'2-digit',hourCycle:'h23',timeZone:zone}).format(Date.now());
}
function row(id, icon, name, detail, tone) {
  const link = el('a','peek-row');
  link.href = '#' + id;
  const glyph = document.createElementNS('http://www.w3.org/2000/svg','svg');
  glyph.setAttribute('class','icon peek-icon '+tone);
  glyph.setAttribute('aria-hidden','true');
  const use = document.createElementNS(glyph.namespaceURI,'use');
  use.setAttribute('href','#i-'+icon);
  glyph.append(use);
  link.append(glyph,el('strong','',name),el('span','peek-value',detail),el('span','peek-chevron','›'));
  return link;
}
function render() {
  wing.setAttribute('aria-expanded', String(open));
  wing.setAttribute('aria-label',open ? t('收起示例面板','Close the sample panel') : t('打开示例面板','Open the sample panel'));
  panel.hidden = !open;
  document.getElementById('hero-caption').textContent = open
    ? t('点面板里的功能，打开对应演示。','Choose a row in the panel to try its demo.')
    : t('点菜单栏的展翼图标，再次打开面板。','Select the wing in the menu bar to reopen the panel.');
  cable.hidden = !open || group !== 'system';
  cable.textContent = connected ? t('模拟断开外麦','Disconnect sample mic') : t('模拟重连外麦','Reconnect sample mic');
  tabs.forEach(tab => {
    const selected = tab.dataset.heroGroup === group;
    tab.id = 'peek-tab-' + tab.dataset.heroGroup;
    tab.setAttribute('aria-selected',String(selected));
    tab.tabIndex = selected ? 0 : -1;
    if (selected) rows.setAttribute('aria-labelledby',tab.id);
  });
  const data = {
    information: [
      ['time','clock',t('时间对照','Clocks'),clock()+' / '+clock('America/Los_Angeles'),'amber'],
      ['weather','weather',t('天气','Weather'),t('海边 · 18°','Coast · 18°'),'blue'],
      ['tasks','check',t('待办','Tasks'),t('2 项','2 open'),'green']
    ],
    tools: [
      ['translate','crop',t('截图','Capture'),'⌥ ⇧ A','blue'],
      ['windowDrag','pointer',t('窗口拖动','Window drag'),'⌥','green'],
      ['openList','drive',t('网盘','Cloud drives'),t('已挂载','Mounted'),'amber']
    ],
    system: [
      ['inputSource','keys',t('输入法','Input source'),t('简体拼音','Pinyin'),'blue'],
      ['audioInput','mic',t('麦克风','Microphone'),connected?t('USB 麦克风','USB mic'):t('内置麦克风','Built-in mic'),'green'],
      ['audioOutput','sound',t('播放设备','Playback'),t('内置扬声器','Mac speakers'),'amber']
    ]
  };
  rows.replaceChildren(...data[group].map(item => row(...item)));
  const note = document.getElementById('hero-readback');
  note.hidden = group !== 'system';
  note.textContent = connected ? t('已锁定 USB 麦克风','USB microphone locked') : t('等外麦重连 · 暂用内置麦克风','Waiting for USB · using the built-in mic');
}
wing.addEventListener('click',()=>{ open = !open; render(); });
cable.addEventListener('click',()=>{ connected = !connected; render(); });
tabs.forEach((tab,i) => {
  tab.addEventListener('click',()=>{ group=groups[i]; render(); });
  tab.addEventListener('keydown',event=>{
    if (!['ArrowLeft','ArrowRight','Home','End'].includes(event.key)) return;
    event.preventDefault();
    const n=event.key==='Home'?0:event.key==='End'?2:(i+(event.key==='ArrowLeft'?2:1))%3;
    group=groups[n]; render(); tabs[n].focus();
  });
});
window.addEventListener('vorsmate-language',render);
document.addEventListener('visibilitychange',()=>{ if (!document.hidden) render(); });
render();
