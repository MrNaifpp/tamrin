-- Man of the match: no generated image. The award card carries the winner's
-- own player-card photo, so the result no longer asks the player-portrait
-- Edge Function (OpenAI) for one, and no longer waits for it.
--
-- announce_match_award is re-issued whole: the body is that of
-- 20261209110000_match_award_portraits.sql without the award job. With no
-- job, get_match_award reveals the result as soon as it is announced and
-- winnerAwardImageURL stays null; get_match_award itself is unchanged.
-- Push enqueueing is unchanged. The match_award_boost trigger still fires on
-- the poll update.

create or replace function public.announce_match_award(p_event_id uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  p public.match_award_polls;
  winner_user uuid;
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
  end if;
  insert into public.push_outbox(user_id, type, event_id)
    select v.user_id, 'match_award_result', p_event_id from public.match_award_voters v
    join public.events e on e.id = v.event_id
    where v.event_id = p_event_id and e.cancelled_at is null
      and v.user_id is distinct from winner_user
      and public.is_workspace_member(e.workspace_id, v.user_id)
    on conflict do nothing;
end $$;

notify pgrst, 'reload schema';
