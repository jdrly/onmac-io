import { useState } from 'react';
import { QUAKE_GAMES, getQuakeInstallPaths, type QuakeId } from '../quake-catalog.ts';

export interface QuakeInstallProps {
  game?: QuakeId;
}

export default function QuakeInstall({ game = 'quake1' }: QuakeInstallProps) {
  const paths = getQuakeInstallPaths(game);
  const [selectedKey, setSelectedKey] = useState(paths[0].key);
  const { title, operatingSystem } = QUAKE_GAMES[game];

  return (
    <section id="install" className="wrap" aria-labelledby="install-title">
      <div id="setup">
        <div className="source-heading">
          <h2 id="install-title">Install {title}</h2>
          <div className="sources" role="group" aria-label="Installation guide">
            {paths.map(({ key, label }) => (
              <button
                key={key}
                type="button"
                aria-pressed={selectedKey === key}
                aria-controls={`guide-${key}`}
                onClick={() => setSelectedKey(key)}
              >
                {label}
              </button>
            ))}
          </div>
        </div>

        {paths.map(({ key, label, needs, steps }, index) => (
          <div
            key={key}
            id={`guide-${key}`}
            className="source-guide"
            aria-label={`${label} installation`}
            role="region"
            hidden={selectedKey !== key}
          >
            <div className="requirements">
              <h3>Requirements</h3>
              <ul>
                <li>
                  <svg viewBox="0 0 24 24" aria-hidden="true">
                    <rect x="5" y="5" width="14" height="14" rx="2" />
                    <path d="M9 9h6v6H9zM9 2v3m6-3v3M9 19v3m6-3v3M2 9h3m-3 6h3M19 9h3m-3 6h3" />
                  </svg>
                  <span>Apple silicon Mac</span>
                </li>
                <li>
                  <svg viewBox="0 0 24 24" aria-hidden="true">
                    <rect x="2" y="3" width="20" height="14" rx="2" />
                    <path d="M8 21h8m-4-4v4" />
                  </svg>
                  <span>{operatingSystem}</span>
                </li>
                <li>
                  <svg aria-hidden="true">
                    <use href="#save" />
                  </svg>
                  <span>
                    {index === 0 ? (
                      <>
                        <a href="https://store.steampowered.com/about/">Steam for Mac</a>, signed in
                      </>
                    ) : (
                      needs[0]
                    )}
                  </span>
                </li>
                <li>
                  <svg viewBox="0 0 24 24" aria-hidden="true">
                    <path d="M4 4v16M8 4v16m4-14v14m3-16 5 16" />
                  </svg>
                  <span>{needs[1]}</span>
                </li>
              </ul>
            </div>

            <ol className="install-steps" role="list">
              {steps.map(([heading, text]) => (
                <li key={heading}>
                  <h3>{heading}</h3>
                  <p>{text}</p>
                </li>
              ))}
            </ol>
          </div>
        ))}
      </div>
    </section>
  );
}
