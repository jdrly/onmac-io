import {
  AUTHOR_EMAIL,
  AUTHOR_NAME,
  AUTHOR_WEBSITE_URL,
  AUTHOR_X_URL,
  GITHUB_PROFILE_URL,
  ONMAC_HUB_URL,
  SUPPORT_DISCORD_URL,
  createMarkdownResponse,
  type LlmsVariant,
} from '@onmac/shared';
import { games } from './games';

export function hubOverview(variant: LlmsVariant) {
  const links = games.flatMap(({ title, url, description }) => {
    if (!url) return [];
    const detail = variant === 'full' ? `: ${description.replaceAll('\n', ' ')}` : '';
    return [`- [${title}](${url})${detail}`];
  });

  return createMarkdownResponse(`# onmac.io

> My favorite PC games ported to macOS. Game ports and launchers for Macs with Apple silicon by ${AUTHOR_NAME}.

## Available games

${links.join('\n')}

## Author and contact

- [${AUTHOR_NAME}](${AUTHOR_WEBSITE_URL})
- [${AUTHOR_EMAIL}](mailto:${AUTHOR_EMAIL})
- [GitHub](${GITHUB_PROFILE_URL})
- [X](${AUTHOR_X_URL})
- [Discord](${SUPPORT_DISCORD_URL})

## Site

- [Homepage](${ONMAC_HUB_URL}/)
- [Support the project](${ONMAC_HUB_URL}/#support)
- [LLM summary](${ONMAC_HUB_URL}/llms.txt)
- [Full Markdown overview](${ONMAC_HUB_URL}/llms-full.txt)
- [Sitemap](${ONMAC_HUB_URL}/sitemap.xml)
`);
}
