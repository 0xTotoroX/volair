const storeKey = 'vorsmate-web-language';
const links = [...document.querySelectorAll('.languages [data-language]')];
const translatedAttributes = [
  ['data-en-label', 'aria-label'], ['data-en-title', 'title'],
  ['data-en-placeholder', 'placeholder'], ['data-en-alt', 'alt']
];
const labels = [...document.querySelectorAll('[data-en]')].map(node => [node, node.textContent]);
const attributes = translatedAttributes.flatMap(([english, name]) =>
  [...document.querySelectorAll('[' + english + ']')].map(node => ({
    node, name, zh: node.getAttribute(name), en: node.getAttribute(english)
  }))
);
const description = document.querySelector('meta[name="description"]');
const originalDescription = description.content;

function preferredLanguage() {
  const explicit = new URL(location.href).searchParams.get('lang');
  if (explicit === 'en' || explicit === 'zh') return explicit;
  try {
    const saved = localStorage.getItem(storeKey);
    if (saved === 'en' || saved === 'zh') return saved;
  } catch { /* Explicit language links also work without browser storage. */ }
  return /^zh\b/i.test(navigator.languages?.[0] || navigator.language) ? 'zh' : 'en';
}

export let lang = preferredLanguage();
export const t = (zh, en) => lang === 'en' ? en : zh;
export const localized = pair => t(...pair);

function updateLanguage() {
  lang = preferredLanguage();
  document.documentElement.lang = t('zh-CN', 'en');
  document.title = t('Vorsmate · 原生 Mac 菜单栏工具', 'Vorsmate · Native Mac menu bar tools');
  description.content = t(originalDescription,
    'Manage devices and tools from your Mac menu bar. Try microphone locking, time zone comparison, screenshot translation and the full feature guide.');
  for (const [node, chinese] of labels) node.textContent = t(chinese, node.dataset.en);
  for (const {node, name, zh, en} of attributes) node.setAttribute(name, t(zh, en));
}
function updateLinks() {
  for (const link of links) {
    const url = new URL(location.href);
    url.searchParams.set('lang', link.dataset.language);
    link.href = url.href;
    link.hidden = link.dataset.language === lang;
  }
}
for (const link of links) {
  link.addEventListener('click', event => {
    if (event.metaKey || event.ctrlKey || event.altKey || event.shiftKey) return;
    event.preventDefault();
    const next = link.dataset.language;
    const hadFocus = document.activeElement === link;
    if (link.href !== location.href) history.pushState(null, '', link.href);
    try { localStorage.setItem(storeKey, next); } catch {}
    updateLanguage();
    updateLinks();
    window.dispatchEvent(new Event('vorsmate-language'));
    if (hadFocus) links.find(option => !option.hidden)?.focus({preventScroll: true});
  });
}
window.addEventListener('hashchange', updateLinks);
window.addEventListener('vorsmate-route', updateLinks);
window.addEventListener('popstate', () => {
  const preferred = preferredLanguage();
  if (preferred !== lang) {
    updateLanguage();
    window.dispatchEvent(new Event('vorsmate-language'));
  }
  updateLinks();
});
updateLanguage();
updateLinks();
