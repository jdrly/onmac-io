import Lenis from 'lenis';

const reduced = matchMedia('(prefers-reduced-motion: reduce)');

if (!reduced.matches) {
  const lenis = new Lenis({
    autoRaf: true,
    lerp: 0.11,
    anchors: { duration: 1.3, easing: (t) => 1 - Math.pow(1 - t, 4) },
    autoToggle: true,
    respectReducedMotion: true,
  });
  reduced.addEventListener('change', (e) => {
    if (e.matches) lenis.destroy();
  });
}
