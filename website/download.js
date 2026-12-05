// INPUT: Mac download links and the public GitHub Latest release.
// OUTPUT: The published Mac disk image, or its official release page.
// POS: Download links in the masthead, hero and footer.
// PROTOCOL: Keep website/AGENTS.md in sync when these links change.

async function latestInstaller(releasePage) {
  const response = await fetch('https://api.github.com/repos' + releasePage.pathname, {
    headers: { Accept: 'application/vnd.github+json' },
    credentials: 'omit',
    cache: 'no-store',
    signal: AbortSignal.timeout(3500)
  });
  if (!response.ok) return releasePage.href;

  const release = await response.json();
  if (release.draft || release.prerelease || !release.tag_name || !Array.isArray(release.assets)) return releasePage.href;
  const version = release.tag_name.replace(/^v/i, '');
  for (const product of ['Volair', 'Vorsmate']) {
    const name = product + '-' + version + '.dmg';
    const url = new URL('download/' + encodeURIComponent(release.tag_name) + '/' + encodeURIComponent(name), releasePage);
    if (release.assets.some(asset => asset.state === 'uploaded' && asset.name === name && asset.browser_download_url === url.href)) {
      return url.href;
    }
  }
  return releasePage.href;
}

let resolving = false;
async function downloadForMac(event) {
  if (event.defaultPrevented || event.button !== 0 || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
  event.preventDefault();
  if (resolving) return;

  const link = event.currentTarget;
  const pageAtClick = location.href;
  let destination = link.href;
  resolving = true;
  link.setAttribute('aria-busy', 'true');
  try {
    destination = await latestInstaller(new URL(link.href));
  } catch {
    // The same release page works when the API is unreachable.
  } finally {
    resolving = false;
    link.removeAttribute('aria-busy');
  }
  if (location.href === pageAtClick) location.assign(destination);
}

for (const link of document.querySelectorAll('[data-mac-download]')) {
  link.addEventListener('click', downloadForMac);
}
