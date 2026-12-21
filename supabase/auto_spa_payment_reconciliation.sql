-- Additive reconciliation for the existing Auto Spa agenda. No cash writes here.
-- Apply once as a migration; schedule separately only after the worker is deployed.
create schema if not exists co_aspa_private;
revoke all on schema co_aspa_private from public,anon,authenticated;
grant usage on schema co_aspa_private to service_role;
create table co_aspa_private.payment_worker (
 singleton boolean primary key default true check(singleton),
 secret text not null check(length(secret)=72)
);
alter table co_aspa_private.payment_worker enable row level security;
revoke all on co_aspa_private.payment_worker from public,anon,authenticated;
grant select on co_aspa_private.payment_worker to service_role;
insert into co_aspa_private.payment_worker(secret) values(gen_random_uuid()::text||gen_random_uuid()::text);

create table public.co_aspa_payment_jobs (
 id uuid primary key default gen_random_uuid(),
 order_id uuid not null references public.co_aspa_orders(id) on delete restrict,
 transaction_nsu text not null check(transaction_nsu ~ '^[A-Za-z0-9_.-]{1,150}$'),
 invoice_slug text not null check(invoice_slug ~ '^[A-Za-z0-9_.-]{1,150}$'),
 state text not null default 'pending' check(state in ('pending','verified','closed','review')),
 attempts integer not null default 0 check(attempts between 0 and 12),
 last_result text check(last_result in ('pending','provider_unavailable','divergent','confirmed','closed')),
 next_attempt_at timestamptz not null default now(),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 unique(order_id,transaction_nsu,invoice_slug)
);
create index co_aspa_payment_jobs_due_idx on public.co_aspa_payment_jobs(next_attempt_at) where state='pending';
create index co_aspa_payment_jobs_order_idx on public.co_aspa_payment_jobs(order_id,created_at desc);
alter table public.co_aspa_payment_jobs enable row level security;
revoke all on public.co_aspa_payment_jobs from public,anon,authenticated;
grant select,insert,update on public.co_aspa_payment_jobs to service_role;
create policy co_aspa_payment_jobs_private on public.co_aspa_payment_jobs as restrictive for all to anon,authenticated using(false) with check(false);

create or replace function public.co_aspa_payment_queue(p_action text,p_data jsonb default '{}'::jsonb)
returns jsonb language plpgsql security invoker set search_path=pg_catalog,public as $$
declare
  o public.co_aspa_orders%rowtype;
  j public.co_aspa_payment_jobs%rowtype;
  tx text; sl text; outcome text;
  result jsonb;
