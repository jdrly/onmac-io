import type { APIRoute } from 'astro';
import { createHubLlmsResponse } from '@onmac/shared';

export const GET: APIRoute = () => createHubLlmsResponse('summary');
