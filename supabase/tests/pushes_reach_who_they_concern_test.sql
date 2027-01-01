-- 20261231140000: who hears about the count, who is asked for his share, and
-- that nobody is reminded of his exercise any more. Local stack only:
--   psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
--     -v ON_ERROR_STOP=1 -f supabase/tests/pushes_reach_who_they_concern_test.sql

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

-- trg_announce_event_fill is deferred to commit and this suite never commits:
-- run it now, then put it back, so each tap is looked at on its own.
create or replace function pg_temp.commit_tap() returns void
language plpgsql as $$
begin
  set constraints all immediate;
  set constraints all deferred;
end;
$$;

-- Everyone who got one kind of push about one exercise, by name, as often as
-- he got it.
create or replace function pg_temp.told(p_event_id uuid, p_type text)
returns text
language sql as $$
  select coalesce(string_agg(u.name, ' ' order by u.name), 'nobody')
  from public.push_outbox o
  join public.users u on u.user_id = o.user_id
  where o.event_id = p_event_id and o.type = p_type;
$$;

-- The seats taken, so a tap that was refused cannot pass for a silent one.
create or replace function pg_temp.seats(p_event_id uuid, p_wanted int)
returns void
language plpgsql as $$
begin
  if (select count(*) from public.event_participants
      where event_id = p_event_id and payment_status in ('pending', 'confirmed')) <> p_wanted then
    raise exception 'FAIL: setup, % seats taken, expected %',
      (select count(*) from public.event_participants
       where event_id = p_event_id and payment_status in ('pending', 'confirmed')), p_wanted;
  end if;
end;
$$;

create or replace function pg_temp.expect(p_got text, p_wanted text, p_what text)
returns void
language plpgsql as $$
begin
  if p_got is distinct from p_wanted then
    raise exception 'FAIL: % reached "%", expected "%"', p_what, p_got, p_wanted;
  end if;
end;
$$;

insert into auth.users (id, email)
select ('4c000000-0000-0000-0000-0000000000' || lpad(n::text, 2, '0'))::uuid, 'concern-' || n || '@test.local'
from generate_series(1, 9) as n;

-- Latin names, so the order they come back in does not hang on a collation.
insert into public.users (user_id, name) values
  ('4c000000-0000-0000-0000-000000000001', 'owner'),
  ('4c000000-0000-0000-0000-000000000002', 'saad'),
  ('4c000000-0000-0000-0000-000000000003', 'never'),
  ('4c000000-0000-0000-0000-000000000004', 'asked'),
  ('4c000000-0000-0000-0000-000000000005', 'refused'),
  ('4c000000-0000-0000-0000-000000000006', 'guests'),
  ('4c000000-0000-0000-0000-000000000007', 'left'),
  ('4c000000-0000-0000-0000-000000000008', 'waived'),
  ('4c000000-0000-0000-0000-000000000009', 'outsider');

-- ===========================================================================
-- 1. The count
-- ===========================================================================

do $$
declare
  O constant uuid := '4c000000-0000-0000-0000-000000000001';
  saad constant uuid := '4c000000-0000-0000-0000-000000000002';
  never constant uuid := '4c000000-0000-0000-0000-000000000003';
  asked constant uuid := '4c000000-0000-0000-0000-000000000004';
  refused constant uuid := '4c000000-0000-0000-0000-000000000005';
  guests constant uuid := '4c000000-0000-0000-0000-000000000006';
  gone constant uuid := '4c000000-0000-0000-0000-000000000007';
  v_workspace uuid;
  E uuid;
  v_result json;
  v_seated text;
