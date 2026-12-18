import { useEffect, useRef, useState, type KeyboardEvent } from 'react';

export interface GameplayCapture {
  title: string;
  shortLabel?: string;
  poster: string;
  alt: string;
  ariaLabel: string;
  meta?: string;
  video?: string;
  width?: number;
  height?: number;
}

export interface GameplayGalleryProps {
  variant: 'hub' | 'game';
  heading: string;
  captures: GameplayCapture[];
}

export default function GameplayGallery({
  variant,
  heading,
  captures,
}: GameplayGalleryProps) {
  const [active, setActive] = useState<GameplayCapture | null>(null);
  const [slideIndex, setSlideIndex] = useState(0);
  const dialogRef = useRef<HTMLDialogElement>(null);
  const clipRefs = useRef<(HTMLButtonElement | null)[]>([]);
  const pendingFocusIndex = useRef<number | null>(null);
  const total = captures.length;

  useEffect(() => {
    const dialog = dialogRef.current;
    if (!dialog) return;

    if (active) {
      if (!dialog.open) dialog.showModal();
    } else if (dialog.open) {
      dialog.close();
    }
  }, [active]);

  useEffect(() => {
    const target = pendingFocusIndex.current;
    if (target === null) return;
    pendingFocusIndex.current = null;
    clipRefs.current[target]?.focus({ preventScroll: true });
  }, [slideIndex]);

  const closeViewer = () => setActive(null);
  const goTo = (index: number, focusClip = false) => {
    const nextIndex = ((index % total) + total) % total;
    if (focusClip) {
      if (nextIndex === slideIndex) {
        clipRefs.current[nextIndex]?.focus({ preventScroll: true });
      } else {
        pendingFocusIndex.current = nextIndex;
      }
    }
    setSlideIndex(nextIndex);
  };

  const onSliderKeyDown = (event: KeyboardEvent<HTMLElement>) => {
    if (total <= 1) return;
    if (event.key === 'ArrowLeft') {
      event.preventDefault();
      goTo(slideIndex - 1, true);
    } else if (event.key === 'ArrowRight') {
      event.preventDefault();
      goTo(slideIndex + 1, true);
    } else if (event.key === 'Home') {
      event.preventDefault();
      goTo(0, true);
    } else if (event.key === 'End') {
      event.preventDefault();
      goTo(total - 1, true);
    }
  };

  const renderClipButton = (capture: GameplayCapture, isCurrent: boolean, index: number) => (
    <button
      key={capture.title}
      ref={(el) => {
        clipRefs.current[index] = el;
      }}
      type="button"
      className="clip"
      data-video={capture.video || ''}
      aria-label={capture.ariaLabel}
      tabIndex={isCurrent ? 0 : -1}
      onClick={() => setActive(capture)}
    >
      <span className="poster">
        <img
          loading="lazy"
          decoding="async"
          src={capture.poster}
          alt={capture.alt}
          width={capture.width}
          height={capture.height}
        />
        <svg aria-hidden="true">
          <use href={capture.video ? '#play' : '#expand'} />
        </svg>
      </span>
      {variant === 'hub' && (
        <span className="slide-caption">
          <strong>{capture.title}</strong>
          <small>
            {capture.meta ?? '4K · Native'}
            {!capture.video && (
              <>
                {' '}
                <b>·</b> Clip coming soon
              </>
            )}
          </small>
        </span>
      )}
    </button>
  );

  return (
    <>
      {variant === 'hub' ? (
        <section id="gameplay" aria-labelledby="gameplay-title">
          <div
            className="wrap gameplay-slider"
            role="region"
            aria-roledescription="carousel"
            aria-label="Gameplay showcase"
            onKeyDown={onSliderKeyDown}
          >
            <div className="section-title gameplay-header">
              <h2 id="gameplay-title">{heading}</h2>
              {total > 1 && (
                <div className="slider-controls">
                  <span className="slider-count" aria-live="polite" aria-atomic="true">
                    {String(slideIndex + 1).padStart(2, '0')} / {String(total).padStart(2, '0')}
                  </span>
                  <button
                    type="button"
                    className="slider-arrow"
                    aria-label="Previous gameplay video"
                    onClick={() => goTo(slideIndex - 1)}
                  >
                    <svg viewBox="0 0 24 24" aria-hidden="true">
                      <path d="m15 18-6-6 6-6" />
                    </svg>
                  </button>
                  <button
                    type="button"
                    className="slider-arrow"
                    aria-label="Next gameplay video"
                    onClick={() => goTo(slideIndex + 1)}
                  >
                    <svg viewBox="0 0 24 24" aria-hidden="true">
                      <path d="m9 18 6-6-6-6" />
                    </svg>
                  </button>
                </div>
              )}
            </div>

            <div className="slider-viewport">
              <div
                className="slider-track"
                style={{ transform: `translate3d(-${slideIndex * 100}%, 0, 0)` }}
              >
                {captures.map((capture, index) => {
                  const isCurrent = index === slideIndex;
                  return (
                    <div
                      key={capture.title}
                      className="slider-slide"
                      role="group"
                      aria-roledescription="slide"
                      aria-label={`${index + 1} of ${total}: ${capture.title}`}
                      aria-hidden={!isCurrent}
                      inert={!isCurrent}
                    >
                      {renderClipButton(capture, isCurrent, index)}
                    </div>
                  );
                })}
              </div>
            </div>

            {total > 1 && (
              <div className="slider-indicators" role="group" aria-label="Choose gameplay slide">
                {captures.map((capture, index) => {
                  const isCurrent = index === slideIndex;
                  return (
                    <button
                      key={capture.title}
                      type="button"
                      className="slider-indicator"
                      aria-pressed={isCurrent}
                      aria-label={`Show ${capture.title} (${index + 1} of ${total})`}
                      onClick={() => goTo(index)}
                    >
                      <span className="indicator-full">{capture.title}</span>
                      <span className="indicator-short" aria-hidden="true">
                        {capture.shortLabel ?? String(index + 1)}
                      </span>
                    </button>
                  );
                })}
              </div>
            )}
          </div>
        </section>
      ) : (
        <section className="wrap" id="gameplay" aria-labelledby="gameplay-title">
          <h2 id="gameplay-title">{heading}</h2>
          {captures.map((capture, index) => renderClipButton(capture, true, index))}
        </section>
      )}

      <dialog
        ref={dialogRef}
        data-lenis-prevent
        aria-labelledby="viewer-label"
        onClose={closeViewer}
        onClick={(event) => {
          if (event.target === dialogRef.current) closeViewer();
        }}
      >
        <form method="dialog" className="flex items-center justify-between">
          <strong id="viewer-label">{active?.alt ?? ''}</strong>
          <button type="submit" className="size-11 text-3xl" aria-label="Close">
            ×
          </button>
        </form>
        <div id="media">
          {active &&
            (active.video ? (
              <video
                controls
                autoPlay
                playsInline
                preload="metadata"
                crossOrigin="anonymous"
                src={active.video}
                poster={active.poster}
              />
            ) : (
              <img
                loading="eager"
                decoding="async"
                src={active.poster}
                alt={active.alt}
                width={active.width}
                height={active.height}
              />
            ))}
        </div>
      </dialog>
    </>
  );
}
