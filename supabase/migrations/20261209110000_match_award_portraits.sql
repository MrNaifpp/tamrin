-- Man of the match: the winner's OpenAI image, and an "announcing" state that
-- holds the result until it is ready (at most three minutes).
--
-- announce_match_award and get_match_award are re-issued whole: the bodies are
-- those of 20261016100000_match_award_walkout.sql and
-- 20261203100000_match_award_opens_at_the_end.sql with only the marked
-- additions. Push enqueueing is unchanged.

-- Calls the player-portrait Edge Function for an award job. Like post_refund:
-- the URL and shared secret live in the vault, and with no URL (local stacks,
-- CI) it returns quietly and the job stays running until the reveal timeout.
create or replace function public.post_player_portrait(p_job_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_url    text;
  v_secret text;
begin
  select decrypted_secret into v_url
    from vault.decrypted_secrets where name = 'player_portrait_url';
  select decrypted_secret into v_secret
    from vault.decrypted_secrets where name = 'player_portrait_secret';

  if v_url is null or v_url = '' then
    return;
  end if;

  perform net.http_post(
    url     := v_url,
    headers := jsonb_build_object(
                 'Content-Type', 'application/json',
                 'Authorization', 'Bearer ' || coalesce(v_secret, '')),
    body    := jsonb_build_object('job_id', p_job_id)
  );
end;
$$;

revoke all on function public.post_player_portrait(uuid) from public, anon, authenticated;

create or replace function public.announce_match_award(p_event_id uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  p public.match_award_polls;
  winner_user uuid;
  award_job uuid;
begin
  select * into p from public.match_award_polls where event_id = p_event_id for update;
  if p.event_id is null or p.result_announced_at is not null or p.closes_at > now() then
    return;
  end if;
  p.winner_participant_id := public.match_award_winner(p_event_id);
  update public.match_award_polls
    set winner_participant_id = p.winner_participant_id, result_announced_at = now()
    where event_id = p_event_id;
  select user_id into winner_user from public.match_award_candidates
    where event_id = p_event_id and participant_id = p.winner_participant_id;
  if winner_user is not null then
    insert into public.push_outbox(user_id, type, event_id)
      values (winner_user, 'match_award_won', p_event_id)
      on conflict do nothing;
    -- The winner's man-of-the-match image, made from his card before the
    -- result is shown (get_match_award holds it as 'announcing' meanwhile).
    -- No card, no image: a guest or a player without one shows at once.
    insert into public.player_portrait_jobs(user_id, kind, event_id, source_url)
      select winner_user, 'award', p_event_id, coalesce(c.portrait_url, u.player_card_url)
      from public.match_award_candidates c
      left join public.users u on u.user_id = c.user_id
      where c.event_id = p_event_id and c.participant_id = p.winner_participant_id
        and coalesce(c.portrait_url, u.player_card_url) is not null
      limit 1
      on conflict do nothing
      returning id into award_job;
    if award_job is not null then
      perform public.post_player_portrait(award_job);
    end if;
  end if;
  insert into public.push_outbox(user_id, type, event_id)
    select v.user_id, 'match_award_result', p_event_id from public.match_award_voters v
    join public.events e on e.id = v.event_id
    where v.event_id = p_event_id and e.cancelled_at is null
      and v.user_id is distinct from winner_user
      and public.is_workspace_member(e.workspace_id, v.user_id)
    on conflict do nothing;
end $$;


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
    'canCheer', revealed and winner is not null and p.closes_at > now() - interval '3 days',
    'cheers', coalesce(cheers, '[]'::jsonb),
    'myCheer', (select jsonb_build_object('emoji', emoji, 'note', note)
      from public.match_award_cheers where event_id=e.id and user_id=uid));
end $$;


notify pgrst, 'reload schema';
