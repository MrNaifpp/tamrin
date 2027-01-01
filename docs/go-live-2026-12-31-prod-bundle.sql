-- Production bundle, 2026-12-31. After docs/go-live-1.10-prod-bundle.sql.
--
-- FIRST deploy the two functions, to the same project:
--   supabase functions deploy send-push --project-ref <ref>
--   supabase functions deploy player-portrait --project-ref <ref>
-- send-push has to know the two new pushes below before the first one is
-- written: a kind it has no words for is marked failed and never sent. It also
-- carries the new words of «نزل التمرين» and of «اكتمل العدد» for whoever has a
-- place, and the name and picture of whoever a push is about. Both work with the
-- database as it was, so there is no hurry between them and this file.
-- player-portrait stops throwing away a player's earlier portraits.
--
-- THEN run this ONCE in that project's SQL editor. Sandbox first, functions and
-- file both, and production after it: the same file works in both, and it had
-- not been run anywhere when it was written. Everything between begin and
-- commit lands together or not at all: if any statement fails, nothing is
-- applied. In both, follow it with docs/go-live-2026-12-31-db-check.sql.
--
-- What it does, for every version of the app, with no update needed:
--   * six pushes to members stop for good: «ودّك تغيّر تقييمه؟» after the man
--     of the match, «تغيير في القائمة» and «باقي مكان» after a withdrawal,
--     «تذكير بتمرينك» twelve hours before, «فلان عليه زخم تقييمات» and
--     «من زمان ما قيّمت»;
--   * a member who registered hears one more thing about the count, «اكتمل
--     العدد», and none of the three before it;
--   * «طلب القطة», and the reminder to one player, reach only who has not paid.
--     Without this file everyone registered gets them, paid or not;
--   * the man of the match's card is read from the player's own profile;
--   * a push about a person begins with his name, «فهد» and then «سجّل في تمرين
--     الخميس», where the payment, lineup and award ones said «لاعب» or «المشرف».
-- And for the next version of the app:
--   * the same pushes show his picture, with the app's icon in its corner. That
--     also needs the app signed with Communication Notifications:
--     docs/PERSON_NOTIFICATIONS.md;
--   * the member list opens player cards;
--   * a vote for the man of the match waits until its three nominees have a
--     card and a place. Whoever is missing one is told at once. After 15
--     minutes the organizer is told who has not finished, and 5 minutes after
--     that the vote goes out anyway. An organizer still on 1.10 opens the vote
--     at once, as today: the server only waits when the app asks it to;
--   * the winner is cheered with any emoji, not only the first six. This one
--     has to be in place before that version is out: without it the server
--     turns away every emoji but the six.
--
-- Applies the 7 migrations below, verbatim from supabase/migrations/, then
-- records them in schema_migrations.
--
-- NOT included, on purpose:
--   20261224100000_hometown_reaches_nominated (a separate piece of work);
--   20260929120000_unpaid_workout_blocks_registration (still held).

begin;

do $$ begin
  if to_regprocedure('public.enqueue_match_award_notifications()') is null
     or to_regclass('public.match_award_boosts') is null
     or to_regprocedure('public.promote_from_waitlist(uuid)') is null then
    raise exception 'Run docs/go-live-1.10-prod-bundle.sql first';
  end if;
end $$;

-- ===== 20261231100000_workspace_member_cards =====
-- The member list opens anyone's player card, not only a registered player's.
--
-- A session's roster has always carried player_card_url, so a card opened from
-- the exercise page and nowhere else: get_workspace never sent it, and a
-- member may read no users row but their own. The card is already shown to the
-- whole group on every roster they appear in, so this hides nothing less.
--
-- Everything else is 20260820110000_workspace_color.sql unchanged. An app from
-- before this ignores the new key, and an app from after it copes without.

