const QUAKE_SCENE = {
  rects: {
    rune: [0, 0, 1099, 1593, 868.875, 82, 155.25, 225] as const,
  },
  w: 1440,
  h: 678,
  pad: 11.700000000000001,
};

const scene = document.querySelector<HTMLElement>('.scene');
const canvas = scene?.querySelector<HTMLCanvasElement>('canvas');
const ctx = canvas?.getContext('2d');
const poster = scene?.querySelector<HTMLImageElement>('.poster-art');

if (scene && canvas && ctx && poster) {
  const reduced = window.matchMedia('(prefers-reduced-motion: reduce)');
  const narrow = window.matchMedia('(max-width: 767px)');
  const canAnimate = () => !reduced.matches && !narrow.matches;
  const { rects, w, h, pad } = QUAKE_SCENE;
  const sky = new Image();
  const parts = new Image();
  const heat = new Image();
  const light = document.createElement('canvas');
  const glow = light.getContext('2d');

  if (glow) {
    let time = 0;
    let last = 0;
    let task = 0;
    let visible = true;
    let ready = false;
    let loading = false;
    let density = 0;

    const period = (seconds: number, phase = 0) =>
      Math.sin((time * 2 * Math.PI) / seconds + phase);

    const illuminate = (phase: number) => {
      const [, , , , x, y, width, height] = rects.rune;
      const { width: W, height: H } = light;
      const center = 1.28 - 1.56 * phase;
      const band = glow.createLinearGradient(0, (center - 0.3) * H, 0, (center + 0.3) * H);
      for (const [stop, alpha] of [
        [0, 0.12],
        [0.3, 0.46],
        [0.5, 1],
        [0.72, 0.38],
        [1, 0.12],
      ]) {
        band.addColorStop(stop, `rgba(0,0,0,${alpha})`);
      }
      glow.globalCompositeOperation = 'copy';
      glow.drawImage(heat, 0, 0);
      glow.globalCompositeOperation = 'destination-in';
      glow.fillStyle = band;
      glow.fillRect(0, 0, W, H);
      ctx.globalCompositeOperation = 'lighter';
      ctx.drawImage(light, x - pad, y - pad, width + 2 * pad, height + 2 * pad);
    };

    const draw = () => {
      const [, , , , x, y, width, height] = rects.rune;
      const margin = pad + 7;
      ctx.clearRect(x - margin, y - margin, width + 2 * margin, height + 2 * margin);
      const phase = (time / 5.8 + 0.15) % 1;
      ctx.save();
      ctx.translate(0, 4.5 * period(5.8) + 0.6 * period(3.1));
      ctx.drawImage(parts, ...rects.rune);
      illuminate(phase);
      ctx.restore();
    };

    const resize = () => {
      if (!ready || !canAnimate()) return;
      density = window.devicePixelRatio;
      const scale =
        Math.max(canvas.clientWidth / w, canvas.clientHeight / h) * Math.max(1.5, density);
      canvas.width = Math.min(sky.naturalWidth, Math.ceil(w * scale));
      canvas.height = Math.min(sky.naturalHeight, Math.ceil(h * scale));
      ctx.setTransform(canvas.width / w, 0, 0, canvas.height / h, 0, 0);
      ctx.imageSmoothingQuality = 'high';
      draw();
    };

    const frame = (now: number) => {
      if (!canAnimate()) {
        sync();
        return;
      }
      task = window.requestAnimationFrame(frame);
      if (now - last < 32) return;
      if (density !== window.devicePixelRatio) {
        resize();
        return;
      }
      if (last) time += Math.min(now - last, 80) / 1000;
      last = now;
      draw();
    };

    const sync = () => {
      window.cancelAnimationFrame(task);
      last = 0;
      const active = ready && canAnimate();
      if (canvas.hidden && active) {
        canvas.hidden = false;
        resize();
      }
      poster.hidden = active;
      canvas.hidden = sky.hidden = !active;
      if (active && !document.hidden && visible) task = window.requestAnimationFrame(frame);
    };

    new ResizeObserver(resize).observe(scene);
    document.addEventListener('visibilitychange', sync);
    new IntersectionObserver(([entry]) => {
      visible = Boolean(entry?.isIntersecting);
      sync();
    }).observe(scene);

    const prepare = async () => {
      if (ready || loading || !canAnimate()) return;
      loading = true;
      sky.src = '/art/bridge-4k.webp';
      parts.src = '/art/rune-iron.webp';
      try {
        heat.src = '/art/rune-light.webp';
        await Promise.all([sky.decode(), parts.decode(), heat.decode()]);
        light.width = heat.naturalWidth;
        light.height = heat.naturalHeight;
        sky.alt = '';
        canvas.before(sky);
        ready = true;
        sync();
      } catch {
      } finally {
        loading = false;
      }
    };

    const onMediaChange = () => {
      if (!ready && canAnimate()) void prepare();
      sync();
    };
    reduced.addEventListener('change', onMediaChange);
    narrow.addEventListener('change', onMediaChange);
    void prepare();
  }
}
