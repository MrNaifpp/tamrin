-- Three pushes that send people back to the ratings.
--
-- All text kinds in push_outbox.type (the column has no check constraint;
-- send-push/copy.ts is the list of kinds it knows):
--
--   rating_momentum     three teammates rated one player   -> the group, but the
--                       within 24 hours                       player and whoever
--                                                             rated him in those 24h
--   match_award_rerate  10 minutes after man of the match  -> the group, but the
--                       is announced                          winner
--   rating_reminder     a member has rated nobody for      -> that member
--                       14 days while his group played
--
-- Nothing here names a rater. A rating stays anonymous: the momentum push
-- names the player who was rated and the group, never who rated him or how.
--
-- Tap routing. The app opens `event_id` and nothing else
-- (Sirr/core/push/PushAppDelegate.swift), and the roster of an exercise is
-- where a player sheet, and its rating, is one tap away. So every row carries
-- an exercise: the man-of-the-match match itself, or for the other two the
-- most recent exercise the group played (rating_push_event_id below).
--
-- rating_momentum and rating_reminder also carry workspace_id, for copy that
-- names the group. apnsData (send-push/apns.ts) then puts workspace_id beside
-- event_id in the payload, which only makes an open app refresh its feed.
--
-- Deploy send-push first. A row of a kind the function has no copy for is
-- recorded failed and never retried.

comment on column public.push_outbox.workspace_id is
  'The group a push is about, for copy that names it (workspace_join_requested, workspace_join_accepted, rating_momentum, rating_reminder). Null on the pushes about an exercise alone.';

-- ===========================================================================
-- 1. Helpers
-- ===========================================================================

-- Where a rating push lands: the latest exercise of the group that has ended,
-- preferring one the player held a seat in, so his card is on that roster.
-- Falls back to the group's next exercise, then to nothing (the tap opens the
-- app).
create or replace function public.rating_push_event_id(
  p_workspace_id uuid,
  p_user_id uuid default null
)
returns uuid
language sql
security definer
set search_path = public
stable
as $$
  select coalesce(
    (
      select e.id
      from public.events e
      where e.workspace_id = p_workspace_id
        and e.published_at is not null
        and e.cancelled_at is null
        and coalesce(e.end_date, e.start_date) <= now()
      order by
        (p_user_id is not null and exists (
          select 1 from public.event_participants ep
          where ep.event_id = e.id
            and ep.user_id = p_user_id
            and ep.payment_status in ('pending', 'confirmed')
        )) desc,
        e.start_date desc,
        e.id
      limit 1
    ),
    public.next_workspace_event_id(p_workspace_id)
  );
$$;

revoke execute on function public.rating_push_event_id(uuid, uuid)
  from public, anon, authenticated;

-- Whether teammates can rate this player in this group right now: the group
-- plays a sport with ratings and the player has a position in it. Without one
-- the rating sheet answers position_required, and a push asking to rate him
-- would lead nowhere.
create or replace function public.is_ratable_in_workspace(
  p_workspace_id uuid,
  p_user_id uuid
)
returns boolean
language sql
security definer
set search_path = public
stable
as $$
  select coalesce((
    select case w.sport
      when 'soccer' then coalesce(trim(u.postion), '') in ('حارس', 'دفاع', 'وسط', 'هجوم')
      when 'volleyball' then exists (
        select 1 from public.user_sports us
        where us.user_id = p_user_id
          and us.sport = 'volleyball'
          and us.position = any(public.sport_positions('volleyball'))
      )
      else false
    end
    from public.workspaces w
    left join public.users u on u.user_id = p_user_id
    where w.id = p_workspace_id
  ), false);
$$;

revoke execute on function public.is_ratable_in_workspace(uuid, uuid)
  from public, anon, authenticated;

-- ===========================================================================
-- 2. «عليه زخم تقييمات»
-- ===========================================================================

-- When the group last heard about one player's momentum. One row per player
-- per group; the push goes out again only once a week has passed.
create table if not exists public.rating_momentum_marks (
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  ratee_id uuid not null references auth.users(id) on delete cascade,
  sent_at timestamptz not null,
  primary key (workspace_id, ratee_id)
);
alter table public.rating_momentum_marks enable row level security;
revoke all on public.rating_momentum_marks from public, anon, authenticated;

-- After every rating written, football or volleyball. A rating row is one per
-- (group, rater, player) and its updated_at moves only when the scores do
-- (both submit RPCs skip a no-op update), so "rows of this player touched in
-- the last 24 hours" is "different teammates who rated or re-rated him in the
-- last 24 hours". Three of them is momentum.
--
-- Concurrency: both submit RPCs hold an advisory lock per (group, player)
-- before writing, so two raters of one player never count at the same time.
-- The mark is claimed with a conditional upsert anyway, so a second path
-- that skips the lock still cannot send the push twice.
create or replace function public.announce_rating_momentum()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_window constant interval := interval '24 hours';
  v_count int;
  v_claimed boolean;
  v_event_id uuid;
