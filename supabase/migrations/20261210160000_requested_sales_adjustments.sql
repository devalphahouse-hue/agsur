-- Solicitações de 10/12: quantidade, acesso compartilhado, personalização e prazos.
begin;
alter table public.proposal add column configuration_panel text,
  add column configuration_stripe text, add column configuration_filter text,
  add column configuration_deadline_override date;

-- Preserve existing choices, normalizing known spelling/case variants. The
-- original personalization remains intact in user_aircraft until edited.
with previous as (
 select distinct on (ua.proposal_id) ua.proposal_id,
 case lower(btrim(ua.panel)) when 'mvp' then 'MVP'
   when 'analógico' then 'Analógico' when 'analogico' then 'Analógico'
   when 'analogio' then 'Analógico' end as panel,
 case regexp_replace(lower(btrim(ua.stripe_color)), '^faixa[[:space:]]+', '')
   when 'azul' then 'Azul' when 'verde' then 'Verde' when 'preta' then 'Preta'
   when 'vermelha' then 'Vermelha' end as stripe,
 case regexp_replace(lower(btrim(ua.air_filter)), '[[:space:]_-]+', '', 'g')
   when 'xflow' then 'Xflow' when 'redondo' then 'Redondo' end as filter
 from public.user_aircraft ua where ua.proposal_id is not null and not coalesce(ua.deleted,false)
 order by ua.proposal_id,ua.created_at desc,ua.id
)
update public.proposal p set configuration_panel=previous.panel,
 configuration_stripe=previous.stripe,configuration_filter=previous.filter
from previous where p.id=previous.proposal_id;

create function public.contract_edit_deadline(p_id uuid) returns date
language sql stable security invoker set search_path='' as $$
 select coalesce(p.configuration_deadline_override, aa.delivery_date - 125, aa.configuration_deadline)
 from public.proposal p
 left join lateral (select c.available_aircraft_id from public.contract c where c.proposal_id=p.id and c.cancelled_at is null order by c.created_at desc,c.id limit 1) agreement on true
 left join public.available_aircrafts aa on aa.id=coalesce(agreement.available_aircraft_id,p.available_aircraft_id) where p.id=p_id
$$;
create function public.can_edit_contract_proposal(p_id uuid) returns boolean
language sql stable security invoker set search_path='' as $$
 select public.auth_is_service_request() or (public.auth_is_admin_documentacao() and exists (
 select 1 from public.contract c where c.proposal_id=p_id and c.cancelled_at is null
 and public.contract_edit_deadline(p_id) >= (now() at time zone 'America/Sao_Paulo')::date))
$$;
create or replace function public.guard_proposal_item()
returns trigger language plpgsql set search_path = '' as $$
declare
  parent public.proposal;
  item public.vw_aircraft_items_by_aircraft;
begin
  select * into parent from public.proposal
  where id = case when tg_op = 'DELETE' then old.proposal_id else new.proposal_id end
  for update;
  if not found or (parent.is_contract and not public.can_edit_contract_proposal(parent.id)) or parent.is_deleted or not parent.active then
    raise exception 'Somente propostas abertas podem ter itens alterados.' using errcode = '42501';
  end if;
  if tg_op = 'DELETE' then return old; end if;
  if tg_op = 'UPDATE' and (new.proposal_id is distinct from old.proposal_id
      or new.aircraft_item_id is distinct from old.aircraft_item_id) then
    raise exception 'Remova o item e adicione-o novamente para alterar o vínculo.';
  end if;
  if (case when tg_op = 'INSERT' then new.discount_percent <> 0
           else new.discount_percent is distinct from old.discount_percent end)
      and not (public.auth_is_admin_documentacao() or public.auth_is_service_request()) then
    raise exception 'Somente Admin ou Vendedor Admin pode alterar descontos.' using errcode = '42501';
  end if;
  if new.aircraft_item_id is not null then
    if tg_op = 'INSERT' then
      select * into item from public.vw_aircraft_items_by_aircraft
      where id = new.aircraft_item_id and aircraft_id = parent.aircraft_id
        and active and not coalesce(deleted, false) and item_type = 'optional';
      if not found then raise exception 'Opcional indisponível para esta aeronave.'; end if;
      if exists (select 1 from public.proposal_item
                 where proposal_id = parent.id and aircraft_item_id = new.aircraft_item_id) then
        return null;
      end if;
      new.unit_price := item.price;
      new.quantity := coalesce(new.quantity, item.qty);
    elsif new.unit_price is distinct from old.unit_price  then
      raise exception 'O preço unitário deste item vem do catálogo.';
    end if;
  end if;
  return new;
