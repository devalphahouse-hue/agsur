-- Treasury is separate from legacy financial rows: historical amounts are never invented.
create function public.s3_finance_access() returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.users where id=auth.uid() and profile_type='Admin Master'
 and not coalesce(is_deleted,false) and coalesce(is_active,true) and status::text='approved');
$$;
create function public.s3_require_finance() returns void language plpgsql stable security definer set search_path='' as $$
begin if not public.s3_finance_access() then raise exception 'Acesso financeiro restrito ao Admin Master.' using errcode='42501'; end if; end; $$;
create table public.finance_dimensions (
 id uuid primary key default gen_random_uuid(), kind text not null check(kind in ('account','cost_center')),
 name text not null check(length(btrim(name)) between 1 and 120), active boolean not null default true,
 created_by uuid not null references public.users(id), created_at timestamptz not null default now(), unique(kind,name)
);
create table public.finance_entries (
 id uuid primary key default gen_random_uuid(), request_id uuid not null unique,
 kind text not null check(kind in ('receivable','payable')), title text not null check(length(btrim(title)) between 1 and 240),
 currency text not null check(currency in ('BRL','USD')), amount numeric(18,2) not null check(amount>0 and amount<1000000000000),
 account_id uuid not null references public.finance_dimensions(id), cost_center_id uuid not null references public.finance_dimensions(id),
 sale_id uuid references public.sales(id), installment_count integer not null check(installment_count between 1 and 120),
 fine_percent numeric(5,2) not null check(fine_percent between 0 and 100),
 daily_interest_percent numeric(7,4) not null check(daily_interest_percent between 0 and 10),
 void_reason text, voided_at timestamptz, voided_by uuid references public.users(id),
 created_by uuid not null references public.users(id), created_at timestamptz not null default now()
);
create table public.finance_installments (
 id uuid primary key default gen_random_uuid(), entry_id uuid not null references public.finance_entries(id),
 installment_no integer not null, due_on date not null, amount numeric(18,2) not null check(amount>0),
 principal_paid numeric(18,2) not null default 0 check(principal_paid>=0 and principal_paid<=amount),
 fee_balance numeric(18,2) not null default 0 check(fee_balance>=0), fine_applied boolean not null default false,
 accrual_on date, unique(entry_id,installment_no)
);
create index finance_installments_due on public.finance_installments(due_on,id);
create table public.finance_payments (
 id uuid primary key default gen_random_uuid(), request_id uuid not null unique,
 installment_id uuid not null references public.finance_installments(id), amount numeric(18,2) not null check(amount>0),
 paid_on date not null, source text not null check(source in ('manual','automatic')),
 principal_part numeric(18,2) not null, fee_part numeric(18,2) not null,
 interest_assessed numeric(18,2) not null, fine_assessed numeric(18,2) not null,
 previous_state jsonb not null, created_by uuid references public.users(id), created_at timestamptz not null default now(),
 reversed_at timestamptz, reversed_by uuid references public.users(id), reversal_reason text
);
create index finance_payment_installment on public.finance_payments(installment_id,created_at,id);
-- A monotonically increasing number makes reversal order unambiguous even in one transaction.
alter table public.finance_payments add column sequence_no bigint generated always as identity;
create function public.s3_save_dimension(p_kind text,p_name text,p_id uuid default null,p_active boolean default true)
returns uuid language plpgsql security definer set search_path='' as $$
declare result uuid;
begin
 perform public.s3_require_finance();
 if p_kind not in ('account','cost_center') or nullif(btrim(p_name),'') is null then raise exception 'Informe tipo e nome.'; end if;
 if p_id is null then
 insert into public.finance_dimensions(kind,name,created_by) values(p_kind,btrim(p_name),auth.uid()) returning id into result;
 else
 update public.finance_dimensions set name=btrim(p_name),active=p_active where id=p_id and kind=p_kind returning id into result;
 if result is null then raise exception 'Cadastro não encontrado.'; end if;
 end if; return result;
