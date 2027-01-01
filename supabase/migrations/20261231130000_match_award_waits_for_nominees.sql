-- The vote waits for its three nominees.
--
-- Naming three players used to open the vote in the same breath, so the group
-- could be voting on a player with no card, and the walkout had no map for a
-- winner who never said where he is from. Now the names are held until all
-- three have a player card and a place on their profile:
--
--   1. Whoever is missing something is told what, by push. In the app the
--      missing steps come up by themselves (my_match_award_todo).
--   2. The moment the last of them saves, the vote opens on its own.
--   3. 15 minutes after the nomination, if somebody still has not, the
--      organizer is told who, so he can call them.
--   4. 5 minutes after that the vote opens either way.
--
-- Until it opens, only the organizer and the three themselves hear of it: to
-- everyone else the page answers what it answered before the nomination.
--
-- Only an app that knows how to wait asks for it (p_wait). Version 1.10 and
-- the web app leave it out and their vote opens at once, as it does today, so
-- this file can run before the new version is out.
--
-- Held names are an ordinary poll whose closes_at is 'infinity', with its
-- candidates and no voters. Every comparison already in place reads that
-- correctly: nobody may vote or cheer, there is nothing to announce, and the
-- organizer's reminder to nominate stays quiet because a poll exists.
--
-- A guest has no account to fill in, and a nominee who left the group or
-- deleted his account never will: neither holds the vote.
--
-- Deploy send-push first. A row of a kind the function has no words for is
-- recorded failed and never retried.

-- ===========================================================================
-- 0. Schema
-- ===========================================================================

alter table public.match_award_polls
  add column if not exists nominated_at timestamptz,
  add column if not exists owner_alerted_at timestamptz;

comment on column public.match_award_polls.nominated_at is
  'When the organizer named the three. Null on polls older than 20261231130000.';
comment on column public.match_award_polls.owner_alerted_at is
  'When the organizer was told that a nominee had still not finished. The vote opens match_award_last_call() later.';
comment on column public.match_award_polls.closes_at is
  'When the vote ends. ''infinity'' while it has not opened yet: a nominee still owes his card or his place.';

alter table public.push_outbox
  add column if not exists details jsonb;

comment on column public.push_outbox.details is
  'What else the copy needs to say: what a nominee is missing (match_award_nominated), or who has not finished (match_award_waiting).';

create index if not exists match_award_candidates_user
  on public.match_award_candidates (user_id);

drop index if exists public.match_award_push_once;
create unique index match_award_push_once on public.push_outbox(event_id, type, user_id)
  where type in ('match_award_nominate', 'match_award_vote', 'match_award_result',
    'match_award_won', 'match_award_nominated', 'match_award_waiting');

-- ===========================================================================
-- 1. The two waits, and who is still missing something
-- ===========================================================================

-- Functions rather than literals: changing a wait is a one-line migration.
create or replace function public.match_award_nominee_time()
returns interval language sql immutable as $$ select interval '15 minutes' $$;

create or replace function public.match_award_last_call()
returns interval language sql immutable as $$ select interval '5 minutes' $$;

-- What one account still owes. No row at all for somebody who can owe nothing:
-- a guest, a deleted account, a player who is no longer in the group. Never
-- more than one either, should an account ever have two profile rows: it owes a
-- thing only when neither has it.
create or replace function public.match_award_needs(p_workspace_id uuid, p_user_id uuid)
returns table (needs_card boolean, needs_place boolean)
language sql stable security definer set search_path = public as $$
  select bool_and(coalesce(btrim(u.player_card_url), '') = ''),
    bool_and(coalesce(btrim(u.hometown_name), '') = '' or u.hometown_lat is null or u.hometown_lng is null)
  from public.users u
  where u.user_id = p_user_id and u.deleted_at is null
    and public.is_workspace_member(p_workspace_id, u.user_id)
  group by u.user_id
$$;

create or replace function public.match_award_missing(p_event_id uuid)
returns table (participant_id uuid, user_id uuid, name text,
  needs_card boolean, needs_place boolean, ordinal integer)
language sql stable security definer set search_path = public as $$
  select c.participant_id, c.user_id,
    coalesce((select nullif(btrim(u.name), '') from public.users u where u.user_id = c.user_id limit 1), c.name),
    n.needs_card, n.needs_place, c.ordinal
  from public.match_award_candidates c
  join public.events e on e.id = c.event_id
  cross join lateral public.match_award_needs(e.workspace_id, c.user_id) n
  where c.event_id = p_event_id and (n.needs_card or n.needs_place)
  order by c.ordinal
$$;

