-- Agenda flexível: IDs antigos 0..3 preservados; IDs 42..99 representam minutos/10.
-- 07:00–19:00, duração de 150 min; início a cada 10 min.
create extension if not exists btree_gist with schema extensions;
set local search_path = pg_catalog, public, extensions;
create or replace function public.co_aspa_slot_minute(p_slot integer) returns integer
language sql immutable strict parallel safe set search_path=pg_catalog as $$
 select case when p_slot between 0 and 3 then 420+p_slot*150 when p_slot between 42 and 99 then p_slot*10 else null end
$$;
create or replace function public.co_aspa_slot_range(p_slot integer) returns int4range
language sql immutable strict parallel safe set search_path=pg_catalog,public as $$
 select int4range(public.co_aspa_slot_minute(p_slot),public.co_aspa_slot_minute(p_slot)+150,'[)')
$$;
alter table public.co_aspa_slots drop constraint co_aspa_slots_slot_check;
alter table public.co_aspa_slots add constraint co_aspa_slots_slot_check check (public.co_aspa_slot_minute(slot) is not null);
-- Prevent overlapping reservations even if a client bypasses the application.
alter table public.co_aspa_slots add constraint co_aspa_slots_no_overlap
 exclude using gist (day with =, public.co_aspa_slot_range(slot) with &&)
 where (state in ('held','reserved','completed','blocked'));
create or replace function public.co_aspa_free_starts(p_day date,p_now timestamptz default now()) returns jsonb
language sql stable set search_path=pg_catalog,public as $$
 select coalesce(jsonb_agg(jsonb_build_object('slot',s,'free',
  ((p_day+make_interval(mins=>public.co_aspa_slot_minute(s))) at time zone 'America/Sao_Paulo')>p_now
  and not exists(select 1 from public.co_aspa_slots x left join public.co_aspa_orders o on o.id=x.order_id
    where x.day=p_day and public.co_aspa_slot_range(x.slot) && public.co_aspa_slot_range(s)
    and (x.state in ('reserved','completed','blocked') or (x.state='held' and o.state='hold' and o.hold_expires>p_now)))
 ) order by s),'[]'::jsonb) from generate_series(42,99) s
$$;
revoke all on function public.co_aspa_slot_minute(integer),public.co_aspa_slot_range(integer),public.co_aspa_free_starts(date,timestamptz) from public,anon,authenticated;
grant execute on function public.co_aspa_slot_minute(integer),public.co_aspa_slot_range(integer),public.co_aspa_free_starts(date,timestamptz) to service_role;