create or replace function public.get_workspace(p_workspace_id uuid)
returns json
language plpgsql
security definer
set search_path = public
stable
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then raise exception 'Not authenticated'; end if;
  if not public.is_workspace_member(p_workspace_id, v_uid) then
    raise exception 'Not a workspace member';
  end if;

  return (
    select json_build_object(
      'workspace', row_to_json(w),
      'members', (
        select coalesce(json_agg(json_build_object(
          'user_id', m.user_id,
          'display_name', coalesce(usr.name, au.email),
          'avatar_url', usr.avatar_url,
          'player_card_url', usr.player_card_url,
          'postion', usr.postion,
          'joined_at', m.joined_at,
          'is_owner', m.user_id = w.owner_id
        ) order by (m.user_id = w.owner_id) desc, m.joined_at asc), '[]'::json)
        from public.workspace_members m
        left join public.users usr on usr.user_id = m.user_id
        left join auth.users au on au.id = m.user_id
        where m.workspace_id = w.id
      )
    )
    from public.workspaces w
    where w.id = p_workspace_id
  );
end;
$$;

revoke execute on function public.get_workspace(uuid) from public, anon;
grant execute on function public.get_workspace(uuid) to authenticated;

notify pgrst, 'reload schema';

-- ===== 20261231110000_match_award_shows_his_card =====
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

-- ===== 20261231120000_member_pushes_removed =====
-- Three pushes to members go away for good. Nobody gets them any more.
--
--   match_award_rerate  «ودّك تغيّر تقييمه؟», ten minutes after the man of the
--                       match was announced, to the whole group.
--   seat_refilled       «تغيير في القائمة»: a player left a full exercise and
--                       one came in from the reserve list, to the players
--                       already seated.
--   seat_reopened       «باقي مكان»: a player left a full exercise and his
--                       place is free, to the whole group, seated or not.
--
-- What stays, on purpose: the organizer still hears who left and who took the
-- seat (member_declined), and a reserve player still hears that he is in
-- (waitlist_promoted, waitlist_promoted_unpaid).
--
-- Any order with send-push. Nothing adds these rows after this file, and a
-- send-push without their wording records an older one as failed.

-- ===========================================================================
-- 1. A withdrawal tells the organizer and nobody else
-- ===========================================================================

-- decline_event from 20261217100000, with seat_refilled, the call to
-- announce_seat_reopened and the seat counts only they read taken out.
create or replace function public.decline_event(
  p_event_id uuid,
  p_reason_code text default null,
  p_reason_text text default null
)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_event public.events;
  v_reason_code text := nullif(lower(trim(p_reason_code)), '');
  v_reason_text text := nullif(trim(p_reason_text), '');
  v_removed_participants int := 0;
  v_removed_waitlist int := 0;
  v_promoted uuid;
  v_replacement uuid;
  v_waiters json;
  v_pay record;