-- ===========================================================================
-- 2. Opening the vote: the one place that does it
-- ===========================================================================

-- True when this call opened it. Without p_anyway it opens only once nobody is
-- missing anything.
create or replace function public.open_match_award(p_event_id uuid, p_anyway boolean default false)
returns boolean language plpgsql security definer set search_path = public as $$
declare e public.events;
begin
  -- The event first, then the poll: the order vote_match_award takes them in.
  -- The lock also settles two nominees who save at the same moment. The second
  -- waits here, then reads the first one's card and place.
  select * into e from public.events where id = p_event_id for update;
  if e.id is null or e.cancelled_at is not null or e.published_at is null then return false; end if;
  if not coalesce(p_anyway, false) and exists (select 1 from public.match_award_missing(e.id)) then
    return false;
  end if;

  update public.match_award_polls
    set opened_at = now(), closes_at = now() + interval '1 hour'
    where event_id = e.id and closes_at = 'infinity';
  if not found then return false; end if;

  -- Time has passed since he was named, so he goes in as he is now.
  update public.match_award_candidates c
    set name = coalesce(nullif(btrim(u.name), ''), c.name), position = coalesce(u.postion, ''),
        portrait_url = coalesce(u.player_card_url, c.portrait_url), avatar_url = u.avatar_url,
        hometown_name = u.hometown_name, hometown_lat = u.hometown_lat,
        hometown_lng = u.hometown_lng, hometown_boundary = u.hometown_boundary,
        region_id = coalesce(u.hometown_region_id, c.region_id)
    from public.users u, public.match_award_polls p
    where c.event_id = e.id and u.user_id = c.user_id
      and p.event_id = c.event_id and p.nominated_at < now();

  insert into public.match_award_voters(event_id,user_id)
    select distinct e.id,user_id from public.event_participants
    where event_id=e.id and user_id is not null and payment_status in ('pending','confirmed');
  insert into public.push_outbox(user_id,type,event_id)
    select user_id,'match_award_vote',e.id from public.match_award_voters where event_id=e.id
    on conflict do nothing;
  return true;
end $$;

-- ===========================================================================
-- 3. The organizer names three
-- ===========================================================================

-- Body of 20261203100000_match_award_opens_at_the_end.sql up to the inserts.
-- A new parameter is a new function to Postgres, and two of them would leave
-- the old call ambiguous, so the old one goes first.
drop function if exists public.nominate_match_award(uuid, uuid[], text[]);

create or replace function public.nominate_match_award(
  p_event_id uuid,
  p_participant_ids uuid[],
  p_region_ids text[] default null,
  p_wait boolean default false)
returns jsonb language plpgsql security definer set search_path = public as $$
declare e public.events; uid uuid := auth.uid(); existing uuid[]; requested uuid[];
begin
  if uid is null then raise exception 'Not authenticated'; end if;
  -- Serialize nominations, retries and voting against the same event.
  select * into e from public.events where id=p_event_id for update;
  if e.id is null or not public.is_workspace_owner(e.workspace_id,uid) then
    raise exception 'Only the organizer can nominate';
  end if;
  if e.cancelled_at is not null or e.published_at is null then raise exception 'Event unavailable'; end if;
  if cardinality(p_participant_ids) is distinct from 3 or
    (select count(distinct x) from unnest(p_participant_ids) x) <> 3 then
    raise exception 'Choose exactly three different players';
  end if;
  if p_region_ids is not null and cardinality(p_region_ids) <> 3 then
    raise exception 'Give one region per nominee';
  end if;
  select array_agg(x order by x) into requested from unnest(p_participant_ids) x;
  select array_agg(participant_id order by participant_id) into existing
    from public.match_award_candidates where event_id=e.id;
  if existing is not null then
    if existing = requested then return public.get_match_award(e.id); end if;
    raise exception 'Nominations are already published';
  end if;
  if coalesce(e.end_date,e.start_date) > now()
    or coalesce(e.end_date,e.start_date) < now()-interval '48 hours'
    or coalesce(e.end_date,e.start_date) < (select enabled_at from public.match_award_settings) then
    raise exception 'Nomination window is closed';
  end if;
  if (select count(*) from public.event_participants where event_id=e.id
    and id=any(p_participant_ids) and payment_status in ('pending','confirmed')) <> 3 then
    raise exception 'Nominees must hold seats in this event';
  end if;
  -- changed: written held, and opened by open_match_award below.
  insert into public.match_award_polls(event_id,nominated_at,closes_at) values(e.id,now(),'infinity');
  insert into public.match_award_candidates(event_id,participant_id,user_id,name,position,portrait_url,avatar_url,region_id,ordinal)
    select e.id,ep.id,ep.user_id,coalesce(u.name,ep.guest_name,'لاعب'),coalesce(u.postion,''),
      u.player_card_url,u.avatar_url,nullif(p_region_ids[ids.n],''),ids.n
    from unnest(p_participant_ids) with ordinality ids(id,n)
    join public.event_participants ep on ep.id=ids.id
    left join public.users u on u.user_id=ep.user_id;
  -- changed: at once for an app that does not wait, or when nobody is missing
  -- anything. Otherwise each nominee who is hears it, except the organizer
  -- himself: he is holding the app, and it shows him his steps right away.
  if not public.open_match_award(e.id, not coalesce(p_wait,false)) then
    insert into public.push_outbox(user_id,type,event_id,details)
      select m.user_id,'match_award_nominated',e.id,
        jsonb_build_object('needsCard',m.needs_card,'needsPlace',m.needs_place)
      from public.match_award_missing(e.id) m where m.user_id <> uid
      on conflict do nothing;
  end if;
  return public.get_match_award(e.id);
