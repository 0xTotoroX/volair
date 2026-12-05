export function el(tag, className = '', text = '') {
  const element = document.createElement(tag);
  if (className) element.className = className;
  if (text !== '') element.textContent = text;
  return element;
}

export function button(label, onClick, className = 'demo-button') {
  const element = el('button', className, label);
  element.type = 'button';
  element.addEventListener('click', onClick);
  return element;
}

export function symbol(name) {
  const ns = 'http://www.w3.org/2000/svg';
  const svg = document.createElementNS(ns, 'svg');
  svg.classList.add('icon');
  svg.setAttribute('aria-hidden', 'true');
  const use = document.createElementNS(ns, 'use');
  use.setAttribute('href', '#i-' + name);
  svg.append(use);
  return svg;
}

const icons = {
  githubContributions:'github',shortcuts:'keys',airBrowser:'drive',airObsidian:'list',time:'clock',weather:'weather',markets:'market',tasks:'tasks',inputSource:'keys',audioInput:'mic',audioOutput:'sound',
  fan:'fan',quickShutdown:'sunset',unattendedAuth:'shield',keepAwake:'sun',remote:'remote',translate:'crop',
  windowDrag:'move',missionControlClose:'closewindow',coverArchive:'music',openList:'drive',moleCleanup:'clean',
  panel:'window',modules:'list',login:'login',updates:'update',install:'download',about:'info'
};

export function featureIcon(id) {
  return symbol(icons[id] ?? 'info');
}
