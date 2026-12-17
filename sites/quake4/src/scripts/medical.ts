const canvas = document.querySelector<HTMLCanvasElement>('.scene .tanks');
const ctx = canvas?.getContext('2d');
const scene = canvas?.parentElement;
const image = scene?.querySelector<HTMLImageElement>('img');

if (canvas && ctx && scene && image) {
  const reduced = window.matchMedia('(prefers-reduced-motion: reduce)');
  const cylinders = [
    { x: 727, y: 350, rx: 35, ry: 81, angle: -0.032 },
    { x: 832, y: 326, rx: 46, ry: 83, angle: -0.087 },
  ];
  const bubbles = Array.from({ length: 42 }, (_, i) => ({
    start: Math.random(),
    offset: Math.random() * 1.7 - 0.85,
    period: 2.1 + Math.random() * 4.6,
    r: 0.65 + Math.random() ** 3 * 2.9,
    wobble: 1 + (i % 6),
  }));

  const glowSprite = document.createElement('canvas');
  glowSprite.width = glowSprite.height = 128;
  const glowCtx = glowSprite.getContext('2d');
  if (glowCtx) {
    const g = glowCtx.createRadialGradient(64, 68.8, 0, 64, 64, 52.8);
    g.addColorStop(0, '#e1fb42');
    g.addColorStop(0.58, '#b4e63377');
    g.addColorStop(1, '#93d92e00');
    glowCtx.fillStyle = g;
    glowCtx.fillRect(0, 0, 128, 128);
  }

  const stripSprite = document.createElement('canvas');
  stripSprite.width = 4;
  stripSprite.height = 26;
  const stripCtx = stripSprite.getContext('2d');
  if (stripCtx) {
    const s = stripCtx.createLinearGradient(0, 0, 0, 26);
    s.addColorStop(0, '#ceff4300');
    s.addColorStop(0.87, '#eaff5377');
    s.addColorStop(1, '#eaff5300');
    stripCtx.fillStyle = s;
    stripCtx.fillRect(0, 0, 4, 26);
  }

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
    for (const { x, y, rx, ry, angle } of cylinders) {
      ctx.save();
      ctx.translate(x, y);
      ctx.rotate(angle);
      ctx.globalAlpha = 0.32 + 0.14 * Math.sin(t * 1.6 + x);
      ctx.drawImage(glowSprite, -2 * rx, -2 * ry, 4 * rx, 4 * ry);
      ctx.beginPath();
      ctx.roundRect(-rx, -ry, 2 * rx, 2 * ry, 12);
      ctx.clip();
      ctx.strokeStyle = '#fcffcb';
      for (const b of bubbles) {
        const p = (b.start + t / b.period + x / 120) % 1;
        const bx = b.offset * (rx - 6) + b.wobble * Math.sin(p * 8 + b.start * 12);
        const by = ry * (1 - 2 * p);
        ctx.globalAlpha = 0.62 * Math.sin(Math.PI * p);
        ctx.lineWidth = b.r * 0.38;
        ctx.beginPath();
        ctx.arc(bx, by, b.r, Math.PI * 0.87, Math.PI * 1.9);
        ctx.stroke();
      }
      const sweep = ((t / 7 + x / 240) % 1) * 4 - 1.3;
      if (sweep < 1.3) {
        const h = ry * sweep;
        ctx.globalAlpha = 0.68;
        ctx.drawImage(stripSprite, -rx, h - 22, 2 * rx, 26);
      }
      ctx.restore();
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
