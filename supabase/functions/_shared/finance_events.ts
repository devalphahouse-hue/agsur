export async function validFinanceSignature(raw: string, timestamp: string, signature: string, secret: string, now = Date.now()): Promise<boolean> {
  if (!/^\d{10}$/.test(timestamp) || !/^[0-9a-f]{64}$/i.test(signature) || secret.length < 32 || Math.abs(now / 1000 - Number(timestamp)) > 300) return false;
  const key = await crypto.subtle.importKey('raw', new TextEncoder().encode(secret), { name: 'HMAC', hash: 'SHA-256' }, false, ['verify']);
  const bytes = Uint8Array.from(signature.match(/../g)!, (s) => Number.parseInt(s, 16));
  return crypto.subtle.verify('HMAC', key, bytes, new TextEncoder().encode(`${timestamp}.${raw}`));
}
export function financeEvent(input: unknown) {
  if (!input || typeof input !== 'object') throw new Error('invalid_event');
  const value = input as Record<string, unknown>;
  const uuid = /^[a-f0-9]{8}-[a-f0-9]{4}-[1-5][a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/i;
  if (typeof value.eventId !== 'string' || !uuid.test(value.eventId) || typeof value.installmentId !== 'string' || !uuid.test(value.installmentId)
    || typeof value.amount !== 'string' || !/^\d{1,12}(\.\d{1,2})?$/.test(value.amount) || Number(value.amount) <= 0
    || typeof value.paidOn !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(value.paidOn) || !Number.isFinite(Date.parse(value.paidOn))
    || new Date(value.paidOn).toISOString().slice(0, 10) !== value.paidOn || !['BRL', 'USD'].includes(String(value.currency))) throw new Error('invalid_event');
  return { p_request_id: value.eventId, p_installment: value.installmentId, p_amount: value.amount, p_on: value.paidOn, p_currency: value.currency };
}
