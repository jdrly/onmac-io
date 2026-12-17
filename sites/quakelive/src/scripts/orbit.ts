const canvas = document.querySelector<HTMLCanvasElement>('.orbit');
const ctx = canvas?.getContext('2d');
const art = canvas?.previousElementSibling as HTMLImageElement | null;

if (canvas && ctx && art) {
  const reduced = window.matchMedia('(prefers-reduced-motion: reduce)');
  const stars = Array.from({ length: 110 }, () => [
    Math.random(),
    Math.random() * 0.42,
    Math.random() * 6.28,
    Math.random() + 0.45,
  ]);
  let frame = 0;
  let visible = false;
  let w = 0;
  let h = 0;
  let x = 0;
  let y = 0;

  const fit = () => {
    const ratio = Math.min(2, window.devicePixelRatio);
    const scale = Math.max(art.clientWidth / 1493, art.clientHeight / 640);
    w = 1493 * scale;
    h = 640 * scale;
    x = (art.clientWidth - w) * (parseFloat(getComputedStyle(art).objectPosition) / 100);
    y = art.offsetTop;
    canvas.width = canvas.clientWidth * ratio;
    canvas.height = canvas.clientHeight * ratio;
    ctx.setTransform(ratio, 0, 0, ratio, 0, 0);
  };

  const draw = (ms: number) => {
    ctx.clearRect(0, 0, canvas.clientWidth, canvas.clientHeight);
    for (const [u, v, phase, radius] of stars) {
      if (u > 0.622 && u < 0.914) continue;
      ctx.fillStyle = `rgba(200,222,255,${0.31 + 0.3 * Math.sin(ms * 0.0018 + phase)})`;
      ctx.beginPath();
      ctx.arc(x + w * u, y + h * v, radius, 0, Math.PI * 2);
      ctx.fill();
    }
    const t = (ms % 5800) / 1000;
    if (t < 1.15) {
      ctx.save();
      ctx.globalAlpha = Math.min(1, t * 20) * Math.exp(-t * 4);
      ctx.shadowColor = '#69bcff';
      ctx.shadowBlur = 10;
      ctx.strokeStyle = '#c9e8ff';
      ctx.lineWidth = 1.6;
      ctx.beginPath();
      ctx.moveTo(x + w * 0.48, y + h * 0.306);
      ctx.lineTo(x + w * 0.149, y + h * 0.556);
      ctx.stroke();
      ctx.fillStyle = 'white';
      ctx.beginPath();
      ctx.arc(x + w * 0.149, y + h * 0.556, 5 + t * 12, 0, Math.PI * 2);
      ctx.fill();
      ctx.restore();
    }
    frame = window.requestAnimationFrame(draw);
  };

  const sync = () => {
    window.cancelAnimationFrame(frame);
    ctx.clearRect(0, 0, canvas.width, canvas.height);
    if (visible && !document.hidden && !reduced.matches) frame = window.requestAnimationFrame(draw);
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
