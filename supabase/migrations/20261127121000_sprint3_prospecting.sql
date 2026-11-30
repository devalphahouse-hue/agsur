create function public.s3_prospect_access() returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.users where id=auth.uid() and not coalesce(is_deleted,false) and coalesce(is_active,true)
 and status::text='approved' and (profile_type in ('Admin Master','Vendedor') or (profile_type='Admin' and access_level='documentacao')));
$$;
create table public.prospect_places (
 id uuid primary key default gen_random_uuid(), request_id uuid not null unique,
 place_id text not null check(length(place_id) between 1 and 255 and place_id ~ '^[a-zA-Z0-9_-]+$'),
 lead_id uuid not null references public.leads(id), created_by uuid not null references public.users(id),
 created_at timestamptz not null default now(), unique(created_by,place_id)
);
-- No Google names/phones/reviews are persisted. The place ID is exempt from caching restrictions.
alter table public.prospect_places enable row level security;
create policy prospect_places_read on public.prospect_places for select to authenticated using(public.s3_prospect_access() and (created_by=auth.uid() or public.s3_finance_access()));
revoke all on public.prospect_places from public,anon,authenticated;
grant select on public.prospect_places to authenticated;
create function public.s3_link_place(p_request_id uuid,p_place_id text,p_lead_id uuid default null,p_contact jsonb default null)
returns uuid language plpgsql security definer set search_path='' as $$
declare result uuid; old_link public.prospect_places; l public.leads; contact_name text; phone text; email text;
begin
 if not public.s3_prospect_access() then raise exception 'Sem acesso à prospecção.' using errcode='42501'; end if;
 if p_request_id is null or p_place_id is null or length(p_place_id) not between 1 and 255 or p_place_id !~ '^[a-zA-Z0-9_-]+$' then raise exception 'Local inválido.'; end if;
 perform pg_advisory_xact_lock(hashtextextended(auth.uid()::text||':'||p_place_id,5));
 select * into old_link from public.prospect_places where created_by=auth.uid() and place_id=p_place_id;
 if found then return old_link.lead_id; end if;
 if exists(select 1 from public.prospect_places where request_id=p_request_id) then raise exception 'Identificador de cadastro já utilizado.'; end if;
 if p_lead_id is not null then
 select * into l from public.leads where id=p_lead_id and active and not is_deleted
 and (seller_id=auth.uid() or created_by=auth.uid() or public.s3_finance_access()
 or exists(select 1 from public.users where id=auth.uid() and profile_type='Admin' and access_level='documentacao'));
 if not found then raise exception 'Lead não encontrado ou sem acesso.' using errcode='42501'; end if;
 result:=l.id;
 else
 if p_contact is null or jsonb_typeof(p_contact)<>'object' then raise exception 'Informe os dados próprios do contato.'; end if;
 contact_name:=btrim(p_contact->>'name'); phone:=btrim(coalesce(p_contact->>'phone','')); email:=lower(btrim(coalesce(p_contact->>'email','')));
 if contact_name is null or length(contact_name) not between 2 and 120 or length(phone)>40 or length(email)>254
 or (phone='' and email='') or (email<>'' and email !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$')
 or (phone<>'' and length(regexp_replace(phone,'[^0-9]','','g')) not between 10 and 15)
 or length(coalesce(p_contact->>'company_name',''))>240 or length(coalesce(p_contact->>'city',''))>120
 or length(coalesce(p_contact->>'state',''))>2 then raise exception 'Informe nome e telefone ou e-mail válidos.'; end if;
 insert into public.leads(name,last_name,fullname,cpf,email,phone,city,state,company_name,active,is_deleted,created_by,seller_id)
 values(contact_name,'',contact_name,'',email,phone,coalesce(p_contact->>'city',''),upper(coalesce(p_contact->>'state','')),
 coalesce(p_contact->>'company_name',''),true,false,auth.uid(),auth.uid()) returning id into result;
 end if;
 insert into public.prospect_places(request_id,place_id,lead_id,created_by) values(p_request_id,p_place_id,result,auth.uid());
 return result;
end; $$;
-- Persistent quota counters contain no search terms or Google content.
create table public.prospect_search_quota (
 user_id uuid not null references public.users(id), window_start timestamptz not null,
 requests integer not null default 1 check(requests between 1 and 30), primary key(user_id,window_start)
);
alter table public.prospect_search_quota enable row level security;
revoke all on public.prospect_search_quota from public,anon,authenticated;
create function public.s3_claim_places_search() returns boolean language plpgsql security definer set search_path='' as $$
declare used integer; quota_window timestamptz:=date_trunc('minute',now());
begin
 if not public.s3_prospect_access() then raise exception 'Sem acesso à prospecção.' using errcode='42501'; end if;
 insert into public.prospect_search_quota(user_id,window_start) values(auth.uid(),quota_window)
 on conflict(user_id,window_start) do update set requests=public.prospect_search_quota.requests+1
 where public.prospect_search_quota.requests<30 returning requests into used;
 delete from public.prospect_search_quota where user_id=auth.uid() and window_start<now()-interval '1 hour';
 return used is not null;
end; $$;
revoke all on function public.s3_prospect_access(), public.s3_link_place(uuid,text,uuid,jsonb),public.s3_claim_places_search() from public,anon;
grant execute on function public.s3_prospect_access(),public.s3_link_place(uuid,text,uuid,jsonb),public.s3_claim_places_search() to authenticated;
