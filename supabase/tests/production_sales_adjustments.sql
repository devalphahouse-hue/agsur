-- Isolated smoke test against the real schema. It always rolls back fixtures,
-- trigger side effects, audit rows and the connection-local role simulation.
-- Run with a database owner connection. It sends no email or WhatsApp.
begin;
set local lock_timeout='5s';
set local statement_timeout='90s';
do $qa$
declare
 a uuid:=gen_random_uuid(); s uuid:=gen_random_uuid(); c uuid:=gen_random_uuid();
 l1 uuid:=gen_random_uuid(); l2 uuid:=gen_random_uuid(); model uuid:=gen_random_uuid();
 u1 uuid:=gen_random_uuid(); u2 uuid:=gen_random_uuid(); item uuid:=gen_random_uuid();
 category uuid:=gen_random_uuid(); proposal uuid:=gen_random_uuid(); email text;
begin
 email:='qa-banco-'||c::text||'@example.invalid';
 perform set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','service_role')::text,true);
 insert into auth.users(id,email,role,aud,email_confirmed_at) values
 (a,'qa-admin-'||a||'@example.invalid','authenticated','authenticated',now()),
 (s,'qa-seller-'||s||'@example.invalid','authenticated','authenticated',now()),
 (c,email,'authenticated','authenticated',now());
 insert into public.users(id,name,lastname,fullname,email,phone,cpf,profile_type,status,is_admin) values
 (a,'QA','Banco','QA Banco Admin','qa-admin-'||a||'@example.invalid','5512990000000','00000000000','Admin Master','approved',true),
 (s,'QA','Vendedor','QA Banco Vendedor','qa-seller-'||s||'@example.invalid','5512990000000','00000000000','Vendedor','approved',false),
 (c,'QA','Cliente','QA Banco Cliente',email,'5512990000000','00000000000','Cliente','approved',false)
 on conflict(id) do update set profile_type=excluded.profile_type,status=excluded.status,is_admin=excluded.is_admin;
 insert into public.leads(id,name,last_name,fullname,cpf,email,phone,city,state,created_by,seller_id) values
 (l1,'QA','Original','QA Banco Original','00000000000',email,'5512990000000','São José dos Campos','SP',a,s),
 (l2,'QA','Novo','QA Banco Novo','00000000000',email,'5512990000000','São José dos Campos','SP',a,s);
 update public.users set lead_id=l1 where id=c;
 insert into public.aircrafts(id,aircraft_model,aircraft_year,aircraft_description,aircraft_photo_url,hopper,price,created_by)
 values(model,'QA BANCO TRANSACIONAL','2027','Fixture com rollback','',1514,100000,a);
 insert into public.category(id,category_name,item_type,created_by) values(category,'QA Banco Transacional','optional',a);
 insert into public.aircraft_items(id,category_id,item_name,qty,price,item_type,created_by)
 values(item,category,'QA Bico de pulverização',1,150,'optional',a);
 insert into public.aircraft_item_links(aircraft_item_id,aircraft_id) values(item,model);
 insert into public.available_aircrafts(id,aircraft_model,serial_number,manufacture_date,delivery_date,status,created_by,update_by,entry_year)
 values(u1,model,'QA-'||u1,current_date,current_date+250,'Disponível',a,a,'2026'),
 (u2,model,'QA-'||u2,current_date,current_date+300,'Disponível',a,a,'2026');
 perform set_config('agsur.qa',jsonb_build_object('admin',a,'seller',s,'client',c,'lead_original',l1,'lead',l2,'model',model,'unit',u1,'second_unit',u2,'item',item,'proposal',proposal,'email',email)::text,true);
end $qa$;

-- A Management API owner connection has session_user=postgres. Simulate the
-- JWT branch of a real authenticated REST connection only in this transaction.
create or replace function public.auth_is_service_request() returns boolean
language sql stable as $$ select coalesce(current_setting('request.jwt.claims',true)::jsonb->>'role'='service_role',false) $$;
create function public._agsur_qa_expect_error(p_sql text,p_pattern text) returns void
language plpgsql security invoker set search_path='' as $$
begin
 begin execute p_sql;
 exception when others then
  if sqlerrm ~* p_pattern then return; end if;
  raise;
 end;
 raise exception 'QA expected error was not raised: %',p_pattern;
end $$;
grant execute on function public._agsur_qa_expect_error(text,text) to authenticated;

