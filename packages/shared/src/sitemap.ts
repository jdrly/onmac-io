function escapeXml(value: string): string {
  return value
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&apos;');
}

export function createSitemapResponse(site: URL | undefined, lastmodDate?: Date): Response {
  const loc = escapeXml(new URL('/', site ?? 'https://onmac.io').href);
  const validDate =
    lastmodDate && !Number.isNaN(lastmodDate.getTime()) ? lastmodDate : new Date();
  const body = `<?xml version="1.0" encoding="UTF-8"?>
<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
  <url>
    <loc>${loc}</loc>
    <lastmod>${validDate.toISOString()}</lastmod>
  </url>
</urlset>
`;
  return new Response(body, {
    headers: { 'Content-Type': 'application/xml; charset=utf-8' },
  });
}