end; $$;
create function public.s3_create_entry(p_request_id uuid,p_kind text,p_title text,p_currency text,p_amount numeric,
 p_account_id uuid,p_cost_center_id uuid,p_first_due date,p_count integer default 1,
 p_fine numeric default 0,p_interest numeric default 0,p_sale_id uuid default null)
returns uuid language plpgsql security definer set search_path='' as $$
declare result uuid; unit_amount numeric; part numeric; due date; n integer; original public.finance_entries;
begin
 perform public.s3_require_finance();
 if p_request_id is null or p_kind is null or p_currency is null or p_title is null or p_amount is null
 or p_fine<>round(p_fine,2) or p_interest<>round(p_interest,4)
 or p_first_due is null or p_count is null or p_count not between 1 and 120 or p_amount<=0 or p_amount>=1000000000000
 or p_amount<>round(p_amount,2) or p_amount*100<p_count or p_fine is null or p_interest is null then raise exception 'Lançamento inválido. Confira valores, vencimento e parcelas.'; end if;
 perform pg_advisory_xact_lock(hashtextextended(p_request_id::text,3));
 select * into original from public.finance_entries where request_id=p_request_id;
 if found then
 if original.kind is distinct from p_kind or original.title is distinct from btrim(p_title) or original.currency is distinct from p_currency
 or original.amount is distinct from p_amount or original.account_id is distinct from p_account_id
 or original.cost_center_id is distinct from p_cost_center_id or original.installment_count is distinct from p_count
 or original.fine_percent is distinct from p_fine or original.daily_interest_percent is distinct from p_interest
 or original.sale_id is distinct from p_sale_id or (select due_on from public.finance_installments where entry_id=original.id and installment_no=1) is distinct from p_first_due
 then raise exception 'Identificador já usado para outro lançamento.'; end if; return original.id; end if;
 if not exists(select 1 from public.finance_dimensions where id=p_account_id and kind='account' and active)
 or not exists(select 1 from public.finance_dimensions where id=p_cost_center_id and kind='cost_center' and active)
 then raise exception 'Selecione plano de contas e centro de custo ativos.'; end if;
 insert into public.finance_entries(request_id,kind,title,currency,amount,account_id,cost_center_id,sale_id,installment_count,fine_percent,daily_interest_percent,created_by)
 values(p_request_id,p_kind,btrim(p_title),p_currency,p_amount,p_account_id,p_cost_center_id,p_sale_id,p_count,p_fine,p_interest,auth.uid()) returning id into result;
 unit_amount:=trunc(p_amount/p_count,2);
 for n in 1..p_count loop
 due:=(date_trunc('month',p_first_due)+(n-1)*interval '1 month')::date;
 due:=due+least(extract(day from p_first_due)::int,extract(day from (due+interval '1 month - 1 day'))::int)-1;
 part:=case when n=p_count then p_amount-unit_amount*(p_count-1) else unit_amount end;
 insert into public.finance_installments(entry_id,installment_no,due_on,amount) values(result,n,due,part);
 end loop; return result;
end; $$;
-- Pure calculation shared by the dashboard, payment preview and settlement.
create function public.s3_quote(p_amount numeric,p_paid numeric,p_fees numeric,p_fine_applied boolean,p_due date,
 p_accrual date,p_fine numeric,p_interest numeric,p_on date) returns jsonb language sql immutable set search_path='' as $$
 select jsonb_build_object('principal',p_amount-p_paid,'fine',fine,'interest',interest,
 'balance',round(p_amount-p_paid+p_fees+fine+interest,2),'fees',p_fees+fine+interest)
 from (select case when p_on>p_due and not p_fine_applied then round((p_amount-p_paid)*p_fine/100,2) else 0 end fine,
 round((p_amount-p_paid)*p_interest/100*greatest(0,p_on-greatest(p_due,coalesce(p_accrual,p_due))),2) interest) x;
