import type { APIRoute } from 'astro';
import { llmsResponse } from '../seo';

export const GET: APIRoute = () => llmsResponse('summary');
