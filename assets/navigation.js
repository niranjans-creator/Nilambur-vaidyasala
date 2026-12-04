const menuButton = document.querySelector('.premium-menu');
const siteNavigation = document.getElementById('site-navigation');
if (menuButton && siteNavigation) {
  const setMenu = open => {
    menuButton.setAttribute('aria-expanded', String(open));
    menuButton.setAttribute('aria-label', open ? 'Close navigation' : 'Open navigation');
    siteNavigation.classList.toggle('is-open', open);
  };
  menuButton.addEventListener('click', () => setMenu(menuButton.getAttribute('aria-expanded') !== 'true'));
  siteNavigation.addEventListener('click', event => {
    if (event.target.closest('a')) setMenu(false);
  });
  document.addEventListener('keydown', event => {
    if (event.key === 'Escape' && menuButton.getAttribute('aria-expanded') === 'true') {
      setMenu(false);
      menuButton.focus();
    }
  });
  document.addEventListener('click', event => {
    if (!siteNavigation.contains(event.target) && !menuButton.contains(event.target)) setMenu(false);
  });
  matchMedia('(min-width: 1191px)').addEventListener('change', () => setMenu(false));
}