end;
$$;
create or replace function public.convert_proposal_atomic(
  p_proposal_id uuid, p_email text, p_new_client_id uuid default null
) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_proposal public.proposal;
  v_lead public.leads;
  v_user public.users;
  v_contract uuid;
  v_aircraft uuid;
  v_sale uuid := gen_random_uuid();
  v_created boolean := false;
  v_email text := lower(btrim(p_email));
begin
  if auth.uid() is null or not public.auth_is_admin_documentacao() then
    raise exception 'Sem permissão para converter propostas.' using errcode='42501';
  end if;
  select * into v_proposal from public.proposal where id=p_proposal_id for update;
  if not found or v_proposal.is_deleted or not v_proposal.active then
    raise exception 'Proposta não encontrada ou inativa.';
  end if;
  -- Serialize conversions of the same proposal. A retry returns the original.
  select id into v_contract from public.contract where proposal_id=p_proposal_id and cancelled_at is null;
  if found then
    if not v_proposal.is_contract then
      raise exception 'Existe um contrato anterior incompleto. Peça uma revisão ao administrador.';
    end if;
    return jsonb_build_object('contract_id',v_contract,'client_created',false);
  end if;
  if v_proposal.is_contract then raise exception 'Esta proposta já foi convertida.'; end if;
  if not exists(select 1 from public.proposal_financing where proposal_id=p_proposal_id) then
    raise exception 'A proposta está sem financiamento. Complete o cadastro antes de converter.';
  end if;
  select * into v_lead from public.leads where id=v_proposal.lead_id for update;
  if not found or v_lead.is_deleted then raise exception 'Lead não encontrado ou excluído.'; end if;
  if v_email is null or v_email='' or v_email is distinct from lower(btrim(v_lead.email)) then
    raise exception 'O e-mail do lead mudou. Confira o e-mail antes de converter.';
  end if;
  -- Different proposals can reuse the same client without racing its creation.
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(v_email, 1));
  select * into v_user from public.users where lower(email)=v_email and not is_deleted for update;
  if found then
    if v_user.profile_type::text <> 'Cliente' then
      raise exception 'Este e-mail pertence a um usuário que não é cliente. Corrija o e-mail.';
    end if;
    if v_user.lead_id is null then
      update public.users set lead_id=v_lead.id where id=v_user.id;
      if not found then raise exception 'Sem permissão para vincular o cliente ao lead.' using errcode='42501'; end if;
    end if;
  else
    if p_new_client_id is null then raise exception 'Não foi possível criar o acesso do cliente. Tente novamente.'; end if;
    insert into public.users(id,name,lastname,fullname,email,phone,cpf,profile_type,is_admin,status,lead_id,profile_photo_url)
      values(p_new_client_id,v_lead.name,v_lead.last_name,v_lead.fullname,v_email,v_lead.phone,
        v_lead.cpf,'Cliente',false,'approved',v_lead.id,
        'https://bkzybtmxxzpxtztesdye.supabase.co/storage/v1/object/public/AGSur//user_icon%20(1).png')
      returning * into v_user;
    v_created := true;
  end if;
  insert into public.contract("user_Id",proposal_id,fullprice,created_by)
    values(v_user.id,p_proposal_id,v_proposal.fullprice,auth.uid()) returning id into v_contract;
  insert into public.user_aircraft(created_by,aircraft_status,proposal_id,contract_id)
    values(auth.uid(),'processing',p_proposal_id,v_contract) returning id into v_aircraft;
  insert into public.sales(id,seller_id,proposal_id,fullprice,seller_commission,company_commission,created_by)
    values(v_sale,v_proposal.created_by,p_proposal_id,v_proposal.fullprice,
      case when coalesce(v_lead.is_referral,false) then 4500 else 7500 end,
      greatest(v_proposal.fullprice,0)*0.02,auth.uid());
  insert into public.financial(financial_type,sale_id,description,financial_status,created_by)
    values('income',v_sale,'Venda de aeronave','pending',auth.uid());
  insert into public.tracking(user_aircraft,tracking_description,"isCheck","order")
    select v_aircraft,description,false,(ordinality-1)::smallint from unnest(array[
      'Cadastro Inicial','Personalização da Aeronave','Solicitar Proforma Invoice',
      'Reservar Equipamento Agrícola Inox','Pagar Reserva','Pagamento 5%','Status Fiscal',
      'Contratação de Despachante Aduaneiro','Reserva de Marcas (RAB)','Formalização de Pagamento',
      'Aprovação de Crédito','Pré-contrato (Novo)','Contratação de Seguro','Apólices (Casco, LUC, RETA)',
      'Saldo de Entrada','Links de Acompanhamento','Documentação para Oficina',
      'Assinatura de Contrato Final','Documentação do Despachante','Desembaraço Aduaneiro','Liberação para Voo'
    ]) with ordinality as stages(description,ordinality);
  update public.user_aircraft set panel=v_proposal.configuration_panel, stripe_color=v_proposal.configuration_stripe, air_filter=v_proposal.configuration_filter where id=v_aircraft;
  update public.proposal set is_contract=true where id=p_proposal_id;
  if not found then raise exception 'Sem permissão para concluir a conversão.' using errcode='42501'; end if;
  return jsonb_build_object('contract_id',v_contract,'client_created',v_created);
