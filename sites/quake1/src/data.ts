import type { QuakeGameLlmsOptions } from '@onmac/shared';

export const siteData: Omit<QuakeGameLlmsOptions, 'releases'> = {
  id: 'quake1',
  intro: 'The original Quake, native on Apple silicon',
  offer: 'Play Episode One free or bring the full game.',
  launch: {
    version: '1.0.0',
    changes: [
      {
        heading: 'Launcher',
        notes: [
          'Import Quake from Steam or an existing folder.',
          'Download Episode One with nQuake Free.',
        ],
      },
      {
        heading: 'Native renderer',
        notes: [
          'Run ezQuake 3.6.9 natively on Apple silicon.',
          'Set the frame cap to 154, 231, 308 FPS or Uncapped.',
        ],
      },
    ],
  },
  questions: [
    [
      'Can I play Quake for free?',
      'Yes. Choose nQuake Free (Shareware) in the launcher to play Episode One and online QuakeWorld. The full campaign needs your own copy of Quake.',
    ],
    [
      'Can I use a GOG or original copy?',
      'Yes. Choose Existing Quake folder and select the folder that contains id1, or select pak1.pak directly.',
    ],
    [
      'Do I need to keep Steam open?',
      'Only while Steam downloads the files. Once the launcher imports them, you can quit Steam and launch Quake directly.',
    ],
  ],
  modes: [
    [
      '/art/q1-e1m1.webp',
      'Single player',
      'Campaign',
      'Battle through haunted castles and lava pits in search of four runes. Play the first episode free.',
    ],
    [
      '/art/q1-dm6.webp',
      'Online multiplayer',
      'QuakeWorld',
      'Join QuakeWorld’s active community for deathmatches, one-on-one duels and Capture the Flag.',
    ],
  ],
  resources: [
    ['QuakeWorld Hub', 'Find a busy server or watch a live match.', 'https://hub.quakeworld.nu/', 'radio'],
    ['Slipseer', 'Discover player-made maps and mods.', 'https://www.slipseer.com/', 'map'],
    ['QWLeague', 'Play ranked duels, 2v2 and 4v4.', 'https://qwleague.com/', 'trophy'],
  ],
  discord: {
    name: 'Quake.World',
    url: 'https://discord.com/invite/quake-world-166866762787192833',
    text: 'Meet other players, find a duel or get help with your first match.',
  },
};