end $$;

-- ===========================================================================
-- 4. A nominee saves his card or his place
-- ===========================================================================

create or replace function public.match_award_nominee_saved()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_event uuid;
begin
  -- Nothing here may cost him what he just saved: if anything below fails, his
  -- profile stands and the minute job opens the vote instead.
  begin
    for v_event in
      select c.event_id from public.match_award_candidates c
      join public.match_award_polls p on p.event_id = c.event_id
      where c.user_id = new.user_id and p.closes_at = 'infinity'
      order by c.event_id
    loop
      perform public.open_match_award(v_event);
    end loop;
    -- Late, and the vote went out without him: his place still reaches the
    -- walkout if he wins. His card needs no copying, the award reads it live.
    update public.match_award_candidates c
      set hometown_name = new.hometown_name, hometown_lat = new.hometown_lat,
          hometown_lng = new.hometown_lng, hometown_boundary = new.hometown_boundary,
          region_id = coalesce(c.region_id, new.hometown_region_id)
      from public.match_award_polls p
      where p.event_id = c.event_id and p.closes_at <> 'infinity'
        and p.owner_alerted_at is not null and p.result_announced_at is null
        and c.user_id = new.user_id and c.hometown_name is null
        and new.hometown_name is not null and new.hometown_lat is not null and new.hometown_lng is not null;
  exception when others then
    raise warning 'match_award_nominee_saved: %', sqlerrm;
  end;
  return null;
end $$;

drop trigger if exists users_match_award_nominee_saved on public.users;
create trigger users_match_award_nominee_saved
  after update of player_card_url, hometown_name, hometown_lat, hometown_lng on public.users
  for each row
  when ((new.player_card_url, new.hometown_name, new.hometown_lat, new.hometown_lng)
    is distinct from (old.player_card_url, old.hometown_name, old.hometown_lat, old.hometown_lng))
  execute function public.match_award_nominee_saved();

-- What the signed-in player still owes a nomination, for the app to bring up
-- by itself whichever way he comes in. Null for almost everybody, always.
--
-- Once the vote has gone out without him it is still here until the vote ends,
-- marked isOpen: worth asking for, no longer worth insisting on.
create or replace function public.my_match_award_todo()
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('eventId', e.id, 'title', e.name,
    'needsCard', n.needs_card, 'needsPlace', n.needs_place,
    'deadline', p.nominated_at + public.match_award_nominee_time(),
    'opensAt', coalesce(p.owner_alerted_at, p.nominated_at + public.match_award_nominee_time())
      + public.match_award_last_call(),
    'isOpen', p.closes_at <> 'infinity')
  from public.match_award_candidates c
  join public.match_award_polls p on p.event_id = c.event_id
  join public.events e on e.id = c.event_id
  cross join lateral public.match_award_needs(e.workspace_id, c.user_id) n
  where c.user_id = auth.uid() and (n.needs_card or n.needs_place)
    and (p.closes_at = 'infinity' or (p.owner_alerted_at is not null and p.closes_at > now()))
    and e.cancelled_at is null and e.published_at is not null
  order by p.closes_at desc, p.nominated_at
  limit 1
$$;

-- ===========================================================================
-- 5. The minute job
-- ===========================================================================

