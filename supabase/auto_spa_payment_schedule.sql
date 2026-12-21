-- Start only after the additive queue migration and Edge version are deployed.
-- No payment credentials, service keys, or secrets are committed. The dedicated secret is read at runtime.
create extension if not exists pg_cron;
select cron.schedule('co-aspa-payment-reconciliation-v1','* * * * *',$job$
  select net.http_post(
    url:='https://epbhiygonpkzlmbbsyqv.supabase.co/functions/v1/auto-spa-agenda',
    headers:='{"Content-Type":"application/json"}'::jsonb,
    body:=jsonb_build_object('action','reconcile_worker','secret',(select secret from co_aspa_private.payment_worker where singleton)),
    timeout_milliseconds:=45000
  ) where exists(select 1 from public.co_aspa_payment_jobs where state='pending' and next_attempt_at<=now());
$job$);
-- Stop without data loss: select cron.unschedule('co-aspa-payment-reconciliation-v1');