end;
$$;
create or replace view public.vw_stock_units
with (security_invoker = on) as
select
  aa.id,
  aa.aircraft_model          as aircraft_id,
  a.aircraft_model           as aircraft_model_name,
  a.aircraft_photo_url,
  a.featured,
  aa.serial_number,
  aa.registration_prefix,
  aa.manufacture_date,
  aa.configuration_deadline,
  aa.delivery_date,
  aa.entry_year,
  aa.status,
  aa.in_stock,
  aa.created_at,
  c.id                       as contract_id,
  c.proposal_id              as contract_proposal_id,
  array(select coalesce(nullif(p.id_ref::text, ''), p.id::text) from public.proposal p
    where p.available_aircraft_id = aa.id and p.active and not p.is_deleted and not p.is_contract
      and c.id is null
    order by p.created_at, p.id) as open_proposal_refs,
  array(select coalesce(nullif(u.fullname,''),u.email,'Vendedor não informado') || ' · #' || coalesce(p.id_ref::text,p.id::text)
    from public.proposal p left join public.leads l on l.id=p.lead_id
    left join public.users u on u.id=coalesce(l.seller_id,p.created_by)
    where p.available_aircraft_id=aa.id and p.active and not p.is_deleted and not p.is_contract and c.id is null
    order by p.created_at,p.id) as negotiation_sellers
from public.available_aircrafts aa
join public.aircrafts a on a.id = aa.aircraft_model
left join public.contract c
  on c.available_aircraft_id = aa.id and c.cancelled_at is null;



-- RPCs retain RLS. Deadlines can only be set by administrators; other writes
-- to a converted proposal require the unexpired deadline, including direct API writes.
create function public.guard_sales_configuration() returns trigger
language plpgsql set search_path='' as $$
begin
 if new.configuration_deadline_override is distinct from old.configuration_deadline_override
   and not (public.auth_is_admin_documentacao() or public.auth_is_service_request()) then
   raise exception 'Somente administradores podem definir o prazo.' using errcode='42501';
 end if;
 if old.is_contract and (to_jsonb(new)-'configuration_deadline_override') is distinct from (to_jsonb(old)-'configuration_deadline_override')
   and not public.can_edit_contract_proposal(old.id) then
   raise exception 'Prazo de edição encerrado. Solicite a alteração do prazo ao administrador.' using errcode='42501';
 end if;
 if old.is_contract and (new.configuration_panel is distinct from old.configuration_panel
   or new.configuration_stripe is distinct from old.configuration_stripe
   or new.configuration_filter is distinct from old.configuration_filter)
   and not public.can_edit_contract_proposal(old.id) then
   raise exception 'Prazo de edição encerrado. Solicite a alteração do prazo ao administrador.' using errcode='42501';
 end if;
 if (new.configuration_panel is not null and new.configuration_panel not in ('MVP','Analógico'))
 or (new.configuration_stripe is not null and new.configuration_stripe not in ('Azul','Verde','Preta','Vermelha'))
 or (new.configuration_filter is not null and new.configuration_filter not in ('Xflow','Redondo')) then
   raise exception 'Selecione uma configuração válida.';
 end if;
 if new.is_contract and not old.is_contract and
 (new.configuration_panel is null or new.configuration_stripe is null or new.configuration_filter is null) then
   raise exception 'Complete painel, faixa e filtro antes de converter.';
 end if;
 return new;
