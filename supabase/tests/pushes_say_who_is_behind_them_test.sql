-- 20270101100000: every push about a person carries who he is, and the ones
-- that must not say it do not. Each is queued by the call that really queues
-- it. Local stack only:
--   psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
--     -v ON_ERROR_STOP=1 -f supabase/tests/pushes_say_who_is_behind_them_test.sql

begin;

create or replace function pg_temp.auth_as(p_name text) returns void
language plpgsql as $$
begin
  perform set_config('request.jwt.claims', coalesce((
    select json_build_object('sub', user_id, 'role', 'authenticated')::text
    from public.users where name = p_name), ''), true);
end;
$$;

create or replace function pg_temp.id(p_name text) returns uuid
language sql as $$ select user_id from public.users where name = p_name $$;

-- trg_announce_event_fill is deferred to commit and this suite never commits:
-- run it now, then put it back, so each tap is looked at on its own.
create or replace function pg_temp.commit_tap() returns void
language plpgsql as $$
begin
  set constraints all immediate;
  set constraints all deferred;
end;
$$;

-- Every push of one kind about one exercise, as «who told whom».
create or replace function pg_temp.expect(p_event uuid, p_type text, p_wanted text)
returns void
language plpgsql as $$
declare
  v_got text;
begin
  select coalesce(string_agg(coalesce(a.name, 'nobody') || ' told ' || t.name, ', ' order by a.name, t.name), 'none')
    into v_got
  from public.push_outbox o
  join public.users t on t.user_id = o.user_id
  left join public.users a on a.user_id = o.actor_id
  where o.event_id = p_event and o.type = p_type;
  if v_got is distinct from p_wanted then
    raise exception 'FAIL: % was "%", expected "%"', p_type, v_got, p_wanted;
  end if;
end;
$$;

insert into auth.users (id, email)
select ('7d000000-0000-0000-0000-0000000000' || lpad(n::text, 2, '0'))::uuid, 'behind-' || n || '@test.local'
from generate_series(1, 5) as n;

-- Latin names, so the order they come back in does not hang on a collation.
insert into public.users (user_id, name) values
  ('7d000000-0000-0000-0000-000000000001', 'owner'),
  ('7d000000-0000-0000-0000-000000000002', 'fahad'),
  ('7d000000-0000-0000-0000-000000000003', 'salem'),
  ('7d000000-0000-0000-0000-000000000004', 'nasser'),
  ('7d000000-0000-0000-0000-000000000005', 'turki');

-- ===========================================================================
-- 1. Asking for a seat, and reacting to one
-- ===========================================================================

do $$
declare
  W uuid;
  E uuid;
  v json;
begin
  perform pg_temp.auth_as('owner');
  W := (public.create_workspace('مجموعة القبول')->>'id')::uuid;
  insert into public.workspace_members (workspace_id, user_id)
  select W, user_id from public.users where name in ('fahad', 'salem', 'nasser', 'turki');
  E := (public.create_event(
    p_creator_id => pg_temp.id('owner'), p_workspace_id => W, p_name => 'تمرين القبول',
    p_start_date => now() + interval '3 days', p_max_participants => 12)->>'id')::uuid;
  perform public.update_event_registration_settings(E, null, null, 'manual', true);

  perform pg_temp.auth_as('fahad');
  v := public.register_event_seat(p_event_id => E);
  if v->>'status' <> 'requested' then raise exception 'FAIL: setup, % instead of requested', v; end if;
  perform pg_temp.expect(E, 'registration_requested', 'fahad told owner');

  perform pg_temp.auth_as('owner');
  perform public.respond_registration_request(
    (select id from public.event_registration_requests where event_id = E and user_id = pg_temp.id('fahad')), true);
  perform pg_temp.expect(E, 'registration_accepted', 'owner told fahad');

  -- Opening the door to everyone accepts whoever is still waiting at it.
  perform pg_temp.auth_as('salem');
  perform public.register_event_seat(p_event_id => E);
  perform pg_temp.auth_as('owner');
  perform public.update_event_registration_settings(E, null, null, 'auto', true);
  perform pg_temp.expect(E, 'registration_accepted', 'owner told fahad, owner told salem');

  perform pg_temp.auth_as('salem');
  perform public.react_to_registration(
    (select id from public.event_participants where event_id = E and user_id = pg_temp.id('fahad')), '👏');
  perform pg_temp.expect(E, 'registration_reacted', 'salem told fahad');