$$;
create function public.s3_payment_quote(p_installment uuid,p_on date default (now() at time zone 'America/Sao_Paulo')::date)
returns jsonb language plpgsql security definer set search_path='' as $$
declare i public.finance_installments; e public.finance_entries;
begin
 perform public.s3_require_finance();
 select * into i from public.finance_installments where id=p_installment;
 if not found then raise exception 'Parcela não encontrada.'; end if;
 select * into e from public.finance_entries where id=i.entry_id;
 if e.voided_at is not null then raise exception 'Lançamento cancelado.'; end if;
 if p_on is null or p_on> (now() at time zone 'America/Sao_Paulo')::date or p_on<coalesce(i.accrual_on,p_on)
 then raise exception 'Data de baixa inválida ou anterior à última baixa.'; end if;
 return public.s3_quote(i.amount,i.principal_paid,i.fee_balance,i.fine_applied,i.due_on,i.accrual_on,e.fine_percent,e.daily_interest_percent,p_on);
end; $$;
create function public.s3_record_payment(p_request_id uuid,p_installment uuid,p_amount numeric,p_on date,
 p_source text default 'manual') returns uuid language plpgsql security definer set search_path='' as $$
declare i public.finance_installments; e public.finance_entries; old_payment public.finance_payments;
 quote jsonb; fee numeric; principal numeric; result uuid;
begin
 if not public.s3_finance_access() and not public.auth_is_service_request() then raise exception 'Sem acesso financeiro.' using errcode='42501'; end if;
 if p_source='automatic' and not public.auth_is_service_request() then raise exception 'Baixa automática exige integração autenticada.' using errcode='42501'; end if;
 if p_request_id is null or p_source is null or p_source not in ('manual','automatic') or p_amount is null or p_amount<=0 or p_amount>=1000000000000 or p_amount<>round(p_amount,2) then raise exception 'Pagamento inválido.'; end if;
 perform pg_advisory_xact_lock(hashtextextended(p_request_id::text,4));
 select * into old_payment from public.finance_payments where request_id=p_request_id;
 if found then
 if old_payment.installment_id is distinct from p_installment or old_payment.amount is distinct from p_amount
 or old_payment.paid_on is distinct from p_on or old_payment.source is distinct from p_source then raise exception 'Identificador já usado para outro pagamento.'; end if;
 return old_payment.id; end if;
 -- All writers lock the parent first, then the installment, then the payment.
 select e2.* into e from public.finance_entries e2 join public.finance_installments i2 on i2.entry_id=e2.id where i2.id=p_installment for update of e2;
 if not found or e.voided_at is not null then raise exception 'Parcela ausente ou cancelada.'; end if;
 select * into i from public.finance_installments where id=p_installment for update;
 if p_on is null or p_on>(now() at time zone 'America/Sao_Paulo')::date or p_on<coalesce(i.accrual_on,p_on) then raise exception 'Data de baixa inválida ou anterior à última baixa.'; end if;
 quote:=public.s3_quote(i.amount,i.principal_paid,i.fee_balance,i.fine_applied,i.due_on,i.accrual_on,e.fine_percent,e.daily_interest_percent,p_on);
 if p_amount>(quote->>'balance')::numeric then raise exception 'Pagamento excede o saldo da parcela.'; end if;
 fee:=least(p_amount,(quote->>'fees')::numeric); principal:=p_amount-fee;
 insert into public.finance_payments(request_id,installment_id,amount,paid_on,source,principal_part,fee_part,interest_assessed,fine_assessed,previous_state,created_by)
 values(p_request_id,i.id,p_amount,p_on,p_source,principal,fee,(quote->>'interest')::numeric,(quote->>'fine')::numeric,
 jsonb_build_object('principal_paid',i.principal_paid,'fee_balance',i.fee_balance,'fine_applied',i.fine_applied,'accrual_on',i.accrual_on),auth.uid()) returning id into result;
 update public.finance_installments set principal_paid=principal_paid+principal,fee_balance=(quote->>'fees')::numeric-fee,
 fine_applied=fine_applied or p_on>due_on,accrual_on=p_on where id=i.id;
 return result;
