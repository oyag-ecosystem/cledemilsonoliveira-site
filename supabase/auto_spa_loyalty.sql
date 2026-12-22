-- Fidelidade Premium: uma mensalidade elegível por mês civil, vouchers não cumulativos por período.
create table public.co_aspa_loyalty_vouchers (
 id uuid primary key default gen_random_uuid(),
 member_id uuid not null references public.co_aspa_club_members(user_id) on delete cascade,
 period_start date not null,
 period_end date not null,
 earned_at timestamptz not null default now(),
 state text not null default 'available' check(state in ('available','scheduled','used')),
 slot_id uuid unique references public.co_aspa_slots(id),
 scheduled_by uuid,
 used_at timestamptz,
 unique(member_id,period_end),
 check(period_end=(period_start+interval '11 months')::date),
 check((state='available' and slot_id is null) or (state in('scheduled','used') and slot_id is not null))
);
alter table public.co_aspa_loyalty_vouchers enable row level security;
revoke all on table public.co_aspa_loyalty_vouchers from public,anon,authenticated;
grant select,insert,update,delete on table public.co_aspa_loyalty_vouchers to service_role;

create or replace function public.co_aspa_loyalty_months(p_member uuid)
returns table(month date) language sql stable security invoker set search_path=pg_catalog,public as $$
 select distinct date_trunc('month',o.paid_at at time zone 'America/Sao_Paulo')::date
 from public.co_aspa_club_orders x join public.co_aspa_orders o on o.id=x.order_id
 where x.member_id=p_member and o.payment_state='paid' and o.state<>'cancelled' and o.paid_at is not null and o.paid_at<=now()
 and o.visits=4 and lower(btrim(o.service_title))='pacote mensal' and o.amount_cents>0
$$;
create or replace function public.co_aspa_loyalty_sync(p_member uuid)
returns jsonb language plpgsql security invoker set search_path=pg_catalog,public as $$
declare last_end date; first_month date; streak int:=0; current_month date:=date_trunc('month',now() at time zone 'America/Sao_Paulo')::date; m date; prev date;
begin
 perform pg_advisory_xact_lock(hashtextextended('co_aspa_agenda_v1',0));
 select max(period_end) into last_end from public.co_aspa_loyalty_vouchers where member_id=p_member;
 -- Issue nonoverlapping blocks in chronological order. Refunded periods never get reused.
 for m in select month from public.co_aspa_loyalty_months(p_member) where last_end is null or month>last_end order by month loop
   if prev is null or m<>(prev+interval '1 month')::date then first_month:=m;streak:=1;else streak:=streak+1;end if;
   prev:=m;
   if streak=12 then
     insert into public.co_aspa_loyalty_vouchers(member_id,period_start,period_end) values(p_member,first_month,m) on conflict(member_id,period_end) do nothing;
     streak:=0;prev:=null;first_month:=null;
   end if;
 end loop;
 if prev is null or prev<(current_month-interval '1 month')::date then streak:=0;end if;
 return jsonb_build_object('months',streak,'goal',12);
end;
$$;

create or replace function public.co_aspa_loyalty(p_action text,p_data jsonb,p_actor uuid)
returns jsonb language plpgsql security invoker set search_path=pg_catalog,public as $$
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
   if d is null or sv is null or d<localday or d>localday+60 or sv not between 0 and 3 or ((d+time '07:00'+sv*interval '150 minutes') at time zone 'America/Sao_Paulo')<=now()+interval '20 minutes' then raise exception 'Escolha um horário futuro';end if;
   update public.co_aspa_slots s set state='cancelled' from public.co_aspa_orders b where s.order_id=b.id and s.state='held' and b.state='hold' and b.hold_expires<=now();
   update public.co_aspa_orders set state='expired' where state='hold' and hold_expires<=now();
   if exists(select 1 from public.co_aspa_slots where day=d and slot=sv and state in('held','reserved','completed','blocked')) then raise exception 'Horário ocupado. Escolha outro';end if;
   insert into public.co_aspa_slots(day,slot,state,reason) values(d,sv,'blocked','Auto Spa Club — Polimento e cristalização fidelidade') returning id into linked;
   update public.co_aspa_loyalty_vouchers set state='scheduled',slot_id=linked,scheduled_by=p_actor where id=v.id;
 elsif p_action='admin_cancel' then
   if v.state<>'scheduled' then raise exception 'Voucher sem agendamento ativo';end if;
   update public.co_aspa_loyalty_vouchers set state='available',slot_id=null,scheduled_by=null where id=v.id;
   update public.co_aspa_slots set state='cancelled' where id=v.slot_id;
 elsif p_action='admin_complete' then
   if v.state<>'scheduled' or not valid then raise exception 'Voucher indisponível ou em revisão';end if;
   select day,slot into d,sv from public.co_aspa_slots where id=v.slot_id and state='blocked';
   if d is null or ((d+time '07:00'+sv*interval '150 minutes') at time zone 'America/Sao_Paulo')>now() then raise exception 'O atendimento ainda não começou ou o horário está indisponível';end if;
   update public.co_aspa_loyalty_vouchers set state='used',used_at=now() where id=v.id;
 else raise exception 'Operação inválida';end if;
 return jsonb_build_object('ok',true);
end;
$$;
-- Prevent the ordinary unblock action from freeing a voucher appointment.
create or replace function public.co_aspa_loyalty_protect_slot()
returns trigger language plpgsql security invoker set search_path=pg_catalog,public as $$
begin
 if (tg_op='DELETE' or new.state<>'blocked' or new.day<>old.day or new.slot<>old.slot) and exists(select 1 from public.co_aspa_loyalty_vouchers where slot_id=old.id and state in ('scheduled','used')) then raise exception 'Altere o agendamento pelo voucher Fidelidade Premium';end if;
 if tg_op='DELETE' then return old;end if;return new;
end;
$$;
create trigger co_aspa_loyalty_slot_guard before update or delete on public.co_aspa_slots for each row execute function public.co_aspa_loyalty_protect_slot();
revoke all on function public.co_aspa_loyalty_months(uuid),public.co_aspa_loyalty_sync(uuid),public.co_aspa_loyalty(text,jsonb,uuid),public.co_aspa_loyalty_protect_slot() from public,anon,authenticated;
grant execute on function public.co_aspa_loyalty_months(uuid),public.co_aspa_loyalty_sync(uuid),public.co_aspa_loyalty(text,jsonb,uuid),public.co_aspa_loyalty_protect_slot() to service_role;
