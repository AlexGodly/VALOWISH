-- VALOWISH 27.1: listing slots come 10 at a time (10,000 WishCoins each).
create or replace function public.vw_market_add_slots()
returns integer language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null then raise exception 'Log in to buy more listing slots'; end if;
  insert into public.vw_market_slots (user_id, extra) values (auth.uid(), 10)
  on conflict (user_id) do update set extra = least(public.vw_market_slots.extra + 10, 100000);
  return public.vw_market_cap();
end;
$$;
revoke all on function public.vw_market_add_slots() from public, anon;
grant execute on function public.vw_market_add_slots() to authenticated;