begin
  perform pg_temp.set_auth(O);
  v_workspace := (public.create_workspace('مجموعة سعد')->>'id')::uuid;
  insert into public.workspace_members (workspace_id, user_id) values
    (v_workspace, saad), (v_workspace, never), (v_workspace, asked),
    (v_workspace, refused), (v_workspace, guests), (v_workspace, gone);

  -- Eight seats, one of them the organizer's.
  E := (public.create_event(
    p_creator_id => O,
    p_workspace_id => v_workspace,
    p_name => 'تمرين الخميس',
    p_start_date => now() + interval '3 days',
    p_max_participants => 8
  )->>'id')::uuid;
  insert into public.event_registration_requests (event_id, requested_by, user_id, status) values
    (E, asked, asked, 'pending'),
    (E, refused, refused, 'declined');

  -- 2/8. Nobody has registered but the organizer. Whoever asked for a seat
  -- has nothing left to do; whoever was refused may still ask again.
  v_result := public.add_manual_participant(E, 'يدوي ١');
  perform pg_temp.commit_tap();
  perform pg_temp.seats(E, 2);
  perform pg_temp.expect(pg_temp.told(E, 'event_fill_25'), 'guests left never refused saad', 'a quarter');

  -- Saad heard it and registered: 3/8.
  perform pg_temp.set_auth(saad);
  v_result := public.register_event_seat(p_event_id => E);
  perform pg_temp.commit_tap();

  -- 4/8. Saad is in, so it is not for him any more.
  perform pg_temp.set_auth(gone);
  v_result := public.register_event_seat(p_event_id => E);
  perform pg_temp.commit_tap();
  perform pg_temp.seats(E, 4);
  perform pg_temp.expect(pg_temp.told(E, 'event_fill_50'), 'guests never refused', 'half');

  -- One brings a guest and takes no place himself, one withdraws: 4/8.
  perform pg_temp.set_auth(guests);
  v_result := public.register_event_guest_only(p_event_id => E, p_guest_names => array['ضيف']);
  perform pg_temp.commit_tap();
  perform pg_temp.seats(E, 5);
  perform pg_temp.set_auth(gone);
  v_result := public.decline_event(E, null, null);
  perform pg_temp.commit_tap();
  perform pg_temp.seats(E, 4);

  -- 6/8. Neither of the two has a place, so both hear of the last quarter.
  perform pg_temp.set_auth(O);
  v_result := public.add_manual_participant(E, 'يدوي ٢');
  v_result := public.add_manual_participant(E, 'يدوي ٣');
  perform pg_temp.commit_tap();
  perform pg_temp.seats(E, 6);
  perform pg_temp.expect(pg_temp.told(E, 'event_fill_75'), 'guests left never refused', 'three quarters');

  -- 8/8, by the last member to register. Everyone but the organizer, who has
  -- it on the registration push. Told his place is kept: whoever has one,
  -- the last to register included.
  v_result := public.add_manual_participant(E, 'يدوي ٤');
  perform pg_temp.commit_tap();
  perform pg_temp.set_auth(never);
  v_result := public.register_event_seat(p_event_id => E);
  perform pg_temp.commit_tap();
  perform pg_temp.seats(E, 8);
  perform pg_temp.expect(pg_temp.told(E, 'event_full'), 'asked guests left never refused saad', 'full');
  select string_agg(u.name, ' ' order by u.name) into v_seated
  from public.push_outbox o
  join public.users u on u.user_id = o.user_id
  where o.event_id = E and o.type = 'event_full' and o.details = '{"seated": true}'::jsonb;
  perform pg_temp.expect(v_seated, 'never saad', '«your place is kept»');
  if exists (select 1 from public.push_outbox
             where event_id = E and details is not null
               and (type <> 'event_full' or details <> '{"seated": true}'::jsonb)) then
    raise exception 'FAIL: a count push carries something else';
  end if;
  if not exists (select 1 from public.push_outbox
                 where event_id = E and user_id = O and type = 'member_registered' and fill_pct = 100) then
    raise exception 'FAIL: the organizer lost the news that it is full';
  end if;

  -- What Saad heard about the count, from the first push to the last.
  if (select array_agg(type order by type) from public.push_outbox
      where event_id = E and user_id = saad and type like 'event_f%')
     is distinct from array['event_fill_25', 'event_full'] then
    raise exception 'FAIL: Saad heard %', (select array_agg(type order by type) from public.push_outbox
      where event_id = E and user_id = saad and type like 'event_f%');
  end if;

  -- Filled by a member who brings guests and has no place himself: he just
  -- saw it, and nothing is kept for him.
  perform pg_temp.set_auth(O);
  E := (public.create_event(
    p_creator_id => O,
    p_workspace_id => v_workspace,
    p_name => 'تمرين الضيوف',
    p_start_date => now() + interval '4 days',
    p_max_participants => 2
  )->>'id')::uuid;
  perform pg_temp.commit_tap();
  perform pg_temp.set_auth(guests);
  v_result := public.register_event_guest_only(p_event_id => E, p_guest_names => array['ضيف']);
  perform pg_temp.commit_tap();
  perform pg_temp.seats(E, 2);
  perform pg_temp.expect(pg_temp.told(E, 'event_full'), 'asked left never refused saad', 'full by a guest');
  if exists (select 1 from public.push_outbox where event_id = E and type = 'event_full' and details is not null) then
    raise exception 'FAIL: someone with no place was told his place is kept';
  end if;
end;
$$;

-- ===========================================================================
-- 2. The share
-- ===========================================================================

