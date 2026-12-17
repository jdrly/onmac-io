const canvas = document.querySelector<HTMLCanvasElement>('.scene .debris');
const paint = canvas?.getContext('2d');
const scene = canvas?.parentElement;
const image = scene?.querySelector<HTMLImageElement>('img');

if (canvas && paint && scene && image) {
  const motion = window.matchMedia('(prefers-reduced-motion: reduce)');
  let visible = false;
  let handle = 0;
  let last = 0;
  let time = 0;
  let width = 0;
  let height = 0;
  let sourceX = 0;
  let sourceY = 0;
  let scale = 1;

  const poolSprite = document.createElement('canvas');
  poolSprite.width = poolSprite.height = 244;
  const poolCtx = poolSprite.getContext('2d');
  if (poolCtx) {
    const pool = poolCtx.createRadialGradient(122, 122, 0, 122, 122, 122);
    pool.addColorStop(0, '#ffb055');
    pool.addColorStop(0.26, '#ff641c77');
    pool.addColorStop(1, '#ed440000');
    poolCtx.fillStyle = pool;
    poolCtx.fillRect(0, 0, 244, 244);
  }

  const particles = Array.from({ length: 78 }, () => ({
    phase: Math.random(),
    duration: 1.9 + Math.random() * 4.3,
    x: Math.random() - 0.5,
    wind: Math.random() * 130 - 22,
    rise: 60 + Math.random() * 250,
    radius: 0.55 + Math.random() * 1.25,
  }));

  const resize = () => {
    width = scene.clientWidth;
    height = scene.clientHeight;
    if (width <= 0 || height <= 0) return;

    const density = Math.min(window.devicePixelRatio || 1, 1);
    canvas.width = Math.round(width * density);
    canvas.height = Math.round(height * density);
    paint.setTransform(density, 0, 0, density, 0, 0);
    const [x, y] = getComputedStyle(image)
      .objectPosition.split(' ')
      .map((s) => parseFloat(s) / 100);
    scale = Math.max(image.clientWidth / 1478, image.clientHeight / 672);
    sourceX = (image.clientWidth - 1478 * scale) * x + 606 * scale;
    sourceY = image.offsetTop + (image.clientHeight - 672 * scale) * y + 510 * scale;
  };

  const draw = (now: number) => {
    handle = window.requestAnimationFrame(draw);
    if (now - last < 33) return;
    time += Math.min(0.08, (now - last) / 1000);
    last = now;
    paint.clearRect(0, 0, width, height);
    paint.save();
    paint.translate(sourceX, sourceY);
    paint.scale(scale, scale);
    paint.globalAlpha = 0.43 + 0.11 * Math.sin(time * 8) + 0.06 * Math.sin(time * 23);
    paint.drawImage(poolSprite, -122, -122);
    for (const p of particles) {
      const t = (time / p.duration + p.phase) % 1;
      const x = p.x * 128 + t * p.wind + Math.sin(7 * t + time * 2 + p.phase * 13) * t * 28;
      const y = -p.rise * t;
      paint.globalAlpha = 0.92 * Math.sin(t * Math.PI) ** 0.65;
      paint.fillStyle = t < 0.21 ? '#ffe9a8' : '#ffa03a';
      paint.beginPath();
      paint.ellipse(
        x,
        y,
        p.radius * 0.7,
        p.radius * 1.65,
        0.3 * Math.sin(p.phase * 54 + time * 4),
        0,
        Math.PI * 2,
      );
      paint.fill();
    }
    paint.fillStyle = '#ffddb7';
    for (const p of particles) {
      const t = (time / (p.duration * 2) + p.phase) % 1;
      paint.globalAlpha = 0.38 * Math.sin(t * Math.PI);
      const x = p.x * 1478 + 130 + t * 104;
      const y = 120 - p.rise * 1.8 * t + Math.sin(3 * t + p.phase * 30) * 22;
      paint.fillRect(x, y, p.radius, p.radius);
    }
    paint.restore();
  };

  const sync = () => {
    window.cancelAnimationFrame(handle);
    if (visible && !document.hidden && !motion.matches) {
      last = performance.now();
      handle = window.requestAnimationFrame(draw);
    } else {
      paint.clearRect(0, 0, width, height);
    }
  };

  resize();
  new ResizeObserver(resize).observe(image);
  new IntersectionObserver(([entry]) => {
    visible = Boolean(entry?.isIntersecting);
    sync();
  }).observe(scene);
  motion.addEventListener('change', sync);
  document.addEventListener('visibilitychange', sync);
}
