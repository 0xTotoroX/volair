const storeKey = 'vorsmate-web-language';
const handle = document.querySelector('.languages');
const links = [...handle.querySelectorAll('[data-language]')];
const staticLabels = [...document.querySelectorAll('[data-en], [data-en-label], [data-en-placeholder]')].map(node => ({
  node, text: node.textContent, aria: node.getAttribute('aria-label'), placeholder: node.getAttribute('placeholder')
}));

function preferredLanguage() {
  const explicit = new URL(location.href).searchParams.get('lang');
  if (explicit === 'en' || explicit === 'zh') return explicit;
  try {
    const saved = localStorage.getItem(storeKey);
    if (saved === 'en' || saved === 'zh') return saved;
  } catch { /* Browsing without site storage still supports the language links. */ }
  return /^zh\b/i.test(navigator.languages?.[0] || navigator.language) ? 'zh' : 'en';
}

export let lang = preferredLanguage();
export const t = (zh, en) => lang === 'en' ? en : zh;
export const localized = pair => t(...pair);

function updateLanguage() {
  lang = preferredLanguage();
  document.documentElement.lang = t('zh-CN', 'en');
  document.title = t('Vorsmate · Mac 菜单栏工具与交互指南', 'Vorsmate · Mac menu bar tools and interactive guides');
  document.querySelector('meta[name="description"]').content = t(
    '在网页里试用 Vorsmate 的 18 个 Mac 菜单栏模块，并查看中文或英文的上手步骤。',
    'Try all 18 Vorsmate menu bar modules for Mac, with hands-on demos and setup guides in English and Chinese.'
  );
  for (const {node, text, aria, placeholder} of staticLabels) {
    if (node.hasAttribute('data-en')) node.textContent = t(text, node.dataset.en);
    if (aria !== null) node.setAttribute('aria-label', t(aria, node.dataset.enLabel || aria));
    if (placeholder !== null) node.placeholder = t(placeholder, node.dataset.enPlaceholder || placeholder);
  }
}
function updateLinks() {
  for (const link of links) {
    const url = new URL(location.href);
    url.searchParams.set('lang', link.dataset.language);
    link.href = url.href;
    if (link.dataset.language === lang) link.setAttribute('aria-current', 'true');
    else link.removeAttribute('aria-current');
  }
}
links.forEach(link => link.addEventListener('click', event => {
  if (event.metaKey || event.ctrlKey || event.altKey || event.shiftKey) return;
  event.preventDefault();
  const next = link.dataset.language;
  const target = new URL(location.href);
  target.searchParams.set('lang', next);
  if (target.href !== location.href) history.pushState(null, '', target);
  try { localStorage.setItem(storeKey, next); } catch {}
  updateLanguage();
  updateLinks();
  window.dispatchEvent(new Event('vorsmate-language'));
}));
window.addEventListener('hashchange', updateLinks);
window.addEventListener('vorsmate-route', updateLinks);
window.addEventListener('popstate', () => {
  const old = lang;
  updateLanguage();
  updateLinks();
  if (old !== lang) window.dispatchEvent(new Event('vorsmate-language'));
});
updateLanguage();
updateLinks();
