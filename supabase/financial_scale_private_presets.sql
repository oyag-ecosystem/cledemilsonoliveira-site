-- Per-installation administrator presets; no personal values in source.
alter table public.co_scale_config add column admin_defaults jsonb not null default '{}' check(jsonb_typeof(admin_defaults)='object');
create or replace function public.co_scale_api(p_action text,p_data jsonb,p_actor uuid)
returns jsonb language plpgsql security invoker set search_path=pg_catalog,public as $$
declare cfg public.co_scale_config%rowtype; a public.co_scale_access%rowtype; payment public.co_scale_payments%rowtype;
  admin boolean; target uuid; ref text; method text; start_at timestamptz; end_at timestamptz; cash uuid; amount integer;
begin
  if p_actor is null then
    raise exception 'Confirme seu e-mail e entre novamente';
  end if;
  select * into cfg from public.co_scale_config where singleton;
  admin:=exists(select 1 from public.co_portal_admin where user_id=p_actor);
  if p_action='status' then
    select * into a from public.co_scale_access where user_id=p_actor;
    return jsonb_build_object('enabled',cfg.enabled,'price_cents',cfg.price_cents,'administrator',admin,
      'active',admin or (cfg.enabled and coalesce(a.active_until>now(),false)),
      'pending',a.requested_at is not null,'active_until',a.active_until,'defaults',case when admin then cfg.admin_defaults else '{}'::jsonb end);
  elsif p_action='request' then
    if not cfg.enabled then raise exception 'Assinaturas temporariamente indisponíveis'; end if;
    if coalesce(length(p_data->>'verified_email'),0) not between 3 and 254 then raise exception 'E-mail verificado indisponível'; end if;
    insert into public.co_scale_access(user_id,requested_at,email) values(p_actor,now(),p_data->>'verified_email')
      on conflict(user_id) do update set requested_at=coalesce(co_scale_access.requested_at,excluded.requested_at),email=excluded.email;
    return jsonb_build_object('ok',true);
  elsif p_action='cancel_request' then
    update public.co_scale_access set requested_at=null where user_id=p_actor;
    return jsonb_build_object('ok',true);
  end if;
  if not admin then raise exception 'Acesso administrativo não autorizado'; end if;
  if p_action='admin_list' then
    return jsonb_build_object('price_cents',cfg.price_cents,'enabled',cfg.enabled,
      'active_count',(select count(*) from public.co_scale_access where active_until>now()),
      'pending_count',(select count(*) from public.co_scale_access where requested_at is not null),
      'paid_cents',(select coalesce(sum(amount_cents),0) from public.co_scale_payments),
      'members',(select coalesce(jsonb_agg(to_jsonb(q)),'[]') from (
        select aa.user_id,aa.email,aa.requested_at,aa.active_until,coalesce(aa.active_until>now(),false) active
        from public.co_scale_access aa
        order by (aa.requested_at is not null) desc,aa.requested_at desc nulls last,aa.created_at desc limit 200) q));
  elsif p_action='admin_confirm' then
    target:=(p_data->>'user_id')::uuid;ref:=upper(btrim(p_data->>'reference'));method:=p_data->>'method';
    amount:=(p_data->>'amount_cents')::integer;
    if coalesce((p_data->>'received')::boolean,false)=false or ref is null or ref !~ '^[A-Z0-9][A-Z0-9._-]{7,99}$' or method not in ('pix','dinheiro','credito','debito','transferencia','outro') or method is null or amount is distinct from cfg.price_cents then
      raise exception 'Confirme o recebimento, valor e comprovante válidos';
    end if;
    perform pg_advisory_xact_lock(hashtextextended('co_scale_payment_v1',0));
    select * into payment from public.co_scale_payments where reference=ref;
    if found then
      if payment.user_id=target and payment.amount_cents=amount then return jsonb_build_object('ok',true,'active_until',payment.period_end,'already_recorded',true); end if;
      raise exception 'Comprovante já registrado para outra assinatura';
    end if;
    select * into a from public.co_scale_access where user_id=target for update;
    if not found or a.requested_at is null then raise exception 'Solicitação pendente não encontrada';end if;
    start_at:=greatest(now(),coalesce(a.active_until,now()));
    end_at:=start_at+interval '1 month';
    insert into public.co_portal_cash(area,occurred_on,direction,amount_cents,description,payment_method,created_by)
    values(cfg.cash_area,(now() at time zone 'America/Sao_Paulo')::date,'entrada',amount,'Estratégia de Escala Financeira · assinatura mensal · '||target::text,method,p_actor) returning id into cash;
    insert into public.co_scale_payments(user_id,reference,amount_cents,period_start,period_end,confirmed_by,cash_id)
    values(target,ref,amount,start_at,end_at,p_actor,cash);
    update public.co_scale_access set requested_at=null,active_until=end_at where user_id=target;
    return jsonb_build_object('ok',true,'active_until',end_at);
  end if;
  raise exception 'Operação inválida';
end;
$$;
revoke all on function public.co_scale_api(text,jsonb,uuid) from public,anon,authenticated;
grant execute on function public.co_scale_api(text,jsonb,uuid) to service_role;
