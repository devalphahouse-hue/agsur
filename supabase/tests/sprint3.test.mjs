import test from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
const {PGlite}=await import(process.env.PGLITE_MODULE??'@electric-sql/pglite');
const master='11111111-1111-4111-8111-111111111111',seller='22222222-2222-4222-8222-222222222222',manager='33333333-3333-4333-8333-333333333333';
async function setup(){
 const db=new PGlite();
 await db.exec(`create role anon;create role authenticated;create role service_role bypassrls;
 create schema auth;create function auth.uid() returns uuid language sql as $$select nullif(current_setting('test.uid',true),'')::uuid$$;
 create function public.auth_is_service_request() returns boolean language sql as $$select coalesce(current_setting('test.service',true),'false')='true'$$;
 create table public.users(id uuid primary key,profile_type text,status text default 'approved',is_deleted boolean default false,is_active boolean default true,access_level text);
 create table public.sales(id uuid primary key);
 create table public.leads(id uuid primary key default gen_random_uuid(),name text not null,last_name text,fullname text,cpf text,email text,phone text,city text,state text,company_name text,active boolean,is_deleted boolean,created_by uuid,seller_id uuid);
 grant select on public.leads to authenticated;
 insert into public.users(id,profile_type,access_level) values('${master}','Admin Master',null),('${seller}','Vendedor',null),('${manager}','Vendedor','vendedor_admin');`);
 for(const file of ['20261127120000_sprint3_finance.sql','20261127121000_sprint3_prospecting.sql'])await db.exec(await readFile(new URL(`../migrations/${file}`,import.meta.url),'utf8'));
 await use(db,master);
 const a=await rpc(db,'select public.s3_save_dimension($1,$2) id',['account','Vendas']);
 const c=await rpc(db,'select public.s3_save_dimension($1,$2) id',['cost_center','Operação']);
 const today=(await db.query("select (now() at time zone 'America/Sao_Paulo')::date::text today")).rows[0].today;
 return {db,a:a.id,c:c.id,today};
}
async function use(db,id,service=false){await db.exec('reset role');await db.query("select set_config('test.uid',$1,false),set_config('test.service',$2,false)",[id??'',String(service)]);await db.exec(`set role ${service?'service_role':'authenticated'}`);}
async function rpc(db,sql,args=[]){return (await db.query(sql,args)).rows[0];}
const uid=()=>crypto.randomUUID();
async function create(ctx,overrides={}){const p={key:uid(),kind:'receivable',title:'Venda',currency:'USD',amount:'100.00',first:ctx.today,count:1,fine:0,interest:0,...overrides};const {id}=await rpc(ctx.db,'select public.s3_create_entry($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11) id',[p.key,p.kind,p.title,p.currency,p.amount,ctx.a,ctx.c,p.first,p.count,p.fine,p.interest]);return id;}
async function installments(db,id){return (await db.query('select * from public.finance_installments where entry_id=$1 order by installment_no',[id])).rows;}
async function pay(db,id,amount,date,key=uid(),source='manual'){return (await rpc(db,'select public.s3_record_payment($1,$2,$3,$4,$5) id',[key,id,amount,date,source])).id;}
async function workspace(ctx,currency='USD'){return (await rpc(ctx.db,"select public.s3_finance_workspace($1,'2000-01-01','2009-01-01') v",[currency])).v;}
async function view(ctx,currency='USD'){return (await rpc(ctx.db,"select public.s3_finance_workspace($1,$2::date-365,$2::date+365) v",[currency,ctx.today])).v;}

test('centavos e vencimentos mensais preservam o dia original e o total',async()=>{const x=await setup();try{
 const id=await create(x,{amount:'100.00',first:'2028-01-31',count:3});const rows=await installments(x.db,id);
 assert.deepEqual(rows.map(r=>r.due_on.toISOString().slice(0,10)),['2028-01-31','2028-02-29','2028-03-31']);assert.deepEqual(rows.map(r=>r.amount),['33.33','33.33','33.34']);
 const key=uid();assert.equal(await create(x,{key}),await create(x,{key}));await assert.rejects(create(x,{key,amount:'99'}),/Identificador/);
 await assert.rejects(create(x,{amount:'0.01',count:2}),/inválido/);await assert.rejects(create(x,{amount:'1.001'}),/inválido/);
}finally{await x.db.close();}});

