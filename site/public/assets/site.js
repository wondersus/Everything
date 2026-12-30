const workspace = document.querySelector('#workspace-image');
const workspacePicture = document.querySelector('#workspace-picture');
const workspaceFull = document.querySelector('#workspace-full');
const appearance = document.querySelector('#appearance');
const english = document.documentElement.lang === 'en';
const darkScheme = window.matchMedia('(prefers-color-scheme: dark)');
let appearancePinned = false;

function renderAppearance(dark) {
  const source = (english ? 'workspace-' : 'workspace-zh-') + (dark ? 'dark' : 'light');
  workspacePicture.querySelector('source')?.remove();
  workspace.srcset = `assets/${source}.webp 800w, assets/${source}-xl.webp 1520w`;
  workspace.src = `assets/${source}.webp`;
  workspaceFull.href = `assets/${source}-xl.webp`;
  workspace.alt = english
    ? dark
      ? 'The dark Everything window with a glass search field and file inspector'
      : 'The light Everything window with a glass search field and the full file list'
    : dark
      ? '奶找深色实窗，侧栏选中了「文稿」，右侧列出文稿搜索结果'
      : '奶找浅色实窗，显示玻璃搜索框、侧栏及全部文件列表';
  const input = appearance.querySelector(`input[value="${dark ? 'dark' : 'light'}"]`);
  if (input) input.checked = true;
}

appearance.hidden = false;
renderAppearance(darkScheme.matches);
appearance.addEventListener('change', event => {
  appearancePinned = true;
  renderAppearance(event.target.value === 'dark');
});
darkScheme.addEventListener('change', event => {
  if (!appearancePinned) renderAppearance(event.matches);
});

const panel = document.querySelector('#try-panel');
const query = document.querySelector('#try-query');
const rows = Array.from(document.querySelector('#try-results').children);
const chips = Array.from(panel.querySelectorAll('[data-query]'));
const fuzzy = document.querySelector('#try-fuzzy');
const example = panel.querySelector('[data-fuzzy-query]');
const ordinaryExample = example.dataset.query;
const status = document.querySelector('#try-status');
const empty = document.querySelector('#try-empty');

function normalize(text) {
  return text.normalize('NFD').replace(/\p{M}/gu, '').toLowerCase().replace(/\\/g, '/');
}

const entries = rows.map(row => ({
  row,
  path: normalize(row.dataset.path),
  extension: row.dataset.extension
}));

function matchesSample(term, path, extension, ordered) {
  if (term.startsWith('ext:')) return extension !== '' && term.slice(4).split(';').includes(extension);
  if (term.startsWith('path:')) return path.includes(term.slice(5));
  if (!ordered || term.includes('/')) return path.includes(term);
  const name = path.slice(path.lastIndexOf('/') + 1);
  if (term.startsWith('"') && term.endsWith('"')) return name.includes(term.slice(1, -1));
  let start = 0;
  for (const char of term) {
    const index = name.indexOf(char, start);
    if (index === -1) return false;
    start = index + char.length;
  }
  return true;
}

function filterSamples() {
  const search = normalize(query.value.trim());
  const terms = search.split(/\s+/).filter(Boolean);
  const ordered = fuzzy.getAttribute('aria-pressed') === 'true';
  let count = 0;
  for (const { row, path, extension } of entries) {
    const matches = terms.every(term => matchesSample(term, path, extension, ordered));
    row.hidden = !matches;
    if (matches) count += 1;
  }
  empty.hidden = count !== 0;
  status.textContent = count === 1 && panel.dataset.singleStatus
    ? panel.dataset.singleStatus
    : panel.dataset.status.replace('{count}', String(count));
  for (const chip of chips) chip.setAttribute('aria-pressed', String(normalize(chip.dataset.query) === search));
}

fuzzy.addEventListener('click', () => {
  const enabled = fuzzy.getAttribute('aria-pressed') !== 'true';
  fuzzy.setAttribute('aria-pressed', String(enabled));
  example.dataset.query = enabled ? example.dataset.fuzzyQuery : ordinaryExample;
  example.textContent = example.dataset.query;
  filterSamples();
});

query.addEventListener('input', event => {
  if (!event.isComposing) filterSamples();
});
query.addEventListener('compositionend', filterSamples);
query.addEventListener('keydown', event => {
  if (event.key === 'Escape' && !event.isComposing && query.value) {
    event.preventDefault();
    query.value = '';
    filterSamples();
  }
});
for (const chip of chips) {
  chip.addEventListener('click', () => {
    query.value = chip.dataset.query;
    filterSamples();
    query.focus({ preventScroll: true });
  });
}
document.querySelector('#try-controls').hidden = false;
filterSamples();

const film = document.querySelector('#film-media');
const preview = film.querySelector('a');
const video = film.querySelector('video');
preview.addEventListener('click', event => {
  if (event.altKey || event.ctrlKey || event.metaKey || event.shiftKey) return;
  event.preventDefault();
  video.src = preview.href;
  video.hidden = false;
  preview.hidden = true;
  video.focus({ preventScroll: true });
  video.play().catch(() => {});
});
video.addEventListener('error', () => {
  video.hidden = true;
  preview.hidden = false;
  preview.focus({ preventScroll: true });
});

const reduceMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches;

const header = document.querySelector('.page-header');
const updateHeader = () => header.classList.toggle('scrolled', window.scrollY > 8);
updateHeader();
window.addEventListener('scroll', updateHeader, { passive: true });

if (!reduceMotion) {
  if ('IntersectionObserver' in window) {
    const observer = new IntersectionObserver(entries => {
      for (const entry of entries) {
        if (entry.isIntersecting) {
          entry.target.classList.add('in');
          observer.unobserve(entry.target);
        }
      }
    }, { rootMargin: '0px 0px -8% 0px', threshold: 0.08 });

    const targets = document.querySelectorAll(
      '.section-copy, .try-panel, .film-media, .questions details, .download-inner, .highlights li, .grammar-card, .shortcut-head, .key-group, .setup-steps li, .perf-copy, .perf-stat, .perf-card'
    );
    for (const target of targets) {
      if (target.getBoundingClientRect().top > window.innerHeight * 0.92) {
        target.classList.add('reveal');
        observer.observe(target);
      }
    }
  }
}