begin
  if v_uid is null then raise exception 'Not authenticated'; end if;
  if v_reason_code is not null and v_reason_code !~ '^[a-z0-9_-]{1,50}$' then
    raise exception 'Invalid reason code';
  end if;
  if v_reason_text is not null and char_length(v_reason_text) > 500 then
    raise exception 'Reason text is too long';
  end if;

  select * into v_event from public.events where id = p_event_id for update;
  if v_event.id is null then raise exception 'Event not found'; end if;
  if not public.is_workspace_member(v_event.workspace_id, v_uid) then
    raise exception 'Not a workspace member';
  end if;
  if public.is_workspace_owner(v_event.workspace_id, v_uid) then
    raise exception 'Workspace owner cannot decline an event they administer';
  end if;
  if v_event.published_at is null then raise exception 'Event is not published'; end if;
  if v_event.cancelled_at is not null then raise exception 'Event is cancelled'; end if;
  if coalesce(v_event.end_date, v_event.start_date) < now() then
    raise exception 'Event has ended';
  end if;

  -- Money first. The delete below destroys the link between a seat and what it
  -- cost, so the refund is requested while the rows are still here. Only before
  -- the start; afterwards the seat is freed and nothing goes back.
  if now() < v_event.start_date then
    for v_pay in
      select ep.payment_id as payment_id,
             count(*)::int as seats,
             sum(round(coalesce(ep.paid_price_per_person,
                                v_event.price_per_person) * 100))::int as amount
      from public.event_participants ep
      where ep.event_id = p_event_id
        and (ep.user_id = v_uid or (ep.added_by = v_uid and not ep.guest_only))
        and ep.payment_id is not null
      group by ep.payment_id
    loop
      perform public.request_refund(v_pay.payment_id, v_pay.seats,
                                    v_pay.amount, 'withdrew');
    end loop;
  end if;

  delete from public.event_participants
  where event_id = p_event_id
    and (user_id = v_uid or (added_by = v_uid and not guest_only));
  get diagnostics v_removed_participants = row_count;

  delete from public.event_waitlist
  where event_id = p_event_id and user_id = v_uid;
  get diagnostics v_removed_waitlist = row_count;

  insert into public.event_member_responses
    (event_id, user_id, status, reason_code, reason_text,
     responded_at, updated_at)
  values
    (p_event_id, v_uid, 'declined', v_reason_code, v_reason_text,
     now(), now())
  on conflict (event_id, user_id) do update
  set status = 'declined',
      reason_code = excluded.reason_code,
      reason_text = excluded.reason_text,
      responded_at = excluded.responded_at,
      updated_at = excluded.updated_at;

  -- drain_waitlist, unrolled to learn who took the freed seat first.
  loop
    v_promoted := public.promote_from_waitlist(p_event_id);
    exit when v_promoted is null;
    v_replacement := coalesce(v_replacement, v_promoted);
  end loop;

  -- Leaving the reserve list frees nothing, so the organizer is told it was
  -- the reserve, and by whom. A seat given up, or an invitation turned down,
  -- now names the member too (20261217100000), and the reserve player who
  -- took the seat when there was one.
  if v_removed_participants = 0 and v_removed_waitlist > 0 then
    insert into public.push_outbox (user_id, type, event_id, actor_id)
    values (v_event.creator_id, 'waitlist_left', p_event_id, v_uid);
  else
    insert into public.push_outbox (user_id, type, event_id, actor_id, subject_id)
    values (v_event.creator_id, 'member_declined', p_event_id, v_uid, v_replacement);
  end if;

  select coalesce(json_agg(user_id order by joined_at asc), '[]'::json)
  into v_waiters
  from public.event_waitlist
  where event_id = p_event_id;

  return json_build_object(
    'status', 'declined',
    'event_id', p_event_id,
    'reason_code', v_reason_code,
    'reason_text', v_reason_text,
    'removed_participant_rows', v_removed_participants,
    'removed_waitlist_rows', v_removed_waitlist,
    'waiter_ids', v_waiters
  );
end;
$$;

revoke execute on function public.decline_event(uuid, text, text) from public, anon;
grant execute on function public.decline_event(uuid, text, text) to authenticated;

drop function if exists public.announce_seat_reopened(uuid, uuid, int);

comment on column public.push_outbox.subject_id is
  'A second person the copy names: the reserve player who took a withdrawn seat (member_declined).';

-- ===========================================================================
-- 2. Nothing asks about the man of the match's rating
-- ===========================================================================

-- The schedule first, so the job never runs without its function.
do $$
declare
  v_job record;
begin
  for v_job in
    select jobid from cron.job where jobname = 'match-award-rerate'
  loop
    perform cron.unschedule(v_job.jobid);
  end loop;
end;
$$;

drop function if exists public.enqueue_match_award_rerate_pushes();
-- Asked by that function alone: could the winner be rated at all.
drop function if exists public.is_ratable_in_workspace(uuid, uuid);
drop index if exists public.match_award_rerate_push_once;
-- Only ever said when that push went out.
alter table public.match_award_polls drop column if exists rerate_pushed_at;

notify pgrst, 'reload schema';

