-- The man of the match's card is the winner's own card.
--
-- Two things could still put another picture on it:
--
--   1. The picture was copied from his profile when he was nominated, so a
--      card he placed again during the vote, or after winning, never arrived.
--      It is read from his profile now.
--   2. Until 1.10 the winner's picture was sent to OpenAI and drawn again for
--      the award. 20261221100000 stopped that, but this function still handed
--      out the ones already made, to apps that still ask for them. Without
--      `winnerAwardImageURL` those apps show his own card as well.
--
-- Everything else is get_match_award from 20261219110000, word for word.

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
      'avatarURL', u.avatar_url) order by ep.created_at, ep.id), '[]'::jsonb)
    into players from public.event_participants ep
    left join public.users u on u.user_id = ep.user_id
    where ep.event_id = e.id and ep.payment_status in ('pending', 'confirmed');
    return jsonb_build_object('eventId', e.id, 'title', e.name, 'status', 'nomination',
      'canNominate', owner and jsonb_array_length(players) >= 3, 'canVote', false,
      'players', case when owner then players else '[]'::jsonb end);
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
    -- changed: the card he has now, exactly as he placed it. The one copied
    -- when he was nominated stands in for a player who has none any more.
    'portraitURL', coalesce(u.player_card_url, c.portrait_url),
    'avatarURL', c.avatar_url, 'regionId', c.region_id,
    -- added: the place the player put on his profile, for the walkout.
    'hometown', case when c.hometown_name is not null then jsonb_build_object(
      'name', c.hometown_name, 'latitude', c.hometown_lat, 'longitude', c.hometown_lng,
      -- added (20261219110000): the place's border, for the winner's walkout.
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