test('baixa parcial liquida encargos antes do principal, sem repetir multa',async()=>{const x=await setup();try{
 const due=(await rpc(x.db,'select ($1::date-10)::text d',[x.today])).d;
 const id=await create(x,{first:due,fine:2,interest:0.1});const [i]=await installments(x.db,id);
 const quote=(await rpc(x.db,'select public.s3_payment_quote($1,$2) q',[i.id,x.today])).q;assert.equal(quote.balance,103);
 const key=uid();const first=await pay(x.db,i.id,40,x.today,key);assert.equal(await pay(x.db,i.id,40,x.today,key),first);
 let rows=await installments(x.db,id);assert.equal(Number(rows[0].principal_paid),37);assert.equal(Number(rows[0].fee_balance),0);
 await assert.rejects(pay(x.db,i.id,39,x.today,key),/Identificador/);await assert.rejects(pay(x.db,i.id,64,x.today),/excede/);
 await pay(x.db,i.id,63,x.today);const result=await view(x);assert.equal(result.summary.received,103);assert.equal(result.rows[0].status,'paid');assert.equal(result.rows[0].quote.balance,0);
}finally{await x.db.close();}});

test('juros após pagamento parcial incidem só sobre principal remanescente',async()=>{const x=await setup();try{
 const {due,yesterday}=await rpc(x.db,'select ($1::date-10)::text due,($1::date-1)::text yesterday',[x.today]);
 const id=await create(x,{first:due,fine:2,interest:0.1});const [i]=await installments(x.db,id);
 await pay(x.db,i.id,40,yesterday);
 const q=(await rpc(x.db,'select public.s3_payment_quote($1,$2) q',[i.id,x.today])).q;
 assert.equal(q.principal,62.9);assert.equal(q.fine,0);assert.equal(q.interest,0.06);assert.equal(q.balance,62.96);
 await assert.rejects(pay(x.db,i.id,1,due),/anterior/);
 await pay(x.db,i.id,'62.96',x.today);assert.equal((await view(x)).summary.received,102.96);
}finally{await x.db.close();}});

test('estorno exige ordem inversa, mantém auditoria e permite cancelar sem perda de histórico',async()=>{const x=await setup();try{
 const id=await create(x);const [i]=await installments(x.db,id);const p1=await pay(x.db,i.id,40,x.today),p2=await pay(x.db,i.id,60,x.today);
 await assert.rejects(x.db.query('select public.s3_reverse_payment($1,$2)',[p1,'Correção']),/mais recente/);
 await assert.rejects(x.db.query('select public.s3_void_entry($1,$2)',[id,'Correção']),/Estorne/);
 for(const p of [p2,p1,p1])await x.db.query('select public.s3_reverse_payment($1,$2)',[p,'Correção']);
 assert.equal((await view(x)).summary.received,0);assert.equal(Number((await installments(x.db,id))[0].principal_paid),0);
 const history=(await x.db.query('select * from public.s3_payment_history($1)',[i.id])).rows;assert.equal(history.length,2);assert(history.every(p=>p.reversed_at));
 await x.db.query('select public.s3_void_entry($1,$2)',[id,'Cancelado por correção']);assert.equal((await view(x)).rows[0].status,'void');assert.equal((await view(x)).summary.expected_in,0);
 await assert.rejects(pay(x.db,i.id,1,x.today),/cancelada/);
}finally{await x.db.close();}});

test('moedas, contas a pagar e fluxo por data da baixa não se misturam',async()=>{const x=await setup();try{
 const usd=await create(x),brl=await create(x,{currency:'BRL',amount:250}),out=await create(x,{kind:'payable',amount:30});
 for(const [id,amount] of [[usd,100],[brl,250],[out,30]])await pay(x.db,(await installments(x.db,id))[0].id,amount,x.today);
 const u=(await view(x)).summary,b=(await view(x,'BRL')).summary;
 assert.equal(u.received,100);assert.equal(u.paid,30);assert.equal(b.received,250);assert.equal(b.paid,0);
}finally{await x.db.close();}});

