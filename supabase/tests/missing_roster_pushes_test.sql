-- The roster pushes 20261217100000 adds on top of Faris's PR #35:
-- member_declined by name (and who took the seat), «اكتمل العدد» again, and
-- member_joined_workspace. Its fourth, seat_refilled, went away with
-- 20261231120000, which this suite also holds to. Local stack only:
--   psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
--     -v ON_ERROR_STOP=1 -f supabase/tests/missing_roster_pushes_test.sql
--
-- Deferred triggers (announce_event_fill, rearm_event_full) run at commit, and
-- this suite never commits: `set constraints all immediate` stands in for the
-- commit after each tap, as in reserve_and_reopened_seat_pushes_test.

begin;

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

create or replace function pg_temp.pushes(p_event_id uuid, p_user_id uuid, p_type text)
returns int
language sql as $$
  select count(*)::int from public.push_outbox
  where event_id = p_event_id and user_id = p_user_id and type = p_type;
$$;

create or replace function pg_temp.kind(p_event_id uuid, p_type text)
returns int
language sql as $$
  select count(*)::int from public.push_outbox
  where event_id = p_event_id and type = p_type;
$$;

insert into auth.users (id, email) values
  ('4f000000-0000-0000-0000-000000000001', 'missing-owner@test.local'),
  ('4f000000-0000-0000-0000-000000000002', 'missing-a@test.local'),
  ('4f000000-0000-0000-0000-000000000003', 'missing-b@test.local'),
  ('4f000000-0000-0000-0000-000000000004', 'missing-c@test.local'),
  ('4f000000-0000-0000-0000-000000000005', 'missing-d@test.local'),
  ('4f000000-0000-0000-0000-000000000006', 'missing-e@test.local');

insert into public.users (user_id, name) values
  ('4f000000-0000-0000-0000-000000000001', 'المنظم'),
  ('4f000000-0000-0000-0000-000000000002', 'أحمد'),
  ('4f000000-0000-0000-0000-000000000003', 'بدر'),
  ('4f000000-0000-0000-0000-000000000004', 'سالم'),
  ('4f000000-0000-0000-0000-000000000005', 'دحام'),
  ('4f000000-0000-0000-0000-000000000006', 'عمر');

do $$
declare
  O constant uuid := '4f000000-0000-0000-0000-000000000001';
  A constant uuid := '4f000000-0000-0000-0000-000000000002';
  B constant uuid := '4f000000-0000-0000-0000-000000000003';
  C constant uuid := '4f000000-0000-0000-0000-000000000004';
  D constant uuid := '4f000000-0000-0000-0000-000000000005';
  E constant uuid := '4f000000-0000-0000-0000-000000000006';
  v_ws uuid;
  v_ev uuid;
  v_open uuid;
  v_open_code text;
  v_closed uuid;
  v_closed_code text;
  v_row public.push_outbox;
  v_result json;
  v_full int;
  v_mark int;
  v_before int;
