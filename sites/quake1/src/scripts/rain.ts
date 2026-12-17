interface RainDrop {
  x: number;
  y: number;
  speed: number;
  length: number;
  weight: number;
  opacity: number;
  drift: number;
}

const scene = document.querySelector<HTMLElement>('.scene');
const layers = scene
  ? [...scene.querySelectorAll<HTMLCanvasElement>('canvas.rain')]
      .map((canvas) => ({
        canvas,
        ctx: canvas.getContext('2d'),
        drops: [] as RainDrop[],
      }))
      .filter((layer): layer is { canvas: HTMLCanvasElement; ctx: CanvasRenderingContext2D; drops: RainDrop[] } =>
        Boolean(layer.ctx),
      )
  : [];

if (scene && layers.length > 0) {
  const reduced = window.matchMedia('(prefers-reduced-motion: reduce)');
  let visible = false;
  let frame = 0;
  let last = 0;
  let width = 0;
  let height = 0;

  const resize = () => {
    width = scene.clientWidth;
    height = scene.clientHeight;
    const density = Math.min(window.devicePixelRatio, 1.5, 2304 / Math.max(1, width));
    const count = Math.min(1150, Math.ceil((width * height) / 1450));
    const scale = Math.max(0.68, Math.min(1.3, height / 660));
    for (const { canvas, ctx, drops } of layers) {
      canvas.width = Math.round(width * density);
      canvas.height = Math.round(height * density);
      ctx.setTransform(density, 0, 0, density, 0, 0);
      ctx.strokeStyle = '#d6e5f4';
      ctx.lineCap = 'round';
      drops.length = 0;
    }
    for (let i = 0; i < count; i++) {
      const depth = Math.random() ** 2;
      const speed = (320 + depth * 680) * scale;
      const target = depth > 0.68 ? layers[layers.length - 1] : layers[0];
      target.drops.push({
        x: Math.random() * width,
        y: Math.random() * height,
        speed,
        length: speed * (0.014 + Math.random() * 0.013),
        weight: (0.58 + depth * 0.72) * scale,
        opacity: (0.095 + 0.15 * Math.random()) * (1 - depth * 0.28),
        drift: Math.random() * 0.05,
      });
    }
  };

  const draw = (now: number) => {
    frame = window.requestAnimationFrame(draw);
    if (now - last < 1000 / 62) return;
    const dt = last ? Math.min(0.05, (now - last) / 1000) : 0;
    last = now;
    const wind = -0.16 + 0.035 * Math.sin(now * 0.00083) + 0.014 * Math.sin(now * 0.002);
    for (const { ctx, drops } of layers) {
      ctx.clearRect(0, 0, width, height);
      for (const drop of drops) {
        const slope = wind + drop.drift;
        drop.y += drop.speed * dt;
        drop.x += slope * drop.speed * dt;
        if (drop.y > height + drop.length) {
          drop.y -= height + drop.length;
          drop.x = Math.random() * width;
        }
        if (drop.x < -drop.length) drop.x += width + drop.length;
        ctx.globalAlpha = drop.opacity;
        ctx.lineWidth = drop.weight;
        ctx.beginPath();
        ctx.moveTo(drop.x, drop.y);
        ctx.lineTo(drop.x - slope * drop.length, drop.y - drop.length);
        ctx.stroke();
      }
    }
  };

  const sync = () => {
    window.cancelAnimationFrame(frame);
    if (reduced.matches) {
      for (const { ctx } of layers) ctx.clearRect(0, 0, width, height);
    } else if (visible && !document.hidden) {
      last = 0;
      frame = window.requestAnimationFrame(draw);
    }
  };

  resize();
  new ResizeObserver(resize).observe(scene);
  new IntersectionObserver(([entry]) => {
    visible = Boolean(entry?.isIntersecting);
    sync();
  }).observe(scene);
  reduced.addEventListener('change', sync);
  document.addEventListener('visibilitychange', sync);
}