select set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('agsur.qa')::jsonb->>'seller','role','authenticated')::text,true);
set local role authenticated;
do $qa$
declare q jsonb:=current_setting('agsur.qa')::jsonb; p uuid:=(q->>'proposal')::uuid; total numeric;
begin
 perform public.create_configured_proposal(p,(q->>'lead')::uuid,(q->>'model')::uuid,(q->>'unit')::uuid,'QA-BANCO',
 jsonb_build_object('term_length',5,'credit_date',current_date+250,'down_payment',.05,'initial_deposit',.10),
 jsonb_build_array(jsonb_build_object('aircraft_item_id',q->>'item','quantity',50)),
 jsonb_build_object('panel','MVP','stripe','Azul','filter','Xflow'));
 select fullprice into total from public.proposal where id=p;
 if total<>107500 then raise exception 'QA quantity initial total %',total; end if;
 update public.proposal_item set quantity=60 where proposal_id=p;
 select fullprice into total from public.proposal where id=p;
 if total<>109000 then raise exception 'QA quantity edited total %',total; end if;
 perform public._agsur_qa_expect_error(format('update public.proposal_item set unit_price=1 where proposal_id=%L',p),'preço unitário');
 perform public._agsur_qa_expect_error(format('update public.proposal_item set discount_percent=10 where proposal_id=%L',p),'Somente Admin');
 update public.proposal set available_aircraft_id=(q->>'second_unit')::uuid where id=p;
 if (select credit_date from public.proposal_financing where proposal_id=p)<>current_date+300 then raise exception 'QA stock financing date';end if;
 if not exists(select 1 from public.vw_stock_units where id=(q->>'second_unit')::uuid and array_to_string(negotiation_sellers,',') like '%QA Banco Vendedor%') then raise exception 'QA seller negotiation label';end if;
end $qa$;
reset role;
select set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('agsur.qa')::jsonb->>'admin','role','authenticated')::text,true);
set local role authenticated;
do $qa$
declare q jsonb:=current_setting('agsur.qa')::jsonb; p uuid:=(q->>'proposal')::uuid; result jsonb; repeated jsonb; v_contract uuid; ua uuid;
begin
 result:=public.convert_proposal_atomic(p,q->>'email',null);
 repeated:=public.convert_proposal_atomic(p,q->>'email',null);
 v_contract:=(result->>'contract_id')::uuid;
 select id into ua from public.user_aircraft where proposal_id=p;
 if result->>'contract_id' is distinct from repeated->>'contract_id' then raise exception 'QA conversion retry duplicated';end if;
 if (select lead_id from public.users where id=(q->>'client')::uuid) is distinct from (q->>'lead_original')::uuid then raise exception 'QA shared account original lead changed';end if;
 if (select count(*) from public.tracking where user_aircraft=ua)<>21 then raise exception 'QA tracking stages';end if;
 if not exists(select 1 from public.user_aircraft where id=ua and panel='MVP' and stripe_color='Azul' and air_filter='Xflow') then raise exception 'QA configuration conversion';end if;
 if not public.can_edit_contract_proposal(p) then raise exception 'QA admin editable before deadline';end if;
 update public.proposal_item set quantity=70 where proposal_id=p;
 if (select fullprice from public.contract where id=v_contract)<>110500 then raise exception 'QA contract total sync';end if;
 if not exists(select 1 from public.sales where proposal_id=p and fullprice=110500 and company_commission=2210) then raise exception 'QA sale total and commission sync';end if;
 perform public.save_sales_configuration(p,'Analógico','Verde','Redondo');
 if not exists(select 1 from public.user_aircraft where id=ua and panel='Analógico' and stripe_color='Verde' and air_filter='Redondo') then raise exception 'QA tracking configuration sync';end if;
 update public.proposal set configuration_deadline_override=current_date-1 where id=p;
 if public.can_edit_contract_proposal(p) then raise exception 'QA expired deadline accepted';end if;
 perform public._agsur_qa_expect_error(format('update public.proposal_item set quantity=71 where proposal_id=%L',p),'propostas abertas|prazo');
 perform public._agsur_qa_expect_error(format('update public.proposal_financing set term_length=7 where proposal_id=%L',p),'Prazo');
 perform public._agsur_qa_expect_error(format('update public.user_aircraft set panel=''MVP'' where id=%L',ua),'Prazo');
 update public.proposal set configuration_deadline_override=current_date+11 where id=p;
 if exists(select 1 from public.operational_notifications() where proposal_id=p and title like 'Prazo de personalização%') then raise exception 'QA early deadline notification';end if;
 update public.proposal set configuration_deadline_override=current_date+10 where id=p;
 if not exists(select 1 from public.operational_notifications() where proposal_id=p and record_id=ua and title like 'Prazo de personalização%') then raise exception 'QA 10 day notification';end if;
 perform set_config('agsur.qa', (q||jsonb_build_object('contract',v_contract,'user_aircraft',ua))::text,true);
