-- Confirmar presença não muda pagamento nem libera horários.
create table public.co_aspa_appointment_reminders(
 slot_id uuid primary key references public.co_aspa_slots(id) on delete restrict,
 token uuid not null unique default gen_random_uuid(),
 sent_at timestamptz,
 response text not null default 'pending' check(response in('pending','confirmed','reschedule')),
 responded_at timestamptz,
 plate_override text check(plate_override is null or plate_override ~ '^[A-Z]{3}[0-9][A-Z0-9][0-9]{2}$'),
 phone_override text check(phone_override is null or phone_override ~ '^55[1-9][0-9][2-9][0-9]{7,8}$')
);
alter table public.co_aspa_appointment_reminders enable row level security;
revoke all on public.co_aspa_appointment_reminders from public,anon,authenticated;
grant select,insert,update on public.co_aspa_appointment_reminders to service_role;
create function public.co_aspa_reminder_eligible(p_day date)
returns table(slot_id uuid,day date,slot smallint,customer_name text,phone text,vehicle text,plate text,service_title text,member_id uuid)
language sql stable set search_path=pg_catalog,public as $$
 select s.id,s.day,s.slot,o.customer_name,o.phone,o.vehicle,o.plate,o.service_title,c.member_id
 from public.co_aspa_slots s join public.co_aspa_orders o on o.id=s.order_id
 left join public.co_aspa_club_orders c on c.order_id=o.id
 where s.day=p_day and s.state='reserved' and o.state='active' and o.payment_state<>'refunded'
 and (o.source='manual' or o.payment_state='paid')
 union all
 select s.id,s.day,s.slot,b.customer_name,b.phone,b.vehicle,null::text,'Limpeza bônus',b.member_id
 from public.co_aspa_slots s join public.co_aspa_club_redemptions b on b.slot_id=s.id
 where s.day=p_day and s.state='blocked' and b.state='reserved'
 union all
 select s.id,s.day,s.slot,public.co_aspa_club_name(v.member_id),null::text,'Veículo a confirmar',null::text,'Polimento e cristalização — Fidelidade Premium',v.member_id
 from public.co_aspa_slots s join public.co_aspa_loyalty_vouchers v on v.slot_id=s.id
 where s.day=p_day and s.state='blocked' and v.state='scheduled'
$$;
create function public.co_aspa_reminders(p_action text,p_data jsonb default '{}'::jsonb,p_actor uuid default null)
returns jsonb language plpgsql set search_path=pg_catalog,public as $$
declare ld date:=(now() at time zone 'America/Sao_Paulo')::date; d date; r public.co_aspa_appointment_reminders%rowtype; e record; st text; pv text; ph text; result jsonb;
begin
 if p_action in('admin_list','admin_mark','admin_details') then
  if p_actor is null or not exists(select 1 from public.co_portal_admin where user_id=p_actor) then raise exception 'Acesso não autorizado';end if;
 elsif p_action='club_list' then
  if p_actor is null or not exists(select 1 from public.co_aspa_club_members where user_id=p_actor) then return '[]'::jsonb;end if;
 elsif p_action not in('public_get','public_reply') then raise exception 'Operação inválida';end if;
 if p_action in('admin_list','club_list') then
  d:=ld+1;
  insert into public.co_aspa_appointment_reminders(slot_id)
   select x.slot_id from public.co_aspa_reminder_eligible(d) x where p_action='admin_list' or x.member_id=p_actor
   on conflict(slot_id) do nothing;
  select coalesce(jsonb_agg(
   jsonb_build_object('slot_id',x.slot_id,'day',x.day,'slot',x.slot,'vehicle',x.vehicle,'plate',coalesce(x.plate,rr.plate_override),'service_title',x.service_title,'token',rr.token,'sent_at',rr.sent_at,'response',rr.response,'responded_at',rr.responded_at)
   || case when p_action='admin_list' then jsonb_build_object('customer_name',x.customer_name,'phone',coalesce(x.phone,rr.phone_override)) else '{}'::jsonb end
   order by public.co_aspa_slot_minute(x.slot)),'[]'::jsonb) into result
   from public.co_aspa_reminder_eligible(d) x join public.co_aspa_appointment_reminders rr on rr.slot_id=x.slot_id
   where p_action='admin_list' or x.member_id=p_actor;
  return result;
 end if;
 -- Serialize with booking mutations so stale/cancelled links cannot confirm a different visit.
 perform pg_advisory_xact_lock(hashtextextended('co_aspa_agenda_v1',0));
 select * into r from public.co_aspa_appointment_reminders a where
  (p_action in('admin_mark','admin_details') and a.slot_id=(p_data->>'slot_id')::uuid) or
  (p_action in('public_get','public_reply') and a.token=(p_data->>'token')::uuid);
 if not found then raise exception 'Confirmação indisponível. Fale com a equipe';end if;
 select s.day into d from public.co_aspa_slots s where s.id=r.slot_id;
 if d not between ld and ld+1 then raise exception 'Confirmação indisponível. Fale com a equipe';end if;
 select * into e from public.co_aspa_reminder_eligible(d) x where x.slot_id=r.slot_id;
 if not found or ((d+make_interval(mins=>public.co_aspa_slot_minute(e.slot))) at time zone 'America/Sao_Paulo')<=now() then raise exception 'Agendamento alterado ou horário encerrado. Fale com a equipe';end if;
 if p_action='admin_details' then
  pv:=nullif(upper(regexp_replace(coalesce(p_data->>'plate',''),'[[:space:]-]','','g')),'');
  ph:=nullif(regexp_replace(coalesce(p_data->>'phone',''),'[^0-9]','','g'),'');
  if ph is not null and length(ph) in(10,11) then ph:='55'||ph;end if;
  if pv is not null and pv !~ '^[A-Z]{3}[0-9][A-Z0-9][0-9]{2}$' then raise exception 'Informe uma placa válida';end if;
  if ph is not null and ph !~ '^55[1-9][0-9][2-9][0-9]{7,8}$' then raise exception 'Informe um WhatsApp válido com DDD';end if;
  if e.plate is not null and pv is distinct from e.plate then raise exception 'A placa original deve ser preservada';end if;
  if e.phone is not null and ph is distinct from e.phone then raise exception 'O contato original deve ser preservado';end if;
  update public.co_aspa_appointment_reminders set plate_override=pv,phone_override=ph where slot_id=r.slot_id;
  return jsonb_build_object('ok',true);
 elsif p_action='admin_mark' and p_data->>'response'='sent' then
  update public.co_aspa_appointment_reminders set sent_at=coalesce(sent_at,now()) where slot_id=r.slot_id;
  return jsonb_build_object('ok',true);
 elsif p_action in('admin_mark','public_reply') then
  st:=p_data->>'response';if st is null or st not in('confirmed','reschedule') then raise exception 'Escolha uma resposta válida';end if;
  if p_action='public_reply' and e.plate is null and r.plate_override is null then raise exception 'Solicite à equipe a confirmação da placa';end if;
  update public.co_aspa_appointment_reminders set response=st,responded_at=case when response=st then coalesce(responded_at,now()) else now() end where slot_id=r.slot_id returning * into r;
 end if;
 return jsonb_build_object('day',e.day,'slot',e.slot,'vehicle',e.vehicle,'plate',coalesce(e.plate,r.plate_override),'service_title',e.service_title,'response',r.response);
end $$;
revoke all on function public.co_aspa_reminder_eligible(date),public.co_aspa_reminders(text,jsonb,uuid) from public,anon,authenticated;
grant execute on function public.co_aspa_reminder_eligible(date),public.co_aspa_reminders(text,jsonb,uuid) to service_role;
