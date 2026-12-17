const canvas = document.querySelector<HTMLCanvasElement>('.scene .furnace');
const ctx = canvas?.getContext('2d');
const scene = canvas?.parentElement;
const image = scene?.querySelector<HTMLImageElement>('img');

if (canvas && ctx && scene && image) {
  const reduced = window.matchMedia('(prefers-reduced-motion: reduce)');
  const lights: [number, number, number][] = [
    [492, 412, 62],
    [515, 246, 64],
    [666, 399, 48],
    [817, 398, 49],
    [1450, 419, 73],
  ];

  const brush = (color: string) => {
    const tile = document.createElement('canvas');
    tile.width = tile.height = 128;
    const c = tile.getContext('2d');
    if (c) {
      const g = c.createRadialGradient(64, 64, 0, 64, 64, 64);
      g.addColorStop(0, color);
      g.addColorStop(1, 'transparent');
      c.fillStyle = g;
      c.fillRect(0, 0, 128, 128);
    }
    return tile;
  };

  const fire = brush('#ff7415');
  const mist = brush('#ebe5d7');
  let visible = false;
  let handle = 0;
  let last = 0;
  let t = 0;
  let cw = 0;
  let ch = 0;
  let left = 0;
  let top = 0;
  let scale = 1;

  const fit = () => {
    const density = Math.min(window.devicePixelRatio || 1, 1);
    cw = Math.round(scene.clientWidth * density);
    ch = Math.round(scene.clientHeight * density);
    if (cw <= 0 || ch <= 0) return;

    canvas.width = cw;
    canvas.height = ch;
    const [x, y] = getComputedStyle(image)
      .objectPosition.split(' ')
      .map((s) => parseFloat(s) / 100);
    scale = Math.max(image.clientWidth / 1478, image.clientHeight / 672) * density;
    left = (image.clientWidth * density - 1478 * scale) * x;
    top = image.offsetTop * density + (image.clientHeight * density - 672 * scale) * y;
  };

  const draw = (now: number) => {
    handle = window.requestAnimationFrame(draw);
    if (now - last < 33) return;
    t += Math.min(0.08, (now - last) / 1000);
    last = now;
    ctx.clearRect(0, 0, cw, ch);
    ctx.save();
    ctx.setTransform(scale, 0, 0, scale, left, top);
    for (const [x, y, r] of lights) {
      ctx.globalAlpha = 0.44 + 0.13 * Math.sin(t * 9 + x) + 0.085 * Math.sin(t * 19 + y);
      ctx.drawImage(fire, x - r, y - r * 1.3, 2 * r, 2.4 * r);
    }
    ctx.save();
    ctx.translate(747, 574);
    ctx.rotate(0.32);
    ctx.globalAlpha = 0.46 + 0.14 * Math.sin(t * 2.7) + 0.06 * Math.sin(t * 5);
    ctx.drawImage(fire, -170, -78, 340, 156);
    ctx.restore();
    ctx.translate(1060, 232);
    ctx.globalAlpha = 0.58 + 0.24 * Math.cos(t * 2);
    ctx.drawImage(fire, -12, -12, 24, 24);
    for (let i = 0; i < 32; i++) {
      const p = (t * 0.42 + i / 32) % 1;
      const r = 3 + 21 * p;
      const x = -45 * p + Math.sin(8 * p - 3 * t) * p * 13;
      ctx.globalAlpha = 0.09 * (1 - p);
      ctx.drawImage(mist, x - r, -101 * p - r, 2 * r, 2 * r);
    }
    ctx.restore();
  };

  const sync = () => {
    window.cancelAnimationFrame(handle);
    if (visible && !reduced.matches && !document.hidden) {
      last = performance.now();
      handle = window.requestAnimationFrame(draw);
    } else {
      ctx.clearRect(0, 0, cw, ch);
    }
  };

  new ResizeObserver(fit).observe(image);
  new IntersectionObserver(([entry]) => {
    visible = Boolean(entry?.isIntersecting);
    sync();
  }).observe(scene);
  reduced.addEventListener('change', sync);
  document.addEventListener('visibilitychange', sync);
  fit();
}
