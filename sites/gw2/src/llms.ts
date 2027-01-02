import {
  AUTHOR_EMAIL,
  AUTHOR_NAME,
  AUTHOR_WEBSITE_URL,
  AUTHOR_X_URL,
  ONMAC_HUB_URL,
  QUAKE_HUB_URL,
  SUPPORT_DISCORD_URL,
  createMarkdownResponse,
  formatDate,
  hasDirectDmg,
  htmlToMarkdown,
  latestDmgUrl,
  type LlmsVariant,
  type ReleaseItem,
} from '@onmac/shared';
import {
  DISCLAIMER,
  LEGACY_URL,
  LEGACY_VERSION,
  RELEASES_URL,
  REPO_URL,
  SITE_NAME,
  SITE_URL,
  TAGLINE,
  faq,
  features,
  requirements,
  steps,
} from './data.ts';
import { getReleases } from './releases.ts';

function latestSection(releases: ReleaseItem[]): string {
  const latest = releases[0];
  const dmg = latestDmgUrl(releases);
  const lines = latest
    ? [
        `- Version: ${latest.version} (${formatDate(latest.publishedAt)})`,
        `- [Download for Mac](${dmg ?? latest.url})`,
        `- [Release notes](${latest.url})`,
      ]
    : [`- [Download from GitHub](${RELEASES_URL}/latest)`];
  lines.push(`- [Version ${LEGACY_VERSION} for macOS 26.0 through 26.4](${LEGACY_URL}) (needs Rosetta)`);
  return lines.join('\n');
}

function releaseEntry(release: ReleaseItem): string {
  const links = [
    hasDirectDmg(release) ? `[Download DMG](${release.dmgUrl})` : '',
    `[View on GitHub](${release.url})`,
  ].filter(Boolean);
  const notes = htmlToMarkdown(release.bodyHtml).replace(/^#{1,3} /gm, '#### ');
  return [
    `### ${release.title}`,
    `${formatDate(release.publishedAt)}. ${links.join(' | ')}`,
    release.summary,
    notes,
  ]
    .filter(Boolean)
    .join('\n\n');
}

function summary(releases: ReleaseItem[]): string {
  return `# ${SITE_NAME}

> ${TAGLINE} A free macOS launcher by ${AUTHOR_NAME}.

${DISCLAIMER} ArenaNet and NCSOFT do not make, endorse or support it.

## Requirements

${requirements.map(({ text }) => `- ${text}`).join('\n')}

## Latest release

${latestSection(releases)}

## Documentation

- [Full Markdown documentation](${SITE_URL}/llms-full.txt): engine, setup, FAQ and every release
- [Homepage](${SITE_URL}/)
- [Source code](${REPO_URL})
- [Sitemap](${SITE_URL}/sitemap.xml)

## Support

- [Discord](${SUPPORT_DISCORD_URL})
- [GitHub issues](${REPO_URL}/issues)

## Optional

- [onmac.io](${ONMAC_HUB_URL}/): more PC games on Mac
- [SWTOR on Mac](https://swtor.onmac.io/): Star Wars: The Old Republic
- [Quake on Mac](${QUAKE_HUB_URL}/): five Quake games on Metal
`;
}

function full(releases: ReleaseItem[]): string {
  return `# ${SITE_NAME}

> ${TAGLINE} A free macOS launcher by ${AUTHOR_NAME}.

## Overview

${SITE_NAME} installs the Windows version of Guild Wars 2 into its own Wine engine and starts it from a Mac app. It does not host or change the game files: Steam comes from Valve, and the game comes from Steam or ArenaNet.

${features.map(({ title, text }) => `- **${title}:** ${text}`).join('\n')}

## Requirements

${requirements.map(({ text }) => `- ${text}`).join('\n')}

Intel Macs are not supported. Version 0.2 and later do not use Rosetta. Version ${LEGACY_VERSION}, for macOS 26.0 through 26.4, does.

## Engine

These are the parts of version 0.2.4:

- **Wine:** Mach9, an arm64 build of Wine 11, runs the Windows game.
- **FEX:** translates the x86-64 code of the game and Steam.
- **DXMT:** translates DirectX 11 to Metal. Metal 4 is the default, and Settings can switch to Metal 3.
- **MetalFX:** optional, off by default. It needs Render Sampling set to Subsample in the game.
- **Addons:** arcdps and ReShade are optional and off by default. Each asks before it downloads from its official site. They are third-party programs, used at your own risk.

## Latest release

${latestSection(releases)}

## Setup

${steps.map(({ title, text }, i) => `${i + 1}. **${title}:** ${text}`).join('\n')}

### Steam

1. Choose Steam in the app and click Install. The app sets up the engine and downloads Steam from Valve.
2. Sign in to Steam and install Guild Wars 2 from the page that opens. Your login stays in Steam.
3. Click Play. After the first sign-in, Steam can start in the background.

### ArenaNet

1. Download \`Gw2Setup-64.exe\` from ArenaNet with the link in the app.
2. Drop it into the app and click Install. The app checks ArenaNet's signature before it runs the installer.
3. Click Play and sign in through ArenaNet's launcher.

### Existing game files

Choose "Game files I already have" to copy an install from CrossOver, Whisky, Kegworks, Porting Kit, Heroic or another folder. The original files stay untouched.

## FAQ

${faq.map(({ q, a }) => `### ${q}\n\n${a.join('\n\n')}`).join('\n\n')}

## Release history

${releases.length ? releases.map(releaseEntry).join('\n\n') : `See [GitHub releases](${RELEASES_URL}).`}

## Contact and support

- [Discord](${SUPPORT_DISCORD_URL})
- [GitHub issues](${REPO_URL}/issues)
- [Source code](${REPO_URL})
- [${AUTHOR_NAME}](${AUTHOR_WEBSITE_URL})
- [${AUTHOR_EMAIL}](mailto:${AUTHOR_EMAIL})
- [X](${AUTHOR_X_URL})

## Sister sites

- [onmac.io](${ONMAC_HUB_URL}/): more PC games on Mac
- [SWTOR on Mac](https://swtor.onmac.io/): Star Wars: The Old Republic
- [Quake on Mac](${QUAKE_HUB_URL}/): five Quake games on Metal

## Site

- [Homepage](${SITE_URL}/)
- [LLM summary](${SITE_URL}/llms.txt)
- [Sitemap](${SITE_URL}/sitemap.xml)

${DISCLAIMER} ArenaNet and NCSOFT do not make, endorse or support it.
`;
}

export async function gw2Llms(variant: LlmsVariant): Promise<Response> {
  const releases = await getReleases();
  return createMarkdownResponse(variant === 'full' ? full(releases) : summary(releases));
}
