
create table public.co_aspa_settings (
 singleton boolean primary key default true check(singleton),
 online_enabled boolean not null default false,
 cash_actor uuid not null references auth.users(id) on delete restrict
);
insert into public.co_aspa_settings(cash_actor)
select a.user_id from public.co_portal_admin a join auth.users u on u.id=a.user_id
where lower(u.email)='consultorcledemilsonoliveira@gmail.com';
create table public.co_aspa_service_rules (
 service_id uuid primary key references public.co_portal_prices(id) on delete cascade,
 visits smallint not null default 1 check(visits in (1,4)),
 online_allowed boolean not null default false
);
insert into public.co_aspa_service_rules(service_id,visits,online_allowed)
select id,case when lower(title)='pacote mensal' then 4 else 1 end,
 lower(title) in ('limpeza automotiva completa','pacote mensal','limpeza de motocicletas')
from public.co_portal_prices where area='auto_spa';
create table public.co_aspa_orders (
 id uuid primary key, token uuid not null, service_id uuid references public.co_portal_prices(id) on delete restrict,
 service_title text not null check(char_length(service_title) between 1 and 100),
 customer_name text not null check(char_length(customer_name) between 2 and 100),
 phone text not null check(phone ~ '^55[1-9][0-9][2-9][0-9]{7,8}$'),
 vehicle text not null check(char_length(vehicle) between 2 and 100),
 amount_cents bigint not null check(amount_cents between 1 and 999999999999),
 visits smallint not null check(visits in(1,4)),
 source text not null check(source in('online','manual')),
 state text not null check(state in('hold','active','expired','cancelled','review')),
 payment_state text not null default 'pending' check(payment_state in('pending','paid','refunded')),
 checkout_url text, provider_slug text, provider_transaction text unique,
 checkout_expires timestamptz, hold_expires timestamptz,
 request_fingerprint text, cash_id uuid unique references public.co_portal_cash(id),
 refund_cash_id uuid unique references public.co_portal_cash(id),
 paid_at timestamptz, created_at timestamptz not null default now(),
 created_by uuid not null references auth.users(id) on delete restrict,
 check((source='online' and checkout_expires is not null and hold_expires>checkout_expires) or
       (source='manual' and checkout_expires is null and hold_expires is null)),
 check((payment_state='pending' and cash_id is null and paid_at is null) or
       (payment_state in('paid','refunded') and cash_id is not null and paid_at is not null)),
 check((payment_state='refunded')=(refund_cash_id is not null))
);
create table public.co_aspa_slots (
 id uuid primary key default gen_random_uuid(),
 order_id uuid references public.co_aspa_orders(id) on delete restrict,
 day date not null, slot smallint not null check(slot between 0 and 3),
 state text not null check(state in('held','reserved','completed','cancelled','blocked')),
 reason text check(char_length(reason)<=160),
 created_at timestamptz not null default now(),
 check((order_id is null and state in ('blocked','cancelled')) or (order_id is not null and state<>'blocked'))
);
create unique index co_aspa_slots_one_per_time on public.co_aspa_slots(day,slot) where state in ('held','reserved','completed','blocked');
create index co_aspa_slots_order_idx on public.co_aspa_slots(order_id);
create index co_aspa_orders_hold_idx on public.co_aspa_orders(hold_expires) where state='hold';
create index co_aspa_orders_phone_idx on public.co_aspa_orders(phone,created_at desc);
create index co_aspa_orders_fingerprint_idx on public.co_aspa_orders(request_fingerprint,created_at desc) where source='online';
create index co_aspa_orders_review_idx on public.co_aspa_orders(created_at desc) where state='review';
alter table public.co_aspa_settings enable row level security;
alter table public.co_aspa_service_rules enable row level security;
alter table public.co_aspa_orders enable row level security;
alter table public.co_aspa_slots enable row level security;
revoke all on public.co_aspa_settings,public.co_aspa_service_rules,public.co_aspa_orders,public.co_aspa_slots from public,anon,authenticated;
grant select,insert,update,delete on public.co_aspa_settings,public.co_aspa_service_rules,public.co_aspa_orders,public.co_aspa_slots to service_role;

