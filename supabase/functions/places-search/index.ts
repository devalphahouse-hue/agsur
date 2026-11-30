import { createClient } from 'npm:@supabase/supabase-js@2.119.2';
import { PlacesError, searchInput, searchPlaces } from '../_shared/places.ts';
const headers = { 'Access-Control-Allow-Origin': '*', 'Access-Control-Allow-Headers': 'authorization,apikey,content-type,x-client-info', 'Access-Control-Allow-Methods': 'POST,OPTIONS', 'Content-Type': 'application/json', 'Cache-Control': 'no-store' };
const reply = (status: number, data: unknown) => new Response(JSON.stringify(data), { status, headers });
Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers });
  if (req.method !== 'POST') return reply(405, { error: 'method_not_allowed' });
  try {
    const auth = req.headers.get('authorization') ?? '';
    if (!auth.startsWith('Bearer ')) return reply(401, { error: 'invalid_session' });
    const db = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_ANON_KEY')!, { global: { headers: { Authorization: auth } }, auth: { persistSession: false } });
    const { data: user, error: sessionError } = await db.auth.getUser();
    if (sessionError || !user.user) return reply(401, { error: 'invalid_session' });
    if (Number(req.headers.get('content-length') ?? 0) > 8192) return reply(413, { error: 'invalid_search' });
    const raw = await req.text();
    if (raw.length > 8192) return reply(413, { error: 'invalid_search' });
    let body; try { body = searchInput(JSON.parse(raw)); } catch { return reply(400, { error: 'invalid_search' }); }
    const { data: allowed, error } = await db.rpc('s3_claim_places_search');
    if (error) return reply(error.code === '42501' ? 403 : 503, { error: 'search_not_available' });
    if (!allowed) return reply(429, { error: 'search_rate_limit' });
    const key = Deno.env.get('GOOGLE_PLACES_API_KEY');
    if (!key) return reply(503, { error: 'google_places_not_configured' });
    return reply(200, await searchPlaces(body, key));
  } catch (error) {
    if (error instanceof PlacesError) return reply(error.status, { error: error.code });
    return reply(502, { error: 'search_unavailable' });
  }
});