end $$;
create trigger sales_configuration_guard before update on public.proposal
 for each row execute function public.guard_sales_configuration();

create function public.save_sales_configuration(p_id uuid,p_panel text,p_stripe text,p_filter text,p_deadline date default null)
returns void language plpgsql security invoker set search_path='' as $$
begin
 if not public.auth_is_seller_or_admin() then raise exception 'Sem permissão.' using errcode='42501'; end if;
 if p_panel is null or p_stripe is null or p_filter is null then raise exception 'Selecione painel, faixa e filtro.'; end if;
 -- First update the admin override, then check the resulting edit window.
 if p_deadline is not null then
   if not public.auth_is_admin_documentacao() then raise exception 'Somente administradores podem definir o prazo.' using errcode='42501'; end if;
   update public.proposal set configuration_deadline_override=p_deadline where id=p_id;
 end if;
 update public.proposal set configuration_panel=p_panel,configuration_stripe=p_stripe,configuration_filter=p_filter where id=p_id;
 if not found then raise exception 'Proposta indisponível.'; end if;
 update public.user_aircraft set panel=p_panel,stripe_color=p_stripe,air_filter=p_filter where proposal_id=p_id;
end $$;

create function public.create_configured_proposal(p_id uuid,p_lead_id uuid,p_aircraft_id uuid,p_stock_unit_id uuid,
 p_reference text,p_financing jsonb,p_items jsonb,p_configuration jsonb)
returns uuid language plpgsql security invoker set search_path='' as $$
declare v_id uuid;
begin
 v_id:=public.create_proposal_with_items(p_id,p_lead_id,p_aircraft_id,p_stock_unit_id,p_reference,p_financing,p_items);
 perform public.save_sales_configuration(v_id,p_configuration->>'panel',p_configuration->>'stripe',p_configuration->>'filter');
 return v_id;
end $$;

-- Persist personalization back into the proposal so both editors see the same choices.
create function public.guard_aircraft_personalization() returns trigger
language plpgsql set search_path='' as $$
begin
 if (new.panel,new.stripe_color,new.air_filter) is distinct from (old.panel,old.stripe_color,old.air_filter) then
   if exists(select 1 from public.proposal p where p.id=new.proposal_id and p.is_contract)
      and not public.can_edit_contract_proposal(new.proposal_id) then
     raise exception 'Prazo de personalização encerrado ou acesso sem permissão.' using errcode='42501';
   end if;
   update public.proposal set configuration_panel=new.panel,configuration_stripe=new.stripe_color,configuration_filter=new.air_filter
    where id=new.proposal_id;
 end if;
 return new;
end $$;
create trigger aircraft_personalization_guard before update of panel,stripe_color,air_filter on public.user_aircraft
 for each row execute function public.guard_aircraft_personalization();

create function public.admin_set_client_password(p_user_id uuid,p_password text) returns void
language plpgsql security definer set search_path=public,auth,extensions as $$
begin
 if not (public.auth_is_admin_master() or public.auth_is_admin_documentacao()) then raise exception 'Sem permissão.' using errcode='42501'; end if;
 if p_password is null or length(p_password)<12 or length(p_password)>128 or p_password !~ '[A-Za-z]' or p_password !~ '[0-9]' then
   raise exception 'Use de 12 a 128 caracteres com letras e números.';
 end if;
 if not exists(select 1 from public.users where id=p_user_id and profile_type='Cliente' and not is_deleted) then
   raise exception 'Cliente indisponível.';
 end if;
 update auth.users set encrypted_password=extensions.crypt(p_password,extensions.gen_salt('bf')) where id=p_user_id;
 if not found then raise exception 'Conta de acesso indisponível.'; end if;
 delete from auth.sessions where user_id=p_user_id;
 delete from auth.refresh_tokens where user_id=p_user_id::text;
end $$;

revoke all on function public.contract_edit_deadline(uuid),public.can_edit_contract_proposal(uuid),
 public.save_sales_configuration(uuid,text,text,text,date),public.create_configured_proposal(uuid,uuid,uuid,uuid,text,jsonb,jsonb,jsonb),
 public.admin_set_client_password(uuid,text) from public,anon;