-- ===== 20261231130000_match_award_waits_for_nominees =====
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

-- ===== 20261231140000_pushes_reach_who_they_concern =====
-- Every push reaches only the people it has something to say to.
--
--   1. «التمرين بدأ يمتلئ», «نص العدد اكتمل» and «٣ أرباع المقاعد راحت» stop
--      at whoever registered: they are there to bring people in, and he is in.
--      From then on he hears one thing about the count, «اكتمل العدد», worded
--      for him: his place is kept, see you there.
--   2. Three pushes go away for good, for everyone:
--        event_reminder   «تذكير بتمرينك», twelve hours before the exercise.
--        rating_momentum  «فلان عليه زخم تقييمات».
--        rating_reminder  «من زمان ما قيّمت», after fourteen silent days.
--   3. «طلب القطة», and the reminder to one player, reach only people who
--      have not paid. Until now everyone registered got them, paid or not.
--
-- Any order with send-push. An older one words «اكتمل العدد» the same way for
-- everybody, as it does today, and nothing adds the removed rows after this
-- file.

-- Added by 20261231130000 already. Repeated so this file stands on its own.
alter table public.push_outbox
  add column if not exists details jsonb;

-- ===========================================================================
-- 1. The count: news for whoever has no place yet, good news for whoever does
-- ===========================================================================

-- announce_event_fill from 20260928110000. Only its last part, the group,
-- is different.
create or replace function public.announce_event_fill()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_event public.events;
  v_self boolean := false;
  v_guests int := 0;
  v_seated int;
  v_pct int;
  v_thresholds int[];
  v_milestone int;
  v_type text;
