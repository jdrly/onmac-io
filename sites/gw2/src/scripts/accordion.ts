const reduced = matchMedia('(prefers-reduced-motion: reduce)');
const timing: KeyframeAnimationOptions = { duration: 320, easing: 'cubic-bezier(.4, 0, .2, 1)', fill: 'both' };
const clipPath = 'inset(-8px -8px 0)';

for (const details of document.querySelectorAll('details')) {
  const summary = details.querySelector('summary')!;
  const body = summary.nextElementSibling!;
  let animations: Animation[] = [];

  const settle = () => {
    if (details.classList.contains('closing')) details.open = false;
    details.classList.remove('closing');
    for (const animation of animations) animation.cancel();
    animations = [];
  };

  summary.addEventListener('click', (event) => {
    if (reduced.matches) return;
    event.preventDefault();
    const closing = details.open && !details.classList.contains('closing');
    details.classList.toggle('closing', closing);
    details.open = true;

    if (animations.length) {
      for (const animation of animations) animation.reverse();
      return;
    }

    const expanded = details.getBoundingClientRect().height;
    const collapsed = expanded - (body.getBoundingClientRect().bottom - summary.getBoundingClientRect().bottom);
    const heights = [`${collapsed}px`, `${expanded}px`];
    const opacities = [0, 1];
    if (closing) {
      heights.reverse();
      opacities.reverse();
    }
    animations = [
      details.animate({ height: heights, clipPath: [clipPath, clipPath] }, timing),
      body.animate({ opacity: opacities }, timing),
    ];
    animations[0].onfinish = settle;
  });
  reduced.addEventListener('change', settle);
}
