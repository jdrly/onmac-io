import type { QuakeGameLlmsOptions } from '@onmac/shared';

export const siteData: Omit<QuakeGameLlmsOptions, 'releases'> = {
  id: 'quake3',
  intro: 'Quake III Arena, native on Apple silicon',
  offer: 'Face the bots or join a match online.',
  launch: {
    version: '1.0.0',
    changes: [
      {
        heading: 'Launcher',
        notes: [
          'Import Quake III Arena from Steam or a local folder.',
          'Install CPMA, OSP and DeFRaG from the launcher.',
        ],
      },
      {
        heading: 'Metal renderer',
        notes: [
          'Run Quake3e natively on Apple silicon with Metal 3.',
          'Track frame times with the Metal Performance HUD.',
        ],
      },
    ],
  },
  questions: [
    [
      'Do I need to own Quake III Arena?',
      'Yes. The app is free. Download the game from your Steam library or import your existing Quake III Arena files.',
    ],
    [
      'Can I play Team Arena?',
      'Yes. If you own the expansion, add Team Arena in the launcher, then select it under Game / Mod and click Play.',
    ],
    [
      'Which mod should I try first?',
      'Try CPMA for fast duels, OSP for classic competitive play or DeFRaG to race the clock on movement courses. You can install all three from the launcher.',
    ],
  ],
  modes: [
    [
      '/art/q3-xaero.webp',
      'Single player',
      'Tournament',
      'Battle your way through the bot roster, then face Xaero in the final duel.',
    ],
    [
      '/art/q3-keeps.webp',
      'Online play',
      'Multiplayer',
      'Go head to head in a duel, join a free-for-all or steal the enemy flag in Capture the Flag.',
    ],
  ],
  resources: [
    ['PlayMorePromode', 'Get the CPMA mod and learn the rules.', 'https://www.playmorepromode.com/', 'trophy'],
    ['LvL World', 'Browse community maps and reviews.', 'https://lvlworld.com/', 'map'],
    ['QuakeHub', 'Find a live server and see who’s playing.', 'https://quakehub.net/quake-3-servers', 'radio'],
  ],
  discord: {
    name: 'CPMA',
    url: 'https://discord.com/servers/114018075937865732',
    text: 'Meet CPMA players and find a practice partner.',
  },
};