begin
  if not public.is_workspace_member(new.workspace_id, new.ratee_id) then
    return null;
  end if;

  select count(*) into v_count
  from (
    select rater_id from public.player_ratings
    where workspace_id = new.workspace_id and ratee_id = new.ratee_id
      and updated_at > now() - v_window
    union all
    select rater_id from public.volleyball_ratings
    where workspace_id = new.workspace_id and ratee_id = new.ratee_id
      and updated_at > now() - v_window
  ) recent;
  if v_count < 3 then
    return null;
  end if;

  insert into public.rating_momentum_marks (workspace_id, ratee_id, sent_at)
  values (new.workspace_id, new.ratee_id, now())
  on conflict (workspace_id, ratee_id) do update
    set sent_at = excluded.sent_at
    where rating_momentum_marks.sent_at <= now() - interval '7 days'
  returning true into v_claimed;
  if v_claimed is null then
    return null;
  end if;

  v_event_id := public.rating_push_event_id(new.workspace_id, new.ratee_id);

  -- Everyone the push could send to the rating sheet. Not the player: the
  -- push asks others to rate him. Not the teammates who just rated him: they
  -- made the momentum, and asking them again is asking for the same answer.
  insert into public.push_outbox (user_id, type, event_id, actor_id, workspace_id)
  select wm.user_id, 'rating_momentum', v_event_id, new.ratee_id, new.workspace_id
  from public.workspace_members wm
  where wm.workspace_id = new.workspace_id
    and wm.user_id <> new.ratee_id
    and not exists (
      select 1 from public.player_ratings r
      where r.workspace_id = new.workspace_id and r.ratee_id = new.ratee_id
        and r.rater_id = wm.user_id and r.updated_at > now() - v_window
    )
    and not exists (
      select 1 from public.volleyball_ratings r
      where r.workspace_id = new.workspace_id and r.ratee_id = new.ratee_id
        and r.rater_id = wm.user_id and r.updated_at > now() - v_window
    );
  return null;
end;
$$;

revoke execute on function public.announce_rating_momentum()
  from public, anon, authenticated;

drop trigger if exists trg_announce_rating_momentum on public.player_ratings;
create trigger trg_announce_rating_momentum
  after insert or update on public.player_ratings
  for each row
  execute function public.announce_rating_momentum();

drop trigger if exists trg_announce_rating_momentum on public.volleyball_ratings;
create trigger trg_announce_rating_momentum
  after insert or update on public.volleyball_ratings
  for each row
  execute function public.announce_rating_momentum();

-- ===========================================================================
-- 3. «ودّك تغيّر تقييمه؟» after man of the match
-- ===========================================================================

-- When the re-rate push went out for a poll. Null until then.
alter table public.match_award_polls
  add column if not exists rerate_pushed_at timestamptz;

-- One per person per match, whatever a retry or a second cron run does.
create unique index if not exists match_award_rerate_push_once
  on public.push_outbox (event_id, type, user_id)
  where type = 'match_award_rerate';

-- Once a minute. Ten minutes after the result: the winner's walkout and the
-- team's cheers have had their moment, and the level he played at is still
-- fresh. A poll announced over an hour ago is passed over, so a deploy, or a
-- cron that was down, does not reach back into old matches.
create or replace function public.enqueue_match_award_rerate_pushes()
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_poll record;
begin
  for v_poll in
    select p.event_id, c.user_id as winner_user, e.workspace_id,
           e.cancelled_at
    from public.match_award_polls p
    join public.events e on e.id = p.event_id
    left join public.match_award_candidates c
      on c.event_id = p.event_id and c.participant_id = p.winner_participant_id
    where p.rerate_pushed_at is null
      and p.result_announced_at is not null
      and p.result_announced_at <= now() - interval '10 minutes'
      and p.result_announced_at > now() - interval '1 hour'
    for update of p skip locked
  loop
    update public.match_award_polls
      set rerate_pushed_at = now()
      where event_id = v_poll.event_id;

    -- A guest won (no account to rate), the match was called off since, the
    -- winner left the group or cannot be rated there: nothing to ask.
    if v_poll.winner_user is null
       or v_poll.cancelled_at is not null
       or not public.is_workspace_member(v_poll.workspace_id, v_poll.winner_user)
       or not public.is_ratable_in_workspace(v_poll.workspace_id, v_poll.winner_user) then
      continue;
    end if;

    -- The whole group, organizer included, played in it or not: everyone can
    -- rate a teammate. The winner has match_award_won already.
    insert into public.push_outbox (user_id, type, event_id, actor_id)
    select wm.user_id, 'match_award_rerate', v_poll.event_id, v_poll.winner_user
    from public.workspace_members wm
    where wm.workspace_id = v_poll.workspace_id
      and wm.user_id <> v_poll.winner_user
    on conflict do nothing;
  end loop;
