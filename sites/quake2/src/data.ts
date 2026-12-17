import type { QuakeGameLlmsOptions } from '@onmac/shared';

export const siteData: Omit<QuakeGameLlmsOptions, 'releases'> = {
  id: 'quake2',
  intro: 'Quake II, native on Apple silicon',
  offer: 'Try three maps free or play the full game.',
  launch: {
    version: '1.0.0',
    changes: [
      {
        heading: 'Launcher',
        notes: [
          'Import Quake II from Steam or a local folder.',
          'Play three maps with the free 1998 demo.',
        ],
      },
      {
        heading: 'Metal renderer',
        notes: [
          'Run Q2PRO natively on Apple silicon with Metal 3.',
          'Track frame times with the Metal Performance HUD.',
        ],
      },
    ],
  },
  questions: [
    [
      'Can I play Quake II for free?',
      'Yes. Select Free 1998 Demo in the launcher to play three maps without Steam. Online play requires the full game.',
    ],
    [
      'Is this the original game or the remaster?',
      'This port runs the original 1997 game. Steam downloads both editions, but the launcher only imports the original files. Allow about 6 GB for the Steam download.',
    ],
    [
      'Can I practice against bots?',
      'Yes. Open Multiplayer, choose Start Server, then select Deathmatch and add up to eight bots. Try demo1 with the demo or q2dm1 with the full game.',
    ],
  ],
  modes: [
    [
      '/art/q2-base1.webp',
      'Single player',
      'Campaign',
      'Your pod crashed behind enemy lines. Fight through Stroggos and take out the Makron.',
    ],
    [
      '/art/q2-q2dm1.webp',
      'Online multiplayer',
      'Deathmatch',
      'Duel on The Edge, join a free-for-all or practice against bots before you go online.',
    ],
  ],
  resources: [
    ['Drop Slugs', 'Follow Quake II tournaments and sign up to play.', 'https://www.dropslugs.com/', 'trophy'],
    ['Q2Stats', 'Look up Quake II player stats.', 'https://q2stats.com/', 'stats'],
    ['Q2Servers', 'Check live servers, maps and player counts.', 'https://q2servers.com/', 'radio'],
  ],
  discord: {
    name: 'Drop Slugs',
    url: 'https://discord.gg/TYGQ2dxgMS',
    text: 'Find a match and meet other Quake II players.',
  },
};
