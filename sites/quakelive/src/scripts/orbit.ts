const canvas = document.querySelector<HTMLCanvasElement>('.orbit');
const ctx = canvas?.getContext('2d');
const art = canvas?.previousElementSibling as HTMLImageElement | null;

if (canvas && ctx && art) {
  const reduced = window.matchMedia('(prefers-reduced-motion: reduce)');
  const stars = Array.from({ length: 110 }, () => ({
    u: Math.random(),
    v: Math.random() * 0.42,
    phase: Math.random() * 6.28,
    radius: Math.random() + 0.45,
    sx: 0,
    sy: 0,
  })).filter((s) => !(s.u > 0.622 && s.u < 0.914));

  const flareSprite = document.createElement('canvas');
  flareSprite.width = flareSprite.height = 96;
  const flareCtx = flareSprite.getContext('2d');
  if (flareCtx) {
    const g = flareCtx.createRadialGradient(48, 48, 0, 48, 48, 48);
    g.addColorStop(0, '#ffffff');
    g.addColorStop(0.28, '#e8f6ff');
    g.addColorStop(0.55, '#69bcff99');
    g.addColorStop(1, '#69bcff00');
    flareCtx.fillStyle = g;
    flareCtx.fillRect(0, 0, 96, 96);
  }

  let frame = 0;
  let last = 0;
  let visible = false;
  let cw = 0;
  let ch = 0;
  let beamX0 = 0;
  let beamY0 = 0;
  let beamX1 = 0;
  let beamY1 = 0;

  const fit = () => {
    const ratio = Math.min(window.devicePixelRatio || 1, 1);
    const scale = Math.max(art.clientWidth / 1493, art.clientHeight / 640);
    const w = 1493 * scale;
    const h = 640 * scale;
    const x = (art.clientWidth - w) * (parseFloat(getComputedStyle(art).objectPosition) / 100);
    const y = art.offsetTop;

    cw = canvas.clientWidth;
    ch = canvas.clientHeight;
    if (cw <= 0 || ch <= 0) return;

    canvas.width = Math.round(cw * ratio);
    canvas.height = Math.round(ch * ratio);
    ctx.setTransform(ratio, 0, 0, ratio, 0, 0);

    for (const s of stars) {
      s.sx = x + w * s.u;
      s.sy = y + h * s.v;
    }
    beamX0 = x + w * 0.48;
    beamY0 = y + h * 0.306;
    beamX1 = x + w * 0.149;
    beamY1 = y + h * 0.556;
  };

  const starAlphas = [0.18, 0.38, 0.58];

  const draw = (ms: number) => {
    frame = window.requestAnimationFrame(draw);
    if (ms - last < 33) return;
    last = ms;

    ctx.clearRect(0, 0, cw, ch);
    ctx.fillStyle = '#c8deff';
    for (let bucket = 0; bucket < 3; bucket++) {
      ctx.globalAlpha = starAlphas[bucket];
      ctx.beginPath();
      for (const s of stars) {
        const val = 0.5 + 0.5 * Math.sin(ms * 0.0018 + s.phase);
        const idx = val < 0.33 ? 0 : val < 0.67 ? 1 : 2;
        if (idx !== bucket) continue;
        ctx.moveTo(s.sx + s.radius, s.sy);
        ctx.arc(s.sx, s.sy, s.radius, 0, Math.PI * 2);
      }
      ctx.fill();
    }

    const t = (ms % 5800) / 1000;
    if (t < 1.15) {
      const alpha = Math.min(1, t * 20) * Math.exp(-t * 4);
      ctx.save();
      ctx.lineCap = 'round';
      ctx.globalAlpha = alpha * 0.24;
      ctx.strokeStyle = '#69bcff';
      ctx.lineWidth = 10;
      ctx.beginPath();
      ctx.moveTo(beamX0, beamY0);
      ctx.lineTo(beamX1, beamY1);
      ctx.stroke();

      ctx.globalAlpha = alpha * 0.5;
      ctx.lineWidth = 4.5;
      ctx.stroke();

      ctx.globalAlpha = alpha;
      ctx.strokeStyle = '#c9e8ff';
      ctx.lineWidth = 1.6;
      ctx.stroke();

      const flareR = (5 + t * 12) * 2.4;
      ctx.drawImage(flareSprite, beamX1 - flareR, beamY1 - flareR, flareR * 2, flareR * 2);
      ctx.restore();
    }
  };

  const sync = () => {
    window.cancelAnimationFrame(frame);
    ctx.clearRect(0, 0, cw, ch);
    if (visible && !document.hidden && !reduced.matches) {
      last = 0;
      frame = window.requestAnimationFrame(draw);
    }
  };

  fit();
  new ResizeObserver(fit).observe(art);
  new IntersectionObserver(([entry]) => {
    visible = Boolean(entry?.isIntersecting);
    sync();
  }).observe(canvas);
  reduced.addEventListener('change', sync);
  document.addEventListener('visibilitychange', sync);
}