end;
$$;

-- ===========================================================================
-- 2. The share, by hand
-- ===========================================================================

do $$
declare
  W uuid;
  E uuid;
  v_method uuid;
  v json;
begin
  perform pg_temp.auth_as('owner');
  W := (public.create_workspace('مجموعة القطة')->>'id')::uuid;
  insert into public.workspace_members (workspace_id, user_id)
  select W, user_id from public.users where name in ('fahad', 'salem', 'nasser', 'turki');
  insert into public.workspace_payment_methods (workspace_id, provider, mobile_number)
  values (W, 'stc_bank', '0500000000') returning id into v_method;
  E := (public.create_event(
    p_creator_id => pg_temp.id('owner'), p_workspace_id => W, p_name => 'تمرين القطة',
    p_start_date => now() + interval '2 hours', p_max_participants => 10,
    p_total_price => 500, p_price_per_person => 50,
    p_payment_method_ids => array[v_method])->>'id')::uuid;

  perform pg_temp.auth_as('fahad');
  perform public.register_event_seat(p_event_id => E);
  v := public.declare_event_payment(E, v_method);
  if v->>'status' <> 'declared' then raise exception 'FAIL: setup, % instead of declared', v; end if;
  perform pg_temp.auth_as('salem');
  perform public.register_event_seat(p_event_id => E);
  perform public.declare_event_payment(E, v_method);
  perform pg_temp.expect(E, 'payment_declared', 'fahad told owner, salem told owner');

  -- The older way in: the seat and the payment in one call.
  perform pg_temp.auth_as('nasser');
  v := public.submit_payment_v2(p_event_id => E, p_expected_price_per_person => 50, p_payment_method_id => v_method);
  if v->>'status' <> 'submitted' then raise exception 'FAIL: setup, % instead of submitted', v; end if;
  perform pg_temp.expect(E, 'payment_submitted', 'nasser told owner');

  perform pg_temp.auth_as('owner');
  perform public.confirm_payment(E, pg_temp.id('fahad'), pg_temp.id('owner'));
  perform pg_temp.expect(E, 'payment_confirmed', 'owner told fahad');
  perform public.reject_payment(E, pg_temp.id('salem'), pg_temp.id('owner'));
  perform pg_temp.expect(E, 'payment_rejected', 'owner told salem');

  -- One of them, then all of them.
  v := public.remind_participant_payment(E,
    (select id from public.event_participants where event_id = E and user_id = pg_temp.id('salem')));
  if v->>'status' <> 'sent' then raise exception 'FAIL: setup, % instead of sent', v; end if;
  perform pg_temp.expect(E, 'payment_reminder', 'owner told salem');
  v := public.remind_event_members(E, 'payment');
  if v->>'status' <> 'sent' then raise exception 'FAIL: setup, % instead of sent', v; end if;
  perform pg_temp.expect(E, 'payment_reminder', 'owner told salem, owner told salem');

  -- The same button's other half is the app's own.
  v := public.remind_event_members(E, 'register');
  if v->>'status' <> 'sent' then raise exception 'FAIL: setup, % instead of sent', v; end if;
  perform pg_temp.expect(E, 'registration_reminder', 'nobody told turki');
end;
$$;

-- ===========================================================================
-- 3. The share, by card: Moyasar calls, and nobody is signed in
-- ===========================================================================

