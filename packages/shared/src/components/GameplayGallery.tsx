import { useRef, useState, type KeyboardEvent } from 'react';

export interface GameplayCapture {
  title: string;
  shortLabel?: string;
  alt: string;
  meta?: string;
  video: string;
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
  const [slideIndex, setSlideIndex] = useState(0);
  const currentVideo = useRef<HTMLVideoElement>(null);
  const total = captures.length;

  const goTo = (index: number) => {
    const nextIndex = (index + total) % total;
    if (nextIndex === slideIndex) return;
    currentVideo.current?.pause();
    setSlideIndex(nextIndex);
  };

  const onSliderKeyDown = (event: KeyboardEvent<HTMLElement>) => {
    if (total <= 1 || event.target instanceof HTMLVideoElement) return;
    if (event.key === 'ArrowLeft') {
      event.preventDefault();
      goTo(slideIndex - 1);
    } else if (event.key === 'ArrowRight') {
      event.preventDefault();
      goTo(slideIndex + 1);
    } else if (event.key === 'Home') {
      event.preventDefault();
      goTo(0);
    } else if (event.key === 'End') {
      event.preventDefault();
      goTo(total - 1);
    }
  };

  const renderClip = (capture: GameplayCapture, index: number) => (
    <div key={capture.title} className="clip">
      <video
        ref={index === slideIndex ? currentVideo : null}
        controls
        playsInline
        preload="metadata"
        crossOrigin="anonymous"
        src={`${capture.video}#t=0.001`}
        aria-label={capture.alt}
      />
    </div>
  );

  if (variant === 'game') {
    return (
      <section className="wrap" id="gameplay" aria-labelledby="gameplay-title">
        <h2 id="gameplay-title">{heading}</h2>
        {captures.map(renderClip)}
      </section>
    );
  }

  return (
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
                  {renderClip(capture, index)}
                  <div className="slide-caption">
                    <strong>{capture.title}</strong>
                    <small>{capture.meta ?? '4K · Native'}</small>
                  </div>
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
  );
}
