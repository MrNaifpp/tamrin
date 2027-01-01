-- Reserve joins and withdrawals to the organizer, and silence to the group:
-- «باقي مكان» (seat_reopened) went away with 20261231120000, so every way a
-- full exercise can open again is checked to send nobody else a push. Local
-- stack only:
--   psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
--     -v ON_ERROR_STOP=1 -f supabase/tests/reserve_and_reopened_seat_pushes_test.sql

begin;

-- trg_announce_event_fill is deferred to commit and this suite never commits.
-- `set constraints all immediate` after a tap is what sets
-- events.fill_notified_pct; `set constraints all deferred` puts the mode
-- back, as registration_pushes_test explains.
-- trg_announce_waitlist_join is an ordinary row trigger and needs neither.

create or replace function pg_temp.set_auth(uid uuid) returns void
language plpgsql as $$
begin
  perform set_config(
    'request.jwt.claims',
    json_build_object('sub', uid, 'role', 'authenticated')::text,
    true
  );
end;
$$;

-- Pushes of one type for one event, to one recipient.
create or replace function pg_temp.pushes(p_event_id uuid, p_user_id uuid, p_type text)
returns int
language sql as $$
  select count(*)::int from public.push_outbox
  where event_id = p_event_id and user_id = p_user_id and type = p_type;
$$;

-- Pushes of one type for one event, to anyone.
create or replace function pg_temp.kind(p_event_id uuid, p_type text)
returns int
language sql as $$
  select count(*)::int from public.push_outbox
  where event_id = p_event_id and type = p_type;
$$;

-- Everything queued for one event, whatever it is called: a withdrawal that
-- told the group under a new name would show here.
create or replace function pg_temp.rows(p_event_id uuid)
returns int
language sql as $$
  select count(*)::int from public.push_outbox where event_id = p_event_id;
$$;

insert into auth.users (id, email) values
  ('4e000000-0000-0000-0000-000000000001', 'reserve-owner@test.local'),
  ('4e000000-0000-0000-0000-000000000002', 'reserve-a@test.local'),
  ('4e000000-0000-0000-0000-000000000003', 'reserve-b@test.local'),
  ('4e000000-0000-0000-0000-000000000004', 'reserve-c@test.local'),
  ('4e000000-0000-0000-0000-000000000005', 'reserve-d@test.local');

insert into public.users (user_id, name) values
  ('4e000000-0000-0000-0000-000000000001', 'منظم الاحتياط'),
  ('4e000000-0000-0000-0000-000000000002', 'فهد'),
  ('4e000000-0000-0000-0000-000000000003', 'سالم'),
  ('4e000000-0000-0000-0000-000000000004', 'ناصر'),
  ('4e000000-0000-0000-0000-000000000005', 'تركي');

do $$
declare
  O constant uuid := '4e000000-0000-0000-0000-000000000001';
  A constant uuid := '4e000000-0000-0000-0000-000000000002';
  B constant uuid := '4e000000-0000-0000-0000-000000000003';
  C constant uuid := '4e000000-0000-0000-0000-000000000004';
  D constant uuid := '4e000000-0000-0000-0000-000000000005';
  v_workspace_id uuid;
  v_manual_workspace_id uuid;
  v_small uuid;
  v_four uuid;
  v_quiet uuid;
  v_locked uuid;
  v_started uuid;
  v_manual uuid;
  v_row public.push_outbox;
  v_result json;
  v_count int;
  v_mark int;
