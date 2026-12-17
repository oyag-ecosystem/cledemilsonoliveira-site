create table public.co_portal_promotions(
 id uuid primary key default gen_random_uuid(),
 area text not null references public.co_portal_contacts(slug) check(area in ('auto_spa','digital','escala_prime','oyag','educacao','loja')),
 title text not null check(char_length(btrim(title)) between 1 and 100),
 description text not null default '' check(char_length(description)<=500),
 price_cents bigint check(price_cents between 0 and 999999999999),
 start_on date not null,end_on date not null check(end_on>=start_on),
 published boolean not null default false,
 created_at timestamptz not null default now()
);
create index co_promos_area_period on public.co_portal_promotions(area,published,start_on,end_on);
alter table public.co_portal_promotions enable row level security;
revoke all on public.co_portal_promotions from anon,authenticated;
grant select on public.co_portal_promotions to anon,authenticated;
grant insert,update,delete on public.co_portal_promotions to authenticated;
create policy co_promos_public_read on public.co_portal_promotions for select to anon,authenticated using(published and (now() at time zone 'America/Sao_Paulo')::date between start_on and end_on);
create policy co_promos_admin on public.co_portal_promotions for all to authenticated using(exists (select 1 from public.co_portal_admin a where a.user_id=(select auth.uid()))) with check(exists (select 1 from public.co_portal_admin a where a.user_id=(select auth.uid())));
create table public.co_portal_home_profile(
 singleton boolean primary key default true check(singleton),
 headline text not null check(char_length(btrim(headline)) between 1 and 120),
 intro text not null check(char_length(btrim(intro)) between 1 and 650),
 purpose text not null check(char_length(btrim(purpose)) between 1 and 450),
 vision text not null check(char_length(btrim(vision)) between 1 and 450),
 values_text text not null check(char_length(btrim(values_text)) between 1 and 450)
);
alter table public.co_portal_home_profile enable row level security;
revoke all on public.co_portal_home_profile from anon,authenticated;
grant select on public.co_portal_home_profile to anon,authenticated;
grant update(headline,intro,purpose,vision,values_text) on public.co_portal_home_profile to authenticated;
create policy co_home_public_read on public.co_portal_home_profile for select to anon,authenticated using(true);
create policy co_home_admin_update on public.co_portal_home_profile for update to authenticated using(exists (select 1 from public.co_portal_admin a where a.user_id=(select auth.uid()))) with check(exists (select 1 from public.co_portal_admin a where a.user_id=(select auth.uid())));
insert into public.co_portal_home_profile(headline,intro,purpose,vision,values_text) values
 ('Trabalho, tecnologia e soluções para transformar ideias em realidade.','Sou Cledemilson Oliveira. Reúno diferentes frentes de atuação em um só espaço, com a proposta de entregar serviços úteis, experiências de qualidade e soluções que façam sentido para cada cliente.','Unir experiência, dedicação e tecnologia para oferecer soluções práticas e gerar valor em cada atendimento.','Construir negócios sustentáveis, evoluir continuamente e desenvolver relações profissionais de confiança.','Respeito, transparência, responsabilidade, qualidade no trabalho e aprendizado contínuo.');
create table public.co_portal_socials(
 platform text primary key check(platform in ('instagram','facebook','youtube','tiktok','linkedin')),
 url text check(url is null or (char_length(url)<=400 and case platform when 'instagram' then url ~ '^https://(www[.])?instagram[.]com/' when 'facebook' then url ~ '^https://(www[.]|m[.])?(facebook[.]com|fb[.]com)/' when 'youtube' then url ~ '^https://(www[.]|m[.])?(youtube[.]com|youtu[.]be)/' when 'tiktok' then url ~ '^https://(www[.]|vm[.])?tiktok[.]com/' when 'linkedin' then url ~ '^https://(www[.]|br[.])?linkedin[.]com/' else false end))
);
alter table public.co_portal_socials enable row level security;
revoke all on public.co_portal_socials from anon,authenticated;
grant select on public.co_portal_socials to anon,authenticated;
grant update(url) on public.co_portal_socials to authenticated;
create policy co_social_public_read on public.co_portal_socials for select to anon,authenticated using(url is not null);
create policy co_social_admin_read on public.co_portal_socials for select to authenticated using(exists (select 1 from public.co_portal_admin a where a.user_id=(select auth.uid())));
create policy co_social_admin_update on public.co_portal_socials for update to authenticated using(exists (select 1 from public.co_portal_admin a where a.user_id=(select auth.uid()))) with check(exists (select 1 from public.co_portal_admin a where a.user_id=(select auth.uid())));
insert into public.co_portal_socials(platform) values('instagram'),('facebook'),('youtube'),('tiktok'),('linkedin');