CREATE OR REPLACE FUNCTION public.co_aspa_agenda(p_action text, p_data jsonb DEFAULT '{}'::jsonb, p_actor uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
AS $function$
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
 quote public.co_aspa_headlight_quotes%rowtype; bump bigint:=0; normal_price bigint; quoteid uuid;
begin
 select * into strict cfg from public.co_aspa_settings where singleton;
 if p_actor is not null and not exists(select 1 from public.co_portal_admin where user_id=p_actor) then raise exception 'Acesso não autorizado'; end if;
 if p_action in ('admin_day','toggle','rules','rule','manual','block','unblock','move','complete','cancel','pay','refund','review_order','recover') and p_actor is null then raise exception 'Acesso não autorizado'; end if;
 select p.price_cents into normal_price from public.co_portal_prices p where p.id=cfg.headlight_regular_service_id and p.published and p.area='auto_spa';
 if p_action='config' then
  return jsonb_build_object('headlight_offer',case when normal_price>2990 and cfg.headlight_bump_service_id is not null then jsonb_build_object('service_id',cfg.headlight_bump_service_id,'title','Polimento de faróis','normal_cents',normal_price,'price_cents',2990,'duration_seconds',900) else null end,'enabled',cfg.online_enabled,'today',localday,'services',coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'title',p.title,'price_cents',p.price_cents,'visits',coalesce(r.visits,1),'online',coalesce(r.online_allowed,false) and coalesce(p.price_cents,0)>0 and p.published) order by p.sort_order,p.created_at) from public.co_portal_prices p left join public.co_aspa_service_rules r on p.id=r.service_id where p.area='auto_spa' and (p.published or p_actor is not null)),'[]'::jsonb));
 end if;
 if p_action='bump_offer' then
  idv:=(p_data->>'quote_id')::uuid;
  if not cfg.online_enabled or idv is null or normal_price is null or normal_price<=2990 or (p_data->>'service_id')::uuid is distinct from cfg.headlight_bump_service_id or not exists(select 1 from public.co_portal_prices p join public.co_aspa_service_rules r on p.id=r.service_id where p.id=cfg.headlight_bump_service_id and p.published and p.price_cents>0 and r.visits=1 and r.online_allowed) then raise exception 'Oferta indisponível';end if;
  if p_data->>'fingerprint' is null or length(p_data->>'fingerprint')<>64 then raise exception 'Oferta indisponível';end if;
  select * into quote from public.co_aspa_headlight_quotes where id=idv;
  if not found then
   perform pg_advisory_xact_lock(hashtextextended('aspa_bump_'||(p_data->>'fingerprint'),0));
   select * into quote from public.co_aspa_headlight_quotes where id=idv;
   if not found then
    if (select count(*) from public.co_aspa_headlight_quotes where fingerprint=p_data->>'fingerprint' and created_at>now()-interval '15 minutes')>=20 then raise exception 'Oferta temporariamente indisponível';end if;
    delete from public.co_aspa_headlight_quotes where expires_at<now()-interval '1 day';
    insert into public.co_aspa_headlight_quotes(id,service_id,fingerprint) values(idv,cfg.headlight_bump_service_id,p_data->>'fingerprint') on conflict(id) do nothing;
    select * into strict quote from public.co_aspa_headlight_quotes where id=idv;
   end if;
  end if;
  return jsonb_build_object('available',quote.service_id=cfg.headlight_bump_service_id and quote.used_order_id is null and quote.expires_at>now(),'expires_at',quote.expires_at,'server_now',now());
 end if;
 if p_action='slots' then
  d:=(p_data->>'day')::date;
  if d is null or d<localday or d>localday+60 then raise exception 'Escolha uma data válida nos próximos 60 dias'; end if;
  return public.co_aspa_free_starts(d);
 end if;
 -- Serialize mutations and expiry reconciliation. The exclusion constraint is the hard second line of defense.
 perform pg_advisory_xact_lock(hashtextextended('co_aspa_agenda_v1',0));
 update public.co_aspa_slots x set state='cancelled' from public.co_aspa_orders o where x.order_id=o.id and x.state='held' and o.state='hold' and o.hold_expires<=now();
 update public.co_aspa_orders set state='expired' where state='hold' and hold_expires<=now();
 if p_action='admin_day' then
  d:=(p_data->>'day')::date;
  return jsonb_build_object('enabled',cfg.online_enabled,'day',d,'available_starts',public.co_aspa_free_starts(d),'slots',coalesce((select jsonb_agg(jsonb_build_object('id',s.id,'day',s.day,'slot',s.slot,'state',s.state,'reason',s.reason,'order',case when o.id is null then null else to_jsonb(o)-'token'-'request_fingerprint'-'checkout_url' end) order by public.co_aspa_slot_minute(s.slot)) from public.co_aspa_slots s left join public.co_aspa_orders o on o.id=s.order_id where s.day=d and s.state<>'cancelled'),'[]'::jsonb),'review',coalesce((select jsonb_agg(to_jsonb(z)-'token'-'request_fingerprint'-'checkout_url') from (select * from public.co_aspa_orders where state='review' or (state='cancelled' and payment_state='paid') order by created_at desc limit 100) z),'[]'::jsonb),'payments',coalesce((select jsonb_agg(to_jsonb(z)-'token'-'request_fingerprint'-'checkout_url') from (select * from public.co_aspa_orders where source='online' and payment_state='pending' and created_at>now()-interval '30 days' order by created_at desc limit 100) z),'[]'::jsonb));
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
  if isonline and coalesce((p_data->>'headlight_addon')::boolean,false) then
   if svc.id is distinct from cfg.headlight_bump_service_id or n<>1 or normal_price is null or normal_price<=2990 then raise exception 'O polimento promocional é exclusivo da limpeza automotiva avulsa';end if;
   quoteid:=(p_data->>'quote_id')::uuid;
   select * into quote from public.co_aspa_headlight_quotes where id=quoteid for update;
   if not found or quote.service_id<>svc.id or quote.used_order_id is not null or quote.expires_at<=now() then raise exception 'O prazo da oferta de faróis expirou. Continue sem o adicional';end if;
   bump:=2990;amt:=amt+bump;
  end if;
  if amt>999999999999 then raise exception 'Valor inválido';end if;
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
  if daymax-daymin>30 then raise exception 'Os atendimentos devem ocorrer em até 30 dias';end if;
  if n=4 and ((select count(distinct date_trunc('week',(v->>'day')::date)) from jsonb_array_elements(days) v)<>4 or date_trunc('week',daymax)::date-date_trunc('week',daymin)::date<>21) then raise exception 'Escolha uma data em cada uma de quatro semanas consecutivas (segunda a domingo)';end if;
  if n=2 and daymax-daymin<>15 then raise exception 'Escolha duas datas com 15 dias de intervalo';end if;
  for entry in select * from jsonb_array_elements(days) loop
   d:=(entry->>'day')::date;sv:=(entry->>'slot')::smallint;
   if d is null or sv is null or d<localday or d>localday+60 or public.co_aspa_slot_minute(sv) is null then raise exception 'Horário inválido';end if;
   slotstart:=(d+make_interval(mins=>public.co_aspa_slot_minute(sv))) at time zone 'America/Sao_Paulo';
   if isonline and slotstart<=now() then raise exception 'Horário muito próximo ou já passado';end if;
   if exists(select 1 from public.co_aspa_slots where day=d and public.co_aspa_slot_range(slot) && public.co_aspa_slot_range(sv) and state in('held','reserved','completed','blocked')) then raise exception 'Um dos horários acabou de ser ocupado. Escolha outro';end if;
  end loop;
  expiry:=case when isonline then now()+interval '15 minutes' else null end;
  a:=case when isonline then cfg.cash_actor else p_actor end;
  insert into public.co_aspa_orders(id,token,service_id,service_title,customer_name,phone,vehicle,amount_cents,headlight_addon_cents,visits,source,state,checkout_expires,hold_expires,request_fingerprint,created_by)
  values(idv,tokenv,svc.id,svc.title,nm,ph,veh,amt,bump,n,case when isonline then 'online' else 'manual' end,case when isonline then 'hold' else 'active' end,expiry,expiry+interval '3 minutes',case when isonline then p_data->>'fingerprint' else null end,a) returning * into ord;
  for entry in select * from jsonb_array_elements(days) loop
   insert into public.co_aspa_slots(order_id,day,slot,state) values(ord.id,(entry->>'day')::date,(entry->>'slot')::smallint,case when isonline then 'held' else 'reserved' end);
  end loop;
  if bump>0 then update public.co_aspa_headlight_quotes set used_order_id=ord.id where id=quoteid;end if;
  return jsonb_build_object('created',true,'order',to_jsonb(ord));
 end if;
 if p_action in ('block','unblock','move','complete') then
  if p_action='block' then
   d:=(p_data->>'day')::date;sv:=(p_data->>'slot')::smallint;
   if d is null or d<localday or d>localday+60 or public.co_aspa_slot_minute(sv) is null then raise exception 'Horário inválido';end if;
   if exists(select 1 from public.co_aspa_slots where day=d and public.co_aspa_slot_range(slot) && public.co_aspa_slot_range(sv) and state in('held','reserved','completed','blocked')) then raise exception 'Horário já ocupado';end if;
   insert into public.co_aspa_slots(day,slot,state,reason) values(d,sv,'blocked',left(coalesce(nullif(btrim(p_data->>'reason'),''),'Indisponível'),160));return jsonb_build_object('ok',true);
  end if;
  select * into prev from public.co_aspa_slots where id=(p_data->>'slot_id')::uuid;
  if not found then raise exception 'Horário não encontrado';end if;
  if p_action='unblock' and prev.state='blocked' then update public.co_aspa_slots set state='cancelled' where id=prev.id;return jsonb_build_object('ok',true);end if;
  if prev.state<>'reserved' then raise exception 'Somente reservas confirmadas podem ser alteradas';end if;
  if p_action='complete' then
   if prev.day>localday or ((prev.day+make_interval(mins=>public.co_aspa_slot_minute(prev.slot))) at time zone 'America/Sao_Paulo')>now() then raise exception 'O atendimento ainda não começou';end if;
   update public.co_aspa_slots set state='completed' where id=prev.id;return jsonb_build_object('ok',true);
  end if;
  if p_action='move' then
   if prev.day<=localday then raise exception 'Remarcação precisa ser solicitada pelo menos um dia antes';end if;
   select visits into n from public.co_aspa_orders where id=prev.order_id;
   d:=(p_data->>'day')::date;sv:=(p_data->>'slot')::smallint;
   if d is null or d<localday or d>localday+60 or public.co_aspa_slot_minute(sv) is null or ((d+make_interval(mins=>public.co_aspa_slot_minute(sv))) at time zone 'America/Sao_Paulo')<=now() then raise exception 'Escolha um horário futuro';end if;
   if exists(select 1 from public.co_aspa_slots where day=d and public.co_aspa_slot_range(slot) && public.co_aspa_slot_range(sv) and state in('held','reserved','completed','blocked') and id<>prev.id) then raise exception 'Horário já ocupado';end if;
   if exists(select 1 from public.co_aspa_slots where order_id=prev.order_id and day=d and state in('reserved','completed') and id<>prev.id) then raise exception 'Já há um atendimento do pacote nesse dia';end if;
   select least(d,coalesce(min(day),d)),greatest(d,coalesce(max(day),d)) into daymin,daymax from public.co_aspa_slots where order_id=prev.order_id and id<>prev.id and state in('reserved','completed');
   if daymax-daymin>30 then raise exception 'Os atendimentos do pacote devem ocorrer em até 30 dias';end if;
   if n=4 and date_trunc('week',d)<>date_trunc('week',prev.day) then raise exception 'O crédito semanal não acumula: remarque dentro da mesma semana';end if;
   if n=2 and daymax-daymin<>15 then raise exception 'O pacote quinzenal mantém 15 dias de intervalo';end if;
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
  values(c,'auto_spa',localday,'entrada',ord.amount_cents,left('Agenda Auto Spa | '||ord.service_title||case when ord.headlight_addon_cents>0 then ' + Polimento de faróis' else '' end||' | '||ord.customer_name||case when isonline then ' | InfinitePay' else ' | Presencial' end,240),method,case when isonline then cfg.cash_actor else p_actor end);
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
   select rt,'auto_spa',greatest(localday,occurred_on),'saida',amount_cents,left('Estorno de agenda | '||ord.service_title||case when ord.headlight_addon_cents>0 then ' + Polimento de faróis' else '' end||' | '||ord.customer_name,240),payment_method,id,p_actor from public.co_portal_cash where id=ord.cash_id;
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
  if ord.visits=4 and ((select count(distinct date_trunc('week',(v->>'day')::date)) from jsonb_array_elements(days) v)<>4 or date_trunc('week',daymax)::date-date_trunc('week',daymin)::date<>21) then raise exception 'Escolha quatro semanas consecutivas';end if;
  if ord.visits=2 and daymax-daymin<>15 then raise exception 'Escolha duas datas com 15 dias de intervalo';end if;
  for entry in select * from jsonb_array_elements(days) loop
   d:=(entry->>'day')::date;sv:=(entry->>'slot')::smallint;
   if d is null or sv is null or d<localday or d>localday+60 or public.co_aspa_slot_minute(sv) is null or ((d+make_interval(mins=>public.co_aspa_slot_minute(sv))) at time zone 'America/Sao_Paulo')<=now() then raise exception 'Escolha um horário futuro';end if;
   if exists(select 1 from public.co_aspa_slots where day=d and public.co_aspa_slot_range(slot) && public.co_aspa_slot_range(sv) and state in('held','reserved','completed','blocked')) then raise exception 'Um dos horários já está ocupado';end if;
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
$function$;

