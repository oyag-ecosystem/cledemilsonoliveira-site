-- Synthetic records only; no provider calls, no cash writes, transaction always rolled back.
begin;
do $test$
declare oid uuid:=gen_random_uuid(); tok uuid:=gen_random_uuid(); j uuid; j2 uuid; q jsonb; s text; st text; due timestamptz;
begin
  insert into public.co_aspa_orders(id,token,service_id,service_title,customer_name,phone,vehicle,amount_cents,visits,source,state,checkout_expires,hold_expires,created_by)
  select oid,tok,null,'Teste isolado','Teste rollback','5514999999999','Teste rollback',100,4,'online','hold',now()+interval '15 minutes',now()+interval '18 minutes',cash_actor from public.co_aspa_settings where singleton;
  if not found then raise exception 'Config ausente';end if;
  q:=public.co_aspa_payment_queue('enqueue',jsonb_build_object('id',oid,'transaction','TEST-RETRY','slug','TEST-SLUG'));
  j:=(q->>'job_id')::uuid;
  q:=public.co_aspa_payment_queue('enqueue',jsonb_build_object('id',oid,'transaction','TEST-RETRY','slug','TEST-SLUG'));
  j2:=(q->>'job_id')::uuid;
  if j is null or j<>j2 then raise exception 'Falha de idempotência';end if;
  begin perform public.co_aspa_payment_queue('claim',jsonb_build_object('secret','invalid'));raise exception 'Worker aceitou chave inválida';exception when raise_exception then if SQLERRM<>'Acesso não autorizado' then raise;end if;end;
  select secret into s from co_aspa_private.payment_worker where singleton;
  q:=public.co_aspa_payment_queue('claim',jsonb_build_object('secret',s));
  if not exists(select 1 from jsonb_array_elements(q) x where x->>'id'=j::text and x->>'attempts'='1') then raise exception 'Falha de claim';end if;
  q:=public.co_aspa_payment_queue('claim',jsonb_build_object('secret',s));
  if exists(select 1 from jsonb_array_elements(q) x where x->>'id'=j::text) then raise exception 'Lease duplicado';end if;
  perform public.co_aspa_payment_queue('finish',jsonb_build_object('job_id',j,'attempt',1,'result','provider_unavailable'));
  select state, next_attempt_at into st,due from public.co_aspa_payment_jobs where id=j;
  if st<>'pending' or due<=now() then raise exception 'Retentativa inválida';end if;
  perform public.co_aspa_payment_queue('finish',jsonb_build_object('job_id',j,'attempt',1,'result','divergent'));
  select state into st from public.co_aspa_payment_jobs where id=j;
  if st<>'review' then raise exception 'Divergência não revisada';end if;
  if exists(select 1 from public.co_aspa_orders where id=oid and (payment_state<>'pending' or cash_id is not null)) then raise exception 'Fila alterou o financeiro';end if;
  if has_table_privilege('anon','public.co_aspa_payment_jobs','select') or has_table_privilege('authenticated','public.co_aspa_payment_jobs','select') or has_function_privilege('anon','public.co_aspa_payment_queue(text,jsonb)','execute') or has_function_privilege('authenticated','public.co_aspa_payment_queue(text,jsonb)','execute') then raise exception 'Falha de privilégios';end if;
  if not has_function_privilege('service_role','public.co_aspa_payment_queue(text,jsonb)','execute') then raise exception 'RPC não disponível';end if;
end $test$;
rollback;
select count(*) as jobs_de_teste_persistidos from public.co_aspa_payment_jobs where transaction_nsu='TEST-RETRY';