do $$
declare
  W constant uuid := '7d000000-0000-0001-0000-000000000001';
  E constant uuid := '7d000000-0000-0002-0000-000000000001';
  other constant uuid := '7d000000-0000-0002-0000-000000000002';
  v json;
  v_fahad uuid;
  v_salem uuid;
begin
  insert into public.workspaces (id, name, owner_id) values (W, 'مجموعة البطاقة', pg_temp.id('owner'));
  insert into public.workspace_members (workspace_id, user_id)
  select W, user_id from public.users on conflict do nothing;
  insert into public.workspace_moyasar_recipients (workspace_id, moyasar_recipient_id, recipient_type, status, verified_at)
  values (W, 'rcp_behind', 'Beneficiary', 'verified', now());
  insert into public.events (id, creator_id, workspace_id, name, start_date, total_price, max_participants, published_at)
  select x, pg_temp.id('owner'), W, 'تمرين البطاقة', now() + interval '2 days', 600, 10, now()
  from unnest(array[E, other]) x;
  insert into public.event_participants (event_id, user_id, payment_status)
  select x, user_id, 'pending' from public.users, unnest(array[E, other]) x where name in ('fahad', 'salem');

  perform pg_temp.auth_as(null);
  if auth.uid() is not null then raise exception 'FAIL: setup, somebody is signed in'; end if;

  v_fahad := (public.begin_card_payment(E, pg_temp.id('fahad'))->>'payment_id')::uuid;
  v := public.settle_payment(v_fahad, 'pay_1', 'paid', 'creditcard', 6000, 'SAR');
  if v->>'status' <> 'settled' then raise exception 'FAIL: setup, % instead of settled', v; end if;
  perform pg_temp.expect(E, 'payment_paid', 'fahad told owner');

  -- Somebody else the next day. now() stands still in one transaction, so the
  -- first payment is moved back instead.
  update public.payments set paid_at = now() - interval '1 day' where id = v_fahad;
  v_salem := (public.begin_card_payment(E, pg_temp.id('salem'))->>'payment_id')::uuid;
  perform public.settle_payment(v_salem, 'pay_2', 'paid', 'creditcard', 6000, 'SAR');
  perform pg_temp.expect(E, 'payment_paid', 'fahad told owner, salem told owner');

  -- His payment in one exercise never answers for another.
  perform public.settle_payment((public.begin_card_payment(other, pg_temp.id('fahad'))->>'payment_id')::uuid,
    'pay_3', 'paid', 'creditcard', 6000, 'SAR');
  perform pg_temp.expect(other, 'payment_paid', 'fahad told owner');

  -- Told to the one who paid, by the app. Nobody is behind it.
  insert into public.push_outbox (user_id, type, event_id) values (pg_temp.id('fahad'), 'refund_issued', E);
  perform pg_temp.expect(E, 'refund_issued', 'nobody told fahad');
end;
$$;

-- ===========================================================================
-- 4. Lineup thoughts
-- ===========================================================================

do $$
declare
  W uuid;
  E uuid;
begin
  insert into public.workspaces (name, owner_id) values ('مجموعة التشكيلة', pg_temp.id('owner')) returning id into W;
  insert into public.workspace_members (workspace_id, user_id)
  select W, user_id from public.users where name in ('owner', 'fahad', 'salem') on conflict do nothing;
  insert into public.events (workspace_id, creator_id, name, start_date, published_at)
  values (W, pg_temp.id('owner'), 'تمرين التشكيلة', now() + interval '1 day', now()) returning id into E;
  insert into public.event_participants (event_id, user_id)
  select E, user_id from public.users where name in ('owner', 'fahad', 'salem');

  perform pg_temp.auth_as('owner');
  perform public.save_event_lineup(E,
    array(select id from public.event_participants where event_id = E and user_id <> pg_temp.id('salem')),
    array(select id from public.event_participants where event_id = E and user_id = pg_temp.id('salem')), '{}'::jsonb);
  perform public.publish_event_lineup(E);
  -- The organizer published it, and it is still the app's own news.
  perform pg_temp.expect(E, 'lineup_published', 'nobody told fahad, nobody told salem');

  perform pg_temp.auth_as('fahad');
  perform public.set_lineup_thought(E, 'فريقنا أقوى');
  perform pg_temp.auth_as('salem');
  perform public.react_to_lineup_thought(E, pg_temp.id('fahad'), '🔥');
  perform pg_temp.expect(E, 'lineup_thought_reacted', 'salem told fahad');
  perform pg_temp.auth_as('owner');
  perform public.reply_to_lineup_thought(E, pg_temp.id('fahad'), 'نشوف');
  perform pg_temp.expect(E, 'lineup_thought_replied', 'owner told fahad');
