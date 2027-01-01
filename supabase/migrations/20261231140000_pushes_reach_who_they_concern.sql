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
