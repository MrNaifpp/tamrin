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