end;
$$;

-- ===========================================================================
-- 5. Man of the match
-- ===========================================================================

do $$
declare
  W constant uuid := '7d000000-0000-0001-0000-000000000002';
  one constant uuid := '7d000000-0000-0002-0000-000000000011';    -- salem is missing something
  two constant uuid := '7d000000-0000-0002-0000-000000000012';    -- salem and nasser are
  himself constant uuid := '7d000000-0000-0002-0000-000000000013'; -- the organizer is
  three uuid[];
  v_round record;
  v jsonb;
begin
  insert into public.workspaces (id, name, owner_id) values (W, 'مجموعة النجم', pg_temp.id('owner'));
  insert into public.workspace_members (workspace_id, user_id)
  select W, user_id from public.users on conflict do nothing;
  update public.match_award_settings set enabled_at = now() - interval '3 days';
  -- Seats are taken before the match, which then ends.
  insert into public.events (id, workspace_id, creator_id, name, start_date, end_date, published_at)
  select x, W, pg_temp.id('owner'), 'مباراة', now() + interval '1 hour', now() + interval '2 hours', now() - interval '1 day'
  from unnest(array[one, two, himself]) x;
  insert into public.event_participants (event_id, user_id, payment_status)
  select x, user_id, 'confirmed' from public.users, unnest(array[one, two, himself]) x;
  update public.events set start_date = now() - interval '2 hours', end_date = now() - interval '6 minutes'
  where workspace_id = W;
  update public.users set player_card_url = 'https://cards.test/' || name || '.png', hometown_name = 'ذو عين',
    hometown_lat = 19.93, hometown_lng = 41.44, hometown_region_id = 'sa-11',
    hometown_boundary = '{"kind":"village","polygons":[]}';

  for v_round in
    select * from (values
      (one, array['salem'], array['fahad', 'salem', 'turki'], 'owner told salem', 'salem told owner'),
      (two, array['salem', 'nasser'], array['fahad', 'salem', 'nasser'], 'owner told nasser, owner told salem', 'nobody told owner'),
      -- He named himself. The alert is about him, and nobody is told about himself.
      (himself, array['owner'], array['fahad', 'salem', 'owner'], 'none', 'nobody told owner')
    ) as x(event, missing, named, nominated, waiting)
  loop
    update public.users set player_card_url = case when name = any(v_round.missing)
      then null else 'https://cards.test/' || name || '.png' end;
    three := array(select id from public.event_participants
      where event_id = v_round.event and user_id in (select user_id from public.users where name = any(v_round.named)));
    perform pg_temp.auth_as('owner');
    perform public.nominate_match_award(v_round.event, three, null, true);
    perform pg_temp.expect(v_round.event, 'match_award_nominated', v_round.nominated);

    -- The minute job, with nobody signed in.
    perform pg_temp.auth_as(null);
    update public.match_award_polls set nominated_at = now() - interval '16 minutes' where event_id = v_round.event;
    perform public.enqueue_match_award_notifications();
    perform pg_temp.expect(v_round.event, 'match_award_waiting', v_round.waiting);
  end loop;

  -- The vote, and how it ended, name nobody: who won is behind the curtain.
  update public.users set player_card_url = 'https://cards.test/' || name || '.png';
  perform pg_temp.auth_as('fahad');
  three := array(select id from public.event_participants where event_id = one and user_id = pg_temp.id('salem'));
  if (select closes_at from public.match_award_polls where event_id = one) = 'infinity' then
    raise exception 'FAIL: setup, the vote did not open';
  end if;
  v := public.vote_match_award(one, three[1]);
  if v->>'myVoteId' <> three[1]::text then raise exception 'FAIL: setup, the vote was not taken'; end if;
  perform pg_temp.auth_as(null);
  update public.match_award_polls set opened_at = now() - interval '2 hours', closes_at = now() - interval '1 minute'
  where event_id = one;
  perform public.enqueue_match_award_notifications();
  if not exists (select 1 from public.push_outbox where event_id = one and type = 'match_award_won'
                 and user_id = pg_temp.id('salem'))
     or not exists (select 1 from public.push_outbox where event_id = one and type = 'match_award_result') then
    raise exception 'FAIL: setup, the result did not go out';
  end if;
  if exists (select 1 from public.push_outbox where event_id = one and actor_id is not null
             and type in ('match_award_nominate', 'match_award_vote', 'match_award_result', 'match_award_won')) then
    raise exception 'FAIL: the vote or its result says a name';
  end if;

  perform pg_temp.auth_as('fahad');
  perform public.cheer_match_award(one, '👏', null);
  perform pg_temp.expect(one, 'match_award_cheered', 'fahad told salem');