grant execute on function public.contract_edit_deadline(uuid),public.can_edit_contract_proposal(uuid),
 public.save_sales_configuration(uuid,text,text,text,date),public.create_configured_proposal(uuid,uuid,uuid,uuid,text,jsonb,jsonb,jsonb),
 public.admin_set_client_password(uuid,text) to authenticated, service_role;

create or replace function public.operational_notifications(p_limit integer default 100)
returns table(
  kind text, record_id uuid, proposal_id uuid, title text, subtitle text,
  detail text, due_at timestamptz, due_on date, total_count bigint
)
language sql stable security invoker set search_path = '' as $$
  with deals as (
    select p.id, p.aircraft_id, p.id_ref, p.lead_id, p.created_by,
           coalesce(nullif(l.fullname, ''), nullif(l.name, ''), 'Cliente') as client,
           coalesce(l.seller_id, p.created_by) as seller
    from public.proposal p left join public.leads l on l.id = p.lead_id
    where p.active and not p.is_deleted
      and (public.auth_is_admin_documentacao() or
        (public.auth_is_vendedor() and coalesce(l.seller_id, p.created_by) = auth.uid()))
  ), alerts as (
    select 'tracking'::text as kind, ua.id as record_id, p.id as proposal_id,
      coalesce(a.aircraft_model::text, 'Aeronave') as title, p.client::text as subtitle,
      case when current_stage."order" in (16, 18)
        then 'Documentação pendente: ' || current_stage.tracking_description
        else 'Em andamento: ' || current_stage.tracking_description end as detail,
      (current_stage.due_on + 1)::timestamp at time zone 'America/Sao_Paulo' as due_at,
      current_stage.due_on
    from deals p
    join public.user_aircraft ua on ua.proposal_id = p.id and not coalesce(ua.deleted, false)
    left join lateral (
      select c.cancelled_at, c.available_aircraft_id
      from public.contract c where c.id = ua.contract_id
        or (ua.contract_id is null and c.proposal_id = p.id)
      order by (c.cancelled_at is null) desc, c.created_at desc limit 1
    ) agreement on true
    left join public.available_aircrafts unit on unit.id = agreement.available_aircraft_id
    left join public.aircrafts a on a.id = coalesce(unit.aircraft_model, p.aircraft_id)
    left join lateral (
      select btrim(d.payment_method::text) as method
      from public.tracking t join public.tracking_details d on d.tracking_id = t.id
      where t.user_aircraft = ua.id and t."order" = 9 limit 1
    ) payment on true
    join lateral (
      select t."order", t.tracking_description, t.due_on
      from public.tracking t where t.user_aircraft = ua.id and not coalesce(t."isCheck", false)
        and (payment.method is distinct from 'vista' or t."order" not in (10, 11, 17))
      order by t."order", t.id limit 1
    ) current_stage on true
    where agreement.cancelled_at is null
    union all
    select 'tracking', ua.id, p.id, 'Prazo de personalização · #' || coalesce(p.id_ref::text,p.id::text), p.client,
      'Prazo de edição da configuração da aeronave. Confira painel, faixa e filtro.',
      public.contract_edit_deadline(p.id)::timestamp at time zone 'America/Sao_Paulo', public.contract_edit_deadline(p.id)
    from deals p join public.contract c on c.proposal_id=p.id
    join public.user_aircraft ua on ua.contract_id=c.id and not coalesce(ua.deleted,false)
    where c.cancelled_at is null and public.contract_edit_deadline(p.id) between (now() at time zone 'America/Sao_Paulo')::date and (now() at time zone 'America/Sao_Paulo')::date+10
    union all
    select 'follow_up', c.id, p.id,
      ('Retomar contato · #' || coalesce(p.id_ref::text, p.id::text)), p.client,
      'Contato programado após cancelamento.', c.cancellation_follow_up_at, null::date
    from deals p join public.contract c on c.proposal_id = p.id
    where c.cancelled_at is not null and c.cancellation_follow_up_at <= now()
      and c.cancellation_follow_up_done_at is null and p.seller = auth.uid()
    union all
    select 'contract_change', r.id, p.id,
      ('Alteração de contrato · #' || coalesce(p.id_ref::text, p.id::text)), p.client,
      r.description, null::timestamptz, null::date
    from deals p join public.contract c on c.proposal_id = p.id
    join public.contract_change_requests r on r.contract_id = c.id
    where public.auth_is_admin_documentacao() and r.resolved_at is null
    union all
    select 'client_waiting', l.id, null::uuid, 'Cliente aguardando',
      coalesce(nullif(l.fullname, ''), nullif(l.name, ''), 'Cliente')::text,
      coalesce(l.waiting_reason, 'Aguardando retorno.'),
      (l.waiting_until + 1)::timestamp at time zone 'America/Sao_Paulo', l.waiting_until
    from public.leads l
    where l.waiting_until is not null and l.active and not l.is_deleted
      and (public.auth_is_admin_documentacao() or
        (public.auth_is_vendedor() and coalesce(l.seller_id, l.created_by) = auth.uid()))
  )
  select alerts.*, count(*) over () from alerts
  order by (due_at <= now()) desc nulls last, due_at asc nulls last, title, record_id
  limit least(greatest(coalesce(p_limit, 100), 1), 500);
