import { rm, writeFile } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import {
  fetchRepoReleases,
  filterPublishedReleases,
  isGitHubApiUrl,
  isHttpsUrl,
  type GitHubRelease,
  type GitHubReleaseAsset,
} from './releases.ts';

export const APPCAST_FILENAME = 'appcast.xml';
export const APPCAST_CONTENT_TYPE = 'application/xml; charset=utf-8';
export const APPCAST_CACHE_CONTROL = 'public, max-age=0, must-revalidate';

const MAX_APPCAST_BYTES = 1024 * 1024;
const MAX_REDIRECTS = 5;
const REDIRECT_STATUSES = new Set([301, 302, 303, 307, 308]);

const MISSING_APPCAST_ROUTES = `${JSON.stringify(
  {
    version: 1,
    include: [`/${APPCAST_FILENAME}`],
    exclude: [],
  },
  null,
  2,
)}\n`;

const MISSING_APPCAST_WORKER = `export default {
  fetch(request, env) {
    if (new URL(request.url).pathname === '/${APPCAST_FILENAME}') {
      return new Response(request.method === 'HEAD' ? null : 'Not Found\\n', {
        status: 404,
        headers: {
          'Content-Type': 'text/plain; charset=utf-8',
          'Cache-Control': '${APPCAST_CACHE_CONTROL}',
        },
      });
    }
    return env.ASSETS.fetch(request);
  },
};
`;

export interface LoadAppcastOptions {
  repo: string;
  tagPrefix?: string;
  assetName?: string;
  token?: string;
  strictRateLimit?: boolean;
}

export interface SelectedAppcastAsset {
  release: GitHubRelease;
  asset: GitHubReleaseAsset;
}

export interface AppcastResult {
  bytes: Uint8Array;
  tagName: string;
  publishedAt: string;
  assetUrl: string;
}

export interface SparkleAppcastIntegration {
  name: string;
  hooks: {
    'astro:server:setup': (options: {
      server: {
        middlewares: {
          use: (
            fn: (
              req: { url?: string; method?: string },
              res: {
                statusCode: number;
                setHeader: (name: string, value: string) => void;
                end: (chunk?: string | Uint8Array) => void;
              },
              next: (err?: unknown) => void,
            ) => void,
          ) => void;
        };
      };
    }) => void;
    'astro:build:done': (options: {
      dir: URL;
      logger: { info: (message: string) => void; warn: (message: string) => void };
    }) => Promise<void>;
  };
}

function stripCommentsAndCdata(input: string): string {
  let out = '';
  let cursor = 0;

  while (cursor < input.length) {
    const commentStart = input.indexOf('<!--', cursor);
    const cdataStart = input.indexOf('<![CDATA[', cursor);

    let nextStart = -1;
    let openLen = 0;
    let closeToken = '';
    let label = '';

    if (commentStart !== -1 && (cdataStart === -1 || commentStart < cdataStart)) {
      nextStart = commentStart;
      openLen = 4;
      closeToken = '-->';
      label = 'XML comment';
    } else if (cdataStart !== -1) {
      nextStart = cdataStart;
      openLen = 9;
      closeToken = ']]>';
      label = 'CDATA section';
    } else {
      out += input.slice(cursor);
      break;
    }

    out += input.slice(cursor, nextStart);
    const end = input.indexOf(closeToken, nextStart + openLen);
    if (end === -1) {
      throw new Error(`Invalid Sparkle appcast: unclosed ${label}`);
    }
    cursor = end + closeToken.length;
  }

  return out;
}

function readXmlAttribute(attrs: string, name: string): string | null {
  const escaped = name.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  const match = attrs.match(new RegExp(`(?:^|\\s)${escaped}\\s*=\\s*(?:"([^"]*)"|'([^']*)')`));
  if (!match) return null;
  return match[1] ?? match[2] ?? '';
}

