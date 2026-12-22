-- Preserve the checkout attribution independently of an authenticated account.
create table public.co_aspa_guest_bookings (
 order_id uuid primary key references public.co_aspa_orders(id) on delete cascade,
 email text not null check (length(email)<=254 and email=lower(btrim(email)) and email ~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$'),
 referrer_id uuid references public.co_aspa_club_members(user_id) on delete set null,
 linked_member_id uuid references public.co_aspa_club_members(user_id) on delete set null,
 created_at timestamptz not null default now(),
 claimed_at timestamptz,
 state text not null default 'pending' check (state in ('pending','linked','conflict')),
 referral_state text not null default 'none' check (referral_state in ('none','pending','attributed','ineligible'))
);
alter table public.co_aspa_guest_bookings enable row level security;
revoke all on table public.co_aspa_guest_bookings from public,anon,authenticated;
grant select,insert,update,delete on table public.co_aspa_guest_bookings to service_role;
create index co_aspa_guest_email_idx on public.co_aspa_guest_bookings(email) where state='pending';
create index co_aspa_guest_referrer_idx on public.co_aspa_guest_bookings(referrer_id) where state='pending';
create or replace function public.co_aspa_guest_booking(p_action text,p_data jsonb,p_actor uuid)
returns jsonb language plpgsql security invoker set search_path=pg_catalog,public as $$
declare
 em text:=lower(btrim(p_data->>'email')); referrer uuid; attached uuid; prior uuid;
 o public.co_aspa_orders%rowtype; g public.co_aspa_guest_bookings%rowtype;
 result jsonb; r record; claimed int:=0; rs text;
begin
 if em is null or length(em)>254 or em !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' then raise exception 'Informe um e-mail válido para vincular seu pacote';end if;
 if p_action='reserve' then
   if p_actor is not null then raise exception 'Operação inválida';end if;
   perform pg_advisory_xact_lock(hashtextextended('co_aspa_agenda_v1',0));
   if nullif(p_data->>'referral_code','') is not null then
     select user_id into referrer from public.co_aspa_club_members where code=public.co_aspa_resolve_ref(p_data->>'referral_code');
     if referrer is null or not public.co_aspa_club_can_refer(referrer) then raise exception 'Indicação indisponível. Continue sem indicação';end if;
   end if;
   result:=public.co_aspa_booking_plate('reserve',p_data-'email'-'referral_code',null);
   select * into o from public.co_aspa_orders where id=(result->'order'->>'id')::uuid;
   if not ((o.visits=4 and lower(btrim(o.service_title))='pacote mensal') or (o.visits=2 and lower(btrim(o.service_title))='pacote quinzenal')) then raise exception 'Confira o pacote selecionado';end if;
   if o.state<>'hold' or o.payment_state<>'pending' then raise exception 'Reserva não está mais pendente';end if;
   if exists(select 1 from public.co_aspa_club_orders where order_id=o.id) then raise exception 'Reserva já vinculada à conta';end if;
   select * into g from public.co_aspa_guest_bookings where order_id=o.id;
   if found then
     if g.email<>em or g.referrer_id is distinct from referrer then raise exception 'Confira os dados da tentativa anterior';end if;
   else
     if not coalesce((result->>'created')::boolean,false) then raise exception 'Confira a tentativa anterior';end if;
     insert into public.co_aspa_guest_bookings(order_id,email,referrer_id,referral_state)
       values(o.id,em,referrer,case when referrer is null then 'none' else 'pending' end);
   end if;
   return result;
 elsif p_action='claim' then
   if p_actor is null then raise exception 'Entre na sua conta';end if;
   if exists(select 1 from public.co_aspa_guest_bookings gb join public.co_aspa_orders b on b.id=gb.order_id where gb.email=em and gb.state='pending' and b.payment_state='paid' and b.state<>'cancelled') then
     perform pg_advisory_xact_lock(hashtextextended('co_aspa_agenda_v1',0));
     insert into public.co_aspa_club_members(user_id) values(p_actor) on conflict(user_id) do nothing;
     for r in select gb.*,b.created_at order_created,b.paid_at,b.phone,b.plate
       from public.co_aspa_guest_bookings gb join public.co_aspa_orders b on b.id=gb.order_id
       where gb.email=em and gb.state='pending' and b.payment_state='paid' and b.state<>'cancelled'
       order by b.paid_at,b.id loop
       select member_id into attached from public.co_aspa_club_orders where order_id=r.order_id;
       if attached is not null and attached<>p_actor then
         update public.co_aspa_guest_bookings set state='conflict',referral_state='ineligible' where order_id=r.order_id;
         continue;
       end if;
       insert into public.co_aspa_club_orders(order_id,member_id) values(r.order_id,p_actor) on conflict(order_id) do nothing;
       rs:=case when r.referral_state='none' then 'none' else 'ineligible' end;
       if r.referrer_id is not null and r.referrer_id<>p_actor then
         select referrer_id into prior from public.co_aspa_club_attributions where referred_id=p_actor;
         if prior=r.referrer_id then
           rs:='attributed';
         elsif prior is null and public.co_aspa_club_can_refer(r.referrer_id)
           and not exists(select 1 from public.co_aspa_club_orders x join public.co_aspa_orders b on b.id=x.order_id where x.member_id=r.referrer_id and b.paid_at is not null and (b.phone=r.phone or b.plate=r.plate))
           and not exists(select 1 from public.co_aspa_orders b left join public.co_aspa_club_orders x on x.order_id=b.id left join public.co_aspa_guest_bookings gb on gb.order_id=b.id
             where b.id<>r.order_id and b.paid_at is not null and (b.paid_at,b.id)<(r.paid_at,r.order_id)
               and ((b.visits=4 and lower(btrim(b.service_title))='pacote mensal') or (b.visits=2 and lower(btrim(b.service_title))='pacote quinzenal'))
               and (x.member_id=p_actor or gb.email=em or b.phone=r.phone or (r.plate is not null and b.plate=r.plate))) then
           insert into public.co_aspa_club_attributions(referred_id,referrer_id,attributed_at) values(p_actor,r.referrer_id,r.order_created) on conflict(referred_id) do nothing;
           rs:='attributed';
         end if;
       end if;
       update public.co_aspa_guest_bookings set state='linked',linked_member_id=p_actor,claimed_at=now(),referral_state=rs where order_id=r.order_id;
       claimed:=claimed+1;
     end loop;
   end if;
   return jsonb_build_object('claimed',claimed,
     'pending_confirmation',(select count(*) from public.co_aspa_guest_bookings gb join public.co_aspa_orders b on b.id=gb.order_id where gb.referrer_id=p_actor and gb.state='pending' and b.payment_state='paid' and b.state<>'cancelled'),
     'pending_payment',(select count(*) from public.co_aspa_guest_bookings gb join public.co_aspa_orders b on b.id=gb.order_id where gb.referrer_id=p_actor and gb.state='pending' and b.payment_state='pending' and b.state='hold' and b.hold_expires>now()));
 else raise exception 'Operação inválida';
 end if;
end;
$$;
revoke all on function public.co_aspa_guest_booking(text,jsonb,uuid) from public,anon,authenticated;
grant execute on function public.co_aspa_guest_booking(text,jsonb,uuid) to service_role;
