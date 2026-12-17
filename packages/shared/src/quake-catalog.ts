export type QuakeId = 'quake1' | 'quake2' | 'quake3' | 'quake4' | 'quakelive';

export interface QuakeFeature {
  title: string;
  body: string;
}

export interface QuakeStep {
  title: string;
  body: string;
}

export interface QuakeFaqItem {
  q: string;
  a: string[];
}

export interface QuakeInstallPath {
  key: string;
  label: string;
  needs: [string, string];
  steps: [string, string][];
}

export interface QuakeGame {
  id: QuakeId;
  name: string;
  short: string;
  title: string;
  year: number;
  originalDeveloper: string;
  engine: string;
  minMacOS: string;
  operatingSystem: string;
  processorRequirements: string;
  subdomain: `${QuakeId}.onmac.io`;
  url: `https://${QuakeId}.onmac.io`;
  repo: string;
  tagPrefix: string;
  accent: string;
  tagline: string;
  description: string;
  requirements: string;
  features: QuakeFeature[];
  installSteps: QuakeStep[];
  faq: QuakeFaqItem[];
}

export const ONMAC_HUB_URL = 'https://onmac.io';
export const QUAKE_HUB_URL = 'https://quake.onmac.io';
export const AUTHOR_NAME = 'Jan Drlý';
export const AUTHOR_WEBSITE_URL = 'https://www.jandrly.cz/en/';
export const AUTHOR_EMAIL = 'jd@jandrly.cz';
export const AUTHOR_X_URL = 'https://x.com/jdrly_dev';
export const GITHUB_PROFILE_URL = 'https://github.com/jdrly';
export const QUAKE_MONOREPO = 'jdrly/onmac-io';
export const SUPPORT_DISCORD_URL = 'https://discord.gg/AnV3fZWz2b';