begin
  select * into v_event
  from public.events
  where id = new.event_id
  for update;

  -- A draft or skipped session tells nobody. Its seats are still marked, so
  -- they cannot surface later inside somebody's next tap.
  if v_event.published_at is null or v_event.cancelled_at is not null then
    update public.event_participants
    set registration_announced = true
    where event_id = v_event.id and not registration_announced;
    return null;
  end if;

  -- What this tap added. The trigger is deferred to commit and the event row
  -- is locked, so the unannounced seats are exactly this transaction's. Only a
  -- member's own tap is announced: the organizer's and the system's are not.
  if v_uid is not null and v_uid is distinct from v_event.creator_id then
    select
      coalesce(bool_or(ep.user_id = v_uid), false),
      count(*) filter (where ep.user_id is null and ep.added_by = v_uid)
    into v_self, v_guests
    from public.event_participants ep
    where ep.event_id = v_event.id
      and not ep.registration_announced
      and ep.payment_status in ('pending', 'confirmed');
  end if;

  -- Every later run in this transaction finds nothing, which is what makes
  -- it one push per tap however many seats the tap inserted.
  update public.event_participants
  set registration_announced = true
  where event_id = v_event.id and not registration_announced;

  -- Milestones, unchanged from 20260827110000. Without a cap there is no
  -- percentage, but there are still registrations.
  if v_event.max_participants is not null then
    select count(*) into v_seated
    from public.event_participants ep
    where ep.event_id = v_event.id
      and ep.payment_status in ('pending', 'confirmed');

    v_pct := (v_seated * 100) / v_event.max_participants;

    v_thresholds := case
      when v_event.max_participants >= 8 then array[25, 50, 75, 100]
      else array[50, 100]
    end;

    select max(t) into v_milestone
    from unnest(v_thresholds) as t
    where t <= v_pct and t > v_event.fill_notified_pct;

    if v_milestone is not null then
      update public.events
      set fill_notified_pct = v_milestone
      where id = v_event.id;

      v_type := case v_milestone
        when 100 then 'event_full'
        else 'event_fill_' || v_milestone::text
      end;
    end if;
  end if;

  -- The organizer: one push per tap, carrying the milestone when it crossed
  -- one. Never for the organizer's own taps, which spend the milestone
  -- silently as before.
  if v_uid is distinct from v_event.creator_id then
    if v_self then
      insert into public.push_outbox
        (user_id, type, event_id, actor_id, guest_count, fill_pct)
      values
        (v_event.creator_id, 'member_registered', v_event.id,
         v_uid, v_guests, v_milestone);
    elsif v_guests > 0 then
      insert into public.push_outbox
        (user_id, type, event_id, actor_id, guest_count, fill_pct)
      values
        (v_event.creator_id, 'member_added_guests', v_event.id,
         v_uid, v_guests, v_milestone);
    elsif v_milestone is not null then
      insert into public.push_outbox (user_id, type, event_id)
      values (v_event.creator_id, v_type, v_event.id);
    end if;
  end if;

  -- The group, less the organizer, who already heard above. A system insert
  -- (the weekly roll-over carrying seats) has no one who crossed it and tells
  -- only the organizer.
  --
  -- 25, 50 and 75 go to whoever still has a place to take. A member with a
  -- seat has done his part, and so has one who asked for a seat and waits for
  -- the organizer's answer.
  --
  -- Full goes to everyone. A member with a seat hears that his place is kept
  -- (details.seated picks those words in send-push), including the one whose
  -- tap filled it. One who filled it with guests alone just saw it happen.
  if v_milestone is not null and v_uid is not null then
    insert into public.push_outbox (user_id, type, event_id, details)
    select wm.user_id, v_type, v_event.id,
           case when v_milestone = 100 and mine.seated
                then jsonb_build_object('seated', true) end
    from public.workspace_members wm
    cross join lateral (
      select
        exists (
          select 1 from public.event_participants ep
          where ep.event_id = v_event.id
            and ep.user_id = wm.user_id
            and ep.payment_status in ('pending', 'confirmed')
        ) as seated,
        exists (
          select 1 from public.event_registration_requests r
          where r.event_id = v_event.id
            and r.user_id = wm.user_id
            and r.status = 'pending'
        ) as asked
    ) mine
    where wm.workspace_id = v_event.workspace_id
      and wm.user_id is distinct from v_event.creator_id
      and case
            when v_milestone = 100 then
              mine.seated or wm.user_id is distinct from v_uid
            else
              not mine.seated and not mine.asked
              and wm.user_id is distinct from v_uid
          end;
  end if;

  return null;
end;
$$;

revoke execute on function public.announce_event_fill()
  from public, anon, authenticated;

comment on column public.push_outbox.details is
  'What the words of a push need beyond the usual columns: who is missing what (match_award_nominated, match_award_waiting), and {"seated": true} on an event_full for a member who has a place.';

-- ===========================================================================
-- 2. Nobody is reminded of his exercise, nor asked to rate
-- ===========================================================================

-- The schedules first, so no job ever runs without its function.
do $$
declare
  v_job record;
begin
  for v_job in
    select jobid from cron.job
    where jobname in ('event-reminders-am', 'event-reminders-pm', 'rating-reminders')
       or command ilike '%enqueue_event_reminders%'
       or command ilike '%enqueue_rating_reminders%'
  loop
    perform cron.unschedule(v_job.jobid);
  end loop;
end;
$$;

drop function if exists public.enqueue_event_reminders();
-- Left in place: 20260628100200 put it on a table every client reads.
comment on column public.events.reminder_sent_at is
  'Unused since 20261231140000, which removed the twelve-hour reminder it marked.';

drop trigger if exists trg_announce_rating_momentum on public.player_ratings;
drop trigger if exists trg_announce_rating_momentum on public.volleyball_ratings;
drop function if exists public.announce_rating_momentum();
-- Asked by that trigger alone: which exercise the push should open.
drop function if exists public.rating_push_event_id(uuid, uuid);
drop function if exists public.enqueue_rating_reminders();
-- When each of the two last went out, and nothing else.
drop table if exists public.rating_momentum_marks;
drop table if exists public.rating_reminder_marks;

