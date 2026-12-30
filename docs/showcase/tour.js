const params = new URLSearchParams(location.search);
const preferredLanguage = params.get('lang') || navigator.language;
const english = !preferredLanguage.toLowerCase().startsWith('zh');
const language = document.querySelector('#language');
if (english) {
  document.documentElement.lang = 'en';
  document.title = 'Everything — Liquid Glass file search for Mac';
  for (const el of document.querySelectorAll('[data-en]')) el.textContent = el.dataset.en;
  for (const el of document.querySelectorAll('[data-en-aria]')) el.setAttribute('aria-label', el.dataset.enAria);
  for (const el of document.querySelectorAll('[data-en-alt]')) el.alt = el.dataset.enAlt;
  for (const el of document.querySelectorAll('[data-en-srcset]')) el.srcset = el.dataset.enSrcset;
  for (const el of document.querySelectorAll('[data-en-src]')) el.src = el.dataset.enSrc;
  for (const el of document.querySelectorAll('[data-en-href]')) el.href = el.dataset.enHref;
  language.textContent = '中文';
  language.lang = 'zh-CN';
  language.hreflang = 'zh-CN';
}
function updateLanguageLink() {
  const target = new URL(location.href);
  target.searchParams.set('lang', english ? 'zh' : 'en');
  language.href = target.href;
}
updateLanguageLink();
window.addEventListener('hashchange', updateLanguageLink);

const picker = document.querySelector('#appearance');
const darkImage = document.querySelector('#dark-source');
const system = window.matchMedia('(prefers-color-scheme: dark)');
const chosen = params.get('appearance');
let userSelectedAppearance = chosen === 'dark' || chosen === 'light';
function showAppearance(dark) {
  const theme = dark ? 'dark' : 'light';
  document.documentElement.dataset.theme = theme;
  darkImage.media = dark ? 'all' : 'not all';
  picker.querySelector('input[value="' + theme + '"]').checked = true;
}
showAppearance(userSelectedAppearance ? chosen === 'dark' : system.matches);
picker.hidden = false;
picker.addEventListener('change', event => {
  userSelectedAppearance = true;
  showAppearance(event.target.value === 'dark');
  const url = new URL(location.href);
  url.searchParams.set('appearance', event.target.value);
  history.replaceState(null, '', url);
  updateLanguageLink();
});
system.addEventListener('change', event => {
  if (!userSelectedAppearance) showAppearance(event.matches);
});
