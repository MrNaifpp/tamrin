-- The reserve list speaks up, and a full exercise that opens again tells the
-- group.
--
-- Three pushes, all text kinds in push_outbox.type:
--   member_waitlisted  a member took a reserve place      -> the organizer, by name
--   waitlist_left      a member gave a reserve place up   -> the organizer, by name
--   seat_reopened      a seat is free on an exercise that -> everyone in the group
--                      had been announced full               but who left and the organizer
--
-- The first one reverses a recorded decision
-- (docs/superpowers/specs/2026-09-28-registration-pushes-design.md, "Waitlist
-- joins: no push. A waitlist row takes no seat"). It still takes no seat; the
-- organizer asked to see the queue forming anyway.
--
-- Joining is a trigger and leaving is not, on purpose. Three paths insert into
-- event_waitlist (register_event_seat_direct on a full exercise, join_waitlist,
-- the member's own RLS insert) and a fourth added later must not be able to
-- forget, which is the argument 20260827110000 made for seats. A delete says
-- far less: a promotion deletes the row, so does taking a seat, an accepted
-- request and leaving the group. Only the two functions a member withdraws
-- through know that he meant it.
--
-- seat_reopened lives in decline_event alone, the one door the iOS app and the
-- web app withdraw through. leave_event and cancel_pending are left as
-- 20260830150000 wrote them: nothing a member can reach calls them any more
-- (a dead legacy page on iOS, an unused wrapper on the web).
--
-- Deploy send-push first. A row of a kind the function has no copy for is
-- recorded failed and never retried.

-- ===========================================================================
-- 1. A reserve place taken
-- ===========================================================================

create or replace function public.announce_waitlist_join()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_event public.events;
begin
  -- Only a member's own tap. The organizer sending the overflow of a manual
  -- list to the queue (update_event_registration_settings) is his own doing,
  -- and a system insert has nobody to name.
  if v_uid is null or new.user_id is distinct from v_uid then
    return null;
  end if;

  select * into v_event from public.events where id = new.event_id;
  if v_event.id is null
     or v_event.published_at is null
     or v_event.cancelled_at is not null
     or v_event.creator_id = v_uid then
    return null;
  end if;

  insert into public.push_outbox (user_id, type, event_id, actor_id)
  values (v_event.creator_id, 'member_waitlisted', v_event.id, v_uid);
  return null;
end;
$$;

revoke execute on function public.announce_waitlist_join()
  from public, anon, authenticated;

-- A second tap is `on conflict do nothing`, which inserts no row and so fires
-- nothing: one place, one push.
drop trigger if exists trg_announce_waitlist_join on public.event_waitlist;
create trigger trg_announce_waitlist_join
  after insert on public.event_waitlist
  for each row
  execute function public.announce_waitlist_join();

-- ===========================================================================
-- 2. A seat free again after «اكتمل العدد»
-- ===========================================================================

-- Called after drain_waitlist, never from a delete trigger: whether a seat is
-- left depends on whether a waiter just took it.
--
-- p_seats_before is the seat count the caller read before it deleted anything.
-- It is what keeps this to the moment the exercise stops being full: a second
-- withdrawal while a seat is already open says nothing new.
--
-- Only reads events.fill_notified_pct. The mark stays a high-water mark, so
-- «اكتمل العدد» still goes out once per exercise (20260928110000).
create or replace function public.announce_seat_reopened(
  p_event_id uuid,
  p_actor_id uuid,
  p_seats_before int
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_event public.events;
  v_seats int;
begin
  select * into v_event from public.events where id = p_event_id;
  if v_event.id is null
     or v_event.published_at is null
     or v_event.cancelled_at is not null
     -- A locked exercise has a seat nobody can take.
     or v_event.registration_locked
     or v_event.max_participants is null
     -- The group was never told it was full, so "a place is left" is no news.
     or v_event.fill_notified_pct < 100
     -- Not full a moment ago: the organizer raised the cap, or a seat was
     -- already open.
     or p_seats_before < v_event.max_participants
     -- Nobody hurries to an exercise that has kicked off.
     or v_event.start_date <= now() then
    return;
  end if;

  select count(*) into v_seats
  from public.event_participants
  where event_id = p_event_id
    and payment_status in ('pending', 'confirmed');
  -- The reserve list took it: that player has his own push, and no place is left.
  if v_seats >= v_event.max_participants then
    return;
  end if;

  -- The same audience as «اكتمل العدد»: the whole group, seated or not. The
  -- organizer is left out because member_declined already told him.
  insert into public.push_outbox (user_id, type, event_id)
  select wm.user_id, 'seat_reopened', p_event_id
  from public.workspace_members wm
  where wm.workspace_id = v_event.workspace_id
    and wm.user_id is distinct from p_actor_id
    and wm.user_id is distinct from v_event.creator_id;
end;
$$;

revoke execute on function public.announce_seat_reopened(uuid, uuid, int)
  from public, anon, authenticated;

-- ===========================================================================
-- 3. decline_event tells the two withdrawals apart
-- ===========================================================================

-- Reissued from 20260922110000_refund_triggers, the live body: the guards, the
-- refund loop, the deletes and the waitlist drain are byte for byte what they
-- were. What changed is the push (a reserve place given up is not a seat given
-- up) and the two lines around the drain that feed announce_seat_reopened.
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
  v_seats_before int := 0;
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

  -- How full it was while this member still held his seat, for
  -- announce_seat_reopened below.
  select count(*) into v_seats_before
  from public.event_participants
  where event_id = p_event_id
    and payment_status in ('pending', 'confirmed');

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

  -- Leaving the reserve list frees nothing, so the organizer is told it was
  -- the reserve, and by whom. A seat given up, or an invitation turned down,
  -- stays the anonymous push it was.
  if v_removed_participants = 0 and v_removed_waitlist > 0 then
    insert into public.push_outbox (user_id, type, event_id, actor_id)
    values (v_event.creator_id, 'waitlist_left', p_event_id, v_uid);
  else
    insert into public.push_outbox (user_id, type, event_id)
    values (v_event.creator_id, 'member_declined', p_event_id);
  end if;

  perform public.drain_waitlist(p_event_id);

  -- After the drain: a seat the queue took is not a place left.
  if v_removed_participants > 0 then
    perform public.announce_seat_reopened(p_event_id, v_uid, v_seats_before);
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

-- ===========================================================================
-- 4. leave_waitlist says so too
-- ===========================================================================

-- Reissued from 20260724120000_workspace_payment_methods. No current screen
-- leaves the reserve through here (both apps go through decline_event), but
-- it is the function with that name, and a client that does call it should
-- not be the one way to slip out of the queue unannounced.
create or replace function public.leave_waitlist(
  p_event_id uuid,
  p_user_id uuid
)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_workspace_id uuid;
  v_event public.events;
begin
  if v_uid is null or p_user_id is distinct from v_uid then
    raise exception 'Not authorized';
  end if;

  select workspace_id into v_workspace_id
  from public.events
  where id = p_event_id;
  if v_workspace_id is null then
    raise exception 'Event not found';
  end if;
  if not public.is_workspace_member(v_workspace_id, v_uid) then
    raise exception 'Not a workspace member';
  end if;

  delete from public.event_waitlist
  where event_id = p_event_id and user_id = v_uid;

  -- Only when a place was really given up. This function answers 'left' to a
  -- member who was never queued, and that is not news for anyone.
  if found then
    select * into v_event from public.events where id = p_event_id;
    if v_event.published_at is not null
       and v_event.cancelled_at is null
       and v_event.creator_id is distinct from v_uid then
      insert into public.push_outbox (user_id, type, event_id, actor_id)
      values (v_event.creator_id, 'waitlist_left', p_event_id, v_uid);
    end if;
  end if;

  return json_build_object('status', 'left');
end;
$$;

revoke execute on function public.leave_waitlist(uuid, uuid) from public, anon;
grant execute on function public.leave_waitlist(uuid, uuid) to authenticated;

notify pgrst, 'reload schema';
