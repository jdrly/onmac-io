import { useEffect, useRef, useState } from 'react';

export interface MobileDockProps {
  title: string;
  repo: string;
  discord: string;
  games?: string;
  mark?: string;
  sections: [string, string][];
}

export default function MobileDock({
  title,
  repo,
  discord,
  games,
  sections,
  mark = '/art/mark.svg',
}: MobileDockProps) {
  const [open, setOpen] = useState(false);
  const [activeId, setActiveId] = useState<string>('');
  const navRef = useRef<HTMLElement>(null);
  const toggleRef = useRef<HTMLButtonElement>(null);

  useEffect(() => {
    const dismiss = (event: Event) => {
      if (!open) return;
      const target = event.target;
      if (navRef.current && target instanceof Node && !navRef.current.contains(target)) {
        setOpen(false);
      }
    };

    const onKeyDown = (event: KeyboardEvent) => {
      if (event.key === 'Escape' && open) {
        setOpen(false);
        toggleRef.current?.focus({ preventScroll: true });
      }
    };

    const media = window.matchMedia('(max-width:767px)');
    const onMediaChange = () => setOpen(false);
    const onPageShow = (event: PageTransitionEvent) => {
      if (event.persisted) setOpen(false);
    };

    document.addEventListener('pointerdown', dismiss);
    document.addEventListener('focusin', dismiss);
    document.addEventListener('keydown', onKeyDown);
    media.addEventListener('change', onMediaChange);
    window.addEventListener('pageshow', onPageShow);

    return () => {
      document.removeEventListener('pointerdown', dismiss);
      document.removeEventListener('focusin', dismiss);
      document.removeEventListener('keydown', onKeyDown);
      media.removeEventListener('change', onMediaChange);
      window.removeEventListener('pageshow', onPageShow);
    };
  }, [open]);

  useEffect(() => {
    const ids = ['top', ...sections.map(([id]) => id)];
    let pending = false;

    const highlight = () => {
      pending = false;
      const elements = ids.map((id) => document.getElementById(id));
      const edge = Math.min(window.innerHeight * 0.32, 240);
      const bottom =
        window.scrollY + window.innerHeight >= document.documentElement.scrollHeight - 2;
      const hashId = window.location.hash.replace(/^#/, '');
      const targetIndex = ids.indexOf(hashId);
      const targetEl = targetIndex > 0 ? elements[targetIndex] : null;
      const anchored = Boolean(targetEl && targetEl.getBoundingClientRect().top >= -1);

      let currentIndex = -1;
      if (bottom) {
        currentIndex = anchored ? targetIndex : ids.length - 1;
      } else {
        for (let i = elements.length - 1; i >= 0; i--) {
          const el = elements[i];
          if (el && el.getBoundingClientRect().top <= edge) {
            currentIndex = i;
            break;
          }
        }
      }
      setActiveId(currentIndex >= 0 ? ids[currentIndex] : '');
    };

    const schedule = () => {
      if (!pending) {
        pending = true;
        window.requestAnimationFrame(highlight);
      }
    };

    window.addEventListener('scroll', schedule, { passive: true });
    window.addEventListener('resize', schedule);
    window.addEventListener('hashchange', schedule);
    schedule();

    return () => {
      window.removeEventListener('scroll', schedule);
      window.removeEventListener('resize', schedule);
      window.removeEventListener('hashchange', schedule);
    };
  }, [sections]);

  useEffect(() => {
    const fine = window.matchMedia(
      '(hover:hover) and (pointer:fine) and (prefers-reduced-motion:no-preference)',
    );
    const reduced = window.matchMedia('(prefers-reduced-motion:reduce)');

    const ignite = (event: Event) => {
      if (reduced.matches || (event.type === 'pointerenter' && !fine.matches)) return;
      const button = event.currentTarget;
      if (!(button instanceof HTMLElement)) return;
      if (event.type === 'focus' && !button.matches(':focus-visible')) return;
      if (button.querySelector('.spark')) return;

      for (let i = 0; i < 10; i++) {
        const spark = document.createElement('span');
        spark.className = 'spark';
        spark.setAttribute('aria-hidden', 'true');
        const side = i % 2 ? 1 : -1;
        spark.style.left = `${50 + side * (33 + Math.random() * 11)}%`;
        button.append(spark);
        const x = side * (4 + Math.random() * 23);
        const y = 12 + Math.random() * 31;
        const flight = spark.animate(
          [
            { opacity: 0, transform: 'scale(.3)' },
            { opacity: 1, offset: 0.12 },
            {
              opacity: 0,
              transform: `translate(${x}px,${-y}px) rotate(${side * 36}deg) scale(.4)`,
            },
          ],
          { duration: 320 + Math.random() * 340, easing: 'ease-out' },
        );
        flight.onfinish = () => spark.remove();
      }
    };

    const buttons = [...document.querySelectorAll<HTMLElement>('a.hot')];
    for (const button of buttons) {
      button.addEventListener('pointerenter', ignite);
      button.addEventListener('pointerdown', ignite);
      button.addEventListener('focus', ignite);
    }

    const cards = [...document.querySelectorAll<HTMLElement>('.library article')];
    const onCardMove = (event: PointerEvent) => {
      if (!fine.matches) return;
      const card = event.currentTarget;
      if (!(card instanceof HTMLElement)) return;
      const box = card.getBoundingClientRect();
      const x = (event.clientX - box.left) / box.width;
      const y = (event.clientY - box.top) / box.height;
      card.style.setProperty('--beam-x', `${x * 100}%`);
      card.style.setProperty('--beam-y', `${y * 100}%`);
      card.style.setProperty('--pan-x', `${(x - 0.5) * -10}px`);
      card.style.setProperty('--pan-y', `${(y - 0.5) * -8}px`);
    };

    for (const card of cards) {
      card.addEventListener('pointermove', onCardMove);
    }

    return () => {
      for (const button of buttons) {
        button.removeEventListener('pointerenter', ignite);
        button.removeEventListener('pointerdown', ignite);
        button.removeEventListener('focus', ignite);
      }
      for (const card of cards) {
        card.removeEventListener('pointermove', onCardMove);
      }
    };
  }, []);

  return (
    <nav ref={navRef} aria-label="Main">
      <button
        ref={toggleRef}
        type="button"
        className="dock-toggle"
        aria-expanded={open}
        aria-controls="dock-links"
        onClick={() => setOpen((prev) => !prev)}
      >
        <img src={mark} alt="" width={20} height={28} />
        <span>{title}</span>
        <span className="open-label">Menu</span>
        <span className="close-label">Close</span>
        <svg aria-hidden="true" viewBox="0 0 20 20">
          <path d="m4 13 6-6 6 6" />
        </svg>
      </button>

      <div id="dock-links">
        <div className="dock-scroll" data-lenis-prevent>
          <a
            className="brand"
            href="#top"
            aria-label={`${title} home`}
            aria-current={activeId === 'top' ? 'location' : undefined}
            onClick={() => setOpen(false)}
          >
            <img src={mark} alt="" width={19} height={27} />
            <span>{title}</span>
            <span className="mobile-only">Home</span>
          </a>

          {sections.map(([id, label]) => (
            <a
              key={id}
              href={`#${id}`}
              aria-current={activeId === id ? 'location' : undefined}
              onClick={() => setOpen(false)}
            >
              {label}
            </a>
          ))}

          <div className="dock-external">
            {games && (
              <a className="mobile-only" href={games} onClick={() => setOpen(false)}>
                All games{' '}
                <svg aria-hidden="true">
                  <use href="#out" />
                </svg>
              </a>
            )}
            <a className="hub" href="https://onmac.io/" onClick={() => setOpen(false)}>
              onmac.io{' '}
              <svg aria-hidden="true">
                <use href="#out" />
              </svg>
            </a>
            <a
              className={games ? 'source' : 'source mobile-only'}
              href={discord}
              onClick={() => setOpen(false)}
            >
              Discord{' '}
              <svg aria-hidden="true">
                <use href="#out" />
              </svg>
            </a>
            <a
              className="source"
              href={repo}
              aria-label="GitHub"
              onClick={() => setOpen(false)}
            >
              <svg className="github-mark" aria-hidden="true">
                <use href="#github" />
              </svg>
              GitHub{' '}
              <svg aria-hidden="true">
                <use href="#out" />
              </svg>
            </a>
          </div>
        </div>
      </div>
    </nav>
  );
}