end;
$$;

-- ===========================================================================
-- 6. A seat changing hands
-- ===========================================================================

do $$
declare
  W uuid;
  E uuid;
begin
  perform pg_temp.auth_as('owner');
  W := (public.create_workspace('مجموعة الاحتياط')->>'id')::uuid;
  insert into public.workspace_members (workspace_id, user_id)
  select W, user_id from public.users where name in ('fahad', 'salem', 'nasser');
  E := (public.create_event(
    p_creator_id => pg_temp.id('owner'), p_workspace_id => W, p_name => 'تمرين الاحتياط',
    p_start_date => now() + interval '3 days', p_max_participants => 2)->>'id')::uuid;
  perform pg_temp.commit_tap();
  perform pg_temp.auth_as('fahad');
  perform public.register_event_seat(p_event_id => E);
  perform pg_temp.commit_tap();
  perform pg_temp.auth_as('salem');
  perform public.register_event_seat(p_event_id => E);
  perform pg_temp.commit_tap();

  -- These said who before this migration, and still do.
  perform pg_temp.expect(E, 'member_waitlisted', 'salem told owner');
  perform pg_temp.expect(E, 'member_registered', 'fahad told owner');

  -- Fahad makes the call that gives Salem his seat. The organizer hears that
  -- it was him. Salem hears that somebody withdrew, and never who.
  perform pg_temp.auth_as('fahad');
  perform public.decline_event(E, null, null);
  perform pg_temp.commit_tap();
  perform pg_temp.expect(E, 'member_declined', 'fahad told owner');
  perform pg_temp.expect(E, 'waitlist_promoted', 'nobody told salem');

  -- Nor does any of the app's own news say who tipped it.
  if exists (select 1 from public.push_outbox where event_id = E and actor_id is not null
             and type not in ('member_waitlisted', 'member_registered', 'member_declined')) then
    raise exception 'FAIL: % says a name', (select string_agg(type, ', ') from public.push_outbox
      where event_id = E and actor_id is not null
        and type not in ('member_waitlisted', 'member_registered', 'member_declined'));
  end if;
end;
$$;

-- ===========================================================================
-- 7. Not a door
-- ===========================================================================

do $$
begin
  if has_function_privilege('authenticated', 'public.name_who_is_behind_push()', 'execute')
     or has_function_privilege('anon', 'public.name_who_is_behind_push()', 'execute') then
    raise exception 'FAIL: a client can run the trigger''s function';
  end if;
  raise notice 'PASS: pushes_say_who_is_behind_them';
end;
$$;

rollback;