CREATE OR REPLACE FUNCTION public.co_aspa_club(p_action text, p_data jsonb DEFAULT '{}'::jsonb, p_actor uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
 m public.co_aspa_club_members%rowtype; o public.co_aspa_orders%rowtype; r public.co_aspa_club_redemptions%rowtype;
 result jsonb; detail jsonb; refs jsonb; referrer uuid; attached uuid; codev uuid; idv uuid; slotv uuid; d date; sv smallint;
 conf int; used int; profile public.co_aspa_club_profiles%rowtype; modev text; pixv uuid; cycle_rows jsonb; payout_rows jsonb; entitled boolean; is_admin boolean; nm text; ph text; veh text; uname text;
 localday date:=(now() at time zone 'America/Sao_Paulo')::date;
begin
 if p_actor is null then raise exception 'Entre na sua conta';end if;
 is_admin:=p_action in('admin_summary','admin_link','admin_complete_bonus','admin_cancel_bonus','admin_prepare_pix','admin_record_pix','admin_cancel_pix');
 if is_admin and not exists(select 1 from public.co_portal_admin where user_id=p_actor) then raise exception 'Acesso não autorizado';end if;
 if not is_admin and p_action not in('dashboard','reserve','book_bonus','cancel_bonus','profile') then raise exception 'Operação inválida';end if;
 if not is_admin then
   insert into public.co_aspa_club_members(user_id) values(p_actor) on conflict(user_id) do nothing;
   select * into m from public.co_aspa_club_members where user_id=p_actor;
 end if;
 if p_action in ('admin_prepare_pix','admin_record_pix','admin_cancel_pix') then return public.co_aspa_partner_admin(p_action,p_data,p_actor);end if;
 if p_action='profile' then
   perform pg_advisory_xact_lock(hashtextextended('co_aspa_agenda_v1',0));
   nm:=btrim(p_data->>'display_name');modev:=p_data->>'mode';
   if nm is null or char_length(nm) not between 2 and 80 or modev is null or modev not in('customer','partner') or coalesce((p_data->>'consent')::boolean,false) is not true then raise exception 'Preencha seu nome e confirme as regras do Club';end if;
   select * into profile from public.co_aspa_club_profiles where member_id=p_actor;
   if found and profile.mode<>modev then raise exception 'Modalidade definida. Fale com a equipe para analisar uma alteração';end if;
   uname:=nullif(lower(btrim(p_data->>'username')),'');
   if profile.username is not null and uname is not null and uname<>profile.username then raise exception 'Seu nome de usuário já está definido para manter seus links ativos';end if;
   uname:=coalesce(profile.username,uname);
   if uname is not null then
     if uname !~ '^[a-z][a-z0-9._-]{1,28}[a-z0-9]$' or uname in ('admin','administrador','administrator','suporte','support','auto-spa','auto_spa','autospa','autospaoliveira','auto-spa-oliveira','oyag','club','login','cadastro','gestao','oficial','equipe','atendimento','sistema','root') then raise exception 'Escolha um nome de usuário de 3 a 30 caracteres: letras, números, ponto, hífen ou sublinhado. Alguns nomes são reservados';end if;
     if exists(select 1 from public.co_aspa_club_profiles p where p.username=uname and p.member_id<>p_actor) then raise exception 'Este nome de usuário já está em uso. Escolha outro';end if;
   end if;
   if modev='partner' then
     if exists(select 1 from public.co_aspa_club_redemptions where member_id=p_actor) or (profile.member_id is null and exists(select 1 from public.co_aspa_club_attributions where referrer_id=p_actor)) then raise exception 'Conta com histórico de bônus. Fale com a equipe antes de mudar';end if;
     pixv:=nullif(btrim(p_data->>'pix_key'),'')::uuid;
   end if;
   insert into public.co_aspa_club_profiles(member_id,display_name,mode,pix_key,username) values(p_actor,nm,modev,pixv,uname) on conflict(member_id) do update set display_name=excluded.display_name,pix_key=excluded.pix_key,username=coalesce(co_aspa_club_profiles.username,excluded.username);
   return jsonb_build_object('ok',true);
 end if;
 if p_action='dashboard' then
   select * into profile from public.co_aspa_club_profiles where member_id=p_actor;
   modev:=coalesce(profile.mode,'customer');
   select public.co_aspa_club_can_refer(p_actor) into entitled;
   select count(*) filter(where z.status='confirmed'),coalesce(jsonb_agg(jsonb_build_object('status',z.status,'date',z.attributed_at,'name',case when public.co_aspa_club_name(z.referred_id)='Membro Club' then 'Indicação' else split_part(public.co_aspa_club_name(z.referred_id),' ',1) end,'initial_eligible',exists(select 1 from public.co_aspa_partner_initial(p_actor) q where q.member_id=z.referred_id),'paid_this_month',exists(select 1 from public.co_aspa_partner_qualifying(p_actor) q where q.member_id=z.referred_id and q.cycle=date_trunc('month',now() at time zone 'America/Sao_Paulo')::date)) order by z.attributed_at desc),'[]'::jsonb) into conf,refs from public.co_aspa_club_referral_states(p_actor) z;
   select count(*) into used from public.co_aspa_club_redemptions rr where rr.member_id=p_actor and rr.state<>'cancelled';
   select coalesce(jsonb_agg(to_jsonb(z) order by z.created_at desc),'[]'::jsonb) into detail from (
     select b.id,b.service_title,b.vehicle,b.plate,b.amount_cents,b.visits,b.state,b.payment_state,b.created_at,
       coalesce((select jsonb_agg(jsonb_build_object('day',s.day,'slot',s.slot,'state',case when s.state='reserved' and s.day<localday then 'expired' else s.state end) order by s.day,s.slot) from public.co_aspa_slots s where s.order_id=b.id and s.state<>'cancelled'),'[]'::jsonb) as appointments
     from public.co_aspa_club_orders x join public.co_aspa_orders b on b.id=x.order_id where x.member_id=p_actor order by b.created_at desc limit 100
   ) z;
   if modev='partner' then
     select coalesce(jsonb_agg(to_jsonb(c) order by c.cycle desc),'[]'::jsonb) into cycle_rows from public.co_aspa_partner_cycles(p_actor) c;
     select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'cycle',p.cycle,'reward_kind',p.reward_kind,'state',p.state,'amount_cents',p.amount_cents,'settled_at',p.settled_at,'bank_reference',case when p.state='paid' then p.bank_reference end) order by p.created_at desc),'[]'::jsonb) into payout_rows from public.co_aspa_partner_payouts p where p.member_id=p_actor and p.state<>'cancelled';
   end if;
   return jsonb_build_object('mode',modev,'initial',case when modev='partner' then public.co_aspa_partner_initial_summary(p_actor) else null end,'profile',case when profile.member_id is null then null else jsonb_build_object('display_name',profile.display_name,'username',profile.username,'mode',profile.mode,'pix_key',profile.pix_key) end,'cycles',coalesce(cycle_rows,'[]'::jsonb),'payouts',coalesce(payout_rows,'[]'::jsonb),'referred_by',(select public.co_aspa_club_name(a.referrer_id) from public.co_aspa_club_attributions a where a.referred_id=p_actor),'member_code' ,m.code,'can_refer',entitled,'confirmed',conf,'earned',case when modev='partner' then 0 else conf/4 end,'used',used,'bonus_available',case when modev='partner' then 0 else greatest(0,conf/4-used) end,'referrals',refs,'orders',detail,
    'available_visits',(select count(*) from public.co_aspa_club_orders x join public.co_aspa_orders b on b.id=x.order_id join public.co_aspa_slots s on s.order_id=b.id where x.member_id=p_actor and b.payment_state='paid' and s.state='reserved' and s.day>=localday),
    'expired_visits',(select count(*) from public.co_aspa_club_orders x join public.co_aspa_orders b on b.id=x.order_id join public.co_aspa_slots s on s.order_id=b.id where x.member_id=p_actor and b.payment_state='paid' and s.state='reserved' and s.day<localday),'completed_visits',(select count(*) from public.co_aspa_club_orders x join public.co_aspa_orders b on b.id=x.order_id join public.co_aspa_slots s on s.order_id=b.id where x.member_id=p_actor and b.payment_state='paid' and s.state='completed'),
    'bonuses',coalesce((select jsonb_agg(jsonb_build_object('id',rr.id,'day',s.day,'slot',s.slot,'vehicle',rr.vehicle,'state',rr.state) order by s.day desc) from public.co_aspa_club_redemptions rr join public.co_aspa_slots s on s.id=rr.slot_id where rr.member_id=p_actor),'[]'::jsonb));
 end if;
 if p_action='admin_summary' then
   d:=(p_data->>'day')::date;
   return jsonb_build_object('members',(select count(*) from public.co_aspa_club_members),'confirmed',(select count(*) from public.co_aspa_club_referral_states(null) z where z.status='confirmed'),
     'pending',(select count(*) from public.co_aspa_club_referral_states(null) z where z.status='pending'),
     'member_rows',coalesce((select jsonb_agg(to_jsonb(z)) from (select cm.code,public.co_aspa_club_name(cm.user_id) as name,coalesce((select p.mode from public.co_aspa_club_profiles p where p.member_id=cm.user_id),'customer') as mode,(select public.co_aspa_club_name(a.referrer_id) from public.co_aspa_club_attributions a where a.referred_id=cm.user_id) as referred_by,(select count(*) from public.co_aspa_club_referral_states(cm.user_id) z where z.status='confirmed') as confirmed,(select count(*) from public.co_aspa_club_redemptions rr where rr.member_id=cm.user_id and rr.state<>'cancelled') as used from public.co_aspa_club_members cm order by cm.created_at desc limit 100) z),'[]'::jsonb),
     'partners',coalesce((select jsonb_agg(jsonb_build_object('name',p.display_name,'code',cm2.code,'pix_configured',p.pix_key is not null,'initial',public.co_aspa_partner_initial_summary(p.member_id),'cycles',(select coalesce(jsonb_agg(to_jsonb(c) order by c.cycle desc),'[]'::jsonb) from public.co_aspa_partner_cycles(p.member_id) c),'prepared',(select jsonb_build_object('id',y.id,'cycle',y.cycle,'reward_kind',y.reward_kind,'key',y.pix_key,'amount_cents',y.amount_cents) from public.co_aspa_partner_payouts y where y.member_id=p.member_id and y.state='prepared'),'history',(select coalesce(jsonb_agg(jsonb_build_object('cycle',y.cycle,'reward_kind',y.reward_kind,'state',y.state,'amount_cents',y.amount_cents,'settled_at',y.settled_at,'bank_reference',y.bank_reference) order by y.created_at desc),'[]'::jsonb) from public.co_aspa_partner_payouts y where y.member_id=p.member_id and y.state='paid'))) from public.co_aspa_club_profiles p join public.co_aspa_club_members cm2 on cm2.user_id=p.member_id where p.mode='partner'),'[]'::jsonb),
     'order_referrals',coalesce((select jsonb_object_agg(x.order_id,public.co_aspa_club_name(a.referrer_id)) from public.co_aspa_club_orders x join public.co_aspa_club_attributions a on a.referred_id=x.member_id join public.co_aspa_orders ord2 on ord2.id=x.order_id where (exists(select 1 from public.co_aspa_slots s where s.order_id=x.order_id and s.day=d) or ord2.state='review' or ord2.payment_state='pending' or (ord2.state='cancelled' and ord2.payment_state='paid'))),'{}'::jsonb),
     'bonuses',coalesce((select jsonb_agg(jsonb_build_object('id',rr.id,'slot_id',rr.slot_id,'customer_name',rr.customer_name,'vehicle',rr.vehicle,'phone',rr.phone,'state',rr.state)) from public.co_aspa_club_redemptions rr join public.co_aspa_slots s on s.id=rr.slot_id where s.day=d and rr.state<>'cancelled'),'[]'::jsonb));
 end if;
 -- The agenda and payment RPC use this same transaction lock; bonus claims and first purchase race safely.
 perform pg_advisory_xact_lock(hashtextextended('co_aspa_agenda_v1',0));
 if p_action='reserve' then
   result:=public.co_aspa_booking_plate('reserve',p_data,null);
   idv:=(result->'order'->>'id')::uuid;
   select * into o from public.co_aspa_orders where id=idv;
   select member_id into attached from public.co_aspa_club_orders where order_id=idv;
   if found and attached<>p_actor then raise exception 'Reserva pertence a outra conta';end if;
   if o.state<>'hold' or o.payment_state<>'pending' then raise exception 'Reserva não está mais pendente';end if;
   if ((o.visits=4 and lower(btrim(o.service_title))='pacote mensal') or (o.visits=2 and lower(btrim(o.service_title))='pacote quinzenal')) and nullif(p_data->>'referral_code','') is not null then
      codev:=public.co_aspa_resolve_ref(p_data->>'referral_code');
      select user_id into referrer from public.co_aspa_club_members where code=codev;
      if not found or referrer=p_actor then raise exception 'Indicação inválida ou própria. Retire o link para continuar';end if;
      if exists(select 1 from public.co_aspa_club_orders x join public.co_aspa_orders b on b.id=x.order_id where x.member_id=referrer and b.paid_at is not null and (b.phone=o.phone or b.plate=o.plate)) then raise exception 'Indicação própria ou dados coincidentes. Retire o link ou fale com a equipe';end if;
      if not public.co_aspa_club_can_refer(referrer) and not exists(select 1 from public.co_aspa_club_attributions a where a.referred_id=p_actor and a.referrer_id=referrer) then raise exception 'Indicador não está elegível. Retire o link para continuar';end if;
      if not exists(select 1 from public.co_aspa_club_attributions a where a.referred_id=p_actor and a.referrer_id=referrer) and (exists(select 1 from public.co_aspa_orders b where (b.phone=o.phone or (o.plate is not null and b.plate=o.plate)) and ((b.visits=4 and lower(btrim(b.service_title))='pacote mensal') or (b.visits=2 and lower(btrim(b.service_title))='pacote quinzenal')) and b.paid_at is not null) or exists(select 1 from public.co_aspa_club_orders x join public.co_aspa_orders b on b.id=x.order_id where x.member_id=p_actor and ((b.visits=4 and lower(btrim(b.service_title))='pacote mensal') or (b.visits=2 and lower(btrim(b.service_title))='pacote quinzenal')) and b.paid_at is not null)) then raise exception 'Indicações valem para novos clientes e placas ainda não cadastradas em pacote pago. Retire o link para continuar';end if;
      if exists(select 1 from public.co_aspa_club_attributions a where a.referred_id=p_actor and a.referrer_id<>referrer) then raise exception 'A indicação desta conta já está vinculada. Retire o link para continuar';end if;
      insert into public.co_aspa_club_attributions(referred_id,referrer_id) values(p_actor,referrer) on conflict(referred_id) do nothing;
   end if;
   insert into public.co_aspa_club_orders(order_id,member_id) values(idv,p_actor) on conflict(order_id) do nothing;
   return result;
 end if;
 if p_action='admin_link' then
   idv:=(p_data->>'id')::uuid;codev:=(p_data->>'member_code')::uuid;
   select user_id into attached from public.co_aspa_club_members where code=codev;
   if not found then raise exception 'Código de cliente não encontrado';end if;
   if not exists(select 1 from public.co_aspa_orders where id=idv) then raise exception 'Reserva não encontrada';end if;
   insert into public.co_aspa_club_orders(order_id,member_id) values(idv,attached) on conflict(order_id) do nothing;
   if not exists(select 1 from public.co_aspa_club_orders where order_id=idv and member_id=attached) then raise exception 'Reserva já vinculada a outra conta';end if;
   return jsonb_build_object('ok',true);
 end if;
 if p_action='book_bonus' then
   if exists(select 1 from public.co_aspa_club_profiles where member_id=p_actor and mode='partner') then raise exception 'Parceiros recebem comissão em Pix, não bônus de limpeza';end if;
   idv:=(p_data->>'id')::uuid;
   select * into r from public.co_aspa_club_redemptions where id=idv;
   if found then if r.member_id<>p_actor then raise exception 'Reserva inválida';end if;return jsonb_build_object('ok',true,'id',r.id,'state',r.state);end if;
   select count(*) into conf from public.co_aspa_club_referral_states(p_actor) z where z.status='confirmed';
   select count(*) into used from public.co_aspa_club_redemptions rr where rr.member_id=p_actor and rr.state<>'cancelled';
   if conf/4<=used then raise exception 'Não há limpeza bônus disponível';end if;
   d:=(p_data->>'day')::date;sv:=(p_data->>'slot')::smallint;
   if d is null or sv is null or d<localday or d>localday+60 or public.co_aspa_slot_minute(sv) is null or ((d+make_interval(mins=>public.co_aspa_slot_minute(sv))) at time zone 'America/Sao_Paulo')<=now() then raise exception 'Escolha um horário futuro';end if;
   nm:=btrim(p_data->>'customer_name');ph:=p_data->>'phone';veh:=btrim(p_data->>'vehicle');
   if nm is null or char_length(nm) not between 2 and 100 or ph is null or ph !~ '^55[1-9][0-9][2-9][0-9]{7,8}$' or veh is null or char_length(veh) not between 2 and 100 then raise exception 'Preencha nome, WhatsApp e veículo corretamente';end if;
   update public.co_aspa_slots s set state='cancelled' from public.co_aspa_orders b where s.order_id=b.id and s.state='held' and b.state='hold' and b.hold_expires<=now();
   update public.co_aspa_orders set state='expired' where state='hold' and hold_expires<=now();
   if exists(select 1 from public.co_aspa_slots where day=d and public.co_aspa_slot_range(slot) && public.co_aspa_slot_range(sv) and state in('held','reserved','completed','blocked')) then raise exception 'Horário ocupado. Escolha outro';end if;
   insert into public.co_aspa_slots(day,slot,state,reason) values(d,sv,'blocked','Auto Spa Club — limpeza bônus') returning id into slotv;
   insert into public.co_aspa_club_redemptions(id,member_id,slot_id,customer_name,phone,vehicle) values(idv,p_actor,slotv,nm,ph,veh);
   return jsonb_build_object('ok',true,'id',idv,'state','reserved');
 end if;
 if p_action in('cancel_bonus','admin_cancel_bonus','admin_complete_bonus') then
   select * into r from public.co_aspa_club_redemptions where id=(p_data->>'id')::uuid;
   if not found or (not is_admin and r.member_id<>p_actor) then raise exception 'Reserva não encontrada';end if;
   if r.state<>'reserved' then raise exception 'Bônus já concluído ou cancelado';end if;
   select s.day,s.slot into d,sv from public.co_aspa_slots s where s.id=r.slot_id;
   if p_action='admin_complete_bonus' then
     if ((d+make_interval(mins=>public.co_aspa_slot_minute(sv))) at time zone 'America/Sao_Paulo')>now() then raise exception 'O atendimento ainda não começou';end if;
     update public.co_aspa_club_redemptions set state='completed' where id=r.id;
   else
     if not is_admin and ((d+make_interval(mins=>public.co_aspa_slot_minute(sv))) at time zone 'America/Sao_Paulo')<=now() then raise exception 'Fale com atendimento para alterar esta reserva';end if;
     update public.co_aspa_club_redemptions set state='cancelled' where id=r.id;
     update public.co_aspa_slots set state='cancelled' where id=r.slot_id;
   end if;
   return jsonb_build_object('ok',true);
 end if;
 raise exception 'Operação inválida';
