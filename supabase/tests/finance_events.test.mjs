import test from 'node:test';import assert from 'node:assert/strict';
import {validFinanceSignature,financeEvent} from '../functions/_shared/finance_events.ts';
const secret='integration-test-secret-32-characters';
const event={eventId:'11111111-1111-4111-8111-111111111111',installmentId:'22222222-2222-4222-8222-222222222222',amount:'40.50',paidOn:'2026-11-27',currency:'USD'};
test('assinatura financeira autentica payload, timestamp e segredo sem aceitar replay antigo',async()=>{
 const timestamp=String(Math.floor(Date.now()/1000)),raw=JSON.stringify(event);
 const key=await crypto.subtle.importKey('raw',new TextEncoder().encode(secret),{name:'HMAC',hash:'SHA-256'},false,['sign']);
 const signature=Buffer.from(await crypto.subtle.sign('HMAC',key,new TextEncoder().encode(`${timestamp}.${raw}`))).toString('hex');
 assert(await validFinanceSignature(raw,timestamp,signature,secret));assert(!await validFinanceSignature(raw+' ',timestamp,signature,secret));
 assert(!await validFinanceSignature(raw,timestamp,signature,'wrong-secret-that-is-also-long-enough'));
 assert(!await validFinanceSignature(raw,timestamp,signature,secret,Date.now()+301000));assert(!await validFinanceSignature(raw,timestamp,'short',secret));
});
test('evento exige referência estável, centavos, data real e moeda explícita',()=>{
 assert.equal(financeEvent(event).p_amount,'40.50');
 for(const override of [{amount:'1.001'},{amount:'1e5'},{amount:'0'},{currency:'EUR'},{paidOn:'2026-02-30'},{installmentId:'random'},{eventId:null}])assert.throws(()=>financeEvent({...event,...override}));
});