begin
  perform pg_temp.set_auth(O);
  v_ws := (public.create_workspace('مجموعة الناقص')->>'id')::uuid;
  insert into public.workspace_members (workspace_id, user_id) values
    (v_ws, A), (v_ws, B), (v_ws, C), (v_ws, D);

  -- Three seats: the owner's own, A and B. Full, and announced full.
  v_ev := (public.create_event(
    p_creator_id => O,
    p_workspace_id => v_ws,
    p_name => 'تمرين الثلاثة',
    p_start_date => now() + interval '3 days',
    p_max_participants => 3
  )->>'id')::uuid;
  set constraints all immediate;
  set constraints all deferred;
  perform pg_temp.set_auth(A);
  v_result := public.register_event_seat(p_event_id => v_ev);
  set constraints all immediate;
  set constraints all deferred;
  perform pg_temp.set_auth(B);
  v_result := public.register_event_seat(p_event_id => v_ev);
  set constraints all immediate;
  set constraints all deferred;

  -- C takes a reserve place.
  perform pg_temp.set_auth(C);
  v_result := public.register_event_seat(p_event_id => v_ev);
  if v_result->>'status' <> 'waitlisted' then
    raise exception 'FAIL: setup, expected C on the reserve list, got %', v_result;
  end if;
  set constraints all immediate;
  set constraints all deferred;

  v_full := pg_temp.kind(v_ev, 'event_full');
  if v_full = 0 then
    raise exception 'FAIL: setup, the exercise was never announced full';
  end if;

  -- ===================================================================
  -- 1 + 2. A withdraws and C comes in from the reserve list.
  -- ===================================================================
  select count(*) into v_before from public.push_outbox where event_id = v_ev;
  perform pg_temp.set_auth(A);
  v_result := public.decline_event(v_ev, null, null);

  -- The organizer: by name, and who took the seat.
  select * into v_row from public.push_outbox
  where event_id = v_ev and type = 'member_declined';
  if pg_temp.kind(v_ev, 'member_declined') <> 1
     or v_row.user_id <> O
     or v_row.actor_id is distinct from A
     or v_row.subject_id is distinct from C then
    raise exception 'FAIL: member_declined was %', row_to_json(v_row);
  end if;

  if pg_temp.pushes(v_ev, C, 'waitlist_promoted') <> 1 then
    raise exception 'FAIL: C was not told he was promoted';
  end if;
  -- And nobody else hears of the swap, B in his seat or D without one: the
  -- withdrawal left two rows, the organizer's and C's.
  if pg_temp.kind(v_ev, 'seat_refilled') <> 0
     or pg_temp.kind(v_ev, 'seat_reopened') <> 0 then
    raise exception 'FAIL: the group was told about a withdrawal';
  end if;
  if (select count(*) from public.push_outbox where event_id = v_ev) <> v_before + 2 then
    raise exception 'FAIL: a withdrawal queued % rows, not two',
      (select count(*) from public.push_outbox where event_id = v_ev) - v_before;
  end if;

  -- At commit: still full, so nothing re-arms and «اكتمل العدد» is not repeated.
  set constraints all immediate;
  set constraints all deferred;
  select fill_notified_pct into v_mark from public.events where id = v_ev;
  if v_mark <> 100 or pg_temp.kind(v_ev, 'event_full') <> v_full then
    raise exception 'FAIL: a refilled seat moved the mark to % or re-announced full', v_mark;
  end if;

  -- ===================================================================
  -- 3. B withdraws with nobody waiting: the seat stays free.
  -- ===================================================================
  select count(*) into v_before from public.push_outbox where event_id = v_ev;
  perform pg_temp.set_auth(B);
  v_result := public.decline_event(v_ev, null, null);

  select * into v_row from public.push_outbox
  where event_id = v_ev and type = 'member_declined' and actor_id = B;
  if v_row.id is null or v_row.subject_id is not null then
    raise exception 'FAIL: B''s member_declined was %', row_to_json(v_row);
  end if;

  set constraints all immediate;
  set constraints all deferred;
  -- The seat is free and the organizer alone knows, commit included.
  if (select count(*) from public.push_outbox where event_id = v_ev) <> v_before + 1
     or pg_temp.kind(v_ev, 'seat_reopened') <> 0 then
    raise exception 'FAIL: a seat left free was announced to the group';
  end if;
  select fill_notified_pct into v_mark from public.events where id = v_ev;
  if v_mark <> 75 then
    raise exception 'FAIL: a free seat left the mark at %', v_mark;
  end if;

  -- D takes it: «اكتمل العدد» goes out again.
  perform pg_temp.set_auth(D);
  v_result := public.register_event_seat(p_event_id => v_ev);
  set constraints all immediate;
  set constraints all deferred;
  if pg_temp.kind(v_ev, 'event_full') <= v_full then
    raise exception 'FAIL: filling again did not announce «اكتمل العدد»';
  end if;
  select fill_notified_pct into v_mark from public.events where id = v_ev;
  if v_mark <> 100 then
    raise exception 'FAIL: the mark after refilling is %', v_mark;
  end if;

  -- ===================================================================
  -- 4. Joining a group through its link.
  -- ===================================================================
  perform pg_temp.set_auth(O);
  v_open := (public.create_workspace('مجموعة مفتوحة')->>'id')::uuid;
  select invite_code into v_open_code from public.workspaces where id = v_open;

  -- The owner opening his own link tells nobody.
  v_result := public.join_workspace(v_open_code);
  if exists (select 1 from public.push_outbox
             where workspace_id = v_open and type = 'member_joined_workspace') then
    raise exception 'FAIL: the owner was told about himself';
  end if;

  perform pg_temp.set_auth(E);
  v_result := public.join_workspace(v_open_code);
  select * into v_row from public.push_outbox
  where workspace_id = v_open and type = 'member_joined_workspace';
  if v_result->>'status' <> 'joined'
     or v_row.user_id is distinct from O
     or v_row.actor_id is distinct from E then
    raise exception 'FAIL: an open join pushed % (answer %)', row_to_json(v_row), v_result;
  end if;

  -- Opening the link again, or leaving and rejoining within the hour, rings
  -- nobody a second time.
  v_result := public.join_workspace(v_open_code);
  delete from public.workspace_members where workspace_id = v_open and user_id = E;
  v_result := public.join_workspace(v_open_code);
  if (select count(*) from public.push_outbox
      where workspace_id = v_open and type = 'member_joined_workspace') <> 1 then
    raise exception 'FAIL: joining again rang the owner again';
  end if;

  -- An approval group sends the request push, not this one.
  perform pg_temp.set_auth(O);
  v_closed := (public.create_workspace('مجموعة بموافقة')->>'id')::uuid;
  perform public.set_workspace_join_policy(v_closed, 'approval');
  select invite_code into v_closed_code from public.workspaces where id = v_closed;
  perform pg_temp.set_auth(E);
  v_result := public.join_workspace(v_closed_code);
  if v_result->>'status' <> 'requested'
     or exists (select 1 from public.push_outbox
                where workspace_id = v_closed and type = 'member_joined_workspace') then
    raise exception 'FAIL: an approval group sent member_joined_workspace (answer %)', v_result;
  end if;

  raise notice 'PASS: missing_roster_pushes';
end;
$$;

rollback;