create or replace function public.co_aspa_agenda(p_action text,p_data jsonb default '{}'::jsonb,p_actor uuid default null) returns jsonb
language plpgsql security invoker set search_path=pg_catalog,public as $$
declare
 cfg public.co_aspa_settings%rowtype;
 ord public.co_aspa_orders%rowtype;
 prev public.co_aspa_slots%rowtype;
 svc public.co_portal_prices%rowtype;
 rule public.co_aspa_service_rules%rowtype;
 a uuid; idv uuid; tokenv uuid; d date; sv smallint; n integer; amt bigint; c uuid; rt uuid;
 nm text; ph text; veh text; method text; isonline boolean; expiry timestamptz;
 days jsonb; entry jsonb; daymin date; daymax date; slotstart timestamptz;
 localday date := (now() at time zone 'America/Sao_Paulo')::date;
 result jsonb; booked_count integer;
begin
 select * into strict cfg from public.co_aspa_settings where singleton;
 if p_actor is not null and not exists(select 1 from public.co_portal_admin where user_id=p_actor) then raise exception 'Acesso não autorizado'; end if;
 if p_action in ('admin_day','toggle','rules','rule','manual','block','unblock','move','complete','cancel','pay','refund','review_order','recover') and p_actor is null then raise exception 'Acesso não autorizado'; end if;
 if p_action='config' then
  return jsonb_build_object('enabled',cfg.online_enabled,'today',localday,'services',coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'title',p.title,'price_cents',p.price_cents,'visits',coalesce(r.visits,1),'online',coalesce(r.online_allowed,false) and coalesce(p.price_cents,0)>0 and p.published) order by p.sort_order,p.created_at) from public.co_portal_prices p left join public.co_aspa_service_rules r on p.id=r.service_id where p.area='auto_spa' and (p.published or p_actor is not null)),'[]'::jsonb));
 end if;
 if p_action='slots' then
  d:=(p_data->>'day')::date;
  if d<localday or d>localday+60 then raise exception 'Escolha uma data válida nos próximos 60 dias'; end if;
  select jsonb_agg(jsonb_build_object('slot',s,'free',((d+time '07:00'+s*interval '150 minutes') at time zone 'America/Sao_Paulo')>now()+interval '20 minutes' and not exists(
   select 1 from public.co_aspa_slots x left join public.co_aspa_orders o on o.id=x.order_id where x.day=d and x.slot=s and
   (x.state in('reserved','completed','blocked') or (x.state='held' and o.state='hold' and o.hold_expires>now()))
  )) order by s) into result from generate_series(0,3) s;
  return result;
 end if;
 -- Serialize mutations and expiry reconciliation. The partial unique index is the hard second line of defense.
 perform pg_advisory_xact_lock(hashtextextended('co_aspa_agenda_v1',0));
 update public.co_aspa_slots x set state='cancelled' from public.co_aspa_orders o where x.order_id=o.id and x.state='held' and o.state='hold' and o.hold_expires<=now();
 update public.co_aspa_orders set state='expired' where state='hold' and hold_expires<=now();
 if p_action='admin_day' then
  d:=(p_data->>'day')::date;
  return jsonb_build_object('enabled',cfg.online_enabled,'day',d,'slots',coalesce((select jsonb_agg(jsonb_build_object('id',s.id,'day',s.day,'slot',s.slot,'state',s.state,'reason',s.reason,'order',case when o.id is null then null else to_jsonb(o)-'token'-'request_fingerprint'-'checkout_url' end) order by s.slot) from public.co_aspa_slots s left join public.co_aspa_orders o on o.id=s.order_id where s.day=d and s.state<>'cancelled'),'[]'::jsonb),'review',coalesce((select jsonb_agg(to_jsonb(z)-'token'-'request_fingerprint'-'checkout_url') from (select * from public.co_aspa_orders where state='review' or (state='cancelled' and payment_state='paid') order by created_at desc limit 100) z),'[]'::jsonb),'payments',coalesce((select jsonb_agg(to_jsonb(z)-'token'-'request_fingerprint'-'checkout_url') from (select * from public.co_aspa_orders where source='online' and payment_state='pending' and created_at>now()-interval '30 days' order by created_at desc limit 100) z),'[]'::jsonb));
 end if;
 if p_action='toggle' then update public.co_aspa_settings set online_enabled=(p_data->>'enabled')::boolean where singleton; return jsonb_build_object('ok',true);end if;
 if p_action='rule' then
  idv:=(p_data->>'service_id')::uuid;
  if not exists(select 1 from public.co_portal_prices where id=idv and area='auto_spa') then raise exception 'Serviço não encontrado'; end if;
  insert into public.co_aspa_service_rules(service_id,visits,online_allowed) values(idv,(p_data->>'visits')::smallint,(p_data->>'online')::boolean)
  on conflict(service_id) do update set visits=excluded.visits,online_allowed=excluded.online_allowed;
  return jsonb_build_object('ok',true);
 end if;
 if p_action in ('reserve','manual') then
  isonline:=p_action='reserve';
  if isonline and not cfg.online_enabled then raise exception 'Agenda online temporariamente indisponível'; end if;
  idv:=(p_data->>'id')::uuid;tokenv:=(p_data->>'token')::uuid;
  select * into ord from public.co_aspa_orders where id=idv;
  if found then
   if ord.token<>tokenv or (isonline and ord.source<>'online') or (not isonline and ord.source<>'manual') then raise exception 'Pedido inválido';end if;
   return jsonb_build_object('created',false,'order',to_jsonb(ord));
  end if;
  select * into svc from public.co_portal_prices where id=(p_data->>'service_id')::uuid and area='auto_spa';
  if not found then raise exception 'Escolha um serviço válido';end if;
  select * into rule from public.co_aspa_service_rules where service_id=svc.id;
  n:=coalesce(rule.visits,1);
  if isonline and (not svc.published or not coalesce(rule.online_allowed,false) or coalesce(svc.price_cents,0)<=0) then raise exception 'Serviço disponível apenas por atendimento direto';end if;
  amt:=case when isonline then svc.price_cents else coalesce((p_data->>'amount_cents')::bigint,svc.price_cents) end;
  if amt is null or amt<1 or amt>999999999999 then raise exception 'Informe o valor do serviço';end if;
  if isonline and (p_data->>'expected_cents')::bigint is distinct from amt then raise exception 'O preço mudou. Atualize a página antes de pagar';end if;
  nm:=btrim(p_data->>'customer_name');ph:=p_data->>'phone';veh:=btrim(p_data->>'vehicle');
  if nm is null or char_length(nm) not between 2 and 100 or ph is null or ph !~ '^55[1-9][0-9][2-9][0-9]{7,8}$' or veh is null or char_length(veh) not between 2 and 100 then raise exception 'Preencha nome, WhatsApp e veículo corretamente';end if;
  if isonline then
   if exists(select 1 from public.co_aspa_orders where phone=ph and state='hold' and hold_expires>now()) then raise exception 'Já existe uma reserva aguardando pagamento neste telefone';end if;
   if (select count(*) from public.co_aspa_orders where source='online' and created_at>now()-interval '15 minutes' and (request_fingerprint=p_data->>'fingerprint' or phone=ph))>=5 then raise exception 'Muitas tentativas. Aguarde alguns minutos';end if;
  end if;
  days:=p_data->'slots';
  if jsonb_typeof(days) is distinct from 'array' or jsonb_array_length(days)<>n then raise exception 'Escolha todos os horários do serviço';end if;
  if (select count(distinct v->>'day') from jsonb_array_elements(days) v)<>n then raise exception 'Escolha dias diferentes para cada atendimento';end if;
  select min((v->>'day')::date),max((v->>'day')::date) into daymin,daymax from jsonb_array_elements(days) v;
  if daymax-daymin>30 then raise exception 'Os quatro atendimentos devem ocorrer num intervalo de até 30 dias';end if;
  for entry in select * from jsonb_array_elements(days) loop
   d:=(entry->>'day')::date;sv:=(entry->>'slot')::smallint;
   if d is null or sv is null or d<localday or d>localday+60 or sv not between 0 and 3 then raise exception 'Horário inválido';end if;
   slotstart:=(d+time '07:00'+sv*interval '150 minutes') at time zone 'America/Sao_Paulo';
   if isonline and slotstart<=now()+interval '20 minutes' then raise exception 'Horário muito próximo ou já passado';end if;
   if exists(select 1 from public.co_aspa_slots where day=d and slot=sv and state in('held','reserved','completed','blocked')) then raise exception 'Um dos horários acabou de ser ocupado. Escolha outro';end if;
  end loop;
  expiry:=case when isonline then now()+interval '15 minutes' else null end;
  a:=case when isonline then cfg.cash_actor else p_actor end;
  insert into public.co_aspa_orders(id,token,service_id,service_title,customer_name,phone,vehicle,amount_cents,visits,source,state,checkout_expires,hold_expires,request_fingerprint,created_by)
  values(idv,tokenv,svc.id,svc.title,nm,ph,veh,amt,n,case when isonline then 'online' else 'manual' end,case when isonline then 'hold' else 'active' end,expiry,expiry+interval '3 minutes',case when isonline then p_data->>'fingerprint' else null end,a) returning * into ord;
  for entry in select * from jsonb_array_elements(days) loop
   insert into public.co_aspa_slots(order_id,day,slot,state) values(ord.id,(entry->>'day')::date,(entry->>'slot')::smallint,case when isonline then 'held' else 'reserved' end);
  end loop;
  return jsonb_build_object('created',true,'order',to_jsonb(ord));
 end if;
 if p_action in ('block','unblock','move','complete') then
  if p_action='block' then
   d:=(p_data->>'day')::date;sv:=(p_data->>'slot')::smallint;
   if d<localday or d>localday+60 or sv not between 0 and 3 then raise exception 'Horário inválido';end if;
   if exists(select 1 from public.co_aspa_slots where day=d and slot=sv and state in('held','reserved','completed','blocked')) then raise exception 'Horário já ocupado';end if;
   insert into public.co_aspa_slots(day,slot,state,reason) values(d,sv,'blocked',left(coalesce(nullif(btrim(p_data->>'reason'),''),'Indisponível'),160));return jsonb_build_object('ok',true);
  end if;
  select * into prev from public.co_aspa_slots where id=(p_data->>'slot_id')::uuid;
  if not found then raise exception 'Horário não encontrado';end if;
  if p_action='unblock' and prev.state='blocked' then update public.co_aspa_slots set state='cancelled' where id=prev.id;return jsonb_build_object('ok',true);end if;
  if prev.state<>'reserved' then raise exception 'Somente reservas confirmadas podem ser alteradas';end if;
  if p_action='complete' then
   if prev.day>localday or ((prev.day+time '07:00'+prev.slot*interval '150 minutes') at time zone 'America/Sao_Paulo')>now() then raise exception 'O atendimento ainda não começou';end if;
   update public.co_aspa_slots set state='completed' where id=prev.id;return jsonb_build_object('ok',true);
  end if;
  if p_action='move' then
   d:=(p_data->>'day')::date;sv:=(p_data->>'slot')::smallint;
   if d<localday or d>localday+60 or sv not between 0 and 3 or ((d+time '07:00'+sv*interval '150 minutes') at time zone 'America/Sao_Paulo')<=now() then raise exception 'Escolha um horário futuro';end if;
   if exists(select 1 from public.co_aspa_slots where day=d and slot=sv and state in('held','reserved','completed','blocked') and id<>prev.id) then raise exception 'Horário já ocupado';end if;
   if exists(select 1 from public.co_aspa_slots where order_id=prev.order_id and day=d and state in('reserved','completed') and id<>prev.id) then raise exception 'Já há um atendimento do pacote nesse dia';end if;
   select least(d,coalesce(min(day),d)),greatest(d,coalesce(max(day),d)) into daymin,daymax from public.co_aspa_slots where order_id=prev.order_id and id<>prev.id and state in('reserved','completed');
   if daymax-daymin>30 then raise exception 'Os atendimentos do pacote devem ocorrer em até 30 dias';end if;
   update public.co_aspa_slots set state='cancelled' where id=prev.id;
   insert into public.co_aspa_slots(order_id,day,slot,state) values(prev.order_id,d,sv,'reserved');
   return jsonb_build_object('ok',true);
  end if;
  raise exception 'Operação inválida';
 end if;
 idv:=(p_data->>'id')::uuid;
 select * into ord from public.co_aspa_orders where id=idv;
 if not found then raise exception 'Reserva não encontrada';end if;
 if p_action='provider_order' then return to_jsonb(ord);end if;
 if p_action='status' then
  if ord.token is distinct from (p_data->>'token')::uuid then raise exception 'Reserva não encontrada';end if;
  return jsonb_build_object('id',ord.id,'state',ord.state,'payment_state',ord.payment_state,'expires',ord.checkout_expires,'checkout_url',case when ord.state='hold' and ord.checkout_expires>now() then ord.checkout_url else null end);
 end if;
 if p_action='save_link' then
  if ord.source<>'online' or ord.state<>'hold' or ord.checkout_url is not null or ord.checkout_expires<=now() then raise exception 'Reserva indisponível';end if;
  update public.co_aspa_orders set checkout_url=p_data->>'url' where id=ord.id;return jsonb_build_object('ok',true);
 end if;
 if p_action='cancel' then
  if ord.state not in('hold','active') then raise exception 'Reserva não pode ser cancelada';end if;
  if ord.state='hold' then raise exception 'Aguarde a expiração da cobrança antes de liberar o horário';end if;
  update public.co_aspa_slots set state='cancelled' where order_id=ord.id and state in('reserved','held');
  update public.co_aspa_orders set state='cancelled' where id=ord.id;
  return jsonb_build_object('ok',true);
 end if;
 if p_action='verified_payment' or p_action='pay' then
  isonline:=p_action='verified_payment';
  if isonline then
   if ord.source<>'online' then raise exception 'Reserva inválida';end if;
   if (p_data->>'amount')::bigint is distinct from ord.amount_cents or coalesce((p_data->>'paid_amount')::bigint,0)<ord.amount_cents then raise exception 'Valor do pagamento divergente';end if;
   if nullif(p_data->>'transaction','') is null or nullif(p_data->>'slug','') is null then raise exception 'Pagamento inválido';end if;
   if ord.payment_state<>'pending' then
    if ord.provider_transaction is distinct from p_data->>'transaction' then raise exception 'Transação divergente';end if;
    return jsonb_build_object('state',ord.state,'paid',ord.payment_state='paid');
   end if;
   method:=case p_data->>'method' when 'pix' then 'pix' when 'credit_card' then 'credito' else null end;
   if method is null then raise exception 'Forma de pagamento não reconhecida';end if;
  else
   if ord.source<>'manual' or ord.state<>'active' then raise exception 'Registre pagamentos online somente pela confirmação InfinitePay';end if;
   if ord.payment_state='paid' then return jsonb_build_object('state',ord.state,'paid',true);end if;
   if ord.payment_state<>'pending' then raise exception 'Pagamento já estornado';end if;
   method:=p_data->>'method';
   if method is null or method not in('pix','credito','debito','dinheiro','transferencia','outro') then raise exception 'Forma de pagamento inválida';end if;
  end if;
  c:=gen_random_uuid();
  insert into public.co_portal_cash(id,area,occurred_on,direction,amount_cents,description,payment_method,created_by)
  values(c,'auto_spa',localday,'entrada',ord.amount_cents,left('Agenda Auto Spa | '||ord.service_title||' | '||ord.customer_name||case when isonline then ' | InfinitePay' else ' | Presencial' end,240),method,case when isonline then cfg.cash_actor else p_actor end);
  if isonline then
   if ord.state='hold' and ord.hold_expires>now() and (select count(*) from public.co_aspa_slots where order_id=ord.id and state='held')=ord.visits then
    update public.co_aspa_slots set state='reserved' where order_id=ord.id and state='held';ord.state:='active';
   else
    update public.co_aspa_slots set state='cancelled' where order_id=ord.id and state='held';ord.state:='review';
   end if;
  end if;
  update public.co_aspa_orders set state=ord.state,payment_state='paid',cash_id=c,paid_at=now(),provider_transaction=case when isonline then p_data->>'transaction' else null end,provider_slug=case when isonline then p_data->>'slug' else null end where id=ord.id;
  return jsonb_build_object('state',ord.state,'paid',true);
 end if;
 if p_action='refund' then
  if ord.payment_state='refunded' then return jsonb_build_object('ok',true);end if;
  if ord.payment_state<>'paid' then raise exception 'Não existe pagamento a estornar';end if;
  select id into rt from public.co_portal_cash where reversal_of=ord.cash_id;
  if rt is null then
   rt:=gen_random_uuid();
   insert into public.co_portal_cash(id,area,occurred_on,direction,amount_cents,description,payment_method,reversal_of,created_by)
   select rt,'auto_spa',greatest(localday,occurred_on),'saida',amount_cents,left('Estorno de agenda | '||ord.service_title||' | '||ord.customer_name,240),payment_method,id,p_actor from public.co_portal_cash where id=ord.cash_id;
  end if;
  update public.co_aspa_slots set state='cancelled' where order_id=ord.id and state in('reserved','held');
  update public.co_aspa_orders set state='cancelled',payment_state='refunded',refund_cash_id=rt where id=ord.id;
  return jsonb_build_object('ok',true);
 end if;
 if p_action='recover' then
  if ord.state<>'review' or ord.payment_state<>'paid' then raise exception 'Somente pagamentos recebidos em revisão podem ser reagendados';end if;
  days:=p_data->'slots';
  if jsonb_typeof(days) is distinct from 'array' or jsonb_array_length(days)<>ord.visits then raise exception 'Escolha todos os horários do serviço';end if;
  if (select count(distinct v->>'day') from jsonb_array_elements(days) v)<>ord.visits then raise exception 'Escolha dias diferentes para cada atendimento';end if;
  select min((v->>'day')::date),max((v->>'day')::date) into daymin,daymax from jsonb_array_elements(days) v;
  if daymax-daymin>30 then raise exception 'Os atendimentos devem ocorrer em até 30 dias';end if;
  for entry in select * from jsonb_array_elements(days) loop
   d:=(entry->>'day')::date;sv:=(entry->>'slot')::smallint;
   if d is null or sv is null or d<localday or d>localday+60 or sv not between 0 and 3 or ((d+time '07:00'+sv*interval '150 minutes') at time zone 'America/Sao_Paulo')<=now() then raise exception 'Escolha um horário futuro';end if;
   if exists(select 1 from public.co_aspa_slots where day=d and slot=sv and state in('held','reserved','completed','blocked')) then raise exception 'Um dos horários já está ocupado';end if;
   insert into public.co_aspa_slots(order_id,day,slot,state) values(ord.id,d,sv,'reserved');
  end loop;
  update public.co_aspa_orders set state='active' where id=ord.id;
  return jsonb_build_object('ok',true);
 end if;
 if p_action='review_order' then
  return to_jsonb(ord)-'token'-'request_fingerprint'-'checkout_url';
 end if;
 raise exception 'Operação inválida';
end;
$$;
revoke all on function public.co_aspa_agenda(text,jsonb,uuid) from public,anon,authenticated;
grant execute on function public.co_aspa_agenda(text,jsonb,uuid) to service_role;

create policy co_aspa_orders_private on public.co_aspa_orders as restrictive for all to anon,authenticated using(false) with check(false);
create policy co_aspa_slots_private on public.co_aspa_slots as restrictive for all to anon,authenticated using(false) with check(false);
create policy co_aspa_settings_private on public.co_aspa_settings as restrictive for all to anon,authenticated using(false) with check(false);
create policy co_aspa_service_rules_private on public.co_aspa_service_rules as restrictive for all to anon,authenticated using(false) with check(false);
