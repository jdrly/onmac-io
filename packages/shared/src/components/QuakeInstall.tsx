import { useState } from 'react';
import type { QuakeId } from '../quake-catalog.ts';

export interface QuakeInstallProps {
  game?: QuakeId;
}

interface InstallPath {
  key: string;
  label: string;
  needs: [string, string];
  steps: [string, string][];
}

const TITLES: Record<QuakeId, string> = {
  quake1: 'Quake',
  quake2: 'Quake II',
  quake3: 'Quake III Arena',
  quake4: 'Quake 4',
  quakelive: 'Quake Live',
};

const INSTALL_STEP: [string, string] = [
  'Install the app',
  'Open the DMG. Drag the app to Applications, then launch it.',
];

function pathsFor(game: QuakeId): InstallPath[] {
  const sequel = game === 'quake2';
  const steamPath: InstallPath = {
    key: 'steam',
    label: 'Steam',
    needs: ['Steam for Mac, signed in', 'Game in your Steam library'],
    steps: [
      INSTALL_STEP,
      [
        'Copy the command',
        'In the launcher, click “Download via macOS Steam” to copy the command.',
      ],
      [
        'Download the game',
        'In the Steam console, press ⌘V, then Return to start the download.',
      ],
      [
        'Start playing',
        sequel
          ? 'The launcher imports the original game files. Click Play.'
          : 'The launcher imports the files automatically. Click Play.',
      ],
    ],
  };

  if (game === 'quakelive') {
    return [
      steamPath,
      {
        key: 'folder',
        label: 'Own files',
        needs: ['Quake Live game files', 'Steam for online play'],
        steps: [
          INSTALL_STEP,
          ['Choose a source', 'Select “Existing Quake Live folder” in the launcher.'],
          ['Find your files', 'Choose the game folder, baseq3 or pak00.pk3.'],
          ['Start playing', 'Click Import & Play. The original files stay in place.'],
        ],
      },
    ];
  }

  if (game === 'quake4') {
    return [
      steamPath,
      {
        key: 'folder',
        label: 'Own files',
        needs: ['Quake 4 game folder', 'Retail q4base files'],
        steps: [
          INSTALL_STEP,
          ['Choose a source', 'Select “Existing Quake 4 folder” and click Choose.'],
          ['Find your files', 'Select your Quake 4 folder, q4base or pak001.pk4.'],
          [
            'Start playing',
            'When the launcher says your game files are ready, click Play.',
          ],
        ],
      },
    ];
  }

  if (game === 'quake3') {
    return [
      steamPath,
      {
        key: 'folder',
        label: 'Own files',
        needs: ['Quake III Arena folder', 'baseq3 with pak0.pk3 to pak8.pk3'],
        steps: [
          INSTALL_STEP,
          ['Choose a source', 'Select “Existing Quake III Arena folder” in the launcher.'],
          ['Find your files', 'Choose the game folder, baseq3 or pak0.pk3.'],
          ['Start playing', 'Click Import & Play. Your original files stay in place.'],
        ],
      },
      {
        key: 'mods',
        label: 'Mods',
        needs: ['Quake III Arena installed', 'Internet connection'],
        steps: [
          ['Open the launcher', 'Find Install mod in the Quake III Arena launcher.'],
          ['Pick a mod', 'Choose CPMA, OSP or DeFRaG from the list.'],
          ['Get the files', 'Click Download and wait for the install to finish.'],
          ['Start playing', 'Select the mod under Game / Mod, then click Play.'],
        ],
      },
    ];
  }

  if (sequel) {
    return [
      steamPath,
      {
        key: 'folder',
        label: 'Own files',
        needs: ['Quake II folder or CD', 'Original baseq2 files'],
        steps: [
          INSTALL_STEP,
          ['Choose a source', 'Select “Existing Quake II folder” in the launcher.'],
          ['Find your files', 'Click Choose and select Quake II, baseq2 or pak0.pak.'],
          ['Start playing', 'Click Import & Play to start the game.'],
        ],
      },
      {
        key: 'free',
        label: 'Free demo',
        needs: ['Internet connection', 'No Steam account needed'],
        steps: [
          INSTALL_STEP,
          ['Select the demo', 'Choose “Free 1998 Demo” in the launcher.'],
          ['Get the files', 'Click Download & Play. The launcher checks the download.'],
          ['Start playing', 'Play the three demo maps offline.'],
        ],
      },
    ];
  }

  return [
    steamPath,
    {
      key: 'folder',
      label: 'Own files',
      needs: ['Your Quake folder', 'Original pak1.pak file'],
      steps: [
        INSTALL_STEP,
        ['Choose a source', 'Select “Existing Quake folder” in the launcher.'],
        ['Find your files', 'Choose your Quake folder or select pak1.pak inside id1.'],
        ['Start playing', 'Click Import & Play. Your original files stay in place.'],
      ],
    },
    {
      key: 'free',
      label: 'Shareware',
      needs: ['Internet connection', 'No Steam account needed'],
      steps: [
        INSTALL_STEP,
        ['Choose shareware', 'Select “nQuake Free (Shareware)” in the launcher.'],
        ['Get the files', 'Click Download & Play. The launcher fetches the free game data.'],
        [
          'Start playing',
          'Play Episode One or join an online QuakeWorld server.',
        ],
      ],
    },
  ];
}

export default function QuakeInstall({ game = 'quake1' }: QuakeInstallProps) {
  const paths = pathsFor(game);
  const [selectedKey, setSelectedKey] = useState(paths[0].key);
  const title = TITLES[game];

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
                  <span>macOS {game === 'quake4' ? '15' : '26.5'} or later</span>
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
