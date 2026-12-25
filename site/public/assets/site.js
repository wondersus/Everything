const workspace = document.querySelector('#workspace-image');
const workspacePicture = document.querySelector('#workspace-picture');
const workspaceFull = document.querySelector('#workspace-full');
const appearance = document.querySelector('#appearance');
const english = document.documentElement.lang === 'en';
const darkScheme = window.matchMedia('(prefers-color-scheme: dark)');
let appearancePinned = false;

function renderAppearance(dark) {
  const source = dark ? 'workspace-dark' : 'workspace-light';
  workspacePicture.querySelector('source')?.remove();
  workspace.srcset = `assets/${source}.webp 800w, assets/${source}-xl.webp 1520w`;
  workspace.src = `assets/${source}.webp`;
  workspaceFull.href = `assets/${source}-xl.webp`;
  workspace.alt = english
    ? dark
      ? 'The dark Everything window with a glass search field and file inspector'
      : 'The light Everything window with a glass search field and the full file list'
    : dark
      ? 'Everything 深色实窗，显示文稿结果、玻璃搜索框和右侧文件信息'
      : 'Everything 浅色实窗，显示玻璃搜索框、侧栏及全部文件列表';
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

function filterSamples() {
  const search = normalize(query.value.trim());
  const terms = search.split(/\s+/).filter(Boolean);
  let count = 0;
  for (const { row, path, extension } of entries) {
    const matches = terms.every(term => term.startsWith('ext:')
      ? extension !== '' && term.slice(4).split(';').includes(extension)
      : path.includes(term.startsWith('path:') ? term.slice(5) : term));
    row.hidden = !matches;
    if (matches) count += 1;
  }
  empty.hidden = count !== 0;
  status.textContent = count === 1 && panel.dataset.singleStatus
    ? panel.dataset.singleStatus
    : panel.dataset.status.replace('{count}', String(count));
  for (const chip of chips) chip.setAttribute('aria-pressed', String(normalize(chip.dataset.query) === search));
}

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