begin
  perform pg_temp.set_auth(O);
  v_workspace_id := (public.create_workspace('مجموعة الاحتياط')->>'id')::uuid;
  insert into public.workspace_members (workspace_id, user_id) values
    (v_workspace_id, A), (v_workspace_id, B),
    (v_workspace_id, C), (v_workspace_id, D);

  -- ===================================================================
  -- A. The reserve list tells the organizer
  -- ===================================================================

  -- Two seats. The owner's own seat from create_event is one, A takes the
  -- other, and that tap is the one that announces «اكتمل العدد».
  v_small := (public.create_event(
    p_creator_id => O,
    p_workspace_id => v_workspace_id,
    p_name => 'تمرين صغير',
    p_start_date => now() + interval '3 days',
    p_max_participants => 2
  )->>'id')::uuid;
  set constraints all immediate;
  set constraints all deferred;

  perform pg_temp.set_auth(A);
  v_result := public.register_event_seat(p_event_id => v_small);
  set constraints all immediate;
  set constraints all deferred;

  select fill_notified_pct into v_mark from public.events where id = v_small;
  if v_mark <> 100 then
    raise exception 'FAIL: setup, the two-seat exercise was marked % not 100', v_mark;
  end if;

  -- 1. B registers on the full exercise: a reserve place, and one push to
  --    the owner that names him.
  perform pg_temp.set_auth(B);
  v_result := public.register_event_seat(p_event_id => v_small);
  if v_result->>'status' <> 'waitlisted' then
    raise exception 'FAIL: expected B on the reserve list, got %', v_result;
  end if;
  set constraints all immediate;
  set constraints all deferred;

  select * into v_row from public.push_outbox
  where event_id = v_small and type = 'member_waitlisted';
  if pg_temp.kind(v_small, 'member_waitlisted') <> 1
     or v_row.user_id <> O
     or v_row.actor_id is distinct from B then
    raise exception 'FAIL: reserve join pushed %', row_to_json(v_row);
  end if;
  if pg_temp.kind(v_small, 'member_registered') <> 1 then
    raise exception 'FAIL: a reserve place was announced as a registration';
  end if;

  -- 2. Tapping again takes no second place and sends no second push.
  v_result := public.register_event_seat(p_event_id => v_small);
  if pg_temp.kind(v_small, 'member_waitlisted') <> 1 then
    raise exception 'FAIL: a repeated reserve tap pushed again';
  end if;

  -- 3. The older door, join_waitlist, is announced by the same trigger.
  perform pg_temp.set_auth(C);
  v_result := public.join_waitlist(v_small, C);
  v_result := public.join_waitlist(v_small, C);
  select count(*) into v_count from public.push_outbox
  where event_id = v_small and type = 'member_waitlisted'
    and user_id = O and actor_id = C;
  if v_count <> 1 or pg_temp.kind(v_small, 'member_waitlisted') <> 2 then
    raise exception 'FAIL: join_waitlist queued % pushes for C', v_count;
  end if;

  -- 4. B withdraws from the reserve list through decline_event, the way the
  --    app does. The owner hears it was the reserve, by name, and it is not
  --    reported as a seat given up. Nothing reopened: no seat moved.
  perform pg_temp.set_auth(B);
  v_result := public.decline_event(v_small, 'busy', null);
  if (v_result->>'removed_waitlist_rows')::int <> 1
     or (v_result->>'removed_participant_rows')::int <> 0 then
    raise exception 'FAIL: setup, B''s decline removed %', v_result;
  end if;

  select * into v_row from public.push_outbox
  where event_id = v_small and type = 'waitlist_left';
  if pg_temp.kind(v_small, 'waitlist_left') <> 1
     or v_row.user_id <> O
     or v_row.actor_id is distinct from B then
    raise exception 'FAIL: reserve withdrawal pushed %', row_to_json(v_row);
  end if;
  if pg_temp.kind(v_small, 'member_declined') <> 0 then
    raise exception 'FAIL: leaving the reserve list read as a seat given up';
  end if;
  if pg_temp.kind(v_small, 'seat_reopened') <> 0 then
    raise exception 'FAIL: leaving the reserve list announced a free seat';
  end if;

  -- 5. leave_waitlist says so too, once, and stays quiet for a member who
  --    was not on the list.
  perform pg_temp.set_auth(C);
  v_result := public.leave_waitlist(v_small, C);
  select count(*) into v_count from public.push_outbox
  where event_id = v_small and type = 'waitlist_left'
    and user_id = O and actor_id = C;
  if v_count <> 1 then
    raise exception 'FAIL: leave_waitlist queued % pushes for C', v_count;
  end if;
  v_result := public.leave_waitlist(v_small, C);
  if pg_temp.kind(v_small, 'waitlist_left') <> 2 then
    raise exception 'FAIL: leaving a list he was not on told the owner';
  end if;

  -- ===================================================================
  -- B. A seat given up is the organizer's business alone
  -- ===================================================================

  -- 6. The reserve list takes the seat. D queues, A gives his seat up, D is
  --    promoted into it: the owner hears of the withdrawal, D hears he is
  --    in, the group hears nothing.
  perform pg_temp.set_auth(D);
  v_result := public.register_event_seat(p_event_id => v_small);
  if v_result->>'status' <> 'waitlisted' then
    raise exception 'FAIL: setup, expected D on the reserve list, got %', v_result;
  end if;

  perform pg_temp.set_auth(A);
  v_result := public.decline_event(v_small, null, null);
  set constraints all immediate;
  set constraints all deferred;

  if pg_temp.pushes(v_small, O, 'member_declined') <> 1 then
    raise exception 'FAIL: a seat given up did not reach the owner as member_declined';
  end if;
  if pg_temp.kind(v_small, 'waitlist_left') <> 2 then
    raise exception 'FAIL: a seat given up was reported as leaving the reserve';
  end if;
  if pg_temp.pushes(v_small, D, 'waitlist_promoted') <> 1 then
    raise exception 'FAIL: the waiter was not promoted into the freed seat';
  end if;
  if pg_temp.kind(v_small, 'seat_reopened') <> 0
     or pg_temp.kind(v_small, 'seat_refilled') <> 0 then
    raise exception 'FAIL: a seat the reserve list took was announced to the group';
  end if;

  -- 7. Full, announced, nobody waiting: D gives the seat up. One row, the
  --    owner's. Nobody else is told, with a seat or without.
  v_count := pg_temp.rows(v_small);
  perform pg_temp.set_auth(D);
  v_result := public.decline_event(v_small, null, null);
  set constraints all immediate;
  set constraints all deferred;

  if pg_temp.pushes(v_small, O, 'member_declined') <> 2 then
    raise exception 'FAIL: the owner was not told D gave his seat up';
  end if;
  if pg_temp.rows(v_small) <> v_count + 1 then
    raise exception 'FAIL: a seat left free queued % rows, not the owner''s alone',
      pg_temp.rows(v_small) - v_count;
  end if;

  -- Since 20261217100000 a seat left free re-arms «اكتمل العدد» at commit
  -- (the set constraints above): the mark drops to 75.
  select fill_notified_pct into v_mark from public.events where id = v_small;
  if v_mark <> 75 then
    raise exception 'FAIL: a freed seat left the fill mark at %', v_mark;
  end if;

  -- -------------------------------------------------------------------
  -- 8. Four seats, filled by the owner, A, B and C. Two of them leave, one
  --    after the other: one row each, to the owner.
  -- -------------------------------------------------------------------
  perform pg_temp.set_auth(O);
  v_four := (public.create_event(
    p_creator_id => O,
    p_workspace_id => v_workspace_id,
    p_name => 'تمرين الأربعة',
    p_start_date => now() + interval '4 days',
    p_max_participants => 4
  )->>'id')::uuid;
  set constraints all immediate;
  set constraints all deferred;

  perform pg_temp.set_auth(A);
  v_result := public.register_event_seat(p_event_id => v_four);
  set constraints all immediate;
  set constraints all deferred;
  perform pg_temp.set_auth(B);
  v_result := public.register_event_seat(p_event_id => v_four);
  set constraints all immediate;
  set constraints all deferred;
  perform pg_temp.set_auth(C);
  v_result := public.register_event_seat(p_event_id => v_four);
  set constraints all immediate;
  set constraints all deferred;

  if pg_temp.kind(v_four, 'event_full') = 0 then
    raise exception 'FAIL: setup, the four-seat exercise was never announced full';
  end if;

  v_count := pg_temp.rows(v_four);
  perform pg_temp.set_auth(A);
  v_result := public.decline_event(v_four, null, null);
  if pg_temp.rows(v_four) <> v_count + 1
     or pg_temp.pushes(v_four, O, 'member_declined') <> 1 then
    raise exception 'FAIL: the first withdrawal from a full exercise queued % rows',
      pg_temp.rows(v_four) - v_count;
  end if;

  perform pg_temp.set_auth(B);
  v_result := public.decline_event(v_four, null, null);
  if pg_temp.rows(v_four) <> v_count + 2
     or pg_temp.pushes(v_four, O, 'member_declined') <> 2 then
    raise exception 'FAIL: the second withdrawal queued % rows',
      pg_temp.rows(v_four) - v_count - 1;
  end if;

  -- 9. It fills again and empties again: «اكتمل العدد» goes out again (since
  --    20261217100000), the empty seat still doesn't.
  v_count := pg_temp.kind(v_four, 'event_full');
  perform pg_temp.set_auth(A);
  v_result := public.register_event_seat(p_event_id => v_four);
  set constraints all immediate;
  set constraints all deferred;
  perform pg_temp.set_auth(B);
  v_result := public.register_event_seat(p_event_id => v_four);
  set constraints all immediate;
  set constraints all deferred;

  -- kind() counts one row per member, so: more rows than before.
  if pg_temp.kind(v_four, 'event_full') <= v_count then
    raise exception 'FAIL: refilling did not announce «اكتمل العدد» again';
  end if;

  v_count := pg_temp.rows(v_four);
  perform pg_temp.set_auth(C);
  v_result := public.decline_event(v_four, null, null);
  if pg_temp.rows(v_four) <> v_count + 1
     or pg_temp.pushes(v_four, O, 'member_declined') <> 3 then
    raise exception 'FAIL: reopening a second time queued % rows',
      pg_temp.rows(v_four) - v_count;
  end if;

  -- -------------------------------------------------------------------
  -- 10. Never announced full: full only because the owner cut the cap. The
  --     group hears nothing here either.
  -- -------------------------------------------------------------------
  perform pg_temp.set_auth(O);
  v_quiet := (public.create_event(
    p_creator_id => O,
    p_workspace_id => v_workspace_id,
    p_name => 'تمرين ما اكتمل',
    p_start_date => now() + interval '5 days',
    p_max_participants => 8
  )->>'id')::uuid;
  set constraints all immediate;
  set constraints all deferred;

  perform pg_temp.set_auth(A);
  v_result := public.register_event_seat(p_event_id => v_quiet);
  set constraints all immediate;
  set constraints all deferred;
  perform pg_temp.set_auth(B);
  v_result := public.register_event_seat(p_event_id => v_quiet);
  set constraints all immediate;
  set constraints all deferred;

  update public.events set max_participants = 3 where id = v_quiet;
  select fill_notified_pct into v_mark from public.events where id = v_quiet;
  if v_mark >= 100 then
    raise exception 'FAIL: setup, the quiet exercise was already marked %', v_mark;
  end if;

  perform pg_temp.set_auth(A);
  v_result := public.decline_event(v_quiet, null, null);
  if pg_temp.kind(v_quiet, 'seat_reopened') <> 0 then
    raise exception 'FAIL: an exercise never announced full announced a free seat';
  end if;

  -- 11. Declining an invitation, with neither a seat nor a reserve place,
  --     is the anonymous push it always was.
  perform pg_temp.set_auth(C);
  v_result := public.decline_event(v_quiet, 'traveling', null);
  if pg_temp.pushes(v_quiet, O, 'member_declined') <> 2
     or pg_temp.kind(v_quiet, 'waitlist_left') <> 0
     or pg_temp.kind(v_quiet, 'seat_reopened') <> 0 then
    raise exception 'FAIL: declining an invitation changed its push';
  end if;

  -- -------------------------------------------------------------------
  -- 12. Registration locked by the owner: still nobody but him.
  -- -------------------------------------------------------------------
  perform pg_temp.set_auth(O);
  v_locked := (public.create_event(
    p_creator_id => O,
    p_workspace_id => v_workspace_id,
    p_name => 'تمرين مقفل',
    p_start_date => now() + interval '6 days',
    p_max_participants => 2
  )->>'id')::uuid;
  set constraints all immediate;
  set constraints all deferred;

  perform pg_temp.set_auth(A);
  v_result := public.register_event_seat(p_event_id => v_locked);
  set constraints all immediate;
  set constraints all deferred;

  update public.events set registration_locked = true where id = v_locked;
  v_result := public.decline_event(v_locked, null, null);
  if pg_temp.kind(v_locked, 'seat_reopened') <> 0 then
    raise exception 'FAIL: a locked exercise announced a free seat';
  end if;

  -- -------------------------------------------------------------------
  -- 13. Already kicked off: a late withdrawal frees the seat and tells the
  --     owner alone.
  -- -------------------------------------------------------------------
  perform pg_temp.set_auth(O);
  v_started := (public.create_event(
    p_creator_id => O,
    p_workspace_id => v_workspace_id,
    p_name => 'تمرين بدأ',
    p_start_date => now() + interval '7 days',
    p_max_participants => 2
  )->>'id')::uuid;
  set constraints all immediate;
  set constraints all deferred;

  perform pg_temp.set_auth(A);
  v_result := public.register_event_seat(p_event_id => v_started);
  set constraints all immediate;
  set constraints all deferred;

  update public.events
  set start_date = now() - interval '10 minutes',
      end_date = now() + interval '50 minutes'
  where id = v_started;
  v_result := public.decline_event(v_started, null, null);
  if pg_temp.pushes(v_started, O, 'member_declined') <> 1 then
    raise exception 'FAIL: a late withdrawal did not reach the owner';
  end if;
  if pg_temp.kind(v_started, 'seat_reopened') <> 0 then
    raise exception 'FAIL: an exercise in progress announced a free seat';
  end if;

  -- ===================================================================
  -- C. Reserve places nobody tapped for
  -- ===================================================================

  -- 14. Its own group, because the approval switch is the group's: flipping
  --     it here must not turn the exercises above into manual ones.
  --     A and B ask for the one free seat; the owner goes back to automatic,
  --     one is seated and the other is sent to the reserve list by the
  --     owner's tap, not his own. The owner is not told about his own doing.
  perform pg_temp.set_auth(O);
  v_manual_workspace_id := (public.create_workspace('مجموعة القبول اليدوي')->>'id')::uuid;
  insert into public.workspace_members (workspace_id, user_id) values
    (v_manual_workspace_id, A), (v_manual_workspace_id, B), (v_manual_workspace_id, C);

  v_manual := (public.create_event(
    p_creator_id => O,
    p_workspace_id => v_manual_workspace_id,
    p_name => 'تمرين بموافقة',
    p_start_date => now() + interval '8 days',
    p_max_participants => 2
  )->>'id')::uuid;
  set constraints all immediate;
  set constraints all deferred;
  v_result := public.update_event_registration_settings(v_manual, null, null, 'manual', true);

  perform pg_temp.set_auth(A);
  v_result := public.register_event_seat(p_event_id => v_manual);
  if v_result->>'status' <> 'requested' then
    raise exception 'FAIL: setup, expected A''s request, got %', v_result;
  end if;
  perform pg_temp.set_auth(B);
  v_result := public.register_event_seat(p_event_id => v_manual);

  perform pg_temp.set_auth(O);
  v_result := public.update_event_registration_settings(v_manual, null, null, 'auto', true);
  set constraints all immediate;
  set constraints all deferred;

  select count(*) into v_count from public.event_waitlist where event_id = v_manual;
  if v_count <> 1 then
    raise exception 'FAIL: setup, % requests overflowed to the reserve list, expected 1', v_count;
  end if;
  if pg_temp.kind(v_manual, 'member_waitlisted') <> 0 then
    raise exception 'FAIL: the owner was told about a reserve place he assigned himself';
  end if;

  -- 15. A row with no one behind it (cron, service role) names nobody.
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  insert into public.event_waitlist (event_id, user_id) values (v_manual, C);
  if pg_temp.kind(v_manual, 'member_waitlisted') <> 0 then
    raise exception 'FAIL: a system insert was announced as a reserve join';
  end if;

  -- ===================================================================
  -- D. The pushes are gone, not only quiet
  -- ===================================================================

  -- 16. Nothing above queued one of them for anybody, and the function that
  --     told the group is no longer there to be called.
  if exists (select 1 from public.push_outbox
             where event_id in (v_small, v_four, v_quiet, v_locked, v_started, v_manual)
               and type in ('seat_reopened', 'seat_refilled', 'seat_available')) then
    raise exception 'FAIL: a removed push was queued';
  end if;
  if to_regprocedure('public.announce_seat_reopened(uuid,uuid,int)') is not null then
    raise exception 'FAIL: announce_seat_reopened is still there';
  end if;

  raise notice 'PASS: reserve_and_reopened_seat_pushes';
end;
$$;

rollback;
