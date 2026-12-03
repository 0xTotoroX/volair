(() => {
  const key = 'vorsmate-web-appearance';
  const system = matchMedia('(prefers-color-scheme: dark)');
  const palette = document.getElementById('dark-palette');
  const media = {system: system.media, light: 'not all', dark: 'all'};
  const themeColors = document.querySelectorAll('meta[name="theme-color"]');

  function savedAppearance() {
    try {
      const saved = localStorage.getItem(key);
      if (saved === 'light' || saved === 'dark') return saved;
    } catch { /* The selector still works when storage is unavailable. */ }
    return 'system';
  }

  let preference = savedAppearance();

  function apply() {
    const dark = preference === 'dark' || (preference === 'system' && system.matches);
    document.documentElement.dataset.theme = dark ? 'dark' : 'light';
    palette.media = media[preference];
    for (const meta of themeColors) meta.content = dark ? '#151515' : '#ffffff';
  }

  apply();
  document.addEventListener('DOMContentLoaded', () => {
    const select = document.getElementById('appearance');
    select.value = preference;
    select.addEventListener('change', () => {
      preference = select.value;
      apply();
      try {
        if (preference === 'system') localStorage.removeItem(key);
        else localStorage.setItem(key, preference);
      } catch { /* Keep using the in-page selection. */ }
    });
    window.addEventListener('storage', event => {
      if (event.key !== key && event.key !== null) return;
      preference = savedAppearance();
      select.value = preference;
      apply();
    });
  });
  system.addEventListener('change', apply);
})();
