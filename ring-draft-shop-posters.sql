begin;

create or replace function public.ring_draft_rewards(action text default 'get', item text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  viewer uuid := auth.uid();
  price integer;
  balance integer;
  account_profile ring_draft.profiles%rowtype;
  owned_posters text[];
  shop_posters constant text[] := array[
    'shop-poster-dx-suck-it',
    'shop-poster-kane',
    'shop-poster-hulk-hogan',
    'shop-poster-mnm',
    'shop-poster-undertaker',
    'shop-poster-d-generation-x',
    'shop-poster-swanton-bomb'
  ];
  poster_price constant integer := 100;
begin
  perform ring_draft.finalize_seasons();
  select * into account_profile from ring_draft.profiles p where p.id=viewer for update;
  if not found then raise exception 'Sign in to manage rewards'; end if;
  insert into ring_draft.credit_entries(profile_id,entry_key,amount) values (viewer,'welcome',10) on conflict do nothing;
  select coalesce(sum(e.amount),0)::integer into balance from ring_draft.credit_entries e where e.profile_id=viewer;
  owned_posters := ring_draft.debut_posters(viewer);
  if ring_draft.earned_brothers_poster(viewer) then
    owned_posters := array_append(owned_posters,'brothers');
  end if;

  owned_posters := owned_posters || array(
    select substr(e.entry_key,5) from ring_draft.credit_entries e
    where e.profile_id=viewer and substr(e.entry_key,5)=any(shop_posters)
      and e.entry_key like 'buy:%'
    order by e.entry_key
  );

  if action = 'buy' then
    price := case when item=any(shop_posters) then poster_price else case item when 'spotlights' then 30 when 'championship' then 60 when 'cage' then 90 end end;
    if price is null then raise exception 'This item is unavailable in the shop'; end if;
    if not exists(select 1 from ring_draft.credit_entries e where e.profile_id=viewer and e.entry_key='buy:' || item) then
      if balance < price then raise exception 'Not enough Ring Credits'; end if;
      insert into ring_draft.credit_entries(profile_id,entry_key,amount) values (viewer,'buy:' || item,-price);
      balance := balance-price;
      if item=any(shop_posters) then
        owned_posters := array_append(owned_posters,item);
      end if;
    end if;
  elsif action = 'banner' then
    if item is not null and not exists(select 1 from ring_draft.credit_entries e where e.profile_id=viewer and e.entry_key='buy:' || item and item in ('spotlights','championship','cage'))
       and not exists(select 1 from ring_draft.season_podium p where p.profile_id=viewer and item='podium:' || p.season) then
      raise exception 'Earn this banner first';
    end if;
    update ring_draft.profiles set equipped_banner=item where id=viewer;
  elsif action = 'title' then
    if item is not null and not exists(select 1 from ring_draft.reward_titles(viewer) t where t.id=item)
      then raise exception 'Earn this title first'; end if;
    update ring_draft.profiles set equipped_title=item where id=viewer;
  elsif action = 'poster' then
    if item is not null and not (item=any(owned_posters)) then raise exception 'Earn this poster first'; end if;
    update ring_draft.profiles set equipped_poster=item where id=viewer;
  elsif action <> 'get' then raise exception 'Unknown rewards action';
  end if;

  return jsonb_build_object('balance',balance,
    'owned',coalesce((select jsonb_agg(substr(e.entry_key,5)) from ring_draft.credit_entries e
      where e.profile_id=viewer and e.entry_key like 'buy:%'),'[]'),
    'posters',owned_posters,
    'poster_shop',(select jsonb_object_agg(product,poster_price) from unnest(shop_posters) as catalog(product)),
    'profile',ring_draft.reward_public(viewer),
    'titles',coalesce((select jsonb_agg(to_jsonb(t) order by t.label) from ring_draft.reward_titles(viewer) t),'[]'));
end $$;

commit;