$$;

create function public.guard_contract_deadline() returns trigger language plpgsql set search_path='' as $$
begin
 if tg_table_name='proposal_financing' then
   if exists(select 1 from public.proposal p where p.id=coalesce(new.proposal_id,old.proposal_id) and p.is_contract)
     and not public.can_edit_contract_proposal(coalesce(new.proposal_id,old.proposal_id)) then
     raise exception 'Prazo de edição do financiamento encerrado.' using errcode='42501';
   end if;
 elsif new.available_aircraft_id is distinct from old.available_aircraft_id
     and not public.can_edit_contract_proposal(old.proposal_id) then
   raise exception 'Prazo de edição do contrato encerrado.' using errcode='42501';
 end if;
 return coalesce(new,old);
end $$;
create trigger financing_contract_deadline before update or delete on public.proposal_financing for each row execute function public.guard_contract_deadline();
create trigger contract_unit_deadline before update of available_aircraft_id on public.contract for each row execute function public.guard_contract_deadline();

-- Seller fallback is the proposal author only when no seller was assigned.
create or replace function public.whatsapp_reminder_recipients(p_lead_id uuid, p_type text)
returns table(id uuid, name text, phone text)
language plpgsql security definer set search_path = '' as $$
begin
  if not public.whatsapp_panel_allowed() then
    raise exception 'Acesso negado' using errcode = '42501';
  end if;
  if not exists(select 1 from public.leads l where l.id = p_lead_id and not l.is_deleted) then
    raise exception 'Cliente indisponível';
  end if;
  if p_type = 'cliente' then
    return query
      select l.id, coalesce(l.fullname, l.name), coalesce(public.phone_to_e164(l.phone), client.phone)
      from public.leads l
      left join lateral (
        select public.phone_to_e164(u.phone) as phone from public.users u
        where u.lead_id = l.id and u.profile_type = 'Cliente'
          and not u.is_deleted and public.phone_to_e164(u.phone) is not null
        order by u.is_active desc nulls last, u.id limit 1
      ) client on true
      where l.id = p_lead_id and not l.wa_opt_out
        and coalesce(public.phone_to_e164(l.phone), client.phone) is not null;
  elsif p_type = 'vendedor' then
    return query select u.id, coalesce(u.fullname, u.name), public.phone_to_e164(u.phone) from public.users u
      join public.leads l on u.id=coalesce(l.seller_id,(select p.created_by from public.proposal p where p.lead_id=l.id order by p.created_at desc,p.id limit 1))
      where l.id = p_lead_id and u.is_active and not u.is_deleted;
  elsif p_type = 'equipe' then
    return query select u.id, coalesce(u.fullname, u.name), u.phone from public.users u
      join public.reminder_team_members t on t.user_id = u.id
      where t.enabled and u.is_active and not u.is_deleted order by u.name;
  else
    raise exception 'Destinatário inválido';
  end if;
end;
$$;
create function public.sync_edited_contract_total() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if new.is_contract and new.fullprice is distinct from old.fullprice then
   if not public.can_edit_contract_proposal(new.id) then
     raise exception 'Prazo de edição do contrato encerrado.' using errcode='42501';
   end if;
   update public.contract set fullprice=new.fullprice where proposal_id=new.id and cancelled_at is null;
   update public.sales set fullprice=new.fullprice,company_commission=round(new.fullprice*.02,2)
    where proposal_id=new.id;
 end if;
 return null;
