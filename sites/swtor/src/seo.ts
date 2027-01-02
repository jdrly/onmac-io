import {
  createMarkdownResponse,
  renderStandaloneGameLlms,
  serializeStructuredData,
  type LlmsVariant,
  type ReleaseItem,
  type StandaloneGame,
} from '@onmac/shared';
import {
  APP_NAME,
  DISCLAIMER,
  GAME_NAME,
  IMAGE_ALT,
  REPO,
  SITE_DESCRIPTION,
  SITE_TITLE,
  SITE_URL,
  features,
  minMacOS,
  questions,
  steps,
} from './data';
import { getReleases } from './releases';

const standaloneGame = (stable: string | undefined): StandaloneGame => ({
  id: 'swtor',
  name: APP_NAME,
  url: SITE_URL,
  repo: REPO,
  tagline: 'Up to 2× the FPS of the official SWTOR Mac app.',
  description: SITE_DESCRIPTION,
  minMacOS: minMacOS(stable),
  processorRequirements: 'Apple silicon',
  requirements: `Official ${GAME_NAME} Mac app and a SWTOR account`,
  features: features.map(({ title, body }) => ({ title, body })),
  keywords: 'SWTOR Mac, Star Wars The Old Republic Mac, Apple silicon, Metal, MetalFX, DirectX',
  applicationSubCategory: 'MMORPG',
  licensePath: 'LICENSE',
});

export const structuredData = (latest: ReleaseItem | undefined, dateModified: Date | undefined) =>
  serializeStructuredData({
    siteName: APP_NAME,
    siteDescription: SITE_DESCRIPTION,
    siteUrl: SITE_URL,
    pageTitle: SITE_TITLE,
    imageAlt: IMAGE_ALT,
    dateModified,
    apps: [{ game: standaloneGame(latest?.version), latest }],
    faq: questions(latest?.version).map(([q, a]) => ({ q, a: [a] })),
  });

export async function llmsResponse(variant: LlmsVariant): Promise<Response> {
  const { releases, latest, candidate } = await getReleases();
  const markdown = renderStandaloneGameLlms(
    {
      game: standaloneGame(latest?.version),
      intro: `Free, open-source launcher for ${GAME_NAME} with up to 2× the FPS of the official SWTOR Mac app. Results vary by Mac, graphics settings and in-game location.`,
      requirements: [
        'Official SWTOR Mac app from [swtor.com](https://www.swtor.com/), opened once',
        'SWTOR account',
        ...(candidate ? [`macOS ${minMacOS(candidate.version)} for ${candidate.version}`] : []),
      ],
      engineStack: [
        ['DirectX 9', '[d9mt](https://github.com/jdrly/d9mt) translates Direct3D 9 to Metal. This is the default renderer and supports MetalFX Upscaling.'],
        ['DirectX 12', '[Mullion](https://github.com/jdrly/mullion) translates Direct3D 12 to Metal. Needs macOS 26.4 or later.'],
        ['Wine', 'Runs the Windows game client behind the official launcher.'],
      ],
      installSteps: steps.map(([title, body]) => [title, body]),
      questions: questions(latest?.version),
      releases: candidate ? [candidate, ...releases] : releases,
      legalNotes: [
        DISCLAIMER,
        `${APP_NAME} is not made, endorsed or supported by Broadsword, EA, Lucasfilm or Disney.`,
      ],
    },
    variant,
  );
  return createMarkdownResponse(
    markdown
      .split('\n')
      .filter((line) => !line.includes('swonmac.com'))
      .join('\n'),
  );
}
