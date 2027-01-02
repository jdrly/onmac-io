import type { APIRoute } from 'astro';
import { gw2Llms } from '../llms.ts';

export const GET: APIRoute = () => gw2Llms('summary');
