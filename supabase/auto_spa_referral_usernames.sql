-- User-chosen public usernames: legacy UUID-based links remain valid.
alter table public.co_aspa_club_profiles
 add column username text,
 add constraint co_aspa_club_username_format check(username is null or (username ~ '^[a-z][a-z0-9._-]{1,28}[a-z0-9]$' and username not in ('admin','administrador','administrator','suporte','support','auto-spa','auto_spa','autospa','autospaoliveira','auto-spa-oliveira','oyag','club','login','cadastro','gestao','oficial','equipe','atendimento','sistema','root'))),
 add constraint co_aspa_club_username_unique unique(username);

create or replace function public.co_aspa_resolve_ref(p_ref text)
returns uuid language sql stable security invoker set search_path=pg_catalog,public as $$
 select case
 when p_ref ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then p_ref::uuid
 when lower(btrim(p_ref)) ~ '^[a-z][a-z0-9._-]{1,28}[a-z0-9]$' then
  (select m.code from public.co_aspa_club_members m join public.co_aspa_club_profiles p on p.member_id=m.user_id where p.username=lower(btrim(p_ref)))
 else null end;
$$;
create or replace function public.co_aspa_club_lookup_ref(p_ref text)
returns jsonb language sql stable security invoker set search_path=pg_catalog,public as $$
 select public.co_aspa_club_lookup(public.co_aspa_resolve_ref(p_ref));
$$;
revoke all on function public.co_aspa_resolve_ref(text),public.co_aspa_club_lookup_ref(text) from public,anon,authenticated;
grant execute on function public.co_aspa_resolve_ref(text),public.co_aspa_club_lookup_ref(text) to service_role;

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
end;$function$;
