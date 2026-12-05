import { lang, t } from './locale.js';
import { micDemo } from './scenes/system.js';
import tools from './scenes/tools.js';

const get = id => document.getElementById(id);
const length = get('session-length');
const toggle = get('session-toggle');
const advance = get('session-advance');
const morning = 9 * 60;
let now = morning;
let start = morning;
let phase = 'off';
let requestOutcome = null;

function clock(minutes) {
  const hours = Math.floor(minutes / 60) % 24;
  return String(hours).padStart(2, '0') + ':' + String(minutes % 60).padStart(2, '0');
}
function renderSession() {
  const on = phase === 'on';
  const manual = length.value === 'none';
  const status = {
    off: ['未开启', 'Off'], on: ['进行中', 'Active'],
    ended: ['已手动关闭', 'Ended manually'], expired: ['已到期', 'Expired']
  };
  get('session-demo').dataset.phase = phase;
  get('session-status').textContent = t(...status[phase]);
  const beginning = phase === 'off' ? now : start;
  get('session-start-label').textContent = phase === 'off' ? t('模拟开始', 'Sample start') : t('开始', 'Started');
  get('session-start').textContent = clock(beginning);
  const end = get('session-end');
  end.classList.toggle('manual', manual && phase !== 'ended');
  if (phase === 'ended' || phase === 'expired') {
    get('session-end-label').textContent = t('结束', 'Ended');
    end.textContent = clock(now);
  } else if (manual) {
    get('session-end-label').textContent = t('结束方式', 'Ends');
    end.textContent = t('手动关闭', 'Manually');
  } else {
    get('session-end-label').textContent = t('截止', 'Deadline');
    end.textContent = clock(beginning + Number(length.value));
  }
  const result = get('session-result');
  if (requestOutcome === null) result.textContent = '';
  else result.textContent = requestOutcome === 'handled'
    ? t('示例请求已由会话自动处理。', 'The session handled the sample request.')
    : t('会话已关闭，示例请求等待本人确认。', 'The session is off. The sample request needs your approval.');
  length.disabled = on;
  toggle.textContent = on ? t('关闭会话', 'End session') : t('模拟开启', 'Start demo session');
  advance.hidden = !on || manual;
}
length.addEventListener('change', () => { phase = 'off'; requestOutcome = null; renderSession(); });
get('session-request').addEventListener('click', () => {
  requestOutcome = phase === 'on' ? 'handled' : 'manual';
  renderSession();
});
toggle.addEventListener('click', () => {
  requestOutcome = null;
  if (phase === 'on') phase = 'ended';
  else { start = now; phase = 'on'; }
  renderSession();
});
advance.addEventListener('click', () => {
  requestOutcome = null;
  now = start + Number(length.value);
  phase = 'expired';
  renderSession();
  toggle.focus({ preventScroll: true });
});
renderSession();

const mount = get('priority-demo');
const state = { mode: 'auto' };
let disposeMic;
function renderMic() {
  disposeMic?.();
  mount.replaceChildren();
  micDemo({ mount, state, lang, t, onCleanup(fn) { disposeMic = fn; } });
}
renderMic();
window.addEventListener('vorsmate-language', () => { renderSession(); renderMic(); });

const remoteSample = { key: 'ok', gesture: 'double' };
let remoteCleanups = [];
function renderRemoteSample() {
  remoteCleanups.splice(0).forEach(fn => fn());
  const mount = get('remote-demo');
  mount.replaceChildren();
  tools.find(item => item.id === 'remote').render({
    mount, state: remoteSample, compact: true, lang, t,
    onCleanup: fn => remoteCleanups.push(fn),
  });
}
renderRemoteSample();
window.addEventListener('vorsmate-language', renderRemoteSample);
