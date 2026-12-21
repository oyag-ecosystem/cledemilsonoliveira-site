-- Auto Spa Club, additive; the payment, cash and paid-order RPCs remain unchanged.
create table public.co_aspa_club_members (
 user_id uuid primary key references auth.users(id) on delete restrict,
 code uuid not null unique default gen_random_uuid(),
 created_at timestamptz not null default now()
);
create table public.co_aspa_club_orders (
 order_id uuid primary key references public.co_aspa_orders(id) on delete restrict,
 member_id uuid not null references public.co_aspa_club_members(user_id) on delete restrict,
 created_at timestamptz not null default now()
);
create index co_aspa_club_orders_member_idx on public.co_aspa_club_orders(member_id);
create table public.co_aspa_club_attributions (
 referred_id uuid primary key references public.co_aspa_club_members(user_id) on delete restrict,
 referrer_id uuid not null references public.co_aspa_club_members(user_id) on delete restrict,
 attributed_at timestamptz not null default now(),check(referred_id<>referrer_id)
);
create index co_aspa_club_attributions_referrer_idx on public.co_aspa_club_attributions(referrer_id);
create table public.co_aspa_club_redemptions (
 id uuid primary key, member_id uuid not null references public.co_aspa_club_members(user_id) on delete restrict,
 slot_id uuid not null unique references public.co_aspa_slots(id) on delete restrict,
 customer_name text not null check(char_length(customer_name) between 2 and 100),
 phone text not null check(phone ~ '^55[1-9][0-9][2-9][0-9]{7,8}$'),
 vehicle text not null check(char_length(vehicle) between 2 and 100),
 state text not null default 'reserved' check(state in ('reserved','completed','cancelled')),
 created_at timestamptz not null default now()
);
create index co_aspa_club_redemptions_member_idx on public.co_aspa_club_redemptions(member_id,state);
-- No browser access; the existing Edge validates the account with Auth on every protected action.
do $$declare t text;begin
 foreach t in array array['co_aspa_club_members','co_aspa_club_orders','co_aspa_club_attributions','co_aspa_club_redemptions'] loop
  execute format('alter table public.%I enable row level security',t);
  execute format('revoke all on public.%I from public,anon,authenticated',t);
  execute format('grant select,insert,update on public.%I to service_role',t);
  execute format('create policy club_private on public.%I as restrictive for all to anon,authenticated using(false) with check(false)',t);
 end loop;
end$$;

-- One distinct new customer: first paid monthly package, never renewal, even after refund.
-- A phone already used on an earlier paid package (including guest orders) is not a new customer.
create function public.co_aspa_club_referral_states(p_referrer uuid)
returns table(referred_id uuid,referrer_id uuid,attributed_at timestamptz,status text)
language sql stable security invoker set search_path=pg_catalog,public as $$
 select a.referred_id,a.referrer_id,a.attributed_at,
 case when first_paid.id is not null then
  case when first_paid.payment_state='refunded' then 'refunded'
       when first_paid.created_at<a.attributed_at or exists(
         select 1 from public.co_aspa_orders prior where prior.phone=first_paid.phone and prior.visits=4 and lower(btrim(prior.service_title))='pacote mensal' and prior.paid_at is not null
         and (prior.paid_at,prior.id)<(first_paid.paid_at,first_paid.id)
       ) then 'ineligible' else 'confirmed' end
  when exists(select 1 from public.co_aspa_club_orders m join public.co_aspa_orders b on b.id=m.order_id where m.member_id=a.referred_id and b.visits=4 and lower(btrim(b.service_title))='pacote mensal' and b.payment_state='pending' and (b.state='active' or (b.state='hold' and b.hold_expires>now()))) then 'pending'
  else 'waiting' end
 from public.co_aspa_club_attributions a
 left join lateral (
   select o.id,o.created_at,o.paid_at,o.phone,o.payment_state from public.co_aspa_club_orders m join public.co_aspa_orders o on o.id=m.order_id
   where m.member_id=a.referred_id and o.visits=4 and lower(btrim(o.service_title))='pacote mensal' and o.paid_at is not null
   order by o.paid_at,o.id limit 1
 ) first_paid on true where p_referrer is null or a.referrer_id=p_referrer;
$$;
revoke all on function public.co_aspa_club_referral_states(uuid) from public,anon,authenticated;
grant execute on function public.co_aspa_club_referral_states(uuid) to service_role;

-- Protect reward slots from old/stale admin screens using the generic 'unblock' action.
create function public.co_aspa_club_guard_slot() returns trigger
language plpgsql security invoker set search_path=pg_catalog,public as $$begin
 if old.state='blocked' and new.state<>'blocked' and exists(select 1 from public.co_aspa_club_redemptions r where r.slot_id=old.id and r.state<>'cancelled') then
  raise exception 'Horário do Club: use a ação de cancelamento do bônus';
 end if;
 return new;
end$$;
revoke all on function public.co_aspa_club_guard_slot() from public,anon,authenticated;
grant execute on function public.co_aspa_club_guard_slot() to service_role;
create trigger co_aspa_club_guard_slot before update of state on public.co_aspa_slots for each row when(old.state='blocked' and new.state is distinct from old.state) execute function public.co_aspa_club_guard_slot();

