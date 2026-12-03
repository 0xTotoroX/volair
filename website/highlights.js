import { lang, t } from './locale.js';
import { fanReading } from './scenes/system.js';
import { clockParts, dayBounds, instantAtWallTime } from './scenes/information.js';

const get = id => document.getElementById(id);
const modes = document.querySelector('.fan-modes');
let profile = 'balanced';

function renderFan() {
  const { sample, actual } = fanReading('high', profile);
  const speed = actual.toLocaleString(lang === 'en' ? 'en-US' : 'zh-CN');
  get('fan-temperature').textContent = sample.reference + ' °C';
  get('fan-rpm').textContent = speed;
  get('fan-meter').value = actual;
  get('fan-meter').setAttribute('aria-valuetext', speed + ' RPM');
  for (const button of modes.querySelectorAll('button')) {
    button.setAttribute('aria-pressed', String(button.dataset.profile === profile));
  }
}

for (const button of modes.querySelectorAll('button')) {
  button.addEventListener('click', () => {
    profile = button.dataset.profile;
    renderFan();
  });
}
renderFan();
modes.hidden = false;

const localZone = Intl.DateTimeFormat().resolvedOptions().timeZone || 'UTC';
const pacificZone = 'America/Los_Angeles';
const now = Date.now();
const today = clockParts(now, localZone).day;
const daysToFriday = (5 - new Date(today).getUTCDay() + 7) % 7;
const friday = today + daysToFriday * 86400000;
const { start, end } = dayBounds(friday, localZone);
const slider = get('friday-slider');
slider.max = (end - start) / 60000 - 1;
slider.value = (instantAtWallTime(friday, 20 * 60, localZone, now) - start) / 60000;
const clocks = [
  { key: 'local', zone: localZone, label: ['当地', 'Local time'] },
  { key: 'la', zone: pacificZone, label: ['洛杉矶', 'Los Angeles'] }
];
function renderTime() {
  const instant = start + slider.valueAsNumber * 60000;
  const readouts = clocks.map(({ key, zone, label }) => {
    const time = clockParts(instant, zone).time;
    const date = new Intl.DateTimeFormat(lang === 'en' ? 'en-US' : 'zh-CN', {
      timeZone: zone, weekday: 'short', month: 'short', day: 'numeric'
    }).format(instant);
    get('story-' + key + '-time').textContent = time;
    get('story-' + key + '-date').textContent = date;
    return [t(...label), date, time].join(' ');
  });
  slider.setAttribute('aria-valuetext', readouts.join(' · '));
}
slider.addEventListener('input', renderTime);
renderTime();
get('time-example').hidden = false;
window.addEventListener('vorsmate-language', () => { renderFan(); renderTime(); });
