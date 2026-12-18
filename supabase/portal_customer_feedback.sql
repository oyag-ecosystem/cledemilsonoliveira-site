-- Feedback de clientes por área, com revisão antes de publicação.
create table public.co_portal_feedback (
  id uuid primary key default gen_random_uuid(),
  area text not null references public.co_portal_contacts(slug) check (area in ('auto_spa','digital','escala_prime','oyag','educacao','loja')),
  display_name text not null default '' check (char_length(btrim(display_name))<=60),
  rating smallint not null check (rating between 1 and 5),
  message text not null check (char_length(btrim(message)) between 3 and 600),
  consent_to_publish boolean not null default false,
  status text not null default 'pending' check (status in ('pending','published','archived')),
  created_at timestamptz not null default now(),
  constraint co_feedback_consent check (status <> 'published' or consent_to_publish)
);
create index co_feedback_public_recent on public.co_portal_feedback (created_at desc) where status='published' and consent_to_publish;
create index co_feedback_area_recent on public.co_portal_feedback (area,created_at desc);
alter table public.co_portal_feedback enable row level security;
revoke all on public.co_portal_feedback from anon,authenticated;
grant insert (area,display_name,rating,message,consent_to_publish) on public.co_portal_feedback to anon,authenticated;
grant select (area,display_name,rating,message,status,created_at) on public.co_portal_feedback to anon;
grant select on public.co_portal_feedback to authenticated;
grant update (status) on public.co_portal_feedback to authenticated;
create policy co_feedback_submit on public.co_portal_feedback for insert to anon,authenticated with check (status='pending');
create policy co_feedback_public on public.co_portal_feedback for select to anon,authenticated using (status='published' and consent_to_publish);
create policy co_feedback_admin_select on public.co_portal_feedback for select to authenticated using (
  exists (select 1 from public.co_portal_admin a where a.user_id=(select auth.uid()))
);
create policy co_feedback_admin_update on public.co_portal_feedback for update to authenticated using (
  exists (select 1 from public.co_portal_admin a where a.user_id=(select auth.uid()))
) with check (
  exists (select 1 from public.co_portal_admin a where a.user_id=(select auth.uid()))
);