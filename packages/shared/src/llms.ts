import {
  AUTHOR_EMAIL,
  AUTHOR_NAME,
  AUTHOR_WEBSITE_URL,
  AUTHOR_X_URL,
  GITHUB_PROFILE_URL,
  ONMAC_HUB_URL,
  QUAKE_GAMES,
  QUAKE_HUB_URL,
  QUAKE_LIST,
  QUAKE_MONOREPO,
  SUPPORT_DISCORD_URL,
  getQuakeInstallPaths,
  type QuakeId,
} from './quake-catalog.ts';
import {
  formatDate,
  hasDirectDmg,
  latestDmgUrl,
  sortReleasesDesc,
  type ReleaseItem,
} from './releases.ts';
import { gameHomeUrl, type StandaloneGame } from './structured-data.ts';

const GW2_SITE_URL = 'https://gw2.onmac.io';
const SWTOR_SITE_URL = 'https://swtor.onmac.io';
const SWGL_SITE_URL = 'https://swonmac.com/#swgl';

export type LlmsVariant = 'summary' | 'full';

export interface QuakeLaunchPreview {
  version: string;
  changes: { heading: string; notes: string[] }[];
}

export interface QuakeGameLlmsOptions {
  id: QuakeId;
  intro: string;
  offer: string;
  releases: ReleaseItem[];
  modes: [string, string, string, string][];
  resources: [string, string, string, string][];
  questions: [string, string][];
  launch: QuakeLaunchPreview;
  discord: { name: string; url: string; text: string };
}

export interface QuakeHubLlmsOptions {
  siteTitle: string;
  siteDescription: string;
  releases: ReleaseItem[];
  modes: Record<QuakeId, string>;
  questions: [string, string][];
  installSteps: [string, string][];
}

export interface StandaloneGameLlmsOptions {
  game: StandaloneGame;
  intro: string;
  requirements: string[];
  engineStack: [string, string][];
  installSteps: [string, string][];
  questions: [string, string][];
  releases: ReleaseItem[];
  legalNotes?: string[];
}

function decodeHtmlEntities(text: string): string {
  return text
    .replace(/&nbsp;/g, ' ')
    .replace(/&amp;/g, '&')
    .replace(/&lt;/g, '<')
    .replace(/&gt;/g, '>')
    .replace(/&quot;/g, '"')
    .replace(/&#39;/g, "'")
    .replace(/&#(\d+);/g, (_, code: string) => {
      const n = Number(code);
      return Number.isInteger(n) && n >= 0 && n <= 0x10ffff ? String.fromCodePoint(n) : '';
    })
    .replace(/&#x([0-9a-f]+);/gi, (_, hex: string) => {
      const n = Number.parseInt(hex, 16);
      return Number.isInteger(n) && n >= 0 && n <= 0x10ffff ? String.fromCodePoint(n) : '';
    });
}

function isSafeMarkdownUrl(url: string): boolean {
  try {
    const { protocol } = new URL(url);
    return protocol === 'https:' || protocol === 'http:' || protocol === 'mailto:';
  } catch {
    return false;
  }
}

