import { createClient } from 'npm:@supabase/supabase-js@2.119.2';
import { financeEvent, validFinanceSignature } from '../_shared/finance_events.ts';
const reply = (status: number, data: unknown) => new Response(JSON.stringify(data), { status, headers: { 'Content-Type': 'application/json', 'Cache-Control': 'no-store' } });
// Server-to-server adapter. An external billing provider must explicitly supply
// this signed event format; no banking credentials are ever embedded in the app.
Deno.serve(async (req) => {
  if (req.method !== 'POST') return reply(405, { error: 'method_not_allowed' });
  const secret = Deno.env.get('FINANCE_EVENTS_SECRET');
  if (!secret || secret.length < 32) return reply(503, { error: 'finance_events_not_configured' });
  if (Number(req.headers.get('content-length') ?? 0) > 4096) return reply(413, { error: 'invalid_event' });
  try {
    const raw = await req.text();
    if (raw.length > 4096) return reply(413, { error: 'invalid_event' });
    if (!await validFinanceSignature(raw, req.headers.get('x-finance-timestamp') ?? '', req.headers.get('x-finance-signature') ?? '', secret)) return reply(401, { error: 'invalid_signature' });
    let params; try { params = financeEvent(JSON.parse(raw)); } catch { return reply(400, { error: 'invalid_event' }); }
    const db = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, { auth: { persistSession: false } });
    const { data, error } = await db.rpc('s3_receive_payment_event', params);
    if (error) return reply(['P0001', '23503', '23514', '22003', '22P02', '22007'].includes(error.code) ? 422 : 503, { error: 'payment_not_recorded' });
    return reply(200, { paymentId: data });
  } catch { return reply(503, { error: 'payment_not_recorded' }); }
});
