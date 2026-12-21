-- Man-of-the-match boost. Local stack only, after all migrations:
--   supabase db reset
--   psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
--     -v ON_ERROR_STOP=1 -f supabase/tests/match_award_boost_test.sql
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

-- One finished match in the group, won by `winner` with the only ballot, and
-- announced the way the minute job announces it. Returns the event (the poll).
create or replace function pg_temp.award(ws uuid, creator uuid, winner uuid) returns uuid
language plpgsql as $$
declare
  ev uuid := gen_random_uuid();
  seat uuid := gen_random_uuid();
begin
  insert into public.events (id, workspace_id, creator_id, name, start_date, end_date, published_at)
  values (ev, ws, creator, 'مباراة الاختبار', now() - interval '3 hours',
          now() - interval '2 hours', now() - interval '1 day');
  insert into public.match_award_polls (event_id, opened_at, closes_at)
  values (ev, now() - interval '2 hours', now() - interval '1 hour');
  insert into public.match_award_candidates (event_id, participant_id, user_id, name, ordinal)
  values (ev, seat, winner, 'الفائز', 1);
  insert into public.match_award_voters (event_id, user_id) values (ev, creator);
  insert into public.match_award_votes (event_id, user_id, participant_id) values (ev, creator, seat);
  perform public.announce_match_award(ev);
  return ev;
end;
$$;

-- The owner rates a football player the same number on all six, so his
-- overall is that number in any position.
create or replace function pg_temp.rate(ws uuid, player uuid, score int) returns void
language plpgsql as $$
begin
  perform public.submit_player_rating(ws, player, score::smallint, score::smallint, score::smallint,
    score::smallint, score::smallint, score::smallint);
end;
$$;