test('RLS e RPCs impedem acesso financeiro por vendedor, vendedor admin, anônimo e conta inativa',async()=>{const x=await setup();try{
 const id=await create(x);const [i]=await installments(x.db,id);
 for(const user of [seller,manager]){await use(x.db,user);await assert.rejects(view(x),/restrito/);assert.equal((await x.db.query('select * from public.finance_entries')).rows.length,0);await assert.rejects(pay(x.db,i.id,1,x.today),/acesso/);await assert.rejects(x.db.exec("insert into public.finance_dimensions(kind,name,created_by) values('account','X',auth.uid())"),/permission denied/);}
 await x.db.exec('reset role;set role anon');await assert.rejects(view(x),/permission denied/);
 await x.db.exec(`reset role;update public.users set is_active=false where id='${master}'`);await use(x.db,master);await assert.rejects(view(x),/restrito/);
}finally{await x.db.close();}});

test('automação exige identidade de serviço e idempotência; baixas concorrentes não excedem saldo',async()=>{const x=await setup();try{
 const id=await create(x);const [i]=await installments(x.db,id);
 await assert.rejects(pay(x.db,i.id,1,x.today,uid(),'automatic'),/integração autenticada/);
 await assert.rejects(x.db.query('select public.s3_receive_payment_event($1,$2,$3,$4,$5)',[uid(),i.id,10,x.today,'USD']),/permission denied/);
 await use(x.db,null,true);const key=uid();
 await assert.rejects(x.db.query('select public.s3_receive_payment_event($1,$2,$3,$4,$5)',[key,i.id,10,x.today,'BRL']),/moeda incorreta/);
 const receive=async()=>(await rpc(x.db,'select public.s3_receive_payment_event($1,$2,$3,$4,$5) id',[key,i.id,10,x.today,'USD'])).id;
 const p=await receive();assert.equal(await receive(),p);
 await use(x.db,master);
 const result=await Promise.allSettled([pay(x.db,i.id,80,x.today),pay(x.db,i.id,80,x.today)]);assert.equal(result.filter(r=>r.status==='fulfilled').length,1);
 assert.equal((await view(x)).summary.received,90);
}finally{await x.db.close();}});

test('cadastros errados e filtros inválidos são rejeitados sem lançamentos parciais',async()=>{const x=await setup();try{
 await x.db.query('select public.s3_save_dimension($1,$2,$3,$4)',['account','Vendas',x.a,false]);await assert.rejects(create(x),/ativos/);
 await assert.rejects(x.db.query('select public.s3_finance_workspace($1,$2,$3)',['EUR','2026-01-01','2026-12-31']),/inválidos/);
 assert.equal((await x.db.query('select count(*) n from public.finance_entries')).rows[0].n,0);
}finally{await x.db.close();}});

test('prospecção cria lead próprio, deduplica local e recusa vínculo a carteira alheia',async()=>{const x=await setup();try{
 await use(x.db,seller);const key=uid();const contact={name:'Contato próprio',phone:'11987654321',company_name:'Empresa informada'};
 const link=async(req,place,lead=null,data=contact)=>(await rpc(x.db,'select public.s3_link_place($1,$2,$3,$4) id',[req,place,lead,data])).id;
 const id=await link(key,'ChIJ_demo');assert.equal(await link(key,'ChIJ_demo'),id);assert.equal(await link(uid(),'ChIJ_demo'),id);
 assert.equal((await x.db.query('select count(*) n from public.leads')).rows[0].n,1);
 await assert.rejects(link(uid(),'ChIJ_invalid',null,{name:'X'}),/Informe/);
 await use(x.db,manager);await assert.rejects(link(uid(),'ChIJ_other',id),/sem acesso/);
 await use(x.db,seller);for(let i=0;i<30;i++)assert.equal((await rpc(x.db,'select public.s3_claim_places_search() ok')).ok,true);assert.equal((await rpc(x.db,'select public.s3_claim_places_search() ok')).ok,false);
 await x.db.exec('reset role');const columns=(await x.db.query("select column_name from information_schema.columns where table_name='prospect_places'")).rows.map(r=>r.column_name);assert(!columns.includes('phone'));assert(!columns.includes('address'));
}finally{await x.db.close();}});
