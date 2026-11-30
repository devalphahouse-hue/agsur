import test from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
const {PGlite}=await import(process.env.PGLITE_MODULE??'@electric-sql/pglite');
const migration=await readFile(new URL('../migrations/20261130120000_at402b_standard_items.sql',import.meta.url),'utf8');
const id=(n)=>`00000000-0000-4000-8000-${String(n).padStart(12,'0')}`;
async function setup(){
 const db=new PGlite();
 await db.exec(`
 create table public.users(id uuid primary key,fullname text);
 create table public.leads(id uuid primary key,name text,last_name text,email text,phone text);
 create table public.company(id uuid primary key,lead_id uuid,company_name text,cnpj text,phone text,cpf text,type_doc text);
 create table public.address(id uuid primary key,company_id uuid,zipcode text,street text,number text,neighborhood text,city text,state text,complement text);
 create table public.aircrafts(id uuid primary key,aircraft_model text,aircraft_year text,aircraft_description text,aircraft_photo_url text,hopper numeric,price numeric,active boolean default true,deleted boolean default false);
 create table public.category(id uuid primary key,category_name text);
 create table public.aircraft_items(id uuid primary key,category_id uuid,item_name text,item_type text,qty integer,price numeric,active boolean default true,deleted boolean default false);
 create table public.aircraft_item_links(aircraft_item_id uuid references public.aircraft_items,aircraft_id uuid references public.aircrafts,primary key(aircraft_item_id,aircraft_id));
 create table public.available_aircrafts(id uuid primary key,delivery_date date);
 create table public.proposal(id uuid primary key,lead_id uuid,aircraft_id uuid,fullprice numeric,created_at timestamptz default now(),created_by uuid,id_ref text,is_contract boolean default false,available_aircraft_id uuid);
 create table public.proposal_item(id uuid primary key,proposal_id uuid,aircraft_item_id uuid,created_at timestamptz default now(),quantity integer,unit_price numeric,discount_percent numeric default 0,manual_name text);
 `);
 const models=[[1,'AT-402B-15AG','2026',true,false],[2,'AT-402B-34AG','2026',true,false],[3,'AT-502XP','2026',true,false],[4,'AT-402B AG-34','2027',true,false],[5,'AT-402B-34AG','2026',false,false],[6,'AT-402B-34AG','2026',true,true],[7,'AT-402B AG-34','2026',true,false]];
 for(const [n,name,year,active,deleted] of models)await db.query('insert into public.aircrafts(id,aircraft_model,aircraft_year,price,active,deleted) values($1,$2,$3,1340280,$4,$5)',[id(n),name,year,active,deleted]);
 const items=[[101,'Certificado de exportação','series',0,true,false,1],[102,'Curso familiarização AT','series',0,true,null,1],[103,'Equipamento pago','series',99,true,false,1],[104,'Opcional gratuito','optional',0,true,false,1],[105,'Série excluída','series',0,true,true,1],[106,'Série inativa','series',0,false,false,1],[107,'Equipamento de outro modelo','series',0,true,false,3],[108,'Equipamento próprio AG34','series',0,true,false,2],[109,'Opcional pago','optional',500,true,false,1]];
 for(const [n,name,type,price,active,deleted,model] of items){await db.query('insert into public.aircraft_items(id,item_name,item_type,qty,price,active,deleted) values($1,$2,$3,1,$4,$5,$6)',[id(n),name,type,price,active,deleted]);await db.query('insert into public.aircraft_item_links values($1,$2)',[id(n),id(model)]);}
 await db.query('insert into public.proposal(id,aircraft_id,fullprice,id_ref) values($1,$2,1340730,$3)',[id(201),id(2),'TESTE-34AG']);
 await db.query('insert into public.proposal_item(id,proposal_id,aircraft_item_id,quantity,unit_price,discount_percent) values($1,$2,$3,1,500,10)',[id(301),id(201),id(109)]);
 return db;
}
test('34AG recebe apenas a série gratuita ativa do 15AG no mesmo ano, sem duplicar ou alterar valores',async()=>{
 const db=await setup();try{
  const prices=await db.query('select id,price from public.aircrafts order by id');
  // Reproduce the production guard with a CLI session that has no service JWT.
  const claims=JSON.stringify({role:'authenticated',sub:id(999)});
  await db.query("select set_config('request.jwt.claims',$1,false)",[claims]);
  await db.exec(`create function public.guard_links() returns trigger language plpgsql as $$
    begin
      if current_setting('request.jwt.claims',true)::jsonb->>'role' is distinct from 'service_role' then
        raise exception 'anonymous writes blocked' using errcode='42501';
      end if;
      return new;
    end; $$;
    create trigger guard_links before insert on public.aircraft_item_links for each row execute function public.guard_links();`);
  await assert.rejects(db.query('insert into public.aircraft_item_links values($1,$2)',[id(103),id(2)]),/anonymous writes blocked/);
  await db.exec(migration);
  assert.deepEqual(JSON.parse((await db.query("select current_setting('request.jwt.claims') claims")).rows[0].claims),JSON.parse(claims));
  const links=async(n)=>(await db.query('select aircraft_item_id from public.aircraft_item_links where aircraft_id=$1 order by aircraft_item_id',[id(n)])).rows.map(r=>r.aircraft_item_id);
  assert.deepEqual(await links(2),[id(101),id(102),id(108)]);
  assert.deepEqual(await links(7),[id(101),id(102)]);
  assert.deepEqual(await links(3),[id(107)]);
  for(const n of [4,5,6])assert.deepEqual(await links(n),[]);
  assert.deepEqual((await db.query('select id,price from public.aircrafts order by id')).rows,prices.rows);
  await db.exec(migration);assert.deepEqual(await links(2),[id(101),id(102),id(108)]);
 }finally{await db.close();}
});
test('RPC entrega a série zero ao PDF e preserva opcionais, desconto e total negociado',async()=>{
 const db=await setup();try{
  await db.exec(migration);
  const detail=(await db.query('select * from public.get_proposal_details($1)',[id(201)])).rows[0];
  assert.deepEqual(detail.proposal_series_items.map(i=>i.item_name),['Certificado de exportação','Curso familiarização AT','Equipamento próprio AG34']);
  assert(detail.proposal_series_items.every(i=>i.price===0));
  assert.equal(detail.proposal.fullprice,1340730);
  assert.equal(detail.proposal_optional_items.length,1);assert.equal(detail.proposal_optional_items[0].item.price,450);
  assert.equal((await db.query('select price from public.aircrafts where id=$1',[id(2)])).rows[0].price,'1340280');
 }finally{await db.close();}
});