function inlineHtmlToMarkdown(html: string): string {
  const converted = html
    .replace(/<a\b[^>]*href=(["'])(.*?)\1[^>]*>([\s\S]*?)<\/a>/gi, (_, _q: string, href: string, inner: string) => {
      const label = inlineHtmlToMarkdown(inner).trim();
      const safeHref = decodeHtmlEntities(href).trim();
      if (!label) return '';
      return isSafeMarkdownUrl(safeHref) ? `[${label}](${safeHref})` : label;
    })
    .replace(/<code\b[^>]*>([\s\S]*?)<\/code>/gi, (_, inner: string) => {
      const code = decodeHtmlEntities(inner.replace(/<[^>]+>/g, '')).trim();
      return code ? `\`${code}\`` : '';
    })
    .replace(/<(?:strong|b)\b[^>]*>([\s\S]*?)<\/(?:strong|b)>/gi, (_, inner: string) => {
      const text = inlineHtmlToMarkdown(inner).trim();
      return text ? `**${text}**` : '';
    })
    .replace(/<(?:em|i)\b[^>]*>([\s\S]*?)<\/(?:em|i)>/gi, (_, inner: string) => {
      const text = inlineHtmlToMarkdown(inner).trim();
      return text ? `*${text}*` : '';
    })
    .replace(/<br\s*\/?>/gi, '\n')
    .replace(/<[^>]+>/g, '');

  return decodeHtmlEntities(converted).replace(/[ \t]+/g, ' ').trim();
}

export function htmlToMarkdown(html: string): string {
  if (!html.trim()) return '';

  const blocks: string[] = [];
  const stash = (content: string): string => {
    if (!content) return '\n\n';
    const token = `\u0000BLOCK_${blocks.length}\u0000`;
    blocks.push(content);
    return `\n\n${token}\n\n`;
  };

  let md = html
    .replace(/\r\n/g, '\n')
    .replace(/<h[1-6][^>]*>([\s\S]*?)<\/h[1-6]>/gi, (_, inner: string) => {
      const text = inlineHtmlToMarkdown(inner);
      return stash(text ? `#### ${text}` : '');
    })
    .replace(/<ol\b[^>]*>([\s\S]*?)<\/ol>/gi, (_, inner: string) => {
      let idx = 0;
      const items = inner.replace(/<li\b[^>]*>([\s\S]*?)<\/li>/gi, (_m: string, item: string) => {
        const text = inlineHtmlToMarkdown(item);
        if (!text) return '';
        idx += 1;
        return `${idx}. ${text}\n`;
      });
      return stash(items.trim());
    })
    .replace(/<ul\b[^>]*>([\s\S]*?)<\/ul>/gi, (_, inner: string) => {
      const items = inner.replace(/<li\b[^>]*>([\s\S]*?)<\/li>/gi, (_m: string, item: string) => {
        const text = inlineHtmlToMarkdown(item);
        return text ? `- ${text}\n` : '';
      });
      return stash(items.trim());
    })
    .replace(/<p\b[^>]*>([\s\S]*?)<\/p>/gi, (_, inner: string) => stash(inlineHtmlToMarkdown(inner)));

  md = md
    .split(/\n{2,}/)
    .map((segment) => {
      const trimmed = segment.trim();
      if (!trimmed) return '';
      if (/^\u0000BLOCK_\d+\u0000$/.test(trimmed)) return trimmed;
      return inlineHtmlToMarkdown(trimmed);
    })
    .filter(Boolean)
    .join('\n\n')
    .replace(/\u0000BLOCK_(\d+)\u0000/g, (_, idx: string) => blocks[Number(idx)] ?? '');

  return md
    .replace(/[ \t]+\n/g, '\n')
    .replace(/\n{3,}/g, '\n\n')
    .trim();
}

function contactLinksSection(): string[] {
  return [
    `- [${AUTHOR_NAME} Website](${AUTHOR_WEBSITE_URL}): Author homepage`,
    `- [Email](mailto:${AUTHOR_EMAIL}): ${AUTHOR_EMAIL}`,
    `- [X / Twitter](${AUTHOR_X_URL}): @jdrly_dev`,
    `- [GitHub](${GITHUB_PROFILE_URL}): Source repositories and releases`,
  ];
}

function formatReleaseLine(title: string, release: ReleaseItem): string {
  const date = formatDate(release.publishedAt);
  const dmgPart = hasDirectDmg(release) ? `[Download DMG](${release.dmgUrl}) | ` : '';
  return `v${release.version} (${date}) - ${dmgPart}[Release notes](${release.url}) (${title})`;
}

function renderReleaseHistory(
  gameTitle: string,
  releases: ReleaseItem[],
  launch?: QuakeLaunchPreview,
): string[] {
  if (releases.length === 0) {
    const lines = [
      `Status: Coming soon (planned v${launch?.version ?? '1.0.0'}). No public DMG release has been published yet.`,
    ];
    if (launch) {
      lines.push('');
      lines.push(`### Planned ${gameTitle} ${launch.version} highlights`);
      for (const group of launch.changes) {
        lines.push('');
        lines.push(`#### ${group.heading}`);
        for (const note of group.notes) {
          lines.push(`- ${note}`);
        }
      }
    }
    return lines;
  }

  const lines: string[] = [];
  const latestStable = releases.find((r) => !r.prerelease);
  for (const [index, release] of releases.entries()) {
    const badge = release.prerelease ? ' (Pre-release)' : release === latestStable ? ' (Latest)' : '';
    lines.push(`### ${release.title}${badge}`);
    lines.push('');
    lines.push(`- Published: ${formatDate(release.publishedAt)}`);
    lines.push(`- GitHub Release: ${release.url}`);
    if (hasDirectDmg(release)) {
      lines.push(`- Direct DMG Download: ${release.dmgUrl}`);
    }
    if (release.summary) {
      lines.push('');
      lines.push(release.summary);
    }
    const notesMd = htmlToMarkdown(release.bodyHtml);
    if (notesMd) {
      lines.push('');
      lines.push(notesMd);
    }
    if (index < releases.length - 1) lines.push('');
  }
  return lines;
}

export function renderHubLlms(variant: LlmsVariant): string {
  const summaryLines = [
    '# onmac.io',
    '',
    `> My favorite PC games ported to macOS - standalone native Apple Silicon ports, launchers, and release notes by ${AUTHOR_NAME}.`,
    '',
    'onmac.io is a hub for standalone macOS game ports, launchers, and release notes.',
    '',
    '## Available Games',
    '',
    `- [Quake](${QUAKE_HUB_URL}/): All five Quake games ported natively to Apple silicon with Metal 3 graphics and a unified Mac launcher`,
    `- [Guild Wars 2](${GW2_SITE_URL}/): Play through Steam or ArenaNet launcher with Metal graphics on Apple silicon`,
    `- [Star Wars: The Old Republic](${SWTOR_SITE_URL}/): Faster DirectX 9 on Metal graphics path for the official Mac client`,
    `- [Star Wars Galaxies: Legends](${SWGL_SITE_URL}): Native Mac launcher for the SWG Legends community`,
    '',
    '## Platform & Engine Highlights',
    '',
    '- Native Apple Silicon (arm64) macOS builds with no Rosetta or Wine translation layers.',
    '- Native Metal rendering without deprecated OpenGL pipelines.',
    '- Bring-your-own legally owned game data (Steam, GOG, or retail files); no commercial assets are bundled.',
    '- Self-contained macOS `.app` bundles with configs and save data kept in standard macOS Application Support directories.',
    '',
    '## Documentation',
    '',
    `- [Full Markdown Overview](${ONMAC_HUB_URL}/llms-full.txt): Complete site overview, platform details, FAQ, and contact links`,
    `- [Homepage](${ONMAC_HUB_URL}/): Live landing page`,
    `- [Sitemap](${ONMAC_HUB_URL}/sitemap.xml): XML sitemap`,
    '',
    '## Author & Contact',
    '',
    ...contactLinksSection(),
  ];

  if (variant === 'summary') {
    return `${summaryLines.join('\n')}\n`;
  }

  const fullLines = [
    '# onmac.io - Full Documentation',
    '',
    `> My favorite PC games ported to macOS - standalone native Apple Silicon ports, launchers, and release notes by ${AUTHOR_NAME}.`,
    '',
    '## Overview',
    '',
    'onmac.io is the central hub for standalone native macOS ports, launchers, and release notes created by Jan Drlý.',
    '',
    '## Available Games',
    '',
    `- [Quake](${QUAKE_HUB_URL}/): Native Apple Silicon Metal 3 ports of Quake, Quake II, Quake III Arena, Quake 4, and Quake Live`,
    `- [Guild Wars 2](${GW2_SITE_URL}/): Play through Steam or ArenaNet launcher with Metal graphics on Apple silicon`,
    `- [Star Wars: The Old Republic](${SWTOR_SITE_URL}/): Faster DirectX 9 on Metal graphics path for the official Mac client`,
    `- [Star Wars Galaxies: Legends](${SWGL_SITE_URL}): Native Mac launcher for the SWG Legends community`,
    '',
    '## Architecture & Requirements',
    '',
    '- Hardware: Apple Silicon Mac (arm64; M1 and newer).',
    '- Graphics: Native Metal graphics pipeline for modern macOS compatibility, Retina HiDPI displays, and high-refresh ProMotion pacing.',
    '- Packaging: Standalone signed macOS `.app` bundles distributed as DMG disk images.',
    '- Data separation: User configs, saves, and imported game data stay in standard macOS Application Support folders outside the `.app` bundle so app updates never overwrite user data.',
    '',
    '## Legal & Game Data Policy',
    '',
    '- All ports are unofficial fan ports that distribute only the native macOS engine and launcher.',
    '- Commercial game assets are never bundled or redistributed.',
    '- Players supply their own legally owned game files (for example from Steam, GOG, or original retail media).',
    '',
    '## FAQ',
    '',
    '### What is onmac.io?',
    '',
    'onmac.io is the home for standalone native macOS ports, launchers, and release notes by Jan Drlý.',
    '',
    '### Are commercial game files included in the downloads?',
    '',
    'No. Ports ship only the native macOS engine and launcher. You supply your own legally owned game data.',
    '',
    '### Do these ports rely on Rosetta or Wine?',
    '',
    'No. They are built natively for Apple Silicon (arm64) on macOS.',
    '',
    '### How can I contact the author?',
    '',
    `Visit ${AUTHOR_WEBSITE_URL}, email ${AUTHOR_EMAIL}, or reach out on X at ${AUTHOR_X_URL}.`,
    '',
    '## Machine-Readable Endpoints',
    '',
    `- [LLM Summary](${ONMAC_HUB_URL}/llms.txt): Concise index following llmstxt.org`,
    `- [Full Markdown Overview](${ONMAC_HUB_URL}/llms-full.txt): This single-file document`,
    `- [Sitemap](${ONMAC_HUB_URL}/sitemap.xml): XML sitemap`,
    '',
    '## Author & Contact',
    '',
    ...contactLinksSection(),
  ];

  return `${fullLines.join('\n')}\n`;
}

export function renderQuakeHubLlms(options: QuakeHubLlmsOptions, variant: LlmsVariant): string {
  const { siteTitle, siteDescription, releases, modes, questions, installSteps } = options;
  const repoUrl = `https://github.com/${QUAKE_MONOREPO}`;
  const latestByGame = Object.fromEntries(
    QUAKE_LIST.map((game) => [game.id, releases.find((r) => r.app === game.id)]),
  ) as Record<QuakeId, ReleaseItem | undefined>;

  if (variant === 'summary') {
    const lines = [
      `# ${siteTitle}`,
      '',
      `> ${siteDescription} Standalone native Apple silicon ports of Quake, Quake II, Quake III Arena, Quake 4, and Quake Live by ${AUTHOR_NAME}.`,
      '',
      '## Requirements',
      '',
      '- Apple Silicon Mac (arm64; M1 and newer)',
      '- macOS 15 or later',
      '- Steam for Mac (signed in) with the game in your Steam library, or existing legally owned game files (Quake 1 also supports free Episode One Shareware; Quake II supports the free 1998 demo)',
      '',
      '## Native Engine Highlights',
      '',
      '- Native 64-bit Apple Silicon (arm64) binaries built directly for macOS (no Rosetta, no Wine, no deprecated OpenGL).',
      '- High-refresh ProMotion and 4K Retina support with competitive frame caps (e.g. 125, 250, 308 FPS).',
      '- Built-in macOS launcher with Steam download helper, local folder import, and config preservation across updates.',
      '',
      '## Games & Current Releases',
      '',
      ...QUAKE_LIST.map((game) => {
        const latest = latestByGame[game.id];
        const releaseSummary = latest
          ? formatReleaseLine(game.name, latest)
          : `Coming soon ([GitHub Releases](${repoUrl}/releases))`;
        return `- [${game.title} (${game.year})](${game.url}/): ${modes[game.id]}. ${game.engine}. ${game.requirements}. Release: ${releaseSummary}`;
      }),
      '',
      '## Quick Install (Steam)',
      '',
      ...installSteps.map(([heading, body], index) => `${index + 1}. **${heading}**: ${body}`),
      '',
      '## Documentation & Sister Sites',
      '',
      `- [Full Markdown Documentation](${QUAKE_HUB_URL}/llms-full.txt): Complete single-file guide covering all 5 games, install steps, FAQs, and release notes`,
      `- [onmac.io](${ONMAC_HUB_URL}/): Parent hub for native Mac game ports`,
      ...QUAKE_LIST.map((game) => `- [${game.name} LLM Summary](${game.url}/llms.txt): ${game.tagline}`),
      '',
      '## Source & Contact',
      '',
      `- [GitHub Repository](${repoUrl}): Source code, releases, and issue tracker`,
      `- [Support Discord](${SUPPORT_DISCORD_URL}): Community help and support`,
      ...contactLinksSection(),
    ];

    return `${lines.join('\n')}\n`;
  }

  const lines = [
    `# ${siteTitle} - Full Documentation`,
    '',
    `> ${siteDescription} Standalone native Apple silicon ports covering Quake (1996) through Quake Live (2010), maintained by ${AUTHOR_NAME}.`,
    '',
    '## Requirements',
    '',
    '- Hardware: Apple Silicon Mac (arm64; M1, M2, M3, M4 and newer)',
    '- Operating System: macOS 15 or later',
    '- Game Data: Steam for Mac (signed in) with the game in your Steam library, or existing legally owned game files from GOG/retail media (Quake 1 supports free Episode One Shareware; Quake II supports the free 1998 demo)',
    '',
    '## Included Games',
    '',
    ...QUAKE_LIST.flatMap((game) => {
      const latest = latestByGame[game.id];
      const dmg = latest && hasDirectDmg(latest) ? latest.dmgUrl : undefined;
      return [
        `### ${game.name} (${game.year})`,
        '',
        `- Website: ${game.url}/`,
        `- Full Markdown: ${game.url}/llms-full.txt`,
        `- Original Developer: ${game.originalDeveloper}`,
        `- Modes: ${modes[game.id]}`,
        `- Engine: ${game.engine}`,
        `- Requirements: ${game.operatingSystem}, ${game.processorRequirements} (${game.requirements})`,
        `- Current Release: ${latest ? `v${latest.version} (${formatDate(latest.publishedAt)})` : 'Coming soon'}`,
        ...(dmg ? [`- Direct DMG Download: ${dmg}`] : []),
        ...(latest ? [`- Release Notes: ${latest.url}`] : []),
        '',
        game.description,
        '',
        ...game.features.map((f) => `- **${f.title}**: ${f.body}`),
        '',
      ];
    }),
    '## Install via Steam',
    '',
    ...installSteps.map(([heading, body], index) => `${index + 1}. **${heading}**: ${body}`),
    '',
    '## FAQ',
    '',
    ...questions.flatMap(([q, a]) => [`### ${q}`, '', a, '']),
    '## Recent Releases',
    '',
    ...(releases.length > 0
      ? renderReleaseHistory('Quake on Mac', releases)
      : [
          `No public DMG releases are published yet. Track upcoming 1.0.0 releases at ${repoUrl}/releases.`,
        ]),
    '',
    '## Legal & Game Data Notice',
    '',
    '- Unofficial fan ports. Quake is a trademark of id Software.',
    '- No commercial game assets are included in any DMG download. Players supply their own legally owned data files from Steam, GOG, or original media (or use official free Shareware/Demo tiers where supported).',
    '- Configs and saves live in standard macOS Application Support paths outside the `.app` bundle.',
    '',
    '## Machine-Readable Endpoints & Sister Sites',
    '',
    `- [LLM Summary](${QUAKE_HUB_URL}/llms.txt): Concise index following llmstxt.org`,
    `- [Full Markdown Documentation](${QUAKE_HUB_URL}/llms-full.txt): This single-file document`,
    `- [Sitemap](${QUAKE_HUB_URL}/sitemap.xml): XML sitemap`,
    `- [onmac.io](${ONMAC_HUB_URL}/): Parent hub`,
    ...QUAKE_LIST.map((game) => `- [${game.name}](${game.url}/) ([llms-full.txt](${game.url}/llms-full.txt))`),
    '',
    '## Source & Contact',
    '',
    `- [GitHub Repository](${repoUrl}): Source code and releases`,
    `- [GitHub Issues](${repoUrl}/issues): Bug reports and feature requests`,
    `- [Support Discord](${SUPPORT_DISCORD_URL}): Support community`,
    ...contactLinksSection(),
  ];

  return `${lines.join('\n')}\n`;
}

export function renderQuakeGameLlms(options: QuakeGameLlmsOptions, variant: LlmsVariant): string {
  const { id, intro, offer, releases, modes, resources, questions, launch, discord } = options;
  const game = QUAKE_GAMES[id];
  const repoUrl = `https://github.com/${game.repo}`;
  const latest = releases[0];
  const dmg = latestDmgUrl(releases);
  const installPaths = getQuakeInstallPaths(id);
  const sisterGames = QUAKE_LIST.filter((other) => other.id !== id);
  const allQuestions: [string, string][] = [
    ...questions,
    [
      'Where can I get help?',
      `We provide most support on Discord (${SUPPORT_DISCORD_URL}). You can also open a GitHub issue at ${repoUrl}/issues.`,
    ],
  ];

  if (variant === 'summary') {
    const steamPath = installPaths[0];
    const altLabels = installPaths.slice(1).map((p) => p.label);
    const lines = [
      `# ${game.name}`,
      '',
      `> ${intro}. ${offer} ${game.description}`,
      '',
      '## Requirements',
      '',
      `- Processor: ${game.processorRequirements}`,
      `- Operating System: ${game.operatingSystem}`,
      `- Install Options: ${installPaths.map((p) => `${p.label} (${p.needs.join('; ')})`).join(' | ')}`,
      '',
      '## Native Engine Highlights',
      '',
      `- Engine: ${game.engine} (original ${game.year} release by ${game.originalDeveloper})`,
      ...game.features.map((f) => `- **${f.title}**: ${f.body}`),
      '',
      '## Current Release',
      '',
      ...(latest
        ? [
            `- Latest Version: v${latest.version} (${formatDate(latest.publishedAt)})`,
            ...(dmg ? [`- [Download ${game.title} ${latest.version} DMG](${dmg}): Direct macOS disk image`] : []),
            `- [Release Notes on GitHub](${latest.url}): Full changelog`,
            ...(latest.summary ? [`- Summary: ${latest.summary}`] : []),
          ]
        : [
            `- Status: Coming soon (planned v${launch.version})`,
            `- [GitHub Releases](${repoUrl}/releases): Follow upcoming releases`,
          ]),
      '',
      `## Install Steps (${steamPath.label})`,
      '',
      ...steamPath.steps.map(([heading, body], index) => `${index + 1}. **${heading}**: ${body}`),
      ...(altLabels.length > 0
        ? [
            '',
            `Alternative install paths documented in [llms-full.txt](${game.url}/llms-full.txt): ${altLabels.join(', ')}.`,
          ]
        : []),
      '',
      '## Documentation & Sister Sites',
      '',
      `- [Full Markdown Documentation](${game.url}/llms-full.txt): Complete page mirror with all install paths, game modes, FAQs, community links, and release notes`,
      `- [Quake on Mac Hub](${QUAKE_HUB_URL}/): All 5 native macOS Quake ports`,
      ...sisterGames.map((other) => `- [${other.name}](${other.url}/): ${other.tagline}`),
      `- [onmac.io](${ONMAC_HUB_URL}/): Parent hub for native Mac game ports`,
      '',
      '## Source & Contact',
      '',
      `- [GitHub Repository](${repoUrl}): Source code and releases`,
      `- [GitHub Issues](${repoUrl}/issues): Bug reports and support`,
      `- [Support Discord](${SUPPORT_DISCORD_URL}): onmac.io support server`,
      `- [${discord.name} Discord](${discord.url}): ${discord.text}`,
      ...contactLinksSection(),
    ];

    return `${lines.join('\n')}\n`;
  }

  const lines = [
    `# ${game.name} - Full Documentation`,
    '',
    `> ${intro}. ${offer} ${game.description}`,
    '',
    '## Overview & Requirements',
    '',
    `- Website: ${game.url}/`,
    `- Original Release: ${game.year} (${game.originalDeveloper})`,
    `- Engine Path: ${game.engine}`,
    `- Processor: ${game.processorRequirements}`,
    `- Operating System: ${game.operatingSystem}`,
    `- Requirements Summary: ${game.requirements}`,
    `- Current Release: ${latest ? `v${latest.version} (${formatDate(latest.publishedAt)})` : `Coming soon (planned v${launch.version})`}`,
    ...(dmg ? [`- Direct DMG Download: ${dmg}`] : []),
    '',
    '## Native Engine Highlights',
    '',
    ...game.features.map((f) => `- **${f.title}**: ${f.body}`),
    '',
    '## Game Modes',
    '',
    ...modes.map(([, type, title, description]) => `- **${title}** (${type}): ${description}`),
    '',
    '## Installation Guides',
    '',
    ...installPaths.flatMap((path) => [
      `### ${path.label}`,
      '',
      'Requirements:',
      `- ${game.processorRequirements}`,
      `- ${game.operatingSystem}`,
      `- ${path.needs[0]}`,
      `- ${path.needs[1]}`,
      '',
      'Steps:',
      ...path.steps.map(([heading, body], index) => `${index + 1}. **${heading}**: ${body}`),
      '',
    ]),
    '## Releases & Release Notes',
    '',
    ...renderReleaseHistory(game.title, releases, launch),
    '',
    '## FAQ',
    '',
    ...allQuestions.flatMap(([q, a]) => [`### ${q}`, '', a, '']),
    '## Legal & Game Data Notes',
    '',
    `- Unofficial fan port. ${game.title} is a trademark of id Software.`,
    '- This macOS app includes only the native Apple silicon engine and launcher. Commercial game assets are not bundled; players provide their own legally owned data files (or use official free Shareware/Demo tiers where supported).',
    '- No Rosetta or Wine is required; the binary runs natively on Apple Silicon (arm64) on macOS.',
    '- Configuration files and save data are stored in standard macOS Application Support directories outside the `.app` bundle so updates preserve user data.',
    '',
    '## Community & Resources',
    '',
    `- [${discord.name} Discord](${discord.url}): ${discord.text}`,
    ...resources.map(([name, description, url]) => `- [${name}](${url}): ${description}`),
    '',
    '## Machine-Readable Endpoints & Sister Sites',
    '',
    `- [LLM Summary](${game.url}/llms.txt): Concise index following llmstxt.org`,
    `- [Full Markdown Documentation](${game.url}/llms-full.txt): This single-file document`,
    `- [Sitemap](${game.url}/sitemap.xml): XML sitemap`,
    `- [Quake on Mac Hub](${QUAKE_HUB_URL}/) ([llms.txt](${QUAKE_HUB_URL}/llms.txt))`,
    ...sisterGames.map((other) => `- [${other.name}](${other.url}/) ([llms.txt](${other.url}/llms.txt))`),
    `- [onmac.io](${ONMAC_HUB_URL}/) ([llms.txt](${ONMAC_HUB_URL}/llms.txt))`,
    '',
    '## Source & Contact',
    '',
    `- [GitHub Repository](${repoUrl}): Source code and releases`,
    `- [GitHub Issues](${repoUrl}/issues): Bug reports and feature requests`,
    `- [Support Discord](${SUPPORT_DISCORD_URL}): onmac.io support community`,
    ...contactLinksSection(),
  ];

  return `${lines.join('\n')}\n`;
}

const STANDALONE_SISTER_SITES: [string, string, string][] = [
  ['onmac.io', `${ONMAC_HUB_URL}/`, 'Parent hub for Mac game ports and launchers'],
  ['Quake on Mac', `${QUAKE_HUB_URL}/`, 'Native Metal ports of all five Quake games'],
  ['Guild Wars 2 on Mac', `${GW2_SITE_URL}/`, 'Guild Wars 2 on Apple silicon'],
  ['SWTOR on Mac', `${SWTOR_SITE_URL}/`, 'Star Wars: The Old Republic on Apple silicon'],
  ['Star Wars Galaxies: Legends', SWGL_SITE_URL, 'Mac launcher for the SWG Legends community'],
];

function renderCurrentReleases(game: StandaloneGame, releases: ReleaseItem[]): string[] {
  const stable = releases.find((r) => !r.prerelease);
  const newest = releases[0];
  return [
    `- Latest stable: ${stable ? formatReleaseLine(game.name, stable) : 'No stable release listed yet'}`,
    ...(newest?.prerelease ? [`- Latest pre-release: ${formatReleaseLine(game.name, newest)}`] : []),
    `- [All releases](https://github.com/${game.repo}/releases): Downloads and changelogs on GitHub`,
  ];
}

export function renderStandaloneGameLlms(
  options: StandaloneGameLlmsOptions,
  variant: LlmsVariant,
): string {
  const { game, intro, requirements, engineStack, installSteps, questions, legalNotes = [] } = options;
  const releases = sortReleasesDesc(options.releases);
  const home = gameHomeUrl(game);
  const repoUrl = `https://github.com/${game.repo}`;
  const isFull = variant === 'full';
  const sisterSites = STANDALONE_SISTER_SITES.filter(([, url]) => url !== home);

  const lines = [
    `# ${game.name}${isFull ? ' - Full Documentation' : ''}`,
    '',
    `> ${intro} ${game.description}`,
    '',
    '## Requirements',
    '',
    `- Processor: ${game.processorRequirements}`,
    `- Operating System: macOS ${game.minMacOS} or later`,
    ...requirements.map((requirement) => `- ${requirement}`),
    '',
    '## Engine Stack',
    '',
    ...engineStack.map(([name, body]) => `- **${name}**: ${body}`),
    '',
    '## Current Releases',
    '',
    ...renderCurrentReleases(game, releases),
    '',
    '## Setup Steps',
    '',
    ...installSteps.map(([heading, body], index) => `${index + 1}. **${heading}**: ${body}`),
    '',
    '## Highlights',
    '',
    ...game.features.map((f) => `- **${f.title}**: ${f.body}`),
    '',
    ...(isFull
      ? [
          '## FAQ',
          '',
          ...questions.flatMap(([q, a]) => [`### ${q}`, '', a, '']),
          '## Release History',
          '',
          ...(releases.length > 0
            ? renderReleaseHistory(game.name, releases)
            : [`No releases are listed yet. Follow ${repoUrl}/releases.`]),
          '',
          ...(legalNotes.length > 0
            ? ['## Legal Notes', '', ...legalNotes.map((note) => `- ${note}`), '']
            : []),
        ]
      : []),
    '## Documentation & Sister Sites',
    '',
    `- [Homepage](${home}): Live landing page`,
    `- [LLM Summary](${home}llms.txt): Concise index following llmstxt.org`,
    `- [Full Markdown Documentation](${home}llms-full.txt): Setup, FAQ, and full release history in one file`,
    `- [Sitemap](${home}sitemap.xml): XML sitemap`,
    ...sisterSites.map(([name, url, description]) => `- [${name}](${url}): ${description}`),
    '',
    '## Source & Contact',
    '',
    `- [GitHub Repository](${repoUrl}): Source code and releases`,
    `- [GitHub Issues](${repoUrl}/issues): Bug reports and feature requests`,
    `- [Support Discord](${SUPPORT_DISCORD_URL}): onmac.io support community`,
    ...contactLinksSection(),
  ];

  return `${lines.join('\n')}\n`;
}

export function createMarkdownResponse(markdown: string): Response {
  return new Response(markdown, {
    headers: { 'Content-Type': 'text/markdown; charset=utf-8' },
  });
}

export function createHubLlmsResponse(variant: LlmsVariant): Response {
  return createMarkdownResponse(renderHubLlms(variant));
}

export function createQuakeHubLlmsResponse(
  options: QuakeHubLlmsOptions,
  variant: LlmsVariant,
): Response {
  return createMarkdownResponse(renderQuakeHubLlms(options, variant));
}

export function createQuakeGameLlmsResponse(
  options: QuakeGameLlmsOptions,
  variant: LlmsVariant,
): Response {
  return createMarkdownResponse(renderQuakeGameLlms(options, variant));
}

export function createStandaloneGameLlmsResponse(
  options: StandaloneGameLlmsOptions,
  variant: LlmsVariant,
): Response {
  return createMarkdownResponse(renderStandaloneGameLlms(options, variant));
}
