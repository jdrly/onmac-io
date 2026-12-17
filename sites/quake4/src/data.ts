import type { QuakeGameLlmsOptions } from '@onmac/shared';

export const siteData: Omit<QuakeGameLlmsOptions, 'releases'> = {
  id: 'quake4',
  intro: 'Quake 4, native on Apple silicon',
  offer: 'Take the fight to the Strogg with Rhino Squad.',
  launch: {
    version: '1.0.0',
    changes: [
      {
        heading: 'Launcher',
        notes: [
          'Use Steam or import a local Quake 4 folder.',
          'Bring your settings over with Import .cfg.',
        ],
      },
      {
        heading: 'Metal renderer',
        notes: [
          'Run OpenQ4 natively on Apple silicon with Metal 3.',
          'Press Shift + F10 to toggle the Metal Performance HUD.',
        ],
      },
    ],
  },
  questions: [
    [
      'Do I need to own Quake 4?',
      'Yes. The app is free. Download Quake 4 from your Steam library or choose your existing game folder.',
    ],
    [
      'How do I find a multiplayer match?',
      'Check QuakeHub for live servers or ask for a game in the PlayQ4 Discord. Check the server’s mod before joining. Some require Q4Max.',
    ],
    [
      'Can I keep my existing settings?',
      'Yes. Under Player config, click Import .cfg and choose your configuration file. Use Open Folder to find the copy the app uses.',
    ],
  ],
  modes: [
    [
      '/art/q4-nexus.webp',
      'Single player',
      'Campaign',
      'Survive capture as Corporal Kane and turn Strogg technology against the Makron.',
    ],
    [
      '/art/q4-heartless.webp',
      'Online play',
      'Multiplayer',
      'Duel in The Fragging Yard, steal the flag on Heartless or jump into a free-for-all.',
    ],
  ],
  resources: [
    ['PlayQ4.net', 'Follow community events and tournaments.', 'https://playq4-net.webflow.io/', 'trophy'],
    ['Mod DB', 'Explore custom maps and add-ons.', 'https://www.moddb.com/games/quake-4/addons', 'map'],
    ['QuakeHub', 'Find a live server and see who’s playing.', 'https://quakehub.net/quake-4-servers', 'radio'],
  ],
  discord: {
    name: 'PlayQ4',
    url: 'https://discord.com/invite/HYfMHJXSM7',
    text: 'Find a duel or get a team together for Capture the Flag.',
  },
};
