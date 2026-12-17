import type { QuakeGameLlmsOptions } from '@onmac/shared';

export const siteData: Omit<QuakeGameLlmsOptions, 'releases'> = {
  id: 'quakelive',
  intro: 'Quake Live, native on Apple silicon',
  offer: 'Train with Crash or jump into a match.',
  launch: {
    version: '1.0.0',
    changes: [
      {
        heading: 'Launcher',
        notes: [
          'Download through Steam or import a local copy.',
          'Back up settings before importing a config.',
        ],
      },
      {
        heading: 'Metal renderer',
        notes: [
          'Run natively on Apple silicon with Metal 3.',
          'Choose 125 FPS, 250 FPS or your own frame cap.',
        ],
      },
    ],
  },
  questions: [
    [
      'Do I need to own Quake Live?',
      'Yes. The Mac app is free. You need Quake Live in your Steam library and about 1.5 GB of free space.',
    ],
    [
      'Does Steam need to stay open?',
      'Keep Steam for Mac running for online matches and Workshop maps. After setup, choose Continue Offline to practice against bots.',
    ],
    [
      'Can I use my existing settings?',
      'Yes. Choose Import Config in the launcher. The app backs up your current settings before it copies the new ones.',
    ],
  ],
  modes: [
    [
      '/art/ql-duel.webp',
      'One on one',
      'Duel',
      'Race for Red Armor and Mega Health. Catch your rival before they can gear up.',
    ],
    [
      '/art/ql-castles.webp',
      'Team play',
      'Clan Arena & CTF',
      'Stay alive with your squad in Clan Arena or cover the flag carrier on the run home.',
    ],
  ],
  resources: [
    ['BaseQ', 'Follow tournaments and compare player stats.', 'https://baseq.live/', 'trophy'],
    ['Steam Workshop', 'Find new maps made by the community.', 'https://steamcommunity.com/app/282440/workshop/', 'map'],
    ['QuakeHub', 'Find a live server and see who’s playing.', 'https://quakehub.net/quake-live-servers', 'radio'],
  ],
  discord: {
    name: 'QLTracker',
    url: 'https://discord.gg/qltracker',
    text: 'Meet other players and find a Clan Arena match.',
  },
};
