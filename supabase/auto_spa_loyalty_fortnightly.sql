-- Fidelidade Premium: 12 meses mensais ou 24 meses quinzenais, voucher de serviço.
-- Migração aditiva; preserva vouchers mensais já emitidos e suas datas/estados.
alter table public.co_aspa_loyalty_vouchers add column plan text not null default 'monthly' check(plan in ('monthly','fortnightly'));
alter table public.co_aspa_loyalty_vouchers drop constraint co_aspa_loyalty_vouchers_check;
alter table public.co_aspa_loyalty_vouchers add constraint co_aspa_loyalty_plan_period_check
 check(period_end=(period_start+case when plan='monthly' then interval '11 months' else interval '23 months' end)::date);
alter table public.co_aspa_loyalty_vouchers drop constraint co_aspa_loyalty_vouchers_member_id_period_end_key;
alter table public.co_aspa_loyalty_vouchers add constraint co_aspa_loyalty_plan_period_unique unique(member_id,plan,period_end);

-- A função de contagem mensal original permanece disponível para compatibilidade.
create function public.co_aspa_loyalty_plan_months(p_member uuid,p_plan text)
returns table(month date) language sql stable security invoker set search_path=pg_catalog,public as $$
 select distinct date_trunc('month',o.paid_at at time zone 'America/Sao_Paulo')::date
 from public.co_aspa_club_orders x join public.co_aspa_orders o on o.id=x.order_id
 where x.member_id=p_member and o.payment_state='paid' and o.state<>'cancelled' and o.paid_at is not null and o.paid_at<=now()
 and o.amount_cents>0 and ((p_plan='monthly' and o.visits=4 and lower(btrim(o.service_title))='pacote mensal')
   or (p_plan='fortnightly' and o.visits=2 and lower(btrim(o.service_title))='pacote quinzenal'))
$$;

-- Calcula ciclos com dados já validados, sem escrever registros.
create function public.co_aspa_loyalty_cycles(p_months date[],p_goal int,p_current_month date,p_last_end date)
returns jsonb language plpgsql immutable security invoker set search_path=pg_catalog,public as $$
declare m date; previous date; first_month date; streak int:=0; cycles jsonb:='[]'::jsonb;
begin
 if p_goal not in (12,24) then raise exception 'Meta de fidelidade inválida';end if;
 for m in select distinct x from unnest(coalesce(p_months,'{}'::date[])) as t(x)
   where x is not null and x<=p_current_month and (p_last_end is null or x>p_last_end) order by x loop
   if previous is null or m<>(previous+interval '1 month')::date then first_month:=m;streak:=1;else streak:=streak+1;end if;
   previous:=m;
   if streak=p_goal then
     cycles:=cycles||jsonb_build_array(jsonb_build_object('start',first_month,'end',m));
     previous:=null;first_month:=null;streak:=0;
   end if;
 end loop;
 if previous is null or previous<(p_current_month-interval '1 month')::date then streak:=0;end if;
 return jsonb_build_object('months',streak,'cycles',cycles);
end;
$$;

create or replace function public.co_aspa_loyalty_sync(p_member uuid)
returns jsonb language plpgsql security invoker set search_path=pg_catalog,public as $$
declare plan_name text; goal int; last_end date; paid_months date[]; calc jsonb; c jsonb; result jsonb:='{}'::jsonb;
 current_month date:=date_trunc('month',now() at time zone 'America/Sao_Paulo')::date;
begin
 perform pg_advisory_xact_lock(hashtextextended('co_aspa_agenda_v1',0));
 foreach plan_name in array array['monthly','fortnightly'] loop
   goal:=case when plan_name='monthly' then 12 else 24 end;
   select max(v.period_end) into last_end from public.co_aspa_loyalty_vouchers v where v.member_id=p_member and v.plan=plan_name;
   select array_agg(month) into paid_months from public.co_aspa_loyalty_plan_months(p_member,plan_name);
   calc:=public.co_aspa_loyalty_cycles(paid_months,goal,current_month,last_end);
   for c in select value from jsonb_array_elements(calc->'cycles') loop
     insert into public.co_aspa_loyalty_vouchers(member_id,plan,period_start,period_end)
     values(p_member,plan_name,(c->>'start')::date,(c->>'end')::date)
     on conflict(member_id,plan,period_end) do nothing;
   end loop;
   if plan_name='monthly' then result:=result||jsonb_build_object('months',(calc->>'months')::int,'goal',12);
   else result:=result||jsonb_build_object('fortnight_months',(calc->>'months')::int,'fortnight_goal',24);end if;
 end loop;
 return result;
