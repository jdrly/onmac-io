export const loopUrl = (id: string) => `https://media.onmac.io/swtor/wallpapers/${id}.mp4`;

export function playLoop(video: HTMLVideoElement, src: string) {
  const still = matchMedia('(prefers-reduced-motion: reduce)');
  const { connection } = navigator as Navigator & { connection?: { saveData?: boolean } };
  const listeners = new AbortController();
  let visible = false;
  let failed = false;

  const unload = () => {
    delete video.dataset.playing;
    video.pause();
    if (!video.hasAttribute('src')) return;
    video.removeAttribute('src');
    video.load();
  };
  const fail = () => {
    failed = true;
    unload();
  };
  const update = () => {
    if (failed || still.matches || connection?.saveData) return unload();
    if (!visible) return video.pause();
    if (!video.hasAttribute('src')) video.src = src;
    video.play().catch((error: DOMException) => {
      if (error.name !== 'AbortError' && !listeners.signal.aborted) fail();
    });
  };
  const observer = new IntersectionObserver((entries) => {
    visible = entries[entries.length - 1].isIntersecting;
    update();
  });

  video.muted = true;
  video.addEventListener('playing', () => { video.dataset.playing = ''; }, { signal: listeners.signal });
  video.addEventListener('error', fail, { signal: listeners.signal });
  still.addEventListener('change', update, { signal: listeners.signal });
  observer.observe(video);

  return () => {
    listeners.abort();
    observer.disconnect();
    unload();
  };
}