export function validateSparkleAppcast(bytes: Uint8Array): void {
  if (bytes.byteLength === 0) {
    throw new Error('Invalid Sparkle appcast: empty response');
  }
  if (bytes.byteLength > MAX_APPCAST_BYTES) {
    throw new Error(`Invalid Sparkle appcast: exceeds ${MAX_APPCAST_BYTES} bytes`);
  }

  let text: string;
  try {
    text = new TextDecoder('utf-8', { fatal: true, ignoreBOM: true }).decode(bytes);
  } catch {
    throw new Error('Invalid Sparkle appcast: invalid UTF-8');
  }

  if (text.includes('\0')) {
    throw new Error('Invalid Sparkle appcast: contains NUL byte');
  }

  if (text.startsWith('\uFEFF')) {
    text = text.slice(1);
  }

  let stripped = stripCommentsAndCdata(text);

  if (/<!\s*(DOCTYPE|ENTITY)\b/i.test(stripped)) {
    throw new Error('Invalid Sparkle appcast: DOCTYPE and ENTITY declarations are not allowed');
  }

  stripped = stripped.trim();
  if (stripped.startsWith('<?xml')) {
    const declEnd = stripped.indexOf('?>');
    if (declEnd === -1) {
      throw new Error('Invalid Sparkle appcast: unclosed XML declaration');
    }
    stripped = stripped.slice(declEnd + 2).trim();
  }

  if (!/^<rss\b[^>]*>/.test(stripped) || !/<\/rss>$/.test(stripped)) {
    throw new Error('Invalid Sparkle appcast: root element must be <rss>...</rss>');
  }

  if (!/<channel\b[^>]*>/.test(stripped) || !/<\/channel>/.test(stripped)) {
    throw new Error('Invalid Sparkle appcast: missing <channel> element');
  }

  if (!/<item\b[^>]*>/.test(stripped) || !/<\/item>/.test(stripped)) {
    throw new Error('Invalid Sparkle appcast: missing <item> element');
  }

  const enclosures = [...stripped.matchAll(/<enclosure\b([^>]*)>/g)];
  if (enclosures.length === 0) {
    throw new Error('Invalid Sparkle appcast: missing <enclosure> element');
  }

  for (const match of enclosures) {
    const attrs = match[1];
    const url = readXmlAttribute(attrs, 'url');
    if (!url || !isHttpsUrl(url)) {
      throw new Error('Invalid Sparkle appcast: enclosure must have an https url');
    }
    const signature = readXmlAttribute(attrs, 'sparkle:edSignature');
    if (!signature || !/^[A-Za-z0-9+/]+=*$/.test(signature.trim())) {
      throw new Error('Invalid Sparkle appcast: enclosure must have a valid sparkle:edSignature');
    }
  }
}

function comparePublishedDesc(a: GitHubRelease, b: GitHubRelease): number {
  const timeA = Date.parse(a.published_at);
  const timeB = Date.parse(b.published_at);
  const validA = Number.isFinite(timeA);
  const validB = Number.isFinite(timeB);
  if (validA && validB) return timeB - timeA;
  if (validA) return -1;
  if (validB) return 1;
  return 0;
}

function hasUsableAssetUrl(asset: GitHubReleaseAsset, hasToken: boolean): boolean {
  return Boolean(
    (hasToken && asset.url && isGitHubApiUrl(asset.url)) ||
      isHttpsUrl(asset.browser_download_url),
  );
}

export function selectLatestAppcastAsset(
  releases: ReadonlyArray<GitHubRelease>,
  tagPrefix?: string,
  assetName = APPCAST_FILENAME,
  hasToken = false,
): SelectedAppcastAsset | null {
  const matching = filterPublishedReleases(releases, tagPrefix).sort(comparePublishedDesc);
  if (matching.length === 0) return null;

  for (let i = 0; i < matching.length; i += 1) {
    const release = matching[i];
    const asset = release.assets.find(
      (a) => a.name === assetName && hasUsableAssetUrl(a, hasToken),
    );
    if (asset) {
      if (i > 0) {
        console.warn(
          `[onmac/shared] Latest release ${matching[0].tag_name} has no ${assetName} asset; using ${release.tag_name}`,
        );
      }
      return { release, asset };
    }
  }

  console.warn(
    `[onmac/shared] Matching release ${matching[0].tag_name} has no ${assetName} asset`,
  );
  return null;
}

async function fetchAssetBytes(asset: GitHubReleaseAsset, token?: string): Promise<{
  bytes: Uint8Array;
  assetUrl: string;
}> {
  const useApiUrl = Boolean(token && asset.url && isGitHubApiUrl(asset.url));
  const initialUrl = useApiUrl ? asset.url! : asset.browser_download_url;
  if (!isHttpsUrl(initialUrl)) {
    throw new Error(`Invalid appcast asset URL for ${asset.name}`);
  }

  let currentUrl = initialUrl;
  let res: Response | null = null;

  for (let hop = 0; hop <= MAX_REDIRECTS; hop += 1) {
    const headers: Record<string, string> = {};
    if (hop === 0 && useApiUrl && isGitHubApiUrl(currentUrl)) {
      headers.Accept = 'application/octet-stream';
      headers.Authorization = `Bearer ${token}`;
    } else {
      headers.Accept = 'application/xml, application/octet-stream;q=0.9, */*;q=0.8';
    }

    res = await fetch(currentUrl, { headers, redirect: 'manual' });
    if (!REDIRECT_STATUSES.has(res.status)) break;

    const location = res.headers.get('location');
    if (!location) {
      throw new Error(`Redirect without Location header while fetching ${asset.name}`);
    }
    const nextUrl = new URL(location, currentUrl).href;
    if (!isHttpsUrl(nextUrl)) {
      throw new Error(`Refusing non-HTTPS redirect while fetching ${asset.name}`);
    }
    currentUrl = nextUrl;
    if (hop === MAX_REDIRECTS) {
      throw new Error(`Too many redirects while fetching ${asset.name}`);
    }
  }

  if (!res || !res.ok) {
    const status = res ? `${res.status} ${res.statusText}` : 'no response';
    throw new Error(`Failed to fetch ${asset.name} from ${initialUrl}: ${status}`);
  }

  const contentLength = res.headers.get('content-length');
  if (contentLength !== null) {
    const parsedLength = Number(contentLength);
    if (Number.isFinite(parsedLength) && parsedLength > MAX_APPCAST_BYTES) {
      throw new Error(`Invalid Sparkle appcast: exceeds ${MAX_APPCAST_BYTES} bytes`);
    }
  }

  const bytes = new Uint8Array(await res.arrayBuffer());
  validateSparkleAppcast(bytes);
  return { bytes, assetUrl: initialUrl };
}