-- ===========================================================================
-- 3. The share is asked only of whoever owes it
-- ===========================================================================

-- Who still owes for an exercise, one definition for both reminders.
--
-- A seat is owed for while it is pending and undeclared. One declared paid is
-- waiting for the organizer, not for the player, and asking him again tells
-- him his payment was not seen. A guest's seat is owed by the member who
-- brought him, exactly as unpaid_debt_event counts it. A name the organizer
-- typed in is nobody's debt: there is no account behind it.
create or replace function public.event_unpaid_payers(p_event_id uuid)
returns setof uuid
language sql
stable
security definer
set search_path = public
as $$
  select distinct coalesce(ep.user_id, ep.added_by)
  from public.event_participants ep
  join public.events e on e.id = ep.event_id
  where ep.event_id = p_event_id
    and coalesce(e.total_price, 0) > 0
    and ep.payment_status = 'pending'
    and ep.payment_declared_at is null
    and not ep.added_manually
    and coalesce(ep.user_id, ep.added_by) is not null;
$$;

revoke execute on function public.event_unpaid_payers(uuid)
  from public, anon, authenticated;

comment on function public.event_unpaid_payers(uuid) is
  'Accounts that still owe a share of this exercise: their own seat or a guest''s is pending and they have not said they paid.';

-- remind_event_members from 20260807110000. 'register' is untouched;
-- 'payment' no longer reaches every seated player, only those who owe.
create or replace function public.remind_event_members(
  p_event_id uuid,
  p_kind text
)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_cooldown constant interval := interval '1 hour';
  v_event public.events;
  v_last_sent timestamptz;
  v_next_allowed timestamptz;
  v_push_type text;
  v_sent int := 0;
begin
  if v_uid is null then raise exception 'Not authenticated'; end if;
  if p_kind not in ('register', 'payment') then
    raise exception 'Unknown reminder kind: %', p_kind;
  end if;

  select * into v_event from public.events where id = p_event_id for update;
  if v_event.id is null then raise exception 'Event not found'; end if;
  if not public.is_workspace_owner(v_event.workspace_id, v_uid) then
    raise exception 'Only the workspace owner can remind members';
  end if;
  if v_event.cancelled_at is not null then
    return json_build_object('status', 'cancelled');
  end if;
  -- Nobody can act on a reminder for an exercise they cannot see yet.
  if v_event.published_at is null then
    return json_build_object('status', 'not_published');
  end if;

  v_last_sent := case p_kind
    when 'register' then v_event.register_reminder_sent_at
    else v_event.payment_reminder_sent_at
  end;
  v_next_allowed := v_last_sent + v_cooldown;
  if v_last_sent is not null and v_next_allowed > now() then
    return json_build_object('status', 'too_soon', 'next_allowed_at', v_next_allowed);
  end if;

  v_push_type := case p_kind
    when 'register' then 'registration_reminder'
    else 'payment_reminder'
  end;

  if p_kind = 'register' then
    with recipients as (
      select wm.user_id
      from public.workspace_members wm
      where wm.workspace_id = v_event.workspace_id
        and wm.user_id <> v_uid
        and not exists (
          select 1 from public.event_participants ep
          where ep.event_id = v_event.id and ep.user_id = wm.user_id
        )
    ),
    enqueued as (
      insert into public.push_outbox (user_id, type, event_id)
      select user_id, v_push_type, v_event.id from recipients
      returning 1
    )
    select count(*) into v_sent from enqueued;
  else
    with enqueued as (
      insert into public.push_outbox (user_id, type, event_id)
      select payer, v_push_type, v_event.id
      from public.event_unpaid_payers(v_event.id) as payer
      where payer <> v_uid
      returning 1
    )
    select count(*) into v_sent from enqueued;
  end if;

  -- No recipients is not a failure, but it must not start a cooldown either:
  -- the organizer should be free to try again once someone joins.
  if v_sent = 0 then
    return json_build_object('status', 'no_recipients');
  end if;

  if p_kind = 'register' then
    update public.events set register_reminder_sent_at = now() where id = v_event.id;
  else
    update public.events set payment_reminder_sent_at = now() where id = v_event.id;
  end if;

  return json_build_object(
    'status', 'sent',
    'recipients', v_sent,
    'next_allowed_at', now() + v_cooldown
  );