create function public.co_aspa_club(p_action text,p_data jsonb default '{}'::jsonb,p_actor uuid default null)
returns jsonb language plpgsql security invoker set search_path=pg_catalog,public as $$
declare
 m public.co_aspa_club_members%rowtype; o public.co_aspa_orders%rowtype; r public.co_aspa_club_redemptions%rowtype;
 result jsonb; detail jsonb; refs jsonb; referrer uuid; attached uuid; codev uuid; idv uuid; slotv uuid; d date; sv smallint;
 conf int; used int; entitled boolean; is_admin boolean; nm text; ph text; veh text;
 localday date:=(now() at time zone 'America/Sao_Paulo')::date;
begin
 if p_actor is null then raise exception 'Entre na sua conta';end if;
 is_admin:=p_action in('admin_summary','admin_link','admin_complete_bonus','admin_cancel_bonus');
 if is_admin and not exists(select 1 from public.co_portal_admin where user_id=p_actor) then raise exception 'Acesso não autorizado';end if;
 if not is_admin and p_action not in('dashboard','reserve','book_bonus','cancel_bonus') then raise exception 'Operação inválida';end if;
 if not is_admin then
   insert into public.co_aspa_club_members(user_id) values(p_actor) on conflict(user_id) do nothing;
   select * into m from public.co_aspa_club_members where user_id=p_actor;
 end if;
 if p_action='dashboard' then
   select exists(select 1 from public.co_aspa_club_orders x join public.co_aspa_orders b on b.id=x.order_id where x.member_id=p_actor and b.visits=4 and lower(btrim(b.service_title))='pacote mensal' and b.payment_state='paid') into entitled;
   select count(*) filter(where z.status='confirmed'),coalesce(jsonb_agg(jsonb_build_object('status',z.status,'date',z.attributed_at) order by z.attributed_at desc),'[]'::jsonb) into conf,refs from public.co_aspa_club_referral_states(p_actor) z;
   select count(*) into used from public.co_aspa_club_redemptions rr where rr.member_id=p_actor and rr.state<>'cancelled';
   select coalesce(jsonb_agg(to_jsonb(z) order by z.created_at desc),'[]'::jsonb) into detail from (
     select b.id,b.service_title,b.vehicle,b.amount_cents,b.visits,b.state,b.payment_state,b.created_at,
       coalesce((select jsonb_agg(jsonb_build_object('day',s.day,'slot',s.slot,'state',s.state) order by s.day,s.slot) from public.co_aspa_slots s where s.order_id=b.id and s.state<>'cancelled'),'[]'::jsonb) as appointments
     from public.co_aspa_club_orders x join public.co_aspa_orders b on b.id=x.order_id where x.member_id=p_actor order by b.created_at desc limit 100
   ) z;
   return jsonb_build_object('member_code',m.code,'can_refer',entitled,'confirmed',conf,'earned',conf/4,'used',used,'bonus_available',greatest(0,conf/4-used),'referrals',refs,'orders',detail,
    'available_visits',(select count(*) from public.co_aspa_club_orders x join public.co_aspa_orders b on b.id=x.order_id join public.co_aspa_slots s on s.order_id=b.id where x.member_id=p_actor and b.payment_state='paid' and s.state='reserved'),
    'completed_visits',(select count(*) from public.co_aspa_club_orders x join public.co_aspa_orders b on b.id=x.order_id join public.co_aspa_slots s on s.order_id=b.id where x.member_id=p_actor and b.payment_state='paid' and s.state='completed'),
    'bonuses',coalesce((select jsonb_agg(jsonb_build_object('id',rr.id,'day',s.day,'slot',s.slot,'vehicle',rr.vehicle,'state',rr.state) order by s.day desc) from public.co_aspa_club_redemptions rr join public.co_aspa_slots s on s.id=rr.slot_id where rr.member_id=p_actor),'[]'::jsonb));
 end if;
 if p_action='admin_summary' then
   d:=(p_data->>'day')::date;
   return jsonb_build_object('members',(select count(*) from public.co_aspa_club_members),'confirmed',(select count(*) from public.co_aspa_club_referral_states(null) z where z.status='confirmed'),
     'pending',(select count(*) from public.co_aspa_club_referral_states(null) z where z.status='pending'),
     'member_rows',coalesce((select jsonb_agg(to_jsonb(z)) from (select cm.code,coalesce((select b.customer_name from public.co_aspa_club_orders x join public.co_aspa_orders b on b.id=x.order_id where x.member_id=cm.user_id order by b.created_at desc limit 1),'Conta sem compra vinculada') as name,(select count(*) from public.co_aspa_club_referral_states(cm.user_id) z where z.status='confirmed') as confirmed,(select count(*) from public.co_aspa_club_redemptions rr where rr.member_id=cm.user_id and rr.state<>'cancelled') as used from public.co_aspa_club_members cm order by cm.created_at desc limit 100) z),'[]'::jsonb),
     'bonuses',coalesce((select jsonb_agg(jsonb_build_object('id',rr.id,'slot_id',rr.slot_id,'customer_name',rr.customer_name,'vehicle',rr.vehicle,'phone',rr.phone,'state',rr.state)) from public.co_aspa_club_redemptions rr join public.co_aspa_slots s on s.id=rr.slot_id where s.day=d and rr.state<>'cancelled'),'[]'::jsonb));
 end if;
 -- The agenda and payment RPC use this same transaction lock; bonus claims and first purchase race safely.
 perform pg_advisory_xact_lock(hashtextextended('co_aspa_agenda_v1',0));
 if p_action='reserve' then
   result:=public.co_aspa_agenda('reserve',p_data,null);
   idv:=(result->'order'->>'id')::uuid;
   select * into o from public.co_aspa_orders where id=idv;
   select member_id into attached from public.co_aspa_club_orders where order_id=idv;
   if found and attached<>p_actor then raise exception 'Reserva pertence a outra conta';end if;
   if o.state<>'hold' or o.payment_state<>'pending' then raise exception 'Reserva não está mais pendente';end if;
   if o.visits=4 and lower(btrim(o.service_title))='pacote mensal' and nullif(p_data->>'referral_code','') is not null then
      codev:=(p_data->>'referral_code')::uuid;
      select user_id into referrer from public.co_aspa_club_members where code=codev;
      if not found or referrer=p_actor then raise exception 'Indicação inválida ou própria. Retire o link para continuar';end if;
      if not exists(select 1 from public.co_aspa_club_orders x join public.co_aspa_orders b on b.id=x.order_id where x.member_id=referrer and b.visits=4 and lower(btrim(b.service_title))='pacote mensal' and b.payment_state='paid') then raise exception 'Indicador não está elegível. Retire o link para continuar';end if;
      if exists(select 1 from public.co_aspa_orders b where b.phone=o.phone and b.visits=4 and lower(btrim(b.service_title))='pacote mensal' and b.paid_at is not null) or exists(select 1 from public.co_aspa_club_orders x join public.co_aspa_orders b on b.id=x.order_id where x.member_id=p_actor and b.visits=4 and lower(btrim(b.service_title))='pacote mensal' and b.paid_at is not null) then raise exception 'Indicações valem para o primeiro pacote. Retire o link para continuar';end if;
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
   idv:=(p_data->>'id')::uuid;
   select * into r from public.co_aspa_club_redemptions where id=idv;
   if found then if r.member_id<>p_actor then raise exception 'Reserva inválida';end if;return jsonb_build_object('ok',true,'id',r.id,'state',r.state);end if;
   select count(*) into conf from public.co_aspa_club_referral_states(p_actor) z where z.status='confirmed';
   select count(*) into used from public.co_aspa_club_redemptions rr where rr.member_id=p_actor and rr.state<>'cancelled';
   if conf/4<=used then raise exception 'Não há limpeza bônus disponível';end if;
   d:=(p_data->>'day')::date;sv:=(p_data->>'slot')::smallint;
   if d is null or sv is null or d<localday or d>localday+60 or sv not between 0 and 3 or ((d+time '07:00'+sv*interval '150 minutes') at time zone 'America/Sao_Paulo')<=now()+interval '20 minutes' then raise exception 'Escolha um horário futuro';end if;
   nm:=btrim(p_data->>'customer_name');ph:=p_data->>'phone';veh:=btrim(p_data->>'vehicle');
   if nm is null or char_length(nm) not between 2 and 100 or ph is null or ph !~ '^55[1-9][0-9][2-9][0-9]{7,8}$' or veh is null or char_length(veh) not between 2 and 100 then raise exception 'Preencha nome, WhatsApp e veículo corretamente';end if;
   update public.co_aspa_slots s set state='cancelled' from public.co_aspa_orders b where s.order_id=b.id and s.state='held' and b.state='hold' and b.hold_expires<=now();
   update public.co_aspa_orders set state='expired' where state='hold' and hold_expires<=now();
   if exists(select 1 from public.co_aspa_slots where day=d and slot=sv and state in('held','reserved','completed','blocked')) then raise exception 'Horário ocupado. Escolha outro';end if;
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
     if ((d+time '07:00'+sv*interval '150 minutes') at time zone 'America/Sao_Paulo')>now() then raise exception 'O atendimento ainda não começou';end if;
     update public.co_aspa_club_redemptions set state='completed' where id=r.id;
   else
     if not is_admin and ((d+time '07:00'+sv*interval '150 minutes') at time zone 'America/Sao_Paulo')<=now() then raise exception 'Fale com atendimento para alterar esta reserva';end if;
     update public.co_aspa_club_redemptions set state='cancelled' where id=r.id;
     update public.co_aspa_slots set state='cancelled' where id=r.slot_id;
   end if;
   return jsonb_build_object('ok',true);
 end if;
 raise exception 'Operação inválida';
end;$$;
revoke all on function public.co_aspa_club(text,jsonb,uuid) from public,anon,authenticated;
grant execute on function public.co_aspa_club(text,jsonb,uuid) to service_role;
