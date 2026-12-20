-- Hometown borders: the walkout's map lights the real border of the place a
-- player picked (his village's own outline when OpenStreetMap has one, else
-- the governorate it is in), filled, and closes in on it.
--
-- The app looks the border up once, when the player confirms his place, and
-- saves it with the rest of his hometown. The shape is
--   {"kind": "village", "name": "ذو عين",
--    "polygons": [[[[lon, lat], ...], ...], ...]}
-- polygons -> rings (first the outline, then holes) -> points, already
-- simplified on the phone to a few hundred points (well under the 64 KB cap).
-- A place saved without a border keeps the old walkout: its region.
--
-- get_match_award is re-issued whole: the body is that of
-- 20261219100000_match_award_boost.sql with only the marked addition. The
-- border goes to the winner alone, once the result is revealed: the walkout
-- is his, and get_my_match_awards carries up to twenty awards.

alter table public.users
  add column if not exists hometown_boundary jsonb
    constraint users_hometown_boundary_shape check (
      hometown_boundary is null or (
        jsonb_typeof(hometown_boundary) = 'object'
        and jsonb_typeof(hometown_boundary->'polygons') = 'array'
        and jsonb_typeof(hometown_boundary->'kind') = 'string'
        and octet_length(hometown_boundary::text) < 65536));

alter table public.match_award_candidates
  add column if not exists hometown_boundary jsonb;

-- Body of 20261215100000_player_hometowns.sql, copying the border too.
create or replace function public.match_award_candidate_hometown()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.user_id is not null then
    select u.hometown_name, u.hometown_lat, u.hometown_lng,
           -- added: the border saved with the place.
           u.hometown_boundary,
           coalesce(new.region_id, u.hometown_region_id)
      into new.hometown_name, new.hometown_lat, new.hometown_lng,
           new.hometown_boundary, new.region_id
      from public.users u where u.user_id = new.user_id;
  end if;
  return new;
end $$;

revoke all on function public.match_award_candidate_hometown() from public, anon, authenticated;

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
      'name', c.hometown_name, 'latitude', c.hometown_lat, 'longitude', c.hometown_lng,
      -- added (20261219110000): the place's border, for the winner's walkout.
      'boundary', case when revealed and c.participant_id = winner then c.hometown_boundary end) end,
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

revoke all on function public.get_match_award(uuid) from public, anon;
grant execute on function public.get_match_award(uuid) to authenticated;

notify pgrst, 'reload schema';