end;
$$;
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
   return progress||jsonb_build_object('vouchers',coalesce((select jsonb_agg(jsonb_build_object('id',q.id,'plan',q.plan,'period_start',q.period_start,'period_end',q.period_end,'state',q.state,'valid',(select count(*)=case when q.plan='fortnightly' then 24 else 12 end from public.co_aspa_loyalty_plan_months(q.member_id,q.plan) z where z.month between q.period_start and q.period_end),'day',s.day,'slot',s.slot) order by q.period_end desc) from public.co_aspa_loyalty_vouchers q left join public.co_aspa_slots s on s.id=q.slot_id where q.member_id=p_actor),'[]'::jsonb));
 end if;
 if not exists(select 1 from public.co_portal_admin where user_id=p_actor) then raise exception 'Acesso não autorizado';end if;
 perform pg_advisory_xact_lock(hashtextextended('co_aspa_agenda_v1',0));
 if p_action='admin_summary' then
   for m in select distinct x.member_id from public.co_aspa_club_orders x join public.co_aspa_orders o on o.id=x.order_id where o.payment_state='paid' and ((o.visits=4 and lower(btrim(o.service_title))='pacote mensal') or (o.visits=2 and lower(btrim(o.service_title))='pacote quinzenal')) loop perform public.co_aspa_loyalty_sync(m);end loop;
   return jsonb_build_object('vouchers',coalesce((select jsonb_agg(jsonb_build_object('id',q.id,'name',public.co_aspa_club_name(q.member_id),'plan',q.plan,'period_start',q.period_start,'period_end',q.period_end,'state',q.state,'valid',(select count(*)=case when q.plan='fortnightly' then 24 else 12 end from public.co_aspa_loyalty_plan_months(q.member_id,q.plan) z where z.month between q.period_start and q.period_end),'day',s.day,'slot',s.slot,'slot_id',q.slot_id) order by q.period_end desc) from public.co_aspa_loyalty_vouchers q left join public.co_aspa_slots s on s.id=q.slot_id),'[]'::jsonb));
 end if;
 select * into v from public.co_aspa_loyalty_vouchers where id=(p_data->>'id')::uuid;
 if not found then raise exception 'Voucher não encontrado';end if;
 select count(*)=case when v.plan='fortnightly' then 24 else 12 end into valid from public.co_aspa_loyalty_plan_months(v.member_id,v.plan) z where z.month between v.period_start and v.period_end;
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

revoke all on function public.co_aspa_loyalty_plan_months(uuid,text),public.co_aspa_loyalty_cycles(date[],integer,date,date),public.co_aspa_loyalty_sync(uuid),public.co_aspa_loyalty(text,jsonb,uuid) from public,anon,authenticated;
grant execute on function public.co_aspa_loyalty_plan_months(uuid,text),public.co_aspa_loyalty_cycles(date[],integer,date,date),public.co_aspa_loyalty_sync(uuid),public.co_aspa_loyalty(text,jsonb,uuid) to service_role;

-- Testes atômicos: somente datas sintéticas; sem ordens, clientes ou caixa de teste.
do $test$
declare ms date[]; outp jsonb;
begin
 select array_agg(d::date) into ms from generate_series('2024-01-01'::date,'2025-11-01'::date,interval '1 month') d;
 outp:=public.co_aspa_loyalty_cycles(ms,24,'2025-11-01',null);
 if (outp->>'months')::int<>23 or jsonb_array_length(outp->'cycles')<>0 then raise exception 'Ciclo de 23 meses incorreto';end if;
 ms:=array_append(ms,'2025-12-01'::date);
 outp:=public.co_aspa_loyalty_cycles(ms,24,'2025-12-01',null);
 if (outp->>'months')::int<>0 or jsonb_array_length(outp->'cycles')<>1 then raise exception 'Ciclo de 24 meses incorreto';end if;
 if jsonb_array_length(public.co_aspa_loyalty_cycles(ms,12,'2025-12-01',null)->'cycles')<>2 then raise exception 'Regressão mensal';end if;
 if jsonb_array_length(public.co_aspa_loyalty_cycles(array_append(ms,'2025-12-01'::date),24,'2025-12-01','2025-12-01')->'cycles')<>0 then raise exception 'Ciclo repetido';end if;
 if jsonb_array_length(public.co_aspa_loyalty_cycles(array_remove(ms,'2025-06-01'::date),24,'2025-12-01',null)->'cycles')<>0 then raise exception 'Ciclo interrompido';end if;
 if has_function_privilege('anon','public.co_aspa_loyalty_cycles(date[],integer,date,date)','execute') or has_function_privilege('authenticated','public.co_aspa_loyalty_plan_months(uuid,text)','execute') then raise exception 'Fidelidade exposta';end if;
end $test$;