end; $$;
create function public.s3_reverse_payment(p_id uuid,p_reason text) returns void language plpgsql security definer set search_path='' as $$
declare p public.finance_payments; i public.finance_installments;
begin
 perform public.s3_require_finance();
 if length(btrim(coalesce(p_reason,''))) not between 3 and 500 then raise exception 'Informe o motivo do estorno.'; end if;
 select * into p from public.finance_payments where id=p_id;
 if not found then raise exception 'Baixa não encontrada.'; end if;
 perform 1 from public.finance_entries where id=(select entry_id from public.finance_installments where id=p.installment_id) for update;
 select * into i from public.finance_installments where id=p.installment_id for update;
 select * into p from public.finance_payments where id=p_id for update;
 if p.reversed_at is not null then return; end if;
 if exists(select 1 from public.finance_payments where installment_id=p.installment_id and reversed_at is null and sequence_no>p.sequence_no) then raise exception 'Estorne primeiro a baixa mais recente desta parcela.'; end if;
 update public.finance_installments set principal_paid=(p.previous_state->>'principal_paid')::numeric,
 fee_balance=(p.previous_state->>'fee_balance')::numeric,fine_applied=(p.previous_state->>'fine_applied')::boolean,
 accrual_on=(p.previous_state->>'accrual_on')::date where id=i.id;
 update public.finance_payments set reversed_at=now(),reversed_by=auth.uid(),reversal_reason=btrim(p_reason) where id=p_id;
end; $$;
create function public.s3_void_entry(p_id uuid,p_reason text) returns void language plpgsql security definer set search_path='' as $$
begin
 perform public.s3_require_finance();
 perform 1 from public.finance_entries where id=p_id for update;
 if not found then raise exception 'Lançamento não encontrado.'; end if;
 if length(btrim(coalesce(p_reason,''))) not between 3 and 500 then raise exception 'Informe o motivo do cancelamento.'; end if;
 if exists(select 1 from public.finance_payments p join public.finance_installments i on i.id=p.installment_id where i.entry_id=p_id and p.reversed_at is null) then raise exception 'Estorne as baixas antes de cancelar.'; end if;
 update public.finance_entries set voided_at=coalesce(voided_at,now()),voided_by=coalesce(voided_by,auth.uid()),void_reason=coalesce(void_reason,btrim(p_reason)) where id=p_id;
end; $$;
create function public.s3_finance_workspace(p_currency text,p_from date,p_to date,p_status text default null,p_offset integer default 0)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb;
begin
 perform public.s3_require_finance();
 if p_currency is null or p_currency not in ('BRL','USD') or p_from is null or p_to is null or p_to<p_from or p_to-p_from>3660
 or p_offset is null or p_offset<0 or p_offset>100000 or (p_status is not null and p_status not in ('paid','open','overdue','void')) then raise exception 'Filtros inválidos.'; end if;
 with rows as (
 select i.*,e.title,e.kind,e.currency,e.voided_at,e.fine_percent,e.daily_interest_percent,
 a.name account,c.name cost_center,e.sale_id,e.installment_count,
 case when e.voided_at is not null then jsonb_build_object('principal',0,'fine',0,'interest',0,'balance',0,'fees',0) else public.s3_quote(i.amount,i.principal_paid,i.fee_balance,i.fine_applied,i.due_on,i.accrual_on,e.fine_percent,e.daily_interest_percent,(now() at time zone 'America/Sao_Paulo')::date) end quote,
 case when e.voided_at is not null then 'void' when i.principal_paid=i.amount and i.fee_balance=0 then 'paid'
 when i.due_on<(now() at time zone 'America/Sao_Paulo')::date then 'overdue' else 'open' end status
 from public.finance_installments i join public.finance_entries e on e.id=i.entry_id
 join public.finance_dimensions a on a.id=e.account_id join public.finance_dimensions c on c.id=e.cost_center_id
 where e.currency=p_currency and i.due_on between p_from and p_to
 ), cash as (
 select e.kind,sum(p.amount) amount from public.finance_payments p join public.finance_installments i on i.id=p.installment_id
 join public.finance_entries e on e.id=i.entry_id where e.currency=p_currency and p.paid_on between p_from and p_to and p.reversed_at is null group by e.kind
 ) select jsonb_build_object(
 'dimensions',coalesce((select jsonb_agg(to_jsonb(d) order by d.kind,d.name) from public.finance_dimensions d),'[]'::jsonb),
 'rows',coalesce((select jsonb_agg(to_jsonb(r) order by r.due_on,r.id) from (select * from rows where p_status is null or status=p_status order by due_on,id limit 50 offset p_offset) r),'[]'::jsonb),
 'total', (select count(*) from rows where p_status is null or status=p_status),
 'summary',jsonb_build_object(
 'received',coalesce((select amount from cash where kind='receivable'),0),'paid',coalesce((select amount from cash where kind='payable'),0),
 'expected_in',coalesce((select sum(amount) from rows where kind='receivable' and voided_at is null),0),
 'expected_out',coalesce((select sum(amount) from rows where kind='payable' and voided_at is null),0),
 'open_in',coalesce((select sum((quote->>'balance')::numeric) from rows where kind='receivable' and status in ('open','overdue')),0),
 'open_out',coalesce((select sum((quote->>'balance')::numeric) from rows where kind='payable' and status in ('open','overdue')),0),
 'overdue',coalesce((select sum((quote->>'balance')::numeric) from rows where status='overdue'),0))) into result;
 return result;