do $$
declare
  O constant uuid := '4c000000-0000-0000-0000-000000000001';
  owes constant uuid := '4c000000-0000-0000-0000-000000000002';      -- saad
  confirmed constant uuid := '4c000000-0000-0000-0000-000000000003'; -- never
  declared constant uuid := '4c000000-0000-0000-0000-000000000004';  -- asked
  paid_not_guests constant uuid := '4c000000-0000-0000-0000-000000000005'; -- refused
  guests_only constant uuid := '4c000000-0000-0000-0000-000000000006';     -- guests
  paid_with_guest constant uuid := '4c000000-0000-0000-0000-000000000007'; -- left
  waived constant uuid := '4c000000-0000-0000-0000-000000000008';
  W constant uuid := '4c000000-0000-0001-0000-000000000001';
  -- Over an hour ago, its shares still owed: when «طلب القطة» is used.
  E constant uuid := '4c000000-0000-0002-0000-000000000001';
  -- Made free after a player had a share pending in it.
  free constant uuid := '4c000000-0000-0002-0000-000000000002';
  v_result json;
  v_stamp timestamptz;
  v_failed boolean;

  seat_owes constant uuid := '4c000000-0000-0003-0000-000000000001';
  seat_confirmed constant uuid := '4c000000-0000-0003-0000-000000000002';
  seat_declared constant uuid := '4c000000-0000-0003-0000-000000000003';
  seat_paid_not_guests constant uuid := '4c000000-0000-0003-0000-000000000004';
  seat_paid_with_guest constant uuid := '4c000000-0000-0003-0000-000000000005';
  seat_waived constant uuid := '4c000000-0000-0003-0000-000000000006';