end;
$$;

revoke execute on function public.remind_event_members(uuid, text) from public, anon;
grant execute on function public.remind_event_members(uuid, text) to authenticated;

-- remind_participant_payment from 20260807100500, with one more answer:
-- already_paid. App versions before it show their general failure message for
-- a status they do not know, and send nothing either way.
create or replace function public.remind_participant_payment(
  p_event_id uuid,
  p_participant_id uuid
)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_cooldown constant interval := interval '1 hour';
  v_event public.events;
  v_participant public.event_participants;
  v_next_allowed timestamptz;
begin
  if v_uid is null then raise exception 'Not authenticated'; end if;

  select * into v_event from public.events where id = p_event_id;
  if v_event.id is null then raise exception 'Event not found'; end if;
  if not public.is_workspace_owner(v_event.workspace_id, v_uid) then
    raise exception 'Only the workspace owner can send payment reminders';
  end if;
  if v_event.cancelled_at is not null then
    return json_build_object('status', 'cancelled');
  end if;

  select * into v_participant
  from public.event_participants
  where id = p_participant_id and event_id = p_event_id
  for update;

  if v_participant.id is null then
    return json_build_object('status', 'not_found');
  end if;
  -- Guests and manually seated players have no account and no device token.
  if v_participant.user_id is null then
    return json_build_object('status', 'no_account');
  end if;
  if v_participant.user_id = v_uid then
    return json_build_object('status', 'is_self');
  end if;
  -- Before the cooldown: once he pays, how long ago he was asked is no answer.
  if not exists (
    select 1 from public.event_unpaid_payers(p_event_id) as payer
    where payer = v_participant.user_id
  ) then
    return json_build_object('status', 'already_paid');
  end if;

  v_next_allowed := v_participant.payment_reminder_sent_at + v_cooldown;
  if v_participant.payment_reminder_sent_at is not null and v_next_allowed > now() then
    return json_build_object('status', 'too_soon', 'next_allowed_at', v_next_allowed);
  end if;

  update public.event_participants
  set payment_reminder_sent_at = now()
  where id = v_participant.id;

  insert into public.push_outbox (user_id, type, event_id)
  values (v_participant.user_id, 'payment_reminder', p_event_id);

  return json_build_object(
    'status', 'sent',
    'next_allowed_at', now() + v_cooldown
  );
end;
$$;

revoke execute on function public.remind_participant_payment(uuid, uuid) from public, anon;
grant execute on function public.remind_participant_payment(uuid, uuid) to authenticated;

notify pgrst, 'reload schema';

-- ===== 20261231150000_match_award_any_emoji =====
-- A cheer for the man of the match takes any emoji, not only the first six.
--
-- The app now opens every emoji there is, with the six still offered first.
-- The column stays what it was, one emoji and nothing else: words belong in the
-- note, which has its own limit and is shown as words.
--
-- One emoji can be several characters: a picture with the selector that colours
-- it or a skin tone, a few pictures joined into one, the two letters of a flag,
-- the digit of a keycap. The longest in Unicode 16 is ten, so sixteen leaves
-- room for those to come.

alter table public.match_award_cheers
  drop constraint if exists match_award_cheers_emoji_check;

do $$
declare
  picture constant text :=
    '[\u00A9\u00AE\u203C\u2049\u2122\u2139\u2194-\u2199\u21A9\u21AA\u231A-\u23FF\u24C2\u25AA-\u27BF'
    || '\u2934\u2935\u2B05-\u2B55\u3030\u303D\u3297\u3299'
    || '\U0001F004-\U0001F1E5\U0001F200-\U0001F3FA\U0001F400-\U0001FAFF]'
    || '[\uFE0F\U0001F3FB-\U0001F3FF]?';
