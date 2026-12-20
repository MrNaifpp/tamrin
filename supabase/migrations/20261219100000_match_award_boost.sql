-- Man of the match lifts the winner's card, like an in-form card.
--
-- When a poll's winner is announced, the winner gets a permanent bonus on
-- every one of his six attributes, in the group where he won and for the sport
-- that group plays. Ratings stay keyed as they are, per (workspace, player),
-- and a workspace has one sport, so a boost is keyed (workspace, player,
-- sport) and found by the rating RPCs of that sport.
--
-- The rule, decided by the product owner:
--
--   * The bonus is tiered by his displayed overall just before the award
--     (peer average plus every bonus he already has):
--         overall <= 78  -> +4
--         79 .. 88       -> +2
--         >= 89          -> +1
--   * The same bonus goes on all six attributes. The position weights sum to
--     1, so the overall rises by exactly the bonus. Nothing is pushed past 99
--     (a value already above 99 is left where it is, never lowered).
--   * Bonuses stack: each award is tiered on the already boosted overall, and
--     the bonuses add up.
--   * A new award always shows higher than the card of his last award: if
--     peer ratings have pulled his base down since, this award's bonus grows
--     until the new overall is at least (last award's overall + 1), capped at
--     99. It is still one amount on every attribute.
--   * Peer ratings keep moving the base; the bonus rides on top of it.
--
-- Where it is recorded: record_match_award_boost(event_id), from a trigger on
-- match_award_polls when announce_match_award writes the winner. One row per
-- poll (polls are keyed by event_id), so a retry or a second cron run records
-- nothing new. A winner nobody has rated yet, a guest, a cancelled match or a
-- group without ratings gets no row: there is no card to lift.
--
-- Where it is applied, the only RPCs that return a player's average:
-- get_player_rating, get_volleyball_rating, and through them
-- submit_player_rating / submit_volleyball_rating. The change indicator
-- (player_rating_changes) now records the displayed overall, bonus included,
-- and the award itself is recorded there as a movement. get_match_award
-- carries the winner's before and after for the walkout.
--
-- Privacy is unchanged: the bonus is not a rating. Every member could already
-- read the displayed overall before and after the award; no rater id, and
-- nothing about a single rating, is added to any payload.
--
-- Bodies re-issued whole are those of 20261001110000_player_rating_changes.sql,
-- 20261017100000_volleyball_ratings.sql and 20261215100000_player_hometowns.sql
-- with only the marked additions.

-- ===========================================================================
-- 1. The awards
-- ===========================================================================

create table if not exists public.match_award_boosts (
  -- The poll. match_award_polls is keyed by its event. Not a foreign key on
  -- purpose: the boost is permanent, and deleting the match later must not
  -- take it back.
  event_id uuid primary key,
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  sport public.sport not null,
  -- Added to each of the six attributes by this award.
  bonus smallint not null check (bonus between 1 and 99),
  -- The displayed overall just before this award, and just after it.
  overall_before integer not null check (overall_before between 0 and 100),
  overall_after integer not null check (overall_after between 0 and 100),
  -- clock_timestamp: "his last award" is ordered by this, and two awards can
  -- land in one transaction.
  created_at timestamptz not null default clock_timestamp(),
  check (overall_after >= overall_before)
);

create index if not exists match_award_boosts_player
  on public.match_award_boosts (workspace_id, user_id, sport, created_at desc);

alter table public.match_award_boosts enable row level security;
revoke all on public.match_award_boosts from public, anon, authenticated;

-- ===========================================================================
-- 2. Helpers
-- ===========================================================================

-- The tier, on the displayed overall before the award.
create or replace function public.match_award_boost_tier(p_overall integer)
returns integer
language sql
immutable
set search_path = public
as $$
  select case
    when p_overall <= 78 then 4
    when p_overall <= 88 then 2
    else 1
  end;
$$;

-- One displayed number (an attribute average or the overall) with the bonus
-- on top. Rounded first, as the RPCs always rounded it. Never past 99, and
-- never below what the ratings alone give: with no bonus this is the plain
-- rounded value, so a player who never won reads exactly as before.
create or replace function public.match_award_boosted(p_value numeric, p_bonus integer)
returns integer
language sql
immutable
set search_path = public
as $$
  select case when p_value is null then null else
    greatest(round(p_value), least(99, round(p_value) + coalesce(p_bonus, 0)))::integer
  end;
$$;

-- Everything he has won in this group, for this sport.
create or replace function public.match_award_bonus(
  p_workspace_id uuid,
  p_user_id uuid,
  p_sport public.sport
)
returns integer
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(sum(bonus), 0)::integer
  from public.match_award_boosts
  where workspace_id = p_workspace_id and user_id = p_user_id and sport = p_sport;
$$;

-- The peer average overall alone, the way the rating RPCs compute it. Null
-- when nobody has rated him in this group.
create or replace function public.rating_base_overall(
  p_workspace_id uuid,
  p_user_id uuid,
  p_sport public.sport
)
returns integer
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_position text;
begin
  if p_sport = 'soccer' then
    select usr.postion into v_position from public.users usr where usr.user_id = p_user_id;
    return (
      select round(avg(public.player_rating_overall(
        v_position, pace, passing, shooting, stamina, defending, awareness
      )))::integer
      from public.player_ratings
      where workspace_id = p_workspace_id and ratee_id = p_user_id
    );
  elsif p_sport = 'volleyball' then
    v_position := public.volleyball_position(p_user_id);
    return (
      select round(avg(public.volleyball_rating_overall(
        v_position, receiving, setting, attacking, blocking, serving, awareness
      )))::integer
      from public.volleyball_ratings
      where workspace_id = p_workspace_id and ratee_id = p_user_id
    );
  end if;
  return null;
end;
$$;

-- ===========================================================================
-- 3. Recording an award
-- ===========================================================================

create or replace function public.record_match_award_boost(p_event_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_event public.events;
  v_user uuid;
  v_sport public.sport;
  v_base integer;
  v_earned integer;
  v_before integer;
  v_bonus integer;
  v_last integer;
  v_required integer;
  v_after integer;
  v_recorded boolean;
  v_position text;
begin
  if exists (select 1 from public.match_award_boosts where event_id = p_event_id) then
    return;
  end if;

  select c.user_id into v_user
  from public.match_award_polls p
  join public.match_award_candidates c
    on c.event_id = p.event_id and c.participant_id = p.winner_participant_id
  where p.event_id = p_event_id and p.result_announced_at is not null;
  -- No winner, or a guest won: no account, no card.
  if v_user is null then
    return;
  end if;

  select * into v_event from public.events where id = p_event_id;
  if v_event.id is null or v_event.cancelled_at is not null
     or not public.is_workspace_member(v_event.workspace_id, v_user) then
    return;
  end if;
  select sport into v_sport from public.workspaces where id = v_event.workspace_id;
  if v_sport is null or v_sport not in ('soccer', 'volleyball') then
    return;
  end if;

  -- The same lock both submit RPCs take for this player, so a rating written
  -- at the same moment is either wholly before the award or wholly after it.
  perform pg_advisory_xact_lock(
    hashtextextended(v_event.workspace_id::text || ':' || v_user::text, 917));
  if exists (select 1 from public.match_award_boosts where event_id = p_event_id) then
    return;
  end if;

  v_base := public.rating_base_overall(v_event.workspace_id, v_user, v_sport);
  -- Nobody has rated him here yet: there is no displayed overall to tier on.
  if v_base is null then
    return;
  end if;
  v_earned := public.match_award_bonus(v_event.workspace_id, v_user, v_sport);
  v_before := public.match_award_boosted(v_base, v_earned);
  v_bonus := public.match_award_boost_tier(v_before);

  -- Higher than his last man-of-the-match card, whatever the ratings did since.
  select overall_after into v_last
  from public.match_award_boosts
  where workspace_id = v_event.workspace_id and user_id = v_user and sport = v_sport
  order by created_at desc
  limit 1;
  if v_last is not null then
    v_required := least(99, v_last + 1);
    if v_base + v_earned + v_bonus < v_required then
      v_bonus := v_required - (v_base + v_earned);
    end if;
  end if;
  v_after := public.match_award_boosted(v_base, v_earned + v_bonus);

  insert into public.match_award_boosts
    (event_id, workspace_id, user_id, sport, bonus, overall_before, overall_after)
  values
    (p_event_id, v_event.workspace_id, v_user, v_sport, v_bonus, v_before, v_after)
  on conflict (event_id) do nothing
  returning true into v_recorded;

  -- The award is a movement of his displayed overall, and the change
  -- indicator shows it like any other.
  if v_recorded and v_after <> v_before then
    v_position := case v_sport
      when 'soccer' then coalesce((select postion from public.users where user_id = v_user), '')
      else public.volleyball_position(v_user)
    end;
    insert into public.player_rating_changes
      (workspace_id, ratee_id, position, previous_overall, current_overall, changed_at)
    values (v_event.workspace_id, v_user, v_position, v_before, v_after, clock_timestamp())
    on conflict (workspace_id, ratee_id) do update
    set position = excluded.position,
        previous_overall = excluded.previous_overall,
        current_overall = excluded.current_overall,
        changed_at = excluded.changed_at;
  end if;
end;
$$;

-- announce_match_award writes the winner and the announcement together, once
-- per poll. Hooking the write rather than the function leaves announce as it
-- is and catches every path that announces.
create or replace function public.match_award_boost_on_announce()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  perform public.record_match_award_boost(new.event_id);
  return null;
end;
$$;

drop trigger if exists match_award_boost_on_announce on public.match_award_polls;
create trigger match_award_boost_on_announce
  after update of winner_participant_id, result_announced_at on public.match_award_polls
  for each row
  when (new.winner_participant_id is not null and new.result_announced_at is not null)
  execute function public.match_award_boost_on_announce();

revoke execute on function
  public.match_award_boost_tier(integer),
  public.match_award_boosted(numeric, integer),
  public.match_award_bonus(uuid, uuid, public.sport),
  public.rating_base_overall(uuid, uuid, public.sport),
  public.record_match_award_boost(uuid),
  public.match_award_boost_on_announce()
  from public, anon, authenticated;

-- ===========================================================================
-- 4. Football ratings, with the bonus
-- ===========================================================================

create or replace function public.get_player_rating(
  p_workspace_id uuid,
  p_user_id uuid
)
returns json
language plpgsql
security definer
set search_path = public
stable
as $$
declare
  v_uid uuid := auth.uid();
  v_position text;
  v_mine public.player_ratings;
  v_count integer;
  v_avg record;
  -- added: man-of-the-match bonus, and the overall shown with it.
  v_bonus integer;
  v_overall integer;
begin
  if v_uid is null then raise exception 'Not authenticated'; end if;
  if not public.is_workspace_member(p_workspace_id, v_uid) then
    raise exception 'Not a workspace member';
  end if;
  if not public.is_workspace_member(p_workspace_id, p_user_id) then
    raise exception 'Player is not a workspace member';
  end if;

  select usr.postion into v_position
  from public.users usr
  where usr.user_id = p_user_id;

  select * into v_mine
  from public.player_ratings
  where workspace_id = p_workspace_id
    and rater_id = v_uid
    and ratee_id = p_user_id;

  select count(*) into v_count
  from public.player_ratings
  where workspace_id = p_workspace_id and ratee_id = p_user_id;

  if v_count = 0 then
    return json_build_object(
      'position', coalesce(v_position, ''),
      'has_rated', false,
      'ratings_count', 0,
      'mine', null,
      'average', null
    );
  end if;

  select
    avg(pace) as pace,
    avg(passing) as passing,
    avg(shooting) as shooting,
    avg(stamina) as stamina,
    avg(defending) as defending,
    avg(awareness) as awareness,
    round(avg(public.player_rating_overall(
      v_position, pace, passing, shooting, stamina, defending, awareness
    )))::integer as overall
  into v_avg
  from public.player_ratings
  where workspace_id = p_workspace_id and ratee_id = p_user_id;

  -- added
  v_bonus := public.match_award_bonus(p_workspace_id, p_user_id, 'soccer');
  v_overall := public.match_award_boosted(v_avg.overall, v_bonus);

  return json_build_object(
    'position', coalesce(v_position, ''),
    'has_rated', v_mine.ratee_id is not null,
    'ratings_count', v_count,
    -- The caller's own rating, as he gave it. Not the player's card.
    'mine', case when v_mine.ratee_id is null then null else json_build_object(
        'pace', v_mine.pace,
        'passing', v_mine.passing,
        'shooting', v_mine.shooting,
        'stamina', v_mine.stamina,
        'defending', v_mine.defending,
        'awareness', v_mine.awareness,
        'overall', public.player_rating_overall(
          v_position, v_mine.pace, v_mine.passing, v_mine.shooting,
          v_mine.stamina, v_mine.defending, v_mine.awareness
        ),
        'updated_at', v_mine.updated_at
      ) end,
    'trend', (
      select json_build_object(
        'previous_overall', change.previous_overall,
        'current_overall', change.current_overall,
        'delta', change.current_overall - change.previous_overall,
        'changed_at', change.changed_at
      )
      from public.player_rating_changes change
      where change.workspace_id = p_workspace_id and change.ratee_id = p_user_id
        and change.position = coalesce(v_position, '')
        -- changed: the indicator records the displayed overall, bonus included.
        and change.current_overall = v_overall
    ),
    -- changed: each average and the overall carry the bonus.
    'average', json_build_object(
      'pace', public.match_award_boosted(v_avg.pace, v_bonus),
      'passing', public.match_award_boosted(v_avg.passing, v_bonus),
      'shooting', public.match_award_boosted(v_avg.shooting, v_bonus),
      'stamina', public.match_award_boosted(v_avg.stamina, v_bonus),
      'defending', public.match_award_boosted(v_avg.defending, v_bonus),
      'awareness', public.match_award_boosted(v_avg.awareness, v_bonus),
      'overall', v_overall
    )
  );
end;
$$;

revoke execute on function public.get_player_rating(uuid, uuid) from public, anon;
grant execute on function public.get_player_rating(uuid, uuid) to authenticated;

create or replace function public.submit_player_rating(
  p_workspace_id uuid,
  p_user_id uuid,
  p_pace smallint,
  p_passing smallint,
  p_shooting smallint,
  p_stamina smallint,
  p_defending smallint,
  p_awareness smallint
)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_position text;
  v_before integer;
  v_after integer;
  -- added
  v_bonus integer;
begin
  if v_uid is null then raise exception 'Not authenticated'; end if;
  if not public.is_workspace_member(p_workspace_id, v_uid) then
    raise exception 'Not a workspace member';
  end if;
  if p_user_id = v_uid then
    return json_build_object('status', 'is_self');
  end if;
  if not public.is_workspace_member(p_workspace_id, p_user_id) then
    return json_build_object('status', 'not_a_member');
  end if;
  select usr.postion into v_position
  from public.users usr
  where usr.user_id = p_user_id for share;
  if coalesce(trim(v_position), '') not in ('حارس', 'دفاع', 'وسط', 'هجوم') then
    return json_build_object('status', 'position_required');
  end if;
  if num_nonnulls(p_pace, p_passing, p_shooting, p_stamina, p_defending, p_awareness) <> 6
     or least(p_pace, p_passing, p_shooting, p_stamina, p_defending, p_awareness) < 0
     or greatest(p_pace, p_passing, p_shooting, p_stamina, p_defending, p_awareness) > 100 then
    return json_build_object('status', 'out_of_range');
  end if;

  -- Serialize all raters of this player, not only edits by one rater.
  -- The aggregate before/after and its indicator commit together.
  perform pg_advisory_xact_lock(hashtextextended(p_workspace_id::text || ':' || p_user_id::text, 917));
  -- added: the indicator compares displayed overalls, bonus included.
  v_bonus := public.match_award_bonus(p_workspace_id, p_user_id, 'soccer');
  select public.match_award_boosted(round(avg(public.player_rating_overall(
    v_position, pace, passing, shooting, stamina, defending, awareness
  ))), v_bonus) into v_before
  from public.player_ratings where workspace_id = p_workspace_id and ratee_id = p_user_id;

  insert into public.player_ratings (
    workspace_id, rater_id, ratee_id,
    pace, passing, shooting, stamina, defending, awareness
  )
  values (
    p_workspace_id, v_uid, p_user_id,
    p_pace, p_passing, p_shooting, p_stamina, p_defending, p_awareness
  )
  on conflict (workspace_id, rater_id, ratee_id) do update
  set pace = excluded.pace,
      passing = excluded.passing,
      shooting = excluded.shooting,
      stamina = excluded.stamina,
      defending = excluded.defending,
      awareness = excluded.awareness,
      updated_at = now()
  where (player_ratings.pace, player_ratings.passing, player_ratings.shooting,
         player_ratings.stamina, player_ratings.defending, player_ratings.awareness)
    is distinct from
        (excluded.pace, excluded.passing, excluded.shooting,
         excluded.stamina, excluded.defending, excluded.awareness);

  select public.match_award_boosted(round(avg(public.player_rating_overall(
    v_position, pace, passing, shooting, stamina, defending, awareness
  ))), v_bonus) into v_after
  from public.player_ratings where workspace_id = p_workspace_id and ratee_id = p_user_id;

  -- First-ever rating creates a baseline, not an improvement from zero.
  -- No-ops and changes too small to move the displayed total keep the latest
  -- meaningful comparison instead of manufacturing a new trend.
  if v_before is not null and v_before <> v_after then
    insert into public.player_rating_changes
      (workspace_id, ratee_id, position, previous_overall, current_overall, changed_at)
    values (p_workspace_id, p_user_id, v_position, v_before, v_after, clock_timestamp())
    on conflict (workspace_id, ratee_id) do update
    set position = excluded.position,
        previous_overall = excluded.previous_overall,
        current_overall = excluded.current_overall,
        changed_at = excluded.changed_at;
  end if;

  -- Return the refreshed anonymous aggregate with the write, avoiding a second
  -- client round trip.
  return json_build_object(
    'status', 'saved',
    'rating', public.get_player_rating(p_workspace_id, p_user_id)
  );
end;
$$;

revoke execute on function public.submit_player_rating(
  uuid, uuid, smallint, smallint, smallint, smallint, smallint, smallint
) from public, anon;
grant execute on function public.submit_player_rating(
  uuid, uuid, smallint, smallint, smallint, smallint, smallint, smallint
) to authenticated;

-- ===========================================================================
-- 5. Volleyball ratings, with the bonus
-- ===========================================================================

create or replace function public.get_volleyball_rating(p_workspace_id uuid, p_user_id uuid)
returns json
language plpgsql
security definer
set search_path = public
stable
as $$
declare
  v_uid uuid := auth.uid();
  v_position text;
  v_mine public.volleyball_ratings;
  v_count integer;
  v_avg record;
  -- added
  v_bonus integer;
  v_overall integer;
begin
  if v_uid is null then raise exception 'Not authenticated'; end if;
  if not public.is_workspace_member(p_workspace_id, v_uid) then
    raise exception 'Not a workspace member';
  end if;
  if not public.is_workspace_member(p_workspace_id, p_user_id) then
    raise exception 'Player is not a workspace member';
  end if;
  v_position := public.volleyball_position(p_user_id);

  select * into v_mine from public.volleyball_ratings
  where workspace_id = p_workspace_id and rater_id = v_uid and ratee_id = p_user_id;
  select count(*) into v_count from public.volleyball_ratings
  where workspace_id = p_workspace_id and ratee_id = p_user_id;

  if v_count = 0 then
    return json_build_object('sport', 'volleyball', 'position', v_position,
      'has_rated', false, 'ratings_count', 0, 'mine', null, 'average', null);
  end if;

  select avg(receiving) as receiving, avg(setting) as setting, avg(attacking) as attacking,
    avg(blocking) as blocking, avg(serving) as serving, avg(awareness) as awareness,
    round(avg(public.volleyball_rating_overall(
      v_position, receiving, setting, attacking, blocking, serving, awareness
    )))::integer as overall
  into v_avg
  from public.volleyball_ratings
  where workspace_id = p_workspace_id and ratee_id = p_user_id;

  -- added
  v_bonus := public.match_award_bonus(p_workspace_id, p_user_id, 'volleyball');
  v_overall := public.match_award_boosted(v_avg.overall, v_bonus);

  return json_build_object(
    'sport', 'volleyball',
    'position', v_position,
    'has_rated', v_mine.ratee_id is not null,
    'ratings_count', v_count,
    'mine', case when v_mine.ratee_id is null then null else json_build_object(
        'receiving', v_mine.receiving, 'setting', v_mine.setting,
        'attacking', v_mine.attacking, 'blocking', v_mine.blocking,
        'serving', v_mine.serving, 'awareness', v_mine.awareness,
        'overall', public.volleyball_rating_overall(v_position, v_mine.receiving,
          v_mine.setting, v_mine.attacking, v_mine.blocking, v_mine.serving, v_mine.awareness),
        'updated_at', v_mine.updated_at
      ) end,
    'trend', (
      select json_build_object(
        'previous_overall', change.previous_overall,
        'current_overall', change.current_overall,
        'delta', change.current_overall - change.previous_overall,
        'changed_at', change.changed_at)
      from public.player_rating_changes change
      where change.workspace_id = p_workspace_id and change.ratee_id = p_user_id
        -- changed: compared with the displayed overall, bonus included.
        and change.position = v_position and change.current_overall = v_overall
    ),
    -- changed: each average and the overall carry the bonus.
    'average', json_build_object(
      'receiving', public.match_award_boosted(v_avg.receiving, v_bonus),
      'setting', public.match_award_boosted(v_avg.setting, v_bonus),
      'attacking', public.match_award_boosted(v_avg.attacking, v_bonus),
      'blocking', public.match_award_boosted(v_avg.blocking, v_bonus),
      'serving', public.match_award_boosted(v_avg.serving, v_bonus),
      'awareness', public.match_award_boosted(v_avg.awareness, v_bonus),
      'overall', v_overall
    )
  );
end;
$$;

create or replace function public.submit_volleyball_rating(
  p_workspace_id uuid,
  p_user_id uuid,
  p_receiving smallint,
  p_setting smallint,
  p_attacking smallint,
  p_blocking smallint,
  p_serving smallint,
  p_awareness smallint
)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_position text;
  v_before integer;
  v_after integer;
  -- added
  v_bonus integer;
begin
  if v_uid is null then raise exception 'Not authenticated'; end if;
  if not public.is_workspace_member(p_workspace_id, v_uid) then
    raise exception 'Not a workspace member';
  end if;
  if (select sport from public.workspaces where id = p_workspace_id) <> 'volleyball' then
    raise exception 'Not a volleyball workspace';
  end if;
  if p_user_id = v_uid then return json_build_object('status', 'is_self'); end if;
  if not public.is_workspace_member(p_workspace_id, p_user_id) then
    return json_build_object('status', 'not_a_member');
  end if;
  select position into v_position from public.user_sports
  where user_id = p_user_id and sport = 'volleyball' for share;
  if v_position is null or not v_position = any(public.sport_positions('volleyball')) then
    return json_build_object('status', 'position_required');
  end if;
  if num_nonnulls(p_receiving, p_setting, p_attacking, p_blocking, p_serving, p_awareness) <> 6
     or least(p_receiving, p_setting, p_attacking, p_blocking, p_serving, p_awareness) < 0
     or greatest(p_receiving, p_setting, p_attacking, p_blocking, p_serving, p_awareness) > 100 then
    return json_build_object('status', 'out_of_range');
  end if;

  perform pg_advisory_xact_lock(hashtextextended(p_workspace_id::text || ':' || p_user_id::text, 917));
  -- added: the indicator compares displayed overalls, bonus included.
  v_bonus := public.match_award_bonus(p_workspace_id, p_user_id, 'volleyball');
  select public.match_award_boosted(round(avg(public.volleyball_rating_overall(
    v_position, receiving, setting, attacking, blocking, serving, awareness))), v_bonus)
  into v_before
  from public.volleyball_ratings where workspace_id = p_workspace_id and ratee_id = p_user_id;

  insert into public.volleyball_ratings (workspace_id, rater_id, ratee_id,
    receiving, setting, attacking, blocking, serving, awareness)
  values (p_workspace_id, v_uid, p_user_id,
    p_receiving, p_setting, p_attacking, p_blocking, p_serving, p_awareness)
  on conflict (workspace_id, rater_id, ratee_id) do update
  set receiving = excluded.receiving, setting = excluded.setting,
      attacking = excluded.attacking, blocking = excluded.blocking,
      serving = excluded.serving, awareness = excluded.awareness, updated_at = now()
  where (volleyball_ratings.receiving, volleyball_ratings.setting, volleyball_ratings.attacking,
         volleyball_ratings.blocking, volleyball_ratings.serving, volleyball_ratings.awareness)
    is distinct from
        (excluded.receiving, excluded.setting, excluded.attacking,
         excluded.blocking, excluded.serving, excluded.awareness);

  select public.match_award_boosted(round(avg(public.volleyball_rating_overall(
    v_position, receiving, setting, attacking, blocking, serving, awareness))), v_bonus)
  into v_after
  from public.volleyball_ratings where workspace_id = p_workspace_id and ratee_id = p_user_id;

  if v_before is not null and v_before <> v_after then
    insert into public.player_rating_changes
      (workspace_id, ratee_id, position, previous_overall, current_overall, changed_at)
    values (p_workspace_id, p_user_id, v_position, v_before, v_after, clock_timestamp())
    on conflict (workspace_id, ratee_id) do update
    set position = excluded.position, previous_overall = excluded.previous_overall,
        current_overall = excluded.current_overall, changed_at = excluded.changed_at;
  end if;

  return json_build_object('status', 'saved',
    'rating', public.get_volleyball_rating(p_workspace_id, p_user_id));
end;
$$;

revoke execute on function
  public.get_volleyball_rating(uuid, uuid),
  public.submit_volleyball_rating(uuid, uuid, smallint, smallint, smallint, smallint, smallint, smallint)
  from public, anon;
grant execute on function
  public.get_volleyball_rating(uuid, uuid),
  public.submit_volleyball_rating(uuid, uuid, smallint, smallint, smallint, smallint, smallint, smallint)
  to authenticated;

-- ===========================================================================
-- 6. The winner's before and after, for the walkout
-- ===========================================================================

create or replace function public.get_match_award(p_event_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  e public.events;
  p public.match_award_polls;
  uid uuid := auth.uid();
  owner boolean;
  eligible boolean;
  closed boolean;
  announcing boolean := false;
  revealed boolean;
  award public.player_portrait_jobs;
  players jsonb;
  total integer;
  voters integer;
  winner uuid;
  cheers jsonb;
begin
  if uid is null then raise exception 'Not authenticated'; end if;
  select * into e from public.events where id = p_event_id;
  if e.id is null or not public.is_workspace_member(e.workspace_id, uid) then
    raise exception 'Not a workspace member';
  end if;
  owner := public.is_workspace_owner(e.workspace_id, uid);
  select * into p from public.match_award_polls where event_id = e.id;
  if e.cancelled_at is not null or e.published_at is null then
    return jsonb_build_object('eventId', e.id, 'title', e.name, 'status', 'unavailable',
      'canNominate', false, 'canVote', false, 'players', '[]'::jsonb);
  end if;
  if p.event_id is null then
    if coalesce(e.end_date, e.start_date) > now()
      or coalesce(e.end_date, e.start_date) < now() - interval '48 hours'
      or coalesce(e.end_date, e.start_date) < (select enabled_at from public.match_award_settings) then
      return jsonb_build_object('eventId', e.id, 'title', e.name, 'status', 'unavailable',
        'canNominate', false, 'canVote', false, 'players', '[]'::jsonb);
    end if;
    select coalesce(jsonb_agg(jsonb_build_object(
      'id', ep.id, 'userId', ep.user_id, 'name', coalesce(u.name, ep.guest_name, 'لاعب'),
      'position', coalesce(u.postion, ''), 'portraitURL', u.player_card_url,
      'avatarURL', u.avatar_url) order by ep.created_at, ep.id), '[]'::jsonb)
    into players from public.event_participants ep
    left join public.users u on u.user_id = ep.user_id
    where ep.event_id = e.id and ep.payment_status in ('pending', 'confirmed');
    return jsonb_build_object('eventId', e.id, 'title', e.name, 'status', 'nomination',
      'canNominate', owner and jsonb_array_length(players) >= 3, 'canVote', false,
      'players', case when owner then players else '[]'::jsonb end);
  end if;
  closed := now() >= p.closes_at;
  -- Closed is not yet revealed: the result waits for announce_match_award
  -- (the minute job) and, for up to three minutes after it, for the winner's
  -- man-of-the-match image, so nobody spends their one walkout without it.
  if closed then
    select * into award from public.player_portrait_jobs
      where event_id = e.id and kind = 'award';
    announcing := p.result_announced_at is null
      or (coalesce(award.status = 'running', false)
          and now() < p.result_announced_at + interval '3 minutes');
  end if;
  revealed := closed and not announcing;
  eligible := exists(select 1 from public.match_award_voters where event_id=e.id and user_id=uid);
  select count(*) into total from public.match_award_votes where event_id=e.id;
  select count(*) into voters from public.match_award_voters where event_id=e.id;
  if revealed then
    winner := coalesce(p.winner_participant_id, public.match_award_winner(e.id));
    select coalesce(jsonb_agg(jsonb_build_object(
      'userId', ch.user_id, 'name', coalesce(u.name, 'لاعب'), 'avatarURL', u.avatar_url,
      'emoji', ch.emoji, 'note', ch.note, 'updatedAt', ch.updated_at
    ) order by ch.updated_at desc), '[]'::jsonb) into cheers
    from public.match_award_cheers ch
    left join public.users u on u.user_id = ch.user_id
    where ch.event_id = e.id;
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', c.participant_id, 'userId', c.user_id, 'name', c.name, 'position', c.position,
    'portraitURL', c.portrait_url, 'avatarURL', c.avatar_url, 'regionId', c.region_id,
    -- added: the place the player put on his profile, for the walkout.
    'hometown', case when c.hometown_name is not null then jsonb_build_object(
      'name', c.hometown_name, 'latitude', c.hometown_lat, 'longitude', c.hometown_lng) end,
    'votes', case when revealed then (select count(*) from public.match_award_votes v
      where v.event_id=e.id and v.participant_id=c.participant_id) else null end
  ) order by c.ordinal), '[]'::jsonb) into players
  from public.match_award_candidates c where c.event_id=e.id;
  return jsonb_build_object('eventId',e.id, 'title',e.name,
    'status',case when announcing then 'announcing' when closed then 'closed' else 'open' end,
    'canNominate',false, 'canVote',eligible and not closed, 'players',players,
    'closesAt',p.closes_at, 'totalVotes',case when revealed then total else null end,
    -- How many have voted is not who they voted for; the bar fills as ballots arrive.
    'votedCount', total, 'voterCount', voters,
    'myVoteId',(select participant_id from public.match_award_votes where event_id=e.id and user_id=uid),
    'winnerId', winner,
    'winnerAwardImageURL', case when revealed and award.status = 'done' then award.result_path end,
    -- added (20261219100000): what this award did to the winner's card. Both
    -- numbers were already on his card for every member to read.
    'winnerBoost', case when revealed then (
      select jsonb_build_object('bonus', b.bonus,
        'overallBefore', b.overall_before, 'overallAfter', b.overall_after)
      from public.match_award_boosts b where b.event_id = e.id) end,
    'canCheer', revealed and winner is not null and p.closes_at > now() - interval '3 days',
    'cheers', coalesce(cheers, '[]'::jsonb),
    'myCheer', (select jsonb_build_object('emoji', emoji, 'note', note)
      from public.match_award_cheers where event_id=e.id and user_id=uid));
end $$;

notify pgrst, 'reload schema';
