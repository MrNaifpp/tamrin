-- Hometown borders. Local stack only, after all migrations:
--   supabase db reset
--   psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
--     -v ON_ERROR_STOP=1 -f supabase/tests/hometown_boundaries_test.sql
-- Rolls back every fixture.

begin;

create or replace function pg_temp.set_auth(uid uuid) returns void
language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', uid, 'role', 'authenticated')::text, true);
end;
$$;
create or replace function pg_temp.check(ok boolean, message text) returns void
language plpgsql as $$
begin if ok is distinct from true then raise exception 'FAIL: %', message; end if; end;
$$;
create or replace function pg_temp.denied(statement text) returns void
language plpgsql as $$
begin
  begin execute statement;
  exception when others then return;
  end;
  raise exception 'FAIL: accepted: %', statement;
end;
$$;

insert into auth.users (id, email)
select ('52191100-0000-0000-0000-' || lpad(i::text, 12, '0'))::uuid, 'border' || i || '@test.local'
from generate_series(1, 3) i;
insert into public.users (user_id, name, postion)
select id, 'لاعب تجربة', 'وسط' from auth.users where email like 'border%@test.local';

do $$
declare
  owner uuid := '52191100-0000-0000-0000-000000000001';
  winner uuid := '52191100-0000-0000-0000-000000000002';
  other uuid := '52191100-0000-0000-0000-000000000003';
  border jsonb := '{"kind":"village","name":"ذو عين","polygons":[[[[41.44,19.93],[41.45,19.93],[41.45,19.94],[41.44,19.93]]]]}';
  ws uuid;
  ev uuid := gen_random_uuid();
  seat uuid := gen_random_uuid();
  seat2 uuid := gen_random_uuid();
  a jsonb;
  w jsonb;
begin
  -- The shape and the size are checked on the row itself.
  perform pg_temp.denied(format(
    'update public.users set hometown_boundary = %L where user_id = %L', '[1,2]', winner));
  perform pg_temp.denied(format(
    'update public.users set hometown_boundary = %L where user_id = %L', '{"kind":"village"}', winner));
  perform pg_temp.denied(format(
    'update public.users set hometown_boundary = %L where user_id = %L',
    jsonb_build_object('kind', 'village', 'name', 'x',
      'polygons', jsonb_build_array(jsonb_build_array(
        (select jsonb_agg(jsonb_build_array(41.123456789 + i, 19.123456789)) from generate_series(1, 4000) i)))),
    winner));

  update public.users set hometown_name = 'ذي عين', hometown_lat = 19.9297, hometown_lng = 41.4419,
    hometown_region_id = 'sa-11', hometown_boundary = border where user_id = winner;
  update public.users set hometown_name = 'الرس', hometown_lat = 25.869, hometown_lng = 43.497,
    hometown_boundary = border where user_id = other;

  perform pg_temp.set_auth(owner);
  ws := (public.create_workspace('كورة الحدود', 'soccer'::public.sport)->>'id')::uuid;
  insert into public.workspace_members (workspace_id, user_id) values (ws, winner), (ws, other);

  insert into public.events (id, workspace_id, creator_id, name, start_date, end_date, published_at)
  values (ev, ws, owner, 'مباراة الحدود', now() - interval '3 hours',
          now() - interval '2 hours', now() - interval '1 day');
  insert into public.match_award_polls (event_id, opened_at, closes_at)
  values (ev, now() - interval '2 hours', now() + interval '1 hour');
  insert into public.match_award_candidates (event_id, participant_id, user_id, name, ordinal)
  values (ev, seat, winner, 'الفائز', 1), (ev, seat2, other, 'الثاني', 2);
  insert into public.match_award_voters (event_id, user_id) values (ev, owner);

  -- The trigger copies the border with the rest of the place.
  perform pg_temp.check((select hometown_boundary = border from public.match_award_candidates
    where event_id = ev and participant_id = seat), 'the candidate keeps the border');

  -- A later edit doesn't move a past walkout.
  update public.users set hometown_boundary = null where user_id = winner;
  perform pg_temp.check((select hometown_boundary = border from public.match_award_candidates
    where event_id = ev and participant_id = seat), 'the copy outlives the profile edit');

  -- While the vote is open nobody gets a border.
  a := public.get_match_award(ev);
  perform pg_temp.check(a #> '{players,0,hometown,boundary}' = 'null'::jsonb, 'no border before the result');
  perform pg_temp.check(a #>> '{players,0,hometown,name}' = 'ذي عين', 'the place itself is there');

  -- Revealed: the winner's walkout gets his border, nobody else's travels.
  update public.match_award_polls set closes_at = now() - interval '1 minute' where event_id = ev;
  insert into public.match_award_votes (event_id, user_id, participant_id) values (ev, owner, seat);
  perform public.announce_match_award(ev);
  a := public.get_match_award(ev);
  perform pg_temp.check(a ->> 'status' = 'closed', 'the result is revealed');
  select x into w from jsonb_array_elements(a -> 'players') x where x ->> 'id' = seat::text;
  perform pg_temp.check(w #> '{hometown,boundary}' = border, 'the winner carries his border');
  select x into w from jsonb_array_elements(a -> 'players') x where x ->> 'id' = seat2::text;
  perform pg_temp.check(w #> '{hometown,boundary}' = 'null'::jsonb, 'the runner-up does not');

  -- 20261224100000: a player nominated without a place gets the one he saves
  -- afterwards, even once the result is out; a second edit doesn't move it.
  update public.match_award_candidates set hometown_name = null, hometown_lat = null,
    hometown_lng = null, hometown_boundary = null, region_id = null
    where event_id = ev and participant_id = seat;
  update public.users set hometown_name = 'ذي عين', hometown_boundary = border where user_id = winner;
  a := public.get_match_award(ev);
  select x into w from jsonb_array_elements(a -> 'players') x where x ->> 'id' = seat::text;
  perform pg_temp.check(w #>> '{hometown,name}' = 'ذي عين', 'a late place reaches the walkout');
  perform pg_temp.check(w #> '{hometown,boundary}' = border, 'and its border with it');
  perform pg_temp.check(w ->> 'regionId' = 'sa-11', 'and its region');
  update public.users set hometown_name = 'الرس' where user_id = winner;
  perform pg_temp.check((select hometown_name = 'ذي عين' from public.match_award_candidates
    where event_id = ev and participant_id = seat), 'a later edit does not move it');
end $$;

rollback;