end;
$$;

revoke execute on function public.enqueue_match_award_rerate_pushes()
  from public, anon, authenticated;

-- ===========================================================================
-- 4. «من زمان ما قيّمت»
-- ===========================================================================

-- When a member was last reminded. One row per person, across all his groups:
-- the reminder is about him, not about a group.
create table if not exists public.rating_reminder_marks (
  user_id uuid primary key references auth.users(id) on delete cascade,
  sent_at timestamptz not null
);
alter table public.rating_reminder_marks enable row level security;
revoke all on public.rating_reminder_marks from public, anon, authenticated;

-- Once a day. A member is reminded when, all at once:
--   * he has written no rating in any group for 14 days (never counts too),
--   * he has been in the group for at least 14 days, so «من زمان» is true,
--   * the group plays a sport with ratings, and an exercise of it ended in
--     the last 14 days with at least one other member seated: someone he
--     could have rated,
--   * he was not reminded in the last 14 days.
-- One push per person, about the group whose exercise ended last, landing on
-- that exercise's roster. Returns how many were queued.
create or replace function public.enqueue_rating_reminders()
returns int
language plpgsql
security definer
set search_path = public
as $$
declare
  v_window constant interval := interval '14 days';
  v_pick record;
  v_claimed boolean;
  v_sent int := 0;
begin
  for v_pick in
    select distinct on (wm.user_id) wm.user_id, wm.workspace_id, e.id as event_id
    from public.workspace_members wm
    join public.workspaces w on w.id = wm.workspace_id
    join public.events e on e.workspace_id = wm.workspace_id
    where w.sport in ('soccer', 'volleyball')
      and wm.joined_at <= now() - v_window
      and e.published_at is not null
      and e.cancelled_at is null
      and coalesce(e.end_date, e.start_date) > now() - v_window
      and coalesce(e.end_date, e.start_date) <= now()
      and exists (
        select 1
        from public.event_participants ep
        join public.workspace_members teammate
          on teammate.workspace_id = wm.workspace_id and teammate.user_id = ep.user_id
        where ep.event_id = e.id
          and ep.user_id <> wm.user_id
          and ep.payment_status in ('pending', 'confirmed')
      )
      and not exists (
        select 1 from public.player_ratings r
        where r.rater_id = wm.user_id and r.updated_at > now() - v_window
      )
      and not exists (
        select 1 from public.volleyball_ratings r
        where r.rater_id = wm.user_id and r.updated_at > now() - v_window
      )
      and not exists (
        select 1 from public.rating_reminder_marks m
        where m.user_id = wm.user_id and m.sent_at > now() - v_window
      )
    order by wm.user_id, coalesce(e.end_date, e.start_date) desc, e.id
  loop
    v_claimed := null;
    insert into public.rating_reminder_marks (user_id, sent_at)
    values (v_pick.user_id, now())
    on conflict (user_id) do update
      set sent_at = excluded.sent_at
      where rating_reminder_marks.sent_at <= now() - v_window
    returning true into v_claimed;
    if v_claimed is null then
      continue;
    end if;

    insert into public.push_outbox (user_id, type, event_id, workspace_id)
    values (v_pick.user_id, 'rating_reminder', v_pick.event_id, v_pick.workspace_id);
    v_sent := v_sent + 1;
  end loop;
  return v_sent;
end;
$$;

revoke execute on function public.enqueue_rating_reminders()
  from public, anon, authenticated;

-- ===========================================================================
-- 5. Schedules
-- ===========================================================================

-- Unschedule by name first: this file is re-applied on every local rebuild,
-- and cron.schedule refuses a duplicate job name. Same shape as
-- retry-pending-refunds (20260922120000).
--
-- rating-reminders at 16:00 UTC, 19:00 in Riyadh: after work, before most
-- evening exercises, and a different hour from the 17:00 event reminders.
do $$
declare
  v_job record;
begin
  for v_job in
    select jobid from cron.job
    where jobname in ('match-award-rerate', 'rating-reminders')
  loop
    perform cron.unschedule(v_job.jobid);
  end loop;

  perform cron.schedule(
    'match-award-rerate',
    '* * * * *',
    $cron$select public.enqueue_match_award_rerate_pushes();$cron$
  );
  perform cron.schedule(
    'rating-reminders',
    '0 16 * * *',
    $cron$select public.enqueue_rating_reminders();$cron$
  );
end;
$$;

notify pgrst, 'reload schema';
