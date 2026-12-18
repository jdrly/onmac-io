import type { APIRoute } from 'astro';
import { hubOverview } from '../llms';

export const GET: APIRoute = () => hubOverview('summary');
