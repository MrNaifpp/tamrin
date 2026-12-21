-- Man of the match opens the moment the match ends, not five minutes later.
--
-- The wait was in four places: reading the award, nominating, the organizer's
-- list, and the reminder push. Each function below is the one from
-- 20261016100000 (20260914100000 for get_my_match_awards) with only that wait
-- removed. The reminder still rides the once-a-minute job, so it lands within
-- a minute of the end.

create or replace function public.get_match_award(p_event_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  e public.events;
  p public.match_award_polls;
  uid uuid := auth.uid();
  owner boolean;
  eligible boolean;
  closed boolean;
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
  eligible := exists(select 1 from public.match_award_voters where event_id=e.id and user_id=uid);
  select count(*) into total from public.match_award_votes where event_id=e.id;
  select count(*) into voters from public.match_award_voters where event_id=e.id;
  if closed then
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
    'votes', case when closed then (select count(*) from public.match_award_votes v
      where v.event_id=e.id and v.participant_id=c.participant_id) else null end
  ) order by c.ordinal), '[]'::jsonb) into players
  from public.match_award_candidates c where c.event_id=e.id;
  return jsonb_build_object('eventId',e.id, 'title',e.name,
    'status',case when closed then 'closed' else 'open' end,
    'canNominate',false, 'canVote',eligible and not closed, 'players',players,
    'closesAt',p.closes_at, 'totalVotes',case when closed then total else null end,
    -- How many have voted is not who they voted for; the bar fills as ballots arrive.
    'votedCount', total, 'voterCount', voters,
    'myVoteId',(select participant_id from public.match_award_votes where event_id=e.id and user_id=uid),
    'winnerId', winner,
    'canCheer', closed and winner is not null and p.closes_at > now() - interval '3 days',
    'cheers', coalesce(cheers, '[]'::jsonb),
    'myCheer', (select jsonb_build_object('emoji', emoji, 'note', note)
      from public.match_award_cheers where event_id=e.id and user_id=uid));
end $$;

create or replace function public.nominate_match_award(
  p_event_id uuid, p_participant_ids uuid[], p_region_ids text[] default null
)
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
  insert into public.match_award_polls(event_id) values(e.id);
  insert into public.match_award_candidates(event_id,participant_id,user_id,name,position,portrait_url,avatar_url,region_id,ordinal)
    select e.id,ep.id,ep.user_id,coalesce(u.name,ep.guest_name,'لاعب'),coalesce(u.postion,''),
      u.player_card_url,u.avatar_url,nullif(p_region_ids[ids.n],''),ids.n
    from unnest(p_participant_ids) with ordinality ids(id,n)
    join public.event_participants ep on ep.id=ids.id
    left join public.users u on u.user_id=ep.user_id;
  insert into public.match_award_voters(event_id,user_id)
    select distinct e.id,user_id from public.event_participants
    where event_id=e.id and user_id is not null and payment_status in ('pending','confirmed');
  insert into public.push_outbox(user_id,type,event_id)
    select user_id,'match_award_vote',e.id from public.match_award_voters where event_id=e.id
    on conflict do nothing;
  return public.get_match_award(e.id);
end $$;

create or replace function public.get_my_match_awards()
returns jsonb language plpgsql security definer set search_path = public as $$
declare result jsonb := '[]'; item jsonb; e record;
begin
  if auth.uid() is null then raise exception 'Not authenticated'; end if;
  for e in
    select ev.id from public.events ev
    left join public.match_award_polls p on p.event_id=ev.id
    where public.is_workspace_member(ev.workspace_id,auth.uid())
      and ev.cancelled_at is null and ev.published_at is not null
      and ((p.event_id is null and public.is_workspace_owner(ev.workspace_id,auth.uid())
        and coalesce(ev.end_date,ev.start_date) between greatest(now()-interval '48 hours',
          (select enabled_at from public.match_award_settings)) and now())
      or (p.closes_at > now()-interval '24 hours' and
        (public.is_workspace_owner(ev.workspace_id,auth.uid()) or exists(
          select 1 from public.match_award_voters v where v.event_id=ev.id and v.user_id=auth.uid()))))
    order by coalesce(p.opened_at,ev.end_date,ev.start_date) desc limit 20
  loop
    item := public.get_match_award(e.id);
    if item->>'status' <> 'unavailable' and
      (item->>'status' <> 'nomination' or (item->>'canNominate')::boolean) then
      result := result || jsonb_build_array(item);
    end if;
  end loop;
  return result;
end $$;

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
  for poll in select event_id from public.match_award_polls
    where closes_at <= now() and result_announced_at is null for update skip locked
  loop
    perform public.announce_match_award(poll.event_id);
  end loop;
end $$;
