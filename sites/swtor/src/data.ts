export const SITE_URL = 'https://swtor.onmac.io';
export const SITE_DOMAIN = 'swtor.onmac.io';
export const REPO = 'jdrly/swtor-on-mac';
export const REPO_URL = `https://github.com/${REPO}`;
export const RELEASES_URL = `${REPO_URL}/releases`;
export const APP_NAME = 'SWTOR on Mac';
export const GAME_NAME = 'Star Wars: The Old Republic';
export const SITE_TITLE = 'SWTOR on Mac - Up to 2× FPS on Apple Silicon';
export const SITE_DESCRIPTION =
  'Play Star Wars: The Old Republic on Apple silicon with up to 2× the frame rate. DirectX 9 and 12 through Metal, a crisp UI, and the same account and characters.';
export const IMAGE_ALT =
  'SWTOR on Mac: up to 2× the FPS on Metal, with Darth Revan holding a red lightsaber.';
export const DISCLAIMER =
  'Unofficial fan project. Star Wars is a trademark of Lucasfilm Ltd.';

export const features = [
  {
    icon: 'gauge',
    title: 'DirectX 9 or 12',
    body: 'DirectX 9 uses d9mt. DirectX 12 uses Mullion. Both run through Metal. Try each on the Fleet or in a raid to see which gives you steadier FPS.',
  },
  {
    icon: 'scan-line',
    title: 'More frames, crisp hotbars',
    body: 'MetalFX lowers the resolution of the 3D world to give your Mac less to draw. Chat, tooltips and ability bars stay at full resolution.',
  },
  {
    icon: 'swords',
    title: 'Same account, same characters',
    body: 'An updated Wine engine runs the game behind the official launcher. Sign in, patch and play on your usual server.',
  },
] as const;

export const steps = [
  ['Get the game', 'Install the official SWTOR Mac app and open it once.'],
  ['Install the launcher', 'Open the DMG and drag SWTOR on Mac to Applications.'],
  ['Set up the engine', 'Open SWTOR on Mac and click Install to set up the graphics driver.'],
  ['Start playing', 'Click Play, then sign in and press Play in the official launcher.'],
] as const;

export function minMacOS(version: string | undefined): string {
  return version && Number.parseInt(version, 10) >= 1 ? '27' : '26';
}

export function questions(stable: string | undefined): [string, string][] {
  return [
    [
      'Do I need the official SWTOR app?',
      'Yes. Install the Mac app from swtor.com and open it once. SWTOR on Mac uses that installation and keeps sign-in and game updates in the official launcher.',
    ],
    [
      'Can I keep my characters?',
      'Yes. Sign in with your SWTOR account and play on your usual server. Your game settings and key bindings come along too.',
    ],
    [
      'Which DirectX version should I choose?',
      'Start with DirectX 9, the default. It also has MetalFX Upscaling. Try DirectX 12 in the same place and keep whichever feels steadier on your Mac.',
    ],
    [
      'Can I use macOS 26?',
      minMacOS(stable) === '26'
        ? `Yes. SWTOR on Mac ${stable ?? '0.1.19'} runs on macOS 26 or later. DirectX 12 needs macOS 26.4. Version 1.0 and its release candidates need macOS 27.`
        : 'Use SWTOR on Mac 0.1.19 on macOS 26. Version 1.0 and later need macOS 27.',
    ],
    [
      'Where can I get help?',
      'Ask on Discord or open an issue on GitHub. Broadsword and SWTOR customer support can’t help with SWTOR on Mac.',
    ],
  ];
}