begin
  insert into public.workspaces (id, name, owner_id, sport) values (W, 'مجموعة القطة', O, 'soccer');
  insert into public.workspace_members (workspace_id, user_id)
  select W, u.user_id from public.users u
  where u.user_id::text like '4c000000-0000-0000-0000-%' and u.name <> 'outsider'
  on conflict do nothing;
  insert into public.events
    (id, workspace_id, creator_id, name, start_date, end_date, published_at, total_price, price_per_person) values
    (E, W, O, 'تمرين القطة', now() - interval '3 hours', now() - interval '1 hour', now() - interval '3 days', 360, 45),
    (free, W, O, 'تمرين مجاني', now() + interval '1 day', now() + interval '26 hours', now() - interval '1 day', 0, 0);

  -- A finished match takes nobody: the guard steps aside while the seats
  -- people held in it are written.
  alter table public.event_participants disable trigger trg_guard_event_participant_insert;
  insert into public.event_participants
    (id, event_id, user_id, guest_name, added_by, payment_status, payment_declared_at, added_manually, guest_only) values
    (gen_random_uuid(), E, O, null, null, 'confirmed', now(), false, false),
    (seat_owes, E, owes, null, null, 'pending', null, false, false),
    (seat_confirmed, E, confirmed, null, null, 'confirmed', now(), false, false),
    -- He says he paid, and the organizer has not looked yet.
    (seat_declared, E, declared, null, null, 'pending', now(), false, false),
    -- Paid for himself, then brought two more. He owes for them, once.
    (seat_paid_not_guests, E, paid_not_guests, null, null, 'confirmed', now(), false, false),
    (gen_random_uuid(), E, null, 'ضيف ١', paid_not_guests, 'pending', null, false, false),
    (gen_random_uuid(), E, null, 'ضيف ٢', paid_not_guests, 'pending', null, false, false),
    -- Never registered himself, only a guest.
    (gen_random_uuid(), E, null, 'ضيف ٣', guests_only, 'pending', null, false, true),
    (seat_paid_with_guest, E, paid_with_guest, null, null, 'confirmed', now(), false, false),
    (gen_random_uuid(), E, null, 'ضيف ٤', paid_with_guest, 'confirmed', now(), false, false),
    (seat_waived, E, waived, null, null, 'waived', null, false, false),
    -- A name the organizer typed in.
    (gen_random_uuid(), E, null, 'يدوي', O, 'pending', null, true, false),
    (gen_random_uuid(), free, owes, null, null, 'pending', null, false, false);
  perform pg_temp.commit_tap();
  alter table public.event_participants enable trigger trg_guard_event_participant_insert;

  -- Only who owes, each once. In the names above: guests is guests_only,
  -- refused is paid_not_guests, saad is owes.
  perform pg_temp.set_auth(O);
  v_result := public.remind_event_members(E, 'payment');
  if v_result->>'status' <> 'sent' or (v_result->>'recipients')::int <> 3 then
    raise exception 'FAIL: the request for the share answered %', v_result;
  end if;
  perform pg_temp.expect(pg_temp.told(E, 'payment_reminder'), 'guests refused saad', 'the request for the share');

  -- One player at a time: the same rule, and nothing queued for a paid one.
  delete from public.push_outbox where event_id = E;
  if public.remind_participant_payment(E, seat_confirmed)->>'status' <> 'already_paid'
     or public.remind_participant_payment(E, seat_declared)->>'status' <> 'already_paid'
     or public.remind_participant_payment(E, seat_paid_with_guest)->>'status' <> 'already_paid'
     or public.remind_participant_payment(E, seat_waived)->>'status' <> 'already_paid' then
    raise exception 'FAIL: a player who owes nothing could be asked to pay';
  end if;
  perform pg_temp.expect(pg_temp.told(E, 'payment_reminder'), 'nobody', 'a reminder to who owes nothing');
  if public.remind_participant_payment(E, seat_owes)->>'status' <> 'sent'
     or public.remind_participant_payment(E, seat_paid_not_guests)->>'status' <> 'sent' then
    raise exception 'FAIL: a player who owes could not be reminded';
  end if;
  perform pg_temp.expect(pg_temp.told(E, 'payment_reminder'), 'refused saad', 'the reminder to one player');
  if public.remind_participant_payment(E, seat_owes)->>'status' <> 'too_soon' then
    raise exception 'FAIL: a player could be reminded twice in an hour';
  end if;

  -- They pay. Nobody is left to ask, which starts no cooldown, and «he paid»
  -- comes before «you asked him a while ago».
  update public.event_participants set payment_declared_at = now()
  where event_id = E and payment_status = 'pending' and not added_manually;
  if public.remind_participant_payment(E, seat_owes)->>'status' <> 'already_paid' then
    raise exception 'FAIL: a player who just paid is only told to be too recent';
  end if;
  v_stamp := now() - interval '2 hours';
  update public.events set payment_reminder_sent_at = v_stamp where id = E;
  delete from public.push_outbox where event_id = E;
  if public.remind_event_members(E, 'payment')->>'status' <> 'no_recipients' then
    raise exception 'FAIL: everyone paid, and a request for the share still went out';
  end if;
  perform pg_temp.expect(pg_temp.told(E, 'payment_reminder'), 'nobody', 'a request when everyone paid');
  if (select payment_reminder_sent_at from public.events where id = E) is distinct from v_stamp then
    raise exception 'FAIL: a request that reached nobody started the cooldown';
  end if;

  -- «القطة ما وصلت»: he owes again, and only he does.
  perform public.reject_payment(E, owes, O);
  if public.remind_event_members(E, 'payment')->>'status' <> 'sent' then
    raise exception 'FAIL: a payment that never arrived cannot be asked for';
  end if;
  perform pg_temp.expect(pg_temp.told(E, 'payment_reminder'), 'saad', 'the request after a payment never arrived');

  -- A free exercise has no share to ask for.
  if public.remind_event_members(free, 'payment')->>'status' <> 'no_recipients' then
    raise exception 'FAIL: a share was asked for in a free exercise';
  end if;

  -- The other reminder still reaches exactly who has no seat.
  v_result := public.remind_event_members(free, 'register');
  if v_result->>'status' <> 'sent' then raise exception 'FAIL: register reminder answered %', v_result; end if;
  perform pg_temp.expect(pg_temp.told(free, 'registration_reminder'),
                         'asked guests left never refused waived', 'the reminder to register');

  -- Still the organizer's button alone.
  perform pg_temp.set_auth(owes);
  v_failed := false;
  begin
    perform public.remind_event_members(E, 'payment');
  exception when others then v_failed := true;
  end;
  if not v_failed then raise exception 'FAIL: a member could ask the others to pay'; end if;
  if has_function_privilege('authenticated', 'public.event_unpaid_payers(uuid)', 'execute')
     or has_function_privilege('anon', 'public.event_unpaid_payers(uuid)', 'execute') then
    raise exception 'FAIL: a client can list who owes';
  end if;
end;
$$;

-- ===========================================================================
-- 3. No reminder of the exercise
-- ===========================================================================

do $$
begin
  if to_regprocedure('public.enqueue_event_reminders()') is not null then
    raise exception 'FAIL: the exercise reminder is still there';
  end if;
  if exists (select 1 from cron.job
             where jobname like 'event-reminders%' or command ilike '%enqueue_event_reminders%') then
    raise exception 'FAIL: the exercise reminder is still scheduled';
  end if;
  raise notice 'PASS: pushes_reach_who_they_concern';
end;
$$;

rollback;