-- One held vote, once a minute. It opens here when nobody is missing anything
-- any more (the trigger above normally got there first; this catches a nominee
-- who left the group) or when the last call has run out.
create or replace function public.advance_held_match_award(p_event_id uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  e public.events;
  p public.match_award_polls;
begin
  -- Somebody else is working on this event: the next minute will do.
  select * into e from public.events where id = p_event_id for update skip locked;
  if e.id is null or e.cancelled_at is not null or e.published_at is null then return; end if;
  select * into p from public.match_award_polls where event_id = e.id;
  if p.closes_at is distinct from 'infinity' then return; end if;

  -- The job starts a moment earlier or later each minute. Without the few
  -- seconds' allowance, five minutes would turn into six every other time.
  if public.open_match_award(e.id,
    p.owner_alerted_at + public.match_award_last_call() <= now() + interval '15 seconds') then
    return;
  end if;

  if p.owner_alerted_at is null
     and p.nominated_at + public.match_award_nominee_time() <= now() then
    update public.match_award_polls set owner_alerted_at = now() where event_id = e.id;
    insert into public.push_outbox(user_id,type,event_id,details)
      select w.owner_id, 'match_award_waiting', e.id, jsonb_build_object(
        'people', coalesce((select jsonb_agg(jsonb_build_object('name', m.name,
            'needsCard', m.needs_card, 'needsPlace', m.needs_place) order by m.ordinal)
          from public.match_award_missing(e.id) m where m.user_id <> w.owner_id), '[]'::jsonb),
        -- The organizer may be one of his own nominees.
        'self', exists (select 1 from public.match_award_missing(e.id) m where m.user_id = w.owner_id))
      from public.workspaces w where w.id = e.workspace_id
      on conflict do nothing;
  end if;
end $$;

-- 20261203100000_match_award_opens_at_the_end.sql with the held votes added in
-- the middle.
create or replace function public.enqueue_match_award_notifications()
returns void language plpgsql security definer set search_path = public as $$
declare poll record;
begin
  insert into public.push_outbox(user_id,type,event_id)
    select w.owner_id,'match_award_nominate',e.id from public.events e
    join public.workspaces w on w.id=e.workspace_id
    where e.published_at is not null and e.cancelled_at is null
      and coalesce(e.end_date,e.start_date) between greatest(now()-interval '48 hours',
        (select enabled_at from public.match_award_settings)) and now()
      and not exists(select 1 from public.match_award_polls where event_id=e.id)
      and not exists(select 1 from public.push_outbox where event_id=e.id and type='match_award_nominate' and user_id=w.owner_id)
      and (select count(*) from public.event_participants ep where ep.event_id=e.id
        and ep.payment_status in ('pending','confirmed')) >= 3
    on conflict do nothing;
  -- added: the votes waiting for a nominee. One that fails is left for the
  -- next minute and never holds up another group's result below.
  for poll in select event_id from public.match_award_polls where closes_at = 'infinity'
  loop
    begin
      perform public.advance_held_match_award(poll.event_id);
    exception when others then
      raise warning 'advance_held_match_award %: %', poll.event_id, sqlerrm;
    end;
  end loop;
  for poll in select event_id from public.match_award_polls
    where closes_at <= now() and result_announced_at is null for update skip locked
  loop
    perform public.announce_match_award(poll.event_id);
  end loop;
end $$;

-- ===========================================================================
-- 6. What the page is told
-- ===========================================================================

-- 20261231110000_match_award_shows_his_card.sql with the marked additions.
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
      'avatarURL', u.avatar_url,
      -- added: so the organizer knows, before he publishes, whom it would wait for.
      'needsCard', coalesce(n.needs_card, false),
      'needsPlace', coalesce(n.needs_place, false)) order by ep.created_at, ep.id), '[]'::jsonb)
    into players from public.event_participants ep
    left join public.users u on u.user_id = ep.user_id
    left join lateral public.match_award_needs(e.workspace_id, ep.user_id) n on true
    where ep.event_id = e.id and ep.payment_status in ('pending', 'confirmed');
    return jsonb_build_object('eventId', e.id, 'title', e.name, 'status', 'nomination',
      'canNominate', owner and jsonb_array_length(players) >= 3, 'canVote', false,
      'players', case when owner then players else '[]'::jsonb end);
  end if;
  -- added: named, and not out yet. The status stays 'nomination', which every
  -- version of the app knows. The organizer also gets his three with what each
  -- one is missing. A nominee gets that he is one, and what he himself is
  -- missing: once he has finished, the page would tell him otherwise that
  -- nobody has been named. The rest of the group gets what it got before the
  -- nomination.
  if p.closes_at = 'infinity' then
    if owner then
      select coalesce(jsonb_agg(jsonb_build_object(
        'id', c.participant_id, 'userId', c.user_id,
        'name', coalesce(nullif(btrim(u.name), ''), c.name), 'position', coalesce(u.postion, c.position),
        'portraitURL', coalesce(u.player_card_url, c.portrait_url),
        'avatarURL', coalesce(u.avatar_url, c.avatar_url),
        'needsCard', coalesce(n.needs_card, false),
        'needsPlace', coalesce(n.needs_place, false)) order by c.ordinal), '[]'::jsonb)
      into players from public.match_award_candidates c
      left join public.users u on u.user_id = c.user_id
      left join lateral public.match_award_needs(e.workspace_id, c.user_id) n on true
      where c.event_id = e.id;
    end if;
    return jsonb_build_object('eventId', e.id, 'title', e.name, 'status', 'nomination',
      'canNominate', false, 'canVote', false, 'players', coalesce(players, '[]'::jsonb),
      'waiting', case when owner then jsonb_build_object(
        'deadline', p.nominated_at + public.match_award_nominee_time(),
        'opensAt', coalesce(p.owner_alerted_at, p.nominated_at + public.match_award_nominee_time())
          + public.match_award_last_call()) end,
      'isNominated', exists(select 1 from public.match_award_candidates c
        where c.event_id = e.id and c.user_id = uid),
      'todo', (select jsonb_build_object('needsCard', m.needs_card, 'needsPlace', m.needs_place)
        from public.match_award_missing(e.id) m where m.user_id = uid));
  end if;
  closed := now() >= p.closes_at;
  -- Closed is not yet revealed: the result waits for announce_match_award,
  -- the minute job. It waits for no picture.
  if closed then
    announcing := p.result_announced_at is null;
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
    -- The card he has now, exactly as he placed it. The one copied when he was
    -- nominated stands in for a player who has none any more.
    'portraitURL', coalesce(u.player_card_url, c.portrait_url),
    'avatarURL', c.avatar_url, 'regionId', c.region_id,
    -- The place the player put on his profile, for the walkout.
    'hometown', case when c.hometown_name is not null then jsonb_build_object(
      'name', c.hometown_name, 'latitude', c.hometown_lat, 'longitude', c.hometown_lng,
      -- 20261219110000: the place's border, for the winner's walkout.
      'boundary', case when revealed and c.participant_id = winner then c.hometown_boundary end) end,
    'votes', case when revealed then (select count(*) from public.match_award_votes v
      where v.event_id=e.id and v.participant_id=c.participant_id) else null end
  ) order by c.ordinal), '[]'::jsonb) into players
  from public.match_award_candidates c
  left join public.users u on u.user_id = c.user_id
  where c.event_id=e.id;
  return jsonb_build_object('eventId',e.id, 'title',e.name,
    'status',case when announcing then 'announcing' when closed then 'closed' else 'open' end,
    'canNominate',false, 'canVote',eligible and not closed, 'players',players,
    'closesAt',p.closes_at, 'totalVotes',case when revealed then total else null end,
    -- How many have voted is not who they voted for; the bar fills as ballots arrive.
    'votedCount', total, 'voterCount', voters,
    'myVoteId',(select participant_id from public.match_award_votes where event_id=e.id and user_id=uid),
    'winnerId', winner,
    -- 20261219100000: what this award did to the winner's card. Both numbers
    -- were already on his card for every member to read.
    'winnerBoost', case when revealed then (
      select jsonb_build_object('bonus', b.bonus,
        'overallBefore', b.overall_before, 'overallAfter', b.overall_after)
      from public.match_award_boosts b where b.event_id = e.id) end,
    'canCheer', revealed and winner is not null and p.closes_at > now() - interval '3 days',
    'cheers', coalesce(cheers, '[]'::jsonb),
    'myCheer', (select jsonb_build_object('emoji', emoji, 'note', note)
      from public.match_award_cheers where event_id=e.id and user_id=uid));
end $$;

-- ===========================================================================
-- 7. Who may call what
-- ===========================================================================

revoke all on function public.match_award_nominee_time() from public, anon, authenticated;
revoke all on function public.match_award_last_call() from public, anon, authenticated;
revoke all on function public.match_award_needs(uuid, uuid) from public, anon, authenticated;
revoke all on function public.match_award_missing(uuid) from public, anon, authenticated;
revoke all on function public.open_match_award(uuid, boolean) from public, anon, authenticated;
revoke all on function public.match_award_nominee_saved() from public, anon, authenticated;
revoke all on function public.advance_held_match_award(uuid) from public, anon, authenticated;

revoke all on function public.nominate_match_award(uuid, uuid[], text[], boolean) from public, anon;
grant execute on function public.nominate_match_award(uuid, uuid[], text[], boolean) to authenticated;
revoke all on function public.my_match_award_todo() from public, anon;
grant execute on function public.my_match_award_todo() to authenticated;

notify pgrst, 'reload schema';
