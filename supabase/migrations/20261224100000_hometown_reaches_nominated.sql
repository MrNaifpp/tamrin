-- A place added after the nomination still reaches the walkout.
--
-- match_award_candidate_hometown copies each player's place when he is
-- nominated. A player who had none then, and put it on his profile while the
-- vote ran or once he had won, stayed without one: no map in his walkout.
--
-- A candidate with no place now takes the first one its player saves. One
-- that already has a place keeps it, so a later edit still doesn't move a
-- past walkout. get_match_award is unchanged.

create or replace function public.fill_match_award_hometown()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  update public.match_award_candidates c
    set hometown_name = new.hometown_name, hometown_lat = new.hometown_lat,
        hometown_lng = new.hometown_lng, hometown_boundary = new.hometown_boundary,
        region_id = coalesce(c.region_id, new.hometown_region_id)
    where c.user_id = new.user_id and c.hometown_name is null;
  return null;
end $$;

revoke all on function public.fill_match_award_hometown() from public, anon, authenticated;

drop trigger if exists users_fill_match_award_hometown on public.users;
create trigger users_fill_match_award_hometown
  after update of hometown_name, hometown_lat, hometown_lng, hometown_boundary on public.users
  for each row
  when (new.hometown_name is not null and new.hometown_lat is not null and new.hometown_lng is not null)
  execute function public.fill_match_award_hometown();

-- The awards that already missed it.
update public.match_award_candidates c
  set hometown_name = u.hometown_name, hometown_lat = u.hometown_lat,
      hometown_lng = u.hometown_lng, hometown_boundary = u.hometown_boundary,
      region_id = coalesce(c.region_id, u.hometown_region_id)
  from public.users u
  where u.user_id = c.user_id and c.hometown_name is null
    and u.hometown_name is not null and u.hometown_lat is not null and u.hometown_lng is not null;