begin
  execute format(
    'alter table public.match_award_cheers
       add constraint match_award_cheers_emoji_check
       check (char_length(emoji) <= 16 and emoji ~ %L)',
    '^('
    || picture || '(\u200D' || picture || ')*'          -- 🔥, ❤️‍🔥
    || '|\U0001F3F4[\U000E0061-\U000E007F]+'            -- 🏴󠁧󠁢󠁥󠁮󠁧󠁿, a flag spelled out
    || '|[\U0001F1E6-\U0001F1FF]{2}'                    -- 🇸🇦
    || '|[0-9#*]\uFE0F?\u20E3'                          -- 1️⃣
    || ')$');
end $$;

-- ===== 20270101100000_pushes_say_who_is_behind_them =====
-- A push about a person says who he is.
--
-- The app shows his picture on it, and the words begin with his name: send-push
-- does both for any row that carries actor_id. Nine kinds carried it already
-- (member_registered and the others about the roster and the group). The rest
-- said «لاعب» or «المشرف», though somebody was behind every one of them:
--
--   * whoever made the call, for the twelve kinds named below: the player who
--     says he has paid, the organizer who confirms it, whoever reacted;
--   * the player who paid by card. Moyasar makes that call, not him;
--   * the one nominee a vote is waiting for. The minute job makes that call.
--
-- It is filled in here, as the row is written, and not in the dozen functions
-- that write one: none of them changes, the money ones least of all.
--
-- Nothing new is told to anyone. The app already shows the group who
-- registered, who reacted and who cheered, and the organizer who owes. The
-- kinds left out are left out on purpose: waitlist_promoted never says who gave
-- up the seat, and match_award_result never says who won.
--
-- Any order with send-push. An older one has no words for these names and
-- ignores them; a newer one without this file words those kinds without a name.

create or replace function public.name_who_is_behind_push()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.actor_id is not null then return new; end if;

  new.actor_id := case
    when new.type in (
      'registration_requested', 'registration_accepted', 'registration_reacted',
      'payment_submitted', 'payment_declared', 'payment_confirmed', 'payment_rejected',
      'payment_reminder', 'lineup_thought_reacted', 'lineup_thought_replied',
      'match_award_nominated', 'match_award_cheered'
    ) then auth.uid()
    -- settle_payment stamps paid_at in this same transaction, so now() finds
    -- the payment it has just settled and no other.
    when new.type = 'payment_paid' then (
      select p.user_id from public.payments p
      where p.event_id = new.event_id and p.status = 'paid' and p.paid_at = now()
      limit 1
    )
    when new.type = 'match_award_waiting' then (
      select min(m.user_id::text)::uuid from public.match_award_missing(new.event_id) m
      having count(*) = 1
    )
  end;

  -- Nobody is told about himself: an organizer may be his own nominee.
  if new.actor_id = new.user_id then new.actor_id := null; end if;
  return new;
end;
$$;

revoke all on function public.name_who_is_behind_push() from public, anon, authenticated;

drop trigger if exists trg_name_who_is_behind_push on public.push_outbox;
create trigger trg_name_who_is_behind_push
  before insert on public.push_outbox
  for each row execute function public.name_who_is_behind_push();

-- ===== record what ran =====
insert into supabase_migrations.schema_migrations (version, name) values
  ('20261231100000', 'workspace_member_cards'),
  ('20261231110000', 'match_award_shows_his_card'),
  ('20261231120000', 'member_pushes_removed'),
  ('20261231130000', 'match_award_waits_for_nominees'),
  ('20261231140000', 'pushes_reach_who_they_concern'),
  ('20261231150000', 'match_award_any_emoji'),
  ('20270101100000', 'pushes_say_who_is_behind_them')
on conflict (version) do nothing;

commit;