export async function loadLatestAppcast(options: LoadAppcastOptions): Promise<AppcastResult | null> {
  const {
    repo,
    tagPrefix,
    assetName = APPCAST_FILENAME,
    token = process.env.GITHUB_TOKEN,
    strictRateLimit = process.env.ONMAC_STRICT_RELEASES === '1' ||
      process.env.ONMAC_STRICT_RELEASES === 'true',
  } = options;

  const releases = await fetchRepoReleases(repo, token, strictRateLimit);
  const selected = selectLatestAppcastAsset(releases, tagPrefix, assetName, Boolean(token));
  if (!selected) return null;

  const { bytes, assetUrl } = await fetchAssetBytes(selected.asset, token);
  return {
    bytes,
    tagName: selected.release.tag_name,
    publishedAt: selected.release.published_at,
    assetUrl,
  };
}

export async function writeStaticAppcast(
  outDir: string | URL,
  appcast: AppcastResult | null,
): Promise<void> {
  const dir = typeof outDir === 'string' ? outDir : fileURLToPath(outDir);
  const appcastPath = path.join(dir, APPCAST_FILENAME);
  const routesPath = path.join(dir, '_routes.json');
  const workerPath = path.join(dir, '_worker.js');

  if (appcast) {
    await writeFile(appcastPath, appcast.bytes);
    await rm(routesPath, { force: true });
    await rm(workerPath, { force: true });
    return;
  }

  await rm(appcastPath, { force: true });
  await writeFile(routesPath, MISSING_APPCAST_ROUTES, 'utf8');
  await writeFile(workerPath, MISSING_APPCAST_WORKER, 'utf8');
}

export function sparkleAppcast(options: LoadAppcastOptions): SparkleAppcastIntegration {
  return {
    name: '@onmac/sparkle-appcast',
    hooks: {
      'astro:server:setup': ({ server }) => {
        server.middlewares.use((req, res, next) => {
          const pathname = req.url ? new URL(req.url, 'http://localhost').pathname : '';
          if (pathname !== `/${APPCAST_FILENAME}`) {
            next();
            return;
          }
          if (req.method !== 'GET' && req.method !== 'HEAD') {
            res.statusCode = 405;
            res.setHeader('Allow', 'GET, HEAD');
            res.setHeader('Content-Type', 'text/plain; charset=utf-8');
            res.end('Method Not Allowed\n');
            return;
          }

          loadLatestAppcast(options)
            .then((appcast) => {
              res.setHeader('Cache-Control', APPCAST_CACHE_CONTROL);
              if (!appcast) {
                res.statusCode = 404;
                res.setHeader('Content-Type', 'text/plain; charset=utf-8');
                res.end(req.method === 'HEAD' ? undefined : 'Not Found\n');
                return;
              }
              res.statusCode = 200;
              res.setHeader('Content-Type', APPCAST_CONTENT_TYPE);
              res.end(req.method === 'HEAD' ? undefined : appcast.bytes);
            })
            .catch(next);
        });
      },
      'astro:build:done': async ({ dir, logger }) => {
        const appcast = await loadLatestAppcast(options);
        await writeStaticAppcast(dir, appcast);
        if (appcast) {
          logger.info(
            `Wrote ${APPCAST_FILENAME} from ${appcast.tagName} (${appcast.bytes.byteLength} bytes)`,
          );
        } else {
          logger.info(
            `No matching ${APPCAST_FILENAME} release asset for ${options.tagPrefix ?? options.repo}; configured HTTP 404 for /${APPCAST_FILENAME}`,
          );
        }
      },
    },
  };
}
