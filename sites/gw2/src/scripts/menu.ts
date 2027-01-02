const toggle = document.querySelector<HTMLButtonElement>('#menu-toggle')!;
const menu = document.querySelector<HTMLElement>('#mobile-menu')!;

function setOpen(open: boolean) {
  toggle.setAttribute('aria-expanded', String(open));
  toggle.setAttribute('aria-label', open ? 'Close menu' : 'Open menu');
  menu.hidden = !open;
}

toggle.addEventListener('click', () => setOpen(Boolean(menu.hidden)));
menu.addEventListener('click', (event) => {
  if ((event.target as Element).closest('a')) setOpen(false);
});
document.addEventListener('click', (event) => {
  const target = event.target as Node;
  if (!menu.contains(target) && !toggle.contains(target)) setOpen(false);
});
document.addEventListener('keydown', (event) => {
  if (event.key !== 'Escape' || menu.hidden) return;
  setOpen(false);
  toggle.focus();
});
matchMedia('(min-width: 1000px)').addEventListener('change', () => setOpen(false));