begin
  if p_action='enqueue' then
    -- Serialize by order; the service has already validated token or admin identity.
    select * into o from public.co_aspa_orders where id=(p_data->>'id')::uuid and source='online' for update;
    if not found then raise exception 'Reserva não encontrada';end if;
    if o.payment_state<>'pending' then return jsonb_build_object('closed',true);end if;
    tx:=p_data->>'transaction';sl:=p_data->>'slug';
    if tx is null or sl is null or tx !~ '^[A-Za-z0-9_.-]{1,150}$' or sl !~ '^[A-Za-z0-9_.-]{1,150}$' then raise exception 'Dados do pagamento incompletos';end if;
    select * into j from public.co_aspa_payment_jobs where order_id=o.id and transaction_nsu=tx and invoice_slug=sl;
    if found then return jsonb_build_object('job_id',j.id,'state',j.state);end if;
    -- Bound automatic work for unsolicited/conflicting hints. Admin verification can still query directly.
    if (select count(*) from public.co_aspa_payment_jobs where order_id=o.id)>=5 then raise exception 'Muitas referências. Solicite atendimento';end if;
    insert into public.co_aspa_payment_jobs(order_id,transaction_nsu,invoice_slug) values(o.id,tx,sl) returning * into j;
    return jsonb_build_object('job_id',j.id,'state',j.state);
  end if;
  if p_action='claim' then
    if not exists(select 1 from co_aspa_private.payment_worker where singleton and secret=p_data->>'secret') then raise exception 'Acesso não autorizado';end if;
    -- Close rows finalized by browser, webhook or admin; no payment is created here.
    update public.co_aspa_payment_jobs q set state=case when ord_row.payment_state='paid' and ord_row.provider_transaction=q.transaction_nsu then 'verified' else 'closed' end,
      last_result=case when ord_row.payment_state='paid' and ord_row.provider_transaction=q.transaction_nsu then 'confirmed' else 'closed' end,updated_at=now()
      from public.co_aspa_orders ord_row where q.order_id=ord_row.id and q.state='pending' and ord_row.payment_state<>'pending';
    -- A lost worker cannot leave a job stuck indefinitely, even after its final lease.
    update public.co_aspa_payment_jobs set state='review',updated_at=now() where state='pending' and attempts>=12 and next_attempt_at<=now();
    with due as (
      select q.id from public.co_aspa_payment_jobs q join public.co_aspa_orders ord_row on ord_row.id=q.order_id
      where q.state='pending' and q.next_attempt_at<=now() and q.attempts<12 and ord_row.payment_state='pending'
      order by q.next_attempt_at,q.created_at limit 4 for update of q skip locked
    ), claimed as (
      update public.co_aspa_payment_jobs q set attempts=q.attempts+1,next_attempt_at=now()+interval '3 minutes',updated_at=now()
      from due where q.id=due.id returning q.id,q.order_id,q.transaction_nsu,q.invoice_slug,q.attempts
    ) select coalesce(jsonb_agg(to_jsonb(claimed)),'[]'::jsonb) into result from claimed;
    return result;
  end if;
  if p_action='finish' then
    select * into j from public.co_aspa_payment_jobs where id=(p_data->>'job_id')::uuid;
    if not found then return jsonb_build_object('ok',false);end if;
    select * into o from public.co_aspa_orders where id=j.order_id for update;
    select * into j from public.co_aspa_payment_jobs where id=j.id for update;
    outcome:=p_data->>'result';
    if o.payment_state<>'pending' then
      update public.co_aspa_payment_jobs set state=case when o.payment_state='paid' and o.provider_transaction=transaction_nsu then 'verified' else 'closed' end,
      last_result=case when o.payment_state='paid' and o.provider_transaction=transaction_nsu then 'confirmed' else 'closed' end,updated_at=now() where order_id=o.id and state in('pending','review');
    elsif j.state='pending' and (p_data->>'attempt')::integer=j.attempts then
      if outcome not in ('pending','provider_unavailable','divergent') or outcome is null then outcome:='provider_unavailable';end if;
      update public.co_aspa_payment_jobs set state=case when attempts>=12 or outcome='divergent' then 'review' else 'pending' end,last_result=outcome,
        next_attempt_at=now()+make_interval(mins=>case when attempts=1 then 1 when attempts=2 then 2 when attempts<5 then 5 when attempts<8 then 10 else 30 end),updated_at=now() where id=j.id;
    end if;
    return jsonb_build_object('ok',true);
  end if;
  if p_action='admin_status' then
    -- Called only after the existing Edge admin authorization, never by customers.
    if jsonb_typeof(p_data->'ids') is distinct from 'array' or jsonb_array_length(p_data->'ids')>100 then raise exception 'Consulta inválida';end if;
    select coalesce(jsonb_agg(to_jsonb(z)),'[]'::jsonb) into result from (
      select distinct on(q.order_id) q.order_id,q.state,q.attempts,q.last_result,q.next_attempt_at,q.transaction_nsu,q.invoice_slug
      from public.co_aspa_payment_jobs q where q.order_id in (select value::uuid from jsonb_array_elements_text(p_data->'ids'))
      order by q.order_id,(q.state='pending') desc,q.created_at desc
    ) z;
    return result;
  end if;
  raise exception 'Operação inválida';
end;$$;
revoke all on function public.co_aspa_payment_queue(text,jsonb) from public,anon,authenticated;
grant execute on function public.co_aspa_payment_queue(text,jsonb) to service_role;