create or replace function pg_temp.overall(ws uuid, player uuid) returns int
language sql as $$
  select (public.get_player_rating(ws, player) #>> '{average,overall}')::int;
$$;

insert into auth.users (id, email)
select ('52190000-0000-0000-0000-' || lpad(i::text, 12, '0'))::uuid, 'boost' || i || '@test.local'
from generate_series(1, 14) i;
insert into public.users (user_id, name, postion)
select id, 'لاعب تجربة', 'وسط' from auth.users where email like 'boost%@test.local';

do $$
declare
  owner uuid := '52190000-0000-0000-0000-000000000001';
  chain_a uuid := '52190000-0000-0000-0000-000000000002';
  chain_b uuid := '52190000-0000-0000-0000-000000000003';
  chain_c uuid := '52190000-0000-0000-0000-000000000004';
  dropped uuid := '52190000-0000-0000-0000-000000000005';
  top uuid := '52190000-0000-0000-0000-000000000006';
  mixed uuid := '52190000-0000-0000-0000-000000000007';
  unrated uuid := '52190000-0000-0000-0000-000000000008';
  b78 uuid := '52190000-0000-0000-0000-000000000009';
  b79 uuid := '52190000-0000-0000-0000-000000000010';
  b88 uuid := '52190000-0000-0000-0000-000000000011';
  b89 uuid := '52190000-0000-0000-0000-000000000012';
  setter uuid := '52190000-0000-0000-0000-000000000013';
  member uuid := '52190000-0000-0000-0000-000000000014';
  ws uuid;
  other_ws uuid;
  volley_ws uuid;
  ev uuid;
  r json;
  a jsonb;
  expected int[];
  i int;
begin
  -- -----------------------------------------------------------------------
  -- The tier, on its own.
  -- -----------------------------------------------------------------------
  perform pg_temp.check(public.match_award_boost_tier(0) = 4, 'tier: 0 is +4');
  perform pg_temp.check(public.match_award_boost_tier(78) = 4, 'tier: 78 is +4');
  perform pg_temp.check(public.match_award_boost_tier(79) = 2, 'tier: 79 is +2');
  perform pg_temp.check(public.match_award_boost_tier(88) = 2, 'tier: 88 is +2');
  perform pg_temp.check(public.match_award_boost_tier(89) = 1, 'tier: 89 is +1');
  perform pg_temp.check(public.match_award_boost_tier(99) = 1, 'tier: 99 is +1');
  perform pg_temp.check(public.match_award_boosted(97, 4) = 99, 'boosted: capped at 99');
  perform pg_temp.check(public.match_award_boosted(100, 0) = 100, 'boosted: no bonus leaves 100 alone');
  perform pg_temp.check(public.match_award_boosted(100, 3) = 100, 'boosted: never lowers a value');
  perform pg_temp.check(public.match_award_boosted(81.5, 2) = 84, 'boosted: rounds first, as the RPC did');

  perform pg_temp.set_auth(owner);
  ws := (public.create_workspace('كورة الثلاثاء', 'soccer'::public.sport)->>'id')::uuid;
  other_ws := (public.create_workspace('كورة الجمعة', 'soccer'::public.sport)->>'id')::uuid;
  insert into public.workspace_members (workspace_id, user_id)
  select ws, id from auth.users where email like 'boost%@test.local' and id <> owner;
  insert into public.workspace_members (workspace_id, user_id) values (other_ws, chain_a);

  -- -----------------------------------------------------------------------
  -- Boundaries, through the real announcement.
  -- -----------------------------------------------------------------------
  perform pg_temp.rate(ws, b78, 78);
  perform pg_temp.rate(ws, b79, 79);
  perform pg_temp.rate(ws, b88, 88);
  perform pg_temp.rate(ws, b89, 89);
  perform pg_temp.award(ws, owner, b78);
  perform pg_temp.award(ws, owner, b79);
  perform pg_temp.award(ws, owner, b88);
  perform pg_temp.award(ws, owner, b89);
  perform pg_temp.check(pg_temp.overall(ws, b78) = 82, '78 -> 82');
  perform pg_temp.check(pg_temp.overall(ws, b79) = 81, '79 -> 81');
  perform pg_temp.check(pg_temp.overall(ws, b88) = 90, '88 -> 90');
  perform pg_temp.check(pg_temp.overall(ws, b89) = 90, '89 -> 90');

  -- -----------------------------------------------------------------------
  -- Stacking chains: each award tiers on the boosted overall.
  -- -----------------------------------------------------------------------
  perform pg_temp.rate(ws, chain_a, 82);
  expected := array[84, 86, 88, 90, 91];
  for i in 1 .. array_length(expected, 1) loop
    ev := pg_temp.award(ws, owner, chain_a);
    perform pg_temp.check(pg_temp.overall(ws, chain_a) = expected[i],
      format('82 chain, award %s: expected %s, got %s', i, expected[i], pg_temp.overall(ws, chain_a)));
  end loop;
  r := public.get_player_rating(ws, chain_a);
  -- +9 in all: every attribute moved by the same amount as the overall.
  perform pg_temp.check((r #>> '{average,pace}')::int = 91 and (r #>> '{average,awareness}')::int = 91,
    'the bonus is on every attribute');
  perform pg_temp.check(public.match_award_bonus(ws, chain_a, 'soccer') = 9, 'bonuses are stored cumulatively');
  perform pg_temp.check((select count(*) from public.match_award_boosts where user_id = chain_a) = 5,
    'one row per award');
  perform pg_temp.check((select bonus = 1 and overall_before = 90 and overall_after = 91
    from public.match_award_boosts where event_id = ev), 'the last award row: 90 -> 91, +1');
  -- The award is a movement the indicator shows.
  perform pg_temp.check((r #>> '{trend,previous_overall}')::int = 90
    and (r #>> '{trend,current_overall}')::int = 91, 'the change indicator shows the award');
  perform pg_temp.check((r ->> 'ratings_count')::int = 1, 'an award is not a rating');

  perform pg_temp.rate(ws, chain_b, 70);
  expected := array[74, 78, 82, 84];
  for i in 1 .. array_length(expected, 1) loop
    perform pg_temp.award(ws, owner, chain_b);
    perform pg_temp.check(pg_temp.overall(ws, chain_b) = expected[i],
      format('70 chain, award %s: expected %s, got %s', i, expected[i], pg_temp.overall(ws, chain_b)));
  end loop;

  perform pg_temp.rate(ws, chain_c, 88);
  expected := array[90, 91];
  for i in 1 .. array_length(expected, 1) loop
    perform pg_temp.award(ws, owner, chain_c);
    perform pg_temp.check(pg_temp.overall(ws, chain_c) = expected[i],
      format('88 chain, award %s: expected %s, got %s', i, expected[i], pg_temp.overall(ws, chain_c)));
  end loop;

  -- -----------------------------------------------------------------------
  -- Peer ratings keep moving the base under the bonus.
  -- -----------------------------------------------------------------------
  perform pg_temp.rate(ws, chain_c, 80);
  perform pg_temp.check(pg_temp.overall(ws, chain_c) = 83, 'base 80 + bonus 3 = 83');
  r := public.get_player_rating(ws, chain_c);
  perform pg_temp.check((r #>> '{trend,previous_overall}')::int = 91
    and (r #>> '{trend,current_overall}')::int = 83, 'the indicator compares displayed overalls');
  perform pg_temp.check((r #>> '{mine,overall}')::int = 80, 'my own rating is shown as I gave it');

  -- -----------------------------------------------------------------------
  -- A new award beats the last award's card, even after a drop.
  -- -----------------------------------------------------------------------
  perform pg_temp.rate(ws, dropped, 82);
  perform pg_temp.award(ws, owner, dropped);
  perform pg_temp.check(pg_temp.overall(ws, dropped) = 84, 'first award 82 -> 84');
  perform pg_temp.rate(ws, dropped, 70);
  perform pg_temp.check(pg_temp.overall(ws, dropped) = 72, 'base fell to 70, shown 72');
  ev := pg_temp.award(ws, owner, dropped);
  -- 72 tiers +4 = 76, short of 84 + 1, so this award is +13.
  perform pg_temp.check(pg_temp.overall(ws, dropped) = 85, 'second award lands on last card + 1');
  perform pg_temp.check((select bonus = 13 and overall_before = 72 and overall_after = 85
    from public.match_award_boosts where event_id = ev), 'the grown bonus is stored on the award');
  r := public.get_player_rating(ws, dropped);
  perform pg_temp.check((r #>> '{average,stamina}')::int = 85, 'the grown bonus is on every attribute too');

  -- -----------------------------------------------------------------------
  -- Clamping at 99.
  -- -----------------------------------------------------------------------
  perform pg_temp.rate(ws, top, 97);
  perform pg_temp.award(ws, owner, top);
  perform pg_temp.check(pg_temp.overall(ws, top) = 98, '97 -> 98');
  perform pg_temp.award(ws, owner, top);
  perform pg_temp.check(pg_temp.overall(ws, top) = 99, '98 -> 99');
  ev := pg_temp.award(ws, owner, top);
  perform pg_temp.check(pg_temp.overall(ws, top) = 99, 'nothing past 99');
  perform pg_temp.check((select overall_before = 99 and overall_after = 99
    from public.match_award_boosts where event_id = ev), 'a 99 award is recorded at 99');
  r := public.get_player_rating(ws, top);
  perform pg_temp.check((r #>> '{average,pace}')::int = 99, 'attributes stop at 99');

  -- One attribute already high: it stops at 99 while the rest take the bonus.
  perform public.submit_player_rating(ws, mixed, 99::smallint, 90::smallint, 90::smallint,
    90::smallint, 90::smallint, 90::smallint);
  perform pg_temp.check(pg_temp.overall(ws, mixed) = 91, 'midfielder 99/90s overall is 91');
  perform pg_temp.award(ws, owner, mixed);
  r := public.get_player_rating(ws, mixed);
  perform pg_temp.check((r #>> '{average,overall}')::int = 92, '91 -> 92');
  perform pg_temp.check((r #>> '{average,pace}')::int = 99, 'pace 99 is clamped, not 100');
  perform pg_temp.check((r #>> '{average,passing}')::int = 91, 'passing 90 -> 91');

  -- -----------------------------------------------------------------------
  -- Idempotency: a retry, a second cron run, a second write of the winner.
  -- -----------------------------------------------------------------------
  ev := (select event_id from public.match_award_boosts where user_id = b78);
  perform public.record_match_award_boost(ev);
  perform public.announce_match_award(ev);
  perform public.enqueue_match_award_notifications();
  update public.match_award_polls set result_announced_at = now(),
    winner_participant_id = winner_participant_id where event_id = ev;
  perform pg_temp.check((select count(*) from public.match_award_boosts where user_id = b78) = 1,
    'one award, one row, whatever runs again');
  perform pg_temp.check(pg_temp.overall(ws, b78) = 82, 'and the bonus is not added twice');

  -- -----------------------------------------------------------------------
  -- No card, no boost: an unrated winner, a guest, a cancelled match.
  -- -----------------------------------------------------------------------
  ev := pg_temp.award(ws, owner, unrated);
  perform pg_temp.check(not exists (select 1 from public.match_award_boosts where event_id = ev),
    'nobody rated him: nothing to lift');
  perform pg_temp.check(public.get_player_rating(ws, unrated) -> 'average' is null
    or json_typeof(public.get_player_rating(ws, unrated) -> 'average') = 'null', 'still unrated');
  ev := pg_temp.award(ws, owner, null);
  perform pg_temp.check(not exists (select 1 from public.match_award_boosts where event_id = ev),
    'a guest won: no account to lift');

  -- -----------------------------------------------------------------------
  -- Per group: the bonus stays where it was won.
  -- -----------------------------------------------------------------------
  perform pg_temp.rate(other_ws, chain_a, 82);
  perform pg_temp.check(pg_temp.overall(other_ws, chain_a) = 82, 'another group sees his plain rating');

  -- -----------------------------------------------------------------------
  -- The walkout reads the winner's before and after, once revealed.
  -- -----------------------------------------------------------------------
  ev := (select event_id from public.match_award_boosts where user_id = b79);
  perform pg_temp.set_auth(member);
  a := public.get_match_award(ev);
  perform pg_temp.check(a ->> 'status' = 'closed', 'the result is revealed');
  perform pg_temp.check((a #>> '{winnerBoost,bonus}')::int = 2
    and (a #>> '{winnerBoost,overallBefore}')::int = 79
    and (a #>> '{winnerBoost,overallAfter}')::int = 81, 'winnerBoost carries before and after');
  perform pg_temp.check((select count(*) from jsonb_object_keys(a -> 'winnerBoost')) = 3,
    'winnerBoost names nobody');
  perform pg_temp.set_auth(owner);

  -- -----------------------------------------------------------------------
  -- Volleyball: its own six, its own bonus.
  -- -----------------------------------------------------------------------
  volley_ws := (public.create_workspace('طائرة الأربعاء', 'volleyball'::public.sport)->>'id')::uuid;
  insert into public.workspace_members (workspace_id, user_id) values (volley_ws, setter);
  insert into public.user_sports (user_id, sport, position) values (setter, 'volleyball', 'معدّ');
  r := public.submit_volleyball_rating(volley_ws, setter, 80::smallint, 80::smallint, 80::smallint,
    80::smallint, 80::smallint, 80::smallint);
  perform pg_temp.check((r #>> '{rating,average,overall}')::int = 80, 'volleyball base 80');
  ev := pg_temp.award(volley_ws, owner, setter);
  perform pg_temp.check((select sport = 'volleyball' and bonus = 2
    from public.match_award_boosts where event_id = ev), 'recorded for volleyball, +2');
  r := public.get_volleyball_rating(volley_ws, setter);
  perform pg_temp.check((r #>> '{average,overall}')::int = 82, 'volleyball 80 -> 82');
  perform pg_temp.check((r #>> '{average,setting}')::int = 82 and (r #>> '{average,receiving}')::int = 82
    and (r #>> '{average,awareness}')::int = 82, 'every volleyball attribute carries the bonus');
  perform pg_temp.check((r #>> '{trend,current_overall}')::int = 82, 'volleyball indicator shows the award');
  perform pg_temp.check(public.match_award_bonus(volley_ws, setter, 'soccer') = 0,
    'a volleyball award is not a football one');
  perform pg_temp.award(volley_ws, owner, setter);
  perform pg_temp.check((public.get_volleyball_rating(volley_ws, setter) #>> '{average,overall}')::int = 84,
    'volleyball stacks: 82 -> 84');

  -- -----------------------------------------------------------------------
  -- Locked down like the rest.
  -- -----------------------------------------------------------------------
  perform pg_temp.check(not has_table_privilege('authenticated', 'public.match_award_boosts', 'select'),
    'the table is RPC-only');
  perform pg_temp.check(not has_function_privilege('authenticated', 'public.record_match_award_boost(uuid)', 'execute'),
    'nobody records an award by hand');
  perform pg_temp.check(not has_function_privilege('anon', 'public.match_award_bonus(uuid, uuid, public.sport)', 'execute'),
    'the bonus is not public');
end;
$$;

rollback;
