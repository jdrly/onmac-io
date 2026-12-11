import type { APIRoute } from 'astro';
import { createSitemapResponse } from '@onmac/shared';

export const GET: APIRoute = async ({ site }) => createSitemapResponse(site);
