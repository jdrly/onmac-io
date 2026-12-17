interface RainDrop {
  x: number;
  y: number;
  speed: number;
  length: number;
  drift: number;
}

interface RainBucket {
  opacity: number;
  weight: number;
  drops: RainDrop[];
}

const scene = document.querySelector<HTMLElement>('.scene');
const canvas = scene?.querySelector<HTMLCanvasElement>('canvas.rain');
const ctx = canvas?.getContext('2d');

if (scene && canvas && ctx) {
  const reduced = window.matchMedia('(prefers-reduced-motion: reduce)');
  const bucketSpecs = [
    { opacity: 0.11, weight: 0.62, depthMin: 0, depthMax: 0.34, masked: true },
    { opacity: 0.16, weight: 0.78, depthMin: 0.34, depthMax: 0.68, masked: true },
    { opacity: 0.14, weight: 0.96, depthMin: 0.68, depthMax: 0.85, masked: false },
    { opacity: 0.21, weight: 1.2, depthMin: 0.85, depthMax: 1, masked: false },
  ];
  const buckets: RainBucket[] = bucketSpecs.map((spec) => ({
    opacity: spec.opacity,
    weight: spec.weight,
    drops: [],
  }));

  let visible = false;
  let frame = 0;
  let last = 0;
  let width = 0;
  let height = 0;

  const spawnX = (masked: boolean) => {
    let x = Math.random() * width;
    if (masked && width >= 768 && x > width * 0.54 && x < width * 0.92 && Math.random() > 0.18) {
      x = Math.random() * width * 0.54;
    }
    return x;
  };

  const resize = () => {
    width = scene.clientWidth;
    height = scene.clientHeight;
    if (width <= 0 || height <= 0) return;

    const density = Math.min(window.devicePixelRatio || 1, 1);
    const count = Math.min(720, Math.ceil((width * height) / 1800));
    const scale = Math.max(0.68, Math.min(1.3, height / 660));

    canvas.width = Math.round(width * density);
    canvas.height = Math.round(height * density);
    ctx.setTransform(density, 0, 0, density, 0, 0);
    ctx.strokeStyle = '#d6e5f4';
    ctx.lineCap = 'round';

    for (let i = 0; i < buckets.length; i++) {
      buckets[i].weight = bucketSpecs[i].weight * scale;
      buckets[i].drops.length = 0;
    }

    for (let i = 0; i < count; i++) {
      const depth = Math.random() ** 2;
      const bucketIndex =
        depth < 0.34 ? 0 : depth < 0.68 ? 1 : depth < 0.85 ? 2 : 3;
      const spec = bucketSpecs[bucketIndex];
      const speed = (320 + depth * 680) * scale;
      buckets[bucketIndex].drops.push({
        x: spawnX(spec.masked),
        y: Math.random() * height,
        speed,
        length: speed * (0.014 + Math.random() * 0.013),
        drift: Math.random() * 0.05,
      });
    }
  };

  const draw = (now: number) => {
    frame = window.requestAnimationFrame(draw);
    if (now - last < 33) return;
    const dt = last ? Math.min(0.06, (now - last) / 1000) : 0;
    last = now;
    const wind = -0.16 + 0.035 * Math.sin(now * 0.00083) + 0.014 * Math.sin(now * 0.002);

    ctx.clearRect(0, 0, width, height);
    for (let b = 0; b < buckets.length; b++) {
      const bucket = buckets[b];
      const masked = bucketSpecs[b].masked;
      ctx.globalAlpha = bucket.opacity;
      ctx.lineWidth = bucket.weight;
      ctx.beginPath();
      for (const drop of bucket.drops) {
        const slope = wind + drop.drift;
        drop.y += drop.speed * dt;
        drop.x += slope * drop.speed * dt;
        if (drop.y > height + drop.length) {
          drop.y -= height + drop.length;
          drop.x = spawnX(masked);
        }
        if (drop.x < -drop.length) drop.x += width + drop.length;
        ctx.moveTo(drop.x, drop.y);
        ctx.lineTo(drop.x - slope * drop.length, drop.y - drop.length);
      }
      ctx.stroke();
    }
  };

  const sync = () => {
    window.cancelAnimationFrame(frame);
    if (reduced.matches) {
      ctx.clearRect(0, 0, width, height);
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