end;$function$;

CREATE OR REPLACE FUNCTION public.co_aspa_loyalty(p_action text, p_data jsonb, p_actor uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v public.co_aspa_loyalty_vouchers%rowtype; linked uuid; d date; sv smallint; m uuid; progress jsonb; valid boolean; localday date:=(now() at time zone 'America/Sao_Paulo')::date;
begin
 if p_actor is null then raise exception 'Entre na sua conta';end if;
 if p_action='dashboard' then
   progress:=public.co_aspa_loyalty_sync(p_actor);
   return progress||jsonb_build_object('vouchers',coalesce((select jsonb_agg(jsonb_build_object('id',q.id,'period_start',q.period_start,'period_end',q.period_end,'state',q.state,'valid',(select count(*)=12 from public.co_aspa_loyalty_months(q.member_id) z where z.month between q.period_start and q.period_end),'day',s.day,'slot',s.slot) order by q.period_end desc) from public.co_aspa_loyalty_vouchers q left join public.co_aspa_slots s on s.id=q.slot_id where q.member_id=p_actor),'[]'::jsonb));
 end if;
 if not exists(select 1 from public.co_portal_admin where user_id=p_actor) then raise exception 'Acesso não autorizado';end if;
 perform pg_advisory_xact_lock(hashtextextended('co_aspa_agenda_v1',0));
 if p_action='admin_summary' then
   for m in select distinct x.member_id from public.co_aspa_club_orders x join public.co_aspa_orders o on o.id=x.order_id where o.payment_state='paid' and o.visits=4 and lower(btrim(o.service_title))='pacote mensal' loop perform public.co_aspa_loyalty_sync(m);end loop;
   return jsonb_build_object('vouchers',coalesce((select jsonb_agg(jsonb_build_object('id',q.id,'name',public.co_aspa_club_name(q.member_id),'period_start',q.period_start,'period_end',q.period_end,'state',q.state,'valid',(select count(*)=12 from public.co_aspa_loyalty_months(q.member_id) z where z.month between q.period_start and q.period_end),'day',s.day,'slot',s.slot,'slot_id',q.slot_id) order by q.period_end desc) from public.co_aspa_loyalty_vouchers q left join public.co_aspa_slots s on s.id=q.slot_id),'[]'::jsonb));
 end if;
 select * into v from public.co_aspa_loyalty_vouchers where id=(p_data->>'id')::uuid;
 if not found then raise exception 'Voucher não encontrado';end if;
 select count(*)=12 into valid from public.co_aspa_loyalty_months(v.member_id) z where z.month between v.period_start and v.period_end;
 if p_action='admin_schedule' then
   if v.state<>'available' or not valid then raise exception 'Voucher indisponível ou em revisão';end if;
   d:=(p_data->>'day')::date;sv:=(p_data->>'slot')::smallint;
   if d is null or sv is null or d<localday or d>localday+60 or public.co_aspa_slot_minute(sv) is null or ((d+make_interval(mins=>public.co_aspa_slot_minute(sv))) at time zone 'America/Sao_Paulo')<=now() then raise exception 'Escolha um horário futuro';end if;
   update public.co_aspa_slots s set state='cancelled' from public.co_aspa_orders b where s.order_id=b.id and s.state='held' and b.state='hold' and b.hold_expires<=now();
   update public.co_aspa_orders set state='expired' where state='hold' and hold_expires<=now();
   if exists(select 1 from public.co_aspa_slots where day=d and public.co_aspa_slot_range(slot) && public.co_aspa_slot_range(sv) and state in('held','reserved','completed','blocked')) then raise exception 'Horário ocupado. Escolha outro';end if;
   insert into public.co_aspa_slots(day,slot,state,reason) values(d,sv,'blocked','Auto Spa Club — Polimento e cristalização fidelidade') returning id into linked;
   update public.co_aspa_loyalty_vouchers set state='scheduled',slot_id=linked,scheduled_by=p_actor where id=v.id;
 elsif p_action='admin_cancel' then
   if v.state<>'scheduled' then raise exception 'Voucher sem agendamento ativo';end if;
   update public.co_aspa_loyalty_vouchers set state='available',slot_id=null,scheduled_by=null where id=v.id;
   update public.co_aspa_slots set state='cancelled' where id=v.slot_id;
 elsif p_action='admin_complete' then
   if v.state<>'scheduled' or not valid then raise exception 'Voucher indisponível ou em revisão';end if;
   select day,slot into d,sv from public.co_aspa_slots where id=v.slot_id and state='blocked';
   if d is null or ((d+make_interval(mins=>public.co_aspa_slot_minute(sv))) at time zone 'America/Sao_Paulo')>now() then raise exception 'O atendimento ainda não começou ou o horário está indisponível';end if;
   update public.co_aspa_loyalty_vouchers set state='used',used_at=now() where id=v.id;
 else raise exception 'Operação inválida';end if;
 return jsonb_build_object('ok',true);
end;
$function$;
