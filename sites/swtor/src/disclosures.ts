const still = matchMedia('(prefers-reduced-motion: reduce)');
const running = new WeakMap<HTMLDetailsElement, Animation[]>();

function toggle(details: HTMLDetailsElement, summary: HTMLElement) {
  const opening = !details.open || details.dataset.motion === 'closing';
  const content = [...details.children].filter((child) => child !== summary);
  const height = details.getBoundingClientRect().height;
  const opacity = details.open && content[0] ? getComputedStyle(content[0]).opacity : '0';
  running.get(details)?.forEach((animation) => animation.cancel());

  details.open = true;
  details.dataset.motion = opening ? 'opening' : 'closing';
  const borders = details.offsetHeight - details.clientHeight;
  const target = (opening ? details : summary).getBoundingClientRect().height + (opening ? 0 : borders);
  const timing = { duration: 340, easing: 'cubic-bezier(0.33, 1, 0.68, 1)', fill: 'forwards' } as const;
  const resize = details.animate({ height: [`${height}px`, `${target}px`] }, timing);
  const animations = [
    resize,
    ...content.map((child) => child.animate({ opacity: [opacity, opening ? '1' : '0'] }, timing)),
  ];
  running.set(details, animations);
  resize.onfinish = () => {
    details.open = opening;
    delete details.dataset.motion;
    animations.forEach((animation) => animation.cancel());
    running.delete(details);
  };
}

document.addEventListener('click', (event) => {
  const summary = (event.target as Element).closest('summary');
  const details = summary?.parentElement;
  if (event.defaultPrevented || !summary || !(details instanceof HTMLDetailsElement)) return;
  if (still.matches || details.closest('.is-still')) return;
  event.preventDefault();
  toggle(details, summary);
});

still.addEventListener('change', () => {
  if (!still.matches) return;
  document.querySelectorAll<HTMLDetailsElement>('details[data-motion]').forEach((details) => {
    running.get(details)?.forEach((animation) => animation.finish());
  });
});
