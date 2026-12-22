-- Opt-in personalized settings; separate from subscriptions, receipts and cash.
create table public.co_scale_preferences (
  user_id uuid primary key references auth.users(id) on delete cascade,
  settings jsonb not null check(jsonb_typeof(settings)='object' and octet_length(settings::text)<=16000),
  updated_at timestamptz not null default now()
);
alter table public.co_scale_preferences enable row level security;
revoke all on public.co_scale_preferences from public,anon,authenticated;
grant select,insert,update,delete on public.co_scale_preferences to service_role;

create or replace function public.co_scale_preferences_api(p_action text,p_data jsonb,p_actor uuid)
returns jsonb language plpgsql security invoker set search_path=pg_catalog,public as $$
declare s jsonb; entitlement jsonb;
begin
 if p_actor is null then raise exception 'Entre novamente';end if;
 if p_action='delete' then
   delete from public.co_scale_preferences where user_id=p_actor;
   return jsonb_build_object('ok',true);
 end if;
 entitlement:=public.co_scale_api('status','{}',p_actor);
 if not coalesce((entitlement->>'active')::boolean,false) then raise exception 'Ative ou renove a assinatura';end if;
 if p_action='load' then
   select settings into s from public.co_scale_preferences where user_id=p_actor;
   return jsonb_build_object('settings',s);
 elsif p_action='save' then
   s:=p_data->'settings';
   if s is null or jsonb_typeof(s)<>'object' or octet_length(s::text)>16000 or jsonb_typeof(s->'categories') is distinct from 'array' then
     raise exception 'Configuração inválida';
   end if;
   if jsonb_array_length(s->'categories')>40 then raise exception 'Use até 40 categorias';end if;
   insert into public.co_scale_preferences(user_id,settings) values(p_actor,s)
     on conflict(user_id) do update set settings=excluded.settings,updated_at=now();
   return jsonb_build_object('ok',true);
 end if;
 raise exception 'Operação inválida';
end;$$;
revoke all on function public.co_scale_preferences_api(text,jsonb,uuid) from public,anon,authenticated;
grant execute on function public.co_scale_preferences_api(text,jsonb,uuid) to service_role;