end $qa$;
reset role;
-- Validate password hashing on the fixture account without touching real logins.
do $qa$
declare q jsonb:=current_setting('agsur.qa')::jsonb; password text; stored text;
begin
 password:=encode(extensions.gen_random_bytes(16),'hex')||'A1';
 perform public.admin_set_client_password((q->>'client')::uuid,password);
 select encrypted_password into stored from auth.users where id=(q->>'client')::uuid;
 if stored is null or stored<>extensions.crypt(password,stored) then raise exception 'QA manual password hash';end if;
 password:=public.admin_reset_client_password((q->>'client')::uuid);
 select encrypted_password into stored from auth.users where id=(q->>'client')::uuid;
 if stored<>extensions.crypt(password,stored) then raise exception 'QA generated password hash';end if;
 if has_function_privilege('anon','public.admin_set_client_password(uuid,text)','execute') then raise exception 'QA anonymous password grant';end if;
end $qa$;
select set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('agsur.qa')::jsonb->>'seller','role','authenticated')::text,true);
set local role authenticated;
do $qa$
declare q jsonb:=current_setting('agsur.qa')::jsonb; p uuid:=(q->>'proposal')::uuid;
begin
 if public.can_edit_contract_proposal(p) then raise exception 'QA seller editable after conversion';end if;
 perform public._agsur_qa_expect_error(format('update public.proposal set configuration_deadline_override=current_date+20 where id=%L',p),'administrador');
 perform public._agsur_qa_expect_error(format('select public.admin_set_client_password(%L,%L)',q->>'client','InvalidQaOnly12345'),'Sem permissão');
end $qa$;
reset role;
select set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('agsur.qa')::jsonb->>'admin','role','authenticated')::text,true);
set local role authenticated;
do $qa$
declare q jsonb:=current_setting('agsur.qa')::jsonb; p uuid:=(q->>'proposal')::uuid; tracking uuid; detail uuid;
begin
 select id into tracking from public.tracking where user_aircraft=(q->>'user_aircraft')::uuid and "order"=8;
 insert into public.tracking_details(tracking_id,prefix,brand,prefix_file_url) values(tracking,'NQA123','PT-QAT','https://example.invalid/old.pdf') returning id into detail;
 update public.tracking_details set prefix_file_url='https://example.invalid/new.pdf' where id=detail;
 if (select prefix_file_url from public.tracking_details where id=detail) <> 'https://example.invalid/new.pdf' then raise exception 'QA RAB replacement persistence';end if;
 update public.users set phone='invalido' where id=(q->>'seller')::uuid;
 if exists(select 1 from public.whatsapp_reminder_recipients((q->>'lead')::uuid,'vendedor') where phone is not null) then raise exception 'QA invalid seller phone accepted';end if;
 perform public._agsur_qa_expect_error(format('select public.cancel_contract_with_follow_up(%L,%L,%L,now()+interval ''1 day'',true)',q->>'contract','outro','Teste transacional'),'telefone válido');
 if (select cancelled_at from public.contract where id=(q->>'contract')::uuid) is not null then raise exception 'QA partial cancellation';end if;
 update public.users set phone='5512990000000' where id=(q->>'seller')::uuid;
 perform public.cancel_contract_with_follow_up((q->>'contract')::uuid,'outro','Teste transacional com rollback',now()+interval '1 day',true);
 if not exists(select 1 from public.contract where id=(q->>'contract')::uuid and cancelled_at is not null and cancellation_follow_up_at is not null) then raise exception 'QA scheduled cancellation';end if;
 if not exists(select 1 from public.leads where id=(q->>'lead')::uuid and not is_deleted) then raise exception 'QA cancellation removed client';end if;
 if not (select in_stock from public.available_aircrafts where id=(q->>'second_unit')::uuid) then raise exception 'QA cancellation did not release stock';end if;
end $qa$;
reset role;
rollback;
select true as production_sales_smoke_passed;