export const QUAKE_GAMES: Record<QuakeId, QuakeGame> = {
  quake1: {
    id: 'quake1',
    name: 'Quake on Mac',
    short: 'Q1',
    title: 'Quake',
    year: 1996,
    originalDeveloper: 'id Software',
    engine: 'id Tech 2 (Quake engine) → Metal',
    minMacOS: '26.5',
    operatingSystem: 'macOS 26.5 or later',
    processorRequirements: 'Apple Silicon (arm64)',
    subdomain: 'quake1.onmac.io',
    url: 'https://quake1.onmac.io',
    repo: QUAKE_MONOREPO,
    tagPrefix: 'quake1-v',
    accent: '#c97b3a',
    tagline: 'Original 1996 Quake ported directly to Metal on Apple Silicon.',
    description:
      'Native arm64 macOS app running Quake directly on Metal—no Rosetta, no OpenGL deprecation warnings, and full support for your existing Steam, GOG, or original PAK files.',
    requirements: 'Apple Silicon · macOS 26.5+',
    features: [
      {
        title: 'Direct to Metal',
        body: 'Rendered straight through a native Metal backend on Apple Silicon without OpenGL translation layers.',
      },
      {
        title: 'High-refresh & Retina ready',
        body: 'Crisp native HiDPI scaling and smooth 120 Hz+ ProMotion frame pacing with low input latency.',
      },
      {
        title: 'Bring your own game data',
        body: 'Point the app at your Steam, GOG, or classic id1 PAK files—no repackaged commercial assets included.',
      },
      {
        title: 'Self-contained Mac app',
        body: 'Signed and notarized .app bundle. Drag to Applications, keep configs and saves in standard macOS paths.',
      },
    ],
    installSteps: [
      {
        title: 'Download the DMG',
        body: 'Grab the latest Quake on Mac disk image once released and drag the app into Applications.',
      },
      {
        title: 'Point to your id1 data',
        body: 'Launch the app and select your existing Quake folder (Steam, GOG, or classic PAK0/PAK1 files).',
      },
      {
        title: 'Play natively on Metal',
        body: 'Configure resolution, FOV, and bindings once—your autoexec and saves stay intact across updates.',
      },
    ],
    faq: [
      {
        q: 'Does this include the Quake game files?',
        a: [
          'No. Quake on Mac is a native engine/launcher app only. You supply your own legally owned Quake data files from Steam, GOG, or an original copy.',
        ],
      },
      {
        q: 'Does it use Rosetta or Wine?',
        a: [
          'No. It is compiled natively for Apple Silicon (arm64) and renders directly through Apple Metal.',
        ],
      },
      {
        q: 'Where are configs and saves stored?',
        a: [
          'Standard macOS Application Support directories, so updating the app bundle never wipes your saves or autoexec.cfg.',
        ],
      },
    ],
  },
  quake2: {
    id: 'quake2',
    name: 'Quake II on Mac',
    short: 'Q2',
    title: 'Quake II',
    year: 1997,
    originalDeveloper: 'id Software',
    engine: 'id Tech 2 → Metal',
    minMacOS: '26.5',
    operatingSystem: 'macOS 26.5 or later',
    processorRequirements: 'Apple Silicon (arm64)',
    subdomain: 'quake2.onmac.io',
    url: 'https://quake2.onmac.io',
    repo: QUAKE_MONOREPO,
    tagPrefix: 'quake2-v',
    accent: '#d98a2b',
    tagline: 'Quake II ported directly to Metal for Apple Silicon Macs.',
    description:
      'Native arm64 macOS build of Quake II running directly on Metal with crisp Retina rendering, high-FPS frame pacing, and support for your own baseq2 game data.',
    requirements: 'Apple Silicon · macOS 26.5+',
    features: [
      {
        title: 'Native Metal renderer',
        body: 'Built directly on Metal for Apple Silicon—no deprecated macOS OpenGL context or Rosetta translation.',
      },
      {
        title: 'ProMotion & raw mouse input',
        body: 'Smooth high-refresh rendering and responsive raw mouse handling built for fast arena movement.',
      },
      {
        title: 'Expansions & mods friendly',
        body: 'Works with your existing Steam or GOG baseq2 files and classic mission packs.',
      },
      {
        title: 'Clean macOS packaging',
        body: 'Single signed .app bundle with clean updates that preserve your configs and savegames.',
      },
    ],
    installSteps: [
      {
        title: 'Download the DMG',
        body: 'Download the latest Quake II on Mac release and copy the app to Applications.',
      },
      {
        title: 'Provide your baseq2 data',
        body: 'Select your existing Quake II installation folder from Steam, GOG, or original media.',
      },
      {
        title: 'Launch & play',
        body: 'Jump straight into Stroggos with native Metal performance and Apple Silicon efficiency.',
      },
    ],
    faq: [
      {
        q: 'Do I need to own Quake II?',
        a: [
          'Yes. The app ships only the native macOS engine and launcher—you bring your own baseq2 data files.',
        ],
      },
      {
        q: 'Does it support mission packs?',
        a: [
          'Yes, drop your expansion folders alongside baseq2 and select them directly.',
        ],
      },
      {
        q: 'Is Intel Mac supported?',
        a: [
          'This build targets Apple Silicon (M1 and newer) with a direct Metal renderer.',
        ],
      },
    ],
  },
  quake3: {
    id: 'quake3',
    name: 'Quake III Arena on Mac',
    short: 'Q3',
    title: 'Quake III Arena',
    year: 1999,
    originalDeveloper: 'id Software',
    engine: 'id Tech 3 → Metal',
    minMacOS: '26.5',
    operatingSystem: 'macOS 26.5 or later',
    processorRequirements: 'Apple Silicon (arm64)',
    subdomain: 'quake3.onmac.io',
    url: 'https://quake3.onmac.io',
    repo: QUAKE_MONOREPO,
    tagPrefix: 'quake3-v',
    accent: '#e04f33',
    tagline: 'Quake III Arena running natively on Apple Silicon Metal.',
    description:
      'Direct-to-Metal arm64 macOS port of Quake III Arena engineered for locked 125/250 FPS movement physics, crisp Retina visuals, and minimal input latency.',
    requirements: 'Apple Silicon · macOS 26.5+',
    features: [
      {
        title: 'Direct Metal id Tech 3 path',
        body: 'Runs natively on Apple Silicon Metal without relying on Apple’s deprecated OpenGL implementation.',
      },
      {
        title: 'Locked 125 / 250 FPS physics',
        body: 'Consistent frame pacing built around Quake III strafe-jumping and arena movement timings.',
      },
      {
        title: 'Team Arena & PK3 mods',
        body: 'Load your own baseq3/missionpack PK3 archives and custom configs seamlessly.',
      },
      {
        title: 'Standalone macOS bundle',
        body: 'No terminal setup required—drag to Applications, point to baseq3, and frag.',
      },
    ],
    installSteps: [
      {
        title: 'Download the DMG',
        body: 'Download Quake III Arena on Mac and drag it into your Applications folder.',
      },
      {
        title: 'Locate baseq3 PK3 files',
        body: 'Point the launcher to your owned Quake III Arena data folder (Steam, GOG, or CD backup).',
      },
      {
        title: 'Dial in your config',
        body: 'Use your existing q3config.cfg or autoexec and play at locked high refresh rates.',
      },
    ],
    faq: [
      {
        q: 'Are the pak0.pk3 game assets included?',
        a: [
          'No. You must provide your own baseq3 PK3 files from Steam, GOG, or an original Quake III Arena copy.',
        ],
      },
      {
        q: 'Does Team Arena work?',
        a: [
          'Yes, when you include your missionpack folder alongside baseq3.',
        ],
      },
      {
        q: 'Why a Metal port instead of OpenGL?',
        a: [
          'macOS deprecated OpenGL years ago. Porting directly to Metal gives lower frame-time variance, better efficiency, and long-term macOS compatibility.',
        ],
      },
    ],
  },
  quake4: {
    id: 'quake4',
    name: 'Quake 4 on Mac',
    short: 'Q4',
    title: 'Quake 4',
    year: 2005,
    originalDeveloper: 'Raven Software',
    engine: 'id Tech 4 → Metal',
    minMacOS: '15',
    operatingSystem: 'macOS 15 or later',
    processorRequirements: 'Apple Silicon (arm64)',
    subdomain: 'quake4.onmac.io',
    url: 'https://quake4.onmac.io',
    repo: QUAKE_MONOREPO,
    tagPrefix: 'quake4-v',
    accent: '#78b833',
    tagline: 'Quake 4 ported directly to Metal for Apple Silicon Macs.',
    description:
      'Native Apple Silicon macOS port of Quake 4 bringing id Tech 4’s stencil shadows, lighting, and campaign directly to Metal—no 32-bit Rosetta blockers.',
    requirements: 'Apple Silicon · macOS 15+',
    features: [
      {
        title: '64-bit arm64 & Metal',
        body: 'Replaces the dead 32-bit era macOS binary with a native 64-bit Apple Silicon Metal build.',
      },
      {
        title: 'Full id Tech 4 lighting',
        body: 'Real-time dynamic lighting and stencil shadows translated cleanly onto Metal.',
      },
      {
        title: 'Widescreen & HiDPI support',
        body: 'Plays cleanly on modern MacBook Pro and Studio Display aspect ratios and resolutions.',
      },
      {
        title: 'Use your existing q4base files',
        body: 'Point the app at your owned Steam or GOG Quake 4 install data—everything stays local.',
      },
    ],
    installSteps: [
      {
        title: 'Download the DMG',
        body: 'Grab the latest Quake 4 on Mac disk image and move the app to Applications.',
      },
      {
        title: 'Select your q4base folder',
        body: 'Provide your owned Quake 4 q4base data files from Steam, GOG, or retail media.',
      },
      {
        title: 'Play on Apple Silicon',
        body: 'Launch directly into the campaign or multiplayer with native Metal rendering.',
      },
    ],
    faq: [
      {
        q: 'Why couldn’t the old Mac version of Quake 4 run?',
        a: [
          'The original Mac release was 32-bit PowerPC/Intel and relied on legacy OpenGL. This port is native 64-bit arm64 targeting Metal directly.',
        ],
      },
      {
        q: 'Are Quake 4 assets bundled?',
        a: [
          'No. You supply your own legally owned q4base PK4 data files.',
        ],
      },
      {
        q: 'Are saves preserved between updates?',
        a: [
          'Yes. Configs and save files live outside the app bundle in your macOS user data directory.',
        ],
      },
    ],
  },
  quakelive: {
    id: 'quakelive',
    name: 'Quake Live on Mac',
    short: 'QL',
    title: 'Quake Live',
    year: 2010,
    originalDeveloper: 'id Software',
    engine: 'Quake Live → Metal',
    minMacOS: '26.5',
    operatingSystem: 'macOS 26.5 or later',
    processorRequirements: 'Apple Silicon (arm64)',
    subdomain: 'quakelive.onmac.io',
    url: 'https://quakelive.onmac.io',
    repo: QUAKE_MONOREPO,
    tagPrefix: 'quakelive-v',
    accent: '#e53935',
    tagline: 'Quake Live on Apple Silicon rendered straight to Metal.',
    description:
      'Play Steam Quake Live on Apple Silicon Macs with direct-to-Metal rendering, locked 125/250 FPS frame pacing, and clean macOS app packaging.',
    requirements: 'Apple Silicon · macOS 26.5+ · Steam copy of Quake Live',
    features: [
      {
        title: 'Direct-to-Metal rendering',
        body: 'Translates Quake Live’s renderer straight to Apple Metal without Apple OpenGL or Vulkan layers.',
      },
      {
        title: 'Competitive 125 / 250 FPS',
        body: 'Tuned for consistent frame times, crisp mouse input, and minimal latency on Apple Silicon.',
      },
      {
        title: 'Steam integration',
        body: 'Works with your legitimate Steam copy of Quake Live and online servers.',
      },
      {
        title: 'One-click updates & notes',
        body: 'Track every fix and performance improvement directly on the release timeline below.',
      },
    ],
    installSteps: [
      {
        title: 'Download the DMG',
        body: 'Download Quake Live on Mac once released and drag the app into Applications.',
      },
      {
        title: 'Sign in with Steam',
        body: 'Follow the first-run prompt to connect your owned Steam copy of Quake Live.',
      },
      {
        title: 'Join a server',
        body: 'Launch straight into Quake Live with native Metal rendering and your preferred FPS cap.',
      },
    ],
    faq: [
      {
        q: 'Do I need to own Quake Live on Steam?',
        a: [
          'Yes. Quake Live requires a legitimate Steam account that owns Quake Live.',
        ],
      },
      {
        q: 'Does it run on M1, M2, M3, and M4 Macs?',
        a: [
          'Yes, it is built specifically for Apple Silicon Macs with direct Metal rendering.',
        ],
      },
      {
        q: 'Can I cap FPS at 125 or 250?',
        a: [
          'Yes, standard com_maxfps settings and high-refresh display pacing are supported.',
        ],
      },
    ],
  },
};

export const QUAKE_LIST: QuakeGame[] = [
  QUAKE_GAMES.quake1,
  QUAKE_GAMES.quake2,
  QUAKE_GAMES.quake3,
  QUAKE_GAMES.quake4,
  QUAKE_GAMES.quakelive,
];

const INSTALL_APP_STEP: [string, string] = [
  'Install the app',
  'Open the DMG. Drag the app to Applications, then launch it.',
];

export function getQuakeInstallPaths(game: QuakeId): QuakeInstallPath[] {
  const sequel = game === 'quake2';
  const steamPath: QuakeInstallPath = {
    key: 'steam',
    label: 'Steam',
    needs: ['Steam for Mac, signed in', 'Game in your Steam library'],
    steps: [
      INSTALL_APP_STEP,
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
          INSTALL_APP_STEP,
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
          INSTALL_APP_STEP,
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
          INSTALL_APP_STEP,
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
          INSTALL_APP_STEP,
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
          INSTALL_APP_STEP,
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
        INSTALL_APP_STEP,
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
        INSTALL_APP_STEP,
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
