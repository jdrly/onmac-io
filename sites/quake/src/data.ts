import type { QuakeId } from '@onmac/shared';

export const siteTitle = 'Quake on Mac - Native Apple silicon ports';
export const siteDescription =
  'From Quake to Quake Live. Play natively on Apple silicon with Metal rendering.';

export const modes: Record<QuakeId, string> = {
  quake1: 'Campaign + Multiplayer',
  quake2: 'Campaign + Multiplayer',
  quake3: 'Arena Multiplayer',
  quake4: 'Campaign + Multiplayer',
  quakelive: 'Online Multiplayer',
};

export const questions: [string, string][] = [
  [
    'Can I use game files I already have?',
    'Yes. Choose your existing game folder in the launcher to skip the Steam download.',
  ],
  [
    'Does Steam need to stay open?',
    'Keep Steam open for downloads and Quake Live online play. Quake, Quake II and Quake III Arena can run without Steam after setup.',
  ],
  [
    'Do I need Wine or Rosetta?',
    'No. The ports run natively on Apple silicon and use Metal for graphics.',
  ],
];

export const installSteps: [string, string][] = [
  ['Install the app', 'Open the DMG. Drag the app to Applications, then launch it.'],
  ['Copy the command', 'In the launcher, click “Download via macOS Steam” to copy the command.'],
  [
    'Download the game',
    'In the Steam console, press ⌘V, then Return to start the download.',
  ],
  ['Start playing', 'The launcher imports the files automatically. Click Play.'],
];
