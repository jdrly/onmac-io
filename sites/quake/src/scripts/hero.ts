const QUAKE_SCENE = {
  rune: { x: 868.875, y: 82, width: 155.25, height: 225 },
  w: 1440,
  h: 678,
  pad: 11.7,
  margin: 18.7,
};

const scene = document.querySelector<HTMLElement>('.scene');
const canvas = scene?.querySelector<HTMLCanvasElement>('canvas');
const ctx = canvas?.getContext('2d');
const poster = scene?.querySelector<HTMLImageElement>('.poster-art');

if (scene && canvas && ctx && poster) {
  const reduced = window.matchMedia('(prefers-reduced-motion: reduce)');
  const narrow = window.matchMedia('(max-width: 767px)');
  const canAnimate = () => !reduced.matches && !narrow.matches;
  const { rune, w, h, pad, margin } = QUAKE_SCENE;
  const boxX = rune.x - margin;
  const boxY = rune.y - margin;
  const boxW = rune.width + 2 * margin;
  const boxH = rune.height + 2 * margin;
  const glowW = rune.width + 2 * pad;
  const glowH = rune.height + 2 * pad;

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

    const pickBridgeSrc = () => {
      const target = Math.max(scene.clientWidth, 1) * Math.min(window.devicePixelRatio || 1, 2);
      if (target <= 1280) return '/art/bridge-1280.webp';
      if (target <= 1920) return '/art/bridge-1920.webp';
      return '/art/bridge-2560.webp';
    };

    const period = (seconds: number, phase = 0) =>
      Math.sin((time * 2 * Math.PI) / seconds + phase);

    const illuminate = (phase: number) => {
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
      glow.drawImage(heat, 0, 0, W, H);
      glow.globalCompositeOperation = 'destination-in';
      glow.fillStyle = band;
      glow.fillRect(0, 0, W, H);
      ctx.globalCompositeOperation = 'lighter';
      ctx.drawImage(light, margin - pad, margin - pad, glowW, glowH);
    };

    const draw = () => {
      ctx.clearRect(0, 0, boxW, boxH);
      const phase = (time / 5.8 + 0.15) % 1;
      ctx.save();
      ctx.translate(0, 4.5 * period(5.8) + 0.6 * period(3.1));
      ctx.drawImage(
        parts,
        0,
        0,
        parts.naturalWidth,
        parts.naturalHeight,
        margin,
        margin,
        rune.width,
        rune.height,
      );
      illuminate(phase);
      ctx.restore();
    };

    const resize = () => {
      if (!ready || !canAnimate()) return;
      density = Math.min(window.devicePixelRatio || 1, 1.5);
      const sceneW = scene.clientWidth;
      const sceneH = scene.clientHeight;
      if (sceneW <= 0 || sceneH <= 0) return;

      const [posX = 0.66, posY = 0.5] = getComputedStyle(sky)
        .objectPosition.split(' ')
        .map((s) => parseFloat(s) / 100);
      const coverScale = Math.max(sceneW / w, sceneH / h);
      const offsetX = (sceneW - w * coverScale) * posX;
      const offsetY = (sceneH - h * coverScale) * posY;

      const cssLeft = offsetX + boxX * coverScale;
      const cssTop = offsetY + boxY * coverScale;
      const cssWidth = boxW * coverScale;
      const cssHeight = boxH * coverScale;

      canvas.style.left = `${cssLeft}px`;
      canvas.style.top = `${cssTop}px`;
      canvas.style.width = `${cssWidth}px`;
      canvas.style.height = `${cssHeight}px`;

      canvas.width = Math.max(1, Math.ceil(cssWidth * density));
      canvas.height = Math.max(1, Math.ceil(cssHeight * density));
      ctx.setTransform(canvas.width / boxW, 0, 0, canvas.height / boxH, 0, 0);
      ctx.imageSmoothingQuality = 'high';

      light.width = Math.max(1, Math.min(heat.naturalWidth, Math.ceil(glowW * coverScale * density)));
      light.height = Math.max(1, Math.min(heat.naturalHeight, Math.ceil(glowH * coverScale * density)));
      draw();
    };

    const frame = (now: number) => {
      if (!canAnimate()) {
        sync();
        return;
      }
      task = window.requestAnimationFrame(frame);
      if (now - last < 33) return;
      if (density !== Math.min(window.devicePixelRatio || 1, 1.5)) {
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
      sky.src = pickBridgeSrc();
      parts.src = '/art/rune-iron.webp';
      heat.src = '/art/rune-light.webp';
      try {
        await Promise.all([sky.decode(), parts.decode(), heat.decode()]);
        sky.alt = '';
        sky.width = sky.naturalWidth;
        sky.height = sky.naturalHeight;
        canvas.classList.add('rune-layer');
        canvas.before(sky);
        ready = true;
        sync();
      } catch {
      } finally {
        loading = false;
      }
    };

    const schedulePrepare = () => {
      if (ready || loading || !canAnimate()) return;
      const run = () => {
        void prepare();
      };
      const defer = () => {
        if (typeof window.requestIdleCallback === 'function') {
          window.requestIdleCallback(run, { timeout: 1000 });
        } else {
          setTimeout(run, 120);
        }
      };
      if (document.readyState === 'complete') {
        defer();
      } else {
        window.addEventListener('load', defer, { once: true });
      }
    };

    const onMediaChange = () => {
      if (!ready && canAnimate()) schedulePrepare();
      sync();
    };
    reduced.addEventListener('change', onMediaChange);
    narrow.addEventListener('change', onMediaChange);
    schedulePrepare();
  }
}
