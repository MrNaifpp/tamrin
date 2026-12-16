-- The four roster pushes 20261216110000 and 20261216100000 left out, added on
-- top of them. Everything those two files do stays as it is.
--
--   1. member_declined names the member who withdrew (actor_id), and the
--      reserve player who took the seat when one did (subject_id). Rows
--      written before this file carry neither and keep the old wording.
--   2. seat_refilled: a full exercise that the reserve list fills straight
--      back up tells the players already seated who left and who came in.
--      seat_reopened stays the push for a place that is really free.
--   3. «اكتمل العدد» can be said again. A freed seat on a full exercise moves
--      events.fill_notified_pct from 100 back to 75 at commit, so the next
--      fill announces event_full again.
--   4. member_joined_workspace: joining an open group through its link tells
--      the owner, by name. Approval groups keep workspace_join_requested.
--
-- Deploy send-push first. A row of a kind the function has no copy for is
-- recorded failed and never retried.

-- ===========================================================================
-- 0. Schema
-- ===========================================================================

alter table public.push_outbox
  add column if not exists subject_id uuid references auth.users(id) on delete set null;

comment on column public.push_outbox.subject_id is
  'A second person the copy names: the reserve player who took a withdrawn seat (member_declined, seat_refilled).';

-- ===========================================================================
-- 1 + 2. decline_event, reissued from 20261216110000
-- ===========================================================================

-- Faris's body unchanged except: the drain is unrolled to keep the first
-- promoted player, member_declined carries actor_id and subject_id (and so
-- moves after the drain), and seat_refilled follows announce_seat_reopened.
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
  v_seats_after int;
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

  -- After the drain: a seat the queue took is not a place left.
  if v_removed_participants > 0 then
    perform public.announce_seat_reopened(p_event_id, v_uid, v_seats_before);
  end if;

  -- The reserve list filled a full exercise straight back up. announce_seat_reopened
  -- said nothing (no place is left), so the players already seated hear who
  -- left and who came in. registration_announced is false only for seats this
  -- transaction added: the promoted players, who have waitlist_promoted.
  if v_removed_participants > 0
     and v_replacement is not null
     and v_event.max_participants is not null
     and v_seats_before >= v_event.max_participants then
    select count(*) into v_seats_after
    from public.event_participants
    where event_id = p_event_id
      and payment_status in ('pending', 'confirmed');

    if v_seats_after >= v_event.max_participants then
      insert into public.push_outbox (user_id, type, event_id, actor_id, subject_id)
      select distinct ep.user_id, 'seat_refilled', p_event_id, v_uid, v_replacement
      from public.event_participants ep
      where ep.event_id = p_event_id
        and ep.user_id is not null
        and ep.payment_status in ('pending', 'confirmed')
        and ep.registration_announced
        and ep.user_id is distinct from v_uid
        and ep.user_id is distinct from v_event.creator_id;
    end if;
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
-- 3. «اكتمل العدد» re-armed
-- ===========================================================================

-- Deferred to commit, on purpose. decline_event calls announce_seat_reopened
-- in the same transaction, and that push needs the mark still at 100; it reads
-- it long before commit. By commit a seat the reserve list took is taken
-- again, so the count check below finds nothing to re-arm and «اكتمل العدد» is
-- not repeated for a seat that never stayed open (seat_refilled said it).
-- Any path that frees a seat re-arms, not only decline_event.
--
-- 75 and not lower: 25/50/75 stay one-time, and small exercises (only 50 and
-- 100) re-arm just the 100.
create or replace function public.rearm_event_full()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  update public.events e
  set fill_notified_pct = 75
  where e.id = old.event_id
    and e.fill_notified_pct = 100
    and e.max_participants is not null
    and (select count(*)
         from public.event_participants ep
         where ep.event_id = e.id
           and ep.payment_status in ('pending', 'confirmed')) < e.max_participants;
  return null;
end;
$$;

revoke execute on function public.rearm_event_full()
  from public, anon, authenticated;

drop trigger if exists trg_rearm_event_full on public.event_participants;
create constraint trigger trg_rearm_event_full
  after delete on public.event_participants
  deferrable initially deferred
  for each row execute function public.rearm_event_full();

-- ===========================================================================
-- 4. join_workspace, reissued from 20261216100000
-- ===========================================================================

-- Faris's body unchanged except the open branch, which now tells the owner.
create or replace function public.join_workspace(p_code text)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  w public.workspaces;
  v_status text;
  v_added int := 0;
begin
  if v_uid is null then raise exception 'Not authenticated'; end if;
  select * into w from public.workspaces where invite_code = p_code;
  if w.id is null then raise exception 'Invalid invite link'; end if;

  -- Already inside, or nothing to ask: the link is still a key.
  if w.join_policy = 'open' or public.is_workspace_member(w.id, v_uid) then
    insert into public.workspace_members (workspace_id, user_id)
    values (w.id, v_uid)
    on conflict (workspace_id, user_id) do nothing;
    get diagnostics v_added = row_count;

    -- New in 20261217100000: the owner hears about a real join, by name.
    -- Opening the link again as a member adds no row and rings nobody, and
    -- leaving and rejoining rings him at most once an hour, as requests do.
    if v_added > 0
       and w.owner_id is distinct from v_uid
       and not exists (
         select 1 from public.push_outbox p
         where p.type = 'member_joined_workspace'
           and p.workspace_id = w.id
           and p.actor_id = v_uid
           and p.created_at > now() - interval '1 hour'
       ) then
      insert into public.push_outbox (user_id, type, event_id, actor_id, workspace_id)
      values (
        w.owner_id,
        'member_joined_workspace',
        public.next_workspace_event_id(w.id),
        v_uid,
        w.id
      );
    end if;

    return json_build_object('status', 'joined', 'workspace_id', w.id, 'name', w.name);
  end if;

  select r.status into v_status
  from public.workspace_join_requests r
  where r.workspace_id = w.id and r.user_id = v_uid;

  -- The admin already said no. The row stays, so the link cannot be used to
  -- ask him the same question until he gives in.
  if v_status = 'declined' then
    return json_build_object('status', 'declined', 'name', w.name);
  end if;

  insert into public.workspace_join_requests (workspace_id, user_id)
  values (w.id, v_uid)
  on conflict (workspace_id, user_id) do nothing;

  -- Only a request that is new tells the admin: opening the link again, or
  -- two taps racing, must not ring his phone twice. The hour is for the same
  -- reason from the other side. Withdrawing and asking again makes a new row
  -- each time, and that must not be a way to ring it as often as one likes.
  if found and not exists (
    select 1 from public.push_outbox p
    where p.type = 'workspace_join_requested'
      and p.workspace_id = w.id
      and p.actor_id = v_uid
      and p.created_at > now() - interval '1 hour'
  ) then
    insert into public.push_outbox (user_id, type, event_id, actor_id, workspace_id)
    values (
      w.owner_id,
      'workspace_join_requested',
      public.next_workspace_event_id(w.id),
      v_uid,
      w.id
    );
  end if;

  return json_build_object('status', 'requested', 'name', w.name);
end;
$$;

revoke execute on function public.join_workspace(text) from public, anon;
grant execute on function public.join_workspace(text) to authenticated;

notify pgrst, 'reload schema';