end $$;
create trigger contract_price_sync after update of fullprice on public.proposal for each row execute function public.sync_edited_contract_total();

create function public.prefill_stock_financing_date() returns trigger language plpgsql set search_path='' as $$
declare delivery date;
begin
 if new.available_aircraft_id is distinct from old.available_aircraft_id and new.available_aircraft_id is not null and not new.is_contract then
   select delivery_date into delivery from public.available_aircrafts where id=new.available_aircraft_id;
   if delivery is not null then update public.proposal_financing set credit_date=delivery where proposal_id=new.id; end if;
 end if;
 return null;
end $$;
create trigger stock_financing_date after update of available_aircraft_id on public.proposal for each row execute function public.prefill_stock_financing_date();
CREATE OR REPLACE FUNCTION public.get_proposal_details(p_proposal_id uuid)
 RETURNS TABLE(proposal json, proposal_lead json, proposal_company json, proposal_address json, proposal_aircraft json, proposal_series_items json, proposal_optional_items json)
 LANGUAGE plpgsql
AS $function$BEGIN
    RETURN QUERY
    WITH ordered_optional_items AS (
        SELECT
            pi.id,
            pi.proposal_id,
            pi.aircraft_item_id,
            pi.created_at,
            coalesce(ai2.id, pi.id) AS item_id,
            coalesce(pi.quantity, ai2.qty) as qty,
            round(coalesce(pi.unit_price, ai2.price)::numeric * (1 - pi.discount_percent / 100), 2) as price,
            coalesce(pi.unit_price, ai2.price) as unit_price,
            pi.discount_percent,
            ai2.category_id,
            coalesce(pi.manual_name, ai2.item_name) as item_name,
            coalesce(cat2.category_name, 'Itens personalizados') as category_name
        FROM
            public.proposal_item pi
        LEFT JOIN
            public.aircraft_items ai2 ON ai2.id = pi.aircraft_item_id
        LEFT JOIN
            public.category cat2 ON cat2.id = ai2.category_id
        WHERE
            pi.proposal_id = p_proposal_id
            AND (pi.aircraft_item_id is null OR ai2.item_type = 'optional')
        ORDER BY
            cat2.category_name
    )
    SELECT
        -- Proposal
        json_build_object(
            'id', p.id,
            'lead_id', p.lead_id,
            'aircraft_id', p."aircraft_id",
            'fullprice', p.fullprice,
            'created_at', p.created_at,
            'created_by', p.created_by,
            'id_ref', p.id_ref,
            'is_contract', p.is_contract,
            'configuration_panel', p.configuration_panel,
            'configuration_stripe', p.configuration_stripe,
            'configuration_filter', p.configuration_filter,

            'delivery_date', (select unit.delivery_date from public.available_aircrafts unit
                where unit.id = p.available_aircraft_id)
        ) AS proposal,
        -- Lead
        json_build_object(
            'id', l.id,
            'fullname', COALESCE(l.name || ' ' || COALESCE(l.last_name, ''), 'Não cadastrado'),
            'email', COALESCE(l.email, 'Não cadastrado'),
            'phone', COALESCE(l.phone, 'Não cadastrado')
        ) AS proposal_lead,
        -- Company
        json_build_object(
            'id', COALESCE(c.id::text, 'Não cadastrado'),
            'company_name', COALESCE(c.company_name, 'Não cadastrado'),
            'cnpj', COALESCE(c.cnpj, 'Não cadastrado'),
            'phone', COALESCE(c.phone, 'Não cadastrado'),
            'cpf', COALESCE(c.cpf, 'Não cadastrado'),
            'type_doc', COALESCE(c.type_doc, '0')
        ) AS proposal_company,
        -- Address
        json_build_object(
            'id', COALESCE(a.id::text, 'Não cadastrado'),
            'zipcode', COALESCE(a.zipcode, 'Não cadastrado'),
            'street', COALESCE(a.street, 'Não cadastrado'),
            'number', COALESCE(a.number, 'Não cadastrado'),
            'neighborhood', COALESCE(a.neighborhood, 'Não cadastrado'),
            'city', COALESCE(a.city, 'Não cadastrado'),
            'state', COALESCE(a.state, 'Não cadastrado'),
            'complement', COALESCE(NULLIF(a.complement, ''), 'Não cadastrado')
        ) AS proposal_address,
        -- Aircraft
        json_build_object(
            'aircraft_photo_url', COALESCE(air.aircraft_photo_url, 'Não cadastrado'),
            'aircraft_model', COALESCE(air.aircraft_model, 'Não cadastrado'),
            'aircraft_year', COALESCE(air.aircraft_year, 'Não cadastrado'),
            'aircraft_description', COALESCE(air.aircraft_description, 'Não cadastrado'),
            'hopper', COALESCE(air.hopper, 0)
        ) AS proposal_aircraft,
        -- Series Items: SÓ os itens vinculados ao avião da proposta
        COALESCE(
            json_agg(
                json_build_object(
                    'item_name', ai.item_name,
                    'item_type', ai.item_type,
                    'qty', ai.qty,
                    'price', ai.price,
                    'category_id', ai.category_id,
                    'category_name', (SELECT cat.category_name FROM public.category cat WHERE cat.id = ai.category_id)
                )
                ORDER BY ai.item_name, ai.id
            ) FILTER (WHERE ai.item_type = 'series' AND ai.active = true AND NOT COALESCE(ai.deleted, false)),
            '[]'
        ) AS proposal_series_items,
        -- Optional Items (ordenados por category_name)
        COALESCE(
            (SELECT json_agg(
                json_build_object(
                    'id', oi.id,
                    'proposal_id', oi.proposal_id,
                    'aircraft_item_id', oi.aircraft_item_id,
                    'unit_price', oi.unit_price,
                    'discount_percent', oi.discount_percent,
                    'created_at', oi.created_at,
                    'item', json_build_object(
                        'id', oi.item_id,
                        'qty', oi.qty,
                        'price', oi.price,
                        'category_id', oi.category_id,
                        'item_name', oi.item_name,
                        'category_name', oi.category_name
                    )
                )
            ) FROM ordered_optional_items oi),
            '[]'
        ) AS proposal_optional_items
    FROM
        public.proposal p
    LEFT JOIN
        public.leads l ON l.id = p.lead_id
    LEFT JOIN
        public.company c ON c.lead_id = p.lead_id
    LEFT JOIN
        public.address a ON a.company_id = c.id
    LEFT JOIN
        public.users u ON u.id = p.created_by
    LEFT JOIN
        public.aircrafts air ON air.id = p."aircraft_id"
    LEFT JOIN
        public.aircraft_item_links ail ON ail.aircraft_id = p."aircraft_id"
    LEFT JOIN
        public.aircraft_items ai ON ai.id = ail.aircraft_item_id AND ai.item_type = 'series'
    WHERE
        p.id = p_proposal_id
    GROUP BY
        p.id, p.lead_id, p."aircraft_id", p.fullprice, p.created_at, p.created_by, p.id_ref, l.id,
        l.name, l.last_name, l.email, l.phone,
        c.id, c.company_name, c.cnpj, c.phone,
        a.id, a.zipcode, a.street, a.number, a.neighborhood, a.city, a.state, a.complement,
        u.fullname,
        air.aircraft_photo_url, air.aircraft_model, air.aircraft_year, air.aircraft_description, air.hopper;

    IF NOT FOUND THEN
        RETURN QUERY
        SELECT
            '{"id": "Não cadastrado", "lead_id": "Não cadastrado", "aircraft_id": "Não cadastrado", "fullprice": 0, "created_at": "Não cadastrado", "created_by": "Não cadastrado", "id_ref": "Não cadastrado"}'::json AS proposal,
            '{"fullname": "Não cadastrado", "email": "Não cadastrado", "phone": "Não cadastrado"}'::json AS proposal_lead,
            '{"id": "Não cadastrado", "company_name": "Não cadastrado", "cnpj": "Não cadastrado", "phone": "Não cadastrado"}'::json AS proposal_company,
            '{"id": "Não cadastrado", "zipcode": "Não cadastrado", "street": "Não cadastrado", "number": "Não cadastrado", "neighborhood": "Não cadastrado", "city": "Não cadastrado", "state": "Não cadastrado", "complement": "Não cadastrado"}'::json AS proposal_address,
            '{"aircraft_photo_url": "Não cadastrado", "aircraft_model": "Não cadastrado", "aircraft_year": "Não cadastrado", "aircraft_description": "Não cadastrado", "hopper": 0}'::json AS aircraft,
            '[]'::json AS proposal_series_items,
            '[]'::json AS proposal_optional_items;
    END IF;
END;$function$;
commit;