end; $$;
create function public.s3_payment_history(p_installment uuid) returns setof public.finance_payments language plpgsql stable security definer set search_path='' as $$
begin perform public.s3_require_finance(); return query select * from public.finance_payments where installment_id=p_installment order by sequence_no desc; end; $$;
-- Authenticated clients read through RLS; all mutations go through audited RPCs.
alter table public.finance_dimensions enable row level security;
alter table public.finance_entries enable row level security;
alter table public.finance_installments enable row level security;
alter table public.finance_payments enable row level security;
create policy finance_dimensions_read on public.finance_dimensions for select to authenticated using(public.s3_finance_access());
create policy finance_entries_read on public.finance_entries for select to authenticated using(public.s3_finance_access());
create policy finance_installments_read on public.finance_installments for select to authenticated using(public.s3_finance_access());
create policy finance_payments_read on public.finance_payments for select to authenticated using(public.s3_finance_access());
revoke all on public.finance_dimensions,public.finance_entries,public.finance_installments,public.finance_payments from public,anon,authenticated;
revoke all on sequence public.finance_payments_sequence_no_seq from public,anon,authenticated;
grant select on public.finance_dimensions,public.finance_entries,public.finance_installments,public.finance_payments to authenticated;
revoke all on function public.s3_quote(numeric,numeric,numeric,boolean,date,date,numeric,numeric,date) from public;
revoke all on function public.s3_require_finance() from public;
-- Explicit allowlist: no default PUBLIC execution, including future PostgREST exposure.
do $$ declare f record; begin
 for f in select p.oid::regprocedure sig from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname like 's3_%' loop
 execute format('revoke all on function %s from public, anon, authenticated, service_role',f.sig);
 if f.sig::text not like '%s3_quote(%' and f.sig::text not like '%s3_require_finance(%' then execute format('grant execute on function %s to authenticated,service_role',f.sig); end if;
 end loop;
end; $$;
-- Currency is checked before forwarding a signed, automatic payment event.
create function public.s3_receive_payment_event(p_request_id uuid,p_installment uuid,p_amount numeric,p_on date,p_currency text)
returns uuid language plpgsql security definer set search_path='' as $$
begin
 if not public.auth_is_service_request() then raise exception 'Somente integração de serviço.' using errcode='42501'; end if;
 if not exists(select 1 from public.finance_installments i join public.finance_entries e on e.id=i.entry_id where i.id=p_installment and e.currency=p_currency) then raise exception 'Parcela ou moeda incorreta.'; end if;
 return public.s3_record_payment(p_request_id,p_installment,p_amount,p_on,'automatic');
end; $$;
revoke all on function public.s3_receive_payment_event(uuid,uuid,numeric,date,text) from public,anon,authenticated;
grant execute on function public.s3_receive_payment_event(uuid,uuid,numeric,date,text) to service_role;
