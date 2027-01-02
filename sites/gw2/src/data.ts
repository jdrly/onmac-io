import { SUPPORT_DISCORD_URL, type QuakeFaqItem } from '@onmac/shared';

export const SITE_URL = 'https://gw2.onmac.io';
export const SITE_NAME = 'GW2 on Mac';
export const REPO = 'jdrly/gw2-on-mac';
export const REPO_URL = `https://github.com/${REPO}`;
export const RELEASES_URL = `${REPO_URL}/releases`;
export const LEGACY_VERSION = '0.1.4.1';
export const LEGACY_URL = `${RELEASES_URL}/tag/v${LEGACY_VERSION}`;

export const PAGE_TITLE = 'GW2 on Mac - Play Guild Wars 2 on Apple Silicon';
export const DESCRIPTION =
  'Play Guild Wars 2 on Apple silicon with your Steam or ArenaNet account. DirectX 11 to Metal, MetalFX upscaling, no Windows or Rosetta required.';
export const TAGLINE =
  'Play Guild Wars 2 on Apple silicon with your Steam or ArenaNet account. No Rosetta required.';
export const DISCLAIMER =
  'Unofficial fan project. Guild Wars 2 is a trademark of NCSOFT Corporation.';
export const IMAGE_ALT =
  'GW2 on Mac: Tyria on Apple silicon. An armored charr warrior raises a burning greatsword.';

export const requirements = [
  { icon: 'cpu', text: 'Apple silicon', short: 'Apple silicon' },
  { icon: 'monitor', text: 'macOS 26.5 or later', short: 'macOS 26.5+' },
  { icon: 'drive', text: 'About 78 GB free', short: '~78 GB free' },
  { icon: 'user', text: 'Steam or ArenaNet', short: 'Steam / ArenaNet' },
] as const;

export const features = [
  {
    icon: 'cpu',
    title: 'Launch from the Dock',
    text: 'The launcher sets up Wine and FEX for you, so you can start the Windows game right from your Mac’s Dock.',
  },
  {
    icon: 'layers',
    title: 'DirectX 11 to Metal',
    text: 'DXMT translates DirectX 11 into Metal as you play. Your Mac’s graphics chip draws everything from Lion’s Arch to a packed world boss fight.',
    short: 'DXMT translates DirectX 11 into Metal as you play, from Lion’s Arch to packed world boss fights.',
  },
  {
    icon: 'scan',
    title: 'Keep your skill bar sharp',
    text: 'When a big fight slows you down, try Subsample with MetalFX turned on. It scales up the world while keeping skill icons and chat crisp.',
    short: 'Try Subsample with MetalFX turned on. It scales up the world while keeping skill icons and chat crisp.',
  },
] as const;

export const steps = [
  { title: 'Get the launcher', text: 'Download the DMG and drag GW2 on Mac to Applications.' },
  {
    title: 'Choose an account',
    text: 'Open the app and pick Steam or ArenaNet to match your account.',
  },
  { title: 'Install the game', text: 'Follow the prompts to download the engine and game files.' },
  {
    title: 'Start playing',
    text: 'Click Play and sign in with the account you chose during setup.',
  },
];

export const faq: QuakeFaqItem[] = [
  {
    q: 'Can I use my existing Guild Wars 2 account?',
    a: [
      'Yes. Choose the sign-in method you already use. For Steam, sign in when the app opens Steam during setup. For an ArenaNet account, use the ArenaNet installer.',
    ],
  },
  {
    q: 'Do I need Rosetta or Windows?',
    a: [
      `No. Wine and DXMT run as Apple silicon code, and FEX translates the game’s x86 code. You don’t need a copy of Windows either. Only version ${LEGACY_VERSION}, for macOS 26.0 through 26.4, uses Rosetta.`,
    ],
  },
  {
    q: 'How much disk space do I need?',
    a: [
      'About 78 GB: 75 GB for the game and 3 GB for the engine and Steam. If you already have the game in CrossOver, Whisky or another wrapper, the app can copy those files instead of downloading them again.',
    ],
  },
  {
    q: 'Can I use macOS 26?',
    a: [
      `Yes. Version 0.2.4 runs on macOS 26.5 or later and is the last release for macOS 26. On macOS 26.0 through 26.4, use version ${LEGACY_VERSION}, which needs Rosetta. Version 0.3.0 will require macOS 27.`,
    ],
  },
  {
    q: 'Where can I get help?',
    a: [
      `Ask on Discord (${SUPPORT_DISCORD_URL}) or open a GitHub issue (${REPO_URL}/issues). Please don’t contact ArenaNet support about GW2 on Mac, because ArenaNet and NCSOFT don’t make, endorse or support it.`,
    ],
  },
];
