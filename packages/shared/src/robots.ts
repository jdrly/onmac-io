import { existsSync, readFileSync } from 'node:fs';
import { resolve } from 'node:path';

export const INDEX_ROBOTS_DIRECTIVE =
  'index, follow, max-image-preview:large, max-snippet:-1, max-video-preview:-1' as const;
export const NOINDEX_ROBOTS_DIRECTIVE = 'noindex, nofollow' as const;

export type RobotsDirective = typeof INDEX_ROBOTS_DIRECTIVE | typeof NOINDEX_ROBOTS_DIRECTIVE;

export function parseRobotsMeta(robotsTxt: string): RobotsDirective {
  let inWildcard = false;
  let seenRuleInGroup = false;
  let disallowsRoot = false;
  let allowsRoot = false;

  for (const rawLine of robotsTxt.split(/\r?\n/)) {
    const line = rawLine.replace(/#.*$/, '').trim();
    if (!line) continue;
    const colon = line.indexOf(':');
    if (colon === -1) continue;
    const key = line.slice(0, colon).trim().toLowerCase();
    const value = line.slice(colon + 1).trim();

    if (key === 'user-agent') {
      if (seenRuleInGroup) {
        inWildcard = false;
        seenRuleInGroup = false;
      }
      if (value === '*') inWildcard = true;
    } else {
      seenRuleInGroup = true;
      if (inWildcard && key === 'disallow' && value === '/') disallowsRoot = true;
      if (inWildcard && key === 'allow' && value === '/') allowsRoot = true;
    }
  }

  return disallowsRoot && !allowsRoot ? NOINDEX_ROBOTS_DIRECTIVE : INDEX_ROBOTS_DIRECTIVE;
}

export function readSiteRobotsMeta(site: string): RobotsDirective {
  const candidates = [
    resolve(process.cwd(), 'public', 'robots.txt'),
    resolve(process.cwd(), 'sites', site, 'public', 'robots.txt'),
  ];
  const filePath = candidates.find((candidate) => existsSync(candidate));
  if (!filePath) {
    throw new Error(`Could not locate public/robots.txt for site "${site}"`);
  }
  return parseRobotsMeta(readFileSync(filePath, 'utf8'));
}
